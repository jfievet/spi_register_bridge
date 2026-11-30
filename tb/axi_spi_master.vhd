library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity axi_spi_master is
    generic (
        G_OVR : integer := 100  -- Ratio between clk and spi_clk
    );
    port (
        clk         : in  std_logic;
        rst_n       : in  std_logic;

        -- SPI interface
        spi_di      : in  std_logic;
        spi_do      : out std_logic;
        spi_clk     : out std_logic;
        spi_cs      : out std_logic;

        -- AXI Stream Slave (input to SPI)
        s_axis_tdata  : in  std_logic_vector(7 downto 0);
        s_axis_tvalid : in  std_logic;
        s_axis_tready : out std_logic;

        -- AXI Stream Master (output from SPI)
        m_axis_tdata  : out std_logic_vector(7 downto 0);
        m_axis_tvalid : out std_logic;
        m_axis_tready : in  std_logic
    );
end axi_spi_master;

architecture rtl of axi_spi_master is

    -- TX FIFO signals
    signal tx_fifo_wr_en        : std_logic:='0';
    signal tx_fifo_wr_data      : std_logic_vector(7 downto 0);
    signal tx_fifo_rd_en        : std_logic:='0';
    signal tx_fifo_rd_data      : std_logic_vector(7 downto 0);
    signal tx_fifo_full         : std_logic;
    signal tx_fifo_empty        : std_logic;
    signal tx_fifo_almost_full  : std_logic;
    signal tx_fifo_almost_empty : std_logic;

    -- RX FIFO signals
    signal rx_fifo_wr_en        : std_logic;
    signal rx_fifo_wr_data      : std_logic_vector(7 downto 0);
    signal rx_fifo_rd_en        : std_logic;
    signal rx_fifo_rd_data      : std_logic_vector(7 downto 0);
    signal rx_fifo_full         : std_logic;
    signal rx_fifo_empty        : std_logic;
    signal rx_fifo_almost_full  : std_logic;
    signal rx_fifo_almost_empty : std_logic;

    -- SPI signals
    signal spi_clk_int      : std_logic := '0';
    signal spi_cs_int       : std_logic := '1';
    signal tx_shift_reg     : std_logic_vector(7 downto 0) := (others => '0');
    signal rx_shift_reg     : std_logic_vector(7 downto 0) := (others => '0');
    signal bit_cnt          : unsigned(2 downto 0) := (others => '0');
    signal spi_active       : std_logic := '0';
    signal tx_byte_ready    : std_logic := '0';
    signal rx_byte_ready    : std_logic := '0';
    signal spi_busy         : std_logic;

    -- AXI output buffer
    signal rx_data_buf      : std_logic_vector(7 downto 0) := (others => '0');
    signal rx_data_valid    : std_logic := '0';

    -- SPI clock divider
    signal clkdiv_cnt       : integer range 0 to G_OVR-1 := 0;
    signal spi_clk_en       : std_logic := '0';

    -- Output register for spi_do
    signal spi_do_reg       : std_logic := '0';

    -- FIFO read pending
    signal fifo_rd_pending : std_logic := '0';

    -- Registered FIFO read data and valid strobe
    signal tx_fifo_rd_data_valid : std_logic := '0';

    -- SPI Master handshake
    signal spi_din_ready : std_logic := '0';
    signal spi_din_ready_d : std_logic := '0'; -- delayed version

    type rd_state_t is (IDLE, READ, VALID);
    signal rd_tx_state : rd_state_t := IDLE;
    signal rd_rx_state : rd_state_t := IDLE;

    signal tx_fifo_rd_en_int      : std_logic := '0';
    signal tx_fifo_rd_data_reg    : std_logic_vector(7 downto 0) := (others => '0');

    signal spi_din_valid      : std_logic;
    signal spi_din            : std_logic_vector(7 downto 0);
    signal spi_dout           : std_logic_vector(7 downto 0);
    signal spi_dout_valid     : std_logic;

    signal m_axis_tvalid_int  : std_logic;

