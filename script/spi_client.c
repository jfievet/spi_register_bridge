// Linux: gcc -O3 -Wall -Wextra -std=c11 spi_client.c -o spi_client
// Windows MinGW: gcc -O3 -Wall -Wextra -std=c11 spi_client.c -o spi_client.exe -lws2_32
// ./spi_client 192.168.1.104 12345

#define _POSIX_C_SOURCE 200809L
#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
typedef SOCKET socket_t;
#define BAD_SOCKET INVALID_SOCKET
#define close_socket closesocket
#else
#include <unistd.h>
#include <sys/socket.h>
#include <sys/select.h>
#include <netdb.h>
#include <netinet/in.h>
typedef int socket_t;
#define BAD_SOCKET (-1)
#define close_socket close
#endif
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <inttypes.h>
#include <signal.h>
#include <time.h>
#include <errno.h>
#include <string.h>

/* Raw 6-byte frames, alone or in batches of 254. One UDP request at a time.
 * No automatic retry. Grouped payloads are 1524 bytes and may be IP fragmented.
 * Intended for one active client. UDP cannot guarantee ordering or delivery.
 * Reported throughput includes network time as well as SPI time.
 */
#define FRAME_BYTES 6
#define GROUP_REGISTERS 254
#define GROUP_BYTES (GROUP_REGISTERS * FRAME_BYTES)
static socket_t sock = BAD_SOCKET;
static struct sockaddr_in server;
static volatile sig_atomic_t stop;
#ifdef _WIN32
static LARGE_INTEGER counter_frequency;
static BOOL WINAPI on_console(DWORD event) {
    if (event != CTRL_C_EVENT && event != CTRL_BREAK_EVENT)
        return FALSE;
    stop = 1;
    return TRUE;
}
#endif

static void on_sig(int sig) {
#ifdef _WIN32
    signal(sig, on_sig);
#else
    (void)sig;
#endif
    stop = 1;
}

static uint64_t ns(void) {
#ifdef _WIN32
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    uint64_t ticks = (uint64_t)t.QuadPart;
    uint64_t hz = (uint64_t)counter_frequency.QuadPart;
    return (ticks / hz) * 1000000000ULL + (ticks % hz) * 1000000000ULL / hz;
#else
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000ULL + t.tv_nsec;
#endif
}

static void network_error(const char *operation) {
#ifdef _WIN32
    fprintf(stderr, "%s: Winsock error %d\n", operation, WSAGetLastError());
#else
    perror(operation);
#endif
}

static bool interrupted(void) {
#ifdef _WIN32
    return WSAGetLastError() == WSAEINTR;
#else
    return errno == EINTR;
#endif
}

static void disconnect_udp(void) {
    if (sock != BAD_SOCKET) {
        close_socket(sock);
        sock = BAD_SOCKET;
    }
}

static int connect_udp(void) {
    sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (sock == BAD_SOCKET) {
        network_error("socket");
        return -1;
    }
#ifndef _WIN32
    if (sock >= FD_SETSIZE) {
        fprintf(stderr, "Socket exceeds select FD_SETSIZE\n");
        disconnect_udp();
        return -1;
    }
#endif
    /* UDP connect sends no application data and filters incoming peer addresses. */
    if (connect(sock, (struct sockaddr *)&server, sizeof server) != 0) {
        network_error("connect");
        disconnect_udp();
        return -1;
    }
    return 0;
}

static int exchange(const uint8_t *tx, uint8_t *rx, int length) {
    uint8_t reply[GROUP_BYTES + 1];
    if (stop)
        return -1;
    if (sock == BAD_SOCKET && connect_udp())
        return -1;
    if (send(sock, (const char *)tx, length, 0) != length) {
        network_error("send");
        goto failed;
    }
    uint64_t deadline = ns() + 1000000000ULL;
    for (;;) {
        if (stop)
            goto failed;
        uint64_t now = ns();
        if (now >= deadline) {
            fprintf(stderr, "UDP timeout at register %u (%d-byte request)\n", tx[0], length);
            goto failed;
        }
        uint64_t remaining = deadline - now;
        /* Poll Ctrl+C at least every 50 ms, including on Windows. */
        if (remaining > 50000000ULL)
            remaining = 50000000ULL;
        struct timeval wait = {0, (long)((remaining + 999) / 1000)};
        fd_set readfds;
        FD_ZERO(&readfds);
        FD_SET(sock, &readfds);
#ifdef _WIN32
        int ready = select(0, &readfds, NULL, NULL, &wait);
#else
        int ready = select(sock + 1, &readfds, NULL, NULL, &wait);
#endif
        if (ready < 0) {
            if (interrupted())
                continue;
            network_error("select");
            goto failed;
        }
        if (!ready)
            continue;
        int count = (int)recv(sock, (char *)reply, sizeof reply, 0);
        if (count < 0) {
            network_error("recv");
            goto failed;
        }
        if (count != length) {
            fprintf(stderr, "Invalid UDP response size: %d (expected %d)\n", count, length);
            goto failed;
        }
        break;
    }
    memcpy(rx, reply, (size_t)length);
    return 0;
failed:
    /* A fresh socket on the next operation discards queued/late responses. */
    disconnect_udp();
    return -1;
}

