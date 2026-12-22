----------------------------------------------------------------------------------
-- tb_hdmi: testbench for HdmiConverter (with either HdmiPhy version).
--
-- * drives a 54 MHz clk54 and, for HdmiPhy_generic, aligned 27/135 MHz clocks
--   (all from one 270 MHz base clock); with HdmiPhy_s6 the UNISIM PLL model
--   makes 27/135 MHz itself
-- * a small video source in the 54 MHz domain (40 x 6 pixel frames, pixel
--   changes on every second falling clk54 edge, like Top's colour mixer)
--   writes each pixel to src.txt
-- * a receiver samples the eight pins in the middle of each bit, finds the
--   word boundaries from the TMDS clock channel, and writes the three
--   10-bit words per pixel to dec.txt; it also checks that every _n pin is
--   the inverse of its _p pin
-- * at the end the bypass input is tested (static pin levels)
-- check_hdmi.py compares dec.txt with an independent model of the encoder.
-- Run with hdmi.mk (see README.md).
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use std.textio.all;

entity tb_hdmi is
	generic (
		GEN_CLOCKS : boolean := true;	-- true for HdmiPhy_generic
		FRAMES     : integer := 4;
		OUT_DIR    : string  := "out/"	-- src.txt and dec.txt go here
	);
end tb_hdmi;

architecture sim of tb_hdmi is

	constant T_BASE : time := 3703.7037 ps / 1;	-- 270 MHz base
	constant H_TOT : integer := 40;
	constant H_ACT : integer := 32;
	constant V_TOT : integer := 6;
	constant V_ACT : integer := 4;

	signal base    : std_logic := '0';
	signal clk54   : std_logic := '0';
	signal clk_pix : std_logic := '0';
	signal clk_ser : std_logic := '0';
	signal reset_n : std_logic := '0';
	signal done    : boolean := false;

	signal de, hs, vs : std_logic := '0';
	signal r, g, b : std_logic_vector(7 downto 0) := (others => '0');
	signal bypass  : std_logic := '0';
	signal bypv    : std_logic_vector(7 downto 0) := (others => '0');
	signal pins    : std_logic_vector(7 downto 0);
	signal rx_words : integer := 0;
	signal rx_bad_n : integer := 0;

	function hex(v : std_logic_vector) return string is
	begin
		return to_hstring(v);
	end function;

begin

	-- 270 MHz base; clk_ser = /2, clk54 = /5, clk_pix = /10, all rising at t=0
	base <= not base after T_BASE / 2 when not done;
	clkgen_p: process
		variable n : integer := 0;
	begin
		wait until rising_edge(base);
		loop
			-- n counts base periods 0..9; edges of the divided clocks at
			-- rising base edges (clk54 = /5 has a falling edge at n mod 5 = 2.5,
			-- approximated by the base falling edge after n mod 5 = 2)
			clk_ser <= '1';
			if n mod 5 = 0 then clk54 <= '1'; end if;
			if n mod 10 = 0 then clk_pix <= '1'; end if;
			if n mod 10 = 5 then clk_pix <= '0'; end if;
			wait until falling_edge(base);
			clk_ser <= '0';
			if n mod 5 = 2 then clk54 <= '0'; end if;
			wait until rising_edge(base);
			n := (n + 1) mod 10;
			exit when done;
		end loop;
		wait;
	end process;

	dut: entity work.HdmiConverter port map (
		clk54      => clk54,
		reset_n    => reset_n,
		de         => de,
		hsync      => hs,
		vsync      => vs,
		r          => r,
		g          => g,
		b          => b,
		h_out      => open,
		v_out      => open,
		bypass     => bypass,
		bypass_val => bypv,
		clk_pix_in => clk_pix,
		clk_ser_in => clk_ser,
		tmds_clk_p => pins(0),
		tmds_clk_n => pins(1),
		tmds_d0_p  => pins(2),
		tmds_d0_n  => pins(3),
		tmds_d1_p  => pins(4),
		tmds_d1_n  => pins(5),
		tmds_d2_p  => pins(6),
		tmds_d2_n  => pins(7)
	);

	-- video source, 54 MHz domain
	src_p: process
		file f : text open write_mode is OUT_DIR & "src.txt";
		variable l : line;
		variable lfsr : unsigned(23 downto 0) := x"ACE135";
		variable rv, gv, bv : std_logic_vector(7 downto 0);
		variable dev, hsv, vsv : std_logic;
	begin
		reset_n <= '0';
		wait for 1 us;
		reset_n <= '1';
		if not GEN_CLOCKS then
			wait for 20 us;	-- PLL model lock time
		else
			wait for 1 us;
		end if;
		for frm in 0 to FRAMES - 1 loop
			for yy in 0 to V_TOT - 1 loop
				for xx in 0 to H_TOT - 1 loop
					wait until falling_edge(clk54);
					wait until falling_edge(clk54);
					dev := '0';
					if xx < H_ACT and yy < V_ACT then dev := '1'; end if;
					-- pixel data: a few fixed patterns, then pseudo-random
					if xx < 4 then
						rv := x"00"; gv := x"ff"; bv := x"10";
					elsif xx < 8 then
						rv := x"ff"; gv := x"00"; bv := x"ef";
					else
						for k in 0 to 7 loop
							lfsr := lfsr(22 downto 0) & (lfsr(23) xor lfsr(22) xor lfsr(21) xor lfsr(16));
						end loop;
						rv := std_logic_vector(lfsr(7 downto 0));
						gv := std_logic_vector(lfsr(15 downto 8));
						bv := std_logic_vector(lfsr(23 downto 16));
					end if;
					hsv := '0'; vsv := '0';
					if xx >= 34 and xx < 37 then hsv := '1'; end if;
					if yy = 5 then vsv := '1'; end if;
					de <= dev; hs <= hsv; vs <= vsv;
					r <= rv; g <= gv; b <= bv;
					write(l, std_logic'image(dev)(2) & " " & std_logic'image(hsv)(2) & " " &
						std_logic'image(vsv)(2) & " " & integer'image(to_integer(unsigned(rv))) & " " &
						integer'image(to_integer(unsigned(gv))) & " " & integer'image(to_integer(unsigned(bv))));
					writeline(f, l);
				end loop;
			end loop;
		end loop;
		wait for 2 us;
		-- bypass test
		bypv <= "10110010";
		bypass <= '1';
		wait for 1 us;
		assert pins = "10110010"
			report "bypass: pins = " & hex(pins) & ", expected B2" severity error;
		bypv <= "01001101";
		wait for 1 us;
		assert pins = "01001101"
			report "bypass: pins = " & hex(pins) & ", expected 4D" severity error;
		report "TB done: words received " & integer'image(rx_words) &
			", n-pin errors " & integer'image(rx_bad_n);
		done <= true;
		wait;
	end process;

	-- receiver: sample in the middle of each bit (quarter clk_ser period after
	-- each clk_ser edge)
	rx_p: process
		file fd : text open write_mode is OUT_DIR & "dec.txt";
		variable l : line;
		alias ser is <<signal .tb_hdmi.dut.clk_ser : std_logic>>;
		alias rst_ser is <<signal .tb_hdmi.dut.rst_ser : std_logic>>;
		type hist_t is array (0 to 3) of std_logic_vector(9 downto 0);
		variable h : hist_t := (others => (others => '0'));
		variable n : integer := 0;
		variable since : integer := 0;
	begin
		loop
			wait until ser'event or done;
			exit when done;
			wait for T_BASE / 4;
			if rst_ser = '0' and bypass = '0' then
				for ch in 0 to 3 loop
					-- shift in: h(ch)(9) is the newest bit
					h(ch) := pins(2*ch) & h(ch)(9 downto 1);
					if pins(2*ch+1) /= not pins(2*ch) then
						rx_bad_n <= rx_bad_n + 1;
						if rx_bad_n < 4 then
							report "n-pin mismatch on channel " & integer'image(ch) & ": p=" &
								std_logic'image(pins(2*ch)) & " n=" & std_logic'image(pins(2*ch+1));
						end if;
					end if;
				end loop;
				since := since + 1;
				-- word complete when the clock channel shows its pattern:
				-- bits 0..4 (oldest) = 0, bits 5..9 = 1
				if h(0) = "1111100000" and since >= 10 then
					write(l, integer'image(to_integer(unsigned(h(1)))) & " " &
						integer'image(to_integer(unsigned(h(2)))) & " " &
						integer'image(to_integer(unsigned(h(3)))));
					writeline(fd, l);
					rx_words <= rx_words + 1;
					since := 0;
				end if;
			end if;
		end loop;
		wait;
	end process;

end sim;
