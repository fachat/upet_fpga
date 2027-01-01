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

entity Top is
	Generic (
		NUM_SPRITES:  integer := 8;
		-- board identification, see "Hardware detection" in README.md
		HWID_L:       std_logic_vector(7 downto 0) := x"f0";	-- board family / FPGA generation
		HWID_H:       std_logic_vector(7 downto 0) := x"af";
		HW_VERSION:   std_logic_vector(7 downto 0) := x"00";	-- board version, major / minor nibble, 0-9 each
		BOARD_REV:    std_logic_vector(7 downto 0) := x"00";	-- revision letter (ASCII) or 0
		BOARD_OPT:    std_logic_vector(7 downto 0) := x"00";	-- build variant letter (ASCII) or 0
		BUILD_DATE:   std_logic_vector(31 downto 0) := x"00000000";	-- BCD yyyymmdd, 0 = not known
		BUILD_TIME:   std_logic_vector(15 downto 0) := x"0000";	-- BCD hhmm
		HAS_CPU_NBE:  std_logic:= '1';
		-- '1': 16-bit RAM chips with byte selects (Ultra-CPU 3.0a); CPU banks
		-- $20-$27 = fast RAM upper byte, $28-$2F = video RAM upper byte
		HAS_EXT_RAM:  std_logic:= '0';
		-- '1': built-in I2C master (PCA9665 register model) at $e80c-$e80f;
		-- '0': these addresses go to the CS/A bus. Needs vhdl/tca9548a.vhd and
		-- cbmio/petio/pca9665_master.vhd in the project when '1'
		HAS_I2C:      std_logic:= '0';
		-- '1': the board can switch off all of its CS/A bus drivers separately
		-- from their direction (Ultra-CPU 3.1a), and gives the bus to another bus
		-- master when /BE is pulled low on the bus; CPU accesses to the bus then
		-- wait. The other bus master can access the memory of this board as set
		-- in register bank $fb. RDY of the bus goes to the FPGA only (rdy, rdyout),
		-- which stops the CPU with phi2 high. '0': only the address and data drivers are switched off, and CPU
		-- accesses to the bus are not held back
		HAS_EXT_BUS:  std_logic:= '0';
		-- '1': EF9365 / EF9366 compatible drawing engine in the registers of the
		-- Viccy (r63 = 255), see EF936x.vhd. '0' saves about 800 LUTs
		HAS_GDP:      std_logic:= '1';
		-- audio output stage (DAC chip), see DAC.md:
		-- 0 = MCP4802 (8 bit, dithered), 1 = MCP4822 (12 bit, dithered)
		-- (2 = reserved for an I2S DAC like the PCM5102A on the same pins)
		AUDIO_DAC:    integer := 0;
		-- MCP48x2 only: treble lift for the DAC's sample and hold, / 256
		-- (0 = off, 21 = no RC filter after the DAC, 33 = 1k / 4.7 nF), and
		-- 1 = ramp the output up slowly after configuration (no click). Both
		-- need logic that the LX9 boards do not have room for
		AUDIO_DROOP:  integer := 0;
		AUDIO_SOFT:   integer := 0;
		-- 1 = linear interpolation of the DMA sound samples (3 multipliers)
		AUDIO_INTERP: integer := 0;
		-- user port VIA ($e840, on the PET board on the CS/A bus):
		-- 0 = watch the CPU writes to port A (for the HAL PCG-6500 emulation);
		-- 1 = a shadow copy of the VIA (cbmio/petio/via6522.vhd) follows all
		--     its accesses: port A for the HAL emulation, and CB2 (the PET
		--     beeper, shift register sound) into the audio mixer
		USERPORT_VIA: integer := 0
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
	   rdy : in std_logic;	-- HAS_EXT_BUS: RDY of the CS/A bus, not connected to the CPU. Otherwise not used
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
		
		dispen : out std_logic;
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

	-- extended RAM (HAS_EXT_RAM = '1'); leave open on boards without it
	   VDH : inout std_logic_vector (7 downto 0);	-- video RAM data, upper byte
	   nvlb : out std_logic;	-- video RAM /LB
	   nvub : out std_logic;	-- video RAM /UB
	   nframlb : out std_logic;	-- fast RAM /LB
	   nframub : out std_logic;	-- fast RAM /UB

	-- I2C busses behind the built-in I2C switch (HAS_I2C = '1'); leave open on
	-- boards without it. Open drain
	   i2c_sda : inout std_logic_vector(3 downto 0);
	   i2c_scl : inout std_logic_vector(3 downto 0);

	-- HDMI hot plug detect, '1' = monitor connected ($e807 bit 4); leave open
	-- on boards without it
	   hdmi_hpd : in std_logic := '0';

	-- /RESET of an external I2C switch (TCA9548A), open drain. Low during a
	-- system reset, and for about 1.2 us after writing 1 to $e807 bit 4
	   ni2c_rst : out std_logic;

	-- CS/A bus transceivers (HAS_EXT_BUS = '1'); leave open on boards without it
	   ba_dir : out std_logic;	-- address and control signals: 1 = to the bus
	   nbe_sel : out std_logic;	-- /OE for R/-W, /IOSEL, /MEMSEL, SYNC
	   bus_drv : out std_logic;	-- 1 = FPGA drives these control signals
	   db_out : out std_logic;	-- data: 1 = to the bus
	   fa_z : out std_logic;	-- 1 = FA is an input, from the bus address
	   fa_in : in std_logic_vector(19 downto 12) := (others => '0');
	-- control signals from the bus, when bus_drv = 0
	   brwb_in : in std_logic := '1';
	   nbmemsel_in : in std_logic := '1';
	   nbiosel_in : in std_logic := '1';
	   rdyout : out std_logic	-- 0 = pull RDY of the CS/A bus low
				
	-- debug
		--dbg: in std_logic
	 );
	 attribute system_jitter: string;
	 attribute system_jitter of q50m: signal is "10 ps";
	 -- MAXSKEW/MAXDELAY removed: timing is now in the UCF (PERIOD/OFFSET)
end Top;

