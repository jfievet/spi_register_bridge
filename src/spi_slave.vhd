library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Mode 0, MSB first: address, R/W, seven stuffing bits, 32-bit payload.
-- spi_cs is active low. clk must run continuously at >= 4 * SCLK frequency.
-- Hold CS high for >= 8 clk periods between frames, including after an abort;
-- this drains old RX requests before the next response FIFO reset releases.
-- MOSI must meet setup/hold at rising SCLK; CS must remain low through bit 48.
--
-- Read budget from rising edge 9 (assuming no queued request):
--   <= 3 clk periods: existing synchronizer (STAGES=2 means three registers)
--   + 1 clk period: RX FIFO registered read
--   + 1 clk period: framing captures the register and raises response valid
--   + 1 clk period: TX FIFO accepts the response
--   <= 3 SCLK periods: response pointer synchronization on falling edges
--   + 1 SCLK period: TX FIFO registered read
--   + 1 SCLK period: prefetch capture / serializer bypass
-- Total <= 6 clk periods + 5 SCLK periods = 6.5 SCLK periods at 4:1.
-- Falling edge 16 occurs > 7 SCLK periods after rising edge 9, so DATA[31]
-- is ready for rising edge 17. These are RTL cycle bounds, not timing closure;
-- the implementation must constrain SPI clocks and their CDC paths properly.
-- AXI mode adds address/response latency to the framing stage above.
-- Under a violated clock budget an unavailable response produces a zero word.
entity spi_slave is
    port (
        clk, rst_n    : in std_logic;
        spi_di        : in std_logic;
        spi_do        : out std_logic;
        spi_clk       : in std_logic;
        spi_cs        : in std_logic;
        req_valid_o   : out std_logic;
        req_read_o    : out std_logic;
        req_addr_o    : out std_logic_vector(7 downto 0);
        req_data_o    : out std_logic_vector(31 downto 0);
        rsp_valid_i   : in std_logic;
        rsp_data_i    : in std_logic_vector(31 downto 0);
        read_active_o : out std_logic;
        req_ready_i   : in std_logic := '1'
    );
end entity;

architecture rtl of spi_slave is
    -- Frame tags prevent reads queued behind a stalled AXI write from
    -- replying in another frame. Gray tags cross only through synchronizers.
    signal frame_number : unsigned(15 downto 0) := (others => '0');
    signal frame_gray, frame_sync2 : std_logic_vector(15 downto 0);
    signal stale_read : std_logic;
    signal bit_count : natural range 0 to 48 := 0;
    signal address_reg : std_logic_vector(7 downto 0);
    signal read_reg : std_logic;
    signal rx_shift : std_logic_vector(31 downto 0);
    -- RX message: Gray frame tag, read flag, address, write payload.
    signal rx_wr_data, rx_rd_data : std_logic_vector(56 downto 0);
    signal rx_wr_en, rx_rd_en, rx_empty, rx_valid : std_logic;
    signal tx_full, tx_empty, tx_rd_en, tx_wr_en : std_logic;
    signal tx_rd_data, response_word, tx_shift : std_logic_vector(31 downto 0);
    signal tx_pending, response_valid, response_taken : std_logic;
    signal miso_reg : std_logic;
    signal transaction_rst_n, tx_clk_rst_n, tx_spi_rst_n : std_logic;
    signal clk_release, spi_release : std_logic_vector(1 downto 0);
    signal spi_fall_clk : std_logic;
