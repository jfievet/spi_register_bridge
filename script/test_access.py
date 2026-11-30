import time
import random
import spidev

SPI_BUS = 0
SPI_DEVICE = 0
SPI_SPEED = 25_000_000
SPI_MODE = 0
SPI_READ = 0x80
SPI_WRITE = 0x00
DEBUG = True


def spi_transfer(spi, addr, command, data=0, debug=False):
    if not 0 <= addr <= 255:
        raise ValueError('Invalid register address')
    tx = [addr, command] + list(data.to_bytes(4, 'big'))
    rx = spi.xfer2(tx)
    time.sleep(0.00001)
    if debug:
        print('TX:', bytes(tx).hex(' ').upper())
        print('RX:', bytes(rx).hex(' ').upper())
    return int.from_bytes(bytes(rx[2:6]), 'big')


def spi_read(spi, addr, debug=False):
    return spi_transfer(spi, addr, SPI_READ, debug=debug)


def spi_write(spi, addr, data):
    spi_transfer(spi, addr, SPI_WRITE, data)


def register_pattern(addr):
    return int.from_bytes(bytes([addr, 255-addr, addr ^ 0xA5, addr ^ 0x5A]), 'big')


def test_register_bank(spi):
    first, last = 2, 255
    total = last - first + 1
    errors = 0
    start = time.perf_counter()
    print('\nWriting registers 2 to 255...')
    for addr in range(first, last + 1):
        spi_write(spi, addr, register_pattern(addr))
    write_end = time.perf_counter()
    print(f'Write phase completed: {total} registers')
    print('Reading and verifying registers 2 to 255...')
    for addr in range(first, last + 1):
        expected = register_pattern(addr)
        actual = spi_read(spi, addr)
        if actual != expected:
            errors += 1
            print(f'ERROR reg {addr:3d}: expected 0x{expected:08X}, received 0x{actual:08X}')
    end = time.perf_counter()
    print('\n===== TEST RESULTS =====')
    print(f'Registers tested : {total}')
    print(f'Passed           : {total-errors}')
    print(f'Failed           : {errors}')
    print(f'Success rate     : {100*(total-errors)/total:.2f}%')
    print(f'Write duration   : {write_end-start:.3f} s')
    print(f'Read duration    : {end-write_end:.3f} s')
    print(f'Total duration   : {end-start:.3f} s')
    print('RESULT: ' + ('PASS' if errors == 0 else 'FAIL'))


def stress_test(spi):
    report_every = 10_000
    rng = random.Random(0x12345678)
    writes = reads = errors = bit_errors = 0
    start = time.perf_counter()

    def report():
        elapsed = max(time.perf_counter() - start, 1e-9)
        transactions = writes + reads
        checked = reads * 32
        print("\n===== STRESS TEST STATISTICS =====")
        print(f"Elapsed time       : {elapsed:.2f} s")
        print(f"Writes             : {writes:,}")
        print(f"Reads              : {reads:,}")
        print(f"SPI transactions   : {transactions:,}")
        print(f"MOSI bytes         : {transactions * 6:,}")
        print(f"MISO bytes         : {transactions * 6:,}")
        print(f"Total wire bytes   : {transactions * 12:,}")
        print(f"Payload bytes W+R  : {transactions * 4:,}")
        print(f"Verified bits      : {checked:,}")
        print(f"Register errors    : {errors:,}")
        print(f"Bit errors         : {bit_errors:,}")
        print(f"Apparent BER       : {bit_errors / checked:.3e}" if checked else "Apparent BER       : N/A")
        print(f"Accesses/s         : {transactions / elapsed:,.0f}")
        print(f"Payload rate       : {transactions * 32 / elapsed / 1e6:.3f} Mbit/s")
        print(f"Wire rate (MOSI)   : {transactions * 48 / elapsed / 1e6:.3f} Mbit/s")
        print("RESULT: " + ("FAIL" if errors else "NO ERRORS DETECTED" if reads else "NO READS"), flush=True)

    print("\nLong duration test started. Ctrl+C to return to menu.")
    addr = 2
    try:
        while True:
            # Write a block, then read it back. Split blocks at report boundaries.
            count = min(256 - addr, report_every - reads % report_every)
            expected = {}
            for a in range(addr, addr + count):
                value = rng.getrandbits(32)
                spi_write(spi, a, value)
                writes += 1
                expected[a] = value
            for a, value in expected.items():
                actual = spi_read(spi, a)
                reads += 1
                diff = actual ^ value
                if diff:
                    errors += 1
                    bit_errors += bin(diff).count('1')
                    if errors <= 20:
                        print(f"ERROR reg {a:3d}: expected 0x{value:08X}, received 0x{actual:08X}")
                    elif errors == 21:
                        print("Further individual errors suppressed; counters remain active.")
            addr += count
            if addr == 256:
                addr = 2
            if reads % report_every == 0:
                report()
    except KeyboardInterrupt:
        print("\nStress test stopped by user.")
    finally:
        report()


def main():
    spi = spidev.SpiDev()
    try:
        spi.open(SPI_BUS, SPI_DEVICE)
        spi.max_speed_hz = SPI_SPEED
        spi.mode = SPI_MODE
        spi.bits_per_word = 8
        spi.lsbfirst = False
        spi.cshigh = False
        while True:
            print('\n===== FPGA SPI MENU =====')
            print('0 - Exit')
            print('1 - Read date and time registers')
            print('2 - Register bank write/read test (2-255)')
            print('3 - Long duration stress test (2-255)')
            choice = input('Choice: ').strip()
            if choice == '0':
                break
            elif choice == '1':
                date = spi_read(spi, 0, DEBUG)
                clock = spi_read(spi, 1, DEBUG)
                print(f'Register 0 (DATE): 0x{date:08X}')
                print(f'Register 1 (TIME): 0x{clock:08X}')
            elif choice == '2':
                test_register_bank(spi)
            elif choice == '3':
                stress_test(spi)
            else:
                print('Invalid choice')
    except (KeyboardInterrupt, EOFError):
        pass
    except OSError as exc:
        print(f'SPI error: {exc}')
    finally:
        spi.close()


if __name__ == '__main__':
    main()
