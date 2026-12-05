-- FPGA
--  1       2
--     ...
--
--  VCC3v3      GND
--  xxx         spi_clk (GPIO0_D23)
--  xxx         spi_cs_n (GPIO0_D25)
--  xxx         spi_mosi (GPIO0_D27)
--  xxx         spi_miso (GPIO0_D29)
--  xxx         xxx

--              RASPBERRY PI
--          _____________________
--         |                     |
--    3.3V |  1  [o] [o]  2     | 5V
--   GPIO2 |  3  [o] [o]  4     | 5V
--   GPIO3 |  5  [o] [o]  6     | GND
--   GPIO4 |  7  [o] [o]  8     | GPIO14
--     GND |  9  [o] [o] 10     | GPIO15
--  GPIO17 | 11  [o] [o] 12     | GPIO18
--  GPIO27 | 13  [o] [o] 14     | GND
--  GPIO22 | 15  [o] [o] 16     | GPIO23
--    3.3V | 17  [o] [o] 18     | GPIO24
--    MOSI | 19  [X] [o] 20     | GND
--    MISO | 21  [X] [o] 22     | GPIO25
--    SCLK | 23  [X] [X] 24     | CS_N
--     GND | 25  [X] [o] 26     | CE1
--   GPIO0 | 27  [o] [o] 28     | GPIO1
--   GPIO5 | 29  [o] [o] 30     | GND
--   GPIO6 | 31  [o] [o] 32     | GPIO12
--  GPIO13 | 33  [o] [o] 34     | GND
--  GPIO19 | 35  [o] [o] 36     | GPIO16
--  GPIO26 | 37  [o] [o] 38     | GPIO20
--     GND | 39  [o] [o] 40     | GPIO21
--         |_____________________|
-- 
--         [X] = Pin utilisée

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity top is
    generic (
        simu   : integer := 0;
        target : integer := 0 -- 0: altera, 1: xilinx
    );
    port (
        CLOCK_50  : in std_logic;
        SW        : in std_logic_vector(9 downto 0);
        LEDG      : out std_logic_vector(9 downto 0);
        GPIO0_D23 : in  std_logic;
        GPIO0_D25 : in  std_logic;
        GPIO0_D27 : in  std_logic;
        GPIO0_D29 : out std_logic
    );
end entity top;

architecture rtl of top is

    -- Preserve the original heartbeat increment (PLL output: 148 MHz).
    constant C_NCO_INCREMENT : unsigned(31 downto 0) := to_unsigned(43, 32);
    signal nco_accu      : unsigned(31 downto 0) := (others => '0');
    signal nco_clock     : std_logic := '0';
    signal nco_clock_d1  : std_logic := '0';
    signal nco_clock_top : std_logic := '0';

    signal clk_main : std_logic;
    signal rst_main : std_logic;
    signal rstn_main: std_logic;

    signal spi_clk  : std_logic;
    signal spi_cs_n : std_logic;
    signal spi_mosi : std_logic;
    signal spi_miso : std_logic;

begin
    clk_rst_gen_inst : entity work.clk_rst_gen
        generic map (
            simu   => simu,
            target => target
        )
        port map (
            clk   => CLOCK_50,
            rst   => SW(0),
            clk0  => clk_main,
            rst0  => rst_main,
            rstn0 => rstn_main
        );

    nco_pr : process(clk_main, rst_main)
    begin
        if rst_main = '1' then
            nco_accu <= (others => '0');
            nco_clock <= '0';
            nco_clock_d1 <= '0';
            nco_clock_top <= '0';
        elsif rising_edge(clk_main) then
            nco_accu <= nco_accu + C_NCO_INCREMENT;
            nco_clock <= nco_accu(31);
            nco_clock_d1 <= nco_clock;
            if nco_clock = '1' and nco_clock_d1 = '0' then
                nco_clock_top <= not nco_clock_top;
            end if;
        end if;
    end process;

    LEDG <= "000000000" & nco_clock_top;

    top_integration_inst : entity work.top_integration
        generic map (
            use_async_reset    => true,
            use_sync_reset     => false,
            async_reset_active => '0',
            G_AXI_LITE_MODE    => true
        )
        port map (
            clock       => clk_main,
            async_reset => rstn_main,
            sync_reset  => '0',
            spi_clk     => spi_clk,
            spi_cs_n    => spi_cs_n,
            spi_mosi    => spi_mosi,
            spi_miso    => spi_miso
        );

    --------------------------------------------------------------------
    -- SPI GPIO mapping
    --------------------------------------------------------------------
    spi_clk   <= GPIO0_D23;
    spi_cs_n  <= GPIO0_D25;
    spi_mosi  <= GPIO0_D27;
    GPIO0_D29 <= spi_miso;


end architecture rtl;
