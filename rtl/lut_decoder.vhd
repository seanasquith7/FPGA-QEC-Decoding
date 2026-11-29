library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity lut_decoder is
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
end entity lut_decoder;

architecture Behavioral of lut_decoder is

    -- Vivado Block Memory Generator IP (65536 x 1 Single Port ROM, 1-cycle latency)
    component decoder_lut_rom is
        port (
            clka  : in  std_logic;
            ena   : in  std_logic;
            addra : in  std_logic_vector(15 downto 0);
            douta : out std_logic_vector(0 downto 0)
        );
    end component;

    signal lut_dout : std_logic_vector(0 downto 0);

begin

    u_decoder_lut_rom : decoder_lut_rom
        port map (
            clka  => aclk,
            ena   => synd_valid,
            addra => lut_addr,
            douta => lut_dout
        );

    lut_corr <= lut_dout(0);

    -- 1-cycle sideband registers aligned with synchronous BRAM read latency
    process(aclk)
    begin
        if rising_edge(aclk) then
            if aresetn = '0' then
                synd_valid_d <= '0';
                round_cnt_d  <= (others => '0');
                last_round_d <= '0';
                synd_tlast_d <= '0';
            else
                synd_valid_d <= synd_valid;
                round_cnt_d  <= round_cnt;
                last_round_d <= last_round;
                synd_tlast_d <= synd_tlast;
            end if;
        end if;
    end process;

end architecture Behavioral;