----------------------------------------------------------------------------------
-- AudioOutMCP48: output stage for the MCP4802 / MCP4812 / MCP4822 SPI DAC
--
-- Takes one stereo sample (16 bit signed) per in_stb from the AudioMixer,
-- reduces it to BITS bits (with TPDF dither, if DITHER), and sends it to the
-- DAC: channel 0 (left) to DAC A, channel 1 (right) to DAC B, then pulses
-- /LDAC, so both outputs change at the same time, once per in_stb. So the
-- output sample rate is that of the mixer (48 kHz), and the DAC outputs change
-- with a fixed delay after each in_stb, from a qclk-derived clock only.
--
-- Output gain is fixed at 1x (2.048 V full scale from the internal reference):
-- with 2x the DAC would need 4.096 V, more than its 3.3 V supply.
--
-- Other output stages (e.g. an I2S DAC like the PCM5102A on the same four
-- pins) take the same inputs: in_l, in_r, in_stb. See Top, AUDIO_DAC.
--
-- SPI: mode 0, MSB first, 16 bit per channel. SCK = qclk / SCK_DIV
-- (6.75 MHz at 54 MHz; the MCP48x2 allows 20 MHz). One sample takes about
-- 2 * (18 * SCK_DIV) + 16 qclk cycles (300 at SCK_DIV = 8), well within the
-- 1125 qclk cycles of a 48 kHz sample period.
--
-- Optional, before the reduction to BITS bits (both off by default):
--
-- DROOP: a 3 tap filter y(n) = x(n-1) + a * (2 x(n-1) - x(n) - x(n-2)),
-- a = DROOP / 256, that lifts the treble to make up for the DAC's sample and
-- hold (sin(x)/x, -2.6 dB at 20 kHz at 48 kHz) and for an RC filter on the
-- board. 21: no RC filter (flat within +-0.4 dB to 20 kHz); 33: 1k / 4.7 nF
-- (+-0.6 dB). 1 sample delay. Gain is 1 at DC and up to 1 + 4a at 24 kHz, so
-- treble near full scale saturates.
--
-- SOFT_START: after configuration (not after a reset, which keeps the output
-- where it is), the first 2^RAMP_LOG2 samples ramp the output from code 0 to
-- the middle (0.68 s at 2^15); the input is muted meanwhile. The MCP48x2
-- starts in shutdown, so the output coupling capacitor is at 0 V, and the
-- first sample at the middle would be a loud click.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity AudioOutMCP48 is
	Generic (
		BITS:    integer := 8;		-- 8 = MCP4802, 10 = MCP4812, 12 = MCP4822
		DITHER:  boolean := true;	-- TPDF dither when reducing 16 to BITS bits
		SCK_DIV: integer := 8;		-- qclk cycles per SCK cycle, even, >= 4
		DROOP:   integer := 0;		-- treble lift, / 256, 0 = off, see above
		SOFT_START: boolean := false;	-- ramp to the middle after configuration
		RAMP_LOG2:  integer := 15	-- soft start takes 2^RAMP_LOG2 samples
	);
	Port (
		qclk: in std_logic;

		in_l: in std_logic_vector(15 downto 0);
		in_r: in std_logic_vector(15 downto 0);
		in_stb: in std_logic;

		spi_naudio: out std_logic;	-- /CS
		spi_aclk: out std_logic;	-- SCK
		spi_amosi: out std_logic;	-- SDI
		nldac: out std_logic;		-- /LDAC

		reset: in std_logic
	);
end AudioOutMCP48;

