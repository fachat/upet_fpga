----------------------------------------------------------------------------------
-- AudioMixer: mixes the sound sources into one stereo stream at a fixed
-- output sample rate (48 kHz), and holds the mixer volume registers
-- (register bank $fa at $e801-$e80f, see DAC.md).
--
-- Sources (16 bit signed, qclk domain, each holding its value until its next
-- sample; they are sampled at the output rate, i.e. no interpolation):
--   - DMA sound (AudioDma), stereo
--   - PET beeper (future), mono, with a volume per output channel
--   - SID (future), stereo
--
-- For each output channel:
--   out = saturate( sum( source * volume ) / 128 )
-- with volume 0-255: $00 = off, $80 = 1.0 (unity), $ff = 1.99.
--
-- The output sample clock comes from a phase accumulator: every qclk it adds
-- FS_HZ/100 and wraps at CLK_HZ/100. So the average rate is exactly FS_HZ, and
-- each sample period is a whole number of qclk cycles (jitter 1 qclk).
--
-- The result (out_l, out_r) is valid with out_stb (one qclk cycle), and holds
-- until the next out_stb. It goes to the output stage (DAC chip), and later
-- also to HDMI.
--
-- One multiplier (DSP48A1) is shared for all products: 12 qclk cycles per
-- sample period of CLK_HZ/FS_HZ (1125 at 54 MHz) qclk cycles.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity AudioMixer is
	Generic (
		CLK_HZ:   integer := 54000000;	-- qclk, must be a multiple of 100
		FS_HZ:    integer := 48000;		-- output sample rate, multiple of 100
		OUT_TYPE: integer := 0			-- output stage, read from $e80f (see Top, AUDIO_DAC)
	);
	Port (
		-- register interface (register bank $fa), phi2 domain
		phi2: in std_logic;
		sel: in std_logic;
		rwb: in std_logic;
		regsel: in std_logic_vector(3 downto 0);
		din: in std_logic_vector(7 downto 0);
		dout: out std_logic_vector(7 downto 0);

		qclk: in std_logic;

		-- sources, 16 bit signed
		dma_l: in std_logic_vector(15 downto 0);
		dma_r: in std_logic_vector(15 downto 0);
		beep: in std_logic_vector(15 downto 0);
		sid_l: in std_logic_vector(15 downto 0);
		sid_r: in std_logic_vector(15 downto 0);

		-- mixed output, 16 bit signed
		out_l: out std_logic_vector(15 downto 0);
		out_r: out std_logic_vector(15 downto 0);
		out_stb: out std_logic;

		reset: in std_logic
	);
end AudioMixer;

architecture Behavioral of AudioMixer is

	constant PH_STEP: integer := FS_HZ / 100;
	constant PH_MOD:  integer := CLK_HZ / 100;

	type AOV8 is array(natural range<>) of std_logic_vector(7 downto 0);

	-- volumes, index = register number - 1:
	-- 0: DMA left, 1: DMA right, 2: beeper left, 3: beeper right, 4: SID left, 5: SID right
	signal vol: AOV8(0 to 5);

	signal phase: unsigned(19 downto 0);
	signal tick: std_logic;

	signal busy: std_logic;
	signal step: unsigned(3 downto 0);

	signal mul_a: signed(15 downto 0);
	signal mul_b: signed(8 downto 0);
	signal prod: signed(24 downto 0);
	signal acc: signed(26 downto 0);
	signal res_l: std_logic_vector(15 downto 0);

	-- acc / 128, saturated to 16 bit
	function sat16(a: signed(26 downto 0)) return std_logic_vector is
		variable s: signed(19 downto 0);
	begin
		s := a(26 downto 7);
		if (s > 32767) then
			return x"7fff";
		elsif (s < -32768) then
			return x"8000";
		else
			return std_logic_vector(s(15 downto 0));
		end if;
	end function;

