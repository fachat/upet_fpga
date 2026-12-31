----------------------------------------------------------------------------------
-- Company: 
-- Engineer: 
-- 
-- Create Date:    13:06:36 06/20/2020 
-- Design Name: 
-- Module Name:    Mapper - Behavioral 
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

entity Mapper is
    Port ( A : in  STD_LOGIC_VECTOR (15 downto 8);
           D : in  STD_LOGIC_VECTOR (7 downto 0);
	   reset : in std_logic;
	   phi2: in std_logic;
	   vpa: in std_logic;
	   vda: in std_logic;
	   vpb: in std_logic;
	   rwb : in std_logic;
	   
	   qclk: in std_logic;
	   
		-- set when loading the cfg
      cfgld : in  STD_LOGIC;
		-- when set, address is valid
		is_valid_cycle: out std_logic;
		
	   -- mapped address lines
      RA : out std_logic_vector (19 downto 8);	-- mapped FRAM address
		
	   ffsel: out std_logic;
	   iosel: out std_logic;
		iowin: out std_logic;
	   memsel: out std_logic;	-- bus memory
		
	   vramsel: out std_logic;
	   framsel: out std_logic;

	   -- HSG card: I/O window at $AFxx, instead of RAM/ROM
	   hsg_on: in std_logic := '0';
	   hsgsel: out std_logic;
	   
	   boot: in std_logic;
	   lowbank: in std_logic_vector(7 downto 0);
	   hibank: in std_logic_vector(7 downto 0);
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
		
	   -- force bank0 (used in emulation mode)
	   forceb0: in std_logic;
	   -- is screen in bank0?
	   screenb0: in std_logic;
		-- are we in 8296 mode?
		is8296: in std_logic;
		-- don't map colour video at $8800-$8fff (mostly for 8296)
	   isnocolmap: in std_logic;
		
	   dbgout: out std_logic;

	   -- extended RAM (Ultra-CPU 3.0a, 16-bit wide RAM chips):
	   -- ext_ram = '1' maps CPU banks $20-$2F to the upper byte lane of the
	   -- RAM chips: $20-$27 fast RAM upper byte, $28-$2F video RAM upper
	   -- byte. ublane = '1' for such an access. ext_ram = '0' (all other
	   -- boards): banks $20-$2F mirror $00-$0F as before, ublane = '0'.
	   ext_ram: in std_logic := '0';
	   ublane: out std_logic
	);
end Mapper;

architecture Behavioral of Mapper is

	signal cfg_mp: std_logic_vector(7 downto 0) := (others => '0');
	signal bankl: std_logic_vector(7 downto 0);
	
	-- convenience
	signal low64k: std_logic;
	
	signal low32k: std_logic;
	signal low32k_vram: std_logic;
	signal low32k_fram: std_logic;
	signal low32k_memsel: std_logic;
	signal low32k_ext: std_logic;	-- lowbank $40-$5f: extended RAM (upper byte)
	-- upper 32k of bank 0, mapped by hibank (same values as lowbank)
	signal hi32k: std_logic;	-- access to the hibank-mapped part of $8000-$ffff
	signal hi32k_fram: std_logic;
	signal hi32k_vram: std_logic;
	signal hi32k_ext: std_logic;
	signal hi32k_ok: std_logic;	-- not covered by screen, I/O, bus window, page 9 map or write protection
	
	signal c8296ram: std_logic;
	signal isblockCtoF: std_logic;
	signal isblock8: std_logic;
	signal isblock9: std_logic;
	signal isblockA: std_logic;
	signal isblockB: std_logic;
	signal isblockC: std_logic;
	signal petio: std_logic;
	signal hsgio: std_logic;	-- $AFxx with hsg_on
	signal anyio: std_logic;	-- petio or hsgio
	signal wprot: std_logic;
	signal screen8: std_logic;
	signal screen9: std_logic;
	signal screen: std_logic;
	signal iopeek: std_logic;
	signal scrpeek: std_logic;
	signal boota19: std_logic;
	signal avalid: std_logic;
	--signal screenwin: std_logic;
	signal screenon: std_logic;
	signal buswin: std_logic;
	signal iowin_int: std_logic;
	
	signal vidblock0: std_logic_vector(2 downto 0);
	signal vidblock1: std_logic_vector(2 downto 0);
	signal vidblock2: std_logic_vector(2 downto 0);
	signal vidblock3: std_logic_vector(2 downto 0);
	
	signal vramsel_int: std_logic;
	signal framsel_int: std_logic;
	signal ffsel_int: std_logic;
	signal memsel_int: std_logic;
	signal iosel_int: std_logic;
	signal iowin_int2: std_logic;
   signal RA_int : std_logic_vector (19 downto 8);
	
	signal do_page9_map: std_logic;
	
	signal bank: std_logic_vector(7 downto 0);
	signal is_ext: std_logic;
	
	function To_Std_Logic(L: BOOLEAN) return std_ulogic is
	begin
		if L then
			return('1');
		else
			return('0');
		end if;
	end function To_Std_Logic;
	
