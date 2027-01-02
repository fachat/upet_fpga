----------------------------------------------------------------------------------
-- Testbench for the audio path: AudioDma -> AudioMixer -> AudioOutMCP48
-- (8 bit, MCP4802) and AudioOutMCP48 (12 bit, MCP4822) in parallel.
--
-- An MCP48x2 model decodes the SPI frames and checks the /LDAC timing.
-- Checks:
--   - /LDAC period is exactly 1125 qclk cycles (48 kHz at 54 MHz)
--   - gain bit (1x) and /SHDN bit in every frame, channel A = left
--   - direct write ($e83c/$e83d): output follows (dithered, then exact)
--   - mixer volume ($fa bank) scales the output
--   - DMA playback in stereo at 44100 Hz: the sample values reach the DAC
--   - DMA rate in Hz: at 8000 Hz each sample lasts exactly 6 output samples
--     (TB_INTERP: the values in between are interpolated instead)
--   - a third stage (12 bit) with droop filter (a = 1/8) and soft start
--     (64 samples), fed by the testbench: ramp from 0 to the middle after
--     start, step response -a, 1+a, 1, and saturation
--
-- Run: see audio.mk (ISim, fuse)
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity tb_audio is
	generic (TB_INTERP: boolean := false);	-- AudioDma with interpolation
end tb_audio;

