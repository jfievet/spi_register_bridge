//gcc -O3 -Wall -Wextra -std=c11 spi_fpga_mmio.c -o spi_fpga
//vcgencmd measure_clock core

#define _FILE_OFFSET_BITS 64
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <inttypes.h>
#include <signal.h>
#include <time.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#include <errno.h>

/* Raspberry Pi 4 / BCM2711 only. SPI0, CE0, mode 0, MSB first. */
#define GPIO_BASE 0xFE200000UL
#define SPI_BASE 0xFE204000UL
#define MAP_LEN 4096
#define SPI_CORE_HZ 500000000UL /* configurable: actual core clock must match */
#define SPI_HZ 30000000UL
#define GAP_NS 400ULL
#define TA (1u << 7)
#define DONE (1u << 16)
#define RXD (1u << 17)
#define TXD (1u << 18)
#define CLEAR (3u << 4)
static volatile uint32_t *gpio, *spi;
static uint32_t saved_fsel, saved_clk, saved_cs;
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
    if (spi && spi != MAP_FAILED) {
        spi[0] = 0;
        spi[2] = saved_clk;
        spi[0] = saved_cs & 0x4fu;
        barrier();
        munmap((void *)spi, MAP_LEN);
    }
    if (gpio && gpio != MAP_FAILED) {
        gpio[0] = (gpio[0] & ~(7u << 24 | 7u << 27)) | (saved_fsel & (7u << 24 | 7u << 27));
        munmap((void *)gpio, MAP_LEN);
    }
}

static uint32_t saved_fsel1;

static void restore_gpio1(void) {
    if (gpio && gpio != MAP_FAILED) {
        gpio[1] = (gpio[1] & ~63u) | (saved_fsel1 & 63u);
        barrier();
    }
}


static int init(void) {
    int fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) {
        perror("/dev/mem");
        return -1;
    }
    gpio = mmap(NULL, MAP_LEN, PROT_READ | PROT_WRITE, MAP_SHARED, fd, GPIO_BASE);
    spi = mmap(NULL, MAP_LEN, PROT_READ | PROT_WRITE, MAP_SHARED, fd, SPI_BASE);
    close(fd);
    if (gpio == MAP_FAILED || spi == MAP_FAILED) {
        perror("mmap");
        if (gpio != MAP_FAILED)
            munmap((void *)gpio, MAP_LEN);
        if (spi != MAP_FAILED)
            munmap((void *)spi, MAP_LEN);
        return -1;
    }
    saved_fsel = gpio[0];
    saved_fsel1 = gpio[1];
    saved_clk = spi[2];
    saved_cs = spi[0];
    /* GPIO8,9,10,11 ALT0; hardware CE0. */
    gpio[0] = (saved_fsel & ~(7u << 24 | 7u << 27)) | (4u << 24 | 4u << 27);
    gpio[1] = (saved_fsel1 & ~63u) | (4u | 4u << 3);
    spi[0] = CLEAR;
    spi[2] = ((SPI_CORE_HZ + SPI_HZ - 1) / SPI_HZ + 1) & ~1u;
    spi[0] = 0;
    barrier();
    return 0;
}

static int transfer(unsigned addr, unsigned cmd, uint32_t data, uint32_t *out, bool debug) {
    uint8_t tx[6] = {addr, cmd, data >> 24, data >> 16, data >> 8, data}, rx[6];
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
        if (ns() > deadline)
            goto timeout;
    }
    while (!(spi[0] & DONE))
        if (ns() > deadline)
            goto timeout;
    spi[0] = 0;
    barrier();
    last_end = ns();
    *out = ((uint32_t)rx[2] << 24) | ((uint32_t)rx[3] << 16) | ((uint32_t)rx[4] << 8) | rx[5];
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
timeout:
    spi[0] = CLEAR;
    spi[0] = 0;
    barrier();
    last_end = ns();
    fprintf(stderr, "SPI timeout at register %u\n", addr);
    return -1;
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
    uint64_t w, r, errors, bits, cycles;
};

static void report(struct stats s, uint64_t start) {
    double t = (ns() - start) / 1e9;
    if (t <= 0)
        t = 1e-9;
    uint64_t n = s.w + s.r;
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

static void test(bool stress) {
    struct stats s = {0};
    uint32_t expected[256], v;
    uint64_t start = ns();
    bool failed = false;
    stop = 0;
    rng = 0x12345678;
    do {
        for (unsigned a = 2; a < 256; a++) {
            if (stop)
                goto end;
            expected[a] = stress ? random32() : pattern(a);
            if (transfer(a, 0, expected[a], &v, false)) {
                failed = true;
                goto end;
            }
            s.w++;
        }
        for (unsigned a = 2; a < 256; a++) {
            if (stop)
                goto end;
            if (transfer(a, 0x80, 0, &v, false)) {
                failed = true;
                goto end;
            }
            s.r++;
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
            report(s, start);
    } while (stress && !stop);
end:
    report(s, start);
    if (failed)
        puts("ABORTED: SPI transport failure");
    stop = 0;
}

int main(void) {
    char line[64];
    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);
    if (init())
        return 1;
    while (!stop) {
        puts(
            "\n===== FPGA SPI MENU =====\n0 - Exit\n1 - Read date and time registers\n2 - Register bank write/read test (2-255)\n3 - Long duration stress test (2-255)");
        printf("Choice: ");
        fflush(stdout);
        if (!fgets(line, sizeof line, stdin))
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
            test(false);
            break;
        case '3':
            puts("Ctrl+C to stop test");
            test(true);
            break;
        default:
            puts("Invalid choice");
        }
    }
end:
    restore_gpio1();
    cleanup();
    return 0;
}
