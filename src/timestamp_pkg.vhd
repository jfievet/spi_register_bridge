library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

package timestamp_pkg is

    -- Date register (raw hex: 02122026)
    constant C_DATE_REGISTER_HEX   : std_logic_vector(31 downto 0) := x"02122026";

    -- Time register (raw hex: 00124900)
    constant C_TIME_REGISTER_HEX   : std_logic_vector(31 downto 0) := x"00124900";

    -- Individual date fields
    constant C_DAY_HEX    : std_logic_vector(7 downto 0)  := x"02";
    constant C_MONTH_HEX  : std_logic_vector(7 downto 0)  := x"0C";
    constant C_YEAR_HEX   : std_logic_vector(15 downto 0) := x"07EA";

    -- Individual time fields
    constant C_HOUR_HEX   : std_logic_vector(7 downto 0)  := x"0C";
    constant C_MINUTE_HEX : std_logic_vector(7 downto 0)  := x"31";
    constant C_SECOND_HEX : std_logic_vector(7 downto 0)  := x"13";

end package;
