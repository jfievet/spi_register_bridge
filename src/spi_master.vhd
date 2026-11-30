library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity spi_master is
generic(
    -- Clock ratio
    G_SCK_DIV        : integer := 4   -- sysclk cycles per HALF SCK period
);
port(
    clk     : in  std_logic;
    rst     : in  std_logic;

    din       : in  std_logic_vector(8-1 downto 0);
    din_valid : in  std_logic;

    dout       : out std_logic_vector(8-1 downto 0);
    dout_valid : out std_logic;

    busy    : out std_logic;

    spi_clk : out std_logic;
    spi_cs  : out std_logic;
    spi_mosi: out std_logic;
    spi_miso: in  std_logic
);
end entity;

-- Fixed 48-bit frames, SPI mode 0, MSB first.
-- busy covers one byte plus the inter-frame guard after byte six.
architecture rtl of spi_master is
    signal spi_clk_int   : std_logic := '0';
    signal spi_cs_int    : std_logic := '1';
    signal sck_cnt       : natural range 0 to G_SCK_DIV-1 := 0;
    signal bit_cnt       : natural range 0 to 7 := 0;
    signal byte_cnt      : natural range 0 to 5 := 0;
    signal guard_cnt     : natural range 0 to 8 := 0;
    signal shift_out_reg : std_logic_vector(7 downto 0) := (others => '0');
    signal shift_in_reg  : std_logic_vector(7 downto 0) := (others => '0');
    signal busy_int      : std_logic := '0';
begin
    process(clk, rst)
    begin
        if rst = '1' then
            spi_clk_int <= '0';
            spi_cs_int <= '1';
            sck_cnt <= 0;
            bit_cnt <= 0;
            byte_cnt <= 0;
            guard_cnt <= 0;
            shift_out_reg <= (others => '0');
            shift_in_reg <= (others => '0');
            busy_int <= '0';
            dout <= (others => '0');
            dout_valid <= '0';
        elsif rising_edge(clk) then
            dout_valid <= '0';

            if guard_cnt > 0 then
                -- Hold CS high for at least eight system clock periods.
                guard_cnt <= guard_cnt - 1;
                if guard_cnt = 1 then
                    busy_int <= '0';
                end if;
            elsif busy_int = '0' then
                if din_valid = '1' then
                    shift_out_reg <= din;
                    shift_in_reg <= (others => '0');
                    bit_cnt <= 0;
                    sck_cnt <= 0;
                    spi_clk_int <= '0';
                    spi_cs_int <= '0';
                    busy_int <= '1';
                end if;
            elsif sck_cnt = G_SCK_DIV-1 then
                sck_cnt <= 0;
                if spi_clk_int = '0' then
                    -- Mode 0: sample MISO on each rising SCLK edge.
                    spi_clk_int <= '1';
                    shift_in_reg <= shift_in_reg(6 downto 0) & spi_miso;
                else
                    -- Change MOSI on falling SCLK edges, MSB first.
                    spi_clk_int <= '0';
                    if bit_cnt = 7 then
                        dout <= shift_in_reg;
                        dout_valid <= '1';
                        if byte_cnt = 5 then
                            byte_cnt <= 0;
                            spi_cs_int <= '1';
                            guard_cnt <= 8;
                        else
                            byte_cnt <= byte_cnt + 1;
                            busy_int <= '0';
                        end if;
                    else
                        bit_cnt <= bit_cnt + 1;
                        shift_out_reg <= shift_out_reg(6 downto 0) & '0';
                    end if;
                end if;
            else
                sck_cnt <= sck_cnt + 1;
            end if;
        end if;
    end process;

    busy <= busy_int;
    spi_clk <= spi_clk_int;
    spi_cs <= spi_cs_int;
    spi_mosi <= shift_out_reg(7) when busy_int = '1' and guard_cnt = 0 else '0';
end architecture;