static void pack(uint8_t tx[FRAME_BYTES], unsigned addr, unsigned cmd, uint32_t data) {
    tx[0] = (uint8_t)addr;
    tx[1] = (uint8_t)cmd;
    tx[2] = (uint8_t)(data >> 24);
    tx[3] = (uint8_t)(data >> 16);
    tx[4] = (uint8_t)(data >> 8);
    tx[5] = (uint8_t)data;
}

static uint32_t unpack(const uint8_t rx[FRAME_BYTES]) {
    return ((uint32_t)rx[2] << 24) | ((uint32_t)rx[3] << 16) |
           ((uint32_t)rx[4] << 8) | rx[5];
}

static int transfer(unsigned addr, unsigned cmd, uint32_t data, uint32_t *out, bool debug) {
    uint8_t tx[FRAME_BYTES], rx[FRAME_BYTES];
    pack(tx, addr, cmd, data);
    if (exchange(tx, rx, FRAME_BYTES))
        return -1;
    *out = unpack(rx);
    if (debug) {
        printf("TX:");
        for (unsigned i = 0; i < 6; i++)
            printf(" %02X", tx[i]);
        printf("\nRX:");
        for (unsigned i = 0; i < 6; i++)
            printf(" %02X", rx[i]);
        puts("");
    }
    return 0;
}

static uint32_t pattern(unsigned a) {
    return (a << 24) | ((255 - a) << 16) | ((a ^ 0xA5) << 8) | (a ^ 0x5A);
}

static uint32_t rng = 0x12345678;

static uint32_t random32(void) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    return rng;
}

struct stats {
    uint64_t w, r, errors, bits, cycles, udp;
};

static void report(struct stats s, uint64_t start, bool grouped) {
    double t = (ns() - start) / 1e9;
    if (t <= 0)
        t = 1e-9;
    uint64_t n = s.w + s.r;
    printf("\nMode: %s | Completed UDP exchanges: %" PRIu64 "\n",
           grouped ? "GROUPED (254 accesses/packet)" : "INDIVIDUAL (1 access/packet)", s.udp);
    printf("\nCycles: %" PRIu64 " | Writes: %" PRIu64 " | Reads: %" PRIu64 "\n", s.cycles, s.w,
           s.r);
    printf("Transactions: %" PRIu64 " | MOSI bytes: %" PRIu64 " | MISO bytes: %" PRIu64
           " | Total wire bytes: %" PRIu64 "\n",
           n, n * 6, n * 6, n * 12);
    printf("Payload bytes: %" PRIu64 " | Verified bits: %" PRIu64 " | Register errors: %" PRIu64
           " | Bit errors: %" PRIu64 "\n",
           n * 4, s.r * 32, s.errors, s.bits);
    if (s.r)
        printf("Apparent BER: %.3e\n", (double)s.bits / (32.0 * s.r));
    printf("Elapsed: %.3f s | Accesses/s: %.0f | Payload: %.3f Mbit/s | MOSI: %.3f Mbit/s\n", t,
           n / t, n * 32.0 / t / 1e6, n * 48.0 / t / 1e6);
    printf("RESULT: %s\n", s.errors ? "FAIL" : s.r ? "NO ERRORS DETECTED" : "NO READS");
    fflush(stdout);
}