architecture Behavioral of AudioOutMCP48 is

	constant SHIFT: integer := 16 - BITS;	-- bits dropped
	constant HALF: integer := SCK_DIV / 2;	-- qclk cycles per SCK phase
	constant LDAC_LEN: integer := 8;		-- /LDAC low, >= 100 ns (148 ns at 54 MHz)
	-- dither is switched off after the input has not changed for this many
	-- samples (about 21 ms at 48 kHz), so silence, or a DMA that ended on a
	-- constant value, is quiet and not a noise floor of one LSB
	constant QUIET_LEN: integer := 1023;

	type T_STATE is (ST_IDLE, ST_SETUP, ST_SHIFT, ST_HOLD, ST_GAP, ST_LDAC);
	signal state: T_STATE;

	signal tcnt: integer range 0 to 15;		-- qclk cycles in the current phase
	signal bcnt: integer range 0 to 31;		-- SCK half cycles in ST_SHIFT
	signal chan: std_logic;					-- 0 = DAC A (left), 1 = DAC B (right)

	signal code_l: std_logic_vector(11 downto 0);
	signal code_r: std_logic_vector(11 downto 0);
	signal sreg: std_logic_vector(15 downto 0);

	signal lfsr: std_logic_vector(31 downto 0);

	signal last_l: std_logic_vector(15 downto 0);
	signal last_r: std_logic_vector(15 downto 0);
	signal quiet_l: integer range 0 to QUIET_LEN;
	signal quiet_r: integer range 0 to QUIET_LEN;

	-- input after the optional droop filter (f_) and soft start (p_)
	signal f_l, f_r, p_l, p_r: std_logic_vector(15 downto 0);
	signal f_stb, p_stb: std_logic;

	signal sck: std_logic;
	signal ncs: std_logic;
	signal ldac: std_logic;

	-- Reduce a 16 bit signed sample to BITS bits, as offset binary (unsigned,
	-- $80 = middle for 8 bit), left aligned in 12 bits as the MCP48x2 wants it.
	-- d1, d2: two independent random values, uniform in 0 .. 2^SHIFT - 1; their
	-- difference is triangular (TPDF) over +-1 LSB of the output.
	function quantize(x: std_logic_vector(15 downto 0);
			d1: unsigned; d2: unsigned; dith: boolean) return std_logic_vector is
		variable v: signed(17 downto 0);
		variable q: signed(17 downto 0);
		variable r: std_logic_vector(11 downto 0);
	begin
		v := resize(signed(x), 18);
		if (SHIFT > 0) then
			if (dith) then
				v := v + signed(resize(d1, 18)) - signed(resize(d2, 18));
			end if;
			-- round to nearest
			v := v + to_signed(2**(SHIFT-1), 18);
		end if;
		q := shift_right(v, SHIFT);
		-- saturate to BITS bits signed
		if (q > 2**(BITS-1) - 1) then
			q := to_signed(2**(BITS-1) - 1, 18);
		elsif (q < -(2**(BITS-1))) then
			q := to_signed(-(2**(BITS-1)), 18);
		end if;
		r := (others => '0');
		r(11 downto 12 - BITS) := std_logic_vector(q(BITS-1 downto 0));
		r(11) := not r(11);	-- two's complement to offset binary
		return r;
	end function;

