library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.spi_bank_pkg.all;
use work.top_integration_pkg.all;
use work.timestamp_pkg.all;

entity top_integration is
    generic (
        use_async_reset    : boolean   := TRUE;
        use_sync_reset     : boolean   := TRUE;
        async_reset_active : std_logic := '1';
        sync_reset_active  : std_logic := '1'
    );
    port (
        clock              : in std_logic;
        async_reset        : in std_logic;
        sync_reset         : in std_logic;

        -- SPI mode 0 slave interface; SCLK is supplied externally.
        spi_clk            : in std_logic;
        spi_cs_n           : in std_logic;
        spi_mosi           : in std_logic;
        spi_miso           : out std_logic
    );
end entity top_integration;

architecture rtl of top_integration is
    signal bank_write_reg : register_array_t(0 to const_nb_bank_registers-1);
    signal bank_read_reg  : register_array_t(0 to const_nb_bank_registers-1);
begin

    bridge_inst : entity work.spi_bank_bridge
        generic map (G_REGISTER_COUNT => const_nb_bank_registers)
        port map (
            clk          => clock,
            rst_n        => async_reset,
            spi_clk      => spi_clk,
            spi_cs_n     => spi_cs_n,
            spi_mosi     => spi_mosi,
            spi_miso     => spi_miso,
            regs_i       => bank_read_reg,
            regs_o       => bank_write_reg,
            regs_wr_en_o => open
        );

    -- Read-only timestamp constants. Writes to these addresses do not
    -- affect the values returned over SPI.
    bank_read_reg(0) <= C_DATE_REGISTER_HEX;
    bank_read_reg(1) <= C_TIME_REGISTER_HEX;

    -- The bridge already retains written values and clears them on reset.
    loopback_gen : for i in 2 to const_nb_bank_registers-1 generate
        bank_read_reg(i) <= bank_write_reg(i);
    end generate;
end architecture rtl;
