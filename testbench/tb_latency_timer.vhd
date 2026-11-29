-------------------------------------------------------------------------------
-- Project : Real-Time Fault-Tolerant QEC Decoding (6_FPGA_QEC)
-- Module  : tb_latency_timer  (self-checking testbench)
--
-- Runs in Vivado XSim (Run Simulation -> Run Behavioral Simulation, then
-- "run all") or GHDL. Prints PASS/FAIL per check and a final summary.
-- Search the log for "TB RESULT".
--
-- Expected values are computed arithmetically from the stimulus (sum of round
-- gaps + stop latency, max of gaps), independent of the RTL implementation.
--
-- Test list
--   T1  Reset values (all registers 0, RUNNING=0)
--   T2  Back-to-back streaming: 400 rounds @ 1 round/cycle, 3-cycle stop latency
--   T3  Irregular gaps (DMA stalls): gaps 1,3,7,2,1 -> max 7
--   T4  Results frozen in DONE (extra synd_valid / stop_pulse ignored)
--   T5  CLEAR via AXI (AW+W same cycle), registers zeroed, re-armed
--   T6  stop_pulse while ARMED is ignored
--   T7  CLEAR with AW-before-W and W-before-AW, delayed BREADY / RREADY
--   T8  Writes to read-only register and CLEAR with WSTRB(0)=0 are ignored
--   T9  Live read while RUNNING: RUNNING=1, TOTAL increases, then exact total
--   T10 Stop on the same cycle as the last synd_valid (latency 0)
--   T11 Single synd_valid then stop (max_round_cycles stays 0)
--   T12 aresetn asserted mid-run clears everything
--   T13 Randomized: 3000 rounds with random gaps / long stalls
--   T14 Saturation (second DUT, G_CNT_WIDTH = 6 -> saturates at 63)
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_latency_timer is
end entity tb_latency_timer;

architecture sim of tb_latency_timer is

    constant C_CLK_PERIOD : time := 4 ns;   -- 250 MHz

    constant A_CTRL  : std_logic_vector(3 downto 0) := x"0";
    constant A_TOTAL : std_logic_vector(3 downto 0) := x"4";
    constant A_MAX   : std_logic_vector(3 downto 0) := x"8";
    constant A_RSVD  : std_logic_vector(3 downto 0) := x"C";

    -- AXI4-Lite master->slave / slave->master bundles
    type t_m2s is record
        awaddr  : std_logic_vector(3 downto 0);
        awvalid : std_logic;
        wdata   : std_logic_vector(31 downto 0);
        wstrb   : std_logic_vector(3 downto 0);
        wvalid  : std_logic;
        bready  : std_logic;
        araddr  : std_logic_vector(3 downto 0);
        arvalid : std_logic;
        rready  : std_logic;
    end record;

    type t_s2m is record
        awready : std_logic;
        wready  : std_logic;
        bresp   : std_logic_vector(1 downto 0);
        bvalid  : std_logic;
        arready : std_logic;
        rdata   : std_logic_vector(31 downto 0);
        rresp   : std_logic_vector(1 downto 0);
        rvalid  : std_logic;
    end record;

    constant C_M2S_IDLE : t_m2s := (
        awaddr => (others => '0'), awvalid => '0',
        wdata  => (others => '0'), wstrb   => (others => '0'), wvalid => '0',
        bready => '0',
        araddr => (others => '0'), arvalid => '0', rready => '0');

    type int_array is array (natural range <>) of positive;

    signal clk      : std_logic := '0';
    signal aresetn  : std_logic := '0';
    signal sim_done : boolean   := false;
    signal cyc      : natural   := 0;      -- free-running cycle counter

    -- DUT 1 (32-bit, production configuration)
    signal sv1, sp1 : std_logic := '0';
    signal run1     : std_logic;
    signal m1       : t_m2s := C_M2S_IDLE;
    signal s1       : t_s2m;

    -- DUT 2 (6-bit, saturation test only)
    signal sv2, sp2 : std_logic := '0';
    signal run2     : std_logic;
    signal m2       : t_m2s := C_M2S_IDLE;
    signal s2       : t_s2m;

    shared variable errors : natural := 0;
    shared variable checks : natural := 0;

