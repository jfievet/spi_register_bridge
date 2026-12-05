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
    constant C_SPI_OVR         : positive := 4;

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
    signal aw_delay, w_delay, ar_delay, b_delay, r_delay : natural := 0;
    signal write_resp, read_resp : std_logic_vector(1 downto 0) := "00";
    signal aw_cycles, w_cycles, ar_cycles : natural := 0;
    signal aw_held, w_held, read_held : boolean := false;
    signal read_count : natural := 0;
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
        generic map (G_REGISTER_COUNT => C_REGISTER_COUNT, G_AXI_LITE_MODE => true)
        port map (
            clk          => clk,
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
            regs_i       => regs_i,
            regs_o       => open,
            regs_wr_en_o => open
        );

    --------------------------------------------------------------------
    -- Behavioral register bank model
    --------------------------------------------------------------------
    -- Independent slave model: all five channel delays are configurable.
    m_axi_awready <= '1' when not aw_held and aw_cycles >= aw_delay and m_axi_bvalid = '0' else '0';
    m_axi_wready <= '1' when not w_held and w_cycles >= w_delay and m_axi_bvalid = '0' else '0';
    m_axi_arready <= '1' when not read_held and ar_cycles >= ar_delay else '0';
    p_axi_slave : process(clk)
        variable address : natural := 0;
        variable data : std_logic_vector(31 downto 0);
        variable b_timer, r_timer : integer := -1;
        variable committed : boolean := false;
    begin
        if rising_edge(clk) then
            regs_wr_en_o <= (others => '0');
            if rst_n = '0' then
                regs_i <= (others => (others => '0')); regs_i(16) <= x"12345678";
                regs_o <= (others => (others => '0')); write_count <= (others => 0);
                aw_held <= false; w_held <= false; read_held <= false;
                aw_cycles <= 0; w_cycles <= 0; ar_cycles <= 0;
                m_axi_bvalid <= '0'; m_axi_rvalid <= '0';
                m_axi_bresp <= "00"; m_axi_rresp <= "00"; m_axi_rdata <= (others => '0');
                b_timer := -1; r_timer := -1; committed := false; read_count <= 0;
            else
                if m_axi_awvalid = '1' and not aw_held then
                    if m_axi_awready = '1' then
                        check_equal(m_axi_awaddr(31 downto 10), std_logic_vector'(21 downto 0 => '0'));
                        check_equal(m_axi_awaddr(1 downto 0), std_logic_vector'("00"));
                        check_equal(m_axi_awprot, std_logic_vector'("000"));
                        address := to_integer(unsigned(m_axi_awaddr(9 downto 2)));
                        aw_held <= true;
                    else aw_cycles <= aw_cycles + 1; end if;
                end if;
                if m_axi_wvalid = '1' and not w_held then
                    if m_axi_wready = '1' then
                        check_equal(m_axi_wstrb, std_logic_vector'("1111"));
                        data := m_axi_wdata; w_held <= true;
                    else w_cycles <= w_cycles + 1; end if;
                end if;
                if aw_held and w_held and not committed then
                    if write_resp = "00" then
                        regs_i(address) <= data; regs_o(address) <= data;
                        regs_wr_en_o(address) <= '1'; write_count(address) <= write_count(address)+1;
                    end if;
                    committed := true; b_timer := b_delay; m_axi_bresp <= write_resp;
                elsif b_timer = 0 then
                    m_axi_bvalid <= '1'; b_timer := -1;
                elsif b_timer > 0 then b_timer := b_timer-1;
                end if;
                if m_axi_bvalid = '1' and m_axi_bready = '1' then
                    m_axi_bvalid <= '0'; aw_held <= false; w_held <= false;
                    aw_cycles <= 0; w_cycles <= 0; committed := false;
                end if;
                if m_axi_arvalid = '1' and not read_held then
                    if m_axi_arready = '1' then
                        check_equal(m_axi_araddr(31 downto 10), std_logic_vector'(21 downto 0 => '0'));
                        check_equal(m_axi_araddr(1 downto 0), std_logic_vector'("00"));
                        check_equal(m_axi_arprot, std_logic_vector'("000"));
                        m_axi_rdata <= regs_i(to_integer(unsigned(m_axi_araddr(9 downto 2))));
                        m_axi_rresp <= read_resp; read_held <= true; r_timer := r_delay;
                        read_count <= read_count+1;
                    else ar_cycles <= ar_cycles+1; end if;
                elsif r_timer = 0 then
                    m_axi_rvalid <= '1'; r_timer := -1;
                elsif r_timer > 0 then r_timer := r_timer-1;
                end if;
                if m_axi_rvalid = '1' and m_axi_rready = '1' then
                    m_axi_rvalid <= '0'; read_held <= false; ar_cycles <= 0;
                end if;
            end if;
        end if;
    end process;

    channel_monitor : process(clk)
        variable aw_stalled, w_stalled, ar_stalled : boolean := false;
        variable aw, wd, ar : std_logic_vector(31 downto 0);
    begin
        if rising_edge(clk) then
            if rst_n = '0' then
                aw_stalled := false; w_stalled := false; ar_stalled := false;
            else
                if aw_stalled then
                    check_equal(m_axi_awvalid, '1'); check_equal(m_axi_awaddr, aw);
                end if;
                if w_stalled then
                    check_equal(m_axi_wvalid, '1'); check_equal(m_axi_wdata, wd);
                end if;
                if ar_stalled then
                    check_equal(m_axi_arvalid, '1'); check_equal(m_axi_araddr, ar);
                end if;
                aw_stalled := m_axi_awvalid = '1' and m_axi_awready = '0';
                w_stalled := m_axi_wvalid = '1' and m_axi_wready = '0';
                ar_stalled := m_axi_arvalid = '1' and m_axi_arready = '0';
                aw := m_axi_awaddr; wd := m_axi_wdata; ar := m_axi_araddr;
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
        variable saw_data, saw_zero : boolean := false;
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

            elsif run("test_abort_and_final_write_edge") then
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

            elsif run("test_005_independent_write_channels") then
                aw_delay <= 8; w_delay <= 0;
                spi_write(3, x"11223344");
                wait for 20*C_CLK_PERIOD;
                aw_delay <= 0; w_delay <= 8;
                spi_write(4, x"55667788");
                wait for 20*C_CLK_PERIOD;
                spi_read(3, read_data); check_equal(read_data, std_logic_vector'(x"11223344"));
                spi_read(4, read_data); check_equal(read_data, std_logic_vector'(x"55667788"));
                check_equal(write_count(3), 1); check_equal(write_count(4), 1);
            elsif run("test_006_response_errors") then
                read_resp <= "10";
                spi_read(16, read_data); check_equal(read_data, std_logic_vector'(x"00000000"));
                read_resp <= "11";
                spi_read(16, read_data); check_equal(read_data, std_logic_vector'(x"00000000"));
                read_resp <= "00"; write_resp <= "10";
                spi_write(5, x"DEADBEEF");
                spi_read(5, read_data); check_equal(read_data, std_logic_vector'(x"00000000"));
                write_resp <= "00";
                spi_write(5, x"CAFEBABE"); spi_read(5, read_data);
                check_equal(read_data, std_logic_vector'(x"CAFEBABE"));
            elsif run("test_007_late_response_next_frame") then
                r_delay <= 600;
                spi_read(16, read_data); check_equal(read_data, std_logic_vector'(x"00000000"));
                r_delay <= 0;
                spi_read(5, read_data); check_equal(read_data, std_logic_vector'(x"00000000"));
                wait for 1000*C_CLK_PERIOD;
                spi_read(16, read_data); check_equal(read_data, std_logic_vector'(x"12345678"));
            elsif run("test_008_queued_writes") then
                b_delay <= 1000;
                spi_write(3, x"11223344"); spi_write(4, x"55667788");
                b_delay <= 0;
                wait for 1500*C_CLK_PERIOD;
                check_equal(write_count(3), 1); check_equal(write_count(4), 1);
                spi_read(3, read_data); check_equal(read_data, std_logic_vector'(x"11223344"));
                spi_read(4, read_data); check_equal(read_data, std_logic_vector'(x"55667788"));
            elsif run("test_read_deadline_continuous_sclk") then
                for delay in 0 to 20 loop
                    r_delay <= delay;
                    manual_frame(16, '1', x"00000000", 48, read_data);
                    if read_data = x"12345678" then saw_data := true;
                    elsif read_data = x"00000000" then saw_zero := true;
                    else check(false, "Late read produced a partial word"); end if;
                end loop;
                check(saw_data, "No response arrived within the budget");
                check(saw_zero, "Delay sweep did not exceed the budget");
            elsif run("test_reset_during_axi_read") then
                r_delay <= 1000;
                manual_frame(16, '1', x"00000000", 48, read_data);
                rst_n <= '0'; wait for 10*C_CLK_PERIOD;
                rst_n <= '1'; r_delay <= 0; wait for 20*C_CLK_PERIOD;
                manual_frame(16, '1', x"00000000", 48, read_data);
                check_equal(read_data, std_logic_vector'(x"12345678"));
            elsif run("test_stale_queued_read") then
                b_delay <= 1200;
                manual_frame(5, '0', x"CAFEBABE", 48, read_data);
                manual_frame(16, '1', x"00000000", 48, read_data);
                check_equal(read_data, std_logic_vector'(x"00000000"));
                b_delay <= 0; wait for 1300*C_CLK_PERIOD;
                manual_frame(5, '1', x"00000000", 48, read_data);
                check_equal(read_data, std_logic_vector'(x"CAFEBABE"));
            elsif run("test_009_bounded_read_delays") then
                ar_delay <= 1; r_delay <= 1;
                spi_read(16, read_data); check_equal(read_data, std_logic_vector'(x"12345678"));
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