begin

	-- synchronous resets: an asynchronous reset to a non-zero value of an
	-- integer counter made XST build a latch clocked by reset, which put the
	-- reset pin on a global clock buffer (placement error on most boards)

	assert (CLK_HZ mod 100 = 0) and (FS_HZ mod 100 = 0)
		report "AudioMixer: CLK_HZ and FS_HZ must be multiples of 100" severity failure;
	assert PH_MOD < 2**20
		report "AudioMixer: CLK_HZ too large for the phase accumulator" severity failure;
	assert CLK_HZ / FS_HZ > 16
		report "AudioMixer: too few clock cycles per sample" severity failure;

	------------------------------------------------------
	-- output sample clock

	phase_p: process(qclk)
	begin
		if (falling_edge(qclk)) then
			if (reset = '1') then
				phase <= (others => '0');
				tick <= '0';
			else
				if (phase >= PH_MOD - PH_STEP) then
					phase <= phase + PH_STEP - PH_MOD;
					tick <= '1';
				else
					phase <= phase + PH_STEP;
					tick <= '0';
				end if;
			end if;
		end if;
	end process;

	------------------------------------------------------
	-- multiply / accumulate
	--
	-- step:   0  1  2  3  4  5  6  7  8  9 10 11
	-- mul:    DL .  BL .  SL .  DR .  BR .  SR .
	-- acc:       +     +     +L    +     +     +R

	mul_p: process(step, dma_l, dma_r, beep, sid_l, sid_r, vol)
	begin
		case to_integer(step(3 downto 1)) is
		when 0 => mul_a <= signed(dma_l); mul_b <= signed('0' & vol(0));
		when 1 => mul_a <= signed(beep);  mul_b <= signed('0' & vol(2));
		when 2 => mul_a <= signed(sid_l); mul_b <= signed('0' & vol(4));
		when 3 => mul_a <= signed(dma_r); mul_b <= signed('0' & vol(1));
		when 4 => mul_a <= signed(beep);  mul_b <= signed('0' & vol(3));
		when others => mul_a <= signed(sid_r); mul_b <= signed('0' & vol(5));
		end case;
	end process;

	mac_p: process(qclk)
		variable sum: signed(26 downto 0);
	begin
		if (falling_edge(qclk)) then
			if (reset = '1') then
				busy <= '0';
				step <= (others => '0');
				out_stb <= '0';
				out_l <= (others => '0');
				out_r <= (others => '0');
			else
				out_stb <= '0';

				-- registered product (DSP48A1 M register)
				prod <= mul_a * mul_b;

				sum := acc + resize(prod, 27);

				if (tick = '1') then
					busy <= '1';
					step <= (others => '0');
					acc <= (others => '0');
				elsif (busy = '1') then
					step <= step + 1;
					if (step(0) = '1') then
						-- the product of the previous step is in prod
						if (step = 5) then
							res_l <= sat16(sum);
							acc <= (others => '0');
						elsif (step = 11) then
							out_l <= res_l;
							out_r <= sat16(sum);
							out_stb <= '1';
							busy <= '0';
						else
							acc <= sum;
						end if;
					end if;
				end if;
			end if;
		end if;
	end process;

	------------------------------------------------------
	-- registers, bank $fa
	--
	-- The volumes are set on phi2 and used in the qclk domain without
	-- synchronization: they are static while sound is playing; a change
	-- takes effect at the next output sample (and at worst one sample sees
	-- a mix of the old and the new value).

	regw_p: process(phi2, reset)
	begin
		if (reset = '1') then
			vol <= (others => x"80");
		elsif (falling_edge(phi2)) then
			if (sel = '1' and rwb = '0') then
				case regsel is
				when x"1" => vol(0) <= din;
				when x"2" => vol(1) <= din;
				when x"3" => vol(2) <= din;
				when x"4" => vol(3) <= din;
				when x"5" => vol(4) <= din;
				when x"6" => vol(5) <= din;
				when others => null;
				end case;
			end if;
		end if;
	end process;

	regr_p: process(sel, rwb, regsel, vol)
	begin
		dout <= (others => '0');
		if (sel = '1' and rwb = '1') then
			case regsel is
			when x"0" => dout <= x"fa";		-- register bank select
			when x"1" => dout <= vol(0);
			when x"2" => dout <= vol(1);
			when x"3" => dout <= vol(2);
			when x"4" => dout <= vol(3);
			when x"5" => dout <= vol(4);
			when x"6" => dout <= vol(5);
			when x"f" => dout <= std_logic_vector(to_unsigned(OUT_TYPE, 8));
			when others => null;
			end case;
		end if;
	end process;

end Behavioral;
