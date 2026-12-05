# spi_register_bridge

Lightweight VHDL SPI-to-register / AXI-Lite bridge.

## Modes

`G_AXI_LITE_MODE` selects the backend in `framing`, `spi_bank_bridge` and
`top_integration`. It defaults to `false`, preserving register mode.

- Register mode exposes the existing `regs_i`, `regs_o` and `regs_wr_en_o` interface.
- AXI mode exposes a 32-bit AXI-Lite **master** on `spi_bank_bridge.m_axi_*`.
  Connect it to an AXI-Lite slave using the same clock and reset. Only one
  transaction is outstanding; requests execute in SPI order. AW and W handshake
  independently. `WSTRB` is `1111`, and `AWPROT`/`ARPROT` are zero.
- In `top_integration`, AXI mode connects this master to
  `rtl_common/src/axi_lite_slave.vhd`, configured for 256 registers. Both modes
  return read-only date/time constants at indices 0 and 1, and retain written data at indices 2 through 255. Its external
  SPI ports are unchanged. Existing reset polarity/enable generics apply to both
  the bridge and the internal bank. The DE0 wrapper keeps register mode.

The shared slave's fixed 1024-element arrays are adapted to the project's
256-element bank; unused read entries are zero. Writes to timestamp indices do
not affect their readback constants. The normalized active-low reset drives
both the bridge and slave.

`rtl_common` is reused without changes. Its slave does not latch AW separately
from W and ignores WSTRB. The integrated bridge presents AW/W together, keeps
the address stable through write completion and writes complete words, so this
connection uses that supported subset. It does not add invalid-address checking
or partial-write support to the shared slave. Quartus elaboration reports
latch-inference warnings in that unchanged module for response codes and unused
register entries.

## SPI protocol and timing

SPI mode 0, MSB first, one 48-bit frame per CS assertion:

```
ADDR[7:0] | R/W | 7'b0 | DATA[31:0]
```

`R/W=0` writes, `R/W=1` reads. AXI byte addresses are `4 * ADDR`, covering
`0x000` through `0x3FC`. A completed write survives CS rising immediately after
bit 48; an incomplete write is discarded. Reads are requested at bit 9 and
serialized starting at bit 17. Hold CS high for at least eight system clocks
between frames, including after an abort.

Register mode requires `clk >= 4 * SCLK`. AXI mode additionally requires bounded
slave latency: the complete AXI read response must reach the SPI serializer by
the falling edge after bit 16. The integration tests use `clk = 8 * SCLK`.
For the internal bank and an otherwise idle bridge, the conservative response
path takes at most nine system clocks plus five SCLK periods from rising edge
9, below the 7.5 SCLK periods available before falling edge 16 at this ratio.
An external slave's additional wait cycles and any queued transaction must be
included in that budget. No inter-byte gaps are required when this budget holds.
The deadline tests use continuous SCLK and sweep the slave response delay across
the boundary, checking that the returned word is complete or zero.

An unavailable or erroneous AXI read returns a zero word; there is no SPI status
or ACK field to distinguish this from valid zero data. An already issued AXI
transaction is completed even if CS rises. Abandoned responses are discarded;
Gray-coded frame tags also discard queued reads belonging to an earlier frame.
Write responses, including errors, are consumed without an SPI acknowledgement.

AXI stalls stop request consumption rather than losing the currently held
request. The existing RX FIFO has 16 entries plus a held output, and SPI has no
flow control. The caller must bound traffic and slave stalls so this capacity
is not exceeded. Reset the master and slave together if a slave stops responding
permanently; there is no AXI transaction timeout.

## Simulation

The existing VUnit AXI-Stream/SPI stimulus and SPI helper procedures are retained.
Run the four suites from the repository root:

```powershell
python sim/register_mode/run_spi_register_bridge_tb.py
python sim/register_mode/run_top_integration_tb.py
python sim/axi_mode/run_spi_register_bridge_tb.py
python sim/axi_mode/run_top_integration_tb.py
```

Each runner selects only its mode's testbenches and uses an independent output
directory under `vunit_out/<mode>/<bench>`. Integration runs cover asynchronous
and synchronous reset. The AXI integration suite exercises the shared
`axi_lite_slave` through SPI. Bridge tests use an independent AXI slave model
and cover all addresses, channel delays, errors, queued writes, stale reads,
aborts, final-write timing and read deadlines.
Wave scripts remain alongside their runners. Run suites sequentially when the
Questa license permits only one simulation at a time.
