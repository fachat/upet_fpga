----------------------------------------------------------------------------------
-- TmdsEncoder: one TMDS (DVI 1.0 / HDMI) channel encoder, 8b -> 10b.
--
-- Pure VHDL (ieee.numeric_std only), no vendor primitives, so it can be
-- simulated with GHDL and synthesised for any FPGA.
--
-- One pixel per clock (ce = '1') or per enabled clock. The output word q is
-- registered: q appears one enabled clock after its inputs.
-- Bit order: q(0) is the first bit on the wire.
--
-- de = '1': video data d, transition-minimised and DC-balanced (running
--           disparity kept in cnt, as in the DVI 1.0 spec, section 3.3.3)
-- de = '0': control period, c1/c0 select one of the four control tokens;
--           the running disparity is reset to 0.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity TmdsEncoder is
	port (
		clk	: in std_logic;
		ce		: in std_logic;
		rst	: in std_logic;		-- synchronous
		de		: in std_logic;
		c0		: in std_logic;
		c1		: in std_logic;
		d		: in std_logic_vector(7 downto 0);
		q		: out std_logic_vector(9 downto 0)
	);
end TmdsEncoder;

architecture Behavioral of TmdsEncoder is

	-- running disparity (number of 1s minus number of 0s sent so far);
	-- stays within -16..16 by construction
	signal cnt : integer range -32 to 31 := 0;

	function ones8(v : std_logic_vector(7 downto 0)) return integer is
		variable n : integer range 0 to 8 := 0;
	begin
		for i in 0 to 7 loop
			if v(i) = '1' then n := n + 1; end if;
		end loop;
		return n;
	end function;

begin

	enc_p: process(clk)
		variable qm  : std_logic_vector(8 downto 0);
		variable n1d : integer range 0 to 8;
		variable n1q : integer range 0 to 8;
		variable n0q : integer range 0 to 8;
		variable qo  : std_logic_vector(9 downto 0);
	begin
		if rising_edge(clk) then
			if rst = '1' then
				cnt <= 0;
				q <= "1101010100";
			elsif ce = '1' then
				if de = '0' then
					-- control tokens, q(9 downto 0)
					if c1 = '0' and c0 = '0' then
						q <= "1101010100";
					elsif c1 = '0' then
						q <= "0010101011";
					elsif c0 = '0' then
						q <= "0101010100";
					else
						q <= "1010101011";
					end if;
					cnt <= 0;
				else
					-- stage 1: transition minimisation
					n1d := ones8(d);
					qm(0) := d(0);
					if n1d > 4 or (n1d = 4 and d(0) = '0') then
						for i in 1 to 7 loop
							qm(i) := qm(i-1) xnor d(i);
						end loop;
						qm(8) := '0';
					else
						for i in 1 to 7 loop
							qm(i) := qm(i-1) xor d(i);
						end loop;
						qm(8) := '1';
					end if;

					-- stage 2: DC balance
					n1q := ones8(qm(7 downto 0));
					n0q := 8 - n1q;
					if cnt = 0 or n1q = n0q then
						qo(9) := not qm(8);
						qo(8) := qm(8);
						if qm(8) = '1' then
							qo(7 downto 0) := qm(7 downto 0);
							cnt <= cnt + (n1q - n0q);
						else
							qo(7 downto 0) := not qm(7 downto 0);
							cnt <= cnt + (n0q - n1q);
						end if;
					elsif (cnt > 0 and n1q > n0q) or (cnt < 0 and n0q > n1q) then
						qo(9) := '1';
						qo(8) := qm(8);
						qo(7 downto 0) := not qm(7 downto 0);
						if qm(8) = '1' then
							cnt <= cnt + 2 + (n0q - n1q);
						else
							cnt <= cnt + (n0q - n1q);
						end if;
					else
						qo(9) := '0';
						qo(8) := qm(8);
						qo(7 downto 0) := qm(7 downto 0);
						if qm(8) = '0' then
							cnt <= cnt - 2 + (n1q - n0q);
						else
							cnt <= cnt + (n1q - n0q);
						end if;
					end if;
					q <= qo;
				end if;
			end if;
		end if;
	end process;

end Behavioral;