begin

	dbgout <= '0';
	
	avalid <= vda or vpa;		-- internal address valid
	is_valid_cycle <= avalid; 	-- to external
	
	vidblock0 <= vidblock;
	vidblock1 <= vidblock + 1;
	vidblock2 <= vidblock + 2;
	vidblock3 <= vidblock + 3;
		
	-----------------------------------------------------------------------
	-- CPU address space analysis
	--

	-- note: simply latching D at rising phi2 does not work,
	-- as in the logical part after the latch, the changing D already
	-- bleeds through, before the result is switched back when bankl is in effect.
	-- Therefore we sample D at half-qclk before the transition of phi2.
	-- This may lead to speed limits in faster designs, but works here.
	BankLatch: process(reset, D, phi2, qclk, forceb0)
	begin
		if (reset ='1') then
			bankl <= (others => '0');
--		elsif (falling_edge(qclk) and phi2='0') then
		elsif (phi2 = '0') then 
			if (forceb0 = '1') then
				bankl <= (others => '0');
			else 
				bankl <= D;
			end if;
		end if;
	end process;
	
	bank <= bankl;
	
	low64k <= '1' when bank = "00000000" else '0';
	low32k <= '1' when low64k = '1' and A(15) = '0' and boot = '0' else '0';
	
	-- lowbank is the CPU address bits 22-15 of the 32k page:
	-- first 512k is fram
	-- with ext_ram, $40-$4f (CPU $200000-$27ffff) is the fram upper byte
	low32k_fram <= '1' when lowbank(7 downto 4) = "0000"
			or (ext_ram = '1' and lowbank(7 downto 4) = "0100") else '0';
	-- 2nd 512k is vram
	-- with ext_ram, $50-$5f (CPU $280000-$2fffff) is the vram upper byte
	low32k_vram <= '1' when lowbank(7 downto 4) = "0001"
			or (ext_ram = '1' and lowbank(7 downto 4) = "0101") else '0';
	low32k_ext <= '1' when ext_ram = '1' and lowbank(7 downto 5) = "010" else '0';

	-- upper 32k of bank 0 (non-8296 mode): hibank ($e80b) uses the same
	-- values as lowbank; reset value $01 is the normal RAM at $008000
	hi32k <= '1' when low64k = '1' and A(15) = '1' and boot = '0' and cfg_mp(7) = '0' else '0';
	hi32k_fram <= '1' when hibank(7 downto 4) = "0000"
			or (ext_ram = '1' and hibank(7 downto 4) = "0100") else '0';
	hi32k_vram <= '1' when hibank(7 downto 4) = "0001"
			or (ext_ram = '1' and hibank(7 downto 4) = "0101") else '0';
	hi32k_ext <= '1' when ext_ram = '1' and hibank(7 downto 5) = "010" else '0';
	-- 2nd MB is bus
	low32k_memsel <= '0'; --'1' when lowbank(7 downto 5) = "001" else '0';
	
	
	petio <= '1' when A(15 downto 8) = x"E8"
		else '0';

	hsgio <= '1' when hsg_on = '1' and A(15 downto 8) = x"AF"
		else '0';
	anyio <= petio or hsgio;
	
	-- the following are used to determine write protect
	-- of ROM area in the upper half of bank 0 and if page9/A maps are to be used
	-- Is evaluated in bank 0 only, so low64k can be ignored here
	isblockCtoF <= '1' when A(15) = '1' and			-- upper half
			A(14) = '1' -- upper 16k
			else '0';
			
	isblock9 <= '1' when A(15 downto 12) = x"9"
			else '0';

	isblockA <= '1' when A(15 downto 12) = x"A"
			else '0';

	isblockB <= '1' when A(15 downto 12) = x"B"
			else '0';
			
	isblockC <= '1' when A(15 downto 12) = x"C"
			else '0';

	isblock8 <= '1' when A(15 downto 12) = x"8"
			else '0';
			
	screen8 <= '1' when A(15 downto 12) = "1000" and (
					(vsize = "00" and A(11 downto 10) = "00")
					or (vsize = "01" and A(11) = '0')
					or (vsize(1) = '1')
					)
			else '0';

	screen9 <= '1' when A(15 downto 12) = "1001" and (
					(vsize = "11" and rwb = '0')
					)
			else '0';

	screen <= screen8 or screen9;
	
	-- 8296 specifics. *peek allow using the IO and screen memory windows despite mapping RAM
	
	iopeek <= '1' when petio = '1' and cfg_mp(6)='1' else '0';
			 
	scrpeek <= '1' when isblock8 = '1' and cfg_mp(5)='1' else '0';

	-- when c8296 is set, upper 16k of bank0 are mapped to RAM (with holes on *peek)
	-- evaluated in bank0 only, so low64k ignored here
	c8296ram <= '1' when cfg_mp(7) = '1'
				and iopeek = '0' 
				and scrpeek = '0'
				else '0';

			 
	-- page 9/A mapping
	do_page9_map <= '1' when 
								(isblock9 = '1' and page9_map(7) = '1') 
				else '0';
				
	-----------------------------------------------------------------------
	-- write protect calculation
	
	ra_p: process(page9_map, do_page9_map, A, screenon, isnocolmap, vidblock0, vidblock1, vidblock2, vidblock3, rwb, is8296,
				cfg_mp, petio, isblock8, screen8, isblock9, isblocka, isblockb, isblockctof, bank,
				low64k, lowbank,screenb0, hibank,scrpeek, wp_rom9, wp_roma, wp_romb, wp_rompet, iopeek, screen9,
				low32k, low32k_fram, low32k_memsel, ext_ram)
	begin

		wprot <= '0';
		if (rwb = '0') then
			-- only active if write is actually attempted
			if (cfg_mp(7) = '1') then
				-- 8296 memory expansion
				if (petio = '0' or iopeek = '0') then
					-- outside io/screen
					if (A(14) = '0') then
						wprot <= cfg_mp(0);
					else
						wprot <= cfg_mp(1);
					end if;
				end if;
			else
				-- standard memory mapping
				if (isblock8 = '1') then
					-- block 8 but outside actual screen area
					if (screen8 = '0') then
						wprot <= '1';
					end if;
				else
					if ((isblock9 = '1' and wp_rom9 = '1')
						or (isblockA = '1' and wp_romA = '1')
						or (isblockB = '1' and wp_romB = '1')
						or (isblockCtoF = '1' and wp_romPET = '1' and petio = '0')
						) then
						wprot <= '1';
					end if;
				end if;
			end if;
		end if;
					
	-----------------------------------------------------------------------
	-- physical address space generation
	--
		
		-- map upper address bits (19-15)
		if (low64k = '1' and A(15) = '0') then
			-- lower 32k of bank 0 (also during boot, where the boot image in VRAM is used)
			if (low32k_memsel = '1') then
				RA_int(19) <= lowbank(4);
			elsif (low32k_fram = '1') then
				RA_int(19) <= '0';
			else
				RA_int(19) <= '1';
			end if;
			RA_int(18 downto 15) <=	lowbank(3 downto 0);
		else
			-- any above 32k
			RA_int(19 downto 16) <=	bank(3 downto 0);
			RA_int(15) <= A(15);
			
			if (low64k = '1') then
				-- upper 32k in bank 0
				if (cfg_mp(7) = '0') then
					-- no 8296 memory
					if (screenb0 = '1' and screen8 = '1') then
						-- video bank
						RA_int(19 downto 15) <= "10001";
					else
						-- mapped bank (hibank, same values as lowbank)
						RA_int(18 downto 15) <= hibank(3 downto 0);
						if (hibank(7 downto 4) = "0000"
								or (ext_ram = '1' and hibank(7 downto 4) = "0100")) then
							RA_int(19) <= '0';
						else
							RA_int(19) <= '1';
						end if;
						-- overwrite for page9_map ($9xxx)
						if (do_page9_map = '1') then 
							RA_int(19) <= bank(3);
							RA_int(18 downto 15) <= page9_map(6 downto 3);
						end if;
					end if;
				else
					-- 8296 memory mapping

					if (scrpeek = '1' and screenb0 = '1' and screen8 = '1') then
						-- video bank
						RA_int(19 downto 15) <= "10001";
					end if;
					if (scrpeek = '0' and iopeek = '0') then
						-- bank 1
						RA_int(16) <= '1';
						-- upper or lower half
						if (A(14) = '0') then
							-- 8296 map block $8000-$bfff -> $18000-1bfff / 10000-13fff
							RA_int(15) <= cfg_mp(2);
						else
							-- 8296 map block $c000-$ffff -> $1c000-1ffff / 14000-17fff
							RA_int(15) <= cfg_mp(3);
						end if;
					end if;
				end if;
			end if;
		end if;
			
	-- map screen memory
	--
	-- note that this is only relevant for VRAM, as FRAM has A0-14 connected to the CPU
	-- directly, without mapping.
	--
	-- lower half of 4k screenwin is mapped to char memory $8xxx-Bxxx
	-- upper half of 4k screenwin is mapped into color memory $Cxxx-$Fxxx
	-- Note: vidblock maps in 2k steps; 8 positions are possible, so we
	-- get 16k char RAM at $8000-$BFFF and 16k color RAM at $C000-FFFF
	-- BUT: in 8296 mode, we directly map to video RAM, as the 8296 CRTC
	-- has 8k video RAM, using isnocolmap
	
		-- outside bank 0 -> don't map
		RA_int(14 downto 11) <= A(14 downto 11);
		if (low64k = '1') then
			if (screenb0 = '1') then
				case(A(15 downto 11)) is
				when "10000" =>
					-- $8000-$87ff video map
					-- either 8296 off, or screen peek through
					if (cfg_mp(7) = '0' or cfg_mp(5) = '1') then
						RA_int(13 downto 11) <= vidblock0;
					end if;
				when "10001" =>
					-- $8800-$8fff video map
					-- either 8296 off, or screen peek through
					if (cfg_mp(7) = '0' or cfg_mp(5) = '1') then
						if (isnocolmap = '1') then
							RA_int(13 downto 11) <= vidblock1;
						else
							RA_int(14) <= '1';	-- col ram
							RA_int(13 downto 11) <= vidblock0;
						end if;
					end if;
				when "10010" =>
					-- $9000-$97ff video map
					if (screen9 = '1') then
						RA_int(13 downto 11) <= vidblock2;
					end if;
					if (do_page9_map = '1') then
						RA_int(14 downto 12) <= page9_map(2 downto 0);
						RA_int(11) <= '0';
					end if;
				when "10011" =>
					-- $9800-$9fff video map
					if (screen9 = '1') then
						RA_int(13 downto 11) <= vidblock3;
					end if;
					if (do_page9_map = '1') then
						RA_int(14 downto 12) <= page9_map(2 downto 0);
						RA_int(11) <= '1';
					end if;
				when others =>
				end case;
			end if;
		end if;
	end process;
	
			
	-- map 1:1, in 2k blocks
	RA_int(10 downto 8) <= 
			A(10 downto 8);
				
	-- extended RAM banks $20-$2F (only with ext_ram): same physical address
	-- as banks $00-$0F (RA from bank(3:0) and A), but the upper byte lane
	is_ext <= '1' when ext_ram = '1' and bank(7 downto 4) = "0010" else '0';
	-- also for the low 32k of bank 0 mapped to the extended RAM ($e802 = $40-$5f)
	-- also for the upper 32k mapped to the extended RAM ($e80b = $40-$5f)
	ublane <= '1' when avalid = '1' and (is_ext = '1' or (low32k = '1' and low32k_ext = '1')
			or (hi32k = '1' and hi32k_ext = '1' and hi32k_ok = '1')) else '0';

	hi32k_ok <= '0' when (screenon = '1' and screen = '1') or iowin_int = '1' or buswin = '1'
			or wprot = '1' or do_page9_map = '1' or anyio = '1' else '1';

	--boota19 <= '1'; --bank(3) xor boot;
	-- boot swaps fast RAM and video RAM for the first 1M only; the extended
	-- banks keep $20-$27 = fast RAM, $28-$2F = video RAM
	boota19 <= bank(3) when is_ext = '1' else bank(3) xor boot;
	
	
	-- VRAM is second 512k of CPU, plus 4k read/write-window on $008000 ($088000 in VRAM) if screenb0 is set
	screenon <= '1' when 
				screenb0 = '1'
				-- either 8296 off, or screen peek through
				and (cfg_mp(7) = '0' or cfg_mp(5) = '1')
			else '0';
				
	buswin <= '0' when low64k = '0'
			else '1' when
				(isblockC = '1'
				and bus_window_c = '1'
				and bus_win_c_is_io = '0')
			or
				(isblock9 = '1'
				and bus_window_9 = '1'
				and bus_win_9_is_io = '0')
			else '0';

	iowin_int <= '0' when low64k = '0'
			else '1' when
