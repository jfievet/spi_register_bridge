library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library vunit_lib;
context vunit_lib.vunit_context;
context vunit_lib.com_context;
context vunit_lib.vc_context;

use work.spi_bank_pkg.all;

entity spi_bank_bridge_tb is
    generic (runner_cfg : string);
end entity;

architecture beh of spi_bank_bridge_tb is
    --------------------------------------------------------------------
    -- Configuration
    --------------------------------------------------------------------
    constant C_CLK_PERIOD      : time := 10 ns;
    constant C_REGISTER_COUNT : positive := 256;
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
    signal manual_mode : boolean := false;
    signal master_clk, master_cs, master_mosi : std_logic;
    signal manual_clk : std_logic := '0';
    signal manual_cs : std_logic := '1';
    signal manual_mosi : std_logic := '0';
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
    -- Register bank interface
    --------------------------------------------------------------------
    signal regs_i : register_array_t(0 to C_REGISTER_COUNT-1) := (others => (others => '0'));
    signal regs_o : register_array_t(0 to C_REGISTER_COUNT-1);
    signal regs_wr_en_o : std_logic_vector(0 to C_REGISTER_COUNT-1);

    --------------------------------------------------------------------
    -- Write access monitoring
    --------------------------------------------------------------------
    type write_count_array_t is array (0 to C_REGISTER_COUNT-1) of natural;

    signal write_count : write_count_array_t := (others => 0);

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
    spi_clk <= manual_clk when manual_mode else master_clk;
    spi_cs_n <= manual_cs when manual_mode else master_cs;
    spi_mosi <= manual_mosi when manual_mode else master_mosi;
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
            spi_do        => master_mosi,
            spi_clk       => master_clk,
            spi_cs        => master_cs,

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
    dut : entity work.spi_bank_bridge
        generic map (G_REGISTER_COUNT => C_REGISTER_COUNT, G_AXI_LITE_MODE => false)
        port map (
            clk          => clk,
            rst_n        => rst_n,

            spi_clk      => spi_clk,
            spi_cs_n     => spi_cs_n,
            spi_mosi     => spi_mosi,
            spi_miso     => spi_miso,

            m_axi_awaddr => open,
            m_axi_awprot => open,
            m_axi_awvalid => open,
            m_axi_awready => '0',
            m_axi_wdata => open,
            m_axi_wstrb => open,
            m_axi_wvalid => open,
            m_axi_wready => '0',
            m_axi_bresp => "00",
            m_axi_bvalid => '0',
            m_axi_bready => open,
            m_axi_araddr => open,
            m_axi_arprot => open,
            m_axi_arvalid => open,
            m_axi_arready => '0',
            m_axi_rdata => (others => '0'),
            m_axi_rresp => "00",
            m_axi_rvalid => '0',
            m_axi_rready => open,
            regs_i       => regs_i,
            regs_o       => regs_o,
            regs_wr_en_o => regs_wr_en_o
        );

    --------------------------------------------------------------------
    -- Behavioral register bank model
    --------------------------------------------------------------------
    p_register_bank : process(clk)
    begin
        if rising_edge(clk) then
            if rst_n = '0' then
                regs_i      <= (others => (others => '0'));
                write_count <= (others => 0);

                -- Preloaded read-only test register
                regs_i(16) <= x"12345678";
            else
                for i in 0 to C_REGISTER_COUNT-1 loop
                    if regs_wr_en_o(i) = '1' then
                        regs_i(i) <= regs_o(i);
                        write_count(i) <= write_count(i) + 1;
                    end if;
                end loop;
            end if;
        end if;
    end process;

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

        -- Bit-level driver for aborts, continuous SCLK and the final-write edge.
        procedure manual_frame(constant addr : natural;
                               constant rd : std_logic;
                               constant data : std_logic_vector(31 downto 0);
                               constant bits : positive;
                               variable result : out std_logic_vector(31 downto 0)) is
            variable frame : std_logic_vector(47 downto 0);
        begin
            manual_mode <= true;
            wait for 10*C_CLK_PERIOD;
            frame := std_logic_vector(to_unsigned(addr, 8)) & rd & "0000000" & data;
            result := (others => '0');
            manual_cs <= '0';
            for i in 0 to bits-1 loop
                manual_mosi <= frame(47-i);
                wait for C_SPI_OVR*C_CLK_PERIOD;
                manual_clk <= '1';
                wait for 1 ns;
                if i >= 16 then result := result(30 downto 0) & spi_miso; end if;
                if i /= bits-1 then
                    wait for C_SPI_OVR*C_CLK_PERIOD-1 ns;
                    manual_clk <= '0';
                end if;
            end loop;
            -- CS rises immediately after the final rising edge, without
            -- another falling SCLK: a completed write must still survive.
            manual_cs <= '1'; manual_clk <= '0';
            wait for 10*C_CLK_PERIOD;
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
        variable read_data : std_logic_vector(31 downto 0);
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

                check_equal(
                    regs_i(5),
                    std_logic_vector'(x"DEADBEEF"),
                    "Incorrect register content after SPI write"
                );

                check_equal(
                    write_count(5),
                    1,
                    "Expected exactly one register write"
                );

                -- Check that no other register was written
                for i in 0 to C_REGISTER_COUNT-1 loop
                    if i /= 5 then
                        check_equal(
                            write_count(i),
                            0,
                            "Unexpected write to register " &
                            integer'image(i)
                        );
                    end if;
                end loop;

            ------------------------------------------------------------
            -- Test 2: Single register read
            ------------------------------------------------------------
            elsif run("test_002_single_read") then
                spi_read(16, read_data);

                check_equal(
                    read_data,
                    std_logic_vector'(x"12345678"),
                    "Incorrect SPI read data"
                );

                -- A read transaction shall not generate any write
                for i in 0 to C_REGISTER_COUNT-1 loop
                    check_equal(
                        write_count(i),
                        0,
                        "Unexpected write during SPI read"
                    );
                end loop;

            ------------------------------------------------------------
            -- Test 3: Write and read back
            ------------------------------------------------------------
            elsif run("test_003_write_readback") then
                spi_write(5, x"DEADBEEF");

                check_equal(
                    regs_i(5),
                    std_logic_vector'(x"DEADBEEF"),
                    "Incorrect register content"
                );

                spi_read(5, read_data);

                check_equal(
                    read_data,
                    std_logic_vector'(x"DEADBEEF"),
                    "Incorrect SPI readback"
                );

                check_equal(
                    write_count(5),
                    1,
                    "Unexpected additional register write"
                );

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

                for addr in 0 to C_REGISTER_COUNT-1 loop
                    check_equal(
                        write_count(addr), 1,
                        "Expected exactly one write to register " & integer'image(addr)
                    );
                end loop;

                info("Starting read and verification phase: " &
                     integer'image(C_REGISTER_COUNT) & " registers");
                for addr in 0 to C_REGISTER_COUNT-1 loop
                    spi_read(addr, read_data);
                    check_equal(
                        read_data, register_pattern(addr),
                        "Incorrect SPI readback at register " & integer'image(addr)
                    );
                    if (addr+1) mod 16 = 0 or addr = C_REGISTER_COUNT-1 then
                        info("Read and verification progress: " & integer'image(addr+1) & "/" &
                             integer'image(C_REGISTER_COUNT));
                    end if;
                end loop;

                -- Reads must not generate any additional register writes.
                for addr in 0 to C_REGISTER_COUNT-1 loop
                    check_equal(
                        write_count(addr), 1,
                        "Unexpected write count after reading register " & integer'image(addr)
                    );
                end loop;
                info("All-register write/readback test completed");

            elsif run("test_005_abort_and_final_write_edge") then
                manual_frame(5, '0', x"DEADBEEF", 47, read_data);
                check_equal(write_count(5), 0);
                manual_frame(16, '1', x"00000000", 12, read_data);
                manual_frame(5, '0', x"CAFEBABE", 48, read_data);
                check_equal(write_count(5), 1);
                manual_frame(5, '1', x"00000000", 48, read_data);
                check_equal(read_data, std_logic_vector'(x"CAFEBABE"));
            elsif run("test_reset_clears_written_values") then
                spi_write(5, x"DEADBEEF");
                rst_n <= '0'; wait for 10*C_CLK_PERIOD;
                rst_n <= '1'; wait for 20*C_CLK_PERIOD;
                spi_read(5, read_data);
                check_equal(read_data, std_logic_vector'(x"00000000"));
                check_equal(write_count(5), 0);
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
                assert manual_mode or edge_count = 48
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
