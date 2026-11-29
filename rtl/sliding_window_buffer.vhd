library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity sliding_window_buffer is
    port (
        aclk       : in  std_logic;
        aresetn    : in  std_logic;
        defect     : in  std_logic_vector(3 downto 0);
        round_cnt  : in  std_logic_vector(1 downto 0);
        last_round : in  std_logic;
        synd_valid : in  std_logic;
        lut_addr   : out std_logic_vector(15 downto 0)
    );
end entity sliding_window_buffer;

architecture Behavioral of sliding_window_buffer is
    signal defect_d1 : std_logic_vector(3 downto 0) := (others => '0');
    signal defect_d2 : std_logic_vector(3 downto 0) := (others => '0');
    signal defect_d3 : std_logic_vector(3 downto 0) := (others => '0');
begin
    -- At Round 3 (last_round = '1'): [15:12]=R3, [11:8]=R2, [7:4]=R1, [3:0]=R0
    lut_addr <= defect & defect_d1 & defect_d2 & defect_d3;

    process(aclk)
    begin
        if rising_edge(aclk) then
            if aresetn = '0' then
                defect_d1 <= (others => '0');
                defect_d2 <= (others => '0');
                defect_d3 <= (others => '0');
            elsif synd_valid = '1' then
                defect_d1 <= defect;
                defect_d2 <= defect_d1;
                defect_d3 <= defect_d2;
            end if;
        end if;
    end process;
end architecture Behavioral;