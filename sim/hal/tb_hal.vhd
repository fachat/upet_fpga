----------------------------------------------------------------------------------
-- Testbench for HalPcg (HAL PCG-6500 emulation)
--
-- A CPU model writes to the VIA registers as the PCG-6500 demo program does
-- (nine writes to $e84f per byte, see HalPcg.vhd), a slot arbiter model gives
-- the video RAM slots with some slots taken by others, and a video RAM model
-- takes the writes. Checks:
--   - each byte lands at block + $1000 + code * 16 + line, and inverted at
--     code + $80, for several characters and all lines
--   - exactly two writes per byte, each write one slot long
--   - nothing is written while the card is off (en = 0)
--   - DDRA: pins that are inputs are high (switching to DDRA = $00 writes one
--     byte, as on the real card; bytes sent then do not arrive)
--   - the latches keep their values: a byte with the same high nibble can
--     skip the high nibble writes
--
-- Run: sim/hal/run_isim.sh
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity tb_hal is
	-- true: port A through a via6522 (the shadow VIA of USERPORT_VIA = 1)
	generic (TB_EXT: boolean := false);
end tb_hal;

architecture sim of tb_hal is

	constant QPER: time := 18518 ps;	-- 54 MHz
	constant BASE: std_logic_vector(18 downto 13) := "000001";

	signal qclk: std_logic := '0';
	signal qcnt: unsigned(7 downto 0) := (others => '0');
	signal phi2: std_logic := '0';
	signal reset: std_logic := '1';
	signal done: boolean := false;

	signal en: std_logic := '0';
	signal via_wr: std_logic := '0';
	signal regsel: std_logic_vector(3 downto 0) := (others => '0');
	signal din: std_logic_vector(7 downto 0) := (others => '0');
	signal pa_o, pa_t: std_logic_vector(7 downto 0);
	signal pa_pins: std_logic_vector(7 downto 0) := (others => '1');

	signal slot_ce: std_logic;
	signal grant: std_logic;
	signal req, wr: std_logic;
	signal addr: std_logic_vector(19 downto 0);
	signal data: std_logic_vector(7 downto 0);
	signal busy: std_logic := '0';	-- the slot is taken by someone else
	signal lfsr: unsigned(15 downto 0) := x"ace1";

	type mem_t is array(0 to 8191) of integer;
	signal nwrites: integer := 0;
	shared variable mem: mem_t := (others => -1);
	shared variable errors: integer := 0;

	procedure fail(msg: string) is
	begin
		report "ERROR: " & msg severity error;
		errors := errors + 1;
	end procedure;

	function pattern(x, y: integer) return integer is
	begin
		return ((x * 8 + y) * 37 + 11) mod 256;
	end function;

