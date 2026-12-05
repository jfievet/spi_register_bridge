library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library vunit_lib;
context vunit_lib.vunit_context;
context vunit_lib.com_context;
context vunit_lib.vc_context;

use work.top_integration_pkg.all;
use work.timestamp_pkg.all;

entity top_integration_tb is
    generic (runner_cfg : string; G_SYNC_RESET : boolean := false);
end entity;

architecture beh of top_integration_tb is
    --------------------------------------------------------------------
    -- Configuration
    --------------------------------------------------------------------
    constant C_CLK_PERIOD      : time := 10 ns;
    constant C_REGISTER_COUNT  : positive := const_nb_bank_registers;
    constant C_SPI_OVR         : positive := 2;

    constant C_SPI_WRITE : std_logic_vector(7 downto 0) := x"00";
    constant C_SPI_READ  : std_logic_vector(7 downto 0) := x"80";

    --------------------------------------------------------------------
    -- Clock and reset
    --------------------------------------------------------------------
    signal clk   : std_logic := '0';
    signal rst_n : std_logic := '0';

    --------------------------------------------------------------------
    -- SPI interface
    --------------------------------------------------------------------
    signal spi_clk  : std_logic;
    signal spi_cs_n : std_logic;
    signal spi_mosi : std_logic;
    signal spi_miso : std_logic;

    --------------------------------------------------------------------
    -- AXI Stream: VUnit master -> SPI master
    --------------------------------------------------------------------
    signal s_axis_tdata  : std_logic_vector(7 downto 0);
    signal s_axis_tvalid : std_logic;
    signal s_axis_tready : std_logic;

    --------------------------------------------------------------------
    -- AXI Stream: SPI master -> VUnit slave
    --------------------------------------------------------------------
    signal m_axis_tdata  : std_logic_vector(7 downto 0);
    signal m_axis_tvalid : std_logic;
    signal m_axis_tready : std_logic;

    --------------------------------------------------------------------
    -- VUnit Verification Components
    --------------------------------------------------------------------
    constant axis_master : axi_stream_master_t := new_axi_stream_master(data_length => 8);
    constant axis_slave : axi_stream_slave_t := new_axi_stream_slave(data_length => 8);

    constant tx_stream : stream_master_t := as_stream(axis_master);
    constant rx_stream : stream_slave_t := as_stream(axis_slave);

