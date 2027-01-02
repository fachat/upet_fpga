----------------------------------------------------------------------------------
-- Clock70to54: makes the 54 MHz system clock from a 70 MHz oscillator (Spartan-6)
--
-- For Micro-PET 3.0A/3.0B boards with the original 70 MHz oscillator.
--
-- 54/70 = 27/35. A single PLL cannot do this exactly: with 27 as multiplier its
-- VCO would run at 1890 MHz (the -2 speed grade allows 400 to 1000 MHz). So there
-- are two PLLs in a row, with an exact result:
--
--   PLL 1:  70 MHz * 12 = 840 MHz (VCO), / 14 = 60 MHz
--   PLL 2:  60 MHz *  9 = 540 MHz (VCO), / 10 = 54 MHz
--
-- This uses both PLLs of the XC6SLX9. There is no fixed phase between clk70 and
-- clk54. This does not matter, as nothing else uses the 70 MHz clock.
--
-- While nres is low or a PLL is not locked, nres_out is low and clk54 is not valid.
-- The reset button thus also restarts the PLLs.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

library UNISIM;
use UNISIM.VComponents.all;

entity Clock70to54 is
	port (
		clk70    : in  std_logic;	-- from the pad
		nres     : in  std_logic;	-- board reset
		clk54    : out std_logic;	-- on a global clock net
		nres_out : out std_logic	-- board reset, extended until clk54 is stable
	);
end Clock70to54;

architecture spartan6 of Clock70to54 is
	signal clk70_i          : std_logic;
	signal clk60_raw, clk60 : std_logic;
	signal clk54_raw        : std_logic;
	signal fb1, fb2         : std_logic;
	signal rst1, rst2       : std_logic;
	signal locked1, locked2 : std_logic;
begin

	ibufg_70 : IBUFG port map (I => clk70, O => clk70_i);

	rst1 <= not(nres);

	pll_70_60 : PLL_BASE
	generic map (
		BANDWIDTH          => "OPTIMIZED",
		CLK_FEEDBACK       => "CLKFBOUT",
		COMPENSATION       => "INTERNAL",
		CLKIN_PERIOD       => 14.286,
		DIVCLK_DIVIDE      => 1,
		CLKFBOUT_MULT      => 12,	-- VCO 840 MHz
		CLKOUT0_DIVIDE     => 14,	-- 60 MHz
		REF_JITTER         => 0.010
	)
	port map (
		CLKIN    => clk70_i,
		CLKFBIN  => fb1,
		RST      => rst1,
		CLKFBOUT => fb1,
		CLKOUT0  => clk60_raw,
		CLKOUT1  => open,
		CLKOUT2  => open,
		CLKOUT3  => open,
		CLKOUT4  => open,
		CLKOUT5  => open,
		LOCKED   => locked1
	);

	bufg_60 : BUFG port map (I => clk60_raw, O => clk60);

	-- the second PLL may only start when its input clock is stable
	rst2 <= not(nres and locked1);

	pll_60_54 : PLL_BASE
	generic map (
		BANDWIDTH          => "OPTIMIZED",
		CLK_FEEDBACK       => "CLKFBOUT",
		COMPENSATION       => "INTERNAL",
		CLKIN_PERIOD       => 16.667,
		DIVCLK_DIVIDE      => 1,
		CLKFBOUT_MULT      => 9,	-- VCO 540 MHz
		CLKOUT0_DIVIDE     => 10,	-- 54 MHz
		REF_JITTER         => 0.010
	)
	port map (
		CLKIN    => clk60,
		CLKFBIN  => fb2,
		RST      => rst2,
		CLKFBOUT => fb2,
		CLKOUT0  => clk54_raw,
		CLKOUT1  => open,
		CLKOUT2  => open,
		CLKOUT3  => open,
		CLKOUT4  => open,
		CLKOUT5  => open,
		LOCKED   => locked2
	);

	bufg_54 : BUFG port map (I => clk54_raw, O => clk54);

	nres_out <= nres and locked1 and locked2;

end spartan6;