architecture sim of tb_audio is

	constant QPER: time := 18518 ps;	-- 54 MHz

	signal qclk: std_logic := '0';
	signal dotclk: unsigned(1 downto 0) := "00";
	signal phi2: std_logic := '0';
	signal reset: std_logic := '1';

	-- CPU bus (phi2 domain)
	signal dma_sel, mix_sel, rwb: std_logic := '0';
	signal regsel: std_logic_vector(3 downto 0) := (others => '0');
	signal din: std_logic_vector(7 downto 0) := (others => '0');
	signal dma_dout, mix_dout: std_logic_vector(7 downto 0);
	signal irq: std_logic;

	-- DMA
	signal dma_req, dma_ack: std_logic := '0';
	signal dma_addr: std_logic_vector(19 downto 0);
	signal vdin: std_logic_vector(7 downto 0) := (others => '0');

	signal snd_l, snd_r: std_logic_vector(15 downto 0);
	signal zero16: std_logic_vector(15 downto 0) := (others => '0');
	signal mix_l, mix_r: std_logic_vector(15 downto 0);
	signal mix_stb: std_logic;

	signal ncs8, sck8, mosi8, nldac8: std_logic;
	signal ncs12, sck12, mosi12, nldac12: std_logic;
	signal ncsf, sckf, mosif, nldacf: std_logic;
	signal t_l, t_r: std_logic_vector(15 downto 0) := (others => '0');
	signal dacf_a, dacf_b: std_logic_vector(11 downto 0) := (others => '0');
	signal dacf_upd: integer := 0;
	signal ramp_ok: boolean := false;

	-- DAC model outputs (codes, left aligned in 12 bits)
	signal dac8_a, dac8_b: std_logic_vector(11 downto 0) := (others => '0');
	signal dac12_a, dac12_b: std_logic_vector(11 downto 0) := (others => '0');
	signal dac8_upd, dac12_upd: integer := 0;	-- /LDAC count

	signal cyc: integer := 0;
	signal done: boolean := false;
	shared variable errors: integer := 0;

	type mem_t is array(0 to 15) of std_logic_vector(7 downto 0);
	constant MEM: mem_t := (x"10", x"f0", x"20", x"e0", x"30", x"d0", x"40", x"c0",
				x"50", x"b0", x"60", x"a0", x"70", x"90", x"80", x"80");

	procedure fail(msg: string) is
	begin
		report "ERROR: " & msg severity error;
		errors := errors + 1;
	end procedure;

	function hex(v: std_logic_vector) return string is
		constant digits: string(1 to 16) := "0123456789abcdef";
		variable r: string(1 to (v'length + 3) / 4);
		variable x: unsigned(((v'length + 3) / 4) * 4 - 1 downto 0);
	begin
		x := resize(unsigned(v), x'length);
		for i in r'range loop
			r(i) := digits(to_integer(x(x'high - (i-1)*4 downto x'high - (i-1)*4 - 3)) + 1);
		end loop;
		return r;
	end function;

	component AudioDma is
	Generic (FS_HZ: integer := 48000; INTERP: boolean := false);
	Port (
		phi2: in std_logic; sel: in std_logic; rwb: in std_logic;
		regsel: in std_logic_vector(3 downto 0);
		din: in std_logic_vector(7 downto 0); dout: out std_logic_vector(7 downto 0);
		irq: out std_logic;
		qclk: in std_logic; dotclk: in std_logic_vector(1 downto 0);
		vdin: in std_logic_vector(7 downto 0);
		dma_req: out std_logic; dma_ack: in std_logic;
		dma_addr: out std_logic_vector(19 downto 0);
		tick: in std_logic;
		snd_l: out std_logic_vector(15 downto 0); snd_r: out std_logic_vector(15 downto 0);
		reset: in std_logic);
	end component;

begin

	qclk <= not qclk after QPER / 2 when not done;

	-- dotclk counts on rising qclk; phi2 = dotclk(1) (13.5 MHz CPU cycle),
	-- so phi2 falls at the qclk falling edge where dotclk = "11" ends... close
	-- enough for the register interface
	clk_p: process(qclk)
	begin
		if rising_edge(qclk) then
			dotclk <= dotclk + 1;
			cyc <= cyc + 1;
		end if;
	end process;
	phi2 <= dotclk(1);

	dma: AudioDma
		generic map (FS_HZ => 48000, INTERP => TB_INTERP)
		port map (
		phi2, dma_sel, rwb, regsel, din, dma_dout, irq,
		qclk, std_logic_vector(dotclk), vdin,
		dma_req, dma_ack, dma_addr,
		mix_stb,
		snd_l, snd_r, reset);

	mix: entity work.AudioMixer
	generic map (CLK_HZ => 54000000, FS_HZ => 48000, OUT_TYPE => 0)
	port map (
		phi2, mix_sel, rwb, regsel, din, mix_dout,
		qclk,
		snd_l, snd_r, zero16, zero16, zero16,
		mix_l, mix_r, mix_stb,
		reset);

	out8: entity work.AudioOutMCP48
	generic map (BITS => 8, DITHER => true, SCK_DIV => 8)
	port map (qclk, mix_l, mix_r, mix_stb, ncs8, sck8, mosi8, nldac8, reset);

	out12: entity work.AudioOutMCP48
	generic map (BITS => 12, DITHER => true, SCK_DIV => 8)
	port map (qclk, mix_l, mix_r, mix_stb, ncs12, sck12, mosi12, nldac12, reset);

	outf: entity work.AudioOutMCP48
	generic map (BITS => 12, DITHER => true, SCK_DIV => 8,
		DROOP => 32, SOFT_START => true, RAMP_LOG2 => 6)
	port map (qclk, t_l, t_r, mix_stb, ncsf, sckf, mosif, nldacf, reset);

	dacf_p: process
		variable sr: std_logic_vector(15 downto 0);
		variable n: integer;
		variable a_in, b_in: std_logic_vector(11 downto 0) := (others => '0');
	begin
		wait until falling_edge(ncsf) or falling_edge(nldacf);
		if (nldacf = '0') then
			dacf_a <= a_in;
			dacf_b <= b_in;
			dacf_upd <= dacf_upd + 1;
		else
			n := 0;
			loop
				wait until rising_edge(sckf) or rising_edge(ncsf);
				exit when ncsf = '1';
				sr := sr(14 downto 0) & mosif;
				n := n + 1;
			end loop;
			if (n /= 16) then
				fail("filter: frame with " & integer'image(n) & " bits");
			elsif (sr(15) = '0') then
				a_in := sr(11 downto 0);
			else
				b_in := sr(11 downto 0);
			end if;
		end if;
	end process;

	-- soft start: 64 samples from 0 to $800 in steps of 32 (+-1 dither)
	ramp_p: process
		variable last, va, vb: integer;
	begin
		wait until dacf_upd'event;
		last := to_integer(unsigned(dacf_a));
		if (last > 1 or dacf_b /= dacf_a) then
			fail("soft start: first sample A=" & hex(dacf_a) & " B=" & hex(dacf_b));
		end if;
		for i in 1 to 63 loop
			wait until dacf_upd'event;
			va := to_integer(unsigned(dacf_a));
			vb := to_integer(unsigned(dacf_b));
			if (va - last < 30 or va - last > 34 or abs(vb - va) > 2) then
				fail("soft start: step " & integer'image(i) & " A=" & hex(dacf_a) & " B=" & hex(dacf_b));
			end if;
			last := va;
		end loop;
		for i in 1 to 4 loop
			wait until dacf_upd'event;
		end loop;
		if (abs(to_integer(unsigned(dacf_a)) - 16#800#) > 1) then
			fail("soft start: end A=" & hex(dacf_a));
		else
			report "soft start: ramp 0 .. $800 in 64 samples ok";
		end if;
		ramp_ok <= true;
		wait;
	end process;

	-- memory: answer a DMA request with one byte, data valid at the falling
	-- qclk where dotclk = "11" (dma_ce)
	mem_p: process(qclk)
	begin
		if rising_edge(qclk) then
			dma_ack <= '0';
			if (dotclk = "10" and dma_req = '1') then
				dma_ack <= '1';
				vdin <= MEM(to_integer(unsigned(dma_addr(3 downto 0))));
			end if;
		end if;
	end process;

	-- MCP48x2 models
	dac8_p: process
		variable sr: std_logic_vector(15 downto 0);
		variable n: integer;
		variable a_in, b_in: std_logic_vector(11 downto 0) := (others => '0');
		variable last_ldac: integer := -1;
	begin
		wait until falling_edge(ncs8) or falling_edge(nldac8);
		if (nldac8 = '0') then
			-- LDAC
			dac8_a <= a_in;
			dac8_b <= b_in;
			dac8_upd <= dac8_upd + 1;
			if (last_ldac >= 0 and cyc - last_ldac /= 1125) then
				fail("8 bit: /LDAC period " & integer'image(cyc - last_ldac));
			end if;
			last_ldac := cyc;
			if (ncs8 = '0') then
				fail("8 bit: /LDAC while /CS low");
			end if;
		else
			n := 0;
			loop
				wait until rising_edge(sck8) or rising_edge(ncs8);
				exit when ncs8 = '1';
				sr := sr(14 downto 0) & mosi8;
				n := n + 1;
			end loop;
			if (n /= 16) then
				fail("8 bit: frame with " & integer'image(n) & " bits");
			elsif (sr(13) /= '1' or sr(12) /= '1') then
				fail("8 bit: gain / shutdown bits wrong");
			elsif (sr(3 downto 0) /= "0000") then
				fail("8 bit: low bits not 0");
			elsif (sr(15) = '0') then
				a_in := sr(11 downto 0);
			else
				b_in := sr(11 downto 0);
			end if;
		end if;
	end process;

	dac12_p: process
		variable sr: std_logic_vector(15 downto 0);
		variable n: integer;
		variable a_in, b_in: std_logic_vector(11 downto 0) := (others => '0');
	begin
		wait until falling_edge(ncs12) or falling_edge(nldac12);
		if (nldac12 = '0') then
			dac12_a <= a_in;
			dac12_b <= b_in;
			dac12_upd <= dac12_upd + 1;
		else
			n := 0;
			loop
				wait until rising_edge(sck12) or rising_edge(ncs12);
				exit when ncs12 = '1';
				sr := sr(14 downto 0) & mosi12;
				n := n + 1;
			end loop;
			if (n /= 16) then
				fail("12 bit: frame with " & integer'image(n) & " bits");
			elsif (sr(15) = '0') then
				a_in := sr(11 downto 0);
			else
				b_in := sr(11 downto 0);
			end if;
		end if;
	end process;

	stim: process

		-- CPU write: set up the bus while phi2 is high, data taken at phi2 falling
		procedure wr(bank_mix: boolean; reg: integer; val: integer) is
		begin
			wait until rising_edge(phi2);
			rwb <= '0';
			regsel <= std_logic_vector(to_unsigned(reg, 4));
			din <= std_logic_vector(to_unsigned(val, 8));
			if bank_mix then mix_sel <= '1'; else dma_sel <= '1'; end if;
			wait until falling_edge(phi2);
			wait for 1 ns;
			dma_sel <= '0'; mix_sel <= '0'; rwb <= '1';
		end procedure;

		procedure rd(bank_mix: boolean; reg: integer; val: out std_logic_vector(7 downto 0)) is
		begin
			wait until rising_edge(phi2);
			rwb <= '1';
			regsel <= std_logic_vector(to_unsigned(reg, 4));
			if bank_mix then mix_sel <= '1'; else dma_sel <= '1'; end if;
			wait until falling_edge(phi2);
			if bank_mix then val := mix_dout; else val := dma_dout; end if;
			wait for 1 ns;
			dma_sel <= '0'; mix_sel <= '0';
		end procedure;

		procedure wait_samples(n: integer) is
			variable t: integer;
		begin
			t := dac8_upd + n;
			while dac8_upd < t loop
				wait until dac8_upd'event;
			end loop;
		end procedure;

		procedure expect8(a, b: integer; tol: integer; what: string) is
			variable va, vb: integer;
		begin
			va := to_integer(unsigned(dac8_a(11 downto 4)));
			vb := to_integer(unsigned(dac8_b(11 downto 4)));
			if (abs(va - a) > tol or abs(vb - b) > tol) then
				fail(what & ": 8 bit DAC A=" & hex(dac8_a(11 downto 4)) & " B=" & hex(dac8_b(11 downto 4)));
			else
				report what & ": 8 bit DAC A=" & hex(dac8_a(11 downto 4)) & " B=" & hex(dac8_b(11 downto 4)) & " ok";
			end if;
		end procedure;

		procedure expect12(a, b: integer; tol: integer; what: string) is
			variable va, vb: integer;
		begin
			va := to_integer(unsigned(dac12_a));
			vb := to_integer(unsigned(dac12_b));
			if (abs(va - a) > tol or abs(vb - b) > tol) then
				fail(what & ": 12 bit DAC A=" & hex(dac12_a) & " B=" & hex(dac12_b));
			else
				report what & ": 12 bit DAC A=" & hex(dac12_a) & " B=" & hex(dac12_b) & " ok";
			end if;
		end procedure;

		variable v: std_logic_vector(7 downto 0);
		variable seen: std_logic_vector(0 to 255);
		variable cnt: integer;
		type rec_t is array(0 to 119) of integer;
		variable rec: rec_t;
		variable k, pb, nb: integer;
	begin
		rwb <= '1';
		wait for 200 ns;
		reset <= '0';

		-- registers
		rd(true, 0, v);
		if (v /= x"fa") then fail("bank $fa: $e800 reads " & hex(v)); end if;
		rd(true, 1, v);
		if (v /= x"80") then fail("DMA volume left after reset " & hex(v)); end if;
		rd(true, 15, v);
		if (v /= x"00") then fail("output type " & hex(v)); end if;

		-- idle: middle of the range
		wait_samples(4);
		expect8(16#80#, 16#80#, 0, "idle");
		expect12(16#800#, 16#800#, 0, "idle");

		-- direct writes
		wr(false, 12, 16#c0#);
		wr(false, 13, 16#30#);
		wait_samples(3);
		expect8(16#c0#, 16#30#, 1, "direct, dithered");
		expect12(16#c00#, 16#300#, 1, "direct, dithered");
		rd(false, 12, v);
		if (v /= x"c0") then fail("R12 reads " & hex(v)); end if;
		-- after 1023 unchanged samples, dither is off: exact values
		wait_samples(1030);
		expect8(16#c0#, 16#30#, 0, "direct, quiet");
		expect12(16#c00#, 16#300#, 0, "direct, quiet");

		-- volume: left at 0.5, right at 0 (off)
		wr(true, 1, 16#40#);
		wr(true, 2, 16#00#);
		wait_samples(3);
		expect8(16#a0#, 16#80#, 1, "volume");
		expect12(16#a00#, 16#800#, 1, "volume");
		-- 2x (saturates: $c0 is +$4000, 2x = $7fff max)
		wr(true, 1, 16#ff#);
		wait_samples(3);
		expect8(16#ff#, 16#80#, 1, "volume 2x");
		wr(true, 1, 16#80#);
		wr(true, 2, 16#80#);

		-- DMA, stereo, 16 bytes from address 0, 44100 Hz ($ac44)
		wr(false, 0, 0); wr(false, 1, 0); wr(false, 2, 0);
		wr(false, 3, 16); wr(false, 4, 0); wr(false, 5, 0);
		wr(false, 6, 16#44#); wr(false, 7, 16#ac#);
		rd(false, 7, v);
		if (v /= x"ac") then fail("rate high reads " & hex(v)); end if;
		wr(false, 15, 16#05#);	-- stereo, active
		seen := (others => '0');
		cnt := 0;
		for i in 0 to 30 loop
			wait_samples(1);
			seen(to_integer(unsigned(dac8_a(11 downto 4)))) := '1';
			seen(to_integer(unsigned(dac8_b(11 downto 4)))) := '1';
			rd(false, 15, v);
			exit when v(0) = '0';
		end loop;
		if (v(0) /= '0') then
			fail("DMA did not end");
		end if;
		-- the last pair reaches the DAC one output sample after the DMA ends
		wait_samples(2);
		seen(to_integer(unsigned(dac8_a(11 downto 4)))) := '1';
		seen(to_integer(unsigned(dac8_b(11 downto 4)))) := '1';
		-- left: 10 20 .. 80, right: f0 e0 .. 90 80 (dithered +-1)
		for i in 0 to 15 loop
			v := MEM(i);
			if (seen(to_integer(unsigned(v))) = '1'
					or seen(to_integer(unsigned(v)) + 1) = '1'
					or seen(to_integer(unsigned(v)) - 1) = '1') then
				cnt := cnt + 1;
			end if;
		end loop;
		-- with interpolation, the exact values are not always hit
		if (TB_INTERP) then
			report "DMA: " & integer'image(cnt) & " of 16 samples seen at the DAC (interpolated)";
		elsif (cnt /= 16) then
			fail("DMA: only " & integer'image(cnt) & " of 16 samples seen at the DAC");
		else
			report "DMA: all 16 samples seen at the DAC";
		end if;
		-- the last pair stays
		wait_samples(2);
		expect8(16#80#, 16#80#, 1, "after DMA");

		-- DMA, mono left, 16 bytes at 8000 Hz ($1f40): each byte lasts exactly
		-- 6 output samples. With interpolation, the values go in 6 steps from
		-- one byte to the next
		wr(false, 6, 16#40#); wr(false, 7, 16#1f#);
		wr(false, 15, 16#01#);	-- mono, channel 0, active
		for i in 0 to 119 loop
			wait_samples(1);
			rec(i) := to_integer(unsigned(dac12_a));
		end loop;
		-- start: the 12 bit value of the byte before the DMA ($80)
		k := 0;
		while (k < 119 and abs(rec(k) - 16#800#) <= 1) loop k := k + 1; end loop;
		if (not TB_INTERP) then
			for j in 0 to 13 loop
				-- byte j lasts 6 samples
				for i in 0 to 5 loop
					if (abs(rec(k + 6*j + i) - to_integer(unsigned(MEM(j))) * 16) > 1) then
						fail("8 kHz: byte " & integer'image(j) & " sample " & integer'image(i)
							& " is " & integer'image(rec(k + 6*j + i)));
					end if;
				end loop;
			end loop;
			report "8 kHz DMA: 14 bytes of exactly 6 output samples each";
		else
			-- interpolated: from the previous byte (pb) to the next one (nb) in
			-- 6 steps (the first recorded value is already the first step); the
			-- steps are (nb - pb) / 6 apart (+-3: dither and rounding)
			cnt := 0;
			for j in 0 to 13 loop
				if (j = 0) then pb := 16#800#; else pb := to_integer(unsigned(MEM(j-1))) * 16; end if;
				nb := to_integer(unsigned(MEM(j))) * 16;
				for i in 0 to 5 loop
					if (abs(rec(k + 6*j + i) - (pb + ((nb - pb) * (i + 1)) / 6)) > 3) then
						cnt := cnt + 1;
						if (cnt < 5) then
							fail("8 kHz interpolated: byte " & integer'image(j) & " step " & integer'image(i)
								& " is " & integer'image(rec(k + 6*j + i)) & ", expected "
								& integer'image(pb + ((nb - pb) * (i + 1)) / 6));
						end if;
					end if;
				end loop;
			end loop;
			if (cnt = 0) then
				report "8 kHz DMA interpolated: 14 bytes in 6 linear steps each";
			end if;
		end if;
		wait_samples(30);

		-- droop filter, a = 1/8: step of +$2000 left, -$2000 right gives
		-- -a, 1+a, 1 times the step: $7c0 $a40 $a00 / $840 $5c0 $600
		if (not ramp_ok) then wait until ramp_ok; end if;
		wait until falling_edge(qclk) and mix_stb = '1';
		t_l <= x"2000";
		t_r <= x"e000";
		-- that strobe took the old value; the new one comes one sample later
		cnt := dacf_upd + 1;
		while dacf_upd < cnt loop wait until dacf_upd'event; end loop;
		for i in 0 to 2 loop
			cnt := dacf_upd + 1;
			while dacf_upd < cnt loop wait until dacf_upd'event; end loop;
			case i is
			when 0 =>
				if (abs(to_integer(unsigned(dacf_a)) - 16#7c0#) > 1 or abs(to_integer(unsigned(dacf_b)) - 16#840#) > 1) then
					fail("droop step 0: A=" & hex(dacf_a) & " B=" & hex(dacf_b)); end if;
			when 1 =>
				if (abs(to_integer(unsigned(dacf_a)) - 16#a40#) > 1 or abs(to_integer(unsigned(dacf_b)) - 16#5c0#) > 1) then
					fail("droop step 1: A=" & hex(dacf_a) & " B=" & hex(dacf_b)); end if;
			when others =>
				if (abs(to_integer(unsigned(dacf_a)) - 16#a00#) > 1 or abs(to_integer(unsigned(dacf_b)) - 16#600#) > 1) then
					fail("droop step 2: A=" & hex(dacf_a) & " B=" & hex(dacf_b)); end if;
			end case;
			report "droop step " & integer'image(i) & ": A=" & hex(dacf_a) & " B=" & hex(dacf_b);
		end loop;
		-- full scale step: saturates, no wrap around
		wait until falling_edge(qclk) and mix_stb = '1';
		t_l <= x"8000";
		t_r <= x"7fff";
		cnt := dacf_upd + 2;
		while dacf_upd < cnt loop wait until dacf_upd'event; end loop;
		wait until falling_edge(qclk) and mix_stb = '1';
		t_l <= x"7fff";
		t_r <= x"8000";
		cnt := dacf_upd + 1;
		while dacf_upd < cnt loop wait until dacf_upd'event; end loop;
		for i in 0 to 1 loop
			cnt := dacf_upd + 1;
			while dacf_upd < cnt loop wait until dacf_upd'event; end loop;
			-- -a and 1+a of the full scale step, both saturated (dither: +-1)
			if (i = 0 and (unsigned(dacf_a) > 1 or unsigned(dacf_b) < 16#ffe#)) or
					(i = 1 and (unsigned(dacf_a) < 16#ffe# or unsigned(dacf_b) > 1)) then
				fail("droop saturation " & integer'image(i) & ": A=" & hex(dacf_a) & " B=" & hex(dacf_b));
			end if;
		end loop;
		report "droop saturation: A=" & hex(dacf_a) & " B=" & hex(dacf_b);

		report "tb_audio: done, " & integer'image(errors) & " errors, "
			& integer'image(dac8_upd) & " samples" severity note;
		if errors = 0 then
			report "TEST PASSED" severity note;
		else
			report "TEST FAILED" severity note;
		end if;
		done <= true;
		wait;
	end process;

end sim;
