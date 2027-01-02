----------------------------------------------------------------------------------
-- AudioBeep: the PET beeper (VIA CB2) as a 16 bit sound source for the mixer
--
-- The PET makes its sound with the shift register of the user port VIA, which
-- shifts a bit pattern out on CB2 (free running, at the rate of timer 2); the
-- tone is the rate of the pattern. CB2 changes at up to 500 kHz, far above the
-- 48 kHz of the mixer, so taking one value per output sample would alias
-- badly. Instead, the time CB2 is high is counted over each output sample
-- period (qclk cycles), which is a box filter: the output is the average
-- level, as an analog low pass would give.
--
-- CB2 rests at a constant level when no sound plays (which one depends on the
-- program), so a DC blocker (first order high pass, about 30 Hz at 48 kHz)
-- takes the level away. The sound starts and stops without a thump, and the
-- idle output is 0.
--
--   x = (high time / period - 1/2) * 2 * AMPL      (-AMPL .. +AMPL)
--   y(n) = x(n) - x(n-1) + y(n-1) * (1 - 1/256)
--
-- AMPL (16384, half of full scale) is the amplitude of a square wave; the
-- mixer volume ($fa bank, $e803/$e804) scales it further.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity AudioBeep is
	Generic (
		PERIOD: integer := 1125;	-- qclk cycles per output sample (54 MHz / 48 kHz)
		AMPL: integer := 16384
	);
	Port (
		qclk: in std_logic;
		cb2: in std_logic;			-- CB2 pin level, any clock domain
		tick: in std_logic;			-- output sample strobe of the mixer (one qclk)
		beep: out std_logic_vector(15 downto 0);	-- 16 bit signed
		reset: in std_logic
	);
end AudioBeep;

architecture Behavioral of AudioBeep is

	-- AMPL * 2 / PERIOD in 1/256, so x = cnt * SCALE / 256 - AMPL
	constant SCALE: integer := (AMPL * 512 + PERIOD / 2) / PERIOD;

	signal cb2_s1, cb2_s2: std_logic;
	signal cnt: unsigned(11 downto 0);		-- qclk cycles with CB2 high
	signal snap: unsigned(11 downto 0);
	signal step: unsigned(1 downto 0);
	signal x, x1: signed(17 downto 0);
	signal y: signed(27 downto 0);			-- 8 fraction bits

begin

	assert PERIOD < 4096 report "AudioBeep: PERIOD too large" severity failure;

	beep_p: process(qclk)
		variable p: signed(31 downto 0);
		variable s: signed(27 downto 0);
	begin
		if (falling_edge(qclk)) then
			if (reset = '1') then
				cb2_s1 <= '1';
				cb2_s2 <= '1';
				cnt <= (others => '0');
				step <= "00";
				x <= (others => '0');
				x1 <= (others => '0');
				y <= (others => '0');
				beep <= (others => '0');
			else
				cb2_s1 <= cb2;
				cb2_s2 <= cb2_s1;

				if (tick = '1') then
					if (cb2_s2 = '1') then
						snap <= cnt + 1;
					else
						snap <= cnt;
					end if;
					cnt <= (others => '0');
					step <= "01";
				else
					if (cb2_s2 = '1' and cnt /= 4095) then
						cnt <= cnt + 1;
					end if;
					case step is
					when "01" =>
						-- x = snap * SCALE / 256 - AMPL (constant multiplier: LUTs)
						p := signed(resize(snap, 16) * to_unsigned(SCALE, 16));
						x <= resize(shift_right(p, 8), 18) - AMPL;
						step <= "10";
					when "10" =>
						-- high pass, y in 1/256
						s := shift_left(resize(x - x1, 28), 8) + y - shift_right(y, 8);
						y <= s;
						x1 <= x;
						step <= "11";
					when "11" =>
						s := shift_right(y, 8);
						if (s > 32767) then
							beep <= x"7fff";
						elsif (s < -32768) then
							beep <= x"8000";
						else
							beep <= std_logic_vector(s(15 downto 0));
						end if;
						step <= "00";
					when others =>
						null;
					end case;
				end if;
			end if;
		end if;
	end process;

end Behavioral;
