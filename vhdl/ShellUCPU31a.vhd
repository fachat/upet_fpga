----------------------------------------------------------------------------------
-- ShellUCPU31a: outermost module for the Ultra-CPU 3.1a
--
-- Same as ShellUCPU30a.vhd, except for the CS/A bus. The 3.1a board has
-- bidirectional transceivers for all address, data and control signals of the
-- bus, and extra pins for their directions.
--
-- The board gets off the bus when a bus board pulls /BBE low, and another bus
-- master can then access the fast RAM and the video RAM as set in register bank
-- $fb. The I/O devices in the FPGA cannot be accessed from the bus yet.
--
-- The entity name is the same as for the other HDMI boards; the project files
-- contain only one of the shells.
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

entity ShellUltraHdmi is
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
		HWID_L:       std_logic_vector(7 downto 0) := x"12";
		HWID_H:       std_logic_vector(7 downto 0) := x"af";
		HW_VERSION:   std_logic_vector(7 downto 0) := x"31";
		BOARD_REV:    std_logic_vector(7 downto 0) := x"41";
		BOARD_OPT:    std_logic_vector(7 downto 0) := x"00";
		-- set by the .tcl build scripts (BCD), 0 = not known
		BUILD_DATE:   std_logic_vector(31 downto 0) := x"00000000";
		BUILD_TIME:   std_logic_vector(15 downto 0) := x"0000"
	);
    Port ( 
	-- clock
	   q50m : in std_logic;
	   nres : in std_logic;
	   nirq : out std_logic;
	   nnmi : inout std_logic;
	   nabort : inout std_logic;
	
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
	   rdy : in std_logic;		-- RDY of the CS/A bus (via IC14, IC18), not of the CPU
	   -- RDY of the CPU. Must be an input: the CPU pulls it low itself during WAI.
	   -- The FPGA stops the CPU with phi2 high instead. The pull-up (UCF) keeps it high
	   cpu_rdy : in std_logic := '1';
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
	   nmemsel: inout std_logic;
	   niosel: inout std_logic;
	   extio: in std_logic;
	   ioinh: in std_logic;
	   nbe_out : out std_logic;

	-- CS/A bus transceivers (new on 3.1a). Directions: 1 = CPU board to bus
	   ba_dir : out std_logic;	-- IC17, IC20, IC21: address; IC22: control signals
	   db_dir : out std_logic;	-- IC16: data
	   nbe_sel : out std_logic;	-- /OE of IC22: R/-W, /IOSEL, /MEMSEL, SYNC
	   crwb : inout std_logic;	-- R/-W of the CS/A bus
	   rdyout : out std_logic;	-- 0 = pull RDY of the CS/A bus low
	  
	-- V/RAM interface
	   VA : out std_logic_vector (18 downto 0);	-- 512k
	   FA : inout std_logic_vector (19 downto 12);	-- 512k, mappable in 32k blocks
	   VD : inout std_logic_vector (15 downto 0);
	   
	   nvramsel : out STD_LOGIC;
	   nvub: out std_logic;
	   nvlb: out std_logic;
	   
	   nframsel : out STD_LOGIC;
	   ramrwb : out std_logic;
	   nframub : out std_logic;
	   nframlb : out std_logic;
	   
	   pet_vsync: out std_logic;

		hdmi_ck_n: out std_logic;
		hdmi_ck_p: out std_logic;
		hdmi_d0_n: out std_logic;
		hdmi_d0_p: out std_logic;
		hdmi_d1_n: out std_logic;
		hdmi_d1_p: out std_logic;
		hdmi_d2_n: out std_logic;
		hdmi_d2_p: out std_logic;
		hdmi_hpd_src: in std_logic;
		
		-- experimental USB
		usb_dn: inout std_logic;
		usb_dp: inout std_logic;
		
		-- SPI
	   spi_out : out std_logic;
	   spi_clk : out std_logic;
	   -- MISO
	   spi_in1  : in std_logic;
	   spi_in3  : in std_logic;
	   -- selects
	   --spi_sela : out std_logic;
	   --spi_selb : out std_logic;
	   --spi_selc : out std_logic;
	   spi_nsel2 : out std_logic;
	   spi_nsel3 : out std_logic;
	   spi_nsel4 : out std_logic;
	   spi_nsel5 : out std_logic;
   	   spi_flash : out std_logic;
	   spi_fpga_boot: out std_logic;
	   
	-- Audio / DAC output
	   spi_naudio : out std_logic;
	   spi_aclk : out std_logic;
	   spi_amosi : out std_logic;
	   nldac : out std_logic;
	   
	-- I2C busses, open drain; numbers as in the control register of the
	-- built-in I2C switch: 0 = keyboard/internal, 1 = UEXT, 2 = CS/A bus,
	-- 3 = HDMI DDC (via the HDMI re-driver U3)
	   i2c_sda : inout std_logic_vector(3 downto 0);
	   i2c_scl : inout std_logic_vector(3 downto 0);
	-- /RESET for an external I2C switch, open drain
	   ni2c_rst : out std_logic
	 );
