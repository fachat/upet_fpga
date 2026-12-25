----------------------------------------------------------------------------------
-- tb_i2c: end-to-end test of the built-in I2C master ($e80c-$e80f) and I2C
-- switch of the Ultra-CPU 3.0a
--
-- DUT: ShellUCPU30a.vhd (entity ShellUltraHdmi) with Top, pca9665_core,
--      tca9548a etc.
--
-- The I2C protocol of the core itself is tested in
-- cbmio/petio/sim/tb_pca9665_master.vhd. This test is about the integration:
-- address decoding, CPU cycle timing at all speeds, clock, interrupt, pins.
-- See README.md for the list of checks.
--
-- Run: make -f i2c.mk test
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

package tb_i2c_pkg is
	-- contents of the I2C slaves, different on each bus
	function rom_byte(bus_no : integer; i : integer) return std_logic_vector;
end package;
package body tb_i2c_pkg is
	function rom_byte(bus_no : integer; i : integer) return std_logic_vector is
	begin
		return std_logic_vector(to_unsigned((i * 37 + 19 + bus_no * 64) mod 256, 8));
	end function;
end package body;

---------------------------------------------------------------------------
-- I2C slave, like the EDID ROM of a monitor: write sets the offset, read
-- auto-increments. Address $50 on every bus, and also $54 + bus number.
---------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.tb_i2c_pkg.all;

entity i2c_rom is
	generic (BUS_NO : integer; STRETCH : time := 0 ns);
	port (scl, sda : inout std_logic);
end i2c_rom;