begin

    -- TX FIFO instance
    tx_fifo_inst : entity work.fifo_sync
        generic map (
            G_DATA_WIDTH            => 8,
            G_DEEPTH                => 16,
            G_ADDR_WIDTH            => 4,
            G_ALMOST_THRESHOLD      => 2,
            G_ALMOST_EMPTY_THRESHOLD=> 2
        )
        port map (
            clk         => clk,
            rst_n       => rst_n,
            wr_en       => tx_fifo_wr_en,
            wr_data     => tx_fifo_wr_data,
            rd_en       => tx_fifo_rd_en,
            rd_data     => tx_fifo_rd_data,
            full        => tx_fifo_full,
            almost_full => tx_fifo_almost_full,
            empty       => tx_fifo_empty,
            almost_empty=> tx_fifo_almost_empty
        );

    -- RX FIFO instance
    rx_fifo_inst : entity work.fifo_sync
        generic map (
            G_DATA_WIDTH            => 8,
            G_DEEPTH                => 16,
            G_ADDR_WIDTH            => 4,
            G_ALMOST_THRESHOLD      => 2,
            G_ALMOST_EMPTY_THRESHOLD=> 2
        )
        port map (
            clk         => clk,
            rst_n       => rst_n,
            wr_en       => rx_fifo_wr_en,
            wr_data     => rx_fifo_wr_data,
            rd_en       => rx_fifo_rd_en,
            rd_data     => rx_fifo_rd_data,
            full        => rx_fifo_full,
            almost_full => rx_fifo_almost_full,
            empty       => rx_fifo_empty,
            almost_empty=> rx_fifo_almost_empty
        );

    -- AXI Stream Slave to FIFO
    tx_fifo_wr_en   <= s_axis_tvalid and not tx_fifo_full;
    tx_fifo_wr_data <= s_axis_tdata;
    s_axis_tready   <= not tx_fifo_full;

    -- AXI Stream Master output
    m_axis_tdata  <= rx_fifo_rd_data;
    m_axis_tvalid <= m_axis_tvalid_int;

    -- SPI Master handshake: request new data when not busy and FIFO not empty
    spi_din_ready <= (not spi_busy) and (not tx_fifo_empty);

    -- FIFO read control state machine: 3 steps
    process(clk)
    begin
        if rising_edge(clk) then
            if rst_n = '0' then
                rd_tx_state <= IDLE;
            else
                case rd_tx_state is
                    when IDLE =>
                        if tx_fifo_empty='0' and spi_busy='0' then
                            tx_fifo_rd_en <='1';
                            rd_tx_state <= READ;
                        end if;
                    when READ =>
                        tx_fifo_rd_en <='0';
                        spi_din_valid <= '1';
                            rd_tx_state <= VALID;
                    when VALID =>
                        spi_din_valid <= '0';
                        rd_tx_state <= IDLE;
                    when others =>
                        rd_tx_state <= IDLE;
                end case;
            end if;
        end if;
    end process;

    spi_din <= tx_fifo_rd_data;

    -- FIFO read control state machine: 3 steps
    process(clk)
    variable v_rx_fifo_rd_en_r1 : std_logic;
    begin
        if rising_edge(clk) then
            if rst_n = '0' then
                rd_rx_state <= IDLE;
                v_rx_fifo_rd_en_r1 := '0';
                m_axis_tvalid_int <= '0';
                rx_fifo_rd_en <= '0';
            else
                case rd_rx_state is
                    when IDLE =>
                        if rx_fifo_empty='0' then
                            rx_fifo_rd_en <= '1';
                            rd_rx_state <= READ;
                        end if;
                    when READ =>
                        rx_fifo_rd_en <= '0';
                        if v_rx_fifo_rd_en_r1='1' then
                            rd_rx_state <= VALID;
                        end if;
                    when VALID =>
                        if m_axis_tvalid_int='1' and m_axis_tready='1' then
                            m_axis_tvalid_int <= '0';
                            rd_rx_state <= IDLE;
                        else
                            m_axis_tvalid_int <= '1';
                        end if;

                    when others =>
                end case;
                v_rx_fifo_rd_en_r1 := rx_fifo_rd_en;
            end if;
        end if;
    end process; 


    -- SPI Master instance
    spi_master_inst : entity work.spi_master
        generic map (
            G_SCK_DIV        => G_OVR
        )
        port map (
            clk      => clk,
            rst      => not rst_n,
            din      => spi_din, 
            din_valid=> spi_din_valid,   
            dout     => spi_dout,
            dout_valid => spi_dout_valid,
            busy     => spi_busy,
            spi_clk  => spi_clk,
            spi_cs   => spi_cs,
            spi_mosi => spi_do,
            spi_miso => spi_di
        );

    -- Connect FIFO control signals to SPI master

    rx_fifo_wr_en   <= spi_dout_valid; -- write when SPI master outputs valid data
    rx_fifo_wr_data <= spi_dout;
end rtl;