end ShellUltraHdmi;

architecture Behavioral of ShellUltraHdmi is

	signal vga_hsync: std_logic;
	signal vga_vsync: std_logic;
	signal v_out: std_logic_vector(5 downto 0);
	signal dotclk0: std_logic;
	

	signal spi_sela: std_logic;
	signal spi_selb: std_logic;
	signal spi_selc: std_logic;
	
	signal nreset: std_logic;

	-- CS/A bus control signals
	signal sync_int, niosel_int, nmemsel_int: std_logic;
	signal bus_drv: std_logic;	-- FPGA drives the control signals
	signal fa_z: std_logic;		-- FA comes from the bus address
	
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
			BUILD_TIME:   std_logic_vector(15 downto 0);
			HAS_EXT_RAM:  std_logic := '0';
			HAS_I2C:      std_logic := '0';
			HAS_EXT_BUS:  std_logic := '0'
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
	   
		dotclk0 : out std_logic;
		dispen: out std_logic;
	   vsync : out  STD_LOGIC;
 	   hsync : out  STD_LOGIC;
	   pet_vsync: out std_logic;

	   pxl_out: out std_logic_vector(5 downto 0);
	   hdmi_mode: out std_logic;
	   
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
	   nldac : out std_logic;

	-- extended RAM (HAS_EXT_RAM)
	   VDH : inout std_logic_vector (7 downto 0);
	   nvlb : out std_logic;
	   nvub : out std_logic;
	   nframlb : out std_logic;
	   nframub : out std_logic;

	-- I2C busses (HAS_I2C)
	   i2c_sda : inout std_logic_vector(3 downto 0);
	   i2c_scl : inout std_logic_vector(3 downto 0);

	-- HDMI hot plug detect
	   hdmi_hpd : in std_logic;

	-- reset for an external I2C switch
	   ni2c_rst : out std_logic;
	-- CS/A bus transceivers (HAS_EXT_BUS)
	   ba_dir : out std_logic;
	   nbe_sel : out std_logic;
	   bus_drv : out std_logic;
	   db_out : out std_logic;
	   fa_z : out std_logic;
	   fa_in : in std_logic_vector(19 downto 12);
	   brwb_in : in std_logic;
	   nbmemsel_in : in std_logic;
	   nbiosel_in : in std_logic;
	   rdyout : out std_logic
				
	 );
	end component;
	   
    component HdmiConverter is
        Port (
            clk54      : in  std_logic;
            reset_n    : in  std_logic;
            de         : in  std_logic;
            hsync      : in  std_logic;
            vsync      : in  std_logic;
            r          : in  std_logic_vector(7 downto 0);
            g          : in  std_logic_vector(7 downto 0);
            b          : in  std_logic_vector(7 downto 0);
            h_out      : out std_logic_vector(9 downto 0);
            v_out      : out std_logic_vector(9 downto 0);
            bypass     : in  std_logic;
            bypass_val : in  std_logic_vector(7 downto 0);
            clk_pix_in : in  std_logic;
            clk_ser_in : in  std_logic;
            tmds_clk_p : out std_logic;
            tmds_clk_n : out std_logic;
            tmds_d0_p  : out std_logic;
            tmds_d0_n  : out std_logic;
            tmds_d1_p  : out std_logic;
            tmds_d1_n  : out std_logic;
            tmds_d2_p  : out std_logic;
            tmds_d2_n  : out std_logic
        );
    end component;

    -- static pin levels for VGA mode (bit order = HdmiConverter pin order)
    signal vga_pins  : std_logic_vector(7 downto 0);
    signal hdmi_hsync, hdmi_vsync, hdmi_bypass : std_logic;

    ---------------------------------------------------------------------------
    -- 720x480p60 timing constants
    --   These must be consistent with the H_TOTAL / V_TOTAL used inside
    --   HdmiTestTop to ensure the video signals align with the TMDS stream.
    --
    --  Horizontal (858 total):
    --    [  0 .. 719] display
    --    [720 .. 735] front porch  (16)
    --    [736 .. 797] sync pulse   (62, negative)
    --    [798 .. 857] back porch   (60)
    --
    --  Vertical (525 total):
    --    [  0 .. 479] display
    --    [480 .. 488] front porch  ( 9)
    --    [489 .. 494] sync pulse   ( 6, negative)
    --    [495 .. 524] back porch   (30)
    ---------------------------------------------------------------------------
    constant H_DISPLAY : integer := 720;
    constant H_FP      : integer := 16;
    constant H_SYNC_W  : integer := 62;

    constant V_DISPLAY : integer := 480;
    constant V_FP      : integer := 9;
    constant V_SYNC_W  : integer := 6;

    -- Pixel position exported by HdmiTestTop (combinatorial, 270 MHz domain).
    signal h_cnt     : std_logic_vector(9 downto 0);
    signal v_cnt     : std_logic_vector(9 downto 0);

    -- Generated video signals (combinatorial, based on h_cnt / v_cnt).
    signal de_s    : std_logic;
    signal hsync_s : std_logic;
    signal vsync_s : std_logic;
    signal r_s     : std_logic_vector(7 downto 0);
    signal g_s     : std_logic_vector(7 downto 0);
    signal b_s     : std_logic_vector(7 downto 0);
	 signal hdmi_mode: std_logic;
	 signal dispen	 : std_logic;
	 
