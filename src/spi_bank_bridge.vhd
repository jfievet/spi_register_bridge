library ieee;
use ieee.std_logic_1164.all;
use work.spi_bank_pkg.all;

-- 48-bit SPI Mode 0: ADDR[7:0] | R/W | 7'b0 | DATA[31:0], MSB first.
-- Register mode: R/W=0 writes regs_o; R/W=1 reads regs_i. Registers use clk.
-- AXI mode: one ordered AXI-Lite master transaction per request, address = 4*ADDR.
-- Register mode requires clk >= 4*SCLK; AXI mode also needs a bounded response.
-- CS_N high >= 8 clk periods between frames.
-- A write takes effect in clk after bit 48, even if CS_N has since risen.
-- regs_wr_en_o is a one-clk, per-register pulse; regs_o retains written data.
-- Analyze spi_bank_pkg before framing and this wrapper. Analyze synchronizer
-- before fifo_async, and fifo_async before spi_slave. No CRC or ACK is used.
entity spi_bank_bridge is
    generic (G_REGISTER_COUNT : positive range 1 to 256 := 256;
             G_AXI_LITE_MODE : boolean := false);
    port (
        clk, rst_n   : in std_logic;
        spi_clk      : in std_logic;
        spi_cs_n     : in std_logic;
        spi_mosi     : in std_logic;
        spi_miso     : out std_logic;
        regs_i       : in register_array_t(0 to G_REGISTER_COUNT-1);
        regs_o       : out register_array_t(0 to G_REGISTER_COUNT-1);
        regs_wr_en_o : out std_logic_vector(0 to G_REGISTER_COUNT-1);
        m_axi_awaddr : out std_logic_vector(31 downto 0) := (others => '0');
        m_axi_awprot : out std_logic_vector(2 downto 0) := (others => '0');
        m_axi_awvalid : out std_logic := '0';
        m_axi_awready : in std_logic := '0';
        m_axi_wdata : out std_logic_vector(31 downto 0) := (others => '0');
        m_axi_wstrb : out std_logic_vector(3 downto 0) := (others => '0');
        m_axi_wvalid : out std_logic := '0';
        m_axi_wready : in std_logic := '0';
        m_axi_bresp : in std_logic_vector(1 downto 0) := "00";
        m_axi_bvalid : in std_logic := '0';
        m_axi_bready : out std_logic := '0';
        m_axi_araddr : out std_logic_vector(31 downto 0) := (others => '0');
        m_axi_arprot : out std_logic_vector(2 downto 0) := (others => '0');
        m_axi_arvalid : out std_logic := '0';
        m_axi_arready : in std_logic := '0';
        m_axi_rdata : in std_logic_vector(31 downto 0) := (others => '0');
        m_axi_rresp : in std_logic_vector(1 downto 0) := "00";
        m_axi_rvalid : in std_logic := '0';
        m_axi_rready : out std_logic := '0'
    );
end entity;

architecture rtl of spi_bank_bridge is
    signal req_ready : std_logic;
    signal req_valid, req_read, rsp_valid, read_active : std_logic;
    signal req_addr : std_logic_vector(7 downto 0);
    signal req_data, rsp_data : std_logic_vector(31 downto 0);
begin
    slave_inst : entity work.spi_slave
        port map (
            clk => clk, rst_n => rst_n,
            spi_di => spi_mosi, spi_do => spi_miso,
            spi_clk => spi_clk, spi_cs => spi_cs_n,
            req_valid_o => req_valid, req_read_o => req_read,
            req_addr_o => req_addr, req_data_o => req_data,
            rsp_valid_i => rsp_valid, rsp_data_i => rsp_data,
            read_active_o => read_active, req_ready_i => req_ready
        );
    framing_inst : entity work.framing
        generic map (G_REGISTER_COUNT => G_REGISTER_COUNT, G_AXI_LITE_MODE => G_AXI_LITE_MODE)
        port map (
            clk => clk, rst_n => rst_n, read_active_i => read_active,
            req_valid_i => req_valid, req_read_i => req_read,
            req_addr_i => req_addr, req_data_i => req_data,
            rsp_valid_o => rsp_valid, rsp_data_o => rsp_data,
            req_ready_o => req_ready,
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
            regs_i => regs_i, regs_o => regs_o, regs_wr_en_o => regs_wr_en_o
        );
end architecture;
