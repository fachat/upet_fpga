----------------------------------------------------------------------------------
-- tb_hsg: emulation of the HSG card (registers at $AF00-$AF7F) in the whole design
-- (ShellUltra.vhd), with the CPU bus-cycle model of tb_ef936x_sys
--
-- * register bank $fc; without $e801 bit 0, $AFxx is RAM
-- * all registers of the card; bank 1 and the other pages, and the RAM below, are not touched
-- * drawing with XOR, reading pixels, the two pages of the 512x256 version
-- * display switch: the frame must show the bitmap, and then the PET text screen again,
--   exactly as before, for 50 and 60 Hz, although all registers of the Viccy are still
--   set for the text screen
--
-- Run: make -f ef936x.mk hsg (see README.md)
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use std.textio.all;

entity tb_hsg is
	Generic (
		RUN: integer := 0	-- 0: 512x512; 1: 512x256; 2: 512x512 at 60 Hz
	);
end tb_hsg;

architecture sim of tb_hsg is

	constant T_Q : time := 18.518 ns;

	signal q50m  : std_logic := '0';
	signal nres  : std_logic := '0';
	signal done  : boolean := false;
	signal nirq  : std_logic;

	signal A     : std_logic_vector(15 downto 0);
	signal D     : std_logic_vector(7 downto 0);
	signal vda, vpa, rwb : std_logic := '0';
	signal phi2  : std_logic;

	signal VA    : std_logic_vector(18 downto 0);
	signal FA    : std_logic_vector(19 downto 15);
	signal VD    : std_logic_vector(7 downto 0);
	signal nvramsel, nframsel, ramrwb : std_logic;
	signal vsync, hsync : std_logic;
	signal pxl : std_logic_vector(5 downto 0);

	type mem_t is array (natural range <>) of integer range 0 to 255;
	shared variable vram : mem_t(0 to 2**19 - 1) := (others => 0);
	shared variable fram : mem_t(0 to 2**19 - 1) := (others => 0);

	signal errors : integer := 0;

	-- captured frame: index of the colour of each pixel
	type frame_t is array(0 to 575, 0 to 719) of integer range 0 to 63;
	shared variable frame : frame_t;
	signal capture, captured : integer := 0;
	signal hz60 : boolean := false;