begin
    --------------------------------------------------------------------
    -- Clock generation
    --------------------------------------------------------------------
    clk <= not clk after C_CLK_PERIOD / 2;

    --------------------------------------------------------------------
    -- VUnit AXI Stream Master
    --------------------------------------------------------------------
    i_axis_master : entity vunit_lib.axi_stream_master
        generic map (master => axis_master)
        port map (
            aclk     => clk,
            areset_n => rst_n,

            tdata    => s_axis_tdata,
            tvalid   => s_axis_tvalid,
            tready   => s_axis_tready,

            tlast    => open
        );

    --------------------------------------------------------------------
    -- VUnit AXI Stream Slave
    --------------------------------------------------------------------
    i_axis_slave : entity vunit_lib.axi_stream_slave
        generic map (slave => axis_slave)
        port map (
            aclk     => clk,
            areset_n => rst_n,

            tdata    => m_axis_tdata,
            tvalid   => m_axis_tvalid,
            tready   => m_axis_tready,

            tlast    => '0'
        );

    --------------------------------------------------------------------
    -- SPI Master
    --------------------------------------------------------------------
    i_spi_master : entity work.axi_spi_master
        generic map (G_OVR => C_SPI_OVR)
        port map (
            clk           => clk,
            rst_n         => rst_n,

            spi_di        => spi_miso,
            spi_do        => spi_mosi,
            spi_clk       => spi_clk,
            spi_cs        => spi_cs_n,

            s_axis_tdata  => s_axis_tdata,
            s_axis_tvalid => s_axis_tvalid,
            s_axis_tready => s_axis_tready,

            m_axis_tdata  => m_axis_tdata,
            m_axis_tvalid => m_axis_tvalid,
            m_axis_tready => m_axis_tready
        );

    --------------------------------------------------------------------
    -- Device Under Test
    --------------------------------------------------------------------
    dut : entity work.top_integration
        generic map (
            G_AXI_LITE_MODE => false,
            use_async_reset    => not G_SYNC_RESET,
            use_sync_reset     => G_SYNC_RESET,
            async_reset_active => '0'
        )
        port map (
            clock       => clk,
            async_reset => rst_n,
            sync_reset  => not rst_n,
            spi_clk     => spi_clk,
            spi_cs_n    => spi_cs_n,
            spi_mosi    => spi_mosi,
            spi_miso    => spi_miso
        );

    --------------------------------------------------------------------
    -- Main test process
    --------------------------------------------------------------------
    main : process
        ----------------------------------------------------------------
        -- SPI transaction
        ----------------------------------------------------------------
        procedure spi_transfer (
            constant addr    : in  natural;
            constant command : in  std_logic_vector(7 downto 0);
            constant tx_data : in  std_logic_vector(31 downto 0);
            variable rx_data : out std_logic_vector(31 downto 0)
        ) is
            variable rx_byte : std_logic_vector(7 downto 0);
        begin
            -- Queue the complete SPI frame
            push_stream(net, tx_stream, std_logic_vector(to_unsigned(addr, 8)));
            push_stream(net, tx_stream, command);
            push_stream(net, tx_stream, tx_data(31 downto 24));
            push_stream(net, tx_stream, tx_data(23 downto 16));
            push_stream(net, tx_stream, tx_data(15 downto 8));
            push_stream(net, tx_stream, tx_data(7 downto 0));

            -- Discard the first two received bytes
            pop_stream(net, rx_stream, rx_byte);
            pop_stream(net, rx_stream, rx_byte);

            -- Retrieve the 32-bit SPI response
            for i in 3 downto 0 loop
                pop_stream(net, rx_stream, rx_byte);
                rx_data(8*i+7 downto 8*i) := rx_byte;
            end loop;

            -- Wait for the SPI transaction to complete
            if spi_cs_n /= '1' then
                wait until spi_cs_n = '1';
            end if;

            -- Allow the register bank to capture the write
            wait for 10 * C_CLK_PERIOD;
        end procedure;

        ----------------------------------------------------------------
        -- SPI register write
        ----------------------------------------------------------------
        procedure spi_write (
            constant addr : in natural;
            constant data : in std_logic_vector(31 downto 0)
        ) is
            variable dummy : std_logic_vector(31 downto 0);
        begin
            spi_transfer(
                addr    => addr,
                command => C_SPI_WRITE,
                tx_data => data,
                rx_data => dummy
            );
        end procedure;

        ----------------------------------------------------------------
        -- SPI register read
        ----------------------------------------------------------------
        procedure spi_read (
            constant addr : in  natural;
            variable data : out std_logic_vector(31 downto 0)
        ) is
        begin
            spi_transfer(
                addr    => addr,
                command => C_SPI_READ,
                tx_data => x"00000000",
                rx_data => data
            );
        end procedure;

        -- Address-dependent pattern, independent of the register bank model.
        function register_pattern(addr : natural) return std_logic_vector is
            variable addr_byte : unsigned(7 downto 0);
        begin
            addr_byte := to_unsigned(addr, 8);
            return std_logic_vector(addr_byte) &
                   std_logic_vector(to_unsigned(255-addr, 8)) &
                   std_logic_vector(addr_byte xor to_unsigned(16#A5#, 8)) &
                   std_logic_vector(addr_byte xor to_unsigned(16#5A#, 8));
        end function;

        ----------------------------------------------------------------
        -- Local variables
        ----------------------------------------------------------------
        variable read_data     : std_logic_vector(31 downto 0);
        variable expected_data : std_logic_vector(31 downto 0);
    begin
        test_runner_setup(runner, runner_cfg);

        ----------------------------------------------------------------
        -- Reset
        ----------------------------------------------------------------
        rst_n <= '0';

        wait for 20 * C_CLK_PERIOD;
        wait until falling_edge(clk);

        rst_n <= '1';

        wait for 20 * C_CLK_PERIOD;

        ----------------------------------------------------------------
        -- Test cases
        ----------------------------------------------------------------
        while test_suite loop
            ------------------------------------------------------------
            -- Test 1: Single register write
            ------------------------------------------------------------
            if run("test_001_single_write") then
                spi_write(5, x"DEADBEEF");
                spi_read(5, read_data);
                check_equal(read_data, std_logic_vector'(x"DEADBEEF"),
                            "Incorrect SPI readback at register 5 after single write");

                -- Other loopback registers remain zero; timestamp is read-only.
                for addr in 0 to C_REGISTER_COUNT-1 loop
                    if addr /= 5 then
                        spi_read(addr, read_data);
                        if addr = 0 then
                            expected_data := C_DATE_REGISTER_HEX;
                        elsif addr = 1 then
                            expected_data := C_TIME_REGISTER_HEX;
                        else
                            expected_data := (others => '0');
                        end if;
                        check_equal(read_data, expected_data,
                                    "Unexpected value at register " & integer'image(addr));
                    end if;
                end loop;

            ------------------------------------------------------------
            -- Test 2: Single register read
            ------------------------------------------------------------
            elsif run("test_002_single_read") then
                -- Unlike the bridge-only model, register 16 resets to zero.
                for iteration in 1 to 2 loop
                    spi_read(16, read_data);
                    check_equal(read_data, std_logic_vector'(x"00000000"),
                                "Incorrect SPI read at register 16, iteration " &
                                integer'image(iteration));
                end loop;

            ------------------------------------------------------------
            -- Test 3: Write and read back
            ------------------------------------------------------------
            elsif run("test_003_write_readback") then
                spi_write(5, x"DEADBEEF");
                spi_read(5, read_data);
                check_equal(read_data, std_logic_vector'(x"DEADBEEF"),
                            "Incorrect SPI readback at register 5");

            ------------------------------------------------------------
            -- Test 4: Write all registers, then read and verify all of them
            ------------------------------------------------------------
            elsif run("test_004_all_registers_write_readback") then
                info("Starting write phase: " & integer'image(C_REGISTER_COUNT) & " registers");
                for addr in 0 to C_REGISTER_COUNT-1 loop
                    spi_write(addr, register_pattern(addr));
                    if (addr+1) mod 16 = 0 or addr = C_REGISTER_COUNT-1 then
                        info("Write progress: " & integer'image(addr+1) & "/" &
                             integer'image(C_REGISTER_COUNT));
                    end if;
                end loop;

                info("Starting read and verification phase: " &
                     integer'image(C_REGISTER_COUNT) & " registers");
                for addr in 0 to C_REGISTER_COUNT-1 loop
                    spi_read(addr, read_data);
                    if addr = 0 then
                        expected_data := C_DATE_REGISTER_HEX;
                    elsif addr = 1 then
                        expected_data := C_TIME_REGISTER_HEX;
                    else
                        expected_data := register_pattern(addr);
                    end if;
                    check_equal(read_data, expected_data,
                                "Incorrect SPI readback at register " & integer'image(addr));
                    if (addr+1) mod 16 = 0 or addr = C_REGISTER_COUNT-1 then
                        info("Read and verification progress: " & integer'image(addr+1) & "/" &
                             integer'image(C_REGISTER_COUNT));
                    end if;
                end loop;
                info("All-register write/readback test completed");

            ------------------------------------------------------------
            -- Test 5: Timestamp constants remain unchanged after writes
            ------------------------------------------------------------
            elsif run("test_005_timestamp_read_only") then
                info("Reading timestamp date at register 0 and time at register 1");
                spi_read(0, read_data);
                check_equal(read_data, C_DATE_REGISTER_HEX,
                            "Incorrect timestamp date at register 0");
                spi_read(1, read_data);
                check_equal(read_data, C_TIME_REGISTER_HEX,
                            "Incorrect timestamp time at register 1");

                info("Writing complemented timestamp values to registers 0 and 1");
                spi_write(0, not C_DATE_REGISTER_HEX);
                spi_write(1, not C_TIME_REGISTER_HEX);

                info("Verifying timestamp registers remain unchanged");
                spi_read(0, read_data);
                check_equal(read_data, C_DATE_REGISTER_HEX,
                            "Timestamp date at register 0 changed after write");
                spi_read(1, read_data);
                check_equal(read_data, C_TIME_REGISTER_HEX,
                            "Timestamp time at register 1 changed after write");
                info("Timestamp read-only test completed");

            ------------------------------------------------------------
            -- Test 6: Timestamp constants remain unchanged after writes
            ------------------------------------------------------------ 
            elsif run("test_006_reset_readback") then
                spi_write(5, x"DEADBEEF");
                rst_n <= '0'; wait for 10*C_CLK_PERIOD;
                rst_n <= '1'; wait for 20*C_CLK_PERIOD;
                spi_read(5, read_data);
                check_equal(read_data, std_logic_vector'(x"00000000"));
                spi_read(0, read_data); check_equal(read_data, C_DATE_REGISTER_HEX);
                spi_read(1, read_data); check_equal(read_data, C_TIME_REGISTER_HEX);
            end if;
        end loop;

        test_runner_cleanup(runner);

        wait;
    end process;

    --------------------------------------------------------------------
    -- Simulation watchdog
    --------------------------------------------------------------------
    -- Check the physical frame boundaries independently of byte reception.
    frame_monitor : process(spi_cs_n, spi_clk, rst_n)
        variable edge_count : natural := 0;
        variable high_since : time := 0 ns;
    begin
        if rst_n = '0' then
            edge_count := 0;
            high_since := now;
        else
            if falling_edge(spi_cs_n) then
                assert now - high_since >= 8 * C_CLK_PERIOD
                    report "CS high interval shorter than eight clk periods"
                    severity failure;
                edge_count := 0;
            elsif rising_edge(spi_cs_n) then
                assert edge_count = 48
                    report "CS must stay low for exactly 48 SCLK rising edges"
                    severity failure;
                high_since := now;
            end if;
            if rising_edge(spi_clk) then
                assert spi_cs_n = '0'
                    report "SCLK rising edge while CS is high"
                    severity failure;
                edge_count := edge_count + 1;
            end if;
        end if;
    end process;

    test_runner_watchdog(runner, 100 ms);
end architecture;
