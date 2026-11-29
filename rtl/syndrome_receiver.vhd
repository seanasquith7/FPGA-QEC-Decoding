library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity syndrome_receiver is
    port (
    
        -- Clock and active-low reset
        aclk          : in  std_logic;
        aresetn       : in  std_logic;
        
        -- Inputs from DMA 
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
end entity syndrome_receiver;

architecture Behavioral of syndrome_receiver is
    signal s_ready_i     : std_logic;
    signal synd_valid_i  : std_logic;
    signal round_cnt_reg : unsigned(1 downto 0) := (others => '0');
begin
    s_ready_i     <= not out_stall;
    s_axis_tready <= s_ready_i;
    synd_valid_i  <= s_axis_tvalid and s_ready_i;
    synd_valid    <= synd_valid_i;

    synd          <= s_axis_tdata(3 downto 0);
    round_cnt     <= std_logic_vector(round_cnt_reg);
    last_round    <= '1' when (round_cnt_reg = "11") else '0';
    synd_tlast    <= s_axis_tlast;

    process(aclk)
    begin
        if rising_edge(aclk) then
            if aresetn = '0' then
                round_cnt_reg <= (others => '0');
            elsif synd_valid_i = '1' then
                if round_cnt_reg = "11" then
                    round_cnt_reg <= (others => '0');
                else
                    round_cnt_reg <= round_cnt_reg + 1;
                end if;
            end if;
        end if;
    end process;
end architecture Behavioral;