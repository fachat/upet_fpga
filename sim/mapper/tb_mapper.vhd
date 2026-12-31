----------------------------------------------------------------------------------
-- tb_mapper
--
-- Self-checking test suite for vhdl/MapperPET.vhd (entity Mapper).
--
-- Every bus cycle the testbench runs is compared in full (RA and all selects)
-- against the reference model in mapper_tb_pkg. On top of that, each test
-- group checks hand-derived literal values for the feature it covers, so the
-- model itself is cross-checked against the documented behaviour.
--
-- Groups:
--   G01 reset                    G09 wp_rom9/A/B/PET
--   G02 valid cycle (vda/vpa)    G10 bus_window_9/c, bus_win_9/c_is_io
--   G03 bank latch / RA(19:16)   G11 screenb0, vidblock, vsize
--   G04 forceb0                  G12 isnocolmap
--   G05 lowbank                  G13 page9_map
--   G06 hibank                   G14 ffsel / iosel
--   G07 8296 config register     G15 is8296 input
--   G08 boot                     G16 random cross-check against the model
--   G17 extended RAM banks $20-$2F (ext_ram, ublane)
--   G18 HSG card window at $AFxx (hsg_on, hsgsel)
--
-- Generics:
--   RANDOM_VECTORS  number of random cycles in G16
--   SEED            seed for G16
--   VERBOSE         print every mismatch (true) or only the first 20 per group
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.mapper_tb_pkg.all;

entity tb_mapper is
	generic (
		RANDOM_VECTORS : natural  := 200000;
		SEED           : positive := 1;
		VERBOSE        : boolean  := false
	);
end entity;

architecture sim of tb_mapper is

	signal A      : std_logic_vector(15 downto 8) := x"00";
	signal D      : std_logic_vector(7 downto 0)  := x"00";
	signal reset  : std_logic := '1';
	signal phi2   : std_logic := '0';
	signal vpa    : std_logic := '0';
	signal vda    : std_logic := '1';
	signal vpb    : std_logic := '1';
	signal rwb    : std_logic := '1';
	signal qclk   : std_logic := '0';
	signal cfgld  : std_logic := '0';

	signal c      : map_cfg_t := CFG_DEFAULT;

	signal o_valid, o_ffsel, o_iosel, o_iowin, o_memsel, o_vramsel, o_framsel, o_dbg : std_logic;
	signal o_ublane : std_logic;
	signal hsg_on : std_logic := '0';
	signal o_hsgsel : std_logic;
	signal o_ra   : std_logic_vector(19 downto 8);

