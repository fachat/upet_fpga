----------------------------------------------------------------------------------
-- HdmiPhy, generic version (no vendor primitives).
--
-- For simulation (GHDL) and for FPGAs other than Spartan-6. The 27 MHz pixel
-- clock and the 135 MHz serial clock come from the ports clk_pix_in and
-- clk_ser_in; they must be phase-aligned to clk54 (e.g. from a PLL whose
-- feedback is compensated). The DDR output is modelled behaviourally: d_rise
-- is driven while clk_ser is high, d_fall while it is low, both sampled on
-- the rising edge (same as ODDR2 with DDR_ALIGNMENT = "C0").
--
-- On a real FPGA, replace the DDR process by that vendor's DDR output
-- register; the behavioural mux is fine for simulation only.
--
-- Use either this file or HdmiPhy_s6.vhd in a project, not both.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

entity HdmiPhy is
	port (
		clk54      : in  std_logic;
		rst        : in  std_logic;
		clk_pix_in : in  std_logic;
		clk_ser_in : in  std_logic;
		clk_pix    : out std_logic;
		clk_ser    : out std_logic;
		locked     : out std_logic;
		d_rise     : in  std_logic_vector(7 downto 0);
		d_fall     : in  std_logic_vector(7 downto 0);
		pins       : out std_logic_vector(7 downto 0)
	);
end HdmiPhy;

architecture generic_ddr of HdmiPhy is
	signal r0, r1 : std_logic_vector(7 downto 0) := (others => '0');
begin
	clk_pix <= clk_pix_in;
	clk_ser <= clk_ser_in;
	locked  <= not rst;

	ddr_p: process(clk_ser_in)
	begin
		if rising_edge(clk_ser_in) then
			r0 <= d_rise;
			r1 <= d_fall;
		end if;
	end process;

	pins <= r0 when clk_ser_in = '1' else r1;
end generic_ddr;
