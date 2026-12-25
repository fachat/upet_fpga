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
		BOARD_NAME:   string  := "UPet";
		HWID_L:       std_logic_vector(7 downto 0) := x"80";
		HWID_H:       std_logic_vector(7 downto 0) := x"81";
		HW_REV_MAJOR: std_logic_vector(7 downto 0) := x"01";
		HW_REV_MINOR: std_logic_vector(7 downto 0) := x"02";
		HAS_CPU_NBE:  std_logic:= '1';
		-- '1': 16-bit RAM chips with byte selects (Ultra-CPU 3.0a); CPU banks
		-- $20-$27 = fast RAM upper byte, $28-$2F = video RAM upper byte
		HAS_EXT_RAM:  std_logic:= '0';
		-- '1': built-in I2C master (PCA9665 register model) at $e80c-$e80f;
		-- '0': these addresses go to the CS/A bus. Needs vhdl/tca9548a.vhd and
		-- cbmio/petio/pca9665_master.vhd in the project when '1'
		HAS_I2C:      std_logic:= '0'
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
	   ni2c_rst : out std_logic
				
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
	type T_VADDR_SRC is (VRA_NONE, VRA_IPL, VRA_CPU, VRA_VIDEO, VRA_DAC);
	type T_FADDR_SRC is (FRA_NONE, FRA_IPL, FRA_CPU);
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
	signal is_cpu: std_logic;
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
	signal nmemsel_int: std_logic;
	signal chold: std_logic;
	signal csetup: std_logic;
	signal be_out_int: std_logic;
	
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
	signal nldac_int: std_logic;
	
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
	  	NUM_SPRITES: integer := 8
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
	   reset : in std_logic
	 );
	end component;

   component DAC is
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

	-- Board-name byte lookup table (up to 15 chars, NUL-padded)
	type T_BOARD_BYTES is array(0 to 14) of std_logic_vector(7 downto 0);

	function str_to_bytes(s: string; len: integer) return T_BOARD_BYTES is
		variable result: T_BOARD_BYTES;
	begin
		for i in 0 to len-1 loop
			if i+1 <= s'length then
				result(i) := std_logic_vector(to_unsigned(character'pos(s(i+1)), 8));
			else
				result(i) := (others => '0');
			end if;
		end loop;
		return result;
	end function str_to_bytes;

	constant BOARD_BYTES: T_BOARD_BYTES := str_to_bytes(BOARD_NAME, 15);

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
	   dotclk,
	   is_bus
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
			elsif (is_valid_cycle = '0'
					and hide_bogus = '1'
					and do_cpu = '0') then
				-- release an internal (bogus) cycle early. Only while the CPU
				-- waits (do_cpu = 0, phi2 held high): then VDA/VPA show the
				-- pending cycle. With do_cpu = 1, phi2 falls on this very qclk
				-- edge, so VDA/VPA still belong to the cycle that just ended,
				-- and the next cycle (often a real fetch) was released at full
				-- speed after every internal cycle (burn-in "fast bogus
				-- cycles": 1 instead of 3 slow cycles per dex/bne loop).
				is_cpu <= '1';
			elsif (do_cpu = '1') then
				is_cpu <= '0';
			end if;
		end if;
	end process;

	-- vreq_cpu is sampled at falling edge of phi2 (phi2to1)
	-- so using is_cpu directly is a race condition, as it falls with falling phi2.
	vreq_cpu <= is_cpu; --is_cpu_trigger or is_cpu;
	
	
	-- do_cpu is set when the coming falling edge of memclk should be active for the CPU
	release2_p: process(q50m, reset, cp11) 
	begin
		if (reset = '1') then
			do_cpu <= '0';
		elsif (falling_edge(q50m) and cp11 = '1') then
			if (	(is_bus = '0' 
					and is_cpu = '1' and wait_ram = '0')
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
					bus_state <= BUS_SETUP;
				else
					bus_state <= BUS_NONE;
				end if;
			elsif (bus_state_d = BUS_SETUP) then
				if (chold = '0') then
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
					and chold = '0') then
				is_bus_a <= '1';
			else
				is_bus_a <= '0';
			end if;
		end if;
		
		if (falling_edge(q50m) and cp11 = '1') then
			bus_state_d <= bus_state;
		end if;
		
	end process;

	wait_setup <= '1' when bus_state = BUS_SETUP else '0';
	wait_bus <= '1' when bus_state = BUS_WAIT else '0';
	

	-- Note if we use phi2 without setting it high on waits (and would use RDY instead), 
	-- the I/O timers will always count on 8MHz - which is not what we want (at 1MHz at least)
	phi2_int <= (memclk or not(do_cpu)) and not(ipl) when is_bus_a = '0'
					else not(csetup);
	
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

	-- internal selects
	-- $e800-$e80b. Note that $e80c-$e80f is now the I2C controller, either
	-- built-in (i2c_sel, with HAS_I2C) or on the CS/A bus
	sel0 		<= '1' when m_iosel = '1' and ca_in(7 downto 4) = x"0"
					and ((ca_in(3) = '0' or ca_in(2) = '0') or reg_bank_sel /= x"ff")
				else '0';
	i2c_sel		<= '1' when HAS_I2C = '1' and m_iosel = '1'
					and ca_in(7 downto 2) = "000011" and reg_bank_sel = x"ff"
				else '0';
	dac_sel 	<= '1' when m_iosel = '1' and ca_in(7 downto 4) = x"3" else '0';
	vid_sel	<= '1' when m_iosel = '1' and 
							((vis_regmap = '0' and ca_in(7 downto 4) = x"8")
							or (vis_regmap = '1' and ca_in(7) = '1' and not(ca_in(6 downto 5) = "11")))
						else '0';

	nbussel_p: process(reset, memclk)
	begin
		if (reset = '1') then
			niosel <= '1';
			nmemsel <= '1';
		elsif (falling_edge(memclk)) then
			niosel <= niosel_int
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
	
	-- external selects are inverted
	-- Note: this includes the built-in I2C master (i2c_sel). Its CPU cycles keep
	-- the 1 MHz timing of a CS/A bus cycle (is_bus) at any CPU speed, but /IOSEL
	-- and the bus drivers stay inactive. The I2C master takes the register
	-- accesses over into its 18 MHz clock domain, which needs several of its clock
	-- cycles per access; back-to-back accesses at full speed (e.g. 16 bit
	-- loads/stores) would be lost.
	niosel_int <= --'0' when extio = '1'			-- external I/O
			--else '1' when ioinh = '1'	-- I/O inhibit
			--else 
			'0' when (m_iosel = '1'  
					and sel0 = '0' and vid_sel = '0' and dac_sel = '0')
				or (m_iowin = '1')
			else '1';

	nmemsel_int <= not (m_memsel); -- not for now

	is_bus <= not(niosel_int and nmemsel_int);
	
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
				or be_in
				);
		end if;
	end process;
	nbe_out <= not( be_out_int );
	nbe_dout <=  not( be_out_int ) or not(phi2_int);
	
	------------------------------------------------------
	-- video
	--
	viccy: Video
	generic map (
		NUM_SPRITES => NUM_SPRITES
	)
	port map (
		va_out,
		cd_in, 
		vd_in,
		vd_out,
		phi2_int,
		dispen,
		vsync,
		hsync,
		pet_vsync,
		vis_enable,
		vis_80_in,
		vgraphic,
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
		reset
	);

	vgraphic <= not(graphic);
	
	pxl_out <= v_out;

	------------------------------------------------------
	-- DAC interface

	dac_comp: DAC
	port map (
		phi2_int,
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

		spi_naudio,
		spi_aclk,
		spi_amosi,
		nldac_int,

		reset
	);
	
	nldac <= nldac_int;
	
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
			phi2 => phi2_int,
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
	   phi2_int,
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
	
	Ctrl_P: process(sel0, phi2_int, rwb_in, reset, ca_in, D, reg_bank_sel)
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
		elsif (falling_edge(phi2_int) and sel0='1' and rwb_in='0') then
			if (ca_in(3 downto 0) = x"0") then
				-- register bank select: only $e8, $00, $fe, $ff are valid values
				if (D = x"e8" or D = x"00" or D = x"fe" or D = x"ff") then
					reg_bank_sel <= D;
				end if;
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

	Ctrl_Rd: process(sel0, phi2_int, rwb_in, reset, ca_in, D, reg_bank_sel,
		vis_80_in, screenb0, isnocolmap, vis_enable, lockb0, boot, is8296, 
		wp_rom9, wp_roma, wp_romb, wp_rompet, lowbank, hibank, mode,
		bus_window_9, bus_window_c, bus_win_9_is_io, bus_win_c_is_io,
		vidblock, page9_map, hdmi_on, vsize, hpd_s--, pageA_map
	)
		variable name_idx: integer range 0 to 14;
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
			elsif (reg_bank_sel = x"fe") then
				-- Bank $fe: $e800 = $fe; $e801-$e80f = BOARD_NAME (NUL-padded)
				if (ca_in(3 downto 0) = x"0") then
					s0_d <= x"fe";
				else
					name_idx := to_integer(unsigned(ca_in(3 downto 0))) - 1;
					s0_d <= BOARD_BYTES(name_idx);
				end if;
			elsif (reg_bank_sel = x"00") then
				-- Bank $00: $e800 = $00; $e801-$e80f = hardware info
				case (ca_in(3 downto 0)) is
				when x"0" => s0_d <= x"00";         -- register bank select
				when x"1" => s0_d <= x"e2";         -- format byte
				when x"2" => s0_d <= HWID_L;        -- hardware identifier low
				when x"3" => s0_d <= HWID_H;        -- hardware identifier high
				when x"4" => s0_d <= HW_REV_MAJOR;  -- hardware revision major
				when x"5" => s0_d <= HW_REV_MINOR;  -- hardware revision minor
				when x"f" => s0_d <= x"fe";         -- printable ID string identifier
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
				elsif (vreq_dac = '1') then
					VA_select <= VRA_DAC;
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
				when others =>
					nframsel_int <= '1';
				end case;

				-- byte lanes, set together with the chip selects and held until
				-- the next slot's cp01 (so they never change while a chip is
				-- selected). Upper lane only for CPU accesses to $20-$2F;
				-- IPL, video, DAC and sprites always use the lower lane.
				if (HAS_EXT_RAM = '1' and VA_select = VRA_CPU) then
					vhi_int <= m_ublane;
				else
					vhi_int <= '0';
				end if;
				if (HAS_EXT_RAM = '1' and FA_select = FRA_CPU) then
					fhi_int <= m_ublane;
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
			ipl_va, ca_in, ma_out, dac_dma_addr, va_out, VA_select_d)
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

			case (VA_select_d) is
			when VRA_IPL =>
				VA(7 downto 0) <= ipl_va;
				VA(18 downto 8) <= ipl_addr(18 downto 8);
			when VRA_CPU =>
				VA(7 downto 0) <= ca_in (7 downto 0);
				VA(18 downto 8) <= ma_out (18 downto 8);
			when VRA_DAC =>
				VA <= dac_dma_addr(18 downto 0);
			when VRA_VIDEO =>  
				VA(15 downto 0) <= va_out(15 downto 0);
				VA(18 downto 16) <= (others => '0');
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
	vd_out_p: process(spi_dout, D, VA_select_d, FA_select_d, ramrwb_int, m_vramsel_out, vhi_int,
			vd_in, rwb_in, phi2_int, spi_cs, vid_sel, vd_out, dac_sel, dac_dout, sel0, i2c_sel, reg_dout)
	begin
		-- upper byte of the video RAM data bus: CPU writes to $28-$2F only
		if (HAS_EXT_RAM = '1' and VA_select_d = VRA_CPU and ramrwb_int = '0' and vhi_int = '1') then
			VDH <= D;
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
		when VRA_IPL =>
			VD <= spi_dout;
		when others =>
			VD <= (others => 'Z');
		end case;
	
		case (FA_select_d) is
		when FRA_IPL =>	
			D <= spi_dout;
		when FRA_CPU =>
			if (rwb_in = '0' or phi2_int = '0') then
				D <= (others => 'Z');
			elsif(VA_select_d = VRA_CPU and m_vramsel_out = '1') then
				D <= vd_in;
			elsif (spi_cs = '1') then
				D <= spi_dout;
			elsif (vid_sel = '1') then
				D <= vd_out;
			elsif (dac_sel = '1') then
				D <= dac_dout;
			elsif (sel0 = '1' or i2c_sel = '1') then
				D <= reg_dout;
			else
				D <= (others => 'Z');
			end if;
		when others =>
			-- the I2C cycles have CS/A bus timing, so they do not end in a CPU
			-- slot in the slower modes: drive D until phi2 falls
			if (i2c_sel = '1' and rwb_in = '1' and phi2_int = '1') then
				D <= reg_dout;
			else
				D <= (others => 'Z');
			end if;
		end case;
		
	end process;
	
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