--				(A(15 downto 12) = "1100"	-- addresses $cxxx
--				and bus_window_c = '1'
--				and bus_win_c_is_io = '1')
--			or
				(isblock9 = '1'	-- addresses $9xxx
				and bus_window_9 = '1'
				and bus_win_9_is_io = '1')
			else '0';
			
	vramsel_int <= '0' when avalid = '0' else
			'1' when (low64k = '1' and screenon = '1' and screen = '1') else
			'1' when (low64k = '1' and do_page9_map = '1') else
			'1' when (low32k = '1' and low32k_vram = '1') else
			'1' when (hi32k = '1' and hi32k_vram = '1' and hi32k_ok = '1') else
			boota19;

	framsel_int <= '0' when avalid='0' or boota19 = '1' else	-- not in upper half of 1M address space (is vRAM; 4-7 are ignored, only 1M addr space)
			'1' when low64k = '0' else		-- 64k-512k is RAM, i.e. all above 64k besides ROM
			low32k_fram when low32k = '1' else	-- lowest 32k is switched by low32k_fram
			'0' when (screenon = '1' and screen8 = '1') -- only disable in $8xxx to allow write to $9xxx
					or iowin_int = '1' or buswin = '1' or wprot = '1' 
					or do_page9_map ='1' else	-- not in screen window
			'1' when c8296ram = '1' else	-- upper half mapped (except peek through)
			'0' when anyio = '1' else	-- not in I/O space
			'1' when hi32k = '0' or hibank(7 downto 4) = "0000" else	-- fast RAM page (incl. 8K screen writes to $9xxx)
			hi32k_fram and hi32k_ok;	-- extended fast RAM; not for video RAM or unused pages
			
	iosel_int <= '0' when avalid='0' 
					or low64k = '0' 			-- not in lowest 64k
					or c8296ram = '1' else 	-- or if in 8296 ram instead of normal address map and no peekthrough
			'1' when petio ='1' else 
			'0';
			
	-- as iosel, but only with the normal memory map
	hsgsel <= avalid and low64k and hsgio and not(cfg_mp(7));

	iowin_int2 <= '0' when avalid = '0' 
			else iowin_int;
	
	-- avalid gating: on internal CPU cycles (VDA=VPA=0) the bank latch holds
	-- whatever was on D, which must not start a CS/A bus cycle. Without it, such
	-- cycles selected the bus and slowed loops to the 1 MHz bus clock (checked
	-- 2026-12-20 with the burn-in timer tests).
	memsel_int <= '0' when avalid = '0' else
			'1' when bank(7 downto 4) = "0001" or (low32k = '1' and low32k_memsel = '1') else
			buswin;
			
	ffsel_int <= '0' when avalid='0' else
			'1' when low64k ='1' 
				and A(15 downto 8) = x"FF" else 
			'0';

	ffsel <= ffsel_int;
	iowin <= iowin_int2;
	iosel <= iosel_int;
	memsel <= memsel_int;
	RA <= RA_int;
	framsel <= framsel_int;
	vramsel <= vramsel_int;
	
	-----------------------------------
	-- cfg
	
	CfgMP: process(reset, phi2, rwb, cfgld, D)
	begin
		if (reset ='1') then
			cfg_mp <= (others => '0');
		elsif (falling_edge(phi2)) then
			if (cfgld = '1' and rwb = '0') then
				cfg_mp <= D;
			end if;
		end if;
	end process;
	
	
end Behavioral;

