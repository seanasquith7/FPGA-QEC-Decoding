library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity qec_decoder_top is
    port (
        -- Clock signal and active-low reset
        aclk           : in  std_logic;
        aresetn        : in  std_logic;
        
        -- Input from AXI DMA MM2S
        s_axis_tdata   : in  std_logic_vector(7 downto 0);
        s_axis_tvalid  : in  std_logic;
        s_axis_tlast   : in  std_logic;
        s_axis_tready  : out std_logic;
        
        -- Output to AXI DMA S2MM
        m_axis_tdata   : out std_logic_vector(7 downto 0);
        m_axis_tvalid  : out std_logic;
        m_axis_tlast   : out std_logic;
        m_axis_tready  : in  std_logic;
        
        -- Outputs to Hardware Latency Timer IP
        synd_valid_out : out std_logic;
        stop_pulse     : out std_logic
    );
end entity qec_decoder_top;

architecture structural of qec_decoder_top is

    component syndrome_receiver is
        port (
            aclk          : in  std_logic;
            aresetn       : in  std_logic;
            s_axis_tdata  : in  std_logic_vector(7 downto 0);
            s_axis_tvalid : in  std_logic;
            s_axis_tlast  : in  std_logic;
            out_stall     : in  std_logic;
            s_axis_tready : out std_logic;
            synd          : out std_logic_vector(3 downto 0);
            synd_valid    : out std_logic;
            round_cnt     : out std_logic_vector(1 downto 0);
            last_round    : out std_logic;
            synd_tlast    : out std_logic
        );
    end component;

    component defect_generator is
        port (
            aclk       : in  std_logic;
            aresetn    : in  std_logic;
            synd       : in  std_logic_vector(3 downto 0);
            round_cnt  : in  std_logic_vector(1 downto 0);
            synd_valid : in  std_logic;
            defect     : out std_logic_vector(3 downto 0)
        );
    end component;

    component sliding_window_buffer is
        port (
            aclk       : in  std_logic;
            aresetn    : in  std_logic;
            defect     : in  std_logic_vector(3 downto 0);
            round_cnt  : in  std_logic_vector(1 downto 0);
            last_round : in  std_logic;
            synd_valid : in  std_logic;
            lut_addr   : out std_logic_vector(15 downto 0)
        );
    end component;

    component lut_decoder is
        port (
            aclk         : in  std_logic;
            aresetn      : in  std_logic;
            lut_addr     : in  std_logic_vector(15 downto 0);
            synd_valid   : in  std_logic;
            round_cnt    : in  std_logic_vector(1 downto 0);
            last_round   : in  std_logic;
            synd_tlast   : in  std_logic;
            lut_corr     : out std_logic;
            synd_valid_d : out std_logic;
            round_cnt_d  : out std_logic_vector(1 downto 0);
            last_round_d : out std_logic;
            synd_tlast_d : out std_logic
        );
    end component;

    component pauli_frame_accumulator is
        port (
            aclk          : in  std_logic;
            aresetn       : in  std_logic;
            lut_corr      : in  std_logic;
            synd_valid_d  : in  std_logic;
            round_cnt_d   : in  std_logic_vector(1 downto 0);
            last_round_d  : in  std_logic;
            synd_tlast_d  : in  std_logic;
            m_axis_tready : in  std_logic;
            m_axis_tdata  : out std_logic_vector(7 downto 0);
            m_axis_tvalid : out std_logic;
            m_axis_tlast  : out std_logic;
            out_stall     : out std_logic;
            stop_pulse    : out std_logic
        );
    end component;

    signal synd_w         : std_logic_vector(3 downto 0);
    signal synd_valid_w   : std_logic;
    signal round_cnt_w    : std_logic_vector(1 downto 0);
    signal last_round_w   : std_logic;
    signal synd_tlast_w   : std_logic;
    signal defect_w       : std_logic_vector(3 downto 0);
    signal lut_addr_w     : std_logic_vector(15 downto 0);
    signal lut_corr_w     : std_logic;
    signal synd_valid_d_w : std_logic;
    signal round_cnt_d_w  : std_logic_vector(1 downto 0);
    signal last_round_d_w : std_logic;
    signal synd_tlast_d_w : std_logic;
    signal out_stall_w    : std_logic;

begin

    synd_valid_out <= synd_valid_w;

    u_syndrome_receiver : syndrome_receiver
        port map (
            aclk          => aclk,
            aresetn       => aresetn,
            s_axis_tdata  => s_axis_tdata,
            s_axis_tvalid => s_axis_tvalid,
            s_axis_tlast  => s_axis_tlast,
            out_stall     => out_stall_w,
            s_axis_tready => s_axis_tready,
            synd          => synd_w,
            synd_valid    => synd_valid_w,
            round_cnt     => round_cnt_w,
            last_round    => last_round_w,
            synd_tlast    => synd_tlast_w
        );

    u_defect_generator : defect_generator
        port map (
            aclk       => aclk,
            aresetn    => aresetn,
            synd       => synd_w,
            round_cnt  => round_cnt_w,
            synd_valid => synd_valid_w,
            defect     => defect_w
        );

    u_sliding_window_buffer : sliding_window_buffer
        port map (
            aclk       => aclk,
            aresetn    => aresetn,
            defect     => defect_w,
            round_cnt  => round_cnt_w,
            last_round => last_round_w,
            synd_valid => synd_valid_w,
            lut_addr   => lut_addr_w
        );

    u_lut_decoder : lut_decoder
        port map (
            aclk         => aclk,
            aresetn      => aresetn,
            lut_addr     => lut_addr_w,
            synd_valid   => synd_valid_w,
            round_cnt    => round_cnt_w,
            last_round   => last_round_w,
            synd_tlast   => synd_tlast_w,
            lut_corr     => lut_corr_w,
            synd_valid_d => synd_valid_d_w,
            round_cnt_d  => round_cnt_d_w,
            last_round_d => last_round_d_w,
            synd_tlast_d => synd_tlast_d_w
        );

    u_pauli_frame_accumulator : pauli_frame_accumulator
        port map (
            aclk          => aclk,
            aresetn       => aresetn,
            lut_corr      => lut_corr_w,
            synd_valid_d  => synd_valid_d_w,
            round_cnt_d   => round_cnt_d_w,
            last_round_d  => last_round_d_w,
            synd_tlast_d  => synd_tlast_d_w,
            m_axis_tready => m_axis_tready,
            m_axis_tdata  => m_axis_tdata,
            m_axis_tvalid => m_axis_tvalid,
            m_axis_tlast  => m_axis_tlast,
            out_stall     => out_stall_w,
            stop_pulse    => stop_pulse
        );

end architecture structural;