begin

    ---------------------------------------------------------------------------
    -- Clock / cycle counter
    ---------------------------------------------------------------------------
    clk <= not clk after C_CLK_PERIOD / 2 when not sim_done else '0';

    p_cyc : process (clk)
    begin
        if rising_edge(clk) then
            cyc <= cyc + 1;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- DUTs
    ---------------------------------------------------------------------------
    dut1 : entity work.latency_timer
        generic map (G_CNT_WIDTH => 32)
        port map (
            aclk => clk, aresetn => aresetn,
            synd_valid => sv1, stop_pulse => sp1, timer_running => run1,
            s_axi_lite_awaddr  => m1.awaddr,  s_axi_lite_awprot => "000",
            s_axi_lite_awvalid => m1.awvalid, s_axi_lite_awready => s1.awready,
            s_axi_lite_wdata   => m1.wdata,   s_axi_lite_wstrb   => m1.wstrb,
            s_axi_lite_wvalid  => m1.wvalid,  s_axi_lite_wready  => s1.wready,
            s_axi_lite_bresp   => s1.bresp,   s_axi_lite_bvalid  => s1.bvalid,
            s_axi_lite_bready  => m1.bready,
            s_axi_lite_araddr  => m1.araddr,  s_axi_lite_arprot  => "000",
            s_axi_lite_arvalid => m1.arvalid, s_axi_lite_arready => s1.arready,
            s_axi_lite_rdata   => s1.rdata,   s_axi_lite_rresp   => s1.rresp,
            s_axi_lite_rvalid  => s1.rvalid,  s_axi_lite_rready  => m1.rready);

    dut2 : entity work.latency_timer
        generic map (G_CNT_WIDTH => 6)
        port map (
            aclk => clk, aresetn => aresetn,
            synd_valid => sv2, stop_pulse => sp2, timer_running => run2,
            s_axi_lite_awaddr  => m2.awaddr,  s_axi_lite_awprot => "000",
            s_axi_lite_awvalid => m2.awvalid, s_axi_lite_awready => s2.awready,
            s_axi_lite_wdata   => m2.wdata,   s_axi_lite_wstrb   => m2.wstrb,
            s_axi_lite_wvalid  => m2.wvalid,  s_axi_lite_wready  => s2.wready,
            s_axi_lite_bresp   => s2.bresp,   s_axi_lite_bvalid  => s2.bvalid,
            s_axi_lite_bready  => m2.bready,
            s_axi_lite_araddr  => m2.araddr,  s_axi_lite_arprot  => "000",
            s_axi_lite_arvalid => m2.arvalid, s_axi_lite_arready => s2.arready,
            s_axi_lite_rdata   => s2.rdata,   s_axi_lite_rresp   => s2.rresp,
            s_axi_lite_rvalid  => s2.rvalid,  s_axi_lite_rready  => m2.rready);

    ---------------------------------------------------------------------------
    -- Stimulus and checking
    ---------------------------------------------------------------------------
    p_stim : process

        procedure tick (n : natural := 1) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
        end procedure;

        procedure check (name : string; got, exp : natural) is
        begin
            checks := checks + 1;
            if got = exp then
                report "PASS  " & name & " = " & integer'image(got);
            else
                errors := errors + 1;
                report "FAIL  " & name & " : got " & integer'image(got) &
                       ", expected " & integer'image(exp) severity error;
            end if;
        end procedure;

        procedure check_true (name : string; cond : boolean) is
        begin
            checks := checks + 1;
            if cond then
                report "PASS  " & name;
            else
                errors := errors + 1;
                report "FAIL  " & name severity error;
            end if;
        end procedure;

        -- AXI4-Lite write. mode 0: AW+W together, 1: AW first, 2: W first.
        procedure axi_write (signal m : out t_m2s; signal s : in t_s2m;
                             addr : std_logic_vector(3 downto 0);
                             data : std_logic_vector(31 downto 0);
                             strb : std_logic_vector(3 downto 0) := "1111";
                             mode : natural := 0;
                             bready_delay : natural := 0) is
            variable aw_done, w_done : boolean := false;
            variable aw_act, w_act   : boolean := false;
        begin
            m.awaddr <= addr; m.wdata <= data; m.wstrb <= strb;
            m.bready <= '0';
            aw_act := (mode = 0 or mode = 1);
            w_act  := (mode = 0 or mode = 2);
            if aw_act then m.awvalid <= '1'; end if;
            if w_act  then m.wvalid  <= '1'; end if;
            loop
                tick;
                if aw_act and s.awready = '1' then
                    aw_done := true; aw_act := false; m.awvalid <= '0';
                end if;
                if w_act and s.wready = '1' then
                    w_done := true; w_act := false; m.wvalid <= '0';
                end if;
                -- release the second channel one cycle after the first
                if mode = 1 and aw_done and not w_done and not w_act then
                    w_act := true; m.wvalid <= '1';
                end if;
                if mode = 2 and w_done and not aw_done and not aw_act then
                    aw_act := true; m.awvalid <= '1';
                end if;
                exit when aw_done and w_done;
            end loop;
            tick(bready_delay);
            m.bready <= '1';
            loop
                tick;
                exit when s.bvalid = '1';
            end loop;
            m.bready <= '0';
            checks := checks + 1;
            if s.bresp /= "00" then
                errors := errors + 1;
                report "FAIL  BRESP not OKAY" severity error;
            end if;
        end procedure;

        procedure axi_read (signal m : out t_m2s; signal s : in t_s2m;
                            addr : std_logic_vector(3 downto 0);
                            data : out natural;
                            rready_delay : natural := 0) is
        begin
            m.araddr <= addr; m.arvalid <= '1'; m.rready <= '0';
            loop
                tick;
                exit when s.arready = '1';
            end loop;
            m.arvalid <= '0';
            tick(rready_delay);
            m.rready <= '1';
            loop
                tick;
                exit when s.rvalid = '1';
            end loop;
            m.rready <= '0';
            data := to_integer(unsigned(s.rdata(30 downto 0)));  -- tb values < 2^31
            if s.rdata(31) = '1' then
                errors := errors + 1;
                report "FAIL  unexpected rdata(31)=1" severity error;
            end if;
            if s.rresp /= "00" then
                errors := errors + 1;
                report "FAIL  RRESP not OKAY" severity error;
            end if;
        end procedure;

        -- Drive one decoding run:
        --   first synd_valid, then one synd_valid every gaps(i) cycles,
        --   stop_pulse 'stop_lat' cycles after the last synd_valid.
        -- Returns the expected total / max computed from the stimulus.
        procedure drive_run (signal sv, sp : out std_logic;
                             gaps : int_array; stop_lat : natural;
                             exp_total, exp_max : out natural) is
            variable tot, mx : natural := 0;
        begin
            tick; sv <= '1';                       -- first round
            for i in gaps'range loop
                tick; sv <= '0';
                tick(gaps(i) - 1);
                sv <= '1';
                tot := tot + gaps(i);
                if gaps(i) > mx then mx := gaps(i); end if;
            end loop;
            if stop_lat = 0 then
                sp <= '1';                         -- same cycle as last round
                tick; sv <= '0'; sp <= '0';
            else
                tick; sv <= '0';
                tick(stop_lat - 1);
                sp <= '1';
                tick; sp <= '0';
            end if;
            exp_total := tot + stop_lat;
            exp_max   := mx;
        end procedure;

        procedure do_clear (mode : natural := 0) is
        begin
            axi_write(m1, s1, A_CTRL, x"00000001", "1111", mode);
            tick(2);
        end procedure;

        procedure expect_regs (tag : string; t, mx, st : natural) is
            variable v : natural;
        begin
            axi_read(m1, s1, A_TOTAL, v); check(tag & " total_cycles", v, t);
            axi_read(m1, s1, A_MAX,   v); check(tag & " max_round_cycles", v, mx);
            axi_read(m1, s1, A_CTRL,  v); check(tag & " ctrl_status", v, st);
        end procedure;

        variable v, v2       : natural;
        variable et, em      : natural;
        variable t_start     : natural;
        variable seed1       : positive := 20261120;
        variable seed2       : positive := 6;
        variable r           : real;
        variable rnd_gaps    : int_array(0 to 2998);
        variable stream400   : int_array(0 to 398) := (others => 1);

    begin
        report "==== tb_latency_timer start ====";
        aresetn <= '0';
        tick(5);
        aresetn <= '1';
        tick(2);

        -- T1 -----------------------------------------------------------------
        report "---- T1 reset values";
        expect_regs("T1", 0, 0, 0);
        axi_read(m1, s1, A_RSVD, v); check("T1 reserved reg", v, 0);

        -- T2 -----------------------------------------------------------------
        report "---- T2 400 rounds back-to-back, stop latency 3";
        drive_run(sv1, sp1, stream400, 3, et, em);
        check("T2 expected total (stimulus)", et, 402);
        expect_regs("T2", et, 1, 0);

        -- T3 / T4 ------------------------------------------------------------
        report "---- T3 irregular gaps";
        do_clear;
        drive_run(sv1, sp1, (1, 3, 7, 2, 1), 4, et, em);
        check("T3 expected total (stimulus)", et, 18);
        check("T3 expected max (stimulus)", em, 7);
        expect_regs("T3", et, em, 0);

        report "---- T4 results frozen after stop";
        drive_run(sv1, sp1, (20, 30), 5, v, v2);   -- must be ignored
        expect_regs("T4", et, em, 0);

        -- T5 -----------------------------------------------------------------
        report "---- T5 CLEAR (AW+W same cycle)";
        do_clear(0);
        expect_regs("T5", 0, 0, 0);
        drive_run(sv1, sp1, (2, 2, 9), 1, et, em);
        expect_regs("T5 rerun", et, em, 0);

        -- T6 -----------------------------------------------------------------
        report "---- T6 stop_pulse while armed is ignored";
        do_clear;
        tick; sp1 <= '1'; tick; sp1 <= '0'; tick(3);
        expect_regs("T6", 0, 0, 0);
        drive_run(sv1, sp1, (5, 1), 2, et, em);
        expect_regs("T6 run after stray stop", et, em, 0);

        -- T7 -----------------------------------------------------------------
        report "---- T7 CLEAR with AW-first / W-first, slow BREADY/RREADY";
        axi_write(m1, s1, A_CTRL, x"00000001", "1111", 1, 3);
        tick(2);
        axi_read(m1, s1, A_TOTAL, v, 4); check("T7 AW-first clear total", v, 0);
        drive_run(sv1, sp1, (4, 6), 2, et, em);
        axi_read(m1, s1, A_TOTAL, v, 2); check("T7 total (slow rready)", v, et);
        axi_write(m1, s1, A_CTRL, x"00000001", "1111", 2, 5);
        tick(2);
        expect_regs("T7 W-first clear", 0, 0, 0);

        -- T8 -----------------------------------------------------------------
        report "---- T8 ignored writes";
        drive_run(sv1, sp1, (3, 3, 3), 3, et, em);
        axi_write(m1, s1, A_TOTAL, x"0000ABCD");           -- read-only reg
        axi_write(m1, s1, A_MAX,   x"00001234");           -- read-only reg
        axi_write(m1, s1, A_CTRL,  x"00000001", "0000");   -- strobe off
        axi_write(m1, s1, A_CTRL,  x"00000002");           -- bit0 = 0
        tick(2);
        expect_regs("T8", et, em, 0);

        -- T9 -----------------------------------------------------------------
        report "---- T9 live read while running";
        do_clear;
        tick; sv1 <= '1'; t_start := cyc;
        tick; sv1 <= '0';
        axi_read(m1, s1, A_CTRL, v);  check("T9 RUNNING bit set", v, 2);
        check_true("T9 timer_running port high", run1 = '1');
        axi_read(m1, s1, A_TOTAL, v);
        axi_read(m1, s1, A_TOTAL, v2);
        check_true("T9 total increasing while running (" &
                   integer'image(v) & " -> " & integer'image(v2) & ")", v2 > v);
        sv1 <= '1'; tick; sv1 <= '0';
        tick(10);
        sp1 <= '1'; et := cyc - t_start; tick; sp1 <= '0';
        tick(2);
        axi_read(m1, s1, A_TOTAL, v); check("T9 total (cycle-stamped)", v, et);
        axi_read(m1, s1, A_CTRL,  v); check("T9 RUNNING bit clear", v, 0);
        check_true("T9 timer_running port low", run1 = '0');

        -- T10 / T11 ----------------------------------------------------------
        report "---- T10 stop on same cycle as last round";
        do_clear;
        drive_run(sv1, sp1, (2, 5, 1), 0, et, em);
        check("T10 expected total (stimulus)", et, 8);
        expect_regs("T10", et, em, 0);

        report "---- T11 single round then stop";
        do_clear;
        tick; sv1 <= '1'; tick; sv1 <= '0';
        tick(6); sp1 <= '1'; tick; sp1 <= '0';
        tick(2);
        expect_regs("T11", 7, 0, 0);

        -- T12 ----------------------------------------------------------------
        report "---- T12 reset mid-run";
        do_clear;
        tick; sv1 <= '1'; tick; sv1 <= '0';
        tick(20);
        aresetn <= '0'; tick(2); aresetn <= '1'; tick(2);
        expect_regs("T12", 0, 0, 0);
        drive_run(sv1, sp1, (1, 1, 2), 1, et, em);
        expect_regs("T12 run after reset", et, em, 0);

        -- T13 ----------------------------------------------------------------
        report "---- T13 randomized 3000 rounds";
        do_clear;
        for i in rnd_gaps'range loop
            uniform(seed1, seed2, r);
            if r < 0.80 then
                rnd_gaps(i) := 1;                                  -- streaming
            elsif r < 0.995 then
                uniform(seed1, seed2, r);
                rnd_gaps(i) := 2 + integer(trunc(r * 14.0));       -- short stall
            else
                uniform(seed1, seed2, r);
                rnd_gaps(i) := 50 + integer(trunc(r * 200.0));     -- long stall
            end if;
        end loop;
        drive_run(sv1, sp1, rnd_gaps, 5, et, em);
        report "T13 stimulus: expected total=" & integer'image(et) &
               " max=" & integer'image(em);
        expect_regs("T13", et, em, 0);

        -- T14 ----------------------------------------------------------------
        report "---- T14 saturation (6-bit DUT, max 63)";
        drive_run(sv2, sp2, (2, 70), 5, et, em);     -- total 77, max 70
        axi_read(m2, s2, A_TOTAL, v); check("T14 total saturates", v, 63);
        axi_read(m2, s2, A_MAX,   v); check("T14 max saturates", v, 63);
        axi_write(m2, s2, A_CTRL, x"00000001");
        tick(2);
        drive_run(sv2, sp2, (10, 20), 3, et, em);    -- 33 / 20, no saturation
        axi_read(m2, s2, A_TOTAL, v); check("T14 total after clear", v, et);
        axi_read(m2, s2, A_MAX,   v); check("T14 max after clear", v, em);

        -- Summary ------------------------------------------------------------
        tick(5);
        if errors = 0 then
            report "TB RESULT: ALL " & integer'image(checks) & " CHECKS PASSED";
        else
            report "TB RESULT: " & integer'image(errors) & " FAILURES out of " &
                   integer'image(checks) & " checks" severity failure;
        end if;
        sim_done <= true;
        wait;
    end process p_stim;

end architecture sim;
