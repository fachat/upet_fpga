-- Testbench for SPI.vhd: CPU accesses at full speed (phi2 = memclk),
-- a mode 0 SPI slave on device 5, fast and slow clock, two access styles:
--  W: write a byte to the data register, poll the busy bit, read the peek register
--  T: read the data register (returns the last byte and starts the next one),
--     after polling the busy bit (as the boot code reads the EEPROM)
-- Random idle cycles between the accesses move them against clk1m.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity tb_spi is
end tb_spi;

architecture sim of tb_spi is
	signal qclk: std_logic := '0';
	signal memclk: std_logic := '0';
	signal clk1m: std_logic := '0';
	signal phi2: std_logic;
	signal reset: std_logic := '1';

	signal din, dout: std_logic_vector(7 downto 0) := (others => '0');
	signal rs: std_logic_vector(1 downto 0) := "00";
	signal rwb: std_logic := '1';
	signal cs: std_logic := '0';

	signal serin, serout, serclk: std_logic;
	signal sersel: std_logic_vector(2 downto 0);

	signal done: boolean := false;

	-- slave state
	signal slave_rx: std_logic_vector(7 downto 0);
	signal miso: std_logic := '1';
	type bytes_t is array(0 to 255) of std_logic_vector(7 downto 0);
	signal mosi_log: bytes_t;
	signal mosi_cnt: integer := 0;

	function f(k: integer) return std_logic_vector is
	begin
		return std_logic_vector(to_unsigned((k * 37 + 90) mod 256, 8));
	end function;
begin
	dut: entity work.SPI port map (
		phi2 => phi2, DIN => din, DOUT => dout, RS => rs, RWB => rwb, CS => cs,
		serin => serin, serout => serout, serclk => serclk, sersel => sersel,
		spiclk => memclk, spislowclk => clk1m, ipl => '0', reset => reset);

	-- 54 MHz qclk, memclk = qclk/4, clk1m high for 4 of 54 qclk (as in ClockVGA13M)
	qclk <= not qclk after 9.259 ns when not done else qclk;
	clk_p: process(qclk)
		variable cnt: integer := 0;
		variable mc: integer := 0;
	begin
		if rising_edge(qclk) then
			cnt := (cnt + 1) mod 54;
			if cnt >= 48 and cnt <= 51 then clk1m <= '1'; else clk1m <= '0'; end if;
			mc := (mc + 1) mod 4;
			if mc < 2 then memclk <= '1'; else memclk <= '0'; end if;
		end if;
	end process;
	phi2 <= memclk;

	serin <= miso when sersel = "101" else '1';

	-- mode 0 slave: sample MOSI on rising SCK, shift MISO out after falling SCK.
	-- It sends f(0), f(1), ... for each byte since it was selected.
	slave_p: process
		variable k, bit_n: integer;
		variable tx, rx: std_logic_vector(7 downto 0);
	begin
		wait until sersel = "101";
		k := 0; bit_n := 0;
		tx := f(0); miso <= tx(7);
		loop
			wait until serclk'event or sersel /= "101";
			exit when sersel /= "101";
			if serclk = '1' then
				rx := rx(6 downto 0) & serout;
				bit_n := bit_n + 1;
				if bit_n = 8 then
					mosi_log(mosi_cnt mod 256) <= rx;
					mosi_cnt <= mosi_cnt + 1;
				end if;
			else
				if bit_n = 8 then
					bit_n := 0; k := k + 1; tx := f(k);
				else
					tx := tx(6 downto 0) & '0';
				end if;
				miso <= tx(7);
			end if;
		end loop;
		miso <= '1';
	end process;

	cpu_p: process
		variable lfsr: unsigned(15 downto 0) := x"ace1";
		variable v: std_logic_vector(7 downto 0);
		variable errors: integer := 0;
		variable tot_err: integer := 0;

		procedure cycle is
		begin
			wait until falling_edge(phi2);
		end procedure;

		procedure idle(n: integer) is
		begin
			cs <= '0'; rwb <= '1';
			for i in 1 to n loop cycle; end loop;
		end procedure;

		procedure rnd_idle(maxn: integer) is
			variable b: std_logic;
		begin
			b := lfsr(15) xor lfsr(13) xor lfsr(12) xor lfsr(10);
			lfsr := lfsr(14 downto 0) & b;
			idle(to_integer(lfsr(4 downto 0)) mod maxn);
		end procedure;

		procedure wr(r: std_logic_vector(1 downto 0); d: std_logic_vector(7 downto 0)) is
		begin
			rs <= r; din <= d; rwb <= '0'; cs <= '1';
			cycle;
			cs <= '0'; rwb <= '1';
		end procedure;

		procedure rd(r: std_logic_vector(1 downto 0); d: out std_logic_vector(7 downto 0)) is
		begin
			rs <= r; rwb <= '1'; cs <= '1';
			cycle;
			d := dout;
			cs <= '0';
		end procedure;

		procedure waitbusy is
			variable s: std_logic_vector(7 downto 0);
		begin
			loop
				rd("00", s);
				exit when s(7) = '0';
				idle(1);	-- bit/bmi
			end loop;
		end procedure;

		procedure run(slow: boolean; style: character; nbytes: integer) is
			variable selv: std_logic_vector(7 downto 0);
			variable got: std_logic_vector(7 downto 0);
			variable mosi_start: integer;
		begin
			errors := 0;
			if slow then selv := x"0d"; else selv := x"05"; end if;
			wr("00", x"07"); idle(2);
			mosi_start := mosi_cnt;
			wr("00", selv); idle(1);
			if style = 'W' then
				for k in 0 to nbytes - 1 loop
					wr("01", std_logic_vector(to_unsigned(k * 3 + 1, 8)));
					idle(1);
					waitbusy;
					rd("10", got);
					if got /= f(k) then errors := errors + 1; end if;
					rnd_idle(24);
				end loop;
			else
				-- command byte, then triggered reads
				wr("01", x"03");
				idle(1);
				for k in 0 to nbytes - 1 loop
					waitbusy;
					rd("01", got);	-- returns byte k, starts byte k+1
					if got /= f(k) then errors := errors + 1; end if;
					rnd_idle(24);
				end loop;
				waitbusy;
			end if;
			idle(3);
			wr("00", x"07"); idle(4);
			if style = 'W' then
				for k in 0 to nbytes - 1 loop
					if mosi_log((mosi_start + k) mod 256) /= std_logic_vector(to_unsigned(k * 3 + 1, 8)) then
						errors := errors + 1;
					end if;
				end loop;
			end if;
			if style = 'T' then
				-- byte 0 is the command, the others are read-triggered: MOSI must stay high
				for k in 1 to nbytes loop
					if mosi_log((mosi_start + k) mod 256) /= x"ff" then
						errors := errors + 1;
					end if;
				end loop;
			end if;
			report "slow=" & boolean'image(slow) & " style=" & style &
				" bytes=" & integer'image(nbytes) & " errors=" & integer'image(errors);
			tot_err := tot_err + errors;
		end procedure;
	begin
		reset <= '1';
		idle(5);
		reset <= '0';
		idle(5);
		for rep in 1 to 4 loop
			run(false, 'W', 100);
			run(false, 'T', 100);
			run(true, 'W', 100);
			run(true, 'T', 100);
		end loop;
		report "TOTAL errors=" & integer'image(tot_err);
		done <= true;
		assert tot_err = 0 report "SPI test FAILED" severity failure;
		report "SPI test PASSED";
		wait;
	end process;
end sim;
