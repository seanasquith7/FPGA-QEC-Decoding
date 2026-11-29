-------------------------------------------------------------------------------
-- Project : Real-Time Fault-Tolerant QEC Decoding (6_FPGA_QEC)
-- Module  : latency_timer
-- Target  : RFSoC 4x2 (xczu48dr-ffvg1517-2-e), AMD Vivado
-- Clock   : aclk = 250 MHz (same domain as decoding pipeline and AXI4-Lite)
--
-- Description
--   Hardware latency timer for the FPGA decoding pipeline.
--     * total_cycles     : clock cycles from the FIRST synd_valid pulse
--                          (syndrome receiver) to stop_pulse (Pauli-frame
--                          accumulator).
--     * max_round_cycles : worst-case number of cycles between two
--                          consecutive accepted syndrome rounds
--                          (consecutive synd_valid pulses).
--   Registers are exposed to the PS (PYNQ / Automatic Validator) via AXI4-Lite.
--
-- Timing definitions (cycle t = clock period ending at a rising edge)
--   first synd_valid at cycle t0, stop_pulse at cycle t1:
--       total_cycles = t1 - t0
--   synd_valid pulses at cycles t(k-1), t(k):
--       round gap    = t(k) - t(k-1)   (back-to-back pulses -> 1)
--       max_round_cycles = max over all gaps in the run (0 if < 2 pulses)
--
-- Operating states
--   ARMED   : after reset or CLEAR. Waits for first synd_valid.
--   RUNNING : counting. stop_pulse ends the run.
--   DONE    : results frozen. synd_valid / stop_pulse ignored until CLEAR.
--   stop_pulse while ARMED is ignored.
--   Counters saturate at all-ones (2^32-1 cycles = ~17.2 s @ 250 MHz).
--
-- AXI4-Lite register map (byte offsets, 32-bit registers)
--   0x00 CTRL_STATUS  [0] CLEAR   W   write 1 -> zero counters, re-arm timer
--                                     (self-clearing, always reads 0)
--                     [1] RUNNING R   1 while timer is counting
--   0x04 TOTAL_CYCLES      R   total_cycles
--   0x08 MAX_ROUND_CYCLES  R   max_round_cycles
--   0x0C reserved          R   reads 0
--   All responses are OKAY. Writes to read-only registers are ignored.
--
-- Notes
--   * Written in VHDL-93 so it can be used directly as a Vivado block-design
--     "Module Reference" (VHDL-2008 top files are not accepted there).
--   * aresetn is synchronous, active-low (AXI convention).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity latency_timer is
    generic (
        G_CNT_WIDTH        : integer := 32;  -- counter width (1..32). Keep 32
                                             -- for hardware; smaller values are
                                             -- only for testing saturation.
        C_S_AXI_ADDR_WIDTH : integer := 4;
        C_S_AXI_DATA_WIDTH : integer := 32
    );
    port (
        aclk                : in  std_logic;
        aresetn             : in  std_logic;

        -- Pipeline event inputs (single-cycle pulses, aclk domain)
        synd_valid          : in  std_logic;  -- from syndrome receiver
        stop_pulse          : in  std_logic;  -- from Pauli-frame accumulator

        -- Optional debug output (ILA / LED). Leave unconnected if unused.
        timer_running       : out std_logic;

        -- AXI4-Lite slave
        s_axi_lite_awaddr   : in  std_logic_vector(C_S_AXI_ADDR_WIDTH-1 downto 0);
        s_axi_lite_awprot   : in  std_logic_vector(2 downto 0);
        s_axi_lite_awvalid  : in  std_logic;
        s_axi_lite_awready  : out std_logic;
        s_axi_lite_wdata    : in  std_logic_vector(C_S_AXI_DATA_WIDTH-1 downto 0);
        s_axi_lite_wstrb    : in  std_logic_vector((C_S_AXI_DATA_WIDTH/8)-1 downto 0);
        s_axi_lite_wvalid   : in  std_logic;
        s_axi_lite_wready   : out std_logic;
        s_axi_lite_bresp    : out std_logic_vector(1 downto 0);
        s_axi_lite_bvalid   : out std_logic;
        s_axi_lite_bready   : in  std_logic;
        s_axi_lite_araddr   : in  std_logic_vector(C_S_AXI_ADDR_WIDTH-1 downto 0);
        s_axi_lite_arprot   : in  std_logic_vector(2 downto 0);
        s_axi_lite_arvalid  : in  std_logic;
        s_axi_lite_arready  : out std_logic;
        s_axi_lite_rdata    : out std_logic_vector(C_S_AXI_DATA_WIDTH-1 downto 0);
        s_axi_lite_rresp    : out std_logic_vector(1 downto 0);
        s_axi_lite_rvalid   : out std_logic;
        s_axi_lite_rready   : in  std_logic
    );
