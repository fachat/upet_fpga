----------------------------------------------------------------------------------
-- Testbench for the PET beeper path of USERPORT_VIA = 1: a via6522 (as the
-- shadow VIA in Top.vhd) on a 1 MHz phi2, its CB2 into AudioBeep, with the
-- 48 kHz strobe of the mixer (from a phase accumulator, as in the mixer).
--
-- To keep the run short, qclk is QDIV MHz (default 12, so 12 qclk per phi2
-- and PERIOD = 250) instead of 54 MHz (PERIOD = 1125); QDIV = 54 runs the
-- real ratio, about 5 times slower. The windows are cut to what the DC
-- blocker (time constant 256 samples, 5.3 ms) needs.
--
-- 1. The usual PET sound: ACR = $10 (shift out free running at the rate of
--    timer 2), T2 low = 123, SR = $0F. CB2 is then a square wave of
--    1 MHz / (8 * (123 + 2)) = 1000 Hz. Checked: frequency (zero crossings
--    over 50 ms) and amplitude (about +-16384).
-- 2. Sound off (ACR = 0, CB2 stays at its last level): the output goes to 0.
-- 3. CB2 manual output high (PCR = $e0), then low (PCR = $c0): a single
--    step, which also goes back to 0 (DC blocker).
-- 4. 250 Hz and 4 kHz (T2 = 498, 29): frequencies.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity tb_beep is
	generic (QDIV: integer := 12);	-- qclk per phi2 (qclk MHz); QDIV * 1000 / 48 must be whole
end tb_beep;

architecture sim of tb_beep is

	constant QPER: time := 1 us / QDIV;
	constant PERIOD: integer := QDIV * 1000 / 48;	-- qclk per 48 kHz sample

	signal qclk: std_logic := '0';
	signal reset: std_logic := '1';
	signal phi2: std_logic := '0';
	signal pcnt: integer range 0 to QDIV - 1 := 0;
	signal tick: std_logic := '0';
	signal phase: integer := 0;

	signal addr: std_logic_vector(3 downto 0) := x"0";
	signal wen: std_logic := '0';
	signal din: std_logic_vector(7 downto 0) := x"00";
	signal cb2_o, cb2_t, cb2: std_logic;
	signal cb1_o, cb1_t, cb1: std_logic;
	signal beep: std_logic_vector(15 downto 0);

	signal errors: integer := 0;