architecture Behavioral of Top is

	-- note: both, VADDR and FADDR have IPL, as some old boards need to 
	-- IPL into video memory and need firmware to swap it.
	-- See generic HAS_CPU_NBE
	type T_VADDR_SRC is (VRA_NONE, VRA_IPL, VRA_CPU, VRA_VIDEO, VRA_DAC, VRA_EXT);
	type T_FADDR_SRC is (FRA_NONE, FRA_IPL, FRA_CPU, FRA_EXT);
	type T_BUS_STATE is (BUS_NONE, BUS_CPU, BUS_SETUP, BUS_WAIT);
	type T_IPL_STATE is (IPL_SETTLE, IPL_CMD, IPL_LOAD, IPL_DONE);
	
	attribute NOREDUCE : string;
	
	-- control
	signal s0_d: std_logic_vector(7 downto 0);
	signal reg_bank_sel: std_logic_vector(7 downto 0);	-- register bank select ($e800)
	
	-- Initial program load
	signal ipl: std_logic;		-- Initial program load from SPI flash
	signal ipl_d: std_logic;		-- Initial program load from SPI flash
	constant ipl_addr: std_logic_vector(18 downto 8) := "00011111111";	-- top most RAM page in bank 0
	signal ipl_state: T_IPL_STATE;
	signal ipl_state_d: T_IPL_STATE;
	signal ipl_is_load: std_logic;
	signal ipl_is_flash: std_logic;
	signal ipl_cnt: std_logic_vector(11 downto 0); -- 11-4: block address count, 3-0: SPI state count
	signal ipl_va: std_logic_vector(7 downto 0);	-- ipl_cnt(11 downto 4), one qclk later (see ipl_va_p)
	signal ipl_out: std_logic;	-- SPI output from IPL to flash
	signal ipl_next: std_logic;	-- start next phase
	
	signal spi_slowclk: std_logic;
	
	-- clock
	signal dotclk: std_logic_vector(3 downto 0);
	signal vid_fetch: std_logic;
	
	-- bus arbiter
	signal VA_select: T_VADDR_SRC;
	signal VA_select_d: T_VADDR_SRC;
	signal FA_select: T_FADDR_SRC;
	signal FA_select_d: T_FADDR_SRC;
	
	signal memclk: std_logic;
	signal cp00: std_logic;		-- clk enable on qclk falling when memclk is in the middle of low
	signal cp01: std_logic;		-- clk enable on qclk falling when memclk is going low to high
	signal cp10: std_logic;		-- clk enable on qclk falling when memclk is going high to low
	signal cp11: std_logic;		-- clk enable on qclk falling when memclk is in the middle of high
	
	signal clk1m: std_logic;
	signal clk2m: std_logic;
	signal clk4m: std_logic;
	signal cphi2_int: std_logic;
	
	signal phi2_int: std_logic;
	signal phi2_out: std_logic;
	signal phi2_reg: std_logic;	-- phi2 of the registers in the FPGA, see ext_phi2_g
	signal is_cpu: std_logic;
	signal is_bogus: std_logic;	-- do_cpu is for an internal cycle that is released early
	signal cpu_slot: std_logic;	-- this RAM slot is for the CPU
	signal is_cpu_trigger: std_logic;
		
	-- CPU memory mapper
	signal cfgld_in: std_logic;
	signal ma_out: std_logic_vector(19 downto 8);
	--signal ma_vout: std_logic_vector(13 downto 12);
	signal m_framsel_out: std_logic;
	signal m_vramsel_out: std_logic;
	signal m_ffsel_out: std_logic;
	signal nvramsel_int: std_logic;
	signal nframsel_int: std_logic;
	signal m_iosel: std_logic;
	signal reg_iosel: std_logic;
	-- data out to the CPU data bus
	signal d_vram: std_logic;
	signal d_reg: std_logic_vector(7 downto 0);
	signal d_out: std_logic_vector(7 downto 0);
	signal d_oe: std_logic;
	attribute keep: string;
	attribute keep of d_reg: signal is "true";	-- not merged into the video RAM path
	signal m_iowin: std_logic;
	signal m_memsel: std_logic;

	signal sel0 : std_logic;
	signal vid_sel : std_logic;
	
	signal mode : std_logic_vector(1 downto 0);
	signal boot : std_logic;
	signal wp_rom9 : std_logic;
	signal wp_romA : std_logic;
	signal wp_romB : std_logic;
	signal wp_romPET : std_logic;
	signal is8296 : std_logic;
	signal lowbank : std_logic_vector(7 downto 0);
	signal hibank : std_logic_vector(7 downto 0);	-- $e80b high 32k bank
	signal vidblock : std_logic_vector(2 downto 0);
	signal is_user_reg: std_logic;
	signal vsize : std_logic_vector(1 downto 0);
	signal lockb0 : std_logic;
	signal forceb0 : std_logic;
	signal m_dbg_out: std_logic;
	-- extended RAM byte lanes: mapper result, and the lane registered per slot
	-- (at cp01, with /RAMCS and /FRAMSEL); '1' = upper byte lane
	signal m_ublane: std_logic;
	signal vhi_int: std_logic;
	signal fhi_int: std_logic;
	signal hide_bogus: std_logic;
	
	-- video
	signal va_out: std_logic_vector(15 downto 0);
	signal vd_in: std_logic_vector(7 downto 0);
	signal vd_out: std_logic_vector(7 downto 0);
	signal vis_enable: std_logic;
	signal vis_80_in: std_logic;
	signal vgraphic: std_logic;
	signal screenb0: std_logic;
	signal isnocolmap: std_logic;
	signal v_out: std_logic_vector(5 downto 0);
	signal vis_regmap: std_logic;		-- when set, Viccy occupies not 4, but 96 addresses due to register-to-memory mapping
	signal v_dbg_out: std_logic;
	signal hdmi_on: std_logic;
	
	-- cpu
	signal ca_out: std_logic_vector(15 downto 0);
	signal ca_in: std_logic_vector(15 downto 0);
	signal cd_in: std_logic_vector(7 downto 0);
	signal rwb_in: std_logic;
	signal reset: std_logic;
	signal irq_out: std_logic;
	signal wait_ram: std_logic;
	signal wait_bus: std_logic;	-- when CPU waits for end of CS/A bus cycle
	signal wait_setup: std_logic;	-- when CPU needs to wait for setup time
	signal is_bus: std_logic;
	signal is_bus_a: std_logic;	-- bus access where memclk is on wrong phase with phi2 going down
	signal ramrwb_int: std_logic;
	signal do_cpu : std_logic;
	signal is_valid_cycle : std_logic;	-- true when CPU needs memory access

	-- video RAMarbiter
	signal vreq_video: std_logic;
	signal vreq_dac: std_logic;
	signal vreq_cpu: std_logic;
	signal vreq_ipl: std_logic;
	signal ipl_end: std_logic;	-- '1' on the qclk edge where ipl_p ends the IPL
	
	-- SPI
	signal spi_dout : std_logic_vector(7 downto 0);
	signal spi_cs : std_logic;
	signal spi_in : std_logic;
	signal spi_sel : std_logic_vector(2 downto 0);
	signal spi_outx : std_logic;
	signal spi_clkx : std_logic;
	
	-- bus
	signal niosel_int: std_logic;
	signal niosel_q: std_logic;		-- /IOSEL as on the bus
	-- user port VIA (USERPORT_VIA = 1)
	signal uvia_sel: std_logic;
	signal uvia_wen: std_logic;
	signal uvia_ren: std_logic;
	signal uvia_pa_o: std_logic_vector(7 downto 0);
	signal uvia_pa_t: std_logic_vector(7 downto 0);
	signal uvia_pa: std_logic_vector(7 downto 0);
	signal uvia_cb1_o: std_logic;
	signal uvia_cb1_t: std_logic;
	signal uvia_cb1: std_logic;
	signal uvia_cb2_o: std_logic;
	signal uvia_cb2_t: std_logic;
	signal uvia_cb2: std_logic;
	signal nmemsel_int: std_logic;
	signal chold: std_logic;
	signal csetup: std_logic;
	signal be_out_int: std_logic;
	signal be_block: std_logic;	-- address and data drivers must be off
	
	-- handover of the CS/A bus to another bus master (HAS_EXT_BUS)
	type T_OWN_STATE is (
		OWN_CPU,	-- this board drives the bus
		OWN_OFF1,	-- all drivers off
		OWN_OFF2,	-- direction changed to input
		OWN_EXT,	-- other bus master; control signals are inputs
		OWN_RET1,	-- control inputs off
		OWN_RET2	-- direction changed to output
	);
	signal own_state: T_OWN_STATE;
	signal chandover: std_logic;
	signal be_in_s: std_logic_vector(1 downto 0);	-- be_in, synchronized
	signal bus_own: std_logic;	-- bus belongs to this board
	signal bus_ok: std_logic;	-- CPU bus cycle may run
	signal cbus: std_logic;
	signal ccnt: std_logic_vector(5 downto 0);	-- position in the bus cycle
	
	-- memory access by another bus master (HAS_EXT_BUS), see ext_p
	type T_EXT_STATE is (
		EXT_IDLE,
		EXT_STOP,	-- stop the CPU
		EXT_OFF,	-- CPU off the A and D lines
		EXT_ON,		-- bus address on A and FA
		EXT_TAKE,	-- take the address
		EXT_CHECK,	-- in the window?
		EXT_RD_SLOT,	-- read: start of the RAM slot
		EXT_RD_DATA,	-- read: end of the RAM slot
		EXT_RD_OUT,	-- read: data to the bus
		EXT_RD_HOLD,	-- read: until PHI2 is low
		EXT_VRD_SLOT,	-- video RAM read: wait for a free RAM slot
		EXT_VRD_DATA,	-- video RAM read: end of the RAM slot
		EXT_WR_DATA,	-- write: take the data when PHI2 goes low
		EXT_WR_SLOT,	-- write: start of the RAM slot
		EXT_WR_END,	-- write: end of the RAM slot
		EXT_FREE,	-- FPGA off the A and D lines
		EXT_CPU		-- CPU back
	);
	signal ext_state: T_EXT_STATE;
	signal ext_req: std_logic;	-- no CPU cycle may end or start a RAM access
	signal ext_act: std_logic;	-- CPU is off the A and D lines
	signal ext_ain: std_logic;	-- address transceivers on, bus to board
	signal ext_aout: std_logic;	-- FPGA drives A, FA and RWB
	signal ext_dout: std_logic;	-- FPGA drives D with ext_data
	signal ext_dbuf: std_logic;	-- data transceiver on
	signal ext_ram: std_logic;	-- next RAM slot is for the fast RAM
	signal ext_wr: std_logic;	-- RWB low
	signal ext_rwb: std_logic;	-- R/-W of the bus cycle
	signal ext_addr: std_logic_vector(19 downto 0);	-- bus address
	signal ext_ma: std_logic_vector(19 downto 12);	-- mapped address
	signal ext_match: std_logic;
	signal ext_data: std_logic_vector(7 downto 0);
	signal nbmemsel_s: std_logic;
	signal nbiosel_s: std_logic;
	signal ext_isio: std_logic;	-- bus cycle with /IOSEL, not /MEMSEL
	signal ext_iomatch: std_logic;	-- address of a register in the FPGA
	signal ext_i2c: std_logic;	-- address of an I2C register
	signal ext_io: std_logic;	-- register selected by the other bus master
	signal do_ext: std_logic;	-- like do_cpu, only for phi2_reg
	signal ext_i2c_w: std_logic;	-- waits for the I2C registers, CPU must not use them
	attribute keep of ext_io: signal is "true";	-- used in the UCF
	signal ext_vram: std_logic;	-- access to video RAM, not fast RAM
	signal ext_lane: std_logic;	-- upper byte lane
	signal ext_vaddr: std_logic_vector(19 downto 0);	-- lane and RAM address
	signal ext_wait: std_logic;	-- RDY of the bus low
	signal ext_have: std_logic;	-- ext_data has the data from vrd_addr
	signal vrd_req: std_logic;	-- needs a video RAM slot for a read
	signal vrd_addr: std_logic_vector(19 downto 0);
	signal vrd_slot: std_logic;	-- the current slot is for this read
	signal rdy_s: std_logic_vector(1 downto 0);	-- RDY of the bus, synchronized
	signal rdy_wait: std_logic;	-- CPU has to repeat the bus cycle
	signal chold_cpu: std_logic;	-- chold, 1 if the cycle has to be repeated
	signal vwr_req: std_logic;	-- a write waits for a video RAM slot
	signal vwr_addr: std_logic_vector(19 downto 0);
	signal vwr_data: std_logic_vector(7 downto 0);
	signal vwr_slot: std_logic;	-- the current slot is for this write
	signal ext_vgrant: std_logic;	-- the next video RAM slot is for the bus master
	signal vx_addr: std_logic_vector(19 downto 0);	-- for the current slot
	signal vx_data: std_logic_vector(7 downto 0);
	signal vx_wr: std_logic;
	-- register bank $fb
	signal ext_size: std_logic_vector(7 downto 0);
	signal ext_start: std_logic_vector(7 downto 0);
	signal ext_base: std_logic_vector(7 downto 0);
	signal ext_ctl: std_logic_vector(2 downto 0);
	
	-- I2C register accesses while another bus master has the bus
	signal i2c_fast: std_logic;	-- no CS/A bus timing
	signal i2c_seen: std_logic;
	signal i2c_gap: std_logic_vector(3 downto 0);
	signal i2c_wait: std_logic;
	
	-- EF936x drawing engine (HAS_GDP)
	signal gdp_sel: std_logic;
	signal gdp_rs: std_logic_vector(4 downto 0);
	signal gdp_dout: std_logic_vector(7 downto 0);
	signal gdp_irq: std_logic;
	signal gdp_irq_clr: std_logic;
	signal gdp_req: std_logic;	-- needs the next video RAM slot
	signal gdp_we: std_logic;	-- to write
	signal gdp_lock: std_logic;	-- to write back the byte from the previous slot
	signal gdp_addr: std_logic_vector(19 downto 0);
	signal gdp_data: std_logic_vector(7 downto 0);
	signal gdp_vgrant: std_logic;	-- the next video RAM slot is for the drawing engine
	signal gdp_slot_w: std_logic;	-- the current slot is a write of the drawing engine
	signal gdp_csel: std_logic;	-- register select, from the Viccy or the HSG card
	signal gdp_crs: std_logic_vector(4 downto 0);
	signal gdp_base: std_logic_vector(7 downto 0);
	signal gdp_bank: std_logic_vector(3 downto 0);
	signal gdp_256: std_logic;
	signal gdp_rdata: std_logic_vector(7 downto 0);

	-- HSG card emulation at $AFxx (HAS_GDP)
	signal hsg_en: std_logic;	-- $e801 bit 0 in register bank $fc

	-- HAL PCG-6500 (HalPcg.vhd), switched on with $e801 bit 1 in register bank $fc.
	-- The character set copy is in this 8k block of the video RAM (VA 18-13);
	-- with the card on, the video controller takes the character data from there.
	-- Block 1 = $082000-$083fff for the CPU, directly behind the character set
	-- after boot (block 0). The boot ROM copies the character set there.
	constant HAL_BASE: std_logic_vector(18 downto 13) := "000001";
	signal hal_en: std_logic;
	signal hal_via_wr: std_logic;	-- CPU write to the VIA, $e840-$e84f
	signal hal_req: std_logic;
	signal hal_vgrant: std_logic;	-- the next video RAM slot is for the HAL
	signal hal_slot: std_logic;		-- the current slot is a write of the HAL
	signal hal_addr: std_logic_vector(19 downto 0);
	signal hal_data: std_logic_vector(7 downto 0);
	signal m_hsgsel: std_logic;
	signal hsg_sel: std_logic;
	signal hsg_dout: std_logic_vector(7 downto 0);
	signal hsg_epage: std_logic;	-- $AF00 bit 1: page to draw in (512x256 only)
	signal hsg_xor: std_logic;	-- $AF00 bit 2: read-modify-write
	signal hsg_disp: std_logic;	-- $AF00 bit 3: display the graphics
	signal hsg_dpage: std_logic;	-- $AF00 bit 4: page to display (512x256 only)
	signal hsg_epage_g: std_logic;
	signal hsg_vbase: std_logic_vector(7 downto 0);
	signal vid_ext: std_logic;	-- video fetch from the bitmap of the drawing engine
	signal vid_vblank: std_logic;

	signal bus_window_c: std_logic;	-- map $00Cxxx to MEMSEL too
	signal bus_window_9: std_logic; -- map $009xxx to MEMSEL
	signal bus_win_9_is_io: std_logic;
	signal bus_win_c_is_io: std_logic;
	signal page9_map: std_logic_vector(7 downto 0);
	--signal pageA_map: std_logic_vector(7 downto 0);
	
	signal bus_state: T_BUS_STATE;
	signal bus_state_d: T_BUS_STATE;
	
	-- DAC
	signal dac_sel: std_logic;
	signal dac_dma_req: std_logic;
	signal dac_dma_ack: std_logic;
	signal dac_dma_addr: std_logic_vector(19 downto 0);
	signal dac_dout: std_logic_vector(7 downto 0);
	signal dac_irq: std_logic;
	-- audio: sources (16 bit signed), mixer output, see DAC.md
	signal snd_dma_l: std_logic_vector(15 downto 0);
	signal snd_dma_r: std_logic_vector(15 downto 0);
	signal snd_beep: std_logic_vector(15 downto 0);
	signal snd_sid_l: std_logic_vector(15 downto 0);
	signal snd_sid_r: std_logic_vector(15 downto 0);
	signal mix_l: std_logic_vector(15 downto 0);
	signal mix_r: std_logic_vector(15 downto 0);
	signal mix_stb: std_logic;
	signal mix_sel: std_logic;
	signal mix_dout: std_logic_vector(7 downto 0);
	
	-- I2C master (HAS_I2C)
	signal i2c_sel: std_logic;	-- CPU accesses the built-in I2C registers $e80c-$e80f
	signal i2c_dout: std_logic_vector(7 downto 0);
	signal i2c_irq: std_logic;
	signal i2c_rst_tgl: std_logic;			-- changes with each write of 1 to $e807 bit 4
	signal i2c_rst_s: std_logic_vector(2 downto 0) := "000";
	signal i2c_rst_cnt: std_logic_vector(5 downto 0) := "000000";
	signal i2c_rst: std_logic := '1';		-- I2C switch reset pulse
	signal i2c_rst_sync: std_logic_vector(1 downto 0);
	signal i2c_srst: std_logic;			-- reset of the built-in I2C switch
	signal hpd_s: std_logic_vector(1 downto 0);	-- HDMI hot plug detect, synchronized
	signal reg_dout: std_logic_vector(7 downto 0);	-- control registers or I2C read data
	-- serial clock of the I2C master, qclk/3 = 18 MHz. Declared here and not in
	-- the generate block, as the UCF refers to the net "top_c/i2c_clk"
	signal i2c_div: std_logic_vector(1 downto 0) := "00";
	signal i2c_clk: std_logic := '0';
	attribute buffer_type: string;
	attribute buffer_type of i2c_clk: signal is "BUFG";
	-- the bus phi2 for the shadow VIA: its own flip-flop, one qclk later, on a
	-- global clock buffer (a BUFG on cphi2 itself would also drive the pad,
	-- which a global buffer cannot)
	signal uvia_phi2: std_logic;
	attribute buffer_type of uvia_phi2: signal is "BUFG";
	-- between I2C master and I2C switch
	signal i2c_m_scl: std_logic;		-- line state seen by the master
	signal i2c_m_sda: std_logic;
	signal i2c_m_scl_low: std_logic;	-- master pulls the line low
	signal i2c_m_sda_low: std_logic;
	-- between I2C switch and the pins
	signal i2c_scl_low: std_logic_vector(3 downto 0);
	signal i2c_sda_low: std_logic_vector(3 downto 0);
	
	-- components
	
	component Clock is
	  Port (
	   qclk 	: in std_logic;		-- input clock
	   reset	: in std_logic;
	   
	   memclk 	: out std_logic;	-- memory access clock signal
		cp00: out std_logic;		-- clk enable on qclk falling when memclk is in the middle of low
		cp01: out std_logic;		-- clk enable on qclk falling when memclk is going low to high
		cp10: out std_logic;		-- clk enable on qclk falling when memclk is going high to low
		cp11: out std_logic;		-- clk enable on qclk falling when memclk is in the middle of high
	   
	   clk1m 	: out std_logic;	-- trigger CPU access @ 1MHz
	   clk2m	: out std_logic;	-- trigger CPU access @ 2MHz
	   clk4m	: out std_logic;	-- trigger CPU access @ 4MHz
	   
	   -- CS/A out bus timing
	   c8phi2	: out std_logic;
	   c2phi2	: out std_logic;
	   cphi2	: out std_logic;
	   chold	: out std_logic;
	   csetup	: out std_logic;
	   chandover: out std_logic;
	   ccnt	: out std_logic_vector(5 downto 0);
	   
	   dotclk	: out std_logic_vector(3 downto 0);	-- pixel clock for video
	   cbus	: in std_logic		-- CPU accesses the CS/A bus: shorten cphi2
	 );
	end component;
	   
	component Mapper is
	  Port ( 
	   A : in  STD_LOGIC_VECTOR (15 downto 8);
           D : in  STD_LOGIC_VECTOR (7 downto 0);
	   reset : in std_logic;
	   phi2: in std_logic;
	   vpa: in std_logic;
	   vda: in std_logic;
	   vpb: in std_logic;
	   rwb : in std_logic;
	   
	   qclk : in std_logic;
	   
		-- set when loading the cfg
      cfgld : in  STD_LOGIC;
		-- when set, address is valid
		is_valid_cycle: out std_logic;
	   
      RA : out std_logic_vector (19 downto 8);	-- mapped CPU address (FRAM)

	   ffsel: out std_logic;
	   iosel: out std_logic;
		iowin: out std_logic;
	   memsel: out std_logic;
	   vramsel: out std_logic;
	   framsel: out std_logic;

	   hsg_on: in std_logic;
	   hsgsel: out std_logic;

	   boot: in std_logic;
	   lowbank: in std_logic_vector(7 downto 0);
		hibank : in std_logic_vector(7 downto 0);
	   vidblock: in std_logic_vector(2 downto 0);
	   vsize: in std_logic_vector(1 downto 0);	-- 0=1k, 1=2k, 2=4k, 3=8k
		
	   wp_rom9: in std_logic;
	   wp_romA: in std_logic;
	   wp_romB: in std_logic;
	   wp_romPET: in std_logic;
	   -- bus
	   bus_window_9: in std_logic;
	   bus_window_c: in std_logic;
	   bus_win_9_is_io: in std_logic;
	   bus_win_c_is_io: in std_logic;
		-- page 9/a maps
		page9_map: in std_logic_vector(7 downto 0);
		--pageA_map: in std_logic_vector(7 downto 0);

	   forceb0: in std_logic;
	   screenb0: in std_logic;
	   is8296: in std_logic;
		isnocolmap: in std_logic;
	   dbgout: out std_logic;
	   ext_ram: in std_logic;
	   ublane: out std_logic
	  );
	end component;
	
	component Video is
	  Generic (
	  	NUM_SPRITES: integer := 8;
	  	HAS_GDP: std_logic := '0';
	  	HAL_BLOCK: std_logic_vector(2 downto 0) := "001"
	  );
	  Port ( 
	   A : out  STD_LOGIC_VECTOR (15 downto 0);
	   CPU_D : in std_logic_vector (7 downto 0);
		VRAM_D: in std_logic_vector (7 downto 0);
		vd_out: out std_logic_vector(7 downto 0);

	   phi2 : in std_logic;
	   
	   dena  : out std_logic;	-- display enable
      v_sync : out  STD_LOGIC;
      h_sync : out  STD_LOGIC;
	   pet_vsync: out std_logic;	-- for the PET screen interrupt

	   is_enable: in std_logic;	-- is display enabled
		is_80_in: in std_logic;
	   is_graph : in std_logic;	-- from PET I/O
	   hal_on : in std_logic;	-- character data from the HAL copy
	   
	   crtc_sel : in std_logic;	-- select line for CRTC
	   crtc_rs  : in std_logic_vector(6 downto 0);	-- register select
	   crtc_rwb : in std_logic;	-- r/-w
	   mode_regmap: out std_logic;
	   
	   qclk: in std_logic;		-- Q clock
		dotclk: in std_logic_vector(3 downto 0);	-- pixel clock
	   
	   vid_fetch : out std_logic; 	-- true during video memory fetch by Viccy
	   vreq_video: out std_logic;		-- true when *next* vram access should be video
		
	   --sr_load : in std_logic;
	   vid_out : out std_logic_vector(5 downto 0);
	
		irq_out : out std_logic;
		
		dbg_out : out std_logic;
	   reset : in std_logic;

		gdp_sel : out std_logic;
		gdp_rs : out std_logic_vector(4 downto 0);
		gdp_dout : in std_logic_vector(7 downto 0);
		gdp_irq : in std_logic;
		gdp_irq_clr : out std_logic;
		vblank : out std_logic;
		ext_disp : in std_logic;
		ext_256 : in std_logic;
		ext_base : in std_logic_vector(7 downto 0);
		ext_fetch : out std_logic
	 );
	end component;

	component EF936x is
	  Generic (
		HAS_EXT_RAM: std_logic := '0'
	  );
	  Port (
		phi2: in std_logic;
		sel: in std_logic;
		rs: in std_logic_vector(4 downto 0);
		rwb: in std_logic;
		din: in std_logic_vector(7 downto 0);
		dout: out std_logic_vector(7 downto 0);
		irq: out std_logic;
		irq_clr: in std_logic;

		qclk: in std_logic;
		dotclk: in std_logic_vector(1 downto 0);
		vblank: in std_logic;

		mem_req: out std_logic;
		mem_we: out std_logic;
		mem_lock: out std_logic;
		mem_gnt: in std_logic;
		mem_addr: out std_logic_vector(19 downto 0);
		mem_dout: out std_logic_vector(7 downto 0);
		mem_din: in std_logic_vector(7 downto 0);

		hsg_xor: in std_logic;
		hsg_page: in std_logic;
		o_base: out std_logic_vector(7 downto 0);
		o_bank: out std_logic_vector(3 downto 0);
		o_256: out std_logic;
		o_data: out std_logic_vector(7 downto 0);

		reset: in std_logic
	  );
	end component;

   component HalPcg is
	Generic (
		BASE: std_logic_vector(18 downto 13) := "000001";
		EXT_PA: boolean := false
	);
	Port (
		phi2: in std_logic;
		en: in std_logic;
		via_wr: in std_logic;
		regsel: in std_logic_vector(3 downto 0);
		din: in std_logic_vector(7 downto 0);
		pa_in: in std_logic_vector(7 downto 0);
		qclk: in std_logic;
		slot_ce: in std_logic;
		grant: in std_logic;
		req: out std_logic;
		wr: out std_logic;
		addr: out std_logic_vector(19 downto 0);
		data: out std_logic_vector(7 downto 0);
		reset: in std_logic
	);
   end component;

   component via6522 is
	port (
		phi2        : in  std_logic;
		reset       : in  std_logic;
		addr        : in  std_logic_vector(3 downto 0);
		wen         : in  std_logic;
		ren         : in  std_logic;
		data_in     : in  std_logic_vector(7 downto 0);
		data_out    : out std_logic_vector(7 downto 0);
		port_a_o    : out std_logic_vector(7 downto 0);
		port_a_t    : out std_logic_vector(7 downto 0);
		port_a_i    : in  std_logic_vector(7 downto 0);
		port_b_o    : out std_logic_vector(7 downto 0);
		port_b_t    : out std_logic_vector(7 downto 0);
		port_b_i    : in  std_logic_vector(7 downto 0);
		ca1_i       : in  std_logic;
		ca2_o       : out std_logic;
		ca2_i       : in  std_logic;
		ca2_t       : out std_logic;
		cb1_o       : out std_logic;
		cb1_i       : in  std_logic;
		cb1_t       : out std_logic;
		cb2_o       : out std_logic;
		cb2_i       : in  std_logic;
		cb2_t       : out std_logic;
		irq         : out std_logic
	);
   end component;

   component AudioBeep is
	Generic (
		PERIOD: integer := 1125;
		AMPL: integer := 16384
	);
	Port (
		qclk: in std_logic;
		cb2: in std_logic;
		tick: in std_logic;
		beep: out std_logic_vector(15 downto 0);
		reset: in std_logic
	);
   end component;

   component AudioDma is
	Generic (
		FS_HZ:  integer := 48000;
		INTERP: boolean := false
	);
	Port (
		phi2: in std_logic;
		sel: in std_logic;
		rwb: in std_logic;
		regsel: in std_logic_vector(3 downto 0);
		din: in std_logic_vector(7 downto 0);
		dout: out std_logic_vector(7 downto 0);
		irq: out std_logic;

		qclk: in std_logic;
		dotclk: in std_logic_vector(1 downto 0);
		vdin: in std_logic_vector(7 downto 0);

		dma_req: out std_logic;
		dma_ack: in std_logic;		-- on falling edge data is taken
		dma_addr: out std_logic_vector(19 downto 0);

		tick: in std_logic;

		snd_l: out std_logic_vector(15 downto 0);
		snd_r: out std_logic_vector(15 downto 0);

		reset: in std_logic
	);
   end component;

   component AudioMixer is
	Generic (
		CLK_HZ:   integer := 54000000;
		FS_HZ:    integer := 48000;
		OUT_TYPE: integer := 0
	);
	Port (
		phi2: in std_logic;
		sel: in std_logic;
		rwb: in std_logic;
		regsel: in std_logic_vector(3 downto 0);
		din: in std_logic_vector(7 downto 0);
		dout: out std_logic_vector(7 downto 0);

		qclk: in std_logic;

		dma_l: in std_logic_vector(15 downto 0);
		dma_r: in std_logic_vector(15 downto 0);
		beep: in std_logic_vector(15 downto 0);
		sid_l: in std_logic_vector(15 downto 0);
		sid_r: in std_logic_vector(15 downto 0);

		out_l: out std_logic_vector(15 downto 0);
		out_r: out std_logic_vector(15 downto 0);
		out_stb: out std_logic;

		reset: in std_logic
	);
   end component;

   component AudioOutMCP48 is
	Generic (
		BITS:    integer := 8;
		DITHER:  boolean := true;
		SCK_DIV: integer := 8;
		DROOP:   integer := 0;
		SOFT_START: boolean := false;
		RAMP_LOG2:  integer := 15
	);
	Port (
		qclk: in std_logic;

		in_l: in std_logic_vector(15 downto 0);
		in_r: in std_logic_vector(15 downto 0);
		in_stb: in std_logic;

		spi_naudio: out std_logic;
		spi_aclk: out std_logic;
		spi_amosi: out std_logic;
		nldac: out std_logic;

		reset: in std_logic
	);
   end component;

	component SPI is
	  Port ( 
	   phi2: in std_logic;
	   DIN : in  STD_LOGIC_VECTOR (7 downto 0);
	   DOUT : out  STD_LOGIC_VECTOR (7 downto 0);
	   RS: in std_logic_vector(1 downto 0);
	   RWB: in std_logic;
	   CS: in std_logic;	-- includes clock
	   
	   serin: in std_logic;
	   serout: out std_logic;
	   serclk: out std_logic;
	   sersel: out std_logic_vector(2 downto 0);	   
	   spiclk : in std_logic;
	   spislowclk: in std_logic;
	   
	   ipl: in std_logic;
	   reset : in std_logic
	 );
	end component;

	component pca9665_core is
	  Port (
		clk      : in std_logic;
		phi2     : in std_logic;
		nres     : in std_logic;
		sel      : in std_logic;
		rwb      : in std_logic;
		addr     : in std_logic_vector(1 downto 0);
		data_in  : in std_logic_vector(7 downto 0);
		data_out : out std_logic_vector(7 downto 0);
		irq      : out std_logic;
		scl_i    : in std_logic;
		sda_i    : in std_logic;
		scl_pull : out std_logic;
		sda_pull : out std_logic;
		swrst    : out std_logic
	  );
	end component;

	component tca9548a is
	  Generic (
		NUM_BUS: integer range 1 to 8 := 8;
		ADDR:    std_logic_vector(6 downto 0) := "1110000"
	  );
	  Port (
		clk        : in std_logic;
		nres       : in std_logic;
		srst       : in std_logic;
		up_scl_low : in std_logic;
		up_sda_low : in std_logic;
		up_scl     : out std_logic;
		up_sda     : out std_logic;
		scl_in     : in std_logic_vector(NUM_BUS-1 downto 0);
		sda_in     : in std_logic_vector(NUM_BUS-1 downto 0);
		scl_low    : out std_logic_vector(NUM_BUS-1 downto 0);
		sda_low    : out std_logic_vector(NUM_BUS-1 downto 0)
	  );
	end component;

	function To_Std_Logic(L: BOOLEAN) return std_ulogic is
	begin
		if L then
			return('1');
		else
			return('0');
		end if;
	end function To_Std_Logic;

	-- Readable identification: "<model> <version> <build date>-<build time>",
	-- e.g. "ULTRACPU 3.1A 20261231-1150". At most 28 characters, padded with 0.
	-- Only upper case letters, as these are the same in ASCII and PETSCII.
	-- The text is made from the same generics as the registers of bank $00.
	type T_ID_TEXT is array(0 to 27) of std_logic_vector(7 downto 0);

	function id_text return T_ID_TEXT is
		variable t: T_ID_TEXT;
		variable model: string(1 to 8);
		variable n: integer range 0 to 28;
	begin
		for i in 0 to 27 loop
			t(i) := x"00";
		end loop;

		case HWID_L(7 downto 4) is
		when x"0" => model := "MICROPET";
		when x"1" => model := "ULTRACPU";
		when x"2" => model := "ULTIPET ";
		when others => model := "UNKNOWN ";
		end case;
		n := 0;
		for i in 1 to 8 loop
			if model(i) /= ' ' then
				t(n) := std_logic_vector(to_unsigned(character'pos(model(i)), 8));
				n := n + 1;
			end if;
		end loop;

		t(n) := x"20";
		t(n+1) := x"3" & HW_VERSION(7 downto 4);
		t(n+2) := x"2e";
		t(n+3) := x"3" & HW_VERSION(3 downto 0);
		n := n + 4;
		if BOARD_REV /= x"00" then
			t(n) := BOARD_REV;
			n := n + 1;
		end if;
		if BOARD_OPT /= x"00" then
			t(n) := BOARD_OPT;
			n := n + 1;
		end if;

		if BUILD_DATE /= x"00000000" then
			t(n) := x"20";
			for i in 0 to 7 loop
				t(n+1+i) := x"3" & BUILD_DATE(31-4*i downto 28-4*i);
			end loop;
			t(n+9) := x"2d";
			for i in 0 to 3 loop
				t(n+10+i) := x"3" & BUILD_TIME(15-4*i downto 12-4*i);
			end loop;
		end if;
		return t;
	end function id_text;

	-- The two register banks with the text: $e800 = bank number, $e801-$e80e =
	-- 14 characters, $e80f = next bank with text or 0. First bank $fe, second $fd
	type T_ID_ROM is array(0 to 31) of std_logic_vector(7 downto 0);

	function id_rom_init return T_ID_ROM is
		variable t: T_ID_TEXT;
		variable r: T_ID_ROM;
	begin
		t := id_text;
		for i in 0 to 13 loop
			r(1+i) := t(i);
			r(17+i) := t(14+i);
		end loop;
		r(0) := x"fe";
		r(15) := x"fd";
		r(16) := x"fd";
		r(31) := x"00";
		return r;
	end function id_rom_init;

	constant ID_ROM: T_ID_ROM := id_rom_init;

	signal id_a: std_logic_vector(4 downto 0);
	signal id_q: std_logic_vector(7 downto 0);
	-- Keep the ROM apart from the logic behind it, so that the build date only
	-- changes the contents of its LUTs. Otherwise each build would be optimized
	-- and placed differently, with a different timing result.
	attribute KEEP of id_q: signal is "true";

begin
		
	clocky: Clock
	port map (
	   q50m,
	   reset,
	   memclk,
		cp00,
		cp01,
		cp10,
		cp11,
	   clk1m,
	   clk2m,
	   clk4m,
	   c8phi2,
	   c2phi2,
	   cphi2_int,
	   chold,
	   csetup,
	   chandover,
	   ccnt,
	   dotclk,
	   cbus
	);

	dotclk0 <= dotclk(0);
	
	-- shorten bus phi2 a tad bit on write cycles, to keep bus hold time
	-- for slightly slower devices.
	--cphi2 <= cphi2_int and (chold or rwb or not(is_bus));
	-- shorten bus phi2 a bit for all bus cycles, to keep bus hold times.
	-- This is now done inside the clock module from a registered sample of
	-- is_bus (cshort). It was: cphi2 <= cphi2_int and (chold or not(is_bus));
	-- which let glitches of the combinational is_bus decode through to the
	-- CS/A bus clock (VIA timers miscounting, burn-in T1/T2/bogus tests).
	cphi2 <= cphi2_int;
	
	reset <= not(nres);
	
	nirq <= '0' when irq_out = '1' or dac_irq = '1' or i2c_irq = '1' else 'Z';
	
	-- define CPU slots.
	-- mode(1 downto 0): 00=1MHz, 01=2MHz, 10=4MHz, 11=Max speed

	is_cpu_trigger <= '1'	when mode = "11" else
			clk4m	when mode = "10" else
			clk2m	when mode = "01" else
			clk1m;
	
	-- depending on mode, goes high when we have a CPU access pending,
	-- and else low when a CPU access is done
	is_cpu_p: process(reset, q50m, dotclk, is_cpu_trigger, is_cpu, do_cpu, mode, cp01)
	begin
		if (reset = '1') then
			is_cpu <= '0';
		--elsif (rising_edge(q50m) and cp01 = '1') then
		--elsif (falling_edge(q50m) and cp01 = '1') then
		elsif (falling_edge(q50m) and cp10 = '1') then
			if (mode = "11") then
				is_cpu <= '1';
 			elsif (is_cpu_trigger = '1') then
				is_cpu <= '1';
			elsif ((do_cpu = '1' and is_bogus = '0') or is_bus_a = '1') then
				-- CPU cycle done; is_bus_a: end of a CS/A bus cycle, which
				-- must not leave its trigger to the next CPU cycle.
				-- An internal (bogus) cycle that was released early does not
				-- use up a trigger, so the next real cycle does not have to
				-- wait for another one
				is_cpu <= '0';
			end if;
		end if;
	end process;

	-- vreq_cpu requests the next RAM slot for the CPU. It is sampled at the falling
	-- edge of phi2 (cp10).
	-- In the slower modes, a CPU cycle gets its RAM slot at its end: phi2 only falls
	-- at the end of a CPU slot (cpu_slot), as at full speed. So the data is driven
	-- until phi2 falls. The slot that follows is then not for the CPU, as the new
	-- cycle has to wait for its trigger first.
	-- (Before, phi2 fell one slot after the trigger, and the CPU slot was the first
	-- one of the next cycle. The CPU then read the data from the open D lines.)
	vreq_cpu <= is_cpu and not(ext_req)
			and (not((do_cpu and not(is_bogus)) or is_bus_a) or (mode(1) and mode(0)));

	cpu_slot_p: process(reset, q50m)
	begin
		if (reset = '1') then
			cpu_slot <= '0';
		elsif (falling_edge(q50m) and cp10 = '1') then
			cpu_slot <= vreq_cpu;
		end if;
	end process;
	
	-- do_cpu is set when the coming falling edge of memclk should be active for the CPU
	release2_p: process(q50m, reset, cp11) 
	begin
		if (reset = '1') then
			do_cpu <= '0';
			is_bogus <= '0';
		elsif (falling_edge(q50m) and cp11 = '1') then
			is_bogus <= '0';
			if (ext_req = '1') then
				-- another bus master needs the memory: phi2 stays high
				do_cpu <= '0';
			elsif (hide_bogus = '1' and is_valid_cycle = '0'
					and is_bus_a = '0' and mode /= "11") then
				-- release an internal (bogus) cycle at full speed. phi2 is high
				-- here, so VDA/VPA show the cycle that is to be released
				do_cpu <= '1';
				is_bogus <= '1';
			elsif (	(is_bus = '0' 
					and is_cpu = '1' and cpu_slot = '1' and wait_ram = '0' and i2c_wait = '0')
				or (is_bus = '1' 
					and wait_setup = '0' 
					and wait_bus = '0')
				) then
				do_cpu <= '1';
			else
				do_cpu <= '0';
			end if;
		end if;
	end process;
	
	------------------------------------------------------
	-- bus timing

	bus_stat_p: process(reset, q50m, is_bus, chold, csetup, dotclk, cp11, cp00)
	begin
		if (reset = '1') then
			bus_state <= BUS_NONE;
		elsif (rising_edge(q50m) and dotclk(1 downto 0) = "10") then
			if (is_bus = '0') then
				bus_state <= BUS_NONE;
			elsif (csetup = '1') then
				if (is_bus_a = '0') then
					if (bus_ok = '1') then
						bus_state <= BUS_SETUP;
					else
						-- another bus master has the bus
						bus_state <= BUS_WAIT;
					end if;
				else
					bus_state <= BUS_NONE;
				end if;
			elsif (bus_state_d = BUS_SETUP) then
				if (bus_ok = '0') then
					-- bus was given away between setup and cphi2 high: try again
					bus_state <= BUS_WAIT;
				elsif (chold_cpu = '0') then
					-- get away from BUS_SETUP, so CPU clock goes low for actual access at hi/lo transition
					bus_state <= BUS_CPU;
				end if;
			else
				bus_state <= BUS_WAIT;
			end if;
		end if;
			
		if (reset = '1') then
			is_bus_a <= '0';
		elsif (falling_edge(q50m) and cp00 = '1') then
			if (bus_state_d = BUS_SETUP
					and chold_cpu = '0') then
				is_bus_a <= '1';
			else
				is_bus_a <= '0';
			end if;
		end if;
		
		if (falling_edge(q50m) and cp11 = '1') then
			bus_state_d <= bus_state;
		end if;
		
	end process;

	-- RDY of the CS/A bus (HAS_EXT_BUS). It does not go to the CPU: a 65816 repeats
	-- its cycle with a new phi2 cycle when RDY is low, and so would also repeat
	-- accesses to registers in the FPGA. Instead, when RDY is low at the end of a
	-- bus cycle of the CPU, phi2 of the CPU stays high (BUS_SETUP), with all bus
	-- signals unchanged, and the CPU cycle ends with the next cphi2 cycle that has
	-- RDY high. All other CPU cycles do not depend on RDY.
	-- RDY is taken about 85 ns before cphi2 goes low.
	rdy_p: process(reset, q50m)
	begin
		if (reset = '1' or HAS_EXT_BUS = '0') then
			rdy_s <= "11";
			rdy_wait <= '0';
		elsif (falling_edge(q50m)) then
			rdy_s <= rdy_s(0) & rdy;
			if (ccnt = 50) then
				rdy_wait <= not(rdy_s(1));
			end if;
		end if;
	end process;
	-- the built-in I2C master only uses the bus timing
	chold_cpu <= chold or (rdy_wait and not(i2c_sel));

	wait_setup <= '1' when bus_state = BUS_SETUP else '0';
	wait_bus <= '1' when bus_state = BUS_WAIT else '0';
	

	-- Note if we use phi2 without setting it high on waits (and would use RDY instead), 
	-- the I/O timers will always count on 8MHz - which is not what we want (at 1MHz at least)
	phi2_int <= (memclk or not(do_cpu)) and not(ipl) when is_bus_a = '0'
					else not(csetup);
	
	-- Another bus master can access the registers in the FPGA while the CPU is
	-- stopped with phi2 high (ext_p). phi2_reg then has one more low phase that the CPU
	-- and the mapper (bank latch) do not get. Without HAS_EXT_BUS, both are the same.
	ext_phi2_g: if HAS_EXT_BUS = '1' generate
		signal phi2_ext: std_logic;
		attribute keep of phi2_ext: signal is "true";	-- used in the UCF
	begin
		phi2_ext <= (memclk or not(do_cpu or do_ext)) and not(ipl) when is_bus_a = '0'
					else not(csetup);
		phi2_reg <= phi2_ext;
	end generate;
	no_ext_phi2_g: if HAS_EXT_BUS /= '1' generate
		phi2_reg <= phi2_int;
	end generate;

	phi2_out <= phi2_int; -- or wait_bus or wait_setup;
	
	phi2 <= phi2_out;
		
	------------------------------------------------------
	-- CPU memory mapper
	
	rwb_in <= rwb;
	cd_in <= D;
	ca_in <= A;
	-- video RAM read data: upper byte lane for CPU accesses to $28-$2F
	vd_in <= VDH when (HAS_EXT_RAM = '1' and vhi_int = '1') else VD;

	mappy: Mapper
	port map (
	   ca_in(15 downto 8),
      cd_in,
	   reset,
	   phi2_int,
	   vpa,
	   vda,
	   vpb,
	   rwb_in,
	   q50m,
      cfgld_in,
		is_valid_cycle,
	   ma_out,
	   --ma_vout,
	   m_ffsel_out,
	   m_iosel,
		m_iowin,
	   m_memsel,
	   m_vramsel_out,
	   m_framsel_out,
	   hsg_en,
	   m_hsgsel,
	   boot,
	   lowbank,
		hibank,
	   vidblock,
		vsize,
	   wp_rom9,
	   wp_romA,
	   wp_romB,
	   wp_romPET,
	   bus_window_9,
	   bus_window_c,
		bus_win_9_is_io,
		bus_win_c_is_io,
		page9_map,
		--pageA_map,
	   forceb0,
	   screenb0,
		is8296,
		isnocolmap,
		m_dbg_out,
		HAS_EXT_RAM,
		m_ublane
	);

	forceb0 <= '1' when lockb0 = '1' and e = '1' else
		'0';
		
	cfgld_in <= '1' when is8296 = '1' and m_ffsel_out ='1' and ca_in(7 downto 0) = x"F0" else '0';

	-- the registers in the FPGA are selected by the CPU, or by another bus master (ext_p)
	reg_iosel <= ext_io when ext_act = '1' else m_iosel;

	-- internal selects
	-- $e800-$e80b. Note that $e80c-$e80f is now the I2C controller, either
	-- built-in (i2c_sel, with HAS_I2C) or on the CS/A bus
	sel0 		<= '1' when reg_iosel = '1' and ca_in(7 downto 4) = x"0"
					and ((ca_in(3) = '0' or ca_in(2) = '0') or reg_bank_sel /= x"ff")
				else '0';
	i2c_sel		<= '1' when HAS_I2C = '1' and reg_iosel = '1'
					and ca_in(7 downto 2) = "000011" and reg_bank_sel = x"ff"
				else '0';
	dac_sel 	<= '1' when reg_iosel = '1' and ca_in(7 downto 4) = x"3" else '0';
	vid_sel	<= '1' when reg_iosel = '1' and 
							((vis_regmap = '0' and ca_in(7 downto 4) = x"8")
							or (vis_regmap = '1' and ca_in(7) = '1' and not(ca_in(6 downto 5) = "11")))
						else '0';

	nbussel_p: process(reset, memclk)
	begin
		if (reset = '1') then
			niosel_q <= '1';
			nmemsel <= '1';
		elsif (falling_edge(memclk)) then
			niosel_q <= niosel_int
					or i2c_sel	-- built-in, not shown on the bus
					or wait_bus; 
			nmemsel <= nmemsel_int
					or wait_bus;
--	nmemsel <= v_dbg_out; FIXME
	
--			if (niosel_int = '0'
--				and ca_in(7 downto 4) = "0001") then
--				nsel1 <= '0';
--			else
--				nsel1 <= '1';
--			end if;
--
--			if (niosel_int = '0'
--				and ca_in(7 downto 4) = "0010") then
--				nsel2 <= '0';
--			else
--				nsel2 <= '1';
--			end if;
--			
--			if (niosel_int = '0'
--				and ca_in(7 downto 4) = "0100") then
--				nsel4 <= '0';
--			else
--				nsel4 <= '1';
--			end if;
			
		end if;
	end process;
	
	niosel <= niosel_q;

	-- external selects are inverted
	-- Note: this includes the built-in I2C master (i2c_sel). Its CPU cycles keep
	-- the 1 MHz timing of a CS/A bus cycle (is_bus) at any CPU speed, but /IOSEL
	-- and the bus drivers stay inactive. The I2C master takes the register
	-- accesses over into its 18 MHz clock domain, which needs several of its clock
	-- cycles per access; back-to-back accesses at full speed (e.g. 16 bit
	-- loads/stores) would be lost.
	--
	-- While another bus master has the bus (i2c_fast), I2C accesses do not use the
	-- bus timing, because memory accesses of the bus master would then stop the CPU
	-- at the end of each bus cycle. i2c_wait_p keeps them apart instead.
	niosel_int <= --'0' when extio = '1'			-- external I/O
			--else '1' when ioinh = '1'	-- I/O inhibit
			--else 
			'0' when (m_iosel = '1'  
					and sel0 = '0' and vid_sel = '0' and dac_sel = '0')
				or (m_iowin = '1')
			else '1';

	nmemsel_int <= not (m_memsel); -- not for now

	is_bus <= not(niosel_int and nmemsel_int) and not(i2c_fast);

	i2c_fast <= i2c_sel and not(bus_own);

	i2c_wait_p: process(reset, q50m)
	begin
		if (reset = '1') then
			i2c_gap <= (others => '0');
			i2c_seen <= '0';
		elsif (falling_edge(q50m) and cp10 = '1') then
			-- at least 15 slots (1.1 us) after the previous access
			if (i2c_sel = '1' and (do_cpu = '1' or do_ext = '1')) then
				i2c_gap <= "1111";
			elsif (i2c_gap /= "0000") then
				i2c_gap <= i2c_gap - 1;
			end if;
			-- one extra slot for the read data
			i2c_seen <= i2c_fast and not(do_cpu) and not(ext_req);
		end if;
	end process;
	i2c_wait <= '1' when i2c_fast = '1' and (i2c_gap /= "0000" or i2c_seen = '0' or ext_i2c_w = '1') else '0';
	
	-------------
	-- CS/A bus
	
	sync <= vda and vpa;

	be_p: process(reset, memclk)
	begin
		if(reset = '1') then
			be_out_int <= '0';
		elsif (rising_edge(memclk)) then
			be_out_int <= not(
				(niosel_int and nmemsel_int) 
				or i2c_sel
				or wait_bus
				or be_block
				);
		end if;
	end process;
	nbe_out <= not( (be_out_int and bus_own) or ext_ain );
	nbe_dout <= not( (be_out_int and bus_own and phi2_int) or ext_dbuf );
	db_out <= ext_rwb when ext_act = '1' else not(rwb_in);

	------------------------------------------------------
	-- bus handover (HAS_EXT_BUS)
	--
	-- Another bus master pulls /BE on the CS/A bus low (be_in = 1). The bus is
	-- given away only while cphi2 is low, so there never is half a bus cycle: when
	-- /BE goes low while cphi2 is high (or during the last 110 ns of cphi2 low),
	-- this waits until cphi2 is low again. The bus is taken back immediately, with
	-- /IOSEL and /MEMSEL inactive until the next bus cycle of the CPU. Only the
	-- last memory access of the other bus master is completed before (ext_p).
	--
	-- In each direction all drivers are switched off first, then the direction is
	-- changed, and then the control signals are switched on, one qclk each.
	-- Including the synchronization of be_in, the drivers are off 2-3 qclk
	-- (37-56 ns) after /BE goes low; after /BE goes high they are on again
	-- after 4-5 qclk (74-93 ns).
	--
	-- CPU accesses to the bus wait until the bus is back (bus_ok). Everything else
	-- goes on, including the built-in I2C master, which only uses the bus timing.

	bus_own_p: process(reset, q50m)
	begin
		if (falling_edge(q50m)) then
			be_in_s <= be_in_s(0) & be_in;
		end if;

		if (reset = '1' or HAS_EXT_BUS = '0') then
			own_state <= OWN_CPU;
			bus_own <= '1';
			ba_dir <= '1';
			nbe_sel <= '0';
			bus_drv <= '1';
		elsif (falling_edge(q50m)) then
			case (own_state) is
			when OWN_CPU =>
				if (be_in_s(1) = '1' and chandover = '1') then
					own_state <= OWN_OFF1;
					bus_own <= '0';
					nbe_sel <= '1';
				end if;
			when OWN_OFF1 =>
				own_state <= OWN_OFF2;
				ba_dir <= '0';
				bus_drv <= '0';
			when OWN_OFF2 =>
				own_state <= OWN_EXT;
				nbe_sel <= '0';
			when OWN_EXT =>
				if (be_in_s(1) = '0' and ext_req = '0') then
					own_state <= OWN_RET1;
					nbe_sel <= '1';
				end if;
			when OWN_RET1 =>
				own_state <= OWN_RET2;
				ba_dir <= '1';
				bus_drv <= '1';
			when OWN_RET2 =>
				own_state <= OWN_CPU;
				bus_own <= '1';
				nbe_sel <= '0';
			end case;
		end if;
	end process;

	be_block <= be_in and not(HAS_EXT_BUS);	-- boards without handover
	bus_ok <= bus_own;
	-- only shorten cphi2 for bus cycles of the CPU, not for another bus master
	cbus <= is_bus and bus_own;

	------------------------------------------------------
	-- memory access by another bus master (HAS_EXT_BUS)
	--
	-- When /MEMSEL is low in a bus cycle of the other bus master, and a memory is
	-- selected in register bank $fb ($e805), the CPU is stopped with phi2 high,
	-- and switched off the A and D lines. Then the bus address is taken over
	-- from A(11:0) and FA(19:12):
	-- - not in the address window: the CPU goes on after three RAM slots.
	-- - read: the fast RAM is read at once, and the data is on the bus until PHI2
	--   is low. The CPU goes on after that.
	-- - write: the data is taken when PHI2 goes low, and written in the RAM slot
	--   that follows. The CPU goes on after that.
	-- - video RAM write: the data is taken when PHI2 goes low. It is written in the
	--   next slot that the video logic does not need; the CPU goes on at once.
	-- - video RAM read: if the first slot is free, as for the fast RAM.
	-- - The video logic can use up to 32 slots in a row (2.4 us, sprites). If a read
	--   does not get the first slot, or if the previous write still waits at the next
	--   write, RDY of the bus goes low, and the other bus master repeats the cycle.
	--   Data that was read is on the bus in the first cycle with RDY high again.
	--   The CPU goes on while the other bus master waits.
	--   So another bus master must respect RDY in reads and in writes (65C02, 65816).
	-- The current memory map of the CPU does not matter.
	--
	-- When /IOSEL is low, and enabled in $e805 (bit 2), the registers in the FPGA are
	-- accessed in the same way: at $8xx, as the CPU sees them at $e8xx, i.e. with the
	-- current register bank ($e800). The address window is not used.
	-- - other addresses: the CPU goes on after three RAM slots
	-- - read: the FPGA drives D with the register, the data is taken as if it came from
	--   the fast RAM, and phi2_reg goes low at the end of the slot. So a register that
	--   changes when it is read (SPI data, collisions, ...) does so once
	-- - write: phi2_reg goes low at the end of the slot that would write the RAM
	-- - The I2C registers need some time after the last access. If the CPU has just used
	--   them, RDY goes low, as for the video RAM. The CPU cannot use them until the other
	--   bus master has had its turn (ext_i2c_w).
	--
	-- Steps in qclk, "slot" is the start of a RAM slot (cp10):
	--   ccnt = 29        /MEMSEL or /IOSEL seen low
	--   slot = 32 or 34  last phi2 falling edge of the CPU at the latest
	--   slot + 1         CPU off
	--   slot + 3         address transceivers on
	--   slot + 6         address taken, transceivers off (56 ns after on)
	--   slot + 7         A, FA and RWB from the FPGA, or CPU back
	--   slot + 8..12     read: RAM slot
	--   slot + 12        register read: phi2_reg goes low
	--   slot + 7, 8      video RAM or I2C not ready: RDY low (ccnt = 39..42)
	--   slot + 13        read: data on the bus (ccnt = 45 or 47 of 54)
	-- After the end of the bus cycle the CPU is back at ccnt = 3..11.
	-- Timing diagrams are in docs/external-bus-master.adoc.

	ext_match <= '1' when ((ext_addr(19 downto 12) xor ext_start) and ext_size) = x"00"
			else '0';
	ext_vram <= ext_ctl(1) and (not(ext_ctl(0)) or ext_addr(19));
	ext_ma <= (ext_addr(19 downto 12) and not(ext_size)) or (ext_base and ext_size);
	-- in split mode, bus address A19 selects the RAM, and not also the byte lane
	ext_lane <= ext_size(7) and ext_base(7) when ext_ctl(1 downto 0) = "11" else ext_ma(19);
	ext_vaddr <= ext_lane & ext_ma(18 downto 12) & ext_addr(11 downto 0);

	-- the same registers as in sel0, i2c_sel, dac_sel and vid_sel
	ext_i2c <= '1' when HAS_I2C = '1' and ext_addr(7 downto 2) = "000011" and reg_bank_sel = x"ff"
			else '0';
	ext_iomatch <= '1' when ext_addr(11 downto 8) = x"8" and
				((ext_addr(7 downto 4) = x"0" and (HAS_I2C = '1' or ext_addr(3 downto 2) /= "11"
						or reg_bank_sel /= x"ff"))
				or ext_addr(7 downto 4) = x"3"
				or (vis_regmap = '0' and ext_addr(7 downto 4) = x"8")
				or (vis_regmap = '1' and ext_addr(7) = '1' and ext_addr(6 downto 5) /= "11"))
			else '0';

	do_ext_p: process(reset, q50m)
	begin
		if (reset = '1' or HAS_EXT_BUS = '0') then
			do_ext <= '0';
		elsif (falling_edge(q50m)) then
			-- set in the last quarter of the slot, as do_cpu
			if (cp11 = '1') then
				if (ext_io = '1' and (ext_state = EXT_RD_DATA or ext_state = EXT_WR_END)) then
					do_ext <= '1';
				else
					do_ext <= '0';
				end if;
			end if;
		end if;
	end process;

	-- video RAM slots: the write goes first, so reads get the new data. CPU accesses
	-- have a lower priority (v_out_p), so they also get the new data
	ext_vgrant <= (vwr_req or vrd_req) and not(vreq_ipl) and not(vreq_video);

	vwr_p: process(reset, q50m)
	begin
		if (reset = '1' or HAS_EXT_BUS = '0') then
			vwr_req <= '0';
			vwr_addr <= (others => '0');
			vwr_data <= (others => '0');
			vwr_slot <= '0';
		elsif (falling_edge(q50m)) then
			if (cp10 = '1') then
				vwr_slot <= vwr_req and ext_vgrant;
				if (ext_vgrant = '1') then
					vwr_req <= '0';
				end if;
			end if;
			-- the previous write is done here, see EXT_CHECK
			if (ext_state = EXT_WR_DATA and ccnt = 0 and ext_vram = '1' and ext_isio = '0') then
				vwr_req <= '1';
				vwr_addr <= ext_vaddr;
				vwr_data <= cd_in;
			end if;
		end if;
	end process;

	-- like VA_select_d: address and data stay stable for half a qclk after /RAMWE.
	-- The slots of the drawing engine use the same path (VRA_EXT). Its write data is
	-- there one qclk after the start of the slot, i.e. before /RAMWE goes low
	vx_p: process(q50m)
	begin
		if (rising_edge(q50m)) then
			vx_wr <= vwr_slot or gdp_slot_w or hal_slot;
			if (vwr_slot = '1') then
				vx_data <= vwr_data;
				vx_addr <= vwr_addr;
			elsif (hal_slot = '1') then
				vx_data <= hal_data;
				vx_addr <= hal_addr;
			elsif (vrd_slot = '1') then
				vx_data <= gdp_data;
				vx_addr <= vrd_addr;
			else
				vx_data <= gdp_data;
				vx_addr <= gdp_addr;
			end if;
		end if;
	end process;

	rdyout <= not(ext_wait);

	ext_p: process(reset, q50m)
	begin
		if (falling_edge(q50m)) then
			nbmemsel_s <= nbmemsel_in;
			nbiosel_s <= nbiosel_in;
		end if;

		if (reset = '1' or HAS_EXT_BUS = '0') then
			ext_state <= EXT_IDLE;
			ext_req <= '0';
			ext_act <= '0';
			ext_ain <= '0';
			ext_aout <= '0';
			ext_dout <= '0';
			ext_dbuf <= '0';
			ext_ram <= '0';
			ext_wr <= '0';
			ext_rwb <= '1';
			ext_addr <= (others => '0');
			ext_data <= (others => '0');
			ext_wait <= '0';
			ext_isio <= '0';
			ext_io <= '0';
			ext_i2c_w <= '0';
			ext_have <= '0';
			vrd_req <= '0';
			vrd_slot <= '0';
			vrd_addr <= (others => '0');
		elsif (falling_edge(q50m)) then
			-- video RAM read; also goes on while the CPU has its bus back
			if (cp10 = '1') then
				vrd_slot <= '0';
				if (ext_vgrant = '1' and vwr_req = '0') then
					vrd_req <= '0';
					vrd_slot <= '1';
				end if;
				if (vrd_slot = '1') then
					ext_data <= vd_in;
					ext_have <= '1';
				end if;
			end if;
			-- RDY only goes high early in the bus cycle, so it is high in time
			-- before the end of this cycle
			if (ccnt >= 2 and ccnt < 20
					and vwr_req = '0' and vrd_req = '0' and vrd_slot = '0') then
				ext_wait <= '0';
			end if;
			if (own_state /= OWN_EXT) then
				ext_wait <= '0';
				vrd_req <= '0';
				ext_have <= '0';
				ext_i2c_w <= '0';
			end if;

			case (ext_state) is
			when EXT_IDLE =>
				if (own_state = OWN_EXT and be_in_s(1) = '1' and ccnt = 29 and ext_wait = '0') then
					ext_isio <= nbmemsel_s;
					if ((nbmemsel_s = '0' and ext_ctl(1 downto 0) /= "00")
							or (nbmemsel_s = '1' and nbiosel_s = '0' and ext_ctl(2) = '1')) then
						ext_req <= '1';
						ext_state <= EXT_STOP;
					else
						ext_i2c_w <= '0';
					end if;
				end if;
			when EXT_STOP =>
				-- do_cpu goes low here, so phi2 is and stays high
				if (cp11 = '1') then
					ext_state <= EXT_OFF;
				end if;
			when EXT_OFF =>
				if (cp00 = '1') then
					ext_act <= '1';
					ext_state <= EXT_ON;
				end if;
			when EXT_ON =>
				if (cp11 = '1') then
					ext_ain <= '1';
					ext_state <= EXT_TAKE;
				end if;
			when EXT_TAKE =>
				if (cp01 = '1') then
					ext_addr <= fa_in & A(11 downto 0);
					ext_rwb <= brwb_in;
					ext_ain <= '0';
					ext_state <= EXT_CHECK;
				end if;
			when EXT_CHECK =>
				-- always at cp11
				ext_have <= '0';
				ext_i2c_w <= '0';
				if ((ext_isio = '0' and ext_match = '0') or (ext_isio = '1' and ext_iomatch = '0')) then
					-- the CPU can get the next RAM slot
					ext_act <= '0';
					ext_req <= '0';
					ext_state <= EXT_IDLE;
				else
					ext_aout <= '1';
					if (ext_isio = '1') then
						if (ext_i2c = '1' and i2c_gap > 8) then
							-- less than 7 slots (520 ns) after the last access: repeat
							ext_wait <= '1';
							ext_i2c_w <= '1';
							ext_state <= EXT_FREE;
						elsif (ext_rwb = '1') then
							ext_state <= EXT_RD_SLOT;
						else
							ext_dbuf <= '1';
							ext_state <= EXT_WR_DATA;
						end if;
					elsif (ext_rwb = '1' and ext_vram = '1') then
						if (ext_have = '1' and vrd_addr = ext_vaddr) then
							-- repeated cycle, after RDY was low
							ext_state <= EXT_RD_OUT;
						else
							vrd_req <= '1';
							vrd_addr <= ext_vaddr;
							ext_state <= EXT_VRD_SLOT;
						end if;
					elsif (ext_vram = '1' and vwr_req = '1') then
						-- write, but the previous one still waits: repeat
						ext_wait <= '1';
						ext_state <= EXT_FREE;
					elsif (ext_rwb = '1') then
						ext_ram <= '1';
						ext_state <= EXT_RD_SLOT;
					else
						ext_dbuf <= '1';
						ext_state <= EXT_WR_DATA;
					end if;
				end if;
			when EXT_RD_SLOT =>
				if (cp10 = '1') then
					ext_ram <= '0';
					ext_io <= ext_isio;	-- the address is stable now
					ext_state <= EXT_RD_DATA;
				end if;
			when EXT_RD_DATA =>
				if (cp10 = '1') then
					ext_data <= cd_in;
					ext_state <= EXT_RD_OUT;
				end if;
			when EXT_RD_OUT =>
				ext_have <= '0';
				ext_io <= '0';
				ext_dout <= '1';
				ext_dbuf <= '1';
				ext_state <= EXT_RD_HOLD;
			when EXT_RD_HOLD =>
				-- 37 ns hold time for the other bus master
				if (ccnt = 2) then
					ext_dbuf <= '0';
					ext_state <= EXT_FREE;
				end if;
			when EXT_VRD_SLOT =>
				if (cp10 = '1') then
					if (ext_vgrant = '1' and vwr_req = '0') then
						ext_state <= EXT_VRD_DATA;
					else
						-- the bus master has to wait, the CPU can go on
						ext_wait <= '1';
						ext_state <= EXT_FREE;
					end if;
				end if;
			when EXT_VRD_DATA =>
				if (cp10 = '1') then
					ext_state <= EXT_RD_OUT;
				end if;
			when EXT_WR_DATA =>
				if (ccnt = 0) then
					ext_data <= cd_in;
					ext_dbuf <= '0';
					if (ext_isio = '1') then
						ext_state <= EXT_WR_SLOT;
					elsif (ext_vram = '1') then
						-- vwr_p takes it from here
						ext_state <= EXT_FREE;
					else
						ext_ram <= '1';
						ext_state <= EXT_WR_SLOT;
					end if;
				end if;
			when EXT_WR_SLOT =>
				if (cp10 = '1') then
					ext_ram <= '0';
					ext_dout <= '1';
					ext_wr <= '1';
					ext_io <= ext_isio;
					ext_state <= EXT_WR_END;
				end if;
			when EXT_WR_END =>
				-- end of the RAM slot; address and data are held one qclk longer
				if (cp10 = '1') then
					ext_state <= EXT_FREE;
				end if;
			when EXT_FREE =>
				ext_aout <= '0';
				ext_dout <= '0';
				ext_wr <= '0';
				ext_io <= '0';
				ext_state <= EXT_CPU;
			when EXT_CPU =>
				-- the CPU can get the next RAM slot
				if (cp11 = '1') then
					ext_act <= '0';
					ext_req <= '0';
					ext_state <= EXT_IDLE;
				end if;
			end case;
		end if;
	end process;
	
	fa_z <= ext_act and not(ext_aout);
	
	------------------------------------------------------
	-- video
	--
	viccy: Video
	generic map (
		NUM_SPRITES => NUM_SPRITES,
		HAS_GDP => HAS_GDP,
		HAL_BLOCK => HAL_BASE(15 downto 13)
	)
	port map (
		va_out,
		cd_in, 
		vd_in,
		vd_out,
		phi2_reg,
		dispen,
		vsync,
		hsync,
		pet_vsync,
		vis_enable,
		vis_80_in,
		vgraphic,
		hal_en,
		vid_sel,
		ca_in(6 downto 0),
		rwb_in,
		vis_regmap,
		q50m,		-- Q clock (50MHz)
		dotclk,	-- pixel clock, 25MHz
		vid_fetch,
		vreq_video,
		v_out,
		irq_out,
		v_dbg_out,
		reset,
		gdp_sel,
		gdp_rs,
		gdp_dout,
		gdp_irq,
		gdp_irq_clr,
		vid_vblank,
		hsg_disp,
		gdp_256,
		hsg_vbase,
		vid_ext
	);

	vgraphic <= not(graphic);
	
	pxl_out <= v_out;

	------------------------------------------------------
	-- EF936x drawing engine
	--
	-- Video RAM slots: after video, bus master and DAC, but before the CPU. At full
	-- speed, the CPU requests every slot before its address is known, so it would never
	-- leave one to the engine. A CPU cycle that does not use the video RAM goes on
	-- during a slot of the engine. When it needs the video RAM, it waits (wait_ram),
	-- and gets the next slot, or the one after that when the engine has read a byte
	-- and has to write it back (gdp_lock). This way the CPU cannot write to the same byte
	-- in between. At 1-4 MHz, vreq_cpu is only set when the CPU needs its slot.
	--
	-- The registers of the chip are also at $AF70-$AF7F, see the HSG card below.

	------------------------------------------------------
	-- HAL PCG-6500 programmable character generator, see HalPcg.vhd.
	-- Watches the CPU writes to the user port VIA (the real one is on the PET
	-- board), and writes the characters into the copy of the character set at
	-- HAL_BASE. Its video RAM writes use the path of the drawing engine (vx_p),
	-- with the lowest priority before the CPU: not while the drawing engine
	-- wants the slot, and never between its read and write back (gdp_lock).

	hal_via_wr <= '1' when reg_iosel = '1' and ca_in(7 downto 4) = x"4" and rwb_in = '0'
			else '0';

	hal_vgrant <= hal_req and not(vreq_ipl) and not(vreq_video) and not(ext_vgrant) and not(vreq_dac)
			and not(gdp_vgrant) and not(gdp_lock) and not(vreq_cpu and wait_ram);

	hal_c: HalPcg
	generic map (
		BASE => HAL_BASE,
		EXT_PA => USERPORT_VIA = 1
	)
	port map (
		phi2 => phi2_reg,
		en => hal_en,
		via_wr => hal_via_wr,
		regsel => ca_in(3 downto 0),
		din => D,
		pa_in => uvia_pa,
		qclk => q50m,
		slot_ce => cp10,
		grant => hal_vgrant,
		req => hal_req,
		wr => hal_slot,
		addr => hal_addr,
		data => hal_data,
		reset => reset
	);

	gdp_g: if HAS_GDP = '1' generate

		gdp_vgrant <= gdp_req and not(vreq_ipl) and not(vreq_video) and not(ext_vgrant) and not(vreq_dac)
				and (gdp_lock or not(vreq_cpu and wait_ram));

		gdp_slot_p: process(reset, q50m)
		begin
			if (reset = '1') then
				gdp_slot_w <= '0';
			elsif (falling_edge(q50m) and cp10 = '1') then
				gdp_slot_w <= gdp_vgrant and gdp_we;
			end if;
		end process;

		gdp_comp: EF936x
		generic map (
			HAS_EXT_RAM => HAS_EXT_RAM
		)
		port map (
			phi2 => phi2_reg,
			sel => gdp_csel,
			rs => gdp_crs,
			rwb => rwb_in,
			din => cd_in,
			dout => gdp_dout,
			irq => gdp_irq,
			irq_clr => gdp_irq_clr,
			qclk => q50m,
			dotclk => dotclk(1 downto 0),
			vblank => vid_vblank,
			mem_req => gdp_req,
			mem_we => gdp_we,
			mem_lock => gdp_lock,
			mem_gnt => gdp_vgrant,
			mem_addr => gdp_addr,
			mem_dout => gdp_data,
			mem_din => vd_in,
			hsg_xor => hsg_xor,
			hsg_page => hsg_epage_g,
			o_base => gdp_base,
			o_bank => gdp_bank,
			o_256 => gdp_256,
			o_data => gdp_rdata,
			reset => reset
		);
	end generate;

	no_gdp_g: if HAS_GDP /= '1' generate
		gdp_dout <= (others => '0');
		gdp_irq <= '0';
		gdp_req <= '0';
		gdp_we <= '0';
		gdp_lock <= '0';
		gdp_addr <= (others => '0');
		gdp_data <= (others => '0');
		gdp_vgrant <= '0';
		gdp_slot_w <= '0';
		gdp_base <= (others => '0');
		gdp_bank <= (others => '0');
		gdp_256 <= '0';
		gdp_rdata <= (others => '0');
	end generate;

	------------------------------------------------------
	-- HSG card (High Speed Graphics for the CBM 8032), with the drawing engine
	--
	-- With hsg_en, the page $AFxx in bank 0 are the registers of the card:
	--   $AF00-$AF0F  mode register, write only
	--   $AF10-$AF1F  bit 0: light pen contact, always 0
	--   $AF20-$AF3F  byte read by command $0F, inverted. The leftmost pixel is in bit 0
	--   $AF70-$AF7F  EF9365 / EF9366
	-- Note: this is how the ROM of the card (324381-01b) uses them. The manual has other
	-- numbers for some of the mode register bits, and $AF30 for the data byte.
	-- Where the bitmap is, and which of the two chips it is, is set with r80-r85.

	hsg_sel <= m_hsgsel and not(ext_act);

	gdp_csel <= gdp_sel or (hsg_sel and To_Std_Logic(ca_in(7 downto 4) = x"7"));
	gdp_crs <= '0' & ca_in(3 downto 0) when hsg_sel = '1' else gdp_rs;

	-- there is only a second page with 512x256
	hsg_epage_g <= hsg_epage and gdp_256;
	hsg_vbase(7) <= gdp_base(7);
	hsg_vbase(6) <= gdp_base(6) xor (hsg_dpage and gdp_256);
	hsg_vbase(5 downto 0) <= gdp_base(5 downto 0);

	hsg_rd_p: process(ca_in, gdp_dout, gdp_rdata)
	begin
		hsg_dout <= (others => '0');
		if (ca_in(7 downto 4) = x"7") then
			hsg_dout <= gdp_dout;
		elsif (ca_in(7 downto 5) = "001") then
			for i in 0 to 7 loop
				hsg_dout(i) <= not(gdp_rdata(7 - i));
			end loop;
		end if;
	end process;

	hsg_p: process(reset, phi2_reg)
	begin
		if (reset = '1') then
			hsg_en <= '0';
			hal_en <= '0';
			hsg_epage <= '0';
			hsg_xor <= '0';
			hsg_disp <= '0';
			hsg_dpage <= '0';
		elsif (falling_edge(phi2_reg)) then
			if (sel0 = '1' and rwb_in = '0' and reg_bank_sel = x"fc" and ca_in(3 downto 0) = x"1") then
				-- also resets the mode register, so the display is back to normal
				hsg_en <= D(0) and HAS_GDP;
				hal_en <= D(1) and HAS_GDP;
				hsg_epage <= '0';
				hsg_xor <= '0';
				hsg_disp <= '0';
				hsg_dpage <= '0';
			elsif (hsg_sel = '1' and rwb_in = '0' and ca_in(7 downto 4) = x"0") then
				hsg_epage <= D(1);
				hsg_xor <= D(2);
				hsg_disp <= D(3);
				hsg_dpage <= D(4);
			end if;
		end if;
	end process;

	------------------------------------------------------
	-- DAC interface

	-- DMA sound ($e830-$e83f). The instance name is used in the .ucf files
	snd_dma: AudioDma
	generic map (
		FS_HZ  => 48000,	-- as the mixer
		INTERP => AUDIO_INTERP = 1
	)
	port map (
		phi2_reg,
		dac_sel,
		rwb_in,
		ca_in(3 downto 0),
		cd_in,
		dac_dout,
		dac_irq, 
		
		q50m,
		dotclk(1 downto 0),
		vd_in,

		dac_dma_req,
		dac_dma_ack,
		dac_dma_addr,

		mix_stb,	-- the mixer has taken the samples

		snd_dma_l,
		snd_dma_r,

		reset
	);

	------------------------------------------------------
	-- shadow copy of the user port VIA (USERPORT_VIA = 1)
	--
	-- The real VIA is on the PET board on the CS/A bus (cbmio/petio, the same
	-- via6522.vhd). The copy here is clocked with the same bus phi2 (cphi2) and
	-- sees the same accesses: /IOSEL as on the bus (niosel_q), $x840-$x84f,
	-- reads and writes (reads matter: they start the shift register and clear
	-- flags). So its registers, timers and shift register run in step with the
	-- real chip, and its outputs are the levels on the real pins, as far as the
	-- VIA itself drives them: port A for the HAL emulation, CB2 for the sound.
	--
	-- Not seen: accesses of another bus master, and the inputs of the real
	-- chip (port B, CA1, CB1 from outside). Inputs are high here, as with the
	-- pull-ups; this only matters for an external shift clock on CB1 or for
	-- timer 2 counting PB6 pulses, which programs do not use for sound.

	uvia_g: if USERPORT_VIA = 1 generate

		uvia_sel <= '1' when niosel_q = '0' and ca_in(11 downto 4) = x"84" else '0';
		uvia_wen <= uvia_sel and not(rwb_in);
		uvia_ren <= uvia_sel and rwb_in;

		-- The CPU cycle (address, data, /IOSEL) ends 2 qclk after the bus phi2
		-- goes low (cshort), so one qclk later is still inside it
		uvia_phi2_p: process(q50m)
		begin
			if (falling_edge(q50m)) then
				uvia_phi2 <= cphi2_int;
			end if;
		end process;

		uvia_c: via6522
		port map (
			phi2 => uvia_phi2,
			reset => reset,
			addr => ca_in(3 downto 0),
			wen => uvia_wen,
			ren => uvia_ren,
			data_in => D,
			data_out => open,
			port_a_o => uvia_pa_o,
			port_a_t => uvia_pa_t,
			port_a_i => uvia_pa,
			port_b_o => open,
			port_b_t => open,
			port_b_i => (others => '1'),
			ca1_i => '1',
			ca2_o => open,
			ca2_i => '1',
			ca2_t => open,
			cb1_o => uvia_cb1_o,
			cb1_i => uvia_cb1,
			cb1_t => uvia_cb1_t,
			cb2_o => uvia_cb2_o,
			cb2_i => uvia_cb2,
			cb2_t => uvia_cb2_t,
			irq => open
		);

		-- pin levels: driven by the VIA, or high (pull-up)
		uvia_pa <= uvia_pa_o or not(uvia_pa_t);
		uvia_cb1 <= uvia_cb1_o or not(uvia_cb1_t);
		uvia_cb2 <= uvia_cb2_o or not(uvia_cb2_t);

		-- PET beeper: CB2 as a sound source, see AudioBeep.vhd
		snd_beep_c: AudioBeep
		generic map (
			PERIOD => 1125,		-- 54 MHz / 48 kHz
			AMPL => 16384
		)
		port map (
			qclk => q50m,
			cb2 => uvia_cb2,
			tick => mix_stb,
			beep => snd_beep,
			reset => reset
		);
	end generate;

	no_uvia_g: if USERPORT_VIA /= 1 generate
		uvia_pa <= (others => '1');
		snd_beep <= (others => '0');
	end generate;

	-- future sound sources
	snd_sid_l <= (others => '0');
	snd_sid_r <= (others => '0');

	-- mixer, with its volume registers in register bank $fa ($e801-$e80f)
	mix_sel <= '1' when sel0 = '1' and reg_bank_sel = x"fa" else '0';

	snd_mix: AudioMixer
	generic map (
		CLK_HZ   => 54000000,	-- q50m
		FS_HZ    => 48000,
		OUT_TYPE => AUDIO_DAC
	)
	port map (
		phi2_reg,
		mix_sel,
		rwb_in,
		ca_in(3 downto 0),
		cd_in,
		mix_dout,

		q50m,

		snd_dma_l,
		snd_dma_r,
		snd_beep,
		snd_sid_l,
		snd_sid_r,

		mix_l,
		mix_r,
		mix_stb,

		reset
	);

	-- mix_l / mix_r / mix_stb is the sound output (48 kHz); it can also go
	-- to HDMI. The output stage for the DAC chip on the board:

	snd_out_8: if AUDIO_DAC = 0 generate
		snd_out: AudioOutMCP48
		generic map (
			BITS    => 8,		-- MCP4802
			DITHER  => true,
			SCK_DIV => 8,
			DROOP   => AUDIO_DROOP,
			SOFT_START => AUDIO_SOFT = 1
		)
		port map (
			q50m,
			mix_l,
			mix_r,
			mix_stb,
			spi_naudio,
			spi_aclk,
			spi_amosi,
			nldac,
			reset
		);
	end generate;

	snd_out_12: if AUDIO_DAC = 1 generate
		snd_out: AudioOutMCP48
		generic map (
			BITS    => 12,		-- MCP4822
			DITHER  => true,
			SCK_DIV => 8,
			DROOP   => AUDIO_DROOP,
			SOFT_START => AUDIO_SOFT = 1
		)
		port map (
			q50m,
			mix_l,
			mix_r,
			mix_stb,
			spi_naudio,
			spi_aclk,
			spi_amosi,
			nldac,
			reset
		);
	end generate;

	-- AUDIO_DAC = 2: I2S output stage (e.g. PCM5102A) with the same inputs
	-- mix_l, mix_r, mix_stb; /CS = LRCK, SCK = BCK, MOSI = DIN, /LDAC = SCK
	-- (system clock) or unused. Not there yet.
	
	------------------------------------------------------
	-- I2C master at $e80c-$e80f (only when register bank select = $ff), and
	-- behind it an I2C switch (TCA9548A model, I2C address $70) with 4 busses

	i2c_g: if HAS_I2C = '1' generate

		-- The core converts its timing registers for an 18.432 MHz clock. With
		-- 54 MHz / 3 = 18 MHz all I2C times are 2.4% longer, i.e. on the safe side.
		i2c_clk_p: process(q50m)
		begin
			if (rising_edge(q50m)) then
				i2c_clk <= '0';
				if (i2c_div = "10") then
					i2c_div <= "00";
					i2c_clk <= '1';
				else
					i2c_div <= i2c_div + 1;
				end if;
			end if;
		end process;

		i2c_comp: pca9665_core
		port map (
			clk => i2c_clk,
			phi2 => phi2_reg,
			nres => nres,
			sel => i2c_sel,
			rwb => rwb_in,
			addr => ca_in(1 downto 0),
			data_in => cd_in,
			data_out => i2c_dout,
			irq => i2c_irq,
			scl_i => i2c_m_scl,
			sda_i => i2c_m_sda,
			scl_pull => i2c_m_scl_low,
			sda_pull => i2c_m_sda_low,
			swrst => open	-- does not reset the switch, as with an external one
		);

		-- Writing 1 to $e807 bit 4 resets the switch: when a device on a connected
		-- bus holds a line low, the switch cannot be reached by I2C.
		i2c_srst_p: process(i2c_clk)
		begin
			if (rising_edge(i2c_clk)) then
				i2c_rst_sync <= i2c_rst_sync(0) & i2c_rst;
				i2c_srst <= i2c_rst_sync(1);
			end if;
		end process;

		i2c_sw: tca9548a
		generic map (
			NUM_BUS => 4,
			ADDR => "1110000"
		)
		port map (
			clk => i2c_clk,
			nres => nres,
			srst => i2c_srst,
			up_scl_low => i2c_m_scl_low,
			up_sda_low => i2c_m_sda_low,
			up_scl => i2c_m_scl,
			up_sda => i2c_m_sda,
			scl_in => i2c_scl,
			sda_in => i2c_sda,
			scl_low => i2c_scl_low,
			sda_low => i2c_sda_low
		);

		i2c_pins_g: for i in 0 to 3 generate
			i2c_scl(i) <= '0' when i2c_scl_low(i) = '1' else 'Z';
			i2c_sda(i) <= '0' when i2c_sda_low(i) = '1' else 'Z';
		end generate;
	end generate;

	no_i2c_g: if HAS_I2C /= '1' generate
		i2c_dout <= (others => '0');
		i2c_irq <= '0';
		i2c_scl <= (others => 'Z');
		i2c_sda <= (others => 'Z');
	end generate;

	-- I2C switch reset pulse: 64 qclk cycles, i.e. 21 cycles of i2c_clk. The first
	-- register works on the falling edge, a full qclk after the falling edge
	-- that phi2 is made from.
	i2c_rst_p: process(q50m, reset)
	begin
		if (reset = '1') then
			i2c_rst_s <= "000";
			i2c_rst_cnt <= (others => '0');
			i2c_rst <= '1';
		elsif (falling_edge(q50m)) then
			i2c_rst_s <= i2c_rst_s(1 downto 0) & i2c_rst_tgl;
			if (i2c_rst_s(2) /= i2c_rst_s(1)) then
				i2c_rst_cnt <= (others => '0');
				i2c_rst <= '1';
			elsif (i2c_rst_cnt = "111111") then
				i2c_rst <= '0';
			else
				i2c_rst_cnt <= i2c_rst_cnt + 1;
			end if;
		end if;
	end process;

	ni2c_rst <= '0' when i2c_rst = '1' else 'Z';

	reg_dout <= i2c_dout when i2c_sel = '1' else s0_d;

	------------------------------------------------------
	-- SPI interface
	
	spi_comp: SPI
	port map (
	   phi2_reg,
	   cd_in,
	   spi_dout,
	   ca_in(1 downto 0),
	   rwb_in,
	   spi_cs,
	   spi_in,
	   spi_outx,
	   spi_clkx,
	   spi_sel,
	   memclk,		-- dotclk(1)
		spi_slowclk,	-- slow clock
		
	   ipl_is_load,
	   reset
	);

	--spi_slowclk <= dotclk(2);
	spi_slowclk <= clk1m;
	
	-- CPU access to SPI registers $e808-$e80a (only when register bank select = $ff);
	-- $e80b is the high 32k bank register
	spi_cs <= To_Std_Logic(sel0 = '1' and ca_in(3) = '1' and ca_in(2) = '0'
				and ca_in(1 downto 0) /= "11" and reg_bank_sel = x"ff");
	
	-- SPI serial data in - shared except IN3 for SD card
	spi_in <= spi_in3 when spi_sel = "011" else
			spi_in1;
	
	-- SPI serial data out
	spi_out <= ipl_out	when ipl_is_flash = '1' 	else
		spi_outx;
		
	-- SPI serial clock
	spi_clk <= ipl_cnt(0)	when ipl_is_flash = '1' else
		spi_clkx;
	
	spi_sela <= '1' 	when reset = '1' else
				'1' 	when ipl_is_flash = '1' else
				spi_sel(0);
				
	spi_selb <= '1'	when reset = '1' else
				'0'	when ipl_is_flash = '1' else
				spi_sel(1);
				
	spi_selc <= '1' 	when reset = '1' else
				'0' 	when ipl_is_flash = '1' else
				spi_sel(2);
	
	
	------------------------------------------------------
	-- control registers
	
	Ctrl_P: process(sel0, phi2_reg, rwb_in, reset, ca_in, D, reg_bank_sel)
	begin
		if (reset = '1') then
			vis_80_in <= '0';
			vis_enable <= '1';
			mode <= "00";
			screenb0 <= '1';
			isnocolmap <= '0';
			vsize <= "10";	-- 4k
			wp_rom9 <= '0';
			wp_romA <= '0';
			wp_romPET <= '0';
			is8296 <= '0';
			lowbank <= (others => '0');
			hibank <= x"01";
			vidblock <= "010";
			is_user_reg <= '0';
			boot <= not(HAS_CPU_NBE);
			lockb0 <= '0';
			bus_window_c <= '0';
			bus_window_9 <= '0';
			bus_win_c_is_io <= '0';
			bus_win_9_is_io <= '0';
			page9_map <= "00001001";
			--pageA_map <= "00001010";
			hide_bogus <= '0';
			hdmi_on <= '0';
			i2c_rst_tgl <= '0';
			reg_bank_sel <= x"e8";
			ext_size <= (others => '0');
			ext_start <= (others => '0');
			ext_base <= (others => '0');
			ext_ctl <= (others => '0');
		elsif (falling_edge(phi2_reg) and sel0='1' and rwb_in='0') then
			if (ca_in(3 downto 0) = x"0") then
				-- register bank select: only $e8, $00, $fa, $fd, $fe, $ff are valid values,
				-- $fb on boards with HAS_EXT_BUS, and $fc with HAS_GDP (see hsg_p).
				-- $fa is the audio mixer (see snd_mix)
				if (D = x"e8" or D = x"00" or D = x"fa" or D = x"fd" or D = x"fe" or D = x"ff"
						or (D = x"fb" and HAS_EXT_BUS = '1')
						or (D = x"fc" and HAS_GDP = '1')) then
					reg_bank_sel <= D;
				end if;
			elsif (reg_bank_sel = x"fb" and HAS_EXT_BUS = '1') then
				-- memory window for other bus masters
				case (ca_in(3 downto 0)) is
				when x"1" =>
					ext_size <= D;
				when x"2" =>
					ext_start <= D;
				when x"3" =>
					ext_base <= D;
				when x"5" =>
					ext_ctl <= D(2 downto 0);
				when others =>
					null;
				end case;
			elsif (ca_in(3 downto 0) = x"B" and reg_bank_sel = x"ff") then
				-- $E80B: high 32k bank, CPU address bits 22-15 of the 32k page
				-- mapped to $8000-$ffff of bank 0 (same values as $e802)
				hibank <= D;
			elsif (ca_in(3) = '0' and reg_bank_sel = x"ff") then
				-- Write to $E801-$E807, only when register bank is $ff
				case (ca_in(2 downto 0)) is
				when "001" =>
					-- memory map controls
					lockb0 <= D(0);
					boot <= D(1);
					is8296 <= D(3);
					wp_rom9 <= D(4);
					wp_romA <= D(5);
					wp_romB <= D(6);
					wp_romPET <= D(7);
				when "010" =>
					-- bank controls
					lowbank <= D;
				when "011" =>
					-- speed controls
					mode(1 downto 0) <= D(1 downto 0); -- speed bits
					hide_bogus <= D(7);
				when "100" =>
					-- bus controls
					bus_window_9 <= D(0);
					bus_window_c <= D(1);
					bus_win_9_is_io <= D(2);
					bus_win_c_is_io <= D(3);
				when "101" =>
					-- video bank controls
					vidblock <= D(2 downto 0);
				when "110" =>
					-- page 9 map
					page9_map <= D;
				when "111" =>
					-- video controls
					hdmi_on <= D(0);
					vis_80_in <= D(1);
					screenb0 <= not(D(2));
					isnocolmap <= D(3);
					if (D(4) = '1') then
						i2c_rst_tgl <= not(i2c_rst_tgl);	-- reset I2C switch
					end if;
					vsize <= D(6 downto 5);
					vis_enable <= not(D(7));
				when others =>
					null;
				end case;
			end if;
		end if;
	end process;

	hpd_p: process(q50m)
	begin
		if (rising_edge(q50m)) then
			hpd_s <= hpd_s(0) & hdmi_hpd;
		end if;
	end process;

	id_a <= reg_bank_sel(0) & ca_in(3 downto 0);		-- 0 = bank $fe, 1 = bank $fd
	id_q <= ID_ROM(to_integer(unsigned(id_a)));

	Ctrl_Rd: process(sel0, phi2_reg, rwb_in, reset, ca_in, D, reg_bank_sel,
		vis_80_in, screenb0, isnocolmap, vis_enable, lockb0, boot, is8296, 
		wp_rom9, wp_roma, wp_romb, wp_rompet, lowbank, hibank, mode,
		bus_window_9, bus_window_c, bus_win_9_is_io, bus_win_c_is_io,
		vidblock, page9_map, hdmi_on, vsize, hpd_s, --, pageA_map
		ext_size, ext_start, ext_base, ext_ctl, hsg_en, id_q, mix_dout
	)
	begin

		s0_d <= (others => '0');

		if (sel0='1' and rwb_in='1') then
			if (reg_bank_sel = x"ff") then
				-- Bank $ff: legacy register access at $E800-$E807
				if (ca_in(3) = '0') then
					case (ca_in(2 downto 0)) is
					when "000" =>
						-- register bank select
						s0_d <= reg_bank_sel;
					when "001" =>
						-- memory map controls
						s0_d(0) <= lockb0;
						s0_d(1) <= boot;
						s0_d(3) <= is8296;
						s0_d(4) <= wp_rom9;
						s0_d(5) <= wp_romA;
						s0_d(6) <= wp_romB;
						s0_d(7) <= wp_romPET;
					when "010" =>
						-- bank controls
						s0_d <= lowbank;
					when "011" =>
						-- speed controls
						s0_d(1 downto 0) <= mode(1 downto 0); -- speed bits
						s0_d(7) <= hide_bogus;
					when "100" =>
						-- bus controls
						s0_d(0) <= bus_window_9;
						s0_d(1) <= bus_window_c;
						s0_d(2) <= bus_win_9_is_io;
						s0_d(3) <= bus_win_c_is_io;
					when "101" =>
						-- video bank controls
						s0_d(2 downto 0) <= vidblock;
					when "110" =>
						-- page 9 map
						s0_d <= page9_map;
					when "111" =>
						-- video controls
						s0_d(0) <= hdmi_on;
						s0_d(1) <= vis_80_in;
						s0_d(2) <= not(screenb0);
						s0_d(3) <= isnocolmap;
						s0_d(4) <= hpd_s(1);	-- write: reset I2C switch
						s0_d(6 downto 5) <= vsize;
						s0_d(7) <= not(vis_enable);
					when others =>
						s0_d <= (others => '0');
					end case;
				elsif (ca_in(2 downto 0) = "011") then
					-- $E80B: high 32k bank
					s0_d <= hibank;
				end if;
			elsif (reg_bank_sel = x"e8") then
				-- Bank $e8: return $e8 for the whole $e800-$e80f range
				s0_d <= x"e8";
			elsif (reg_bank_sel = x"fe" or reg_bank_sel = x"fd") then
				-- Banks $fe and $fd: readable identification
				s0_d <= id_q;
			elsif (reg_bank_sel = x"fb" and HAS_EXT_BUS = '1') then
				-- Bank $fb: memory window for other bus masters
				case (ca_in(3 downto 0)) is
				when x"0" => s0_d <= x"fb";         -- register bank select
				when x"1" => s0_d <= ext_size;      -- compared bits of A12-A19
				when x"2" => s0_d <= ext_start;     -- bus address A12-A19
				when x"3" => s0_d <= ext_base;      -- internal address A12-A19
				when x"5" => s0_d(2 downto 0) <= ext_ctl;
				when others => s0_d <= (others => '0');	-- $e804: reserved for A16-A23
				end case;
			elsif (reg_bank_sel = x"fc" and HAS_GDP = '1') then
				-- Bank $fc: hardware extensions
				if (ca_in(3 downto 0) = x"0") then
					s0_d <= x"fc";
				elsif (ca_in(3 downto 0) = x"1") then
					s0_d(0) <= hsg_en;		-- HSG card
					s0_d(1) <= hal_en;		-- HAL PCG-6500
				end if;
			elsif (reg_bank_sel = x"fa") then
				-- Bank $fa: audio mixer
				s0_d <= mix_dout;
			elsif (reg_bank_sel = x"00") then
				-- Bank $00: $e800 = $00; $e801-$e80f = hardware info
				case (ca_in(3 downto 0)) is
				when x"0" => s0_d <= x"00";         -- register bank select
				when x"1" => s0_d <= x"e2";         -- format byte
				when x"2" => s0_d <= HWID_L;        -- hardware identifier low
				when x"3" => s0_d <= HWID_H;        -- hardware identifier high
				when x"4" => s0_d <= HW_VERSION;    -- board version, major / minor nibble
				when x"5" => s0_d(0) <= HAS_GDP;    -- feature version: 1 = has HSG
				when x"f" => s0_d <= x"fe";         -- first bank with the readable identification
				when others => s0_d <= (others => '0');
				end case;
			end if;
		end if;
	end process;

	hdmi_mode <= hdmi_on;

	v_out_p: process(q50m, memclk, nvramsel_int, nframsel_int, ipl, reset,
			vid_fetch, m_vramsel_out, dac_dma_req, is_cpu, is_cpu_trigger)
	begin
		
		nvramsel <= nvramsel_int;
		nframsel <= nframsel_int;
		
		vreq_dac <= dac_dma_req;
		
		if (reset = '1') then
			VA_select <= VRA_NONE;
			FA_select <= FRA_NONE;
			vhi_int <= '0';
			fhi_int <= '0';
		elsif (falling_edge(q50m)) then 
			if (cp10 = '1') then
				-- at end of previous cycle we determine which type we have
				if (vreq_ipl = '1') then
					VA_select <= VRA_IPL;
				elsif (vreq_video = '1') then
					VA_select <= VRA_VIDEO;
				elsif (ext_vgrant = '1') then
					VA_select <= VRA_EXT;
				elsif (vreq_dac = '1') then
					VA_select <= VRA_DAC;
				elsif (gdp_vgrant = '1') then
					VA_select <= VRA_EXT;
				elsif (hal_vgrant = '1') then
					VA_select <= VRA_EXT;
				elsif (vreq_cpu = '1') then
					-- potential CPU access (depending on vramsel)
					VA_select <= VRA_CPU;
				else
					VA_select <= VRA_NONE; 
				end if;
				
				if (vreq_ipl = '1' and HAS_CPU_NBE = '1') then
					FA_select <= FRA_IPL;
				elsif (vreq_cpu = '1') then
					FA_select <= FRA_CPU;
				elsif (ext_ram = '1') then
					FA_select <= FRA_EXT;
				else
					FA_select <= FRA_NONE;
				end if;
				
				-- vram select goes inactive here
				nvramsel_int <= '1';
				nframsel_int <= '1';
				ramrwb_int <= '1';
				
			elsif (cp01 = '1') then
				-- at the middle of the cycle we enable vram access if needed
				case (VA_select) is
				when VRA_NONE =>
					nvramsel_int <= '1';
					wait_ram <= m_vramsel_out;
					ramrwb_int <= '1';
				when VRA_IPL =>
					nvramsel_int <= '0';
					wait_ram <= '1';
					ramrwb_int <= '0';
				when VRA_CPU =>
					nvramsel_int <= not(m_vramsel_out);
					wait_ram <= '0';
					ramrwb_int <= rwb_in or not( m_vramsel_out );
				when VRA_EXT =>
					nvramsel_int <= '0';
					wait_ram <= m_vramsel_out;
					ramrwb_int <= not(vx_wr);
				when others =>
					nvramsel_int <= '0';
					wait_ram <= m_vramsel_out;
					ramrwb_int <= '1';
				end case;
				
				case (FA_select) is
				when FRA_IPL =>
					nframsel_int <= '0';
				when FRA_CPU =>
					nframsel_int <= not(m_framsel_out);
				when FRA_EXT =>
					nframsel_int <= '0';
				when others =>
					nframsel_int <= '1';
				end case;

				-- byte lanes, set together with the chip selects and held until
				-- the next slot's cp01 (so they never change while a chip is
				-- selected). Upper lane only for CPU accesses to $20-$2F and for
				-- another bus master and the drawing engine; IPL, video, DAC and sprites always
				-- use the lower lane.
				if (HAS_EXT_RAM = '1' and VA_select = VRA_CPU) then
					vhi_int <= m_ublane;
				elsif (HAS_EXT_RAM = '1' and VA_select = VRA_EXT) then
					vhi_int <= vx_addr(19);
				else
					vhi_int <= '0';
				end if;
				if (HAS_EXT_RAM = '1' and FA_select = FRA_CPU) then
					fhi_int <= m_ublane;
				elsif (HAS_EXT_BUS = '1' and FA_select = FRA_EXT) then
					fhi_int <= ext_lane;
				else
					fhi_int <= '0';
				end if;
				
			end if;

		end if;
				
		if (rising_edge(q50m)) then		
			VA_select_d <= VA_select;
			FA_select_d <= FA_select;
		end if;
		
	end process;

	
	v_out_p2: process(q50m, memclk, VA_select, reset,
			ipl_va, ca_in, ma_out, dac_dma_addr, va_out, VA_select_d, FA_select_d,
			ext_act, ext_aout, ext_wr, ext_ma, ext_addr, vx_addr, gdp_bank, vid_ext)
	begin

		-- keep VA, ramrwb etc stable one half qclk cycle after
		-- de-select.
		if (reset = '1') then
			dac_dma_ack <= '0';
		elsif (falling_edge(q50m)) then
		
			-- RAM R/W (only for video RAM, FRAM gets /WE from CPU's RWB)
			
			dac_dma_ack <= '0';
			
			if (VA_select = VRA_DAC) then
				dac_dma_ack <= '1';
			end if;
		end if;

			A <= (others => 'Z');
			rwb <= 'Z';
			case (FA_select_d) is
			when FRA_IPL =>
				cpu_nbe <= '1';
				A(7 downto 0) <= ipl_va;
				A(15 downto 8) <= ipl_addr(15 downto 8);
				FA(18 downto 15) <= ipl_addr(18 downto 15);
				FA(19) <= '0';
				rwb <= '0';
			when others =>
				cpu_nbe <= '0';
				A <= (others => 'Z');
				FA(19 downto 15) <= 	ma_out(19 downto 15);
				rwb <= 'Z';
			end case;

			if (ext_act = '1') then
				-- access by another bus master (ext_p)
				cpu_nbe <= '1';
				if (ext_aout = '1') then
					A <= ext_ma(15 downto 12) & ext_addr(11 downto 0);
					FA <= '0' & ext_ma(18 downto 15);	-- A19 selects the byte lane
					rwb <= not(ext_wr);
				else
					FA <= (others => 'Z');
				end if;
			end if;

			case (VA_select_d) is
			when VRA_IPL =>
				VA(7 downto 0) <= ipl_va;
				VA(18 downto 8) <= ipl_addr(18 downto 8);
			when VRA_CPU =>
				VA(7 downto 0) <= ca_in (7 downto 0);
				VA(18 downto 8) <= ma_out (18 downto 8);
			when VRA_EXT =>
				VA <= vx_addr(18 downto 0);
			when VRA_DAC =>
				VA <= dac_dma_addr(18 downto 0);
			when VRA_VIDEO =>  
				VA(15 downto 0) <= va_out(15 downto 0);
				-- only the bitmap of the drawing engine can be in another bank
				VA(16) <= gdp_bank(0) and vid_ext;
				VA(17) <= gdp_bank(1) and vid_ext;
				VA(18) <= gdp_bank(2) and vid_ext;
			when others =>
				VA 	<= (others => '0');
			end case;
						
	end process;

	ramrwb <= ramrwb_int; 

	-- byte selects (active low). The fast RAM has both byte lanes on the CPU
	-- data bus, so exactly one lane is enabled at any time.
	nvlb    <= vhi_int;
	nvub    <= not(vhi_int);
	nframlb <= fhi_int;
	nframub <= not(fhi_int);
	
			
	-- data transfer between CPU data bus and video/memory data bus
	vd_out_p: process(spi_dout, D, VA_select_d, ramrwb_int, vhi_int, vx_wr, vx_data, vx_addr)
	begin
		-- upper byte of the video RAM data bus: CPU writes to $28-$2F, and writes
		-- of another bus master or the drawing engine
		if (HAS_EXT_RAM = '1' and VA_select_d = VRA_CPU and ramrwb_int = '0' and vhi_int = '1') then
			VDH <= D;
		elsif (HAS_EXT_RAM = '1' and VA_select_d = VRA_EXT and vx_wr = '1' and vx_addr(19) = '1') then
			VDH <= vx_data;
		else
			VDH <= (others => 'Z');
		end if;

		case (VA_select_d) is
		when VRA_CPU =>
			if (ramrwb_int = '0') then
				VD <= D;
			else
				VD <= (others => 'Z');
			end if;
		when VRA_EXT =>
			if (vx_wr = '1') then
				VD <= vx_data;
			else
				VD <= (others => 'Z');
			end if;
		when VRA_IPL =>
			VD <= spi_dout;
		when others =>
			VD <= (others => 'Z');
		end case;
	
	end process;

	-- D: read data for the CPU, and for register accesses of another bus master (ext_p).
	-- The video RAM data has the least time (TS_vread in the UCF), so it only goes
	-- through one gate, together with the byte lane select in vd_in. All other data is
	-- combined before, in d_reg, which is 0 while the video RAM is read.
	d_vram <= '1' when FA_select_d = FRA_CPU and VA_select_d = VRA_CPU
				and m_vramsel_out = '1' and ext_act = '0'
			else '0';
	d_reg <= (others => '0') when d_vram = '1' else
			ext_data when ext_act = '1' and ext_dout = '1' else
			spi_dout when spi_cs = '1' or FA_select_d = FRA_IPL else
			vd_out when vid_sel = '1' else
			dac_dout when dac_sel = '1' else
			reg_dout when sel0 = '1' or i2c_sel = '1' else
			hsg_dout when hsg_sel = '1' else
			(others => '0');
	d_out_g: for i in 0 to 7 generate
		d_out(i) <= (vd_in(i) and d_vram) or d_reg(i);
	end generate;

	d_oe_p: process(FA_select_d, d_vram, rwb_in, phi2_int, sel0, i2c_sel, vid_sel, dac_sel, hsg_sel,
			ext_act, ext_dout, ext_io, ext_rwb)
	begin
		if (ext_act = '1') then
			-- access by another bus master
			d_oe <= ext_dout or (ext_io and ext_rwb);
		elsif (FA_select_d = FRA_IPL) then
			d_oe <= '1';
		elsif (FA_select_d = FRA_CPU) then
			d_oe <= rwb_in and phi2_int
				and (d_vram or sel0 or i2c_sel or vid_sel or dac_sel or hsg_sel);	-- sel0 includes spi_cs
		else
			-- the I2C cycles have CS/A bus timing, so they do not end in a CPU
			-- slot in the slower modes: drive D until phi2 falls
			d_oe <= rwb_in and phi2_int and i2c_sel;
		end if;
	end process;

	D <= d_out when d_oe = '1' else (others => 'Z');
	
	------------------------------------------------------
	-- IPL logic
	
	ipl_is_load <= '1' when ipl_state = IPL_LOAD else '0';
	
	-- IPL RAM slots. The slot type is chosen on the same qclk edge (cp10,
	-- dotclk = "11") on which ipl_p clears ipl at the end of IPL_LOAD, so with
	-- vreq_ipl = ipl one more IPL slot followed. It wrote the SPI output,
	-- by then no longer the boot image ($00), over the last boot byte
	-- (VRAM $0FFFF, and Fast RAM on CPU_NBE boards). ipl_d, ipl_state_d and
	-- ipl_next are registered at dotclk = "01", so they are stable here.
	ipl_end <= '1' when ipl_d = '1' and ipl_state_d = IPL_LOAD and ipl_next = '1' else '0';
	vreq_ipl <= ipl and not(ipl_end);
	ipl_is_flash <= '1' when ipl_state = IPL_CMD or ipl_state = IPL_LOAD else '0';

	ipl_p: process(q50m, dotclk, reset, ipl, ipl_d)
	begin
		if (reset = '1') then 
			ipl_state <= IPL_SETTLE;
			ipl_cnt <= (others => '0');
			ipl <= '1';
		--elsif (falling_edge(memclk) and ipl_d = '1') then
		elsif (falling_edge(q50m) and dotclk(1 downto 0) = "11" and ipl_d = '1') then
		
			--ipl <= '0';	-- block IPL to test
			case (ipl_state_d) is
			when IPL_SETTLE =>
				-- settle to allow for spi_clk pin to transfer to IO
				if (ipl_next = '1') then
					ipl_state <= IPL_CMD;
					ipl_cnt <= (others => '0');
				else
					ipl_cnt <= ipl_cnt + 1;
				end if;
			when IPL_CMD =>
				-- initial count and SPI Flash read command				
				if (ipl_next = '1') then
					ipl_state <= IPL_LOAD;
					ipl_cnt <= (others => '0');
				else
					ipl_cnt <= ipl_cnt + 1;
				end if;
			when IPL_LOAD =>
				-- read block
				if (ipl_next = '1') then
					ipl <= '0';
					ipl_state <= IPL_DONE;
				else
					ipl_cnt <= ipl_cnt + 1;
				end if;
			when others =>
			end case;
		end if;
	end process;
	
	-- IPL RAM address. ipl_cnt steps on the qclk edge where memclk falls
	-- (dotclk = "11"), which is also where /RAMWE (ramrwb_int) and the RAM
	-- selects are released at the end of each IPL write slot. Driving VA/A
	-- straight from ipl_cnt changed the address only ~0.5 ns after /RAMWE
	-- went high at the pins (fast corner), so a byte step could write into
	-- addresses passed while the bits settle. This copy changes one qclk
	-- later (dotclk = "00"): 18.5 ns after /RAMWE goes high and still
	-- 18.5 ns before it goes low again for the next slot. During each write
	-- slot the RAM sees the same address as before.
	ipl_va_p: process(reset, q50m, dotclk)
	begin
		if (reset = '1') then
			ipl_va <= (others => '0');
		elsif (falling_edge(q50m) and dotclk(1 downto 0) = "00") then
			ipl_va <= ipl_cnt(11 downto 4);
		end if;
	end process;
	
	ipl_state_p: process(reset, q50m, dotclk, ipl_state)
	begin
		if (reset = '1') then
			ipl_next <= '0';
			ipl_out <= '0';
			ipl_d <= '1';
		--elsif (rising_edge(memclk)) then
		elsif (falling_edge(q50m) and dotclk(1 downto 0) = "01") then
			ipl_state_d <= ipl_state;
			ipl_d <= ipl;
			
			ipl_next <= '0';
			case (ipl_state) is
			when IPL_SETTLE =>
				if (ipl_cnt = "000001000000") then
					ipl_next <= '1';
				end if;
			when IPL_CMD =>
				if (ipl_cnt = "000001000000") then
					ipl_next <= '1';
				end if;
				
				if (ipl_cnt >= "000000001011"
					and ipl_cnt <= "000000001110"
					) then
					ipl_out <= '1';
				else
					ipl_out <= '0';
				end if;
			when IPL_LOAD =>
				if (ipl_cnt = "111111111111") then
					ipl_next <= '1';
				end if;
				 
				ipl_out <= '0';
			when others =>
			end case;
		end if;
	end process;


end Behavioral;
