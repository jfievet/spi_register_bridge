library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.spi_bank_pkg.all;

entity framing is
    generic (G_REGISTER_COUNT : positive range 1 to 256 := 256;
             G_AXI_LITE_MODE : boolean := false);
    port (
        clk, rst_n      : in std_logic;
        read_active_i   : in std_logic;
        req_valid_i     : in std_logic;
        req_read_i      : in std_logic;
        req_addr_i      : in std_logic_vector(7 downto 0);
        req_data_i      : in std_logic_vector(31 downto 0);
        rsp_valid_o     : out std_logic;
        rsp_data_o      : out std_logic_vector(31 downto 0);
        regs_i          : in register_array_t(0 to G_REGISTER_COUNT-1);
        regs_o          : out register_array_t(0 to G_REGISTER_COUNT-1);
        regs_wr_en_o    : out std_logic_vector(0 to G_REGISTER_COUNT-1);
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
        m_axi_rready : out std_logic := '0';
        req_ready_o : out std_logic := '1'
    );
end entity;

architecture rtl of framing is
    -- One outstanding transaction, preserving SPI request order.
    type state_t is (idle, write_channels, write_response, read_address, read_response);
    signal state : state_t := idle;
    signal aw_pending, w_pending, read_cancelled : std_logic := '0';
    signal address_reg, data_reg : std_logic_vector(31 downto 0);
begin
    register_gen : if not G_AXI_LITE_MODE generate
        req_ready_o <= '1';
        m_axi_awaddr <= (others => '0'); m_axi_awprot <= "000";
        m_axi_awvalid <= '0'; m_axi_wdata <= (others => '0');
        m_axi_wstrb <= "0000"; m_axi_wvalid <= '0'; m_axi_bready <= '0';
        m_axi_araddr <= (others => '0'); m_axi_arprot <= "000";
        m_axi_arvalid <= '0'; m_axi_rready <= '0';
        process(clk, rst_n)
            variable address : natural range 0 to 255;
        begin
            if rst_n = '0' then
                regs_o <= (others => (others => '0'));
                regs_wr_en_o <= (others => '0');
                rsp_valid_o <= '0';
                rsp_data_o <= (others => '0');
            elsif rising_edge(clk) then
                regs_wr_en_o <= (others => '0');
                rsp_valid_o <= '0';
                if req_valid_i = '1' then
                    address := to_integer(unsigned(req_addr_i));
                    if req_read_i = '1' then
                        -- Completed writes survive CS rising; read replies do not.
                        if read_active_i = '1' then
                            rsp_valid_o <= '1';
                            rsp_data_o <= (others => '0');
                            if address < G_REGISTER_COUNT then
                                rsp_data_o <= regs_i(address);
                            end if;
                        end if;
                    elsif address < G_REGISTER_COUNT then
                        regs_o(address) <= req_data_i;
                        regs_wr_en_o(address) <= '1';
                    end if;
                end if;
            end if;
        end process;
    end generate;
    axi_gen : if G_AXI_LITE_MODE generate
        regs_o <= (others => (others => '0'));
        regs_wr_en_o <= (others => '0');
        req_ready_o <= '1' when state = idle else '0';
        m_axi_awaddr <= address_reg; m_axi_araddr <= address_reg;
        m_axi_awprot <= "000"; m_axi_arprot <= "000";
        m_axi_wdata <= data_reg; m_axi_wstrb <= "1111";
        m_axi_awvalid <= aw_pending when state = write_channels else '0';
        m_axi_wvalid <= w_pending when state = write_channels else '0';
        m_axi_bready <= '1' when state = write_response else '0';
        m_axi_arvalid <= '1' when state = read_address else '0';
        m_axi_rready <= '1' when state = read_response else '0';
        process(clk, rst_n)
        begin
            if rst_n = '0' then
                state <= idle; aw_pending <= '0'; w_pending <= '0';
                address_reg <= (others => '0'); data_reg <= (others => '0');
                read_cancelled <= '0'; rsp_valid_o <= '0'; rsp_data_o <= (others => '0');
            elsif rising_edge(clk) then
                rsp_valid_o <= '0';
                if read_active_i = '0' then read_cancelled <= '1'; end if;
                case state is
                    when idle =>
                        if req_valid_i = '1' then
                            address_reg <= std_logic_vector(resize(unsigned(req_addr_i), 32) sll 2);
                            data_reg <= req_data_i;
                            if req_read_i = '1' then
                                if read_active_i = '1' then
                                    read_cancelled <= '0'; state <= read_address;
                                end if;
                            else
                                aw_pending <= '1'; w_pending <= '1'; state <= write_channels;
                            end if;
                        end if;
                    when write_channels =>
                        if m_axi_awready = '1' then aw_pending <= '0'; end if;
                        if m_axi_wready = '1' then w_pending <= '0'; end if;
                        if (aw_pending = '0' or m_axi_awready = '1') and
                           (w_pending = '0' or m_axi_wready = '1') then
                            state <= write_response;
                        end if;
                    when write_response =>
                        if m_axi_bvalid = '1' then state <= idle; end if;
                    when read_address =>
                        if m_axi_arready = '1' then state <= read_response; end if;
                    when read_response =>
                        if m_axi_rvalid = '1' then
                            if read_cancelled = '0' and read_active_i = '1' then
                                rsp_valid_o <= '1'; rsp_data_o <= (others => '0');
                                if m_axi_rresp = "00" then rsp_data_o <= m_axi_rdata; end if;
                            end if;
                            state <= idle;
                        end if;
                end case;
            end if;
        end process;
    end generate;
end architecture;
