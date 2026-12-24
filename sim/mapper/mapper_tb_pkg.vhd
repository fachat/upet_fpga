----------------------------------------------------------------------------------
-- mapper_tb_pkg
--
-- Reference model and helpers for the MapperPET (entity Mapper) test suite.
--
-- map_ref() is a behavioural model of the mapper's combinational outputs,
-- written as an address-decode specification (region -> select/physical
-- address) rather than as a copy of the RTL structure. The testbench
-- compares the RTL against it for every cycle it runs.
--
-- When the mapper is changed (e.g. to give a 65C02 access to more memory),
-- update this model to describe the new intended behaviour; every directed
-- test and the random cross-check then verify the RTL against it.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package mapper_tb_pkg is

	subtype slv8 is std_logic_vector(7 downto 0);

	-- The low 32k CS/A bus mapping (lowbank $20-$3f -> memsel) is prepared
	-- in MapperPET.vhd, but low32k_memsel is currently tied to '0'.
	-- Set this to true when it is enabled in the RTL.
	constant LOW32K_BUS_ENABLED : boolean := false;

	-- static configuration inputs of the mapper (from Top's control registers)
	type map_cfg_t is record
		boot             : std_logic;
		lowbank          : std_logic_vector(7 downto 0);
		hibank           : std_logic_vector(7 downto 0);
		vidblock         : std_logic_vector(2 downto 0);
		vsize            : std_logic_vector(1 downto 0);
		wp_rom9          : std_logic;
		wp_romA          : std_logic;
		wp_romB          : std_logic;
		wp_romPET        : std_logic;
		bus_window_9     : std_logic;
		bus_window_c     : std_logic;
		bus_win_9_is_io  : std_logic;
		bus_win_c_is_io  : std_logic;
		page9_map        : std_logic_vector(7 downto 0);
		forceb0          : std_logic;
		screenb0         : std_logic;
		is8296           : std_logic;
		isnocolmap       : std_logic;
		ext_ram          : std_logic;	-- extended RAM banks $20-$2F (Ultra-CPU 3.0a)
	end record;

	constant CFG_DEFAULT : map_cfg_t := (
		lowbank   => x"00",
		hibank    => x"00",
		vidblock  => "000",
		vsize     => "00",
		page9_map => x"00",
		others    => '0');

	-- observable outputs of the mapper
	type map_out_t is record
		valid   : std_logic;	-- is_valid_cycle
		ffsel   : std_logic;
		iosel   : std_logic;
		iowin   : std_logic;
		memsel  : std_logic;
		vramsel : std_logic;
		framsel : std_logic;
		ra      : std_logic_vector(19 downto 8);
		ublane  : std_logic;	-- upper byte lane (extended RAM)
	end record;

	-- Reference model.
	--   c      : configuration inputs
	--   cfg_mp : contents of the 8296 configuration register ($FFF0)
	--   bank   : bank byte latched while phi2 was low (already 0 if forceb0)
	--
	-- low 32k of bank 0 (when not booting), selected by lowbank ($e802):
	--   $00-$0f  Fast RAM page lowbank(3:0)   (framsel)
	--   $10-$1f  Video RAM page lowbank(3:0)  (vramsel)
	--   $20-$3f  CS/A bus                      (memsel, if LOW32K_BUS_ENABLED)
	--   $40-$4f  with ext_ram: Fast RAM upper byte page lowbank(3:0) (framsel, ublane)
	--   $50-$5f  with ext_ram: Video RAM upper byte page lowbank(3:0) (vramsel, ublane)
	--   $40-$ff  otherwise nothing selected
	-- RA(18:15) is lowbank(3:0) in all cases, RA(19) is 0 for Fast RAM,
	-- lowbank(4) for the bus (bus address bit 19), and 1 otherwise (Video RAM)
	--
	-- RA(19) is 1 for all Video RAM accesses through the screen window
	--   page   : CPU address bits 15..8
	function map_ref(c : map_cfg_t; cfg_mp : slv8; bank : slv8; page : slv8;
	                 rwb : std_logic; vda : std_logic; vpa : std_logic) return map_out_t;

	function bit_str(s : std_logic) return string;
	function out_str(o : map_out_t) return string;
	function cfg_str(c : map_cfg_t) return string;

end package;

package body mapper_tb_pkg is

	function sl(b : boolean) return std_logic is
	begin
		if b then return '1'; else return '0'; end if;
	end function;

	function map_ref(c : map_cfg_t; cfg_mp : slv8; bank : slv8; page : slv8;
	                 rwb : std_logic; vda : std_logic; vpa : std_logic) return map_out_t is
		variable o       : map_out_t;
		variable valid   : boolean;
		variable b0      : boolean;	-- access is in CPU bank 0
		variable blk     : natural;	-- 4k block 0..15 within the bank
		variable write   : boolean;
		variable is_io   : boolean;	-- $E8xx
		-- 8296 register bits
		variable m_wplo, m_wphi, m_selhi, m_sello, m_scrpeek, m_iopeek, m_on : boolean;
		variable iopeek, scrpeek, ram8296 : boolean;
		-- screen window
		variable screen8, screen9, screenon : boolean;
		variable p9      : boolean;	-- page 9 remap active for this access
		variable wprot   : boolean;
		variable buswin, iowin_i : boolean;
		variable rom_area : boolean;	-- boot/ROM half of the 1M address space
		variable low32k   : boolean;	-- low 32k of bank 0, mapped by lowbank
		variable l_fram, l_vram, l_bus : boolean;
		variable hi32k   : boolean;	-- upper 32k of bank 0, mapped by hibank
		variable h_fram, h_vram, h_ext, h_ok : boolean;
		variable ra      : unsigned(19 downto 8);
		variable vb      : unsigned(2 downto 0);
		variable ext     : boolean;	-- extended RAM bank $20-$2F (with ext_ram)
	begin
		valid := vda = '1' or vpa = '1';
		b0    := bank = x"00";
		blk   := to_integer(unsigned(page(7 downto 4)));
		write := rwb = '0';
		is_io := page = x"E8";

		m_wplo   := cfg_mp(0) = '1';	-- write protect $8000-$bfff (8296 RAM)
		m_wphi   := cfg_mp(1) = '1';	-- write protect $c000-$ffff (8296 RAM)
		m_sello  := cfg_mp(2) = '1';	-- $8000-$bfff -> bank 1 $18000 instead of $10000
		m_selhi  := cfg_mp(3) = '1';	-- $c000-$ffff -> bank 1 $1c000 instead of $14000
		m_scrpeek:= cfg_mp(5) = '1';	-- keep screen at $8xxx
		m_iopeek := cfg_mp(6) = '1';	-- keep I/O at $e8xx
		m_on     := cfg_mp(7) = '1';	-- 8296 RAM mapping enabled

		iopeek  := is_io and m_iopeek;
		scrpeek := blk = 8 and m_scrpeek;
		ram8296 := m_on and not iopeek and not scrpeek;

		-- screen character window in $8xxx, sized by vsize (1k/2k/4k/8k)
		case c.vsize is
			when "00"   => screen8 := blk = 8 and page(3 downto 2) = "00";
			when "01"   => screen8 := blk = 8 and page(3) = '0';
			when others => screen8 := blk = 8;
		end case;
		-- 8k screen: $9xxx is a write-only extension of the window
		screen9  := blk = 9 and c.vsize = "11" and write;
		screenon := c.screenb0 = '1' and (not m_on or m_scrpeek);

		p9 := blk = 9 and c.page9_map(7) = '1';

		-- write protection (only relevant for writes)
		wprot := false;
		if write then
			if m_on then
				if not iopeek then
					if page(6) = '0' then wprot := m_wplo; else wprot := m_wphi; end if;
				end if;
			elsif blk = 8 then
				wprot := not screen8;
			else
				wprot := (blk = 9  and c.wp_rom9 = '1')
				      or (blk = 10 and c.wp_romA = '1')
				      or (blk = 11 and c.wp_romB = '1')
				      or (blk >= 12 and c.wp_romPET = '1' and not is_io);
			end if;
		end if;

		-- CS/A bus windows (bank 0 only); the $Cxxx I/O variant is not implemented
		buswin  := b0 and ((blk = 12 and c.bus_window_c = '1' and c.bus_win_c_is_io = '0')
		                or (blk = 9  and c.bus_window_9 = '1' and c.bus_win_9_is_io = '0'));
		iowin_i := b0 and blk = 9 and c.bus_window_9 = '1' and c.bus_win_9_is_io = '1';

		-- physical address: default = bank(3:0) & A(15:8)
		ra := unsigned(bank(3 downto 0)) & unsigned(page);
		if b0 then
			if page(7) = '0' then
				-- lower 32k of bank 0: 32k page selected by lowbank
				-- (also while booting, when the boot image in VRAM is used)
				ra(18 downto 15) := unsigned(c.lowbank(3 downto 0));
				if c.lowbank(7 downto 4) = "0000"
				   or (c.ext_ram = '1' and c.lowbank(7 downto 4) = "0100") then
					ra(19) := '0';
				elsif LOW32K_BUS_ENABLED and c.lowbank(7 downto 5) = "001" then
					ra(19) := c.lowbank(4);
				else
					ra(19) := '1';
				end if;
			elsif not m_on then
				if c.screenb0 = '1' and screen8 then
					ra(19 downto 15) := "10001";		-- video bank window
				elsif p9 then
					ra(18 downto 15) := unsigned(c.page9_map(6 downto 3));
				else
					-- hibank ($e80b): same values as lowbank
					ra(18 downto 15) := unsigned(c.hibank(3 downto 0));
					if c.hibank(7 downto 4) = "0000"
					   or (c.ext_ram = '1' and c.hibank(7 downto 4) = "0100") then
						ra(19) := '0';
					else
						ra(19) := '1';
					end if;
				end if;
			elsif scrpeek and c.screenb0 = '1' and screen8 then
				ra(19 downto 15) := "10001";		-- video bank window (8296 peek-through)
			elsif not scrpeek and not iopeek then
				-- 8296: upper 32k -> RAM bank 1, 16k halves selectable
				ra(16) := '1';
				if page(6) = '0' then ra(15) := sl(m_sello); else ra(15) := sl(m_selhi); end if;
			end if;

			-- screen window remapping inside the video bank (2k granularity)
			if c.screenb0 = '1' then
				vb := unsigned(c.vidblock);
				case page(7 downto 3) is
					when "10000" =>		-- $8000-$87ff
						if not m_on or m_scrpeek then
							ra(13 downto 11) := vb;
						end if;
					when "10001" =>		-- $8800-$8fff
						if not m_on or m_scrpeek then
							if c.isnocolmap = '1' then
								ra(13 downto 11) := vb + 1;
							else
								ra(14) := '1';		-- colour RAM
								ra(13 downto 11) := vb;
							end if;
						end if;
					when "10010" | "10011" =>	-- $9000-$9fff
						if screen9 then
							if page(3) = '0' then ra(13 downto 11) := vb + 2;
							else                  ra(13 downto 11) := vb + 3; end if;
						end if;
						if p9 then
							ra(14 downto 12) := unsigned(c.page9_map(2 downto 0));
							ra(11) := page(3);
						end if;
					when others => null;
				end case;
			end if;
		end if;
		o.ra := std_logic_vector(ra);

		-- upper 512k (VRAM / flash image) vs lower 512k (fast RAM); boot swaps them
		-- extended RAM banks: $20-$27 fast RAM, $28-$2F video RAM, never swapped
		ext := c.ext_ram = '1' and bank(7 downto 4) = "0010";
		if ext then
			rom_area := bank(3) = '1';
		else
			rom_area := (bank(3) = '1') /= (c.boot = '1');
		end if;
		o.valid := sl(valid);

		low32k := b0 and page(7) = '0' and c.boot = '0';
		l_fram := c.lowbank(7 downto 4) = "0000" or (c.ext_ram = '1' and c.lowbank(7 downto 4) = "0100");
		l_vram := c.lowbank(7 downto 4) = "0001" or (c.ext_ram = '1' and c.lowbank(7 downto 4) = "0101");
		hi32k  := b0 and page(7) = '1' and c.boot = '0' and not m_on;
		h_fram := c.hibank(7 downto 4) = "0000" or (c.ext_ram = '1' and c.hibank(7 downto 4) = "0100");
		h_vram := c.hibank(7 downto 4) = "0001" or (c.ext_ram = '1' and c.hibank(7 downto 4) = "0101");
		h_ext  := c.ext_ram = '1' and c.hibank(7 downto 5) = "010";
		-- the hibank mapping does not apply where the screen window, I/O, a bus
		-- window, the page 9 map or write protection take the access
		h_ok   := not ((screenon and (screen8 or screen9)) or iowin_i or buswin or wprot or p9 or is_io);
		o.ublane := sl(valid and (ext or (low32k and c.ext_ram = '1' and c.lowbank(7 downto 5) = "010")
		                          or (hi32k and h_ext and h_ok)));
		l_bus  := LOW32K_BUS_ENABLED and c.lowbank(7 downto 5) = "001";

		if not valid then
			o.vramsel := '0';
			o.framsel := '0';
		else
			o.vramsel := sl((b0 and screenon and (screen8 or screen9)) or (b0 and p9)
			                or (low32k and l_vram) or (hi32k and h_vram and h_ok) or rom_area);
			if rom_area then
				o.framsel := '0';
			elsif not b0 then
				o.framsel := '1';
			elsif low32k then
				o.framsel := sl(l_fram);
			elsif (screenon and screen8) or iowin_i or buswin or wprot or p9 then
				o.framsel := '0';
			elsif ram8296 then
				o.framsel := '1';
			elsif is_io then
				o.framsel := '0';
			elsif hi32k and c.hibank(7 downto 4) /= "0000" then
				-- extended fast RAM page, or video RAM / unused page
				o.framsel := sl(h_fram and h_ok);
			else
				o.framsel := '1';
			end if;
		end if;

		o.iosel  := sl(valid and b0 and not ram8296 and is_io);
		o.iowin  := sl(valid and iowin_i);
		o.ffsel  := sl(valid and b0 and page = x"FF");
		o.memsel := sl(valid and (bank(7 downto 4) = "0001" or (low32k and l_bus) or buswin));
		return o;
	end function;

	function bit_str(s : std_logic) return string is
		variable r : string(1 to 1);
	begin
		r(1) := std_logic'image(s)(2);
		return r;
	end function;

	function out_str(o : map_out_t) return string is
	begin
		return "RA=$" & to_hstring(o.ra) & "00"
			& " valid=" & bit_str(o.valid)
			& " fram=" & bit_str(o.framsel)
			& " vram=" & bit_str(o.vramsel)
			& " io=" & bit_str(o.iosel)
			& " iowin=" & bit_str(o.iowin)
			& " mem=" & bit_str(o.memsel)
			& " ff=" & bit_str(o.ffsel)
			& " ub=" & bit_str(o.ublane);
	end function;

	function cfg_str(c : map_cfg_t) return string is
	begin
		return "boot=" & bit_str(c.boot)
			& " lowbank=" & to_hstring(c.lowbank)
			& " hibank=" & to_hstring(c.hibank)
			& " vidblock=" & to_string(c.vidblock)
			& " vsize=" & to_string(c.vsize)
			& " wp9/A/B/PET=" & bit_str(c.wp_rom9) & bit_str(c.wp_romA) & bit_str(c.wp_romB) & bit_str(c.wp_romPET)
			& " bus9/c/9io/cio=" & bit_str(c.bus_window_9) & bit_str(c.bus_window_c)
			                     & bit_str(c.bus_win_9_is_io) & bit_str(c.bus_win_c_is_io)
			& " page9_map=$" & to_hstring(c.page9_map)
			& " forceb0=" & bit_str(c.forceb0)
			& " screenb0=" & bit_str(c.screenb0)
			& " is8296=" & bit_str(c.is8296)
			& " isnocolmap=" & bit_str(c.isnocolmap)
			& " ext_ram=" & bit_str(c.ext_ram);
	end function;

end package body;
