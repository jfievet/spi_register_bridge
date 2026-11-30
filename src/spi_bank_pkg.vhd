library ieee;
use ieee.std_logic_1164.all;

package spi_bank_pkg is
    type register_array_t is array (natural range <>) of std_logic_vector(31 downto 0);
end package;
