----------------------------------------------------------------------------------
-- HdmiPhy, Spartan-6 version: PLL, global clock buffers, ODDR2 outputs.
--
-- PLL_BASE from the 54 MHz system clock:
--   VCO      540 MHz  (CLKFBOUT_MULT = 10)
--   CLKOUT0  135 MHz  serial clock (DDR: 270 Mbit/s per pin)
--   CLKOUT1   27 MHz  pixel clock
--   CLKFBOUT  54 MHz, fed back through a BUFG, so the PLL compensates the
--            BUFG delay and clk_pix/clk_ser are phase-aligned with clk54.
--            ISE can then time the 54 -> 27 -> 135 MHz paths as ordinary
--            related-clock paths (TS_qclk derives the PLL outputs).
-- One ODDR2 per pin (DDR_ALIGNMENT = "C0": both bits sampled on the rising
-- edge, d_rise output while clk_ser is high, d_fall while it is low). Each
-- pin has its own ODDR2, so the p and n pins of a pair need not be a
-- differential pair of the FPGA and stay ordinary LVCMOS33 outputs.
--
-- Use either this file or HdmiPhy_generic.vhd in a project, not both.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

library UNISIM;
use UNISIM.VComponents.all;

entity HdmiPhy is
	port (
		clk54      : in  std_logic;
		rst        : in  std_logic;
		clk_pix_in : in  std_logic;	-- unused here
		clk_ser_in : in  std_logic;	-- unused here
		clk_pix    : out std_logic;
		clk_ser    : out std_logic;
		locked     : out std_logic;
		d_rise     : in  std_logic_vector(7 downto 0);
		d_fall     : in  std_logic_vector(7 downto 0);
		pins       : out std_logic_vector(7 downto 0)
	);
end HdmiPhy;

architecture spartan6 of HdmiPhy is
	signal fb_raw, fb_buf   : std_logic;
	signal ser_raw, pix_raw : std_logic;
	signal ser_buf, ser_buf_n : std_logic;
	signal pix_buf          : std_logic;
begin

	pll_inst : PLL_BASE
	generic map (
		BANDWIDTH          => "OPTIMIZED",
		CLK_FEEDBACK       => "CLKFBOUT",
		COMPENSATION       => "SYSTEM_SYNCHRONOUS",
		CLKIN_PERIOD       => 18.518,	-- 54 MHz, same as TS_qclk
		DIVCLK_DIVIDE      => 1,
		CLKFBOUT_MULT      => 10,	-- VCO 540 MHz
		CLKFBOUT_PHASE     => 0.0,
		CLKOUT0_DIVIDE     => 4,	-- 135 MHz
		CLKOUT0_PHASE      => 0.0,
		CLKOUT0_DUTY_CYCLE => 0.5,
		CLKOUT1_DIVIDE     => 20,	-- 27 MHz
		CLKOUT1_PHASE      => 0.0,
		CLKOUT1_DUTY_CYCLE => 0.5,
		REF_JITTER         => 0.010
	)
	port map (
		CLKIN    => clk54,
		CLKFBIN  => fb_buf,
		RST      => rst,
		CLKFBOUT => fb_raw,
		CLKOUT0  => ser_raw,
		CLKOUT1  => pix_raw,
		CLKOUT2  => open,
		CLKOUT3  => open,
		CLKOUT4  => open,
		CLKOUT5  => open,
		LOCKED   => locked
	);

	bufg_fb  : BUFG port map (I => fb_raw,  O => fb_buf);
	bufg_ser : BUFG port map (I => ser_raw, O => ser_buf);
	bufg_pix : BUFG port map (I => pix_raw, O => pix_buf);

	clk_ser <= ser_buf;
	clk_pix <= pix_buf;

	ser_buf_n <= not ser_buf;	-- uses the ODDR2 clock inverter

	gen_ddr: for i in 0 to 7 generate
		oddr_i : ODDR2
		generic map (
			DDR_ALIGNMENT => "C0",
			INIT          => '0',
			SRTYPE        => "ASYNC"	-- required in DDR mode with DDR_ALIGNMENT C0 (R, S unused)
		)
		port map (
			Q  => pins(i),
			C0 => ser_buf,
			C1 => ser_buf_n,
			CE => '1',
			D0 => d_rise(i),
			D1 => d_fall(i),
			R  => '0',
			S  => '0'
		);
	end generate;

end spartan6;
