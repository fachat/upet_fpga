----------------------------------------------------------------------------------
-- Company: 
-- Engineer: 
-- 
-- Create Date:    01:38:52 06/21/2020 
-- Design Name: 
-- Module Name:    Top - Behavioral 
-- Project Name: 
-- Target Devices: 
-- Tool versions: 
-- Description: 
--
-- Dependencies: 
--
-- Revision: 
-- Revision 0.01 - File Created
-- Additional Comments: 
--
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.STD_LOGIC_unsigned.ALL;
use ieee.numeric_std.all;

-- Uncomment the following library declaration if using
-- arithmetic functions with Signed or Unsigned values
--use IEEE.NUMERIC_STD.ALL;

-- Uncomment the following library declaration if instantiating
-- any Xilinx primitives in this code.
--library UNISIM;
--use UNISIM.VComponents.all;

-- Micro-PET 3.0A/3.0B with the original 70 MHz oscillator: same as ShellMPet30b.vhd,
-- but the 54 MHz system clock is made from the 70 MHz by PLLs, see Clock70to54.vhd

entity ShellUPet is
	Generic (
		NUM_SPRITES:  integer := 8;
		HAS_GDP:      std_logic := '1';
		-- audio output stage (DAC chip, options), see AUDIO_DAC in Top.vhd
		AUDIO_DAC:    integer := 0;
		AUDIO_DROOP:  integer := 0;
		AUDIO_SOFT:   integer := 0;
		AUDIO_INTERP: integer := 0;
		USERPORT_VIA: integer := 0;
		-- board identification, see "Hardware detection" in README.md. Set by the
		-- ISE project ("Generics, Parameters"), the defaults are only a fallback
		HWID_L:       std_logic_vector(7 downto 0) := x"01";
		HWID_H:       std_logic_vector(7 downto 0) := x"af";
		HW_VERSION:   std_logic_vector(7 downto 0) := x"30";
		BOARD_REV:    std_logic_vector(7 downto 0) := x"42";
		BOARD_OPT:    std_logic_vector(7 downto 0) := x"50";	-- P = PLL
		-- set by the .tcl build scripts (BCD), 0 = not known
		BUILD_DATE:   std_logic_vector(31 downto 0) := x"00000000";
		BUILD_TIME:   std_logic_vector(15 downto 0) := x"0000"
	);
    Port ( 
	-- clock
	   q70m : in std_logic;	-- 70 MHz oscillator
	   nres : in std_logic;
	   nirq : out std_logic;
	
	   -- CS/A out bus timing
	   c8phi2	: out std_logic;
	   c2phi2	: out std_logic;
	   cphi2	: out std_logic;

	-- config
	   graphic: in std_logic;	-- from I/O, select charset
	   
	-- CPU interface
	   A : inout  STD_LOGIC_VECTOR (15 downto 0);
           D : inout  STD_LOGIC_VECTOR (7 downto 0);
           vda : in  STD_LOGIC;
           vpa : in  STD_LOGIC;
	   rwb : inout std_logic;
	   rdy : in std_logic;
           phi2 : out  STD_LOGIC;	-- with pull-up to go to 5V
	   vpb : in std_logic;
	   e : in std_logic;
	   mlb: in std_logic;
	   --mx : in std_logic;
	   cpu_nbe: out std_logic;

	-- bus
	-- ROM, I/O (on CPU bus)	   
	   nbe_dout : out std_logic;

	-- Ulti-PET / Ultra-CPU specific
	-- sync : out std_logic;
	-- be_in: in std_logic;
	-- nmemsel: out std_logic;
	-- niosel: out std_logic;
	-- extio: in std_logic;
	-- ioinh: in std_logic;
	-- nbe_out : out std_logic;
	  
	-- UPet specific
	   nsel1: out std_logic;
	   nsel2: out std_logic;
	   nsel4: out std_logic;
		
	-- V/RAM interface
	   VA : out std_logic_vector (18 downto 0);	-- 512k
	   FA : out std_logic_vector (19 downto 15);	-- 512k, mappable in 32k blocks
	   VD : inout std_logic_vector (7 downto 0);
	   
	   nvramsel : out STD_LOGIC;
	   nframsel : out STD_LOGIC;
	   ramrwb : out std_logic;
	   
	   vsync : out  STD_LOGIC;
	   hsync : out  STD_LOGIC;
	   pet_vsync: out std_logic;

	   pxl_out: out std_logic_vector(5 downto 0);
	   
	-- SPI
	   spi_out : out std_logic;
	   spi_clk : out std_logic;
	   -- MISO
	   spi_in1  : in std_logic;
	   spi_in3  : in std_logic;
	   -- selects
	   spi_sela : out std_logic;
	   spi_selb : out std_logic;
	   spi_selc : out std_logic;
			   
	-- Audio / DAC output
	   spi_naudio : out std_logic;
	   spi_aclk : out std_logic;
	   spi_amosi : out std_logic;
	   nldac : out std_logic
	 );
end ShellUPet;

architecture Behavioral of ShellUPet is

	signal sync: std_logic;
	signal be_in: std_logic;

	signal nmemsel: std_logic;
	signal niosel: std_logic;
	signal extio: std_logic;
	signal ioinh: std_logic;
	signal nbe_out: std_logic;
	signal ngraphic: std_logic;

	signal clk54: std_logic;	-- system clock
	signal nres_pll: std_logic;	-- reset, until the system clock is stable
	attribute keep: string;
	attribute keep of clk54: signal is "true";	-- used in the UCF

	component Clock70to54 is
		port (
			clk70    : in  std_logic;
			nres     : in  std_logic;
			clk54    : out std_logic;
			nres_out : out std_logic
		);
	end component;
	
	component Top is
		Generic (
			NUM_SPRITES:  integer := 8;
			HAS_GDP:      std_logic := '1';
			AUDIO_DAC:    integer := 0;
			AUDIO_DROOP:  integer := 0;
			AUDIO_SOFT:   integer := 0;
			AUDIO_INTERP: integer := 0;
			USERPORT_VIA: integer := 0;
			HWID_L:       std_logic_vector(7 downto 0);
			HWID_H:       std_logic_vector(7 downto 0);
			HW_VERSION:   std_logic_vector(7 downto 0);
			BOARD_REV:    std_logic_vector(7 downto 0);
			BOARD_OPT:    std_logic_vector(7 downto 0);
			BUILD_DATE:   std_logic_vector(31 downto 0);
			BUILD_TIME:   std_logic_vector(15 downto 0)
		);
    	Port ( 
	-- clock
	   q50m : in std_logic;
	   nres : in std_logic;
	   nirq : out std_logic;
	
	   -- CS/A out bus timing
	   c8phi2	: out std_logic;
	   c2phi2	: out std_logic;
	   cphi2	: out std_logic;

	-- config
	   graphic: in std_logic;	-- from I/O, select charset
	   
	-- CPU interface
	   A : inout  STD_LOGIC_VECTOR (15 downto 0);
           D : inout  STD_LOGIC_VECTOR (7 downto 0);
           vda : in  STD_LOGIC;
           vpa : in  STD_LOGIC;
	   rwb : inout std_logic;
	   rdy : in std_logic;
           phi2 : out  STD_LOGIC;	-- with pull-up to go to 5V
	   vpb : in std_logic;
	   e : in std_logic;
	   mlb: in std_logic;
	   --mx : in std_logic;
	   cpu_nbe: out std_logic;

	-- bus
	-- ROM, I/O (on CPU bus)	   
	   nbe_dout : out std_logic;

	-- Ulti-PET / Ultra-CPU specific
	   sync : out std_logic;
	   be_in: in std_logic;
	   nmemsel: out std_logic;
	   niosel: out std_logic;
	   extio: in std_logic;
	   ioinh: in std_logic;
	   nbe_out : out std_logic;
	  
	-- V/RAM interface
	   VA : out std_logic_vector (18 downto 0);	-- 512k
	   FA : out std_logic_vector (19 downto 15);	-- 512k, mappable in 32k blocks
	   VD : inout std_logic_vector (7 downto 0);
	   
	   nvramsel : out STD_LOGIC;
	   nframsel : out STD_LOGIC;
	   ramrwb : out std_logic;
	   
	   vsync : out  STD_LOGIC;
 	   hsync : out  STD_LOGIC;
	   pet_vsync: out std_logic;

	   pxl_out: out std_logic_vector(5 downto 0);
	   
	-- SPI
	   spi_out : out std_logic;
	   spi_clk : out std_logic;
	   -- MISO
	   spi_in1  : in std_logic;
	   spi_in3  : in std_logic;
	   -- selects
	   spi_sela : out std_logic;
	   spi_selb : out std_logic;
	   spi_selc : out std_logic;
			   
	-- Audio / DAC output
	   spi_naudio : out std_logic;
	   spi_aclk : out std_logic;
	   spi_amosi : out std_logic;
	   nldac : out std_logic
				
	 );
	end component;
	   