architecture sim of i2c_rom is
begin
	slave_p: process
		variable offset : integer := 0;
		variable b : std_logic_vector(7 downto 0);
		variable started, ended, ack : boolean;

		-- wait for the next SCL edge; ended = START or STOP seen while SCL high
		procedure clk_high is
		begin
			wait until to_x01(scl) = '1' and scl'event;
		end procedure;
		procedure clk_low is
			variable s : std_logic;
		begin
			s := to_x01(sda);
			loop
				wait on scl, sda;
				exit when to_x01(scl) = '0';
				if to_x01(sda) /= s then
					ended := true;
					started := to_x01(sda) = '0';
					if not started then exit; end if;
					s := to_x01(sda);
				end if;
			end loop;
		end procedure;
		procedure get_byte is
		begin
			for i in 7 downto 0 loop
				clk_high; b(i) := to_x01(sda); clk_low;
				exit when ended;
			end loop;
		end procedure;
		procedure send_ack is
		begin
			wait for 300 ns; sda <= '0'; clk_high; clk_low; wait for 300 ns; sda <= 'Z';
		end procedure;
		variable first : boolean;
	begin
		sda <= 'Z'; scl <= 'Z';
		started := false;
		loop
			ended := false;
			while not started loop
				wait on sda;
				started := to_x01(scl) = '1' and to_x01(sda) = '0';
				if started then wait until to_x01(scl) = '0'; end if;
			end loop;
			started := false;
			get_byte;
			next when ended;
			next when b(7 downto 1) /= "1010000" and b(7 downto 1) /= std_logic_vector(to_unsigned(16#54# + BUS_NO, 7));	-- not for us: no ACK
			if STRETCH > 0 ns then		-- clock stretching
				scl <= '0'; sda <= '0'; wait for STRETCH; scl <= 'Z';
			end if;
			send_ack;
			if b(0) = '1' then
				loop
					b := rom_byte(BUS_NO, offset);
					offset := (offset + 1) mod 256;
					for i in 7 downto 0 loop
						if b(i) = '0' then sda <= '0'; else sda <= 'Z'; end if;
						clk_high; clk_low; wait for 300 ns;
					end loop;
					sda <= 'Z';
					clk_high; ack := to_x01(sda) = '0'; clk_low; wait for 300 ns;
					exit when not ack;
				end loop;
			else
				first := true;
				loop
					get_byte;
					exit when ended;
					if first then offset := to_integer(unsigned(b)); end if;
					first := false;
					send_ack;
				end loop;
			end if;
		end loop;
	end process;
end sim;

---------------------------------------------------------------------------
-- pull-up resistor with a rise time: when the line is released, it stays low
-- (weak) for T_RISE
---------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity pullup is
	generic (T_RISE : time);
	port (line_io : inout std_logic);
end pullup;

architecture sim of pullup is
begin
	process
	begin
		line_io <= 'H';
		wait until line_io = '0';
		line_io <= 'L';
		loop
			wait until line_io = 'L';
			wait until line_io = '0' for T_RISE;
			exit when line_io = 'L';
		end loop;
	end process;
end sim;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.tb_i2c_pkg.all;

entity tb_i2c is
end tb_i2c;

architecture sim of tb_i2c is

	constant T_Q : time := 18.518 ns;

	signal q50m  : std_logic := '0';
	signal nres  : std_logic := '0';
	signal done  : boolean := false;

	signal A     : std_logic_vector(15 downto 0);
	signal D     : std_logic_vector(7 downto 0);
	signal vda, vpa : std_logic := '0';
	signal rwb   : std_logic;
	signal phi2, nirq, niosel, nmemsel, nbe_out, nbe_dout : std_logic;
	signal VD    : std_logic_vector(15 downto 0);
	signal nnmi, nabort : std_logic;
	signal i2c_sda, i2c_scl : std_logic_vector(3 downto 0);
	signal m_scl, m_sda : std_logic;	-- monitored bus (3)
	type cnt_t is array (0 to 3) of integer;
	signal scl_edges : cnt_t := (others => 0);

	signal D_s   : std_logic_vector(7 downto 0);	-- D 2 ns ago: the DUT releases D as soon as phi2 falls
	signal hpd   : std_logic := '0';
	signal ni2c_rst : std_logic;
	signal rst_pulses : integer := 0;	-- pulses on ni2c_rst after the system reset
	signal rst_len : time := 0 ns;		-- length of the last one
	signal errors : integer := 0;
	signal iosel_low : integer := 0;	-- number of /IOSEL low phases
	signal buffer_on : integer := 0;	-- number of CS/A buffer enables
	signal scl_period : time := 0 ns;	-- shortest SCL period
	signal starts, stops : integer := 0;

	function edid(i : integer) return std_logic_vector is
	begin
		return rom_byte(3, i);
	end function;

begin

	q50m <= not q50m after T_Q / 2 when not done;

	dut: entity work.ShellUltraHdmi
	port map (
		q50m => q50m, nres => nres, nirq => nirq, nnmi => nnmi, nabort => nabort,
		c8phi2 => open, c2phi2 => open, cphi2 => open, graphic => '0',
		A => A, D => D, vda => vda, vpa => vpa, rwb => rwb, rdy => '1',
		phi2 => phi2, vpb => '1', e => '0', mlb => '1',
		cpu_nbe => open, nbe_dout => nbe_dout, sync => open, be_in => '0',
		nmemsel => nmemsel, niosel => niosel, extio => '0', ioinh => '0', nbe_out => nbe_out,
		VA => open, FA => open, VD => VD,
		nvramsel => open, nvub => open, nvlb => open,
		nframsel => open, ramrwb => open, nframub => open, nframlb => open,
		pet_vsync => open,
		hdmi_ck_n => open, hdmi_ck_p => open, hdmi_d0_n => open, hdmi_d0_p => open,
		hdmi_d1_n => open, hdmi_d1_p => open, hdmi_d2_n => open, hdmi_d2_p => open,
		hdmi_hpd_src => hpd,
		spi_out => open, spi_clk => open, spi_in1 => '1', spi_in3 => '1',
		spi_nsel2 => open, spi_nsel3 => open, spi_nsel4 => open, spi_nsel5 => open,
		spi_flash => open, spi_fpga_boot => open,
		spi_naudio => open, spi_aclk => open, spi_amosi => open, nldac => open,
		i2c_sda => i2c_sda, i2c_scl => i2c_scl, ni2c_rst => ni2c_rst
	);
	nnmi <= 'H'; nabort <= 'H'; nirq <= 'H';
	bus_g: for i in 0 to 3 generate
		scl_r: entity work.pullup generic map (800 ns) port map (i2c_scl(i));
		sda_r: entity work.pullup generic map (800 ns) port map (i2c_sda(i));
		-- the slave on bus 1 stretches the clock
		slow_g: if i = 1 generate
			rom: entity work.i2c_rom generic map (i, 30 us) port map (i2c_scl(i), i2c_sda(i));
		end generate;
		fast_g: if i /= 1 generate
			rom: entity work.i2c_rom generic map (i) port map (i2c_scl(i), i2c_sda(i));
		end generate;
		edge_p: process(i2c_scl(i))
		begin
			if to_x01(i2c_scl(i)) = '0' and to_x01(i2c_scl(i)'last_value) = '1' then
				scl_edges(i) <= scl_edges(i) + 1;
			end if;
		end process;
		od_p: process(i2c_scl(i), i2c_sda(i))
		begin
			if now > 0 ns and (i2c_scl(i) = '1' or i2c_sda(i) = '1' or is_x(i2c_scl(i)) or is_x(i2c_sda(i))) then
				report "I2C line actively driven high or undefined" severity failure;
			end if;
		end process;
	end generate;
	m_scl <= to_x01(i2c_scl(3)); m_sda <= to_x01(i2c_sda(3));
	VD <= (others => 'L');
	ni2c_rst <= 'H';		-- pull-up resistor

	rst_mon_p: process
		variable t : time;
	begin
		wait until nres = '1';
		if ni2c_rst /= '0' then
			report "ni2c_rst not low during system reset" severity failure;
		end if;
		wait until ni2c_rst /= '0';
		loop
			wait until ni2c_rst = '0';
			t := now;
			wait until ni2c_rst = 'H';
			rst_len <= now - t;
			rst_pulses <= rst_pulses + 1;
		end loop;
	end process;
	D_s <= transport D after 2 ns;

	---------------------------------------------------------------------------
	-- CS/A bus activity
	---------------------------------------------------------------------------
	io_p: process(niosel)
	begin
		if falling_edge(niosel) then iosel_low <= iosel_low + 1; end if;
	end process;
	be_p: process(nbe_out)
	begin
		if falling_edge(nbe_out) then buffer_on <= buffer_on + 1; end if;
	end process;

	---------------------------------------------------------------------------
	-- monitor on bus 3 (HDMI): SCL period, START/STOP count
	---------------------------------------------------------------------------
	mon_p: process(m_scl, m_sda)
		variable last : time := 0 ns;
	begin
		if rising_edge(m_scl) then
			if last > 0 ns and (scl_period = 0 ns or now - last < scl_period) then
				scl_period <= now - last;
			end if;
			last := now;
		end if;
		if m_sda'event and m_scl = '1' and nres = '1' and not m_scl'event then
			if m_sda = '0' then starts <= starts + 1; else stops <= stops + 1; end if;
		end if;
	end process;

	---------------------------------------------------------------------------
	-- CPU: 65816 bus-cycle model. Cycles follow each other without a gap; every
	-- procedure starts and ends just after phi2 has fallen.
	---------------------------------------------------------------------------
	cpu_p: process

		variable v : std_logic_vector(7 downto 0);

		procedure cycle(addr : integer; wr : boolean; data : std_logic_vector(7 downto 0)) is
		begin
			wait for 10 ns;
			D <= x"00";			-- bank 0
			A <= std_logic_vector(to_unsigned(addr, 16)); vda <= '1';
			if wr then rwb <= '0'; else rwb <= '1'; end if;
			wait until rising_edge(phi2);
			wait for 3 ns;
			if wr then D <= data; else D <= (others => 'Z'); end if;
			wait until falling_edge(phi2);
			v := D_s;
			D <= (others => 'Z') after 5 ns;
			vda <= '0' after 8 ns;
			rwb <= '1' after 8 ns;
		end procedure;

		procedure idle(n : integer) is		-- opcode fetches etc. between the accesses
		begin
			for i in 1 to n loop
				wait for 12 ns;
				D <= (others => 'Z');
				wait until falling_edge(phi2);
			end loop;
		end procedure;

		procedure wr(addr : integer; data : std_logic_vector(7 downto 0)) is
		begin
			cycle(addr, true, data); idle(3);
		end procedure;

		procedure check(what : string; expect : std_logic_vector(7 downto 0)) is
		begin
			-- v is compared as is: 'Z' or a weak level is an error, too
			if v /= expect then
				report what & " = $" & to_hstring(v) & " (" & to_string(v) & "), expected $" & to_hstring(expect) severity error;
				errors <= errors + 1;
				wait for 0 ns;
			end if;
		end procedure;

		procedure rd(addr : integer; expect : std_logic_vector(7 downto 0)) is
		begin
			cycle(addr, false, x"00");
			check("$" & to_hstring(to_unsigned(addr, 16)), expect);
			idle(3);
		end procedure;

		procedure fail(what : string) is
		begin
			report what severity error;
			errors <= errors + 1;
			wait for 0 ns;
		end procedure;

		-- wait for SI by polling the control register, check status and interrupt line
		procedure si(status : std_logic_vector(7 downto 0)) is
		begin
			for i in 0 to 200000 loop
				cycle(16#E80F#, false, x"00");
				exit when v(3) = '1';
				if is_x(v) then fail("control register undefined: " & to_string(v)); exit; end if;
				idle(3);
			end loop;
			if v(3) /= '1' then fail("timeout waiting for SI"); end if;
			idle(3);
			if nirq /= '0' then fail("no interrupt with SI set"); end if;
			rd(16#E80C#, status);
		end procedure;

		procedure ind(reg : integer; data : std_logic_vector(7 downto 0)) is
		begin
			wr(16#E80C#, std_logic_vector(to_unsigned(reg, 8)));
			wr(16#E80E#, data);
		end procedure;

		procedure stop is
		begin
			wr(16#E80F#, x"50");
			wait for 40 us;
			wait until falling_edge(phi2);
			rd(16#E80C#, x"F8");
			if to_x01(nirq) /= '1' then fail("interrupt line still low"); end if;
		end procedure;

		-- send one byte, expect a status
		procedure send(b : std_logic_vector(7 downto 0); status : std_logic_vector(7 downto 0)) is
		begin
			wr(16#E80D#, b); wr(16#E80F#, x"40"); si(status);
		end procedure;

		procedure start(status : std_logic_vector(7 downto 0) := x"08") is
		begin
			wr(16#E80F#, x"60"); si(status);
		end procedure;

		-- write the control register of the I2C switch
		procedure switch(b : std_logic_vector(7 downto 0)) is
		begin
			start; send(x"E0", x"18"); send(b, x"28"); stop;
		end procedure;

		-- read the control register of the I2C switch
		procedure switch_check(b : std_logic_vector(7 downto 0)) is
		begin
			start; send(x"E1", x"40");
			wr(16#E80F#, x"40"); si(x"58"); rd(16#E80D#, b);
			stop;
		end procedure;

		-- read one byte at an offset from a device; compare with the ROM of bus b
		procedure rom_check(dev : integer; offset : integer; b : integer) is
		begin
			start; send(std_logic_vector(to_unsigned(dev * 2, 8)), x"18");
			send(std_logic_vector(to_unsigned(offset, 8)), x"28");
			start(x"10"); send(std_logic_vector(to_unsigned(dev * 2 + 1, 8)), x"40");
			wr(16#E80F#, x"40"); si(x"58"); rd(16#E80D#, rom_byte(b, offset));
			stop;
		end procedure;

		-- a device must not answer
		procedure no_dev(dev : integer) is
		begin
			start; send(std_logic_vector(to_unsigned(dev * 2, 8)), x"20"); stop;
		end procedure;

		variable e0 : cnt_t;
		variable io0, be0 : integer;
		constant LEN : integer := 8;
	begin
		i2c_sda <= (others => 'Z'); i2c_scl <= (others => 'Z');
		A <= (others => '0'); D <= (others => 'Z'); vda <= '0'; vpa <= '0'; rwb <= '1';
		wait for 2 us; nres <= '1';
		wait until falling_edge(phi2);
		idle(4);

		for speed in 0 to 3 loop
			report "speed mode " & integer'image(speed);
			-- register bank $e8: all of $e800-$e80f reads $e8 at full speed; the I2C
			-- registers must not be visible or writable
			wr(16#E800#, x"FF");
			wr(16#E803#, x"03");
			wr(16#E800#, x"E8");
			rd(16#E80C#, x"E8"); rd(16#E80F#, x"E8");
			wr(16#E80F#, x"60");
			wr(16#E800#, x"FF");

			-- neighbour: $e810 (PIA 1) still goes to the CS/A bus
			io0 := iosel_low; be0 := buffer_on;
			cycle(16#E810#, false, x"00"); idle(20);
			if iosel_low /= io0 + 1 then fail("/IOSEL not active for $e810"); end if;
			if buffer_on = be0 then fail("bus buffers not active for $e810"); end if;
			io0 := iosel_low; be0 := buffer_on;

			wr(16#E803#, std_logic_vector(to_unsigned(speed, 8)));

			-- reset values; the write in bank $e8 had no effect
			rd(16#E80C#, x"F8");
			rd(16#E80F#, x"00");
			if to_x01(nirq) /= '1' then fail("interrupt line low after reset"); end if;

			-- back-to-back cycles without idle cycles, as in 16 bit loads/stores
			cycle(16#E80C#, true, x"01"); cycle(16#E80D#, true, x"5A");
			cycle(16#E80E#, true, x"C6"); cycle(16#E80C#, true, x"04");
			cycle(16#E80E#, true, x"77"); cycle(16#E80D#, false, x"00");
			check("back-to-back data register", x"5A");
			cycle(16#E80E#, false, x"00"); check("back-to-back timeout register", x"77");
			cycle(16#E80C#, true, x"01"); cycle(16#E80E#, false, x"00");
			check("back-to-back own address register", x"C6");
			idle(3);
			ind(4, x"FF");

			switch(x"08");		-- connect bus 3
			switch_check(x"08");

			-- byte mode: set offset 5 + speed, repeated START, read two bytes
			wr(16#E80F#, x"60"); si(x"08");
			wr(16#E80D#, x"A0"); wr(16#E80F#, x"40"); si(x"18");
			wr(16#E80D#, std_logic_vector(to_unsigned(5 + speed, 8))); wr(16#E80F#, x"40"); si(x"28");
			wr(16#E80F#, x"60"); si(x"10");
			wr(16#E80D#, x"A1"); wr(16#E80F#, x"40"); si(x"40");
			wr(16#E80F#, x"C0"); si(x"50"); rd(16#E80D#, edid(5 + speed));
			wr(16#E80F#, x"40"); si(x"58"); rd(16#E80D#, edid(6 + speed));
			stop;

			-- buffered mode: offset 16, then read LEN bytes back-to-back
			wr(16#E80F#, x"61"); si(x"08");
			ind(0, x"02");
			cycle(16#E80D#, true, x"A0"); cycle(16#E80D#, true, x"10"); idle(3);
			wr(16#E80F#, x"41"); si(x"28");
			ind(0, std_logic_vector(to_unsigned(128 + LEN, 8)));
			wr(16#E80D#, x"A1");
			wr(16#E80F#, x"61"); si(x"10");
			wr(16#E80F#, x"41"); si(x"58");
			for i in 0 to LEN - 1 loop
				cycle(16#E80D#, false, x"00");
				check("buffer byte " & integer'image(i), edid(16 + i));
			end loop;
			idle(3);
			stop;

			-- no device at $51: address not acknowledged
			wr(16#E80F#, x"60"); si(x"08");
			wr(16#E80D#, x"A2"); wr(16#E80F#, x"40"); si(x"20");
			stop;

			if iosel_low /= io0 then fail("/IOSEL active during I2C register accesses"); end if;
			if buffer_on /= be0 then fail("bus buffers active during I2C register accesses"); end if;

			-- software reset for the next pass: does not change the switch
			ind(5, x"A5"); wr(16#E80E#, x"5A");
			idle(8);
			ind(4, x"FF");
			switch_check(x"08");
			switch(x"00");
			ind(5, x"A5"); wr(16#E80E#, x"5A");
			idle(8);
		end loop;

		if rst_pulses /= 0 then fail("unexpected pulse on ni2c_rst"); end if;
		-- HDMI hot plug detect in $e807 bit 4: writes do not change it, nor the other bits
		wr(16#E807#, x"00"); rd(16#E807#, x"00");
		wr(16#E807#, x"FF"); rd(16#E807#, x"EF");
		hpd <= '1'; idle(4);
		rd(16#E807#, x"FF");
		wr(16#E807#, x"08"); rd(16#E807#, x"18");
		hpd <= '0'; idle(4);
		rd(16#E807#, x"08");
		wr(16#E807#, x"00");
		wait for 2 us; wait until falling_edge(phi2);
		if rst_pulses /= 1 then fail("one write with bit 4 set, but pulses on ni2c_rst: " & integer'image(rst_pulses)); end if;
		if rst_len < 1 us or rst_len > 1.5 us then fail("ni2c_rst pulse " & time'image(rst_len)); end if;

		-- the I2C switch, at full speed
		report "I2C switch";
		ind(4, x"FF");
		e0 := scl_edges;
		switch_check(x"00");
		no_dev(16#50#);
		no_dev(16#71#);
		if scl_edges /= e0 then fail("activity on a bus with nothing connected"); end if;

		-- each bus alone; no activity on the others
		for b in 0 to 3 loop
			switch(std_logic_vector(to_unsigned(2**b, 8)));
			e0 := scl_edges;
			rom_check(16#50#, 33 + b, b);
			rom_check(16#54# + b, 77, b);
			no_dev(16#54# + (b + 1) mod 4);
			for i in 0 to 3 loop
				if (scl_edges(i) /= e0(i)) /= (i = b) then
					fail("bus " & integer'image(i) & ": wrong activity with bus " & integer'image(b) & " connected");
				end if;
			end loop;
		end loop;

		-- keyboard and CS/A bus at the same time
		switch(x"05");
		e0 := scl_edges;
		rom_check(16#54#, 9, 0);
		rom_check(16#56#, 9, 2);
		no_dev(16#55#);
		no_dev(16#57#);
		if scl_edges(1) /= e0(1) or scl_edges(3) /= e0(3) then fail("activity on busses 1/3"); end if;
		-- all four, including the clock stretching device
		switch(x"0F");
		for b in 0 to 3 loop rom_check(16#54# + b, 200, b); end loop;

		-- a new value takes effect with STOP, not with a repeated START; the last
		-- byte written counts; the unused upper bits can be read back
		switch(x"01");
		start; send(x"E0", x"18"); send(x"02", x"28"); send(x"F4", x"28");
		start(x"10"); send(x"AA", x"20");	-- $55 (bus 1): not there
		start(x"10"); send(x"AC", x"20");	-- $56 (bus 2): not yet connected
		start(x"10"); send(x"A8", x"18");	-- $54 (bus 0): still connected
		stop;
		rom_check(16#56#, 3, 2);
		no_dev(16#54#);
		switch_check(x"F4");

		-- a device holds SDA of a connected bus low: the switch cannot be reached
		-- by I2C, also not after a software reset of the master. Writing 1 to $e807
		-- bit 4 disconnects the bus
		i2c_sda(2) <= '0';
		wait for 5 us; wait until falling_edge(phi2);
		wr(16#E80F#, x"60");
		wait for 700 us; wait until falling_edge(phi2);
		cycle(16#E80F#, false, x"00"); idle(3);
		if v(3) = '1' then fail("START on a blocked bus"); end if;
		ind(5, x"A5"); wr(16#E80E#, x"5A"); idle(8);
		wr(16#E80F#, x"60");
		wait for 700 us; wait until falling_edge(phi2);
		cycle(16#E80F#, false, x"00"); idle(3);
		if v(3) = '1' then fail("software reset of the master changed the switch"); end if;
		ind(5, x"A5"); wr(16#E80E#, x"5A"); idle(8);
		wr(16#E807#, x"10");
		wait for 2 us; wait until falling_edge(phi2);
		ind(4, x"FF");
		switch_check(x"00");
		switch(x"01");
		rom_check(16#54#, 100, 0);
		i2c_sda(2) <= 'Z';

		-- $e807 bit 4 resets the switch, but not the master. The
		-- START waits for the blocked bus, and is sent as soon as this is gone.
		switch(x"05");
		i2c_sda(2) <= '0';
		wait for 5 us; wait until falling_edge(phi2);
		wr(16#E80F#, x"60");
		wait for 100 us; wait until falling_edge(phi2);
		cycle(16#E80F#, false, x"00"); idle(3);
		if v /= x"60" then fail("START on a blocked bus"); end if;
		wr(16#E807#, x"00");		-- no reset
		wait for 100 us; wait until falling_edge(phi2);
		rd(16#E80F#, x"60");
		wr(16#E807#, x"10");
		si(x"08");
		send(x"E1", x"40");		-- control register is 0
		wr(16#E80F#, x"40"); si(x"58"); rd(16#E80D#, x"00");
		stop;
		if rst_pulses /= 3 then fail("no pulse on ni2c_rst"); end if;
		i2c_sda(2) <= 'Z';
		switch(x"04");
		rom_check(16#56#, 40, 2);

		-- system reset (/RES) in the middle of a transfer: disconnects all busses,
		-- releases the lines, and activates the reset pin
		switch(x"05");
		start;
		if to_x01(i2c_scl(0)) /= '0' or to_x01(i2c_scl(2)) /= '0' then fail("SCL not held low after START"); end if;
		nres <= '0';
		wait for 2 us;
		if to_x01(i2c_scl) /= "1111" or to_x01(i2c_sda) /= "1111" then fail("I2C lines not released in system reset"); end if;
		if ni2c_rst /= '0' then fail("ni2c_rst not low in system reset"); end if;
		wait for 20 us;
		if ni2c_rst /= '0' then fail("ni2c_rst not low for the whole system reset"); end if;
		nres <= '1';
		wait for 3 us;
		if ni2c_rst /= 'H' then fail("ni2c_rst not released after system reset"); end if;
		wait until falling_edge(phi2);
		idle(4);
		wr(16#E800#, x"FF"); wr(16#E803#, x"03");
		rd(16#E80F#, x"00");
		e0 := scl_edges;
		switch_check(x"00");
		if scl_edges /= e0 then fail("a bus is still connected after system reset"); end if;

		report "TB done: errors " & integer'image(errors) & ", shortest SCL period " & time'image(scl_period) &
			", START " & integer'image(starts) & ", STOP " & integer'image(stops);
		if scl_period < 10 us or scl_period > 13 us then
			fail("SCL period outside 10-13 us (standard mode, 100 kHz max.)");
		end if;
		if errors = 0 then
			report "I2C TEST PASSED";
		else
			report "I2C TEST FAILED" severity error;
		end if;
		done <= true;
		wait;
	end process;

end sim;
