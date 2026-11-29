-------------------------------------------------------------------------------------
-- Title       : Testbench for Top level wrapper (qec_decoder_top.vhd)
-- Project     : Real-Time Fault-Tolerant Quantum Error Correction Decoding
-------------------------------------------------------------------------------------
-- File        : tb_qec_decoder_top.vhd
-- Author      : Sean Asquith
-- Created     : 11/23/2026
-------------------------------------------------------------------------------------
-- Description : Emulates data transfer from the RFSoC Processing System to the FPGA
-- over an AXI DMA MM2S channel into the syndrome receiver. Outputs the clock cycle 
-- counts and predicted corrections.
-------------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;

entity tb_decoder_top is
end entity tb_decoder_top;

architecture Behavioral of tb_decoder_top is

    -------------------------------------------------------------------------------------
    -- Simulation & Protocol Constants
    -------------------------------------------------------------------------------------
    constant CLK_PERIOD                : time    := 4 ns;  -- 250 MHz PL fabric clock
    constant ROUNDS_PER_SHOT           : integer := 4;     -- 3 extractions and 1 final readout
    constant NUM_TEST_SHOTS            : integer := 100000;  
    constant TOTAL_DDR_BYTES           : integer := NUM_TEST_SHOTS * ROUNDS_PER_SHOT;
    constant IDLE_CYCLES_BETWEEN_SHOTS : integer := 0;     -- 0 = back-to-back streaming; >0 = test stalls

    constant INPUT_FILE_NAME           : string  := "syndromes.txt";
    constant OUTPUT_FILE_NAME          : string  := "fpga_sim_preds.txt";

    -- Hardware Latency Timer AXI4-Lite Register Offsets
    constant ADDR_TOTAL_CYCLES         : std_logic_vector(3 downto 0) := x"4";
    constant ADDR_MAX_ROUND_CYCLES     : std_logic_vector(3 downto 0) := x"8";

    -------------------------------------------------------------------------------------
    -- Top-Level PL Decoder Component (matches qec_decoding_top.vhd)
    -------------------------------------------------------------------------------------
    component qec_decoder_top is
        port (
            aclk           : in  std_logic;
            aresetn        : in  std_logic;
            s_axis_tdata   : in  std_logic_vector(7 downto 0);
            s_axis_tvalid  : in  std_logic;
            s_axis_tlast   : in  std_logic;
            s_axis_tready  : out std_logic;
            m_axis_tdata   : out std_logic_vector(7 downto 0);
            m_axis_tvalid  : out std_logic;
            m_axis_tlast   : out std_logic;
            m_axis_tready  : in  std_logic;
            synd_valid_out : out std_logic;
            stop_pulse     : out std_logic
        );
    end component;

    -------------------------------------------------------------------------------------
    -- Hardware Latency Timer Component (matches latency_timer.vhd)
    -------------------------------------------------------------------------------------
    component latency_timer is
        generic (
            G_CNT_WIDTH        : integer := 32;
            C_S_AXI_ADDR_WIDTH : integer := 4;
            C_S_AXI_DATA_WIDTH : integer := 32
        );
        port (
            aclk               : in  std_logic;
            aresetn            : in  std_logic;
            synd_valid         : in  std_logic;
            stop_pulse         : in  std_logic;
            timer_running      : out std_logic;
            s_axi_lite_awaddr  : in  std_logic_vector(C_S_AXI_ADDR_WIDTH-1 downto 0);
            s_axi_lite_awprot  : in  std_logic_vector(2 downto 0);
            s_axi_lite_awvalid : in  std_logic;
            s_axi_lite_awready : out std_logic;
            s_axi_lite_wdata   : in  std_logic_vector(C_S_AXI_DATA_WIDTH-1 downto 0);
            s_axi_lite_wstrb   : in  std_logic_vector((C_S_AXI_DATA_WIDTH/8)-1 downto 0);
            s_axi_lite_wvalid  : in  std_logic;
            s_axi_lite_wready  : out std_logic;
            s_axi_lite_bresp   : out std_logic_vector(1 downto 0);
            s_axi_lite_bvalid  : out std_logic;
            s_axi_lite_bready  : in  std_logic;
            s_axi_lite_araddr  : in  std_logic_vector(C_S_AXI_ADDR_WIDTH-1 downto 0);
            s_axi_lite_arprot  : in  std_logic_vector(2 downto 0);
            s_axi_lite_arvalid : in  std_logic;
            s_axi_lite_arready : out std_logic;
            s_axi_lite_rdata   : out std_logic_vector(C_S_AXI_DATA_WIDTH-1 downto 0);
            s_axi_lite_rresp   : out std_logic_vector(1 downto 0);
            s_axi_lite_rvalid  : out std_logic;
            s_axi_lite_rready  : in  std_logic
        );
    end component;

    -------------------------------------------------------------------------------------
    -- Simulated PS DDR Memory Model (1 byte per syndrome round)
    -------------------------------------------------------------------------------------
    type ddr_memory_t is array (0 to TOTAL_DDR_BYTES - 1) of std_logic_vector(7 downto 0);
    signal ps_ddr_mem         : ddr_memory_t := (others => (others => '0'));
    signal ddr_loaded         : boolean := false;

    -------------------------------------------------------------------------------------
    -- DUT & Timer Interface Signals
    -------------------------------------------------------------------------------------
    signal aclk               : std_logic := '0';
    signal aresetn            : std_logic := '0';

    signal s_axis_tdata       : std_logic_vector(7 downto 0) := (others => '0');
    signal s_axis_tvalid      : std_logic := '0';
    signal s_axis_tlast       : std_logic := '0';
    signal s_axis_tready      : std_logic;

    signal m_axis_tdata       : std_logic_vector(7 downto 0);
    signal m_axis_tvalid      : std_logic;
    signal m_axis_tlast       : std_logic;
    signal m_axis_tready      : std_logic := '1'; -- Host S2MM buffer ready to receive

    signal synd_valid_out     : std_logic;
    signal stop_pulse         : std_logic;
    signal timer_running      : std_logic;

    -- AXI4-Lite Read Channel Signals (for reading latency_timer registers)
    signal s_axi_lite_araddr  : std_logic_vector(3 downto 0) := (others => '0');
    signal s_axi_lite_arvalid : std_logic := '0';
    signal s_axi_lite_arready : std_logic;
    signal s_axi_lite_rdata   : std_logic_vector(31 downto 0);
    signal s_axi_lite_rresp   : std_logic_vector(1 downto 0);
    signal s_axi_lite_rvalid  : std_logic;
    signal s_axi_lite_rready  : std_logic := '0';

    signal sim_done           : boolean := false;