begin

	clock_c: Clock70to54
	port map (
		clk70    => q70m,
		nres     => nres,
		clk54    => clk54,
		nres_out => nres_pll
	);

	-- compensate for the missing inverter on the UPET board
	ngraphic <= not(graphic);

	be_in <= '0';
	extio <= '0';
	ioinh <= '0';

	-- I/O decode
	-- note: only decode 8 bytes for PIAs, as ROM code may probe UARTs in upper half of address window
	nsel1 <= '0' when niosel = '0' and A(7 downto 3) = "00010" else '1';
	nsel2 <= '0' when niosel = '0' and A(7 downto 3) = "00100" else '1';
	nsel4 <= '0' when niosel = '0' and A(7 downto 4) = "0100" else '1';
	
top_c: Top
	generic map (
		NUM_SPRITES  => NUM_SPRITES,
		HAS_GDP      => HAS_GDP,
		AUDIO_DAC    => AUDIO_DAC,
		AUDIO_DROOP  => AUDIO_DROOP,
		AUDIO_SOFT   => AUDIO_SOFT,
		AUDIO_INTERP => AUDIO_INTERP,
		USERPORT_VIA => USERPORT_VIA,
		HWID_L       => HWID_L,
		HWID_H       => HWID_H,
		HW_VERSION   => HW_VERSION,
		BOARD_REV    => BOARD_REV,
		BOARD_OPT    => BOARD_OPT,
		BUILD_DATE   => BUILD_DATE,
		BUILD_TIME   => BUILD_TIME
	)
	port map (
	-- clock
	clk54,
	nres_pll,
	nirq,
	
	-- CS/A out bus timing
	c8phi2,
	c2phi2,
	cphi2,

	-- config
	ngraphic,
	   
	-- CPU interface
	A,
        D,
        vda,
        vpa,
	rwb,
	rdy,
        phi2,
	vpb,
	e,
	mlb,
	--mx ,
	cpu_nbe,

	-- bus
	-- ROM, I/O (on CPU bus)	   
	nbe_dout,

	-- Ulti-PET / Ultra-CPU specific
	sync,
	be_in,
	nmemsel,
	niosel,
	extio,
	ioinh,
	nbe_out,
	  
	-- V/RAM interface
	VA,
	FA,
	VD,
	   
	nvramsel,
	nframsel,
	ramrwb,
	   
	vsync,
	hsync,
	pet_vsync,

	pxl_out,
	   
	-- SPI
	spi_out,
	spi_clk,
	-- MISO
	spi_in1,
	spi_in3,
	-- selects
	spi_sela,
	spi_selb,
	spi_selc,
			   
	-- Audio / DAC output
	spi_naudio,
	spi_aclk,
	spi_amosi,
	nldac
	);

end Behavioral;