end entity latency_timer;

architecture rtl of latency_timer is

    ---------------------------------------------------------------------------
    -- Vivado IP-integrator interface hints (clock/reset association)
    ---------------------------------------------------------------------------
    attribute X_INTERFACE_INFO      : string;
    attribute X_INTERFACE_PARAMETER : string;
    attribute X_INTERFACE_INFO      of aclk    : signal is "xilinx.com:signal:clock:1.0 aclk CLK";
    attribute X_INTERFACE_PARAMETER of aclk    : signal is "ASSOCIATED_BUSIF s_axi_lite, ASSOCIATED_RESET aresetn";
    attribute X_INTERFACE_INFO      of aresetn : signal is "xilinx.com:signal:reset:1.0 aresetn RST";
    attribute X_INTERFACE_PARAMETER of aresetn : signal is "POLARITY ACTIVE_LOW";

    ---------------------------------------------------------------------------
    -- Register offsets (word index = addr[3:2])
    ---------------------------------------------------------------------------
    constant C_REG_CTRL_STATUS : std_logic_vector(1 downto 0) := "00";
    constant C_REG_TOTAL       : std_logic_vector(1 downto 0) := "01";
    constant C_REG_MAX_ROUND   : std_logic_vector(1 downto 0) := "10";

    constant C_CNT_MAX : unsigned(G_CNT_WIDTH-1 downto 0) := (others => '1');

    -- Saturating increment
    function sat_inc (x : unsigned) return unsigned is
    begin
        if x = C_CNT_MAX then
            return x;
        else
            return x + 1;
        end if;
    end function;

    ---------------------------------------------------------------------------
    -- Timer core
    ---------------------------------------------------------------------------
    signal running      : std_logic := '0';
    signal done         : std_logic := '0';
    signal total_cnt    : unsigned(G_CNT_WIDTH-1 downto 0) := (others => '0');
    signal gap_cnt      : unsigned(G_CNT_WIDTH-1 downto 0) := (others => '0');
    signal max_round    : unsigned(G_CNT_WIDTH-1 downto 0) := (others => '0');
    signal clear_pulse  : std_logic := '0';

    ---------------------------------------------------------------------------
    -- AXI4-Lite
    ---------------------------------------------------------------------------
    signal aw_full      : std_logic := '0';
    signal w_full       : std_logic := '0';
    signal aw_addr_q    : std_logic_vector(C_S_AXI_ADDR_WIDTH-1 downto 0) := (others => '0');
    signal w_data_q     : std_logic_vector(C_S_AXI_DATA_WIDTH-1 downto 0) := (others => '0');
    signal w_strb_q     : std_logic_vector((C_S_AXI_DATA_WIDTH/8)-1 downto 0) := (others => '0');
    signal bvalid_r     : std_logic := '0';
    signal rvalid_r     : std_logic := '0';
    signal rdata_r      : std_logic_vector(C_S_AXI_DATA_WIDTH-1 downto 0) := (others => '0');

    signal awready_i    : std_logic;
    signal wready_i     : std_logic;
    signal arready_i    : std_logic;