begin
    process(spi_clk, rst_n)
        variable next_frame : unsigned(15 downto 0);
    begin
        if rst_n = '0' then
            frame_number <= (others => '0'); frame_gray <= (others => '0');
        elsif rising_edge(spi_clk) then
            if spi_cs = '0' and bit_count = 0 then
                next_frame := frame_number + 1;
                frame_number <= next_frame;
                frame_gray <= std_logic_vector(next_frame xor ('0' & next_frame(15 downto 1)));
            end if;
        end if;
    end process;
    frame_sync_inst : entity work.synchronizer
        generic map (WIDTH => 16, STAGES => 2)
        port map (clk => clk, rst_n => rst_n, din => frame_gray, dout => frame_sync2);
    spi_fall_clk <= not spi_clk;
    transaction_rst_n <= rst_n and not spi_cs;

    -- Response FIFO reset asserts immediately on CS rising. Each side releases
    -- reset on its own clock; RX FIFO reset is global so final writes survive.
    process(clk, transaction_rst_n)
    begin
        if transaction_rst_n = '0' then
            clk_release <= (others => '0');
        elsif rising_edge(clk) then
            clk_release <= clk_release(0) & '1';
        end if;
    end process;
    process(spi_fall_clk, transaction_rst_n)
    begin
        if transaction_rst_n = '0' then
            spi_release <= (others => '0');
        elsif rising_edge(spi_fall_clk) then
            spi_release <= spi_release(0) & '1';
        end if;
    end process;
    tx_clk_rst_n <= clk_release(1);
    tx_spi_rst_n <= spi_release(1);
    read_active_o <= tx_clk_rst_n;

    process(spi_clk, transaction_rst_n)
    begin
        if transaction_rst_n = '0' then
            bit_count <= 0;
            address_reg <= (others => '0');
            read_reg <= '0';
            rx_shift <= (others => '0');
        elsif rising_edge(spi_clk) then
            if bit_count < 48 then
                bit_count <= bit_count + 1;
                if bit_count < 8 then
                    address_reg <= address_reg(6 downto 0) & spi_di;
                elsif bit_count = 8 then
                    read_reg <= spi_di;
                elsif bit_count >= 16 then
                    rx_shift <= rx_shift(30 downto 0) & spi_di;
                end if;
            end if;
        end if;
    end process;

    -- Accepted on the SAME rising edge as bit 9/48; no subsequent SPI clock
    -- is needed. The final write bit comes directly from MOSI.
    rx_wr_en <= '1' when spi_cs = '0' and rst_n = '1' and
        ((bit_count = 8 and spi_di = '1') or
         (bit_count = 47 and read_reg = '0')) else '0';
    rx_wr_data <= frame_gray & '1' & address_reg & x"00000000" when bit_count = 8 else
                  frame_gray & '0' & address_reg & rx_shift(30 downto 0) & spi_di;

    rx_fifo_inst : entity work.fifo_async
        generic map (G_DATA_WIDTH => 57, G_DEEPTH => 16, G_ADDR_WIDTH => 4,
                     G_ALMOST_THRESHOLD => 2, G_ALMOST_EMPTY_THRESHOLD => 2)
        port map (
            clk_wr => spi_clk, rst_wr_n => rst_n,
            wr_en => rx_wr_en, wr_data => rx_wr_data,
            full => open, almost_full => open,
            clk_rd => clk, rst_rd_n => rst_n,
            rd_en => rx_rd_en, rd_data => rx_rd_data,
            empty => rx_empty, almost_empty => open
        );
    -- One held FIFO output, no speculative second read while it is occupied.
    stale_read <= '1' when rx_rd_data(40) = '1' and
        (rx_rd_data(56 downto 41) /= frame_sync2 or tx_clk_rst_n = '0') else '0';
    rx_rd_en <= not rx_empty and not rx_valid;
    process(clk, rst_n)
    begin
        if rst_n = '0' then
            rx_valid <= '0';
        elsif rising_edge(clk) then
            if rx_rd_en = '1' then rx_valid <= '1';
            elsif req_ready_i = '1' or stale_read = '1' then rx_valid <= '0'; end if;
        end if;
    end process;
    req_valid_o <= rx_valid and not stale_read;
    req_read_o <= rx_rd_data(40);
    req_addr_o <= rx_rd_data(39 downto 32);
    req_data_o <= rx_rd_data(31 downto 0);

    tx_wr_en <= rsp_valid_i and tx_clk_rst_n and not tx_full;
    tx_fifo_inst : entity work.fifo_async
        generic map (G_DATA_WIDTH => 32, G_DEEPTH => 16, G_ADDR_WIDTH => 4,
                     G_ALMOST_THRESHOLD => 2, G_ALMOST_EMPTY_THRESHOLD => 2)
        port map (
            clk_wr => clk, rst_wr_n => tx_clk_rst_n,
            wr_en => tx_wr_en, wr_data => rsp_data_i,
            full => tx_full, almost_full => open,
            clk_rd => spi_fall_clk, rst_rd_n => tx_spi_rst_n,
            rd_en => tx_rd_en, rd_data => tx_rd_data,
            empty => tx_empty, almost_empty => open
        );

    tx_rd_en <= '1' when tx_spi_rst_n = '1' and tx_empty = '0' and
                        response_taken = '0' and bit_count <= 16 else '0';
    process(spi_fall_clk, transaction_rst_n)
        variable word : std_logic_vector(31 downto 0);
    begin
        if transaction_rst_n = '0' then
            tx_pending <= '0';
            response_taken <= '0';
            response_valid <= '0';
            response_word <= (others => '0');
            tx_shift <= (others => '0');
            miso_reg <= '0';
        elsif rising_edge(spi_fall_clk) then
            tx_pending <= tx_rd_en;
            if tx_rd_en = '1' then
                response_taken <= '1';
            end if;
            if tx_pending = '1' then
                response_word <= tx_rd_data;
                response_valid <= '1';
            end if;

            if bit_count = 16 and read_reg = '1' then
                word := (others => '0');
                if tx_pending = '1' then
                    word := tx_rd_data;
                elsif response_valid = '1' then
                    word := response_word;
                end if;
                miso_reg <= word(31);
                tx_shift <= word(30 downto 0) & '0';
            elsif bit_count > 16 and bit_count < 48 and read_reg = '1' then
                miso_reg <= tx_shift(31);
                tx_shift <= tx_shift(30 downto 0) & '0';
            else
                miso_reg <= '0';
            end if;
        end if;
    end process;
    spi_do <= miso_reg when spi_cs = '0' and rst_n = '1' else '0';
end architecture;