begin

	------------------------------------------------------------------------
	-- CS/A bus transceivers
	--
	-- When a bus board pulls /BBE low (be_in = 1), Top gives the bus away: it
	-- switches off all bus drivers, and turns IC17 and IC20-22 around. R/-W,
	-- /IOSEL, /MEMSEL and SYNC then come from the bus. See bus_own_p in Top.vhd
	-- for the sequence, and README.md for the rules for the bus master.
	--
	-- For an access of the other bus master to the memory or to registers in the FPGA, the CPU is switched off its
	-- bus, and the bus address comes in on A(11:0) and FA(19:12); see ext_p.
	--
	-- - RDY of the bus is in (rdy) and out (rdyout, 0 = pull low). It does not go to
	--   the CPU, see rdy_p in Top.vhd.
	-- - PHI2, 2PHI2 and 8PHI2 always go from this board to the bus.

	sync	<= sync_int	when bus_drv = '1' else 'Z';
	niosel	<= niosel_int	when bus_drv = '1' else 'Z';
	nmemsel	<= nmemsel_int	when bus_drv = '1' else 'Z';
	crwb	<= rwb		when bus_drv = '1' else 'Z';

	-- Note: IC16 is the other way round than on the 3.0a, where R/-W is
	-- directly connected to its direction pin (db_dir, from Top)

	------------------------------------------------------------------------

    fa(14 downto 12) <= a(14 downto 12) when fa_z = '0' else "ZZZ";
    -- byte selects come from Top (HAS_EXT_RAM): lower lane = first 1M as on
    -- the other boards, upper lane = CPU banks $20-$2F
    
    spi_flash <= '0' when spi_sela = '1' and spi_selb = '0' and spi_selc = '0' else '1';
    spi_nsel2 <= '0' when spi_sela = '0' and spi_selb = '1' and spi_selc = '0' else '1';
    spi_nsel3 <= '0' when spi_sela = '1' and spi_selb = '1' and spi_selc = '0' else '1';
    spi_nsel4 <= '0' when spi_sela = '0' and spi_selb = '0' and spi_selc = '1' else '1';
    spi_nsel5 <= '0' when spi_sela = '1' and spi_selb = '0' and spi_selc = '1' else '1';
    spi_fpga_boot <= '0' when spi_sela = '0' and spi_selb = '1' and spi_selc = '1' else '1';
	
	-- clock the reset signal
	res_p: process(q50m, nres)
	begin
		if (rising_edge(q50m)) then
			nreset <= nres;
		end if;
	end process;
	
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
		BUILD_TIME   => BUILD_TIME,
		HAS_EXT_RAM  => '1',
		HAS_I2C      => '1',
		HAS_EXT_BUS  => '1'
	)
	port map (
	-- clock
	q50m,
	nreset,
	nirq,
	
	-- CS/A out bus timing
	c8phi2,
	c2phi2,
	cphi2,

	-- config
	graphic,
	   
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
	sync_int,
	be_in,
	nmemsel_int,
	niosel_int,
	extio,
	ioinh,
	nbe_out,
	  
	-- V/RAM interface
	VA,
	FA(19 downto 15),
	VD(7 downto 0),
	   
	nvramsel,
	nframsel,
	ramrwb,
	   
	dotclk0,
	dispen,
	vga_vsync,
	vga_hsync,
	pet_vsync,

	v_out,
	hdmi_mode,
	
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
	nldac,

	-- extended RAM: upper byte of the video RAM data bus, byte selects
	VD(15 downto 8),
	nvlb,
	nvub,
	nframlb,
	nframub,

	-- I2C master at $e80c-$e80f, behind the I2C switch
	i2c_sda,
	i2c_scl,

	-- readable in $e807 bit 4
	hdmi_hpd_src,

	-- write 1 to $e807 bit 4
	ni2c_rst,
	-- CS/A bus transceivers
	ba_dir,
	nbe_sel,
	bus_drv,
	db_dir,
	fa_z,
	FA,
	crwb,
	nmemsel,
	niosel,
	rdyout
	);

    hdmi : HdmiConverter
    port map (
        clk54      => q50m,
        reset_n    => nreset,
        de         => de_s,
        hsync      => hdmi_hsync,
        vsync      => hdmi_vsync,
        r          => r_s,
        g          => g_s,
        b          => b_s,
        h_out      => h_cnt,
        v_out      => v_cnt,
        bypass     => hdmi_bypass,
        bypass_val => vga_pins,
        clk_pix_in => '0',	-- HdmiPhy_s6 makes the clocks
        clk_ser_in => '0',
        -- driven by ODDR2 output registers, so no logic may follow
        tmds_clk_p => hdmi_ck_p,
        tmds_clk_n => hdmi_ck_n,
        tmds_d0_p  => hdmi_d0_p,
        tmds_d0_n  => hdmi_d0_n,
        tmds_d1_p  => hdmi_d1_p,
        tmds_d1_n  => hdmi_d1_n,
        tmds_d2_p  => hdmi_d2_p,
        tmds_d2_n  => hdmi_d2_n
    );

	hdmi_hsync <= not(hsync_s);
	hdmi_vsync <= not(vsync_s);
	hdmi_bypass <= '0';	-- always HDMI on this board
	
    -- Colour: Top's 6-bit pixel (2 bits per colour) expanded to 8 bits.
    -- Registered once per pixel on the system clock: the falling q50m edge
    -- where dotclk0 goes high, i.e. the same edge as the former
    -- rising_edge(dotclk0), but without using dotclk0 as a clock.
    video_gen_p : process(q50m)
    begin
		  if (falling_edge(q50m)) then
				-- Top changes these on the rising q50m edge, i.e. together with the
				-- rising edge of the 27 MHz pixel clock that samples them. Half a
				-- q50m period later there is no hold time problem between the two
				-- clocks, and the same pixel clock edge samples the same value.
				de_s <= dispen;
				hsync_s <= vga_hsync;
				vsync_s <= vga_vsync;
				if (dotclk0 = '0') then
					r_s <= v_out(5) & v_out(4) & v_out(5) & v_out(4) & v_out(5) & v_out(4) & v_out(5) & v_out(4);
					g_s <= v_out(3) & v_out(2) & v_out(3) & v_out(2) & v_out(3) & v_out(2) & v_out(3) & v_out(2);
					b_s <= v_out(1) & v_out(0) & v_out(1) & v_out(0) & v_out(1) & v_out(0) & v_out(1) & v_out(0);
				end if;
        end if;
	end process;

	-- VGA mode on the HDMI pins: syncs and the 6 colour bits as levels
	vga_pins <= v_out(4) & v_out(5) & v_out(2) & v_out(3) & v_out(0) & v_out(1) & hsync_s & vsync_s;

end Behavioral;