begin

	q50m <= not q50m after T_Q / 2 when not done;
	nirq <= 'H';

	dut: entity work.ShellUltra
	port map (
		q50m => q50m, nres => nres, nirq => nirq,
		c8phi2 => open, c2phi2 => open, cphi2 => open, graphic => '0',
		A => A, D => D, vda => vda, vpa => vpa, rwb => rwb, rdy => '1',
		phi2 => phi2, vpb => '1', e => '0', mlb => '1',
		cpu_nbe => open, nbe_dout => open, sync => open, be_in => '0',
		nmemsel => open, niosel => open, extio => '0', ioinh => '0', nbe_out => open,
		VA => VA, FA => FA, VD => VD,
		nvramsel => nvramsel, nframsel => nframsel, ramrwb => ramrwb,
		vsync => vsync, hsync => hsync, pet_vsync => open, pxl_out => pxl,
		spi_out => open, spi_clk => open, spi_in1 => '1', spi_in3 => '1',
		spi_sela => open, spi_selb => open, spi_selc => open,
		spi_naudio => open, spi_aclk => open, spi_amosi => open, nldac => open
	);

	------------------------------------------------------
	-- RAMs. A write takes place all the time while /RAMWE is low, so that an address that
	-- changes too early or late does harm

	vram_p: process(nvramsel, ramrwb, VA, VD)
	begin
		VD <= (others => 'Z');
		if (nvramsel = '0') then
			assert not is_x(VA) report "video RAM address undefined" severity failure;
			if (ramrwb = '0') then
				if (not is_x(VD)) then
					vram(to_integer(unsigned(VA))) := to_integer(unsigned(VD));
				end if;
			else
				VD <= std_logic_vector(to_unsigned(vram(to_integer(unsigned(VA))), 8));
			end if;
		end if;
	end process;

	fram_p: process(nframsel, rwb, FA, A, D)
		variable adr : integer;
	begin
		D <= (others => 'Z');
		if (nframsel = '0' and not is_x(FA) and not is_x(A(14 downto 0))) then
			adr := to_integer(unsigned(FA(18 downto 15) & A(14 downto 0)));
			if (rwb = '0') then
				if (not is_x(D)) then
					fram(adr) := to_integer(unsigned(D));
				end if;
			else
				D <= std_logic_vector(to_unsigned(fram(adr), 8));
			end if;
		end if;
	end process;

	------------------------------------------------------

	cpu_p: process

		-- starts and ends 5 ns after phi2 falls
		procedure cycle(bank, addr: integer; wr: boolean; data: integer; result: out integer) is
			variable v: std_logic_vector(7 downto 0);
		begin
			wait for 5 ns;
			A <= std_logic_vector(to_unsigned(addr, 16));
			D <= std_logic_vector(to_unsigned(bank, 8));
			vda <= '1'; vpa <= '0';
			if (wr) then rwb <= '0'; else rwb <= '1'; end if;
			wait until rising_edge(phi2);
			wait for 3 ns;
			if (wr) then D <= std_logic_vector(to_unsigned(data, 8)); else D <= (others => 'Z'); end if;
			wait until falling_edge(phi2);
			v := D'delayed(1 ns);
			if (is_x(v)) then
				result := -1;
			else
				result := to_integer(unsigned(v));
			end if;
			wait for 5 ns;
			D <= (others => 'Z');
			rwb <= '1';
		end procedure;

		procedure poke(bank, addr, data: integer) is
			variable v: integer;
		begin
			cycle(bank, addr, true, data, v);
		end procedure;

		variable v, w, n: integer;

		procedure check(ok: boolean; msg: string) is
		begin
			if (not ok) then
				report "ERROR: " & msg;
				errors <= errors + 1;
			end if;
		end procedure;

		-- memory mapped Viccy register
		procedure reg(r, data: integer) is
		begin
			poke(0, 16#e880# + r, data);
		end procedure;

		procedure rdreg(r: integer; val: out integer) is
		begin
			cycle(0, 16#e880# + r, false, 0, val);
		end procedure;

		-- register of the drawing engine
		procedure g(r, data: integer) is
		begin
			poke(0, 16#e8c0# + r, data);
		end procedure;


		-- registers of the card
		procedure h(r, data: integer) is
		begin
			poke(0, 16#af00# + r, data);
		end procedure;

		procedure rdh(r: integer; val: out integer) is
		begin
			cycle(0, 16#af00# + r, false, 0, val);
		end procedure;

		procedure rd(bank, addr: integer; val: out integer) is
		begin
			cycle(bank, addr, false, 0, val);
		end procedure;

		procedure cmd(c: integer) is
			variable s: integer;
		begin
			h(16#70#, c);
			loop
				rdh(16#70#, s);
				check(s >= 0, "status undefined");
				exit when (s / 4) mod 2 = 1;
			end loop;
		end procedure;

		procedure pos(x, y: integer) is
		begin
			h(16#78#, x / 256); h(16#79#, x mod 256); h(16#7a#, y / 256); h(16#7b#, y mod 256);
		end procedure;

		procedure text(s: string) is
		begin
			for i in s'range loop
				cmd(character'pos(s(i)));
			end loop;
		end procedure;

		procedure picture(height: integer; name: string) is
		begin
			cmd(7); cmd(0); cmd(2);
			h(16#75#, 255); h(16#77#, 255);
			pos(0, 0); cmd(16#11#); cmd(16#11#);
			pos(511, 0); cmd(16#13#); cmd(16#13#);
			for y in 0 to 1 loop
				pos(0, y * (height - 1));
				for i in 0 to 2 loop cmd(16#10#); end loop;
			end loop;
			for x in 0 to 1 loop
				pos(x * 511, 0);
				for i in 0 to (height / 256) loop cmd(16#12#); end loop;
			end loop;
			h(16#73#, 16#44#);
			pos(40, height - 60); text(name);
		end procedure;

		procedure get_frame is
		begin
			capture <= capture + 1;
			wait until captured = capture and capture'stable;
			wait until falling_edge(phi2); wait for 5 ns;
		end procedure;

		procedure frames(count: integer) is
		begin
			for i in 1 to count loop wait until rising_edge(vsync); end loop;
			wait until falling_edge(phi2); wait for 5 ns;
		end procedure;

		-- compare the frame with the bitmap
		procedure check_bitmap(base, height: integer; msg: string) is
			variable x0, y0, wrong, inside, lines, yb, b, fg, bg: integer;
		begin
			-- 512 pixels centered in 720, 512 lines in 576 or 480
			if (hz60) then lines := 480; else lines := 576; end if;
			if (hz60) then y0 := -15; else y0 := 32; end if;
			-- the position is found with the frame around the picture
			x0 := -1;
			for x in 0 to 719 loop
				if (frame(lines / 2 + 1, x) /= frame(lines / 2 + 1, 0) and x0 < 0) then x0 := x; end if;
			end loop;
			report msg & ": left border " & integer'image(x0);
			check(x0 > 90 and x0 < 118, msg & ": horizontal position");
			if (x0 < 0) then return; end if;
			fg := frame(lines / 2 + 1, x0); bg := frame(lines / 2 + 1, x0 + 2);
			wrong := 0; inside := 0;
			for y in 0 to lines - 1 loop
				for x in 0 to 718 loop	-- the last pixel is always black
					if (x >= x0 and x < x0 + 512 and y >= y0 and y < y0 + 512) then
						yb := y - y0;
						if (height = 256) then yb := yb / 2; end if;
						b := vram(base + yb * 64 + (x - x0) / 8) / 2 ** (7 - (x - x0) mod 8) mod 2;
						if ((b = 1 and frame(y, x) /= fg) or (b = 0 and frame(y, x) /= bg)) then
							wrong := wrong + 1;
							if (wrong < 5) then report "x " & integer'image(x - x0) & " y " & integer'image(y - y0) & " bit " & integer'image(b); end if;
						end if;
						inside := inside + b;
					elsif (frame(y, x) /= frame(0, 0) or frame(y, x) = fg) then
						wrong := wrong + 1;
						if (wrong < 5) then report "border at x " & integer'image(x) & " y " & integer'image(y); end if;
					end if;
				end loop;
			end loop;
			check(wrong = 0 and inside > 1000, msg & ": " & integer'image(wrong) & " wrong pixels, "
				& integer'image(inside) & " set");
		end procedure;

		variable text_frame : frame_t;
		variable bas: integer;

	begin
		A <= (others => 'Z'); D <= (others => 'Z'); vda <= '0'; vpa <= '0'; rwb <= '1';
		nres <= '0';
		wait for 2 us;
		nres <= '1';
		wait until falling_edge(phi2);
		wait for 5 ns;

		-- $fc is only selected by a write
		poke(0, 16#e800#, 16#fc#);
		rd(0, 16#e800#, v); check(v = 16#fc#, "register bank " & integer'image(v));
		rd(0, 16#e801#, v); check(v = 0, "$fc/$e801 after reset " & integer'image(v));
		rd(0, 16#e802#, v); check(v = 0, "$fc/$e802");

		-- RAM without the card
		poke(0, 16#e800#, 16#ff#); poke(0, 16#e801#, 0); poke(0, 16#e803#, 3);
		poke(0, 16#af00#, 16#12#); poke(0, 16#af70#, 16#34#); poke(0, 16#af30#, 16#56#); poke(0, 16#af78#, 16#78#);
		poke(0, 16#ae70#, 16#9a#); poke(0, 16#b070#, 16#bc#); poke(2, 16#af78#, 16#de#);
		rd(0, 16#af00#, v); rd(0, 16#af78#, w); check(v = 16#12# and w = 16#78#, "RAM at $AFxx");

		-- text screen: 80 columns, 25 rows, a different character in each cell
		for i in 0 to 8191 loop vram(i) := (i * 37 + i / 256 * 11 + 1) mod 256; end loop;
		for i in 0 to 2047 loop vram(16#9000# + i) := i mod 256; end loop;
		for i in 0 to 2047 loop vram(16#d000# + i) := 5; end loop;
		poke(0, 16#e800#, 16#ff#); poke(0, 16#e801#, 0);
		poke(0, 16#e807#, 16#42#);
		poke(0, 16#e880#, 32); poke(0, 16#e881#, 16#54#);
		reg(5, 40); reg(6, 25); reg(12, 16#90#); reg(13, 0); reg(20, 16#d0#); reg(21, 0);
		reg(24, 3); reg(25, 2); reg(27, 0); reg(26, 16#f0#); reg(34, 2);
		-- cursor at the last character, so it is seen last before the bitmap
		reg(10, 0); reg(14, 16#97#); reg(15, 16#cf#);
		if (RUN = 2) then reg(8, 16#40#); hz60 <= true; end if;
		-- the first frame after reset is not complete
		frames(2); get_frame;
		text_frame := frame;

		-- set up by the boot ROM. The mapping stays when another bank is selected
		reg(63, 255); reg(81, 1); reg(80, 0);
		poke(0, 16#e800#, 16#fc#); poke(0, 16#e801#, 16#ff#);
		rd(0, 16#e801#, v); check(v = 1, "$fc/$e801 is " & integer'image(v));
		poke(0, 16#e800#, 16#ff#);
		rd(0, 16#e801#, v); check(v = 0, "$ff/$e801 changed");
		poke(0, 16#e803#, 3);

		for variant in 0 to 1 loop
			next when variant /= RUN mod 2;
			report "version " & integer'image(variant);
			reg(63, 255); reg(85, variant);
			h(0, 0);
			pos(16#123#, 16#145#);
			rdh(16#78#, v); rdh(16#79#, w); check(v = 1 and w = 16#23#, "X");
			rdh(16#7a#, v); rdh(16#7b#, w); check(v = 1 and w = 16#45#, "Y");
			rdreg(64 + 9, v); check(v = 16#23#, "X in the Viccy");
			rdh(16#10#, v); check(v = 0, "light pen");
			rdh(16#00#, v); check(v = 0, "mode register is write only");
			rdh(16#74#, v); check(v = 255, "reserved register");

			if (variant = 0) then
				picture(512, "HSG 512x512");
				-- the page bits have no function
				h(0, 16#1a#); get_frame;
				check_bitmap(65536, 512, "512x512");
			else
				h(0, 0); picture(256, "PAGE 1");
				h(0, 2); picture(256, "PAGE 2");
				for i in 0 to 1 loop
					h(0, 16#08# + 16 * i); get_frame;
					check_bitmap(65536 + 16384 * i, 256, "512x256 page " & integer'image(i + 1));
				end loop;
				n := 0;
				for i in 0 to 16383 loop if (vram(65536 + i) /= vram(65536 + 16384 + i)) then n := n + 1; end if; end loop;
				check(n > 20, "both pages are the same");
				h(0, 0);
			end if;

			-- pen with read-modify-write; pixel read
			bas := 65536 + (511 - 256 * variant - 100) * 64;
			cmd(4); cmd(0); cmd(2);
			h(16#75#, 4); pos(8, 100); cmd(16#10#);
			check(vram(bas + 1) = 16#f8#, "line " & integer'image(vram(bas + 1)));
			h(0, 4); pos(10, 100); cmd(16#10#); h(0, 0);
			check(vram(bas + 1) = 16#c6#, "line with XOR " & integer'image(vram(bas + 1)));
			pos(8, 100); cmd(15); rdh(16#20#, v); check(v = 16#9c#, "$AF20 is " & integer'image(v));
			pos(16, 100); cmd(15); rdh(16#20#, v); check(v = 255, "$AF20 of the next byte");
			-- on page 2
			if (variant = 1) then
				h(0, 2); pos(8, 100); cmd(15); rdh(16#20#, v); check(v = 255, "$AF20 on page 2"); h(0, 0);
			end if;
		end loop;

		-- registers are not changed by the display switch
		rdreg(32, v); check(v = 16#54#, "r32 is " & integer'image(v));
		rdreg(6, v); check(v = 25, "r6"); rdreg(24, v); check(v = 3, "r24");

		-- disabling the card switches back to the text screen
		poke(0, 16#e800#, 16#fc#); poke(0, 16#e801#, 0);
		rd(0, 16#e801#, v); check(v = 0, "$fc/$e801 off"); poke(0, 16#e800#, 16#ff#);
		-- the lines above the window depend on the previous frame
		frames(1); get_frame;
		n := 0;
		for y in 0 to 479 loop
			for x in 0 to 719 loop
				if (frame(y, x) /= text_frame(y, x)) then n := n + 1; end if;
			end loop;
		end loop;
		check(n = 0, "text screen: " & integer'image(n) & " different pixels");
		n := 0;
		for i in 0 to 2047 loop
			if (vram(16#9000# + i) /= i mod 256 or vram(16#d000# + i) /= 5) then n := n + 1; end if;
		end loop;
		check(n = 0, "screen memory changed");

		-- the RAM below and besides the registers
		rd(0, 16#af00#, v); check(v = 16#12#, "RAM $AF00 " & integer'image(v));
		rd(0, 16#af70#, v); check(v = 16#34#, "RAM $AF70 " & integer'image(v));
		rd(0, 16#af30#, v); check(v = 16#56#, "RAM $AF30 " & integer'image(v));
		rd(0, 16#af78#, v); check(v = 16#78#, "RAM $AF78 " & integer'image(v));
		rd(0, 16#ae70#, v); check(v = 16#9a#, "RAM $AE70");
		rd(0, 16#b070#, v); check(v = 16#bc#, "RAM $B070");

		-- enabled again: other banks, 1 MHz, and the 8296 memory map
		poke(0, 16#e800#, 16#fc#); poke(0, 16#e801#, 1); poke(0, 16#e800#, 16#ff#);
		rd(2, 16#af78#, v); check(v = 16#de#, "bank 2");
		poke(0, 16#e803#, 0);
		h(16#79#, 16#5a#); rdh(16#79#, v); check(v = 16#5a#, "1 MHz");
		poke(0, 16#e801#, 16#08#); poke(0, 16#fff0#, 16#80#);
		poke(0, 16#af79#, 16#77#); rd(1, 16#2f79#, v);
		poke(0, 16#fff0#, 0);
		rdh(16#79#, w); check(v = 16#77# and w = 16#5a#, "8296 " & integer'image(v) & " " & integer'image(w));

		report "TB done: errors " & integer'image(errors);
		if (errors = 0) then
			report "HSG TEST PASSED";
		else
			report "HSG TEST FAILED";
		end if;
		done <= true;
		wait;
	end process;

	------------------------------------------------------
	-- one frame, every second qclk is a pixel. Also written to out/hsgN.ppm

	frame_p: process
		file ppm: text;
		variable l: std.textio.line;
		variable p, lines, total, back: integer;
	begin
		wait until capture /= captured;
		-- end of the vertical sync pulse
		wait until falling_edge(vsync);
		wait until rising_edge(vsync);
		wait until rising_edge(hsync);
		if (hz60) then lines := 480; back := 30; else lines := 576; back := 39; end if;
		-- visible lines start after the back porch
		for i in 1 to back - 2 loop wait until rising_edge(hsync); end loop;
		file_open(ppm, "out/hsg" & integer'image(RUN) & integer'image(capture) & ".ppm", write_mode);
		write(l, "P3 720 " & integer'image(lines) & " 3"); writeline(ppm, l);
		for y in 0 to lines - 1 loop
			wait until rising_edge(hsync);
			if (hz60) then total := 61; else total := 69; end if;
			for i in 1 to total loop wait until rising_edge(q50m); wait until rising_edge(q50m); end loop;
			for x in 0 to 719 loop
				wait until rising_edge(q50m);
				wait until rising_edge(q50m);
				p := to_integer(unsigned(pxl));
				frame(y, x) := p;
				write(l, integer'image(p / 16) & " " & integer'image(p / 4 mod 4) & " " & integer'image(p mod 4) & " ");
			end loop;
			writeline(ppm, l);
		end loop;
		file_close(ppm);
		captured <= capture;
	end process;

end sim;