begin

	qclk <= not(qclk) after QPER / 2;

	-- bus phi2: QDIV qclk per cycle, high for the second half
	clk_p: process(qclk)
	begin
		if (falling_edge(qclk)) then
			if (pcnt = QDIV - 1) then pcnt <= 0; else pcnt <= pcnt + 1; end if;
			if (pcnt = QDIV / 2 - 1) then phi2 <= '1'; elsif (pcnt = QDIV - 1) then phi2 <= '0'; end if;
			-- 48 kHz strobe as the mixer's phase accumulator
			if (phase + 48 >= QDIV * 1000) then
				phase <= phase + 48 - QDIV * 1000;
				tick <= '1';
			else
				phase <= phase + 48;
				tick <= '0';
			end if;
		end if;
	end process;

	via_c: entity work.via6522
	port map (
		phi2 => phi2, reset => reset, addr => addr, wen => wen, ren => '0',
		data_in => din, data_out => open,
		port_a_o => open, port_a_t => open, port_a_i => (others => '1'),
		port_b_o => open, port_b_t => open, port_b_i => (others => '1'),
		ca1_i => '1', ca2_o => open, ca2_i => '1', ca2_t => open,
		cb1_o => cb1_o, cb1_i => cb1, cb1_t => cb1_t,
		cb2_o => cb2_o, cb2_i => cb2, cb2_t => cb2_t, irq => open);

	cb1 <= cb1_o or not(cb1_t);
	cb2 <= cb2_o or not(cb2_t);

	dut: entity work.AudioBeep
	generic map (PERIOD => PERIOD, AMPL => 16384)
	port map (qclk => qclk, cb2 => cb2, tick => tick, beep => beep, reset => reset);

	test_p: process

		procedure fail(msg: string) is
		begin
			report "ERROR: " & msg severity error;
			errors <= errors + 1;
			wait for 0 ns;
		end procedure;

		procedure via(reg: integer; val: integer) is
		begin
			wait until rising_edge(phi2);
			addr <= std_logic_vector(to_unsigned(reg, 4));
			din <= std_logic_vector(to_unsigned(val, 8));
			wen <= '1';
			wait until falling_edge(phi2);
			wait for 1 ns;
			wen <= '0';
		end procedure;

		procedure wait_ms(t: integer) is
		begin
			wait for t * 1 ms;
		end procedure;

		-- over t milliseconds: zero crossings (- to +), min and max
		procedure measure(t: integer; ncross: out integer; vmin, vmax: out integer) is
			variable n, lo, hi, v, last: integer;
		begin
			n := 0; lo := 0; hi := 0; last := 0;
			for i in 1 to t * 48 loop
				wait until falling_edge(qclk) and tick = '1';
				wait until falling_edge(qclk);	-- AudioBeep updates within 3 qclk
				wait until falling_edge(qclk);
				wait until falling_edge(qclk);
				wait until falling_edge(qclk);
				v := to_integer(signed(beep));
				if (last < 0 and v >= 0) then n := n + 1; end if;
				if (v < lo) then lo := v; end if;
				if (v > hi) then hi := v; end if;
				last := v;
			end loop;
			ncross := n; vmin := lo; vmax := hi;
		end procedure;

		procedure tone(t2: integer; hz: integer) is
			variable n, lo, hi, expect: integer;
		begin
			via(8, t2 mod 256);		-- T2 low latch: shift rate
			via(11, 16#10#);		-- ACR: shift out free running, T2 rate
			via(10, 16#0f#);		-- SR: 4 bits high, 4 low
			wait_ms(20);			-- DC blocker settles (about 4 time constants)
			measure(50, n, lo, hi);
			expect := hz / 20;
			report "tone T2=" & integer'image(t2) & ": " & integer'image(n * 20)
				& " Hz, " & integer'image(lo) & " .. " & integer'image(hi) severity note;
			if (n < expect - 1 or n > expect + 1) then
				fail("tone frequency, expected " & integer'image(hz) & " Hz");
			end if;
			if (hz <= 1000 and (hi < 14000 or hi > 19000 or lo > -14000 or lo < -19000)) then
				fail("tone amplitude");
			end if;
			if (hz > 1000 and (hi < 12000 or hi > 19000 or lo > -12000 or lo < -19000)) then
				fail("tone amplitude");
			end if;
		end procedure;

		procedure quiet(what: string) is
			variable n, lo, hi: integer;
		begin
			wait_ms(60);			-- a full step (32768) decays below 1
			measure(5, n, lo, hi);
			if (lo < -2 or hi > 2) then
				fail(what & ": not quiet, " & integer'image(lo) & " .. " & integer'image(hi));
			end if;
		end procedure;

		variable n, lo, hi: integer;
	begin
		wait for 2 us;
		wait until falling_edge(qclk);
		reset <= '0';

		-- idle after reset: CB2 is an input (high), output 0
		quiet("after reset");

		-- 1. 1 kHz
		tone(123, 1000);

		-- 2. sound off: ACR = 0, CB2 keeps its level
		via(11, 0);
		quiet("sound off");

		-- 3. manual CB2 high, then low: one step each, back to 0
		via(12, 16#e0#);
		measure(2, n, lo, hi);
		if (hi < 15000) then fail("CB2 high step: " & integer'image(hi)); end if;
		quiet("CB2 high");
		via(12, 16#c0#);
		measure(2, n, lo, hi);
		if (lo > -15000) then fail("CB2 low step: " & integer'image(lo)); end if;
		quiet("CB2 low");
		via(12, 0);
		quiet("CB2 input");

		-- 4. other tones (T2 low is 8 bits: 250 Hz needs a slower pattern
		-- than $0f, so use $33, 2 high 2 low: 1 MHz / (4 * 250) - 2 = 998 is
		-- too large too; 500 Hz with $0f is T2 = 248)
		tone(248, 500);
		tone(29, 4000);
		via(11, 0);
		quiet("end");

		report "tb_beep: done, " & integer'image(errors) & " errors" severity note;
		if (errors = 0) then
			report "TEST PASSED" severity note;
		else
			report "TEST FAILED" severity note;
		end if;
		wait;
	end process;

end sim;