begin

    -------------------------------------------------------------------------------------
    -- 1. 250 MHz Clock Generator
    -------------------------------------------------------------------------------------
    clk_gen : process
    begin
        while not sim_done loop
            aclk <= '0';
            wait for CLK_PERIOD / 2;
            aclk <= '1';
            wait for CLK_PERIOD / 2;
        end loop;
        wait;
    end process;

    -------------------------------------------------------------------------------------
    -- 2. Instantiate Top-Level PL Decoder & Hardware Latency Timer
    -------------------------------------------------------------------------------------
    dut : qec_decoder_top
        port map (
            aclk           => aclk,
            aresetn        => aresetn,
            s_axis_tdata   => s_axis_tdata,
            s_axis_tvalid  => s_axis_tvalid,
            s_axis_tlast   => s_axis_tlast,
            s_axis_tready  => s_axis_tready,
            m_axis_tdata   => m_axis_tdata,
            m_axis_tvalid  => m_axis_tvalid,
            m_axis_tlast   => m_axis_tlast,
            m_axis_tready  => m_axis_tready,
            synd_valid_out => synd_valid_out,
            stop_pulse     => stop_pulse
        );

    u_latency_timer : latency_timer
        port map (
            aclk               => aclk,
            aresetn            => aresetn,
            synd_valid         => synd_valid_out,
            stop_pulse         => stop_pulse,
            timer_running      => timer_running,
            -- AXI4-Lite write channel unused (aresetn already clears timer)
            s_axi_lite_awaddr  => (others => '0'),
            s_axi_lite_awprot  => (others => '0'),
            s_axi_lite_awvalid => '0',
            s_axi_lite_awready => open,
            s_axi_lite_wdata   => (others => '0'),
            s_axi_lite_wstrb   => (others => '0'),
            s_axi_lite_wvalid  => '0',
            s_axi_lite_wready  => open,
            s_axi_lite_bresp   => open,
            s_axi_lite_bvalid  => open,
            s_axi_lite_bready  => '0',
            -- AXI4-Lite read channel driven at end of run to inspect counters
            s_axi_lite_araddr  => s_axi_lite_araddr,
            s_axi_lite_arprot  => (others => '0'),
            s_axi_lite_arvalid => s_axi_lite_arvalid,
            s_axi_lite_arready => s_axi_lite_arready,
            s_axi_lite_rdata   => s_axi_lite_rdata,
            s_axi_lite_rresp   => s_axi_lite_rresp,
            s_axi_lite_rvalid  => s_axi_lite_rvalid,
            s_axi_lite_rready  => s_axi_lite_rready
        );

    -------------------------------------------------------------------------------------
    -- 3. Preload PS DDR Memory Array from syndromes.txt
    -------------------------------------------------------------------------------------
    load_ps_ddr : process
        file synd_file   : text open read_mode is INPUT_FILE_NAME;
        variable line_in : line;
        variable raw_bv  : bit_vector(7 downto 0);
        variable addr    : integer := 0;
    begin
        while not endfile(synd_file) and addr < TOTAL_DDR_BYTES loop
            readline(synd_file, line_in);
            if line_in'length >= 8 then
                read(line_in, raw_bv);
                ps_ddr_mem(addr) <= to_stdlogicvector(raw_bv);
                addr := addr + 1;
            end if;
        end loop;

        file_close(synd_file);
        assert addr = TOTAL_DDR_BYTES
            report "Loaded fewer bytes from syndromes.txt than TOTAL_DDR_BYTES!"
            severity failure;

        report "PS DDR Memory preloaded with " & integer'image(addr) &
               " syndrome bytes (" & integer'image(NUM_TEST_SHOTS) & " shots)."
            severity note;

        ddr_loaded <= true;
        wait;
    end process;

    -------------------------------------------------------------------------------------
    -- 4. Emulate AXI DMA MM2S Channel Pushing Syndromes into Syndrome Receiver
    -------------------------------------------------------------------------------------
    dma_mm2s_driver : process
        variable byte_idx : integer := 0;
    begin
        wait until ddr_loaded;

        -- Hold active-low synchronous reset for 5 clock cycles
        aresetn       <= '0';
        s_axis_tvalid <= '0';
        s_axis_tlast  <= '0';
        s_axis_tdata  <= (others => '0');
        for i in 1 to 5 loop
            wait until rising_edge(aclk);
        end loop;
        aresetn <= '1';
        wait until rising_edge(aclk);

        -- Stream shots sequentially from PS DDR memory into u_syndrome_receiver
        for shot in 0 to NUM_TEST_SHOTS - 1 loop
            for rnd in 0 to ROUNDS_PER_SHOT - 1 loop
                byte_idx := shot * ROUNDS_PER_SHOT + rnd;

                s_axis_tdata  <= ps_ddr_mem(byte_idx);
                s_axis_tvalid <= '1';

                -- Assert TLAST only on the final round of the final shot in the batch
                if (shot = NUM_TEST_SHOTS - 1) and (rnd = ROUNDS_PER_SHOT - 1) then
                    s_axis_tlast <= '1';
                else
                    s_axis_tlast <= '0';
                end if;

                -- Hold data until AXI4-Stream handshake (tvalid and tready) completes
                wait until rising_edge(aclk);
                while s_axis_tready = '0' loop
                    wait until rising_edge(aclk);
                end loop;
            end loop;

            -- Optional inter-shot idle cycles to test synd_valid gating
            if IDLE_CYCLES_BETWEEN_SHOTS > 0 then
                s_axis_tvalid <= '0';
                s_axis_tlast  <= '0';
                for idle in 1 to IDLE_CYCLES_BETWEEN_SHOTS loop
                    wait until rising_edge(aclk);
                end loop;
            end if;
        end loop;

        -- Deassert stream once all DDR bytes have been transmitted
        s_axis_tvalid <= '0';
        s_axis_tlast  <= '0';
        s_axis_tdata  <= (others => '0');

        report "AXI DMA MM2S finished streaming all " & integer'image(TOTAL_DDR_BYTES) &
               " bytes from PS DDR."
            severity note;
        wait;
    end process;

    -------------------------------------------------------------------------------------
    -- 5. Capture Predictions (S2MM) & Read Hardware Latency Timer Registers
    -------------------------------------------------------------------------------------
    dma_s2mm_and_timer_monitor : process
        file pred_file        : text open write_mode is OUTPUT_FILE_NAME;
        variable line_out     : line;
        variable shots_rcvd   : integer := 0;
        variable total_cycles : natural := 0;
        variable max_rnd_cyc  : natural := 0;

        -- AXI4-Lite single-beat read helper matching PS MMIO access
        procedure axi_read (
            constant addr : in  std_logic_vector(3 downto 0);
            variable data : out natural
        ) is
        begin
            s_axi_lite_araddr  <= addr;
            s_axi_lite_arvalid <= '1';
            s_axi_lite_rready  <= '0';
            loop
                wait until rising_edge(aclk);
                exit when s_axi_lite_arready = '1';
            end loop;
            s_axi_lite_arvalid <= '0';
            s_axi_lite_rready  <= '1';
            loop
                wait until rising_edge(aclk);
                exit when s_axi_lite_rvalid = '1';
            end loop;
            s_axi_lite_rready <= '0';
            assert s_axi_lite_rresp = "00"
                report "AXI4-Lite read returned non-OKAY RRESP!"
                severity warning;
            data := to_integer(unsigned(s_axi_lite_rdata(30 downto 0)));
        end procedure axi_read;

    begin
        wait until aresetn = '1';

        while shots_rcvd < NUM_TEST_SHOTS loop
            wait until rising_edge(aclk);

            -- Capture decoded logical_flip bit when AXI4-Stream output handshakes
            if m_axis_tvalid = '1' and m_axis_tready = '1' then
                if m_axis_tdata(0) = '1' then
                    write(line_out, character'('1'));
                else
                    write(line_out, character'('0'));
                end if;
                writeline(pred_file, line_out);

                shots_rcvd := shots_rcvd + 1;
            end if;
        end loop;

        file_close(pred_file);

        -- Wait 1 cycle so stop_pulse transitions u_latency_timer into DONE state
        wait until rising_edge(aclk);

        -- Read hardware timer registers over AXI4-Lite (same as PS PYNQ MMIO)
        axi_read(ADDR_TOTAL_CYCLES, total_cycles);
        axi_read(ADDR_MAX_ROUND_CYCLES, max_rnd_cyc);

        report "Simulation complete! Captured " & integer'image(shots_rcvd) &
               " predictions to " & OUTPUT_FILE_NAME &
               " | TOTAL_CYCLES (0x4): " & integer'image(total_cycles) &
               " (" & integer'image(total_cycles * (CLK_PERIOD / 1 ns)) & " ns)" &
               " | Avg per shot: " & integer'image((total_cycles * (CLK_PERIOD / 1 ns)) / NUM_TEST_SHOTS) & " ns" &
               " | MAX_ROUND_CYCLES (0x8): " & integer'image(max_rnd_cyc) &
               " (" & integer'image(max_rnd_cyc * (CLK_PERIOD / 1 ns)) & " ns)."
            severity note;

        sim_done <= true;
        wait;
    end process;

end architecture Behavioral;