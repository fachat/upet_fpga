----------------------------------------------------------------------------------
-- tb_ef936x: test of the EF9365 / EF9366 drawing engine alone (EF936x.vhd)
--
-- * CPU register accesses, one per RAM slot or slower
-- * video RAM model, with slots that are granted at random, or all of them
-- * a reference model draws the same into a second memory. It does not work like the
--   engine: dots of a line are computed from their number, dots of a character from
--   the position in the character. After each command, both memories are compared
-- * the example of the datasheet (page 17), dot by dot
-- * the letters of the datasheet drawings (pages 18, 21)
-- * random commands with random settings
-- * status, interrupts, registers, read of a byte ($0F), speed
--
-- Run: make -f ef936x.mk test (see README.md)
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use IEEE.MATH_REAL.ALL;

entity tb_ef936x is
	Generic (
		EXT_RAM: std_logic := '0';
		NUM_RANDOM: integer := 1500
	);
end tb_ef936x;

architecture sim of tb_ef936x is

	constant T_Q : time := 18.518 ns;

	signal qclk: std_logic := '1';
	signal dotclk: unsigned(1 downto 0) := "00";
	signal phi2: std_logic := '0';
	signal reset: std_logic := '1';
	signal done: boolean := false;

	signal sel: std_logic := '0';
	signal rs: std_logic_vector(4 downto 0) := (others => '0');
	signal rwb: std_logic := '1';
	signal din, dout: std_logic_vector(7 downto 0) := (others => '0');
	signal irq: std_logic;
	signal irq_clr: std_logic := '0';
	signal vblank: std_logic := '0';

	signal mem_req, mem_we, mem_lock, mem_gnt: std_logic;
	signal mem_addr: std_logic_vector(19 downto 0);
	signal mem_dout, mem_din: std_logic_vector(7 downto 0);

	signal slot, slot_we: std_logic := '0';
	signal grant_all: boolean := true;
	signal allow: std_logic := '1';
	signal slots: integer := 0;	-- number of slots used

	constant MEMSIZE: integer := 2**20;
	type T_RAM is array(0 to MEMSIZE - 1) of integer range 0 to 255;
	shared variable vram: T_RAM := (others => 0);
	shared variable ref: T_RAM := (others => 0);
	shared variable lo, hi: integer;	-- touched part of ref

	signal errors: integer := 0;

	-- letters as in the datasheet, rows from the top
	type T_GLYPH is array(0 to 7) of std_logic_vector(0 to 4);
	constant GLYPH_A: T_GLYPH := ("01110", "10001", "10001", "11111", "10001", "10001", "10001", "00000");
	constant GLYPH_M: T_GLYPH := ("10001", "11011", "10101", "10101", "10001", "10001", "10001", "00000");
	constant GLYPH_J: T_GLYPH := ("00000", "00100", "00000", "00010", "00000", "00000", "00000", "00000");
	constant GLYPH_P: T_GLYPH := ("00000", "00000", "01110", "01001", "01001", "01110", "01000", "01000");
	constant GLYPH_5: T_GLYPH := ("11111", "10000", "11110", "00001", "00001", "00001", "11110", "00000");
	constant GLYPH_BLK: T_GLYPH := (others => "11111");
	constant GLYPH_BLK4: T_GLYPH := ("00000", "00000", "00000", "00000", "11110", "11110", "11110", "11110");

	type T_CODES is array(0 to 5) of integer;
	constant CODES: T_CODES := (16#41#, 16#4d#, 16#70#, 16#35#, 16#0a#, 16#0b#);

	function glyph(code: integer) return T_GLYPH is
	begin
		case code is
		when 16#41# => return GLYPH_A;
		when 16#4d# => return GLYPH_M;
		when 16#70# => return GLYPH_P;
		when 16#35# => return GLYPH_5;
		when 16#0a# => return GLYPH_BLK;
		when others => return GLYPH_BLK4;
		end case;
	end function;

begin

	-- the falling edges of qclk are the active ones; dotclk changes there
	qclk <= not qclk after T_Q / 2 when not done;

	clk_p: process(qclk)
	begin
		if (falling_edge(qclk)) then
			dotclk <= dotclk + 1;
		end if;
	end process;

	-- like phi2 at full speed: a bit later than the qclk edge
	phi2 <= transport dotclk(1) after 5 ns;

	dut: entity work.EF936x
	generic map (
		HAS_EXT_RAM => EXT_RAM
	)
	port map (
		phi2 => phi2, sel => sel, rs => rs, rwb => rwb, din => din, dout => dout,
		irq => irq, irq_clr => irq_clr,
		qclk => qclk, dotclk => std_logic_vector(dotclk), vblank => vblank,
		mem_req => mem_req, mem_we => mem_we, mem_lock => mem_lock, mem_gnt => mem_gnt,
		mem_addr => mem_addr, mem_dout => mem_dout, mem_din => mem_din,
		reset => reset
	);

	------------------------------------------------------
	-- RAM slots, from F0 to F0

	mem_gnt <= mem_req and allow;

	slot_p: process(qclk)
		variable s1: positive := 11;
		variable s2: positive := 47;
		variable r: real;
	begin
		if (falling_edge(qclk) and dotclk = "11") then
			-- end of the slot
			if (slot = '1' and slot_we = '1') then
				vram(to_integer(unsigned(mem_addr))) := to_integer(unsigned(mem_dout));
			end if;
			slot <= mem_gnt;
			slot_we <= mem_we;
			if (mem_gnt = '1') then
				slots <= slots + 1;
			end if;
			uniform(s1, s2, r);
			if (grant_all or r < 0.4) then
				allow <= '1';
			else
				allow <= '0';
			end if;
		end if;
	end process;

	-- read data late in the slot; undefined outside of it
	rd_p: process(qclk)
	begin
		if (falling_edge(qclk)) then
			if (slot = '1' and slot_we = '0' and dotclk = "10") then
				mem_din <= std_logic_vector(to_unsigned(vram(to_integer(unsigned(mem_addr))), 8));
			else
				mem_din <= (others => 'X');
			end if;
		end if;
	end process;

	-- write data and address have to be stable from F2 to the end of the slot
	stable_p: process
	begin
		wait until falling_edge(qclk) and dotclk = "01" and slot = '1';
		wait for T_Q / 2;
		assert not(slot_we = '1' and is_x(mem_dout)) report "write data undefined" severity failure;
		wait until falling_edge(qclk) for 1 ns;
		assert mem_dout'stable(T_Q / 2 - 1 ns) or slot_we = '0' report "write data changed" severity failure;
	end process;

	------------------------------------------------------

	main_p: process

		variable seed1: positive := 3;
		variable seed2: positive := 99;

		procedure check(ok: boolean; msg: string) is
		begin
			if (not ok) then
				report "ERROR: " & msg severity warning;
				errors <= errors + 1;
				wait for 0 ns;
				assert errors < 20 report "too many errors" severity failure;
			end if;
		end procedure;

		impure function rnd(a, b: integer) return integer is
			variable r: real;
		begin
			uniform(seed1, seed2, r);
			return a + integer(floor(r * real(b - a + 1)));
		end function;

		-- CPU cycles: address and data valid while phi2 is high, until it falls
		procedure wr(reg: integer; val: integer) is
		begin
			sel <= '1'; rwb <= '0';
			rs <= std_logic_vector(to_unsigned(reg, 5));
			din <= (others => 'X');
			wait until rising_edge(phi2);
			din <= std_logic_vector(to_unsigned(val, 8));
			wait until falling_edge(phi2);
			wait for 2 ns;
			sel <= '0'; rwb <= '1'; din <= (others => 'X');
		end procedure;

		procedure rd(reg: integer; val: out integer) is
		begin
			sel <= '1'; rwb <= '1';
			rs <= std_logic_vector(to_unsigned(reg, 5));
			wait until rising_edge(phi2);
			wait until falling_edge(phi2);
			val := to_integer(unsigned(dout));
			wait for 2 ns;
			sel <= '0';
		end procedure;

		procedure expect(reg: integer; val: integer; msg: string) is
			variable v: integer;
		begin
			rd(reg, v);
			check(v = val, msg & ": register " & integer'image(reg) & " is " & integer'image(v)
					& ", expected " & integer'image(val));
		end procedure;

		-- waits with STATUS bit 2
		procedure wait_ready is
			variable v: integer;
			variable n: integer := 0;
		begin
			loop
				rd(0, v);
				exit when to_unsigned(v, 8)(2) = '1';
				n := n + 1;
				assert n < 2000000 report "engine hangs" severity failure;
			end loop;
		end procedure;

		procedure run(c: integer) is
			variable v: integer;
		begin
			wr(0, c);
			rd(0, v);
			check(to_unsigned(v, 8)(2) = '0', "not busy after command " & integer'image(c));
			wait_ready;
		end procedure;

		--------------------------------------------------
		-- reference model

		variable base, bank, size, pen, ers, vari, exor, bpl, hgt: integer := 0;
		variable c1, c2, cs, dx, dy, x, y: integer := 0;
		variable bpp, ww, hh: integer;

		procedure m_geo is
		begin
			bpp := 2 ** size;
			case vari is
			when 0 => ww := 512 / bpp; hh := 512;
			when 1 => ww := 512 / bpp; hh := 256;
			when others => ww := bpl * 8 / bpp; hh := hgt;
			end case;
		end procedure;

		procedure m_write(addr: integer; val, mask: integer) is
			variable o, v, m: unsigned(7 downto 0);
			variable limit: integer;
		begin
			if (EXT_RAM = '1') then limit := 2**20; else limit := 2**19; end if;
			if (bank * 65536 < limit and addr < limit) then
				o := to_unsigned(ref(addr), 8);
				v := to_unsigned(val, 8);
				m := to_unsigned(mask, 8);
				if (exor = 1 and mask /= 255) then
					o := o xor (v and m);
				else
					o := (o and not m) or (v and m);
				end if;
				ref(addr) := to_integer(o);
				if (addr < lo) then lo := addr; end if;
				if (addr > hi) then hi := addr; end if;
			end if;
		end procedure;

		procedure m_dot(px, py: integer) is
			variable xx, yy, col, sh: integer;
		begin
			if (c1 mod 2 = 0) then return; end if;
			xx := px mod 4096;
			yy := py mod 4096;
			if ((c1 / 8) mod 2 = 1 and vari < 2) then
				xx := xx mod ww;
				yy := yy mod hh;
			end if;
			if (xx >= ww or yy >= hh) then return; end if;
			if ((c1 / 2) mod 2 = 1) then col := pen; else col := ers; end if;
			col := col mod (2 ** bpp);
			-- leftmost pixel in the upper bits
			sh := 2 ** (8 - bpp - (xx * bpp) mod 8);
			m_write((bank * 256 + base) * 256 + (hh - 1 - yy) * bpl + (xx * bpp) / 8,
				col * sh, (2 ** bpp - 1) * sh);
		end procedure;

		function m_dash(i, t: integer) return boolean is
			constant P1: std_logic_vector(0 to 15) := "1100110011001100";
			constant P2: std_logic_vector(0 to 15) := "1111000011110000";
			constant P3: std_logic_vector(0 to 15) := "1111111111001100";
		begin
			case t is
			when 0 => return true;
			when 1 => return P1(i mod 16) = '1';
			when 2 => return P2(i mod 16) = '1';
			when others => return P3(i mod 16) = '1';
			end case;
		end function;

		procedure m_line(ex, ey: integer) is	-- signed projections
			variable n, a, b: integer;
		begin
			n := maximum(abs ex, abs ey);
			for i in 0 to n loop
				if (n = 0) then
					a := 0; b := 0;
				else
					a := (i * abs ex + n / 2) / n;
					b := (i * abs ey + n / 2) / n;
				end if;
				if (ex < 0) then a := -a; end if;
				if (ey < 0) then b := -b; end if;
				if (m_dash(i, c2 mod 4)) then
					m_dot(x + a, y + b);
				end if;
			end loop;
			x := (x + ex) mod 4096;
			y := (y + ey) mod 4096;
		end procedure;

		procedure m_char(code: integer) is
			variable g: T_GLYPH;
			variable p, q, cx, cy, t: integer;
		begin
			g := glyph(code);
			p := cs / 16; if (p = 0) then p := 16; end if;
			q := cs mod 16; if (q = 0) then q := 16; end if;
			for row in 0 to 7 loop
				for col in 0 to 4 loop
					if (g(7 - row)(col) = '1') then
						for i in 0 to p - 1 loop
							for j in 0 to q - 1 loop
								cx := col * p + i;
								cy := row * q + j;
								t := cx;
								if ((c2 / 4) mod 2 = 1) then t := t + cy; end if;
								if ((c2 / 8) mod 2 = 1) then
									m_dot(x - cy, y + t);
								else
									m_dot(x + t, y + cy);
								end if;
							end loop;
						end loop;
					end if;
				end loop;
			end loop;
			if (code = 16#0b#) then t := 4 * p; else t := 6 * p; end if;
			if ((c2 / 8) mod 2 = 1) then
				y := (y + t) mod 4096;
			else
				x := (x + t) mod 4096;
			end if;
		end procedure;

		procedure m_clear(col: integer) is
			variable f: integer := 0;
		begin
			for i in 0 to 8 / bpp - 1 loop
				f := f * (2 ** bpp) + col mod (2 ** bpp);
			end loop;
			for l in 0 to hh - 1 loop
				for b in 0 to ww * bpp / 8 - 1 loop
					m_write((bank * 256 + base) * 256 + l * bpl + b, f, 255);
				end loop;
			end loop;
		end procedure;

		procedure m_vec(d, ax, ay: integer) is
		begin
			case d is
			when 0 => m_line(ax, 0);
			when 1 => m_line(ax, ay);
			when 2 => m_line(0, ay);
			when 3 => m_line(-ax, ay);
			when 4 => m_line(0, -ay);
			when 5 => m_line(ax, -ay);
			when 6 => m_line(-ax, 0);
			when others => m_line(-ax, -ay);
			end case;
		end procedure;

		procedure m_cmd(c: integer) is
			variable m: integer;
		begin
			m_geo;
			if (c >= 128) then
				m_vec(c mod 8, (c / 32) mod 4, (c / 8) mod 4);
			elsif (c >= 32 or c = 10 or c = 11) then
				m_char(c);
			elsif (c >= 24) then
				m := maximum(dx, dy);
				m_vec(c mod 8, m, m);
			elsif (c >= 16) then
				m_vec(c mod 8, dx, dy);
			else
				case c is
				when 0 => c1 := (c1 / 4) * 4 + 2 + c1 mod 2;
				when 1 => c1 := (c1 / 4) * 4 + c1 mod 2;
				when 2 => c1 := (c1 / 2) * 2 + 1;
				when 3 => c1 := (c1 / 2) * 2;
				when 4 => m_clear(ers);
				when 5 => x := 0; y := 0;
				when 6 => x := 0; y := 0; m_clear(ers);
				when 7 => x := 0; y := 0; dx := 0; dy := 0; c1 := 0; c2 := 0; cs := 16#11#; m_clear(ers);
				when 12 =>
					if ((c1 / 2) mod 2 = 1) then m_clear(pen); else m_clear(ers); end if;
				when 13 => x := 0;
				when 14 => y := 0;
				when others => null;
				end case;
			end if;
		end procedure;

		-- write the settings of the model to the registers
		procedure put_ext is
		begin
			wr(16, base); wr(17, bank); wr(18, size); wr(19, pen); wr(20, ers);
			wr(21, vari + 16 * exor); wr(22, bpl mod 256); wr(23, hgt mod 256); wr(24, hgt / 256);
			m_geo;
		end procedure;

		procedure put_regs is
		begin
			wr(1, c1); wr(2, c2); wr(3, cs); wr(5, dx); wr(7, dy);
			wr(8, x / 256); wr(9, x mod 256); wr(10, y / 256); wr(11, y mod 256);
		end procedure;

		procedure compare(msg: string) is
			variable n: integer := 0;
			variable a, b: integer;
		begin
			-- also some bytes around the touched part
			a := maximum(0, lo - 600);
			b := minimum(MEMSIZE - 1, hi + 600);
			for i in a to b loop
				if (vram(i) /= ref(i)) then
					if (n = 0) then
						report msg & ": first difference at " & to_hstring(to_unsigned(i, 20))
							& " is " & integer'image(vram(i)) & " expected " & integer'image(ref(i));
					end if;
					n := n + 1;
					ref(i) := vram(i);
				end if;
			end loop;
			check(n = 0, msg & ": " & integer'image(n) & " bytes differ");
			lo := MEMSIZE; hi := -1;
		end procedure;

		-- X/Y and the other registers, and STATUS bit 3
		procedure compare_regs(msg: string) is
			variable v: integer;
			variable o: std_logic;
		begin
			expect(1, c1, msg); expect(2, c2, msg); expect(3, cs, msg);
			expect(5, dx, msg); expect(7, dy, msg);
			expect(8, x / 256, msg); expect(9, x mod 256, msg);
			expect(10, y / 256, msg); expect(11, y mod 256, msg);
			rd(0, v);
			if (x >= ww or y >= hh) then o := '1'; else o := '0'; end if;
			check(to_unsigned(v, 8)(3) = o, msg & ": STATUS bit 3");
		end procedure;

		procedure both(c: integer; msg: string) is
		begin
			m_cmd(c);
			run(c);
			compare(msg);
			compare_regs(msg);
		end procedure;

		-- pixel in 1 bit mode, 512 x 512, 64 bytes per line
		impure function pixel(px, py: integer) return std_logic is
		begin
			return to_unsigned(vram((511 - py) * 64 + px / 8), 8)(7 - px mod 8);
		end function;

		type T_XY is array(0 to 17) of integer;
		constant EX_Y: T_XY := (75,76,77,77,78,79,80,80,81,82,83,83,84,85,86,86,87,88);

		variable v, w, n, c: integer;
		variable t0: time;
		variable s0: integer;

	begin
		lo := MEMSIZE; hi := -1;
		wait for 200 ns;
		reset <= '0';
		wait until falling_edge(phi2);
		wait for 2 ns;

		--------------------------------------------------
		report "registers";
		expect(0, 5, "reset");
		for i in 1 to 2 loop expect(i, 0, "reset"); end loop;
		expect(3, 16#11#, "reset");
		for i in 8 to 13 loop expect(i, 0, "reset"); end loop;
		expect(4, 255, "reserved"); expect(6, 255, "reserved");
		expect(14, 255, "reserved"); expect(15, 255, "reserved");
		expect(19, 1, "reset"); expect(22, 64, "reset");
		for i in 1 to 24 loop
			if (i /= 4 and i /= 6 and (i < 12 or i > 15)) then
				wr(i, 16#a5# + i);
			end if;
		end loop;
		expect(1, 16#a6# mod 128, "readback"); expect(2, 16#a7# mod 16, "readback"); expect(3, 16#a8#, "readback");
		expect(5, 16#aa#, "readback"); expect(7, 16#ac#, "readback");
		expect(8, 16#ad# mod 16, "readback"); expect(9, 16#ae#, "readback");
		expect(10, 16#af# mod 16, "readback"); expect(11, 16#b0#, "readback");
		expect(16, 16#b5#, "readback"); expect(17, 16#b6#, "readback"); expect(18, 16#b7# mod 4, "readback");
		expect(19, 16#b8# mod 16, "readback"); expect(20, 16#b9# mod 16, "readback");
		expect(21, 16#12#, "readback"); expect(22, 16#bb#, "readback"); expect(23, 16#bc#, "readback");
		expect(24, 16#bd# mod 4, "readback");
		for i in 25 to 31 loop expect(i, 0, "readback"); end loop;

		--------------------------------------------------
		report "datasheet example, page 17";
		base := 0; bank := 0; size := 0; pen := 1; ers := 0; vari := 0; exor := 0; bpl := 64; hgt := 0;
		c1 := 3; c2 := 1; cs := 16#11#; dx := 17; dy := 13; x := 47; y := 75;
		put_ext; put_regs;
		both(16#13#, "dotted vector");
		check(x = 30 and y = 88, "end point of the example");
		for i in 0 to 17 loop
			for yy in 70 to 95 loop
				if (yy = EX_Y(i) and (i / 2) mod 2 = 0) then
					check(pixel(47 - i, yy) = '1', "example: dot missing");
				else
					check(pixel(47 - i, yy) = '0', "example: extra dot");
				end if;
			end loop;
		end loop;
		-- drawn again with the eraser, there must be nothing left
		wr(1, 1); c1 := 1; wr(8, 0); wr(9, 47); wr(11, 75); x := 47; y := 75;
		both(16#13#, "erase vector");
		check(vram((511 - 75) * 64 + 5) = 0, "example not erased");

		--------------------------------------------------
		report "character A as in the datasheet, page 21";
		c1 := 3;
		for o in 0 to 3 loop
			for s in 1 to 2 loop
				c2 := o * 4; cs := s * 17; x := 100; y := 100;
				put_regs;
				both(16#41#, "A");
				run(4); m_cmd(4); compare("clear");
			end loop;
		end loop;

		--------------------------------------------------
		report "interrupts";
		wait_ready;
		-- ready
		wr(1, 16#43#); expect(1, 16#43#, "irq");
		check(irq = '0', "irq without event");
		wr(0, 16#89#);
		wait_ready_l: for i in 0 to 100 loop
			wait until falling_edge(phi2);
			exit when irq = '1';
		end loop;
		check(irq = '1', "ready irq");
		wait until falling_edge(phi2); wait until falling_edge(phi2);
		wait for 2 ns;
		rd(0, v); check(v / 16 = 16#c#, "status with ready irq " & integer'image(v));
		rd(0, v); check(v / 16 = 0, "status read does not clear");
		check(irq = '0', "irq not cleared by status");
		-- vertical blanking, cleared by irq_clr
		wr(1, 16#23#);
		vblank <= '1'; wait for 1 us; wait until falling_edge(phi2); wait for 2 ns;
		check(irq = '1', "vblank irq");
		irq_clr <= '1'; wait until falling_edge(phi2); wait for 2 ns; irq_clr <= '0';
		wait for 1 us; wait until falling_edge(phi2); wait for 2 ns;
		check(irq = '0', "irq_clr");
		rd(0, v); check((v / 2) mod 2 = 1 and v / 16 = 0, "vblank bit");
		-- light pen: ends with the frame
		wr(1, 16#13#);
		run(8);
		rd(0, v); check(v mod 2 = 0, "light pen sequence not running");
		vblank <= '0'; wait for 3 us; wait until falling_edge(phi2); wait for 2 ns;
		rd(0, v); check(v mod 2 = 0 and v / 16 = 0, "light pen sequence ended too early");
		vblank <= '1'; wait for 1 us; wait until falling_edge(phi2); wait for 2 ns;
		rd(0, v); check(v mod 2 = 1 and v / 16 = 9, "light pen irq");
		expect(12, 0, "XLP"); expect(13, 0, "YLP");
		-- masked
		wr(1, 3); vblank <= '0'; wait for 1 us; vblank <= '1'; wait for 1 us;
		wait until falling_edge(phi2); wait for 2 ns;
		rd(0, v); check(v / 16 = 0 and irq = '0', "masked irq");
		vblank <= '0';
		-- an event at any time around a status read must not get lost
		for i in 0 to 39 loop
			wr(1, 16#23#);
			vblank <= '0'; wait for 500 ns; wait until falling_edge(phi2);
			vblank <= transport '1' after (i * 5) * 1 ns;
			wait for 2 ns;
			n := 0;
			for k in 0 to 9 loop
				rd(0, v);
				n := n + (v / 32) mod 2;
			end loop;
			check(n = 1, "vblank irq seen " & integer'image(n) & " times, i=" & integer'image(i));
		end loop;
		vblank <= '0';
		wr(1, 3);

		--------------------------------------------------
		report "read of a byte";
		c1 := 3; c2 := 0; x := 77; y := 300; dx := 0; dy := 0; put_regs;
		vram((511 - 300) * 64 + 9) := 16#5a#; ref((511 - 300) * 64 + 9) := 16#5a#;
		both(15, "read"); expect(25, 16#5a#, "read");
		x := 700; put_regs; both(15, "read outside"); expect(25, 0, "read outside");

		--------------------------------------------------
		report "speed";
		x := 0; y := 0; dx := 255; dy := 100; put_regs;
		wr(0, 16#11#); t0 := now; s0 := slots; m_cmd(16#11#); wait_ready;
		report "256 dots: " & time'image(now - t0) & ", RAM slots: " & integer'image(slots - s0);
		check(slots - s0 = 512, "slots for a line");
		check(now - t0 < 520 * 74.1 ns, "line too slow");
		compare("speed");
		wr(0, 4); t0 := now; s0 := slots; m_cmd(4); wait_ready;
		report "clear screen: " & time'image(now - t0) & ", RAM slots: " & integer'image(slots - s0);
		check(slots - s0 = 32768, "slots for clear");
		check(now - t0 < 32780 * 74.1 ns, "clear too slow");
		compare("clear");

		--------------------------------------------------
		report "command while busy is ignored";
		x := 10; y := 10; dx := 100; dy := 0; put_regs;
		wr(0, 16#11#); wr(0, 5); m_cmd(16#11#); wait_ready;
		compare("busy"); compare_regs("busy");

		--------------------------------------------------
		report "random commands";
		for i in 0 to MEMSIZE - 1 loop
			v := rnd(0, 255); vram(i) := v; ref(i) := v;
		end loop;
		for i in 1 to NUM_RANDOM loop
			grant_all <= rnd(0, 1) = 0;
			if (i mod 4 = 1) then
				base := rnd(0, 255); bank := rnd(0, 7); size := rnd(0, 2);
				pen := rnd(0, 15); ers := rnd(0, 15); vari := rnd(0, 2); exor := rnd(0, 1);
				bpl := rnd(1, 100); if (rnd(0, 9) = 0) then bpl := 256; end if;
				if (vari < 2 and rnd(0, 3) /= 0) then bpl := rnd(64, 80); end if;
				hgt := rnd(0, 500);
				if (rnd(0, 9) = 0) then hgt := 1023; end if;
				if (rnd(0, 5) = 0) then bank := rnd(8, 255); end if;	-- beyond the RAM, or upper half
				if (rnd(0, 5) = 0) then bank := rnd(8, 15); end if;
				if (rnd(0, 5) = 0) then bank := 7; base := rnd(200, 255); end if;
				put_ext;
			end if;
			c1 := rnd(0, 15);
			if (rnd(0, 4) /= 0) then c1 := (c1 / 2) * 2 + 1; end if;
			c2 := rnd(0, 15); cs := rnd(1, 4) * 16 + rnd(1, 4);
			if (rnd(0, 7) = 0) then cs := rnd(0, 255); end if;
			dx := rnd(0, 255); dy := rnd(0, 255);
			if (rnd(0, 3) = 0) then dx := rnd(0, 12); dy := rnd(0, 12); end if;
			x := rnd(0, ww + 20) mod 4096; y := rnd(0, hh + 20) mod 4096;
			if (rnd(0, 9) = 0) then x := rnd(0, 4095); y := rnd(0, 4095); end if;
			if (rnd(0, 9) = 0) then x := 4095 - rnd(0, 20); end if;
			put_regs;
			case rnd(0, 9) is
			when 0 | 1 | 2 | 3 => c := rnd(16, 31);
			when 4 | 5 => c := rnd(128, 255);
			when 6 | 7 | 8 => c := CODES(rnd(0, 5));
			when others =>
				c := rnd(0, 14);
				if (c = 8 or c = 9) then c := 12; end if;
			end case;
			-- the glyphs outside of this list are not in the model
			both(c, "random " & integer'image(i) & " cmd " & integer'image(c));
		end loop;
		-- everything, not only the touched part
		lo := 600; hi := MEMSIZE - 601; compare("whole memory");

		report "TB done: errors " & integer'image(errors);
		if (errors = 0) then
			report "EF936X TEST PASSED";
		else
			report "EF936X TEST FAILED";
		end if;
		done <= true;
		wait;
	end process;

end sim;
