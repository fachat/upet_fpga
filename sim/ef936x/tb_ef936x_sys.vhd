----------------------------------------------------------------------------------
-- tb_ef936x_sys: the EF936x drawing engine in the whole design (ShellUltra.vhd)
--
-- * CPU bus-cycle model, one cycle after the other, at full speed and at 1 MHz
-- * models of the fast RAM and of the video RAM
-- * registers through r63 = 255, by index register and memory mapped, interrupt in r35/r36
-- * the same picture is drawn while the CPU does nothing, and while it accesses the video
--   RAM all the time, together with display and DAC DMA; both must be the same
-- * the CPU writes to bytes in which the engine draws; no write may get lost
-- * a CPU that runs from the fast RAM must not become slower
-- * writes the displayed picture to out/frame.ppm
-- With HAS_GDP = '0', only checks that r63 = 255 is not accepted
--
-- Run: make -f ef936x.mk system (see README.md)
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use std.textio.all;

entity tb_ef936x_sys is
	Generic (
		HAS_GDP: std_logic := '1'
	);
end tb_ef936x_sys;

architecture sim of tb_ef936x_sys is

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
	signal writes : integer := 0;	-- write slots of the engine
	signal eng_slot : std_logic := '0';
	signal capture, captured : boolean := false;

begin

	q50m <= not q50m after T_Q / 2 when not done;
	nirq <= 'H';

	dut: entity work.ShellUltra
	generic map (
		HAS_GDP => HAS_GDP
	)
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

	-- set-up and hold at the end of a write of the engine
	-- eng_slot: gdp_slot_w before the edge that also changes /RAMWE
	eng_p: process
		alias gdp_slot_w is <<signal .tb_ef936x_sys.dut.top_c.gdp_slot_w : std_logic>>;
	begin
		wait until rising_edge(q50m);
		eng_slot <= gdp_slot_w;
	end process;

	vchk_p: process(ramrwb, VA, VD)
		variable t_addr, t_data, t_we: time := 0 ns;
	begin
		if ((VA'event or VD'event) and now - t_we < 5 ns and t_we > 0 ns) then
			report "video RAM hold time" severity failure;
		end if;
		if (ramrwb'event and ramrwb = '1' and eng_slot = '1') then
			assert now - t_addr > 20 ns and now - t_data > 10 ns and not is_x(VD)
				report "video RAM write set-up time" severity failure;
			t_we := now;
			writes <= writes + 1;
		end if;
		if (VA'event) then t_addr := now; end if;
		if (VD'event) then t_data := now; end if;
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

		type T_LOAD is (NOTHING, FAST, VIDEO);
		variable load: T_LOAD := NOTHING;
		variable cnt: integer := 0;
		variable t0, dt, dt_max: time;

		-- wait until the command is done
		procedure done_wait is
			variable s: integer;
		begin
			loop
				if (load = VIDEO) then
					-- video RAM accesses in bank $0f, which is not used otherwise
					for i in 1 to 3 loop
						t0 := now;
						poke(16#0f#, cnt mod 65536, cnt mod 251);
						if (now - t0 > dt_max) then dt_max := now - t0; end if;
						cycle(16#0f#, cnt mod 65536, false, 0, s);
						check(s = cnt mod 251, "video RAM of the CPU is " & integer'image(s) & ", expected " & integer'image(cnt mod 251));
						cnt := cnt + 1;
					end loop;
				end if;
				cycle(0, 16#e8c0#, false, 0, s);
				check(s >= 0, "status undefined");
				exit when (s / 4) mod 2 = 1;
			end loop;
		end procedure;

		procedure cmd(c: integer) is
		begin
			g(0, c);
			done_wait;
		end procedure;

		procedure pos(x, y: integer) is
		begin
			g(8, x / 256); g(9, x mod 256); g(10, y / 256); g(11, y mod 256);
		end procedure;

		-- line from the current position
		procedure line(dx, dy: integer) is
			variable c, ax, ay: integer;
		begin
			ax := abs dx; ay := abs dy; c := 16#11#;
			if (dx < 0) then c := c + 2; end if;
			if (dy < 0) then c := c + 4; end if;
			-- longer than one vector
			if (ax > 255 or ay > 255) then
				for i in 1 to 4 loop
					g(5, ax * i / 4 - ax * (i - 1) / 4);
					g(7, ay * i / 4 - ay * (i - 1) / 4);
					cmd(c);
				end loop;
			else
				g(5, ax); g(7, ay);
				cmd(c);
			end if;
		end procedure;

		procedure text(s: string) is
		begin
			for i in s'range loop
				cmd(character'pos(s(i)));
			end loop;
		end procedure;

		procedure picture is
		begin
			cmd(7);
			g(1, 3);
			line(511, 0); line(0, 511); line(-511, 0); line(0, -511);
			-- fan
			for i in 0 to 16 loop
				pos(30, 30);
				line(12 * i, 200 - 12 * i);
			end loop;
			-- line types
			for i in 0 to 3 loop
				g(2, i);
				pos(260, 60 + 20 * i);
				line(220, 10);
			end loop;
			g(2, 0);
			-- text in different sizes and directions
			pos(40, 440); g(3, 16#55#); text("UltiPET");
			pos(40, 400); g(3, 16#22#); text("EF9365 512x512");
			g(2, 4); pos(260, 440); g(3, 16#44#); text("tilted");
			g(2, 8); pos(490, 180); g(3, 16#22#); text("vertical");
			g(2, 12); pos(440, 180); text("both");
			g(2, 0); g(3, 16#11#);
			for i in 0 to 95 loop
				if (i mod 32 = 0) then pos(40, 370 - 12 * (i / 32)); end if;
				cmd(32 + i);
			end loop;
			-- blocks, eraser, XOR
			g(3, 16#ff#); pos(40, 250); cmd(11);
			g(1, 1); g(3, 16#88#); pos(54, 264); cmd(11);
			g(1, 3); g(21, 16#10#);
			g(3, 16#ff#); pos(130, 250); cmd(11);
			pos(160, 230); cmd(11);
			g(21, 0);
		end procedure;

		type T_RGN is array(0 to 32767) of integer range 0 to 255;
		variable first: T_RGN;

	begin
		A <= (others => 'Z'); D <= (others => 'Z'); vda <= '0'; vpa <= '0'; rwb <= '1';
		nres <= '0';
		wait for 2 us;
		nres <= '1';
		wait until falling_edge(phi2);
		wait for 5 ns;

		-- full speed
		poke(0, 16#e800#, 16#ff#);
		poke(0, 16#e803#, 16#03#);

		-- register window by the index register
		poke(0, 16#e880#, 63); poke(0, 16#e881#, 16#ff#);
		cycle(0, 16#e881#, false, 0, v);
		if (HAS_GDP = '0') then
			check(v = 0, "r63 = 255 accepted without drawing engine");
			report "TB done: errors " & integer'image(errors);
			wait for 1 ns;
			if (errors = 0) then
				report "EF936X SYSTEM TEST PASSED";
			end if;
			done <= true;
			wait;
		end if;
		check(v = 255, "r63 is " & integer'image(v));
		-- r64 ff. with auto-increment
		poke(0, 16#e882#, 64 + 8);
		poke(0, 16#e883#, 1); poke(0, 16#e883#, 2); poke(0, 16#e883#, 3); poke(0, 16#e883#, 4);
		poke(0, 16#e882#, 64 + 8);
		for i in 1 to 4 loop
			cycle(0, 16#e883#, false, 0, v);
			check(v = i, "X/Y by index register");
		end loop;

		-- 512 x 512 bitmap at $0000 of the video bank, 80 column mode, registers mapped
		poke(0, 16#e880#, 32); poke(0, 16#e881#, 16#52#);
		reg(8, 16#83#); reg(5, 64); reg(6, 64); reg(9, 7);
		reg(12, 0); reg(13, 0); reg(38, 17); reg(39, 49);
		reg(26, 16#f0#); reg(34, 2);
		rdreg(63, v); check(v = 255, "r63 memory mapped");
		rdreg(64 + 9, v); check(v = 2, "X memory mapped");
		rdreg(64 + 4, v); check(v = 255, "reserved register");
		-- other windows are not changed
		reg(63, 4); reg(64, 16#33#); reg(63, 0); reg(65, 16#44#); reg(63, 255);
		rdreg(64 + 9, v); check(v = 2, "X after other windows");
		reg(63, 4); rdreg(64, v); check(v = 16#33#, "sprite register " & integer'image(v)); reg(64, 0);
		reg(63, 0); rdreg(65, v); check(v = 16#44#, "palette register " & integer'image(v)); reg(65, 16#49#);
		reg(63, 255);

		-- interrupt: only with r35 bit 4. The sprite interrupts have no reset
		reg(36, 16#0f#);
		-- (without cmd, which reads STATUS and so clears the flag)
		g(1, 16#40#); g(0, 16#00#);
		for i in 0 to 7 loop cycle(0, 16#1000#, false, 0, v); end loop;
		rdreg(36, v); check(v = 16#10#, "r36 " & integer'image(v));
		check(nirq = 'H', "interrupt not enabled in r35");
		reg(35, 16#10#); rdreg(35, v); check(v = 16#10#, "r35");
		check(nirq = '0', "interrupt");
		rdreg(36, v); check(v = 16#90#, "r36 " & integer'image(v));
		reg(36, 16#0f#); rdreg(36, v); check(v = 16#90#, "r36 not cleared by the other bits");
		reg(36, 16#10#); rdreg(36, v); rdreg(36, v);
		check(v = 0 and nirq = 'H', "interrupt cleared by r36");
		g(0, 16#00#);
		for i in 0 to 7 loop cycle(0, 16#1000#, false, 0, v); end loop;
		check(nirq = '0', "second interrupt"); rdreg(64, v); check(v / 16 = 16#c#, "interrupt in STATUS " & integer'image(v));
		rdreg(64, v); rdreg(64, v); check(v / 16 = 0 and nirq = 'H', "interrupt cleared by STATUS");
		reg(35, 0); g(1, 3);

		-- a bank that does not exist
		vram(16#0000#) := 16#a5#; g(17, 8); g(1, 3); cmd(4);
		check(vram(0) = 16#a5#, "write with bank 8"); g(17, 0);

		report "picture";
		dt := now; picture; dt := now - dt;
		report "drawing time, CPU only polls: " & time'image(dt);
		for i in 0 to 32767 loop first(i) := vram(i); end loop;

		-- the displayed frame
		capture <= true;
		wait until captured;
		wait until falling_edge(phi2); wait for 5 ns;

		-- DAC DMA in a loop, as fast as possible
		for i in 0 to 7 loop poke(0, 16#e830# + i, 0); end loop;
		poke(0, 16#e832#, 7); poke(0, 16#e834#, 1); poke(0, 16#e836#, 3); poke(0, 16#e83f#, 16#03#);

		report "picture with video RAM accesses of the CPU, and DAC DMA";
		load := VIDEO; dt_max := 0 ns;
		dt := now; picture; dt := now - dt;
		report "drawing time: " & time'image(dt) & ", " & integer'image(cnt) & " CPU writes, longest "
			& time'image(dt_max);
		n := 0;
		for i in 0 to 32767 loop
			if (first(i) /= vram(i)) then n := n + 1; end if;
		end loop;
		check(n = 0, integer'image(n) & " bytes differ");
		load := NOTHING;
		poke(0, 16#e83f#, 0);

		-- A vertical line, one dot per byte. The CPU writes to the same bytes, starting a
		-- bit later each time, so that it meets the engine in some of the passes. A CPU write
		-- between the read and the write of the engine would get lost
		report "CPU and engine in the same byte";
		w := 0;
		for k in 0 to 23 loop
			g(17, 1); cmd(6);	-- bank 1, clear
			g(1, 3); g(5, 0); g(7, 255); pos(0, 0);
			g(0, 16#11#);
			for i in 1 to k loop
				cycle(0, 16#1000#, false, 0, v);
			end loop;
			for i in 0 to 255 loop
				poke(16#09#, (511 - i) * 64, 1);
			end loop;
			done_wait;
			n := 0;
			for i in 0 to 255 loop
				v := vram(65536 + (511 - i) * 64);
				if (v mod 2 = 0) then n := n + 1; end if;
				if (v = 129) then w := w + 1; end if;	-- CPU first, then the engine
			end loop;
			check(n = 0, integer'image(n) & " CPU writes lost, pass " & integer'image(k));
		end loop;
		report integer'image(w) & " of 6144 bytes written by the CPU first";
		check(w > 100 and w < 6000, "CPU and engine did not meet");
		g(17, 0);

		report "speed of the CPU in the fast RAM";
		g(17, 2);
		t0 := now;
		for i in 0 to 4999 loop cycle(1, i, false, 0, v); end loop;
		dt := now - t0;
		g(0, 4); t0 := now;
		for i in 0 to 4999 loop cycle(1, i, false, 0, v); end loop;
		check(now - t0 = dt, "CPU slower while drawing: " & time'image(now - t0) & " / " & time'image(dt));
		rdreg(64, v); check((v / 4) mod 2 = 0, "clear screen already done");
		done_wait;
		check(vram(2 * 65536) = 0, "clear bank 2");

		report "1 MHz";
		poke(0, 16#e803#, 0);
		g(17, 3); g(1, 3); pos(0, 0); g(5, 255); g(7, 0);
		t0 := now;
		cmd(16#11#);
		report "256 dots: " & time'image(now - t0);
		n := 0;
		for i in 0 to 31 loop
			if (vram(3 * 65536 + 511 * 64 + i) /= 255) then n := n + 1; end if;
		end loop;
		check(n = 0, "line at 1 MHz");
		check(writes > 100000, "set-up and hold times only checked for " & integer'image(writes) & " writes");

		wait for 1 us;
		report "TB done: errors " & integer'image(errors);
		if (errors = 0) then
			report "EF936X SYSTEM TEST PASSED";
		else
			report "EF936X SYSTEM TEST FAILED";
		end if;
		done <= true;
		wait;
	end process;

	------------------------------------------------------
	-- one frame, every second qclk is a pixel

	frame_p: process
		file ppm: text;
		variable l: std.textio.line;
	begin
		wait until capture;
		wait until rising_edge(vsync);
		file_open(ppm, "out/frame.ppm", write_mode);
		write(l, string'("P3 864 625 3")); writeline(ppm, l);
		for y in 0 to 624 loop
			for x in 0 to 863 loop
				wait until rising_edge(q50m);
				wait until rising_edge(q50m);
				write(l, to_integer(unsigned(pxl(5 downto 4)))); write(l, ' ');
				write(l, to_integer(unsigned(pxl(3 downto 2)))); write(l, ' ');
				write(l, to_integer(unsigned(pxl(1 downto 0)))); write(l, ' ');
			end loop;
			writeline(ppm, l);
		end loop;
		file_close(ppm);
		captured <= true;
		wait;
	end process;

end sim;
