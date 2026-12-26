// gcc -O3 -Wall -Wextra -std=c11 spi_server.c -o spi_server
// sudo ./spi_server 30000000 12345
// vcgencmd measure_clock core

#define _FILE_OFFSET_BITS 64
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <time.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/select.h>
#include <netinet/in.h>
#include <errno.h>

/* Raspberry Pi 4 / BCM2711 only. SPI0, CE0, mode 0, MSB first.
 * Accepts one raw 6-byte frame or 254 concatenated frames (registers 2-255).
 * Each frame is a separate SPI transaction; one complete UDP reply per request.
 * The 1524-byte UDP payload can require IP fragmentation on Ethernet MTU 1500.
 * Intended for one active client. No retries or application protocol headers.
 */
#define GPIO_BASE 0xFE200000UL
#define SPI_BASE 0xFE204000UL
#define MAP_LEN 4096
#define SPI_CORE_HZ 500000000UL /* Must match the actual core clock. */
#define GAP_NS 400ULL
#define TA (1u << 7)
#define DONE (1u << 16)
#define RXD (1u << 17)
#define TXD (1u << 18)
#define CLEAR (3u << 4)
#define FRAME_BYTES 6
#define GROUP_BYTES (254 * FRAME_BYTES)

static volatile uint32_t *gpio, *spi;
static uint32_t saved_fsel, saved_fsel1, saved_clk, saved_cs;
static volatile sig_atomic_t stop;
static uint64_t last_end;

static void on_sig(int sig) {
    (void)sig;
    stop = 1;
}

static uint64_t ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000ULL + t.tv_nsec;
}

static inline void barrier(void) {
    __sync_synchronize();
}

static void cleanup(void) {
    if (spi) {
        spi[0] = 0;
        spi[2] = saved_clk;
        spi[0] = saved_cs & 0x4fu;
        barrier();
        munmap((void *)spi, MAP_LEN);
        spi = NULL;
    }
    if (gpio) {
        gpio[0] = (gpio[0] & ~(7u << 24 | 7u << 27)) |
                  (saved_fsel & (7u << 24 | 7u << 27));
        gpio[1] = (gpio[1] & ~63u) | (saved_fsel1 & 63u);
        barrier();
        munmap((void *)gpio, MAP_LEN);
        gpio = NULL;
    }
}

static int init(uint32_t divider) {
    int fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) {
        perror("/dev/mem");
        return -1;
    }
    gpio = mmap(NULL, MAP_LEN, PROT_READ | PROT_WRITE, MAP_SHARED, fd, GPIO_BASE);
    if (gpio == MAP_FAILED) {
        perror("mmap GPIO");
        gpio = NULL;
        close(fd);
        return -1;
    }
    spi = mmap(NULL, MAP_LEN, PROT_READ | PROT_WRITE, MAP_SHARED, fd, SPI_BASE);
    if (spi == MAP_FAILED) {
        perror("mmap SPI");
        spi = NULL;
        munmap((void *)gpio, MAP_LEN);
        gpio = NULL;
        close(fd);
        return -1;
    }
    close(fd);
    saved_fsel = gpio[0];
    saved_fsel1 = gpio[1];
    saved_clk = spi[2];
    saved_cs = spi[0];
    /* GPIO8,9,10,11 ALT0; hardware CE0. */
    gpio[0] = (saved_fsel & ~(7u << 24 | 7u << 27)) | (4u << 24 | 4u << 27);
    gpio[1] = (saved_fsel1 & ~63u) | (4u | 4u << 3);
    spi[0] = CLEAR;
    spi[2] = divider; /* Zero represents a divider of 65536. */
    spi[0] = 0;
    barrier();
    return 0;
}