begin

    ---------------------------------------------------------------------------
    -- Timer core
    ---------------------------------------------------------------------------
    p_timer : process (aclk)
    begin
        if rising_edge(aclk) then
            if aresetn = '0' or clear_pulse = '1' then
                running   <= '0';
                done      <= '0';
                total_cnt <= (others => '0');
                gap_cnt   <= (others => '0');
                max_round <= (others => '0');

            elsif running = '0' and done = '0' then
                -- ARMED: first accepted syndrome round starts the run
                if synd_valid = '1' then
                    total_cnt <= (others => '0');
                    gap_cnt   <= (others => '0');
                    max_round <= (others => '0');
                    if stop_pulse = '1' then      -- degenerate start==stop
                        done    <= '1';
                    else
                        running <= '1';
                    end if;
                end if;

            elsif running = '1' then
                -- RUNNING
                total_cnt <= sat_inc(total_cnt);

                if synd_valid = '1' then
                    -- gap for this round = gap_cnt + 1.
                    -- (gap_cnt + 1 > max_round) <=> (gap_cnt >= max_round),
                    -- also under saturation; this keeps the compare off the
                    -- adder output for timing.
                    if gap_cnt >= max_round then
                        max_round <= sat_inc(gap_cnt);
                    end if;
                    gap_cnt <= (others => '0');
                else
                    gap_cnt <= sat_inc(gap_cnt);
                end if;

                if stop_pulse = '1' then
                    running <= '0';
                    done    <= '1';
                end if;
            end if;
            -- DONE: hold all values until CLEAR or reset
        end if;
    end process p_timer;

    timer_running <= running;

    ---------------------------------------------------------------------------
    -- AXI4-Lite write channel
    --   AW and W may arrive in any order / same cycle. Each is captured into a
    --   holding register; once both are held the write is performed and a
    --   single OKAY response is issued.
    ---------------------------------------------------------------------------
    awready_i <= (not aw_full) and (not bvalid_r);
    wready_i  <= (not w_full)  and (not bvalid_r);

    s_axi_lite_awready <= awready_i;
    s_axi_lite_wready  <= wready_i;
    s_axi_lite_bvalid  <= bvalid_r;
    s_axi_lite_bresp   <= "00";

    p_axi_write : process (aclk)
    begin
        if rising_edge(aclk) then
            if aresetn = '0' then
                aw_full     <= '0';
                w_full      <= '0';
                bvalid_r    <= '0';
                clear_pulse <= '0';
                aw_addr_q   <= (others => '0');
                w_data_q    <= (others => '0');
                w_strb_q    <= (others => '0');
            else
                clear_pulse <= '0';

                if bvalid_r = '1' and s_axi_lite_bready = '1' then
                    bvalid_r <= '0';
                end if;

                if s_axi_lite_awvalid = '1' and awready_i = '1' then
                    aw_full   <= '1';
                    aw_addr_q <= s_axi_lite_awaddr;
                end if;

                if s_axi_lite_wvalid = '1' and wready_i = '1' then
                    w_full   <= '1';
                    w_data_q <= s_axi_lite_wdata;
                    w_strb_q <= s_axi_lite_wstrb;
                end if;

                if aw_full = '1' and w_full = '1' then
                    aw_full  <= '0';
                    w_full   <= '0';
                    bvalid_r <= '1';
                    if aw_addr_q(3 downto 2) = C_REG_CTRL_STATUS and
                       w_strb_q(0) = '1' and w_data_q(0) = '1' then
                        clear_pulse <= '1';
                    end if;
                end if;
            end if;
        end if;
    end process p_axi_write;

    ---------------------------------------------------------------------------
    -- AXI4-Lite read channel (registered, 1-cycle latency)
    ---------------------------------------------------------------------------
    arready_i <= not rvalid_r;

    s_axi_lite_arready <= arready_i;
    s_axi_lite_rvalid  <= rvalid_r;
    s_axi_lite_rdata   <= rdata_r;
    s_axi_lite_rresp   <= "00";

    p_axi_read : process (aclk)
        variable ar_idx : std_logic_vector(1 downto 0);
    begin
        if rising_edge(aclk) then
            if aresetn = '0' then
                rvalid_r <= '0';
                rdata_r  <= (others => '0');
            else
                if rvalid_r = '1' and s_axi_lite_rready = '1' then
                    rvalid_r <= '0';
                end if;

                if s_axi_lite_arvalid = '1' and arready_i = '1' then
                    rvalid_r <= '1';
                    rdata_r  <= (others => '0');
                    ar_idx   := s_axi_lite_araddr(3 downto 2);
                    case ar_idx is
                        when C_REG_CTRL_STATUS =>
                            rdata_r(1) <= running;
                        when C_REG_TOTAL =>
                            rdata_r <= std_logic_vector(resize(total_cnt, C_S_AXI_DATA_WIDTH));
                        when C_REG_MAX_ROUND =>
                            rdata_r <= std_logic_vector(resize(max_round, C_S_AXI_DATA_WIDTH));
                        when others =>
                            null;
                    end case;
                end if;
            end if;
        end if;
    end process p_axi_read;

end architecture rtl;
