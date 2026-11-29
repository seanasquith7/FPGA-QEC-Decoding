library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity defect_generator is
    port (
        aclk       : in  std_logic;
        aresetn    : in  std_logic;
        synd       : in  std_logic_vector(3 downto 0);
        round_cnt  : in  std_logic_vector(1 downto 0);
        synd_valid : in  std_logic;
        defect     : out std_logic_vector(3 downto 0)
    );
end entity defect_generator;

architecture Behavioral of defect_generator is
    signal prev_synd      : std_logic_vector(3 downto 0) := (others => '0');
    signal prev_synd_mask : std_logic_vector(3 downto 0);
begin
    prev_synd_mask <= (others => '0') when (round_cnt = "00") else prev_synd;
    defect         <= synd xor prev_synd_mask;

    process(aclk)
    begin
        if rising_edge(aclk) then
            if aresetn = '0' then
                prev_synd <= (others => '0');
            elsif synd_valid = '1' then
                prev_synd <= synd;
            end if;
        end if;
    end process;
end architecture Behavioral;