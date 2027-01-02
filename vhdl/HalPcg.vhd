----------------------------------------------------------------------------------
-- HalPcg: the HAL PCG-6500 programmable character generator
--
-- The PCG-6500 (HAL Laboratory, 1979) replaces screen codes $40-$7F of the
-- lower/upper case character set (VIA CA2 = 1) with 64 characters in RAM.
-- Programs load the RAM through the user port, PA0-PA7 of the VIA at $e840.
-- This module watches the CPU writes to the VIA's port A output register
-- ($e841, $e84f) and data direction register ($e843), and writes the bytes
-- into a copy of the character set in the video RAM instead. The video
-- controller then takes the character data from that copy (see Top, hal_en).
--
-- The real VIA stays where it is; reads and the other VIA registers do not
-- matter here. The pins of port A are ORA where DDRA is 1, and high (the
-- TTL inputs of the card) where DDRA is 0.
--
-- User port protocol (from the card's manual and schematic):
--
--   PA7 PA6 PA5
--    1   1   x   PA0-3 -> data bits 4-7   (latches are open while selected,
--    1   0   x   PA0-3 -> data bits 0-3    so they keep the value of the
--    0   1   x   PA0-3 -> address bits 5-8 last write that selected them)
--    x   x   0->1  write: address bits 0-3 = PA0-3, bit 4 = PA4
--
--   address = 8 * (code - $40) + line, code $40-$7F, line 0-7 (top to bottom)
--   data:    bit 7 is the leftmost pixel
--
-- Each byte is written twice into the copy: at code $40-$7F, and inverted at
-- code $C0-$FF, as the reverse characters (the Ultra-PET character set has
-- them as their own characters; the PET inverts the character ROM output).
-- The copy has 16 bytes per character; only lines 0-7 are written.
--
-- Only while en is 1 are bytes taken and written; ORA and DDRA are always
-- followed, so the pin state is right when the card is switched on.
--
-- The two video RAM writes need two slots; the next byte can come after
-- that. A program needs at least nine VIA writes per byte.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use ieee.numeric_std.all;

entity HalPcg is
	Generic (
		-- the 8k block of the character set copy in the video RAM (VA 18-13):
		-- block 1 = $02000 in the video RAM, $082000 for the CPU
		BASE: std_logic_vector(18 downto 13) := "000001";
		-- false: port A from the CPU writes to ORA/DDRA (via_wr, regsel, din);
		-- true: port A pins from a shadow VIA (pa_in), see USERPORT_VIA in Top.vhd
		EXT_PA: boolean := false
	);
	Port (
		-- CPU side (phi2 domain)
		phi2: in std_logic;
		en: in std_logic;			-- card switched on
		via_wr: in std_logic;		-- CPU write to $e840-$e84f
		regsel: in std_logic_vector(3 downto 0);
		din: in std_logic_vector(7 downto 0);
		-- EXT_PA: levels of the port A pins, any clock domain (sampled with qclk)
		pa_in: in std_logic_vector(7 downto 0);

		-- video RAM side (qclk domain, falling edge)
		qclk: in std_logic;
		slot_ce: in std_logic;		-- the arbiter decides the next slot (cp10)
		grant: in std_logic;		-- the next slot is ours (at slot_ce)
		req: out std_logic;			-- wants a slot
		wr: out std_logic;			-- the current slot is a write of ours
		addr: out std_logic_vector(19 downto 0);	-- for the current slot
		data: out std_logic_vector(7 downto 0);

		reset: in std_logic
	);
end HalPcg;

architecture Behavioral of HalPcg is

	-- phi2 domain
	signal ora: std_logic_vector(7 downto 0);
	signal ddra: std_logic_vector(7 downto 0);
	signal pa5: std_logic;		-- PA5 after the last write
	signal d_hi: std_logic_vector(3 downto 0);
	signal d_lo: std_logic_vector(3 downto 0);
	signal a_hi: std_logic_vector(3 downto 0);
	signal w_addr: std_logic_vector(8 downto 0);	-- byte to write
	signal w_data: std_logic_vector(7 downto 0);
	signal w_tgl: std_logic;						-- toggles per byte

	-- qclk domain
	signal tgl_s1, tgl_s2, tgl_s3: std_logic;
	signal req_int: std_logic;
	signal second: std_logic;	-- next is the inverted write
	signal q_addr: std_logic_vector(8 downto 0);
	signal q_data: std_logic_vector(7 downto 0);

begin

	snoop_g: if not EXT_PA generate
	via_p: process(phi2, reset)
		variable o, d, pa: std_logic_vector(7 downto 0);
		variable dh, dl, ah: std_logic_vector(3 downto 0);
	begin
		if (reset = '1') then
			-- as the VIA after reset: all pins inputs, so high
			ora <= (others => '0');
			ddra <= (others => '0');
			pa5 <= '1';
			w_tgl <= '0';
		elsif (falling_edge(phi2)) then
			if (via_wr = '1' and (regsel = x"1" or regsel = x"f" or regsel = x"3")) then
				o := ora;
				d := ddra;
				if (regsel = x"3") then
					d := din;
				else
					o := din;
				end if;
				ora <= o;
				ddra <= d;
				pa := o or not(d);

				dh := d_hi;
				dl := d_lo;
				ah := a_hi;
				if (en = '1') then
					case pa(7 downto 6) is
					when "11" => dh := pa(3 downto 0);
					when "10" => dl := pa(3 downto 0);
					when "01" => ah := pa(3 downto 0);
					when others => null;
					end case;
					d_hi <= dh;
					d_lo <= dl;
					a_hi <= ah;
					if (pa(5) = '1' and pa5 = '0') then
						w_addr <= ah & pa(4 downto 0);
						w_data <= dh & dl;
						w_tgl <= not(w_tgl);
					end if;
				end if;
				pa5 <= pa(5);
			end if;
		end if;
	end process;
	end generate;

	-- port A pins from the shadow VIA. They change together on an edge of
	-- the bus phi2 and then stay for at least a microsecond; a value is taken
	-- when two samples in a row are the same. The latches of the card are
	-- transparent, so any change of the pins counts (not only writes).
	ext_g: if EXT_PA generate
	signal pa_s1, pa_s2, pa_s3, pa_st: std_logic_vector(7 downto 0);
	begin
	ext_p: process(qclk)
		variable pa: std_logic_vector(7 downto 0);
		variable dh, dl, ah: std_logic_vector(3 downto 0);
	begin
		if (falling_edge(qclk)) then
			pa_s1 <= pa_in;
			pa_s2 <= pa_s1;
			pa_s3 <= pa_s2;
			if (reset = '1') then
				pa_st <= (others => '1');
				pa5 <= '1';
				w_tgl <= '0';
			elsif (pa_s2 = pa_s3 and pa_s3 /= pa_st) then
				pa := pa_s3;
				pa_st <= pa;
				dh := d_hi;
				dl := d_lo;
				ah := a_hi;
				if (en = '1') then
					case pa(7 downto 6) is
					when "11" => dh := pa(3 downto 0);
					when "10" => dl := pa(3 downto 0);
					when "01" => ah := pa(3 downto 0);
					when others => null;
					end case;
					d_hi <= dh;
					d_lo <= dl;
					a_hi <= ah;
					if (pa(5) = '1' and pa5 = '0') then
						w_addr <= ah & pa(4 downto 0);
						w_data <= dh & dl;
						w_tgl <= not(w_tgl);
					end if;
				end if;
				pa5 <= pa(5);
			end if;
		end if;
	end process;
	end generate;

	-- w_addr / w_data are set at least two qclk before the toggle arrives
	-- here, and stay until the next byte (nine VIA writes later)
	ram_p: process(qclk)
	begin
		if (falling_edge(qclk)) then
			if (reset = '1') then
				tgl_s1 <= '0';
				tgl_s2 <= '0';
				tgl_s3 <= '0';
				req_int <= '0';
				second <= '0';
				wr <= '0';
			else
				tgl_s1 <= w_tgl;
				tgl_s2 <= tgl_s1;
				tgl_s3 <= tgl_s2;
				-- wr must be exactly one slot long: in Top, it also selects the
				-- RAM write data
				if (slot_ce = '1') then
					wr <= grant and req_int;
					if (grant = '1' and req_int = '1') then
						-- VA: block, upper set (CA2 = 1), code, 0, line
						addr <= '0' & BASE & '1' & second & '1' & q_addr(8 downto 3)
								& '0' & q_addr(2 downto 0);
						if (second = '0') then
							data <= q_data;
							second <= '1';
						else
							data <= not(q_data);
							req_int <= '0';
						end if;
					end if;
				end if;
				-- a new byte (wins over the slot above)
				if (tgl_s2 /= tgl_s3) then
					q_addr <= w_addr;
					q_data <= w_data;
					req_int <= '1';
					second <= '0';
				end if;
			end if;
		end if;
	end process;

	req <= req_int;

end Behavioral;
