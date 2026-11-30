library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

package timestamp_pkg is

    -- Date register (raw hex: 30112026)
    constant C_DATE_REGISTER_HEX   : std_logic_vector(31 downto 0) := x"30112026";

    -- Time register (raw hex: 00164300)
    constant C_TIME_REGISTER_HEX   : std_logic_vector(31 downto 0) := x"00164300";

    -- Individual date fields
    constant C_DAY_HEX    : std_logic_vector(7 downto 0)  := x"1E";
    constant C_MONTH_HEX  : std_logic_vector(7 downto 0)  := x"0B";
    constant C_YEAR_HEX   : std_logic_vector(15 downto 0) := x"07EA";

    -- Individual time fields
    constant C_HOUR_HEX   : std_logic_vector(7 downto 0)  := x"10";
    constant C_MINUTE_HEX : std_logic_vector(7 downto 0)  := x"2B";
    constant C_SECOND_HEX : std_logic_vector(7 downto 0)  := x"04";

end package;