static void test(bool stress, bool grouped) {
    struct stats s = {0};
    uint32_t expected[256], v;
    uint64_t start = ns();
    bool failed = false;
    uint8_t tx[GROUP_BYTES], rx[GROUP_BYTES];
    stop = 0;
    rng = 0x12345678;
    do {
        for (unsigned a = 2; a < 256; a++) {
            if (stop)
                goto end;
            expected[a] = stress ? random32() : pattern(a);
            if (grouped) {
                pack(tx + (a - 2) * FRAME_BYTES, a, 0, expected[a]);
                continue;
            }
            if (transfer(a, 0, expected[a], &v, false)) {
                failed = !stop;
                goto end;
            }
            s.w++;
            s.udp++;
        }
        if (grouped) {
            if (exchange(tx, rx, GROUP_BYTES)) {
                failed = !stop;
                goto end;
            }
            s.w += GROUP_REGISTERS;
            s.udp++;
            if (stop)
                goto end;
            for (unsigned a = 2; a < 256; a++)
                pack(tx + (a - 2) * FRAME_BYTES, a, 0x80, 0);
            if (exchange(tx, rx, GROUP_BYTES)) {
                failed = !stop;
                goto end;
            }
            s.r += GROUP_REGISTERS;
            s.udp++;
        }
        for (unsigned a = 2; a < 256; a++) {
            /* Verify the entire batch once its complete response was received. */
            if (!grouped && stop)
                goto end;
            if (grouped) {
                v = unpack(rx + (a - 2) * FRAME_BYTES);
            } else {
                if (transfer(a, 0x80, 0, &v, false)) {
                    failed = !stop;
                    goto end;
                }
                s.r++;
                s.udp++;
            }
            if (v != expected[a]) {
                s.errors++;
                s.bits += __builtin_popcount(v ^ expected[a]);
                if (s.errors <= 20)
                    printf("ERROR reg %u expected %08" PRIX32 " got %08" PRIX32 "\n", a,
                           expected[a], v);
            }
        }
        s.cycles++;
        if (stress && s.cycles % 40 == 0)
            report(s, start, grouped);
    } while (stress && !stop);
end:
    report(s, start, grouped);
    if (failed)
        puts("ABORTED: UDP/SPI transport failure");
    if (failed && grouped)
        puts("The unconfirmed batch may have been partly or fully executed; no retry was sent.");
    stop = 0;
}


int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "Usage: %s <server_address> <udp_port>\n", argv[0]);
        return 1;
    }
    for (const char *p = argv[2]; *p; ++p) {
        if (*p < '0' || *p > '9') {
            fprintf(stderr, "Invalid UDP port\n");
            return 1;
        }
    }
    char *end;
    errno = 0;
    unsigned long port = strtoul(argv[2], &end, 10);
    if (errno || *end || !port || port > 65535) {
        fprintf(stderr, "Invalid UDP port\n");
        return 1;
    }
#ifdef _WIN32
    WSADATA wsa;
    int startup = WSAStartup(MAKEWORD(2, 2), &wsa);
    if (startup) {
        fprintf(stderr, "WSAStartup: %d\n", startup);
        return 1;
    }
    if (!QueryPerformanceFrequency(&counter_frequency) ||
        !SetConsoleCtrlHandler(on_console, TRUE)) {
        fprintf(stderr, "Windows timer/console initialization failed\n");
        WSACleanup();
        return 1;
    }
    signal(SIGTERM, on_sig);
#else
    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGINT, &sa, NULL) || sigaction(SIGTERM, &sa, NULL)) {
        perror("sigaction");
        return 1;
    }
#endif
    int result = 1;
    struct addrinfo hints = {0}, *addresses = NULL;
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    hints.ai_protocol = IPPROTO_UDP;
    int lookup = getaddrinfo(argv[1], argv[2], &hints, &addresses);
    if (lookup) {
        fprintf(stderr, "Cannot resolve server address (error %d)\n", lookup);
        goto cleanup;
    }
    server = *(struct sockaddr_in *)addresses->ai_addr;
    freeaddrinfo(addresses);
    if (connect_udp())
        goto cleanup;
    char line[64];
    while (!stop) {
        puts(
            "\n===== FPGA SPI MENU =====\n0 - Exit\n1 - Read date and time registers\n2 - Register bank write/read test (2-255)\n3 - Long duration stress test (2-255)\n4 - Grouped register bank write/read test (2-255)\n5 - Grouped long duration stress test (2-255)");
        printf("Choice: ");
        fflush(stdout);
        if (!fgets(line, sizeof line, stdin))
            break;
        if (stop)
            break;
        switch (line[0]) {
        case '0':
            goto end;
        case '1':
            for (unsigned a = 0; a < 2; a++) {
                uint32_t v;
                if (transfer(a, 0x80, 0, &v, true))
                    break;
                printf("Register %u (%s): 0x%08" PRIX32 "\n", a, a ? "TIME" : "DATE", v);
            }
            break;
        case '2':
            test(false, false);
            break;
        case '3':
            puts("Ctrl+C to stop test");
            test(true, false);
            break;
        case '4':
            test(false, true);
            break;
        case '5':
            puts("Ctrl+C to stop test");
            test(true, true);
            break;
        default:
            puts("Invalid choice");
        }
    }
end:
    result = 0;
cleanup:
    disconnect_udp();
#ifdef _WIN32
    SetConsoleCtrlHandler(on_console, FALSE);
    WSACleanup();
#endif
    return result;
}