begin

	qclk <= not qclk after QPER / 2 when not done;

	-- phi2: 54 / 18 = 3 MHz CPU, slot_ce every 4 qclk
	clk_p: process(qclk)
	begin
		if rising_edge(qclk) then
			if (qcnt = 17) then qcnt <= (others => '0'); else qcnt <= qcnt + 1; end if;
			if (qcnt = 0) then phi2 <= '1'; elsif (qcnt = 9) then phi2 <= '0'; end if;
			lfsr <= lfsr(14 downto 0) & (lfsr(15) xor lfsr(13) xor lfsr(12) xor lfsr(10));
		end if;
	end process;
	slot_ce <= '1' when qcnt(1 downto 0) = "10" else '0';

	-- arbiter: about half of the slots are taken by others
	busy <= lfsr(3) and lfsr(7);
	grant <= req and not(busy);

	dut: entity work.HalPcg
	generic map (BASE => BASE, EXT_PA => TB_EXT)
	port map (phi2, en, via_wr, regsel, din, pa_pins, qclk, slot_ce, grant, req, wr, addr, data, reset);

	ext_g: if TB_EXT generate
		via_c: entity work.via6522
		port map (
			phi2 => phi2, reset => reset, addr => regsel, wen => via_wr, ren => '0',
			data_in => din, data_out => open,
			port_a_o => pa_o, port_a_t => pa_t, port_a_i => pa_pins,
			port_b_o => open, port_b_t => open, port_b_i => (others => '1'),
			ca1_i => '1', ca2_o => open, ca2_i => '1', ca2_t => open,
			cb1_o => open, cb1_i => '1', cb1_t => open,
			cb2_o => open, cb2_i => '1', cb2_t => open, irq => open);
		pa_pins <= pa_o or not(pa_t);
	end generate;

	-- video RAM model: takes the write of the slot that ends at slot_ce
	ram_p: process(qclk)
		variable a: integer;
	begin
		if falling_edge(qclk) and slot_ce = '1' then
			if (wr = '1') then
				if (addr(19 downto 13) /= '0' & BASE) then
					fail("write outside the block: " & integer'image(to_integer(unsigned(addr))));
				else
					a := to_integer(unsigned(addr(12 downto 0)));
					mem(a) := to_integer(unsigned(data));
				end if;
				nwrites <= nwrites + 1;
			end if;
		end if;
	end process;

	-- wr is only set in slots the arbiter gave
	chk_p: process(qclk)
		variable granted: boolean := false;
	begin
		if falling_edge(qclk) and slot_ce = '1' then
			if (wr = '1' and not granted) then
				fail("write in a slot that was not given");
			end if;
			granted := grant = '1';
		end if;
	end process;

	stim: process

		-- CPU write at phi2 falling
		procedure via(reg: integer; val: integer) is
		begin
			wait until rising_edge(phi2);
			regsel <= std_logic_vector(to_unsigned(reg, 4));
			din <= std_logic_vector(to_unsigned(val, 8));
			via_wr <= '1';
			wait until falling_edge(phi2);
			wait for 1 ns;
			via_wr <= '0';
		end procedure;

		-- one byte as the demo program sends it ($174D), to ORA at $e84f
		procedure send(x, y, b: integer) is
			variable h, l: integer;
		begin
			h := b / 16;
			l := b mod 16;
			via(15, 16#c0# + h);
			via(15, h);
			via(15, 16#80# + l);
			via(15, l);
			via(15, 16#40# + x / 4);
			via(15, x / 4);
			via(15, (x mod 4) * 8);
			via(15, 16#20# + (x mod 4) * 8 + y);
			via(15, 0);
		end procedure;

		-- wait until all writes are done
		procedure settle is
		begin
			for i in 1 to 40 loop wait until rising_edge(phi2); end loop;
			if (req = '1') then
				wait until req = '0';
			end if;
			wait until rising_edge(phi2);
		end procedure;

		procedure expect(x, y, b: integer; what: string) is
			variable a: integer;
		begin
			a := 16#1000# + (16#40# + x) * 16 + y;
			if (mem(a) /= b) then
				fail(what & ": char " & integer'image(x) & " line " & integer'image(y) & " is "
					& integer'image(mem(a)) & ", expected " & integer'image(b));
			end if;
			a := a + 16#800#;	-- code + $80
			if (mem(a) /= 255 - b) then
				fail(what & ": reverse char " & integer'image(x) & " line " & integer'image(y) & " is "
					& integer'image(mem(a)) & ", expected " & integer'image(255 - b));
			end if;
		end procedure;

		type xs_t is array(0 to 5) of integer;
		constant XS: xs_t := (0, 1, 5, 22, 42, 63);
		variable n0: integer;
	begin
		wait for 200 ns;
		reset <= '0';

		-- card off: nothing is written
		via(3, 16#ff#);
		send(3, 2, 16#5a#);
		settle;
		if (nwrites /= 0) then fail("card off: " & integer'image(nwrites) & " writes"); end if;

		-- card on: six characters, all lines
		en <= '1';
		for i in xs_t'range loop
			for y in 0 to 7 loop
				send(XS(i), y, pattern(XS(i), y));
			end loop;
		end loop;
		settle;
		if (nwrites /= 6 * 8 * 2) then
			fail("expected " & integer'image(6 * 8 * 2) & " writes, got " & integer'image(nwrites));
		end if;
		for i in xs_t'range loop
			for y in 0 to 7 loop
				expect(XS(i), y, pattern(XS(i), y), "sent");
			end loop;
		end loop;
		-- other characters untouched
		if (mem(16#1000# + (16#40# + 2) * 16) /= -1 or mem(16#1000# + 16#40# * 16 + 8) /= -1) then
			fail("other bytes written");
		end if;
		report "HAL: 6 characters x 8 lines, normal and reverse, ok";

		-- the latches keep their values: $5x after $5y needs no high nibble
		send(7, 0, 16#53#);
		via(15, 16#80# + 16#c#); via(15, 16#c#);	-- low nibble only
		via(15, 16#40# + 1); via(15, 1);
		via(15, 3 * 8); via(15, 16#20# + 3 * 8 + 1); via(15, 0);
		settle;
		expect(7, 1, 16#5c#, "latched high nibble");

		-- DDRA = $00: all pins go high. As on the real card, PA7/PA6 = 11
		-- latches $f as the high nibble, and PA5 goes high: one byte is written,
		-- $f & the low nibble ($c) at address a_hi (1) & PA4-0 (11111), i.e.
		-- char 7 line 7. Writes to ORA then change nothing
		n0 := nwrites;
		via(3, 16#00#);
		send(9, 0, 16#12#);
		settle;
		if (nwrites /= n0 + 2) then
			fail("DDRA = 0: " & integer'image(nwrites - n0) & " writes, expected 2");
		end if;
		expect(7, 7, 16#fc#, "DDRA = 0");
		-- back to outputs; the card has $f as the high nibble now
		via(3, 16#ff#);
		via(15, 16#80# + 2); via(15, 2);
		via(15, 16#40# + 2); via(15, 2);
		via(15, 1 * 8); via(15, 16#20# + 1 * 8 + 4); via(15, 0);
		settle;
		expect(9, 4, 16#f2#, "after DDRA = 0");

		-- $e841 (ORA with handshake) works as well
		via(1, 16#c0# + 6); via(1, 6);
		via(1, 16#80# + 9); via(1, 9);
		via(1, 16#40# + 4); via(1, 4);
		via(1, 0); via(1, 16#20# + 7); via(1, 0);
		settle;
		expect(16, 7, 16#69#, "ORA at $e841");

		report "tb_hal: done, " & integer'image(errors) & " errors, "
			& integer'image(nwrites) & " writes" severity note;
		if errors = 0 then
			report "TEST PASSED" severity note;
		else
			report "TEST FAILED" severity note;
		end if;
		done <= true;
		wait;
	end process;

end sim;
