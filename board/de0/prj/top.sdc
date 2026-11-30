# Board reference clock: 50 MHz
create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]

# PLL generated clock: 125 MHz
derive_pll_clocks

# External SPI clock: 25 MHz, 50% duty cycle
create_clock -name SPI_SCLK -period 40.000 \
    -waveform {0.000 20.000} [get_ports {GPIO0_D23}]

# Clock uncertainties
derive_clock_uncertainty

# CDC - FIFO ram datapath
set_false_path -from [get_registers {*|rx_fifo_inst|mem*}] -to   [get_registers {*|rx_fifo_inst|rd_data_reg*}]
set_false_path -from [get_registers {*|tx_fifo_inst|mem*}] -to   [get_registers {*|tx_fifo_inst|rd_data_reg*}]

# CDC - Gray pointer datapath
set_false_path -to [get_registers {*|fifo_async:*|synchronizer:sync_rd2wr|sync_reg[0][*]}]
set_false_path -to [get_registers {*|fifo_async:*|synchronizer:sync_wr2rd|sync_reg[0][*]}]

# Async reset
set_false_path -from {clk_rst_gen:clk_rst_gen_inst|rstn0} -to [get_keepers {*}]