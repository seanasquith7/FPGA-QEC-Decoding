library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity pauli_frame_accumulator is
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
end entity pauli_frame_accumulator;

architecture Behavioral of pauli_frame_accumulator is
    signal m_data_reg  : std_logic_vector(7 downto 0) := (others => '0');
    signal m_valid_reg : std_logic := '0';
    signal m_last_reg  : std_logic := '0';
begin

    process(aclk)
    begin
        if rising_edge(aclk) then
            if aresetn = '0' then
                m_valid_reg <= '0';
                m_data_reg  <= (others => '0');
                m_last_reg  <= '0';
            else
                if (m_valid_reg = '1') and (m_axis_tready = '1') then
                    m_valid_reg <= '0';
                    m_last_reg  <= '0';
                end if;

                if (synd_valid_d = '1') and (last_round_d = '1') then
                    m_data_reg  <= "0000000" & lut_corr;
                    m_valid_reg <= '1';
                    m_last_reg  <= synd_tlast_d;
                end if;
            end if;
        end if;
    end process;

    m_axis_tdata  <= m_data_reg;
    m_axis_tvalid <= m_valid_reg;
    m_axis_tlast  <= m_last_reg;
    out_stall     <= m_valid_reg and (not m_axis_tready);
    stop_pulse    <= m_valid_reg and m_axis_tready and m_last_reg;
end architecture Behavioral;