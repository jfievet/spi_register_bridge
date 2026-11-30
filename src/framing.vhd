library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.spi_bank_pkg.all;

entity framing is
    generic (G_REGISTER_COUNT : positive range 1 to 256 := 256);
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
        regs_wr_en_o    : out std_logic_vector(0 to G_REGISTER_COUNT-1)
    );
end entity;

architecture rtl of framing is
begin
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
end architecture;