static int transfer(const uint8_t tx[6], uint8_t rx[6]) {
    unsigned w = 0, r = 0;
    while (ns() - last_end < GAP_NS) {
    }
    spi[0] = CLEAR;
    barrier();
    spi[0] = TA;
    uint64_t deadline = ns() + 100000000ULL;
    while (r < 6) {
        while (w < 6 && (spi[0] & TXD))
            spi[1] = tx[w++];
        while (r < 6 && (spi[0] & RXD))
            rx[r++] = (uint8_t)spi[1];
        if (stop || ns() > deadline)
            goto timeout;
    }
    while (!(spi[0] & DONE))
        if (stop || ns() > deadline)
            goto timeout;
    spi[0] = 0;
    barrier();
    last_end = ns();
    return 0;
timeout:
    spi[0] = CLEAR;
    spi[0] = 0;
    barrier();
    last_end = ns();
    fprintf(stderr, "SPI transaction aborted at register %u\n", tx[0]);
    return -1;
}

static int number(const char *text, unsigned long max, unsigned long *value) {
    char *end;
    if (!text[0])
        return -1;
    for (const char *p = text; *p; ++p)
        if (*p < '0' || *p > '9')
            return -1;
    errno = 0;
    *value = strtoul(text, &end, 10);
    return errno || *end || !*value || *value > max ? -1 : 0;
}

int main(int argc, char **argv) {
    unsigned long speed, port;
    if (argc != 3 || number(argv[1], SPI_CORE_HZ / 2, &speed) ||
        number(argv[2], 65535, &port)) {
        fprintf(stderr, "Usage: %s <spi_hz> <udp_port>\n", argv[0]);
        return 1;
    }
    uint64_t divider = ((SPI_CORE_HZ + (uint64_t)speed - 1) / speed + 1) & ~1ULL;
    if (divider < 2 || divider > 65536) {
        fprintf(stderr, "SPI speed cannot be represented by the hardware divider\n");
        return 1;
    }
    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGINT, &sa, NULL) || sigaction(SIGTERM, &sa, NULL)) {
        perror("sigaction");
        return 1;
    }
    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0) {
        perror("socket");
        return 1;
    }
    if (sock >= FD_SETSIZE) {
        fprintf(stderr, "Socket exceeds select FD_SETSIZE\n");
        close(sock);
        return 1;
    }
    struct sockaddr_in local = {0};
    local.sin_family = AF_INET;
    local.sin_addr.s_addr = htonl(INADDR_ANY);
    local.sin_port = htons((uint16_t)port);
    if (bind(sock, (struct sockaddr *)&local, sizeof local) < 0) {
        perror("bind");
        close(sock);
        return 1;
    }
    if (init((uint32_t)(divider & 0xffffu))) {
        close(sock);
        return 1;
    }
    printf("UDP port %lu | SPI requested %lu Hz | actual %.0f Hz\n",
           port, speed, (double)SPI_CORE_HZ / divider);
    int result = 0;
    while (!stop) {
        fd_set readfds;
        FD_ZERO(&readfds);
        FD_SET(sock, &readfds);
        struct timeval wait = {0, 100000};
        int ready = select(sock + 1, &readfds, NULL, NULL, &wait);
        if (ready < 0) {
            if (errno == EINTR)
                continue;
            perror("select");
            result = 1;
            break;
        }
        if (!ready || stop)
            continue;
        /* One extra byte detects oversized datagrams, even when truncated. */
        uint8_t tx[GROUP_BYTES + 1], rx[GROUP_BYTES];
        struct sockaddr_in peer;
        socklen_t peer_len = sizeof peer;
        ssize_t count = recvfrom(sock, tx, sizeof tx, 0,
                                 (struct sockaddr *)&peer, &peer_len);
        if (count < 0) {
            if (errno == EINTR)
                continue;
            perror("recvfrom");
            result = 1;
            break;
        }
        if ((count != FRAME_BYTES && count != GROUP_BYTES) || stop)
            continue;
        ssize_t offset;
        for (offset = 0; offset < count; offset += FRAME_BYTES) {
            if (stop || transfer(tx + offset, rx + offset))
                break;
        }
        /* A failed batch may have applied some writes; never reply partially. */
        if (offset != count)
            continue;
        if (!stop && sendto(sock, rx, (size_t)count, 0,
                            (struct sockaddr *)&peer, peer_len) != count)
            perror("sendto");
    }
    cleanup();
    close(sock);
    return result;
}
