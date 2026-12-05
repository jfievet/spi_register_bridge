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
        sync_reset_active  : std_logic := '1';
        G_AXI_LITE_MODE    : boolean := false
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
    signal bridge_write_reg : register_array_t(0 to const_nb_bank_registers-1);
    signal bank_write_reg : register_array_t(0 to const_nb_bank_registers-1);
    signal bank_read_reg  : register_array_t(0 to const_nb_bank_registers-1);
    signal m_axi_awaddr : std_logic_vector(31 downto 0);
    signal m_axi_awprot : std_logic_vector(2 downto 0);
    signal m_axi_awvalid : std_logic;
    signal m_axi_awready : std_logic;
    signal m_axi_wdata : std_logic_vector(31 downto 0);
    signal m_axi_wstrb : std_logic_vector(3 downto 0);
    signal m_axi_wvalid : std_logic;
    signal m_axi_wready : std_logic;
    signal m_axi_bresp : std_logic_vector(1 downto 0);
    signal m_axi_bvalid : std_logic;
    signal m_axi_bready : std_logic;
    signal m_axi_araddr : std_logic_vector(31 downto 0);
    signal m_axi_arprot : std_logic_vector(2 downto 0);
    signal m_axi_arvalid : std_logic;
    signal m_axi_arready : std_logic;
    signal m_axi_rdata : std_logic_vector(31 downto 0);
    signal m_axi_rresp : std_logic_vector(1 downto 0);
    signal m_axi_rvalid : std_logic;
    signal m_axi_rready : std_logic;
    signal rst_n : std_logic := '0';
begin
    -- Normalize the existing configurable resets for the active-low bridge.
    process(clock, async_reset)
    begin
        if use_async_reset and async_reset = async_reset_active then
            rst_n <= '0';
        elsif rising_edge(clock) then
            if use_sync_reset and sync_reset = sync_reset_active then rst_n <= '0';
            else rst_n <= '1'; end if;
        end if;
    end process;

    bridge_inst : entity work.spi_bank_bridge
        generic map (G_REGISTER_COUNT => const_nb_bank_registers, G_AXI_LITE_MODE => G_AXI_LITE_MODE)
        port map (
            clk          => clock,
            rst_n        => rst_n,
            spi_clk      => spi_clk,
            spi_cs_n     => spi_cs_n,
            spi_mosi     => spi_mosi,
            spi_miso     => spi_miso,
            m_axi_awaddr => m_axi_awaddr,
            m_axi_awprot => m_axi_awprot,
            m_axi_awvalid => m_axi_awvalid,
            m_axi_awready => m_axi_awready,
            m_axi_wdata => m_axi_wdata,
            m_axi_wstrb => m_axi_wstrb,
            m_axi_wvalid => m_axi_wvalid,
            m_axi_wready => m_axi_wready,
            m_axi_bresp => m_axi_bresp,
            m_axi_bvalid => m_axi_bvalid,
            m_axi_bready => m_axi_bready,
            m_axi_araddr => m_axi_araddr,
            m_axi_arprot => m_axi_arprot,
            m_axi_arvalid => m_axi_arvalid,
            m_axi_arready => m_axi_arready,
            m_axi_rdata => m_axi_rdata,
            m_axi_rresp => m_axi_rresp,
            m_axi_rvalid => m_axi_rvalid,
            m_axi_rready => m_axi_rready,
            regs_i       => bank_read_reg,
            regs_o       => bridge_write_reg,
            regs_wr_en_o => open
        );

    register_gen : if not G_AXI_LITE_MODE generate
        bank_write_reg <= bridge_write_reg;
        m_axi_awready <= '0'; m_axi_wready <= '0'; m_axi_bvalid <= '0';
        m_axi_bresp <= "00"; m_axi_arready <= '0'; m_axi_rvalid <= '0';
        m_axi_rdata <= (others => '0'); m_axi_rresp <= "00";
    end generate;
    axi_gen : if G_AXI_LITE_MODE generate
        signal axi_register_read  : work.axi_lite_slave_pkg.register_array_type;
        signal axi_register_write : work.axi_lite_slave_pkg.register_array_type;
    begin
        -- The shared slave uses a fixed-size array and a distinct VHDL type.
        register_map_gen : for i in 0 to const_nb_bank_registers-1 generate
            axi_register_read(i) <= bank_read_reg(i);
            bank_write_reg(i) <= axi_register_write(i);
        end generate;
        unused_read_gen : for i in const_nb_bank_registers to work.axi_lite_slave_pkg.register_array-1 generate
            axi_register_read(i) <= (others => '0');
        end generate;

        bank_inst : entity work.axi_lite_slave
            generic map (
                USE_ASYNC_RESET => true, USE_SYNC_RESET => false,
                ASYNC_RESET_ACTIVE => '0', SYNC_RESET_ACTIVE => '1',
                nb_registers => const_nb_bank_registers
            )
            port map (
                clock => clock, async_reset => rst_n, sync_reset => '0',
                s_axi_awaddr => m_axi_awaddr,
                s_axi_awvalid => m_axi_awvalid,
                s_axi_awready => m_axi_awready,
                s_axi_wdata => m_axi_wdata,
                s_axi_wstrb => m_axi_wstrb,
                s_axi_wvalid => m_axi_wvalid,
                s_axi_wready => m_axi_wready,
                s_axi_bresp => m_axi_bresp,
                s_axi_bvalid => m_axi_bvalid,
                s_axi_bready => m_axi_bready,
                s_axi_araddr => m_axi_araddr,
                s_axi_arvalid => m_axi_arvalid,
                s_axi_arready => m_axi_arready,
                s_axi_rdata => m_axi_rdata,
                s_axi_rresp => m_axi_rresp,
                s_axi_rvalid => m_axi_rvalid,
                s_axi_rready => m_axi_rready,
                register_read => axi_register_read,
                register_write => axi_register_write,
                register_write_en => open
            );
    end generate;

    -- Read-only timestamp constants. Writes to these addresses do not
    -- affect the values returned over SPI.
    bank_read_reg(0) <= C_DATE_REGISTER_HEX;
    bank_read_reg(1) <= C_TIME_REGISTER_HEX;

    -- Both backends retain written values and clear them on reset.
    loopback_gen : for i in 2 to const_nb_bank_registers-1 generate
        bank_read_reg(i) <= bank_write_reg(i);
    end generate;
end architecture rtl;