begin

	dut: entity work.Mapper
	port map (
		A              => A,
		D              => D,
		reset          => reset,
		phi2           => phi2,
		vpa            => vpa,
		vda            => vda,
		vpb            => vpb,
		rwb            => rwb,
		qclk           => qclk,
		cfgld          => cfgld,
		is_valid_cycle => o_valid,
		RA             => o_ra,
		ffsel          => o_ffsel,
		iosel          => o_iosel,
		iowin          => o_iowin,
		memsel         => o_memsel,
		vramsel        => o_vramsel,
		framsel        => o_framsel,
		hsg_on         => hsg_on,
		hsgsel         => o_hsgsel,
		boot           => c.boot,
		lowbank        => c.lowbank,
		hibank         => c.hibank,
		vidblock       => c.vidblock,
		vsize          => c.vsize,
		wp_rom9        => c.wp_rom9,
		wp_romA        => c.wp_romA,
		wp_romB        => c.wp_romB,
		wp_romPET      => c.wp_romPET,
		bus_window_9   => c.bus_window_9,
		bus_window_c   => c.bus_window_c,
		bus_win_9_is_io=> c.bus_win_9_is_io,
		bus_win_c_is_io=> c.bus_win_c_is_io,
		page9_map      => c.page9_map,
		forceb0        => c.forceb0,
		screenb0       => c.screenb0,
		is8296         => c.is8296,
		isnocolmap     => c.isnocolmap,
		dbgout         => o_dbg,
		ext_ram        => c.ext_ram,
		ublane         => o_ublane
	);

	-- qclk only appears in a sensitivity list of the mapper; keep it running anyway
	qclk <= not qclk after 5 ns;

	stim: process

		variable cc          : map_cfg_t := CFG_DEFAULT;	-- current configuration
		variable shadow_cfg  : slv8 := x"00";				-- expected 8296 register
		variable cur_bank    : slv8 := x"00";				-- expected latched bank
		variable errors      : natural := 0;
		variable checks      : natural := 0;
		variable g_errors    : natural := 0;
		variable g_checks    : natural := 0;
		variable g_name      : string(1 to 40);
		variable total_groups, failed_groups : natural := 0;
		variable s1, s2      : positive;
		variable r           : real;

		------------------------------------------------------------------
		-- bookkeeping

		procedure begin_group(name : string) is
		begin
			g_name := (others => ' ');
			g_name(1 to name'length) := name;
			g_errors := 0;
			g_checks := 0;
		end procedure;

		procedure end_group is
		begin
			total_groups := total_groups + 1;
			if g_errors = 0 then
				report "PASS  " & g_name & integer'image(g_checks) & " checks";
			else
				failed_groups := failed_groups + 1;
				report "FAIL  " & g_name & integer'image(g_errors) & " of "
					& integer'image(g_checks) & " checks failed" severity error;
			end if;
		end procedure;

		procedure fail(msg : string) is
		begin
			errors := errors + 1;
			g_errors := g_errors + 1;
			if VERBOSE or g_errors <= 20 then
				report msg severity error;
			end if;
		end procedure;

		impure function got return map_out_t is
			variable o : map_out_t;
		begin
			o.valid := o_valid; o.ffsel := o_ffsel; o.iosel := o_iosel; o.iowin := o_iowin;
			o.memsel := o_memsel; o.vramsel := o_vramsel; o.framsel := o_framsel; o.ra := o_ra;
			o.ublane := o_ublane;
			return o;
		end function;

		impure function ctx_str return string is
		begin
			return "bank=$" & to_hstring(cur_bank) & " A=$" & to_hstring(A) & "xx"
				& " rwb=" & bit_str(rwb) & " vda/vpa=" & bit_str(vda) & bit_str(vpa)
				& " cfg_mp=$" & to_hstring(shadow_cfg);
		end function;

		-- literal expectations
		procedure expect(what : string; g, e : std_logic) is
		begin
			checks := checks + 1; g_checks := g_checks + 1;
			if g /= e then
				fail(what & ": got " & bit_str(g) & " expected " & bit_str(e) & " [" & ctx_str & "]");
			end if;
		end procedure;

		procedure expect(what : string; g, e : std_logic_vector) is
		begin
			checks := checks + 1; g_checks := g_checks + 1;
			if g /= e then
				fail(what & ": got " & to_string(g) & " expected " & to_string(e) & " [" & ctx_str & "]");
			end if;
		end procedure;

		-- full comparison against the reference model
		procedure check_model(tag : string := "") is
			variable e : map_out_t;
			variable g : map_out_t;
		begin
			e := map_ref(cc, shadow_cfg, cur_bank, A, rwb, vda, vpa);
			g := got;
			checks := checks + 1; g_checks := g_checks + 1;
			if g /= e then
				fail("model mismatch " & tag & " [" & ctx_str & "]" & LF
					& "    got      " & out_str(g) & LF
					& "    expected " & out_str(e) & LF
					& "    config   " & cfg_str(cc));
			end if;
		end procedure;

		------------------------------------------------------------------
		-- bus protocol

		-- one CPU cycle: bank byte on D while phi2 is low (latch transparent),
		-- then phi2 high; D changes to a data value to prove the bank stays
		-- latched. Ends with phi2 high and all outputs settled.
		procedure cycle(bnk : slv8; page : slv8; rw : std_logic := '1';
		                v_da : std_logic := '1'; v_pa : std_logic := '0') is
		begin
			c     <= cc;
			phi2  <= '0';
			cfgld <= '0';
			D     <= bnk;
			A     <= page;
			rwb   <= rw;
			vda   <= v_da;
			vpa   <= v_pa;
			wait for 10 ns;
			phi2  <= '1';
			wait for 2 ns;
			D     <= not bnk;
			wait for 8 ns;
			if cc.forceb0 = '1' or reset = '1' then
				cur_bank := x"00";
			else
				cur_bank := bnk;
			end if;
		end procedure;

		-- cycle + full model check
		procedure mcycle(bnk : slv8; page : slv8; rw : std_logic := '1';
		                 v_da : std_logic := '1'; v_pa : std_logic := '0') is
		begin
			cycle(bnk, page, rw, v_da, v_pa);
			check_model;
		end procedure;

		-- write to the 8296 configuration register: cfgld and rwb=0 while phi2
		-- is high, value latched on the falling edge of phi2
		procedure write_cfg(val : slv8; ld : std_logic := '1'; rw : std_logic := '0') is
		begin
			c     <= cc;
			phi2  <= '0';
			cfgld <= '0';
			D     <= x"00";
			A     <= x"FF";
			rwb   <= rw;
			vda   <= '1';
			vpa   <= '0';
			wait for 10 ns;
			phi2  <= '1';
			wait for 2 ns;
			D     <= val;
			cfgld <= ld;
			wait for 8 ns;
			phi2  <= '0';
			wait for 2 ns;
			cfgld <= '0';
			rwb   <= '1';
			if ld = '1' and rw = '0' then
				shadow_cfg := val;
			end if;
			wait for 3 ns;
		end procedure;

		procedure do_reset is
		begin
			cc := CFG_DEFAULT;
			c <= cc;
			reset <= '1';
			phi2 <= '0';
			D <= x"FF";
			wait for 20 ns;
			reset <= '0';
			shadow_cfg := x"00";
			cur_bank := x"00";
			wait for 5 ns;
		end procedure;

		------------------------------------------------------------------
		-- random helpers

		impure function rnd(n : positive) return natural is
		begin
			uniform(s1, s2, r);
			return integer(trunc(r * real(n))) mod n;
		end function;

		impure function rslv(w : positive) return std_logic_vector is
		begin
			return std_logic_vector(to_unsigned(rnd(2**w), w));
		end function;

		impure function rbit return std_logic is
		begin
			if rnd(2) = 1 then return '1'; else return '0'; end if;
		end function;

		function sl_of(b : boolean) return std_logic is
		begin
			if b then return '1'; else return '0'; end if;
		end function;

		function pg(n : natural) return slv8 is
		begin
			return std_logic_vector(to_unsigned(n, 8));
		end function;

		function bit_of(n, i : natural) return std_logic is
		begin
			if (n / 2**i) mod 2 = 1 then return '1'; else return '0'; end if;
		end function;

		variable rw    : std_logic;
		variable e_fr  : std_logic;
		variable blk   : natural;
		variable ref   : map_out_t;
		variable nlabel: natural;

	begin
		s1 := SEED;
		s2 := 7919;
		do_reset;

		------------------------------------------------------------------
		begin_group("G01 reset");
		-- load a non-zero 8296 register, then reset must clear it
		write_cfg(x"FF");
		cycle(x"00", x"C0");
		check_model;
		expect("8296 mapping active before reset: RA(16)", o_ra(16), '1');
		do_reset;
		cycle(x"00", x"C0");
		check_model;
		expect("cfg_mp cleared by reset: RA(16)", o_ra(16), '0');
		expect("cfg_mp cleared by reset: iosel off at $C0", o_iosel, '0');
		-- while reset is held, the bank latch is forced to 0 whatever D holds
		reset <= '1';
		cycle(x"15", x"20");
		expect("bank forced 0 in reset: RA(19:16)", o_ra(19 downto 16), "0000");
		expect("bank forced 0 in reset: memsel", o_memsel, '0');
		reset <= '0';
		wait for 5 ns;
		cycle(x"15", x"20");
		check_model;
		expect("bank after reset release: RA(19:16)", o_ra(19 downto 16), "0101");
		expect("bank after reset release: memsel", o_memsel, '1');
		end_group;

		------------------------------------------------------------------
		begin_group("G02 valid cycle (vda/vpa/vpb)");
		do_reset;
		for v in 0 to 3 loop
			for p in 0 to 255 loop
				cycle(x"00", pg(p), '1', bit_of(v, 1), bit_of(v, 0));
				check_model;
				expect("is_valid_cycle = vda or vpa", o_valid, bit_of(v, 1) or bit_of(v, 0));
				if v = 0 then
					expect("no ffsel when invalid", o_ffsel, '0');
					expect("no iosel when invalid", o_iosel, '0');
					expect("no framsel when invalid", o_framsel, '0');
					expect("no vramsel when invalid", o_vramsel, '0');
				end if;
			end loop;
		end loop;
		-- memsel is gated by valid
		cycle(x"10", x"00", '1', '0', '0');
		check_model;
		expect("no memsel for bank $10 in invalid cycle", o_memsel, '0');
		cycle(x"10", x"00", '1', '1', '0');
		check_model;
		expect("memsel for bank $10 in valid cycle", o_memsel, '1');
		-- vpb has no effect
		for p in 0 to 255 loop
			vpb <= '0';
			cycle(x"00", pg(p));
			ref := got;
			vpb <= '1';
			cycle(x"00", pg(p));
			checks := checks + 1; g_checks := g_checks + 1;
			if got /= ref then fail("vpb changed outputs at page $" & to_hstring(pg(p))); end if;
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G03 bank latch / RA(19:16) / memsel");
		do_reset;
		for b in 0 to 255 loop
			for p in 0 to 255 loop
				if b = 0 or p mod 16 = 0 or p = 16#E8# or p = 16#FF# then
					mcycle(pg(b), pg(p));
				end if;
			end loop;
			cycle(pg(b), x"40");
			check_model;
			if b /= 0 then
				expect("outside bank 0 RA = bank(3:0) & A", o_ra, pg(b)(3 downto 0) & x"40");
				expect("framsel outside bank 0 = not bank(3)", o_framsel, not pg(b)(3));
				expect("vramsel outside bank 0 = bank(3)", o_vramsel, pg(b)(3));
				expect("no iosel outside bank 0", o_iosel, '0');
			end if;
			if pg(b)(7 downto 4) = "0001" then
				expect("memsel for banks $10-$1F", o_memsel, '1');
			else
				expect("no memsel outside $10-$1F", o_memsel, '0');
			end if;
		end loop;
		-- D changing while phi2 is high must not change the bank
		cycle(x"03", x"40");
		for i in 0 to 255 loop
			D <= pg(i);
			wait for 3 ns;
			expect("bank held while phi2 high", o_ra(19 downto 16), "0011");
		end loop;
		-- latch is transparent while phi2 is low
		phi2 <= '0';
		D <= x"05";
		wait for 5 ns;
		expect("latch transparent while phi2 low (1)", o_ra(19 downto 16), "0101");
		D <= x"06";
		wait for 5 ns;
		expect("latch transparent while phi2 low (2)", o_ra(19 downto 16), "0110");
		end_group;

		------------------------------------------------------------------
		begin_group("G04 forceb0");
		do_reset;
		cc.forceb0 := '1';
		cc.lowbank := x"05";
		for b in 0 to 255 loop
			cycle(pg(b), x"12");
			check_model;
			expect("forceb0: lower 32k uses lowbank whatever D is", o_ra, "0" & "0101" & "0010010");
			expect("forceb0: no memsel", o_memsel, '0');
			cycle(pg(b), x"E8");
			check_model;
			expect("forceb0: I/O visible whatever D is", o_iosel, '1');
		end loop;
		-- forceb0 asserted while phi2 is low clears the latch immediately
		cc.forceb0 := '0';
		cycle(x"07", x"12");
		check_model;
		expect("forceb0 off: bank 7 used", o_ra(19 downto 16), "0111");
		phi2 <= '0';
		c.forceb0 <= '1';
		wait for 5 ns;
		-- bank 0 now: lower 32k shows lowbank ("0101") in RA(18:15)
		expect("forceb0 clears the transparent latch", o_ra(19 downto 15), "00101");
		expect("forceb0 clears the transparent latch: memsel", o_memsel, '0');
		-- forceb0 while phi2 is high does not change the latched bank
		cc.forceb0 := '0';
		cycle(x"07", x"12");
		c.forceb0 <= '1';
		wait for 5 ns;
		expect("forceb0 during phi2 high keeps the latched bank", o_ra(19 downto 16), "0111");
		c.forceb0 <= '0';
		-- full sweep: forceb0 x D x page
		for f in 0 to 1 loop
			cc.forceb0 := bit_of(f, 0);
			for b in 0 to 31 loop
				for p in 0 to 255 loop
					mcycle(pg(b * 8 + 1), pg(p), bit_of(p, 0));
				end loop;
			end loop;
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G05 lowbank");
		do_reset;
		for lb in 0 to 255 loop
			cc.lowbank := pg(lb);
			for p in 0 to 127 loop
				for w in 0 to 1 loop
					rw := bit_of(w, 0);
					cycle(x"00", pg(p), rw);
					check_model;
					expect("lowbank(3:0) -> RA(18:15)", o_ra(18 downto 15), cc.lowbank(3 downto 0));
					if lb < 16#10# then
						expect("Fast RAM page: RA(19)=0", o_ra(19), '0');
					elsif lb >= 16#20# and lb < 16#40# and LOW32K_BUS_ENABLED then
						expect("bus page: RA(19)=lowbank(4)", o_ra(19), cc.lowbank(4));
					else
						expect("Video RAM / unused page: RA(19)=1", o_ra(19), '1');
					end if;
					expect("lowbank keeps A(14:8)", o_ra(14 downto 8), pg(p)(6 downto 0));
					if lb < 16#10# then
						expect("lowbank $0x: Fast RAM", o_framsel, '1');
						expect("lowbank $0x: not VRAM", o_vramsel, '0');
					elsif lb < 16#20# then
						expect("lowbank $1x: Video RAM", o_vramsel, '1');
						expect("lowbank $1x: not Fast RAM", o_framsel, '0');
					else
						expect("lowbank $20+: not Fast RAM", o_framsel, '0');
						expect("lowbank $20+: not VRAM", o_vramsel, '0');
						if lb < 16#40# and LOW32K_BUS_ENABLED then
							expect("lowbank $2x-$3x: CS/A bus", o_memsel, '1');
						else
							expect("lowbank $20+: no bus", o_memsel, '0');
						end if;
					end if;
					expect("lowbank: no I/O", o_iosel, '0');
				end loop;
			end loop;
			-- lowbank does not affect other banks
			cycle(x"01", x"12");
			check_model;
			expect("lowbank ignored in bank 1", o_ra, "0001" & x"12");
			expect("lowbank ignored in bank 1: Fast RAM", o_framsel, '1');
			-- lowbank does not affect the upper 32k of bank 0
			cycle(x"00", x"A0");
			check_model;
			expect("lowbank ignored at $A000", o_ra(18 downto 15), cc.hibank(3 downto 0));
			expect("lowbank ignored at $A000: Fast RAM", o_framsel, '1');
			-- still applies with forceb0 and a non-zero D
			cc.forceb0 := '1';
			cycle(x"05", x"7F");
			check_model;
			expect("lowbank with forceb0", o_ra(18 downto 8), cc.lowbank(3 downto 0) & "1111111");
			cc.forceb0 := '0';
			-- still applies in 8296 mode (8296 only remaps the upper 32k)
			write_cfg(x"8F");
			cycle(x"00", x"40", '0');
			check_model;
			expect("lowbank in 8296 mode", o_ra(18 downto 15), cc.lowbank(3 downto 0));
			expect("8296 mode: lowbank select unchanged", o_framsel, sl_of(lb < 16#10#));
			write_cfg(x"00");
			-- at boot, the low 32k come from VRAM (boot image), whatever lowbank is
			cc.boot := '1';
			cycle(x"00", x"10");
			check_model;
			expect("boot: RA still from lowbank", o_ra(18 downto 15), cc.lowbank(3 downto 0));
			expect("boot: lower 32k from VRAM", o_vramsel, '1');
			expect("boot: lower 32k not Fast RAM", o_framsel, '0');
			cc.boot := '0';
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G06 hibank");
		-- $e80b, 8 bits, same values as $e802: $00-$0f fast RAM, $10-$1f video
		-- RAM, with ext_ram $40-$4f / $50-$5f extended fast / video RAM, else nothing
		for ext in 0 to 1 loop
			do_reset;
			cc.ext_ram := bit_of(ext, 0);
			for hb in 0 to 255 loop
				cc.hibank := pg(hb);
				for p in 128 to 255 loop
					cycle(x"00", pg(p));
					check_model;
					expect("hibank -> RA(18:15)", o_ra(18 downto 15), cc.hibank(3 downto 0));
					if p = 16#E8# then
						expect("I/O page not RAM", o_framsel, '0');
						expect("I/O page not VRAM", o_vramsel, '0');
						expect("I/O page selected", o_iosel, '1');
						expect("I/O page lower lane", o_ublane, '0');
					elsif hb < 16#10# then
						expect("hibank $0x: fast RAM", o_framsel, '1');
						expect("hibank $0x: not VRAM", o_vramsel, '0');
						expect("hibank $0x: RA(19)=0", o_ra(19), '0');
						expect("hibank $0x: lower lane", o_ublane, '0');
					elsif hb < 16#20# then
						expect("hibank $1x: video RAM", o_vramsel, '1');
						expect("hibank $1x: not fast RAM", o_framsel, '0');
						expect("hibank $1x: RA(19)=1", o_ra(19), '1');
						expect("hibank $1x: lower lane", o_ublane, '0');
					elsif ext = 1 and hb >= 16#40# and hb < 16#50# then
						expect("hibank $4x: fast RAM", o_framsel, '1');
						expect("hibank $4x: not VRAM", o_vramsel, '0');
						expect("hibank $4x: RA(19)=0", o_ra(19), '0');
						expect("hibank $4x: upper lane", o_ublane, '1');
					elsif ext = 1 and hb >= 16#50# and hb < 16#60# then
						expect("hibank $5x: video RAM", o_vramsel, '1');
						expect("hibank $5x: not fast RAM", o_framsel, '0');
						expect("hibank $5x: RA(19)=1", o_ra(19), '1');
						expect("hibank $5x: upper lane", o_ublane, '1');
					else
						expect("hibank unused: not fast RAM", o_framsel, '0');
						expect("hibank unused: not VRAM", o_vramsel, '0');
						expect("hibank unused: lower lane", o_ublane, '0');
					end if;
				end loop;
				cycle(x"02", x"C0");
				check_model;
				expect("hibank ignored in bank 2", o_ra, "0010" & x"C0");
			end loop;
			-- screen window and write protection win over the hibank mapping
			cc.hibank := x"53"; cc.screenb0 := '1'; cc.vsize := "00"; cc.wp_romPET := '1';
			if ext = 1 then
				cycle(x"00", x"80");
				check_model;
				expect("hibank $53: screen at $8000 in video bank", o_ra, x"880");
				expect("hibank $53: screen lower lane", o_ublane, '0');
				cycle(x"00", x"F0", '0');
				check_model;
				expect("hibank $53: protected write: no VRAM", o_vramsel, '0');
				expect("hibank $53: protected write: no fast RAM", o_framsel, '0');
				cycle(x"00", x"F0", '1');
				check_model;
				expect("hibank $53: read from extended VRAM", o_vramsel, '1');
				expect("hibank $53: read upper lane", o_ublane, '1');
			end if;
			-- 8296 mode ignores hibank
			cc.hibank := x"13"; cc.screenb0 := '0'; cc.wp_romPET := '0';
			write_cfg(x"80");
			cycle(x"00", x"C0");
			check_model;
			expect("8296: hibank ignored, fast RAM", o_framsel, '1');
			expect("8296: hibank ignored, not VRAM", o_vramsel, '0');
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G07 8296 config register");
		do_reset;
		-- load protocol
		write_cfg(x"80");
		cycle(x"00", x"C0");
		check_model;
		expect("cfgld+write loads", o_ra, x"140");
		write_cfg(x"00", '1', '1');	-- cfgld but read cycle: no load
		cycle(x"00", x"C0");
		check_model;
		expect("cfgld with rwb=1 does not load", o_ra, x"140");
		write_cfg(x"00", '0', '0');	-- write but no cfgld: no load
		cycle(x"00", x"C0");
		check_model;
		expect("write without cfgld does not load", o_ra, x"140");
		-- value only taken on the falling edge of phi2
		phi2 <= '0'; cfgld <= '0'; D <= x"00"; A <= x"C0"; rwb <= '0';
		wait for 10 ns;
		phi2 <= '1';
		wait for 2 ns;
		D <= x"88"; cfgld <= '1';
		wait for 8 ns;
		expect("not loaded before phi2 falls", o_ra, x"140");
		phi2 <= '0';
		wait for 2 ns;
		cfgld <= '0'; rwb <= '1';
		shadow_cfg := x"88";
		wait for 3 ns;
		cycle(x"00", x"C0");
		check_model;
		expect("loaded on phi2 falling edge", o_ra, x"1C0");
		-- loading does not depend on the address or bank on the bus
		cycle(x"05", x"12");
		phi2 <= '1'; wait for 2 ns;
		rwb <= '0'; D <= x"84"; cfgld <= '1';
		wait for 8 ns;
		phi2 <= '0'; wait for 2 ns; cfgld <= '0'; rwb <= '1';
		shadow_cfg := x"84";
		cycle(x"00", x"80");
		check_model;
		expect("load independent of address", o_ra, x"180");

		-- bit 7: enable. Upper 32k -> RAM bank 1
		write_cfg(x"00");
		cycle(x"00", x"C0"); check_model;
		expect("bit7=0: hibank 0 mapping", o_ra, x"040");
		write_cfg(x"80");
		cycle(x"00", x"80"); check_model;
		expect("bit7=1: $8000 -> $10000", o_ra, x"100");
		expect("bit7=1: $8000 is RAM", o_framsel, '1');
		cycle(x"00", x"BF"); check_model;
		expect("bit7=1: $BF00 -> $13F00", o_ra, x"13F");
		cycle(x"00", x"C0"); check_model;
		expect("bit7=1: $C000 -> $14000", o_ra, x"140");
		cycle(x"00", x"E8"); check_model;
		expect("bit7=1: I/O hidden (iosel)", o_iosel, '0');
		expect("bit7=1: I/O page is RAM", o_framsel, '1');
		expect("bit7=1: $E800 -> $16800", o_ra, x"168");
		cycle(x"00", x"FF"); check_model;
		expect("bit7=1: ffsel still set for $FFxx", o_ffsel, '1');
		expect("bit7=1: $FF00 -> $17F00", o_ra, x"17F");
		-- bit 2: $8000-$BFFF block select
		write_cfg(x"84");
		cycle(x"00", x"80"); check_model;
		expect("bit2=1: $8000 -> $18000", o_ra, x"180");
		cycle(x"00", x"C0"); check_model;
		expect("bit2=1: $C000 unchanged -> $14000", o_ra, x"140");
		-- bit 3: $C000-$FFFF block select
		write_cfg(x"88");
		cycle(x"00", x"80"); check_model;
		expect("bit3=1: $8000 unchanged -> $10000", o_ra, x"100");
		cycle(x"00", x"C0"); check_model;
		expect("bit3=1: $C000 -> $1C000", o_ra, x"1C0");
		-- bit 0: write protect $8000-$BFFF
		write_cfg(x"81");
		cycle(x"00", x"90", '0'); check_model;
		expect("bit0=1: write $9000 protected", o_framsel, '0');
		cycle(x"00", x"90", '1'); check_model;
		expect("bit0=1: read $9000 allowed", o_framsel, '1');
		cycle(x"00", x"D0", '0'); check_model;
		expect("bit0=1: write $D000 allowed", o_framsel, '1');
		-- bit 1: write protect $C000-$FFFF
		write_cfg(x"82");
		cycle(x"00", x"D0", '0'); check_model;
		expect("bit1=1: write $D000 protected", o_framsel, '0');
		cycle(x"00", x"90", '0'); check_model;
		expect("bit1=1: write $9000 allowed", o_framsel, '1');
		-- protection bits are ignored while bit 7 is off
		write_cfg(x"03");
		cycle(x"00", x"D0", '0'); check_model;
		expect("bit7=0: bits 0/1 ignored", o_framsel, '1');
		-- bit 6: I/O peek-through
		write_cfg(x"C0");
		cycle(x"00", x"E8"); check_model;
		expect("bit6=1: iosel at $E8", o_iosel, '1');
		expect("bit6=1: $E8 not RAM", o_framsel, '0');
		cycle(x"00", x"E9"); check_model;
		expect("bit6=1: $E900 still RAM bank 1", o_ra, x"169");
		write_cfg(x"C3");
		cycle(x"00", x"E8", '0'); check_model;
		expect("bit6=1: I/O write not RAM", o_framsel, '0');
		expect("bit6=1: I/O write selects I/O", o_iosel, '1');
		-- bit 5: screen peek-through (needs screenb0 for the VRAM window)
		cc.screenb0 := '1';
		cc.vsize := "10";
		write_cfg(x"A0");
		cycle(x"00", x"80"); check_model;
		expect("bit5=1: $8000 is video RAM", o_vramsel, '1');
		expect("bit5=1: $8000 not fast RAM", o_framsel, '0');
		cycle(x"00", x"90"); check_model;
		expect("bit5=1: $9000 still 8296 RAM", o_ra, x"110");
		write_cfg(x"80");
		cycle(x"00", x"80"); check_model;
		expect("bit5=0: screen hidden by 8296 RAM", o_vramsel, '0');
		expect("bit5=0: $8000 -> $10000", o_ra, x"100");
		cc.screenb0 := '0';
		cc.vsize := "00";
		-- bit 4 unused
		write_cfg(x"90");
		for p in 0 to 255 loop
			cycle(x"00", pg(p));
			ref := got;
			shadow_cfg := x"80";
			check_model("bit4 unused");
			shadow_cfg := x"90";
		end loop;
		-- 8296 mapping only in bank 0
		write_cfg(x"8F");
		cycle(x"01", x"C0"); check_model;
		expect("8296 mapping not in bank 1", o_ra, x"1C0");
		expect("no 8296 protect in bank 1", o_framsel, '1');
		-- sweep: every register value x upper pages x read/write, with and without screenb0
		for sb in 0 to 1 loop
			cc.screenb0 := bit_of(sb, 0);
			cc.vsize := "11";
			for v in 0 to 255 loop
				write_cfg(pg(v));
				for p in 128 to 255 loop
					mcycle(x"00", pg(p), '1');
					mcycle(x"00", pg(p), '0');
				end loop;
			end loop;
		end loop;
		cc := CFG_DEFAULT;
		write_cfg(x"00");
		end_group;

		------------------------------------------------------------------
		begin_group("G08 boot");
		do_reset;
		for bt in 0 to 1 loop
			cc.boot := bit_of(bt, 0);
			for b in 0 to 15 loop
				for p in 0 to 255 loop
					cycle(pg(b), pg(p));
					check_model;
					-- banks 0-7 are fast RAM, 8-15 VRAM; boot swaps the two halves
					e_fr := pg(b)(3) xnor cc.boot;
					if e_fr = '0' then
						expect("boot: ROM half -> vramsel", o_vramsel, '1');
						expect("boot: ROM half -> no framsel", o_framsel, '0');
					elsif b /= 0 then
						expect("RAM half outside bank 0 -> framsel", o_framsel, '1');
						expect("RAM half outside bank 0 -> no vramsel", o_vramsel, '0');
					end if;
				end loop;
			end loop;
			-- I/O is still selected while booting
			cycle(x"00", x"E8");
			check_model;
			expect("I/O selected during boot too", o_iosel, '1');
		end loop;
		-- boot does not change the physical address
		cc.boot := '0';
		cycle(x"00", x"F0");
		ref := got;
		cc.boot := '1';
		cycle(x"00", x"F0");
		check_model;
		expect("boot does not change RA", o_ra, ref.ra);
		end_group;

		------------------------------------------------------------------
		begin_group("G09 wp_rom9/A/B/PET");
		do_reset;
		for wp in 0 to 15 loop
			cc.wp_rom9   := bit_of(wp, 0);
			cc.wp_romA   := bit_of(wp, 1);
			cc.wp_romB   := bit_of(wp, 2);
			cc.wp_romPET := bit_of(wp, 3);
			for p in 128 to 255 loop
				blk := p / 16;
				for w in 0 to 1 loop
					rw := bit_of(w, 0);
					cycle(x"00", pg(p), rw);
					check_model;
					if p = 16#E8# then
						e_fr := '0';		-- I/O
					elsif rw = '1' then
						e_fr := '1';		-- reads never protected
					elsif blk = 8 then
						-- block 8 outside the 1k screen (vsize=00) is protected
						if p < 16#84# then e_fr := '1'; else e_fr := '0'; end if;
					elsif blk = 9 then  e_fr := not cc.wp_rom9;
					elsif blk = 10 then e_fr := not cc.wp_romA;
					elsif blk = 11 then e_fr := not cc.wp_romB;
					else                e_fr := not cc.wp_romPET;
					end if;
					expect("write protect -> framsel", o_framsel, e_fr);
				end loop;
			end loop;
			-- no effect in the lower 32k, outside bank 0, or in 8296 mode
			cycle(x"00", x"10", '0'); check_model;
			expect("wp: lower 32k writable", o_framsel, '1');
			cycle(x"01", x"C0", '0'); check_model;
			expect("wp: bank 1 writable", o_framsel, '1');
			write_cfg(x"80");
			cycle(x"00", x"C0", '0'); check_model;
			expect("wp ignored in 8296 mode", o_framsel, '1');
			write_cfg(x"00");
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G10 bus_window_9/c, bus_win_*_is_io");
		do_reset;
		for bw in 0 to 15 loop
			cc.bus_window_9    := bit_of(bw, 0);
			cc.bus_window_c    := bit_of(bw, 1);
			cc.bus_win_9_is_io := bit_of(bw, 2);
			cc.bus_win_c_is_io := bit_of(bw, 3);
			for p in 0 to 255 loop
				blk := p / 16;
				for b in 0 to 1 loop
					cycle(pg(b), pg(p));
					check_model;
					if b = 0 and blk = 9 and cc.bus_window_9 = '1' then
						if cc.bus_win_9_is_io = '1' then
							expect("$9xxx I/O window -> iowin", o_iowin, '1');
							expect("$9xxx I/O window -> no memsel", o_memsel, '0');
						else
							expect("$9xxx mem window -> memsel", o_memsel, '1');
							expect("$9xxx mem window -> no iowin", o_iowin, '0');
						end if;
						expect("$9xxx window -> no framsel", o_framsel, '0');
					elsif b = 0 and blk = 12 and cc.bus_window_c = '1' and cc.bus_win_c_is_io = '0' then
						expect("$Cxxx mem window -> memsel", o_memsel, '1');
						expect("$Cxxx mem window -> no framsel", o_framsel, '0');
					else
						-- includes $Cxxx with bus_win_c_is_io=1 (not implemented in the RTL)
						expect("no bus window -> no memsel", o_memsel, '0');
						expect("no bus window -> no iowin", o_iowin, '0');
					end if;
				end loop;
			end loop;
			-- invalid cycle: iowin gated, memsel not
			cycle(x"00", x"90", '1', '0', '0');
			check_model;
			expect("iowin gated by valid", o_iowin, '0');
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G11 screenb0 / vidblock / vsize");
		do_reset;
		cc.screenb0 := '1';
		-- literal spot checks: 1k screen at vidblock 0
		cycle(x"00", x"80"); check_model;
		expect("screen $8000 -> VRAM $08000 (RA19=1)", o_ra, x"880");
		expect("screen $8000 vramsel", o_vramsel, '1');
		expect("screen $8000 not fast RAM", o_framsel, '0');
		cycle(x"00", x"84"); check_model;
		expect("1k screen: $8400 not screen", o_vramsel, '0');
		expect("1k screen: $8400 read from RAM", o_framsel, '1');
		cc.vidblock := "011";
		cycle(x"00", x"80"); check_model;
		expect("vidblock 3: $8000 -> $09800 (RA19=1)", o_ra, x"898");
		cc.vsize := "01";
		cycle(x"00", x"87"); check_model;
		expect("2k screen: $8700 is screen", o_vramsel, '1');
		cycle(x"00", x"88"); check_model;
		expect("2k screen: $8800 not screen", o_vramsel, '0');
		expect("2k screen: $8800 -> hibank page, colour bits", o_ra, x"058");
		cc.vsize := "10";
		cycle(x"00", x"88"); check_model;
		expect("4k screen: $8800 is screen", o_vramsel, '1');
		expect("colour map: $8800 -> $0D800 (A14 set, RA19=1)", o_ra, x"8D8");
		cc.vsize := "11";
		cycle(x"00", x"90", '0'); check_model;
		expect("8k screen: write $9000 -> VRAM", o_vramsel, '1');
		expect("8k screen: write $9000 also fast RAM", o_framsel, '1');
		expect("8k screen: $9000 -> vidblock+2", o_ra(13 downto 11), "101");
		cycle(x"00", x"98", '0'); check_model;
		expect("8k screen: $9800 -> vidblock+3", o_ra(13 downto 11), "110");
		cycle(x"00", x"90", '1'); check_model;
		expect("8k screen: read $9000 not VRAM", o_vramsel, '0');
		cc.vsize := "10";
		cycle(x"00", x"90", '0'); check_model;
		expect("4k screen: write $9000 not VRAM", o_vramsel, '0');
		-- screenb0 off: no window
		cc.screenb0 := '0';
		cc.vsize := "11";
		cc.vidblock := "000";
		cycle(x"00", x"80"); check_model;
		expect("screenb0=0: $8000 not VRAM", o_vramsel, '0');
		expect("screenb0=0: $8000 -> hibank 0 page", o_ra, x"000");
		-- screen only in bank 0
		cc.screenb0 := '1';
		cycle(x"01", x"80"); check_model;
		expect("no screen window in bank 1", o_vramsel, '0');
		-- sweep: screenb0 x vsize x vidblock x isnocolmap x $8000-$9FFF x r/w
		for sb in 0 to 1 loop
			for vs in 0 to 3 loop
				for vb in 0 to 7 loop
					for nc in 0 to 1 loop
						cc.screenb0   := bit_of(sb, 0);
						cc.vsize      := std_logic_vector(to_unsigned(vs, 2));
						cc.vidblock   := std_logic_vector(to_unsigned(vb, 3));
						cc.isnocolmap := bit_of(nc, 0);
						for p in 16#80# to 16#9F# loop
							mcycle(x"00", pg(p), '1');
							mcycle(x"00", pg(p), '0');
						end loop;
					end loop;
				end loop;
			end loop;
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G12 isnocolmap");
		do_reset;
		cc.screenb0 := '1';
		cc.vsize := "11";
		for vb in 0 to 7 loop
			cc.vidblock := std_logic_vector(to_unsigned(vb, 3));
			cc.isnocolmap := '0';
			cycle(x"00", x"88"); check_model;
			expect("colour map: RA(14)", o_ra(14), '1');
			expect("colour map: RA(13:11)=vidblock", o_ra(13 downto 11), cc.vidblock);
			cc.isnocolmap := '1';
			cycle(x"00", x"88"); check_model;
			expect("no colour map: RA(14)", o_ra(14), '0');
			expect("no colour map: RA(13:11)=vidblock+1 (wraps)", o_ra(13 downto 11),
				std_logic_vector(to_unsigned((vb + 1) mod 8, 3)));
			-- $8000-$87FF is the same either way
			cycle(x"00", x"80"); check_model;
			expect("isnocolmap: $8000 unchanged", o_ra(14 downto 11), "0" & cc.vidblock);
		end loop;
		-- with 8296 + screen peek
		cc.vidblock := "010";
		write_cfg(x"A0");
		cc.isnocolmap := '1';
		cycle(x"00", x"88"); check_model;
		expect("8296 peek + isnocolmap: $8800 -> vidblock+1", o_ra(13 downto 11), "011");
		cc.isnocolmap := '0';
		cycle(x"00", x"88"); check_model;
		expect("8296 peek + colour map: RA(14)", o_ra(14), '1');
		-- 8296 without peek: no screen mapping at all
		write_cfg(x"80");
		cc.isnocolmap := '1';
		cycle(x"00", x"88"); check_model;
		expect("8296 no peek: $8800 is RAM bank 1", o_ra, x"108");
		write_cfg(x"00");
		end_group;

		------------------------------------------------------------------
		begin_group("G13 page9_map");
		do_reset;
		for m in 0 to 255 loop
			cc.page9_map := pg(m);
			for sb in 0 to 1 loop
				cc.screenb0 := bit_of(sb, 0);
				for p in 16#90# to 16#9F# loop
					cycle(x"00", pg(p), bit_of(p, 0));
					check_model;
					if m >= 128 then
						expect("page9_map: vramsel", o_vramsel, '1');
						expect("page9_map: no framsel", o_framsel, '0');
						expect("page9_map: RA(18:15)", o_ra(18 downto 15), pg(m)(6 downto 3));
						if sb = 1 then
							expect("page9_map: RA(14:12)", o_ra(14 downto 12), pg(m)(2 downto 0));
							expect("page9_map: RA(11)=A11", o_ra(11), pg(p)(3));
						else
							-- characterisation: without screenb0 only RA(18:15) is remapped
							expect("page9_map w/o screenb0: RA(14:11)=A", o_ra(14 downto 11), pg(p)(6 downto 3));
						end if;
					else
						expect("page9_map off: RA(18:15)=hibank", o_ra(18 downto 15), cc.hibank(3 downto 0));
					end if;
				end loop;
			end loop;
			-- never in bank 1, never outside $9xxx
			cycle(x"01", x"90"); check_model;
			cycle(x"00", x"A0"); check_model;
			expect("page9_map not at $A000", o_vramsel, '0');
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G14 ffsel / iosel");
		do_reset;
		for b in 0 to 3 loop
			for p in 0 to 255 loop
				cycle(pg(b), pg(p));
				check_model;
				if b = 0 and p = 16#FF# then
					expect("ffsel at $FFxx bank 0", o_ffsel, '1');
				else
					expect("no ffsel", o_ffsel, '0');
				end if;
				if b = 0 and p = 16#E8# then
					expect("iosel at $E8xx bank 0", o_iosel, '1');
				else
					expect("no iosel", o_iosel, '0');
				end if;
			end loop;
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G15 is8296 input");
		do_reset;
		-- is8296 is only used by Top to qualify cfgld; inside the mapper it has no effect
		for v in 0 to 3 loop
			write_cfg(pg(v * 64 + 15));
			for p in 0 to 255 loop
				cc.is8296 := '0';
				cycle(x"00", pg(p), bit_of(p, 1));
				ref := got;
				cc.is8296 := '1';
				cycle(x"00", pg(p), bit_of(p, 1));
				check_model;
				checks := checks + 1; g_checks := g_checks + 1;
				if got /= ref then fail("is8296 changed outputs at $" & to_hstring(pg(p)) & "xx"); end if;
			end loop;
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G16 random cross-check");
		do_reset;
		for i in 1 to RANDOM_VECTORS loop
			-- new random configuration now and then
			if rnd(8) = 0 then
				if rnd(8) = 0 then cc.boot := rbit; else cc.boot := '0'; end if;
				cc.lowbank         := rslv(8);
				cc.hibank          := rslv(8);
				cc.vidblock        := rslv(3);
				cc.vsize           := rslv(2);
				cc.wp_rom9         := rbit;
				cc.wp_romA         := rbit;
				cc.wp_romB         := rbit;
				cc.wp_romPET       := rbit;
				cc.bus_window_9    := rbit;
				cc.bus_window_c    := rbit;
				cc.bus_win_9_is_io := rbit;
				cc.bus_win_c_is_io := rbit;
				cc.page9_map       := rslv(8);
				cc.forceb0         := rbit;
				cc.screenb0        := rbit;
				cc.is8296          := rbit;
				cc.isnocolmap      := rbit;
				cc.ext_ram         := rbit;
			end if;
			-- 8296 register: load, or attempt a load that must be ignored
			case rnd(32) is
				when 0      => write_cfg(rslv(8));
				when 1      => write_cfg(rslv(8), '1', '1');
				when 2      => write_cfg(rslv(8), '0', '0');
				when others => null;
			end case;
			-- bank mostly 0 to exercise the mapping logic
			case rnd(4) is
				when 0 | 1 => mcycle(x"00", rslv(8), rbit, rbit, rbit);
				when 2     => mcycle("0010" & rslv(4), rslv(8), rbit, rbit, rbit);	-- extended RAM banks
				when others => mcycle(rslv(8), rslv(8), rbit, rbit, rbit);
			end case;
		end loop;
		end_group;


		------------------------------------------------------------------
		begin_group("G17 extended RAM banks $20-$2F");
		for ext in 0 to 1 loop
			for bt in 0 to 1 loop
				do_reset;
				cc.ext_ram := bit_of(ext, 0);
				cc.boot := bit_of(bt, 0);
				for b in 0 to 63 loop
					for p in 0 to 15 loop
						for rwi in 0 to 1 loop
							mcycle(pg(b), pg(p * 16 + 3), bit_of(rwi, 0));
							if b >= 16#20# and b <= 16#2F# and ext = 1 then
								-- $20-$27 fast RAM upper byte, $28-$2F video RAM upper byte;
								-- same RA as banks $00-$0F; boot does not swap them
								expect("ext: ublane", o_ublane, '1');
								expect("ext: RA", o_ra, pg(b)(3 downto 0) & pg(p * 16 + 3));
								expect("ext: framsel", o_framsel, not pg(b)(3));
								expect("ext: vramsel", o_vramsel, pg(b)(3));
								expect("ext: no memsel", o_memsel, '0');
							else
								expect("no ublane", o_ublane, '0');
							end if;
							if b >= 16#20# and b <= 16#2F# and ext = 0 and b /= 0 then
								-- without ext_ram: mirror of $00-$0F (incl. the boot swap)
								expect("mirror: framsel", o_framsel, not (pg(b)(3) xor bit_of(bt, 0)));
								expect("mirror: vramsel", o_vramsel, pg(b)(3) xor bit_of(bt, 0));
							end if;
						end loop;
					end loop;
				end loop;
				-- invalid cycle: no ublane, no selects
				mcycle(x"21", x"40", '1', '0', '0');
				expect("ext: no ublane on invalid cycle", o_ublane, '0');

				-- low 32k ($e802) pages $40-$5f: the same memory as banks $20-$2f
				-- (lowbank = CPU address bits 22-15); not while booting
				for lb in 16#38# to 16#67# loop
					cc.lowbank := pg(lb);
					for p in 0 to 7 loop
						for rwi in 0 to 1 loop
							mcycle(x"00", pg(p * 16 + 5), bit_of(rwi, 0));
							expect("low32k: RA(18:8)", o_ra(18 downto 8), pg(lb)(3 downto 0) & pg(p * 16 + 5)(6 downto 0));
							if ext = 1 and bt = 0 and lb >= 16#40# and lb <= 16#5F# then
								expect("low32k ext: ublane", o_ublane, '1');
								expect("low32k ext: RA(19)", o_ra(19), pg(lb)(4));
								expect("low32k ext: framsel", o_framsel, not pg(lb)(4));
								expect("low32k ext: vramsel", o_vramsel, pg(lb)(4));
							else
								expect("low32k: no ublane", o_ublane, '0');
								if bt = 0 and lb >= 16#40# then
									expect("low32k $40+ without ext: no framsel", o_framsel, '0');
									expect("low32k $40+ without ext: no vramsel", o_vramsel, '0');
								end if;
							end if;
						end loop;
					end loop;
				end loop;
				cc.lowbank := x"00";
			end loop;
		end loop;
		end_group;

		------------------------------------------------------------------
		begin_group("G18 HSG card window at $AFxx");
		do_reset;
		for m in 0 to 5 loop
			-- normal, $e80b in video RAM, ROM write protected, 8296 map, 8296 map with I/O peek
			-- through; card off
			hsg_on <= '1';
			cc.hibank := x"01"; cc.wp_romA := '0';
			write_cfg(x"00");
			case m is
				when 1 => cc.hibank := x"13";
				when 2 => cc.wp_romA := '1';
				when 3 => write_cfg(x"80");
				when 4 => write_cfg(x"E0");
				when 5 => hsg_on <= '0';
				when others => null;
			end case;
			for b in 0 to 2 loop
				for p in 0 to 255 loop
					for rwi in 0 to 1 loop
						cycle(pg(b), pg(p), bit_of(rwi, 0));
						if (b = 0 and p = 16#AF# and m < 3) then
							expect("hsg: sel", o_hsgsel, '1');
							expect("hsg: no framsel", o_framsel, '0');
							expect("hsg: no vramsel", o_vramsel, '0');
							expect("hsg: no iosel", o_iosel, '0');
							expect("hsg: no memsel", o_memsel, '0');
						else
							expect("hsg: no sel", o_hsgsel, '0');
							check_model;
						end if;
					end loop;
				end loop;
			end loop;
			cycle(x"00", x"AF", '1', '0', '0');
			expect("hsg: invalid cycle", o_hsgsel, '0');
		end loop;
		hsg_on <= '0';
		cc.hibank := x"01"; cc.wp_romA := '0';
		end_group;

		------------------------------------------------------------------
		report "==================================================";
		report "Mapper test suite: " & integer'image(total_groups) & " groups, "
			& integer'image(failed_groups) & " failed, "
			& integer'image(checks) & " checks, "
			& integer'image(errors) & " errors";
		assert errors = 0 report "MAPPER TEST SUITE FAILED" severity failure;
		report "MAPPER TEST SUITE PASSED";
		std.env.finish;
		wait;
	end process;

end architecture;