begin

	-- synchronous resets: an asynchronous reset to a non-zero value of an
	-- integer counter made XST build a latch clocked by reset, which put the
	-- reset pin on a global clock buffer (placement error on most boards)

	assert BITS = 8 or BITS = 10 or BITS = 12
		report "AudioOutMCP48: BITS must be 8, 10 or 12" severity failure;
	assert DROOP >= 0 and DROOP <= 64
		report "AudioOutMCP48: DROOP must be 0 .. 64" severity failure;
	assert RAMP_LOG2 >= 1 and RAMP_LOG2 <= 15
		report "AudioOutMCP48: RAMP_LOG2 must be 1 .. 15" severity failure;
	assert SCK_DIV >= 4 and SCK_DIV mod 2 = 0 and SCK_DIV <= 30
		report "AudioOutMCP48: SCK_DIV must be even, 4 .. 30" severity failure;

	-- dither noise source: 32 bit Galois LFSR, x^32 + x^22 + x^2 + x + 1,
	-- one step per qclk. It runs about 1125 steps between two samples, and the
	-- four fields used per sample do not overlap
	lfsr_p: process(qclk)
	begin
		if (falling_edge(qclk)) then
			if (reset = '1') then
				lfsr <= x"ace1ace1";
			else
				if (lfsr(0) = '1') then
					lfsr <= ('0' & lfsr(31 downto 1)) xor x"80200003";
				else
					lfsr <= '0' & lfsr(31 downto 1);
				end if;
			end if;
		end if;
	end process;

	-- droop filter: history on in_stb, product in the next cycle, sum in the
	-- one after; f_stb comes with the result
	no_droop: if DROOP = 0 generate
		f_l <= in_l;
		f_r <= in_r;
		f_stb <= in_stb;
	end generate;

	droop_f: if DROOP > 0 generate
		signal x0_l, x1_l, x2_l, x0_r, x1_r, x2_r: signed(15 downto 0) := (others => '0');
		signal pd_l, pd_r: signed(26 downto 0);
		signal stb1, stb2: std_logic;

		function prod(x0, x1, x2: signed(15 downto 0)) return signed is
			variable d: signed(18 downto 0);
		begin
			d := shift_left(resize(x1, 19), 1) - resize(x0, 19) - resize(x2, 19);
			return d * to_signed(DROOP, 8);
		end function;

		function sum(x1: signed(15 downto 0); pd: signed(26 downto 0)) return std_logic_vector is
			variable y: signed(26 downto 0);
		begin
			y := resize(x1, 27) + shift_right(pd + 128, 8);	-- rounded
			if (y > 32767) then
				y := to_signed(32767, 27);
			elsif (y < -32768) then
				y := to_signed(-32768, 27);
			end if;
			return std_logic_vector(y(15 downto 0));
		end function;
	begin
		droop_p: process(qclk)
		begin
			if (falling_edge(qclk)) then
				if (reset = '1') then
					stb1 <= '0';
					stb2 <= '0';
					f_stb <= '0';
				else
					stb1 <= in_stb;
					stb2 <= stb1;
					f_stb <= stb2;
				end if;
				if (in_stb = '1') then
					x2_l <= x1_l; x1_l <= x0_l; x0_l <= signed(in_l);
					x2_r <= x1_r; x1_r <= x0_r; x0_r <= signed(in_r);
				end if;
				if (stb1 = '1') then
					pd_l <= prod(x0_l, x1_l, x2_l);
					pd_r <= prod(x0_r, x1_r, x2_r);
				end if;
				if (stb2 = '1') then
					f_l <= sum(x1_l, pd_l);
					f_r <= sum(x1_r, pd_r);
				end if;
			end if;
		end process;
	end generate;

	no_soft: if not SOFT_START generate
		p_l <= f_l;
		p_r <= f_r;
		p_stb <= f_stb;
	end generate;

	soft_f: if SOFT_START generate
		-- ramp(RAMP_LOG2) set = done. Not reset: only the configuration (FF
		-- init value) starts the ramp
		signal ramp: unsigned(RAMP_LOG2 downto 0) := (others => '0');
	begin
		soft_p: process(qclk)
			variable v: std_logic_vector(15 downto 0);
		begin
			if (falling_edge(qclk)) then
				if (reset = '1') then
					p_stb <= '0';
				else
					p_stb <= f_stb;
				end if;
				if (f_stb = '1') then
					if (ramp(RAMP_LOG2) = '0') then
						-- -32768 + ramp * 2^(15 - RAMP_LOG2)
						v := (others => '0');
						v(15) := '1';
						v(14 downto 15 - RAMP_LOG2) := std_logic_vector(ramp(RAMP_LOG2-1 downto 0));
						p_l <= v;
						p_r <= v;
						if (reset = '0') then
							ramp <= ramp + 1;
						end if;
					else
						p_l <= f_l;
						p_r <= f_r;
					end if;
				end if;
			end if;
		end process;
	end generate;

	out_p: process(qclk)
		variable dl, dr: boolean;
	begin
		if (falling_edge(qclk)) then
			if (reset = '1') then
				state <= ST_IDLE;
				ncs <= '1';
				sck <= '0';
				ldac <= '1';
				spi_amosi <= '0';
				tcnt <= 0;
				bcnt <= 0;
				chan <= '0';
				-- start quiet: no dither noise after reset until there is sound
				quiet_l <= QUIET_LEN;
				quiet_r <= QUIET_LEN;
				last_l <= (others => '0');
				last_r <= (others => '0');
			else

				if (p_stb = '1') then
					-- silence detection, per channel
					if (p_l = last_l) then
						if (quiet_l < QUIET_LEN) then quiet_l <= quiet_l + 1; end if;
					else
						quiet_l <= 0;
					end if;
					if (p_r = last_r) then
						if (quiet_r < QUIET_LEN) then quiet_r <= quiet_r + 1; end if;
					else
						quiet_r <= 0;
					end if;
					last_l <= p_l;
					last_r <= p_r;
					dl := DITHER and quiet_l < QUIET_LEN;
					dr := DITHER and quiet_r < QUIET_LEN;
					-- the LFSR has 32 bits; SHIFT is at most 8
					code_l <= quantize(p_l,
							unsigned(lfsr(SHIFT-1 downto 0)),
							unsigned(lfsr(SHIFT+7 downto 8)), dl);
					code_r <= quantize(p_r,
							unsigned(lfsr(SHIFT+15 downto 16)),
							unsigned(lfsr(SHIFT+23 downto 24)), dr);
				end if;

				case state is
				when ST_IDLE =>
					ldac <= '1';
					if (p_stb = '1') then
						-- codes are ready in the next cycle
						chan <= '0';
						tcnt <= 0;
						state <= ST_SETUP;
					end if;

				when ST_SETUP =>
					-- select the chip and put out the first bit; wait one SCK phase
					-- (CS setup, >= 15 ns)
					if (tcnt = 0) then
						ncs <= '0';
						-- 15: A/B, 14: -, 13: /GA (1 = 1x gain), 12: /SHDN (1 = active), 11-0: data
						if (chan = '0') then
							sreg <= '0' & '0' & '1' & '1' & code_l;
							spi_amosi <= '0';
						else
							sreg <= '1' & '0' & '1' & '1' & code_r;
							spi_amosi <= '1';
						end if;
					end if;
					if (tcnt = HALF - 1) then
						tcnt <= 0;
						bcnt <= 0;
						state <= ST_SHIFT;
					else
						tcnt <= tcnt + 1;
					end if;

				when ST_SHIFT =>
					-- 16 SCK cycles: the DAC takes the data on the rising edge; the next
					-- bit is put out on the falling edge
					if (tcnt = HALF - 1) then
						tcnt <= 0;
						if (bcnt mod 2 = 0) then
							sck <= '1';
						else
							sck <= '0';
							sreg <= sreg(14 downto 0) & '0';
							spi_amosi <= sreg(14);
						end if;
						if (bcnt = 31) then
							state <= ST_HOLD;
						else
							bcnt <= bcnt + 1;
						end if;
					else
						tcnt <= tcnt + 1;
					end if;

				when ST_HOLD =>
					-- SCK is low; one more SCK phase before /CS goes high
					if (tcnt = HALF - 1) then
						tcnt <= 0;
						ncs <= '1';
						state <= ST_GAP;
					else
						tcnt <= tcnt + 1;
					end if;

				when ST_GAP =>
					-- /CS high for one SCK phase (>= 15 ns between the two frames,
					-- >= 40 ns from /CS high to /LDAC low)
					if (tcnt = HALF - 1) then
						tcnt <= 0;
						if (chan = '0') then
							chan <= '1';
							state <= ST_SETUP;
						else
							ldac <= '0';
							state <= ST_LDAC;
						end if;
					else
						tcnt <= tcnt + 1;
					end if;

				when ST_LDAC =>
					-- both DAC outputs change at the falling edge of /LDAC
					if (tcnt = LDAC_LEN - 1) then
						tcnt <= 0;
						ldac <= '1';
						state <= ST_IDLE;
					else
						tcnt <= tcnt + 1;
					end if;
				end case;
			end if;
		end if;
	end process;

	spi_naudio <= ncs;
	spi_aclk <= sck;
	nldac <= ldac;

end Behavioral;
