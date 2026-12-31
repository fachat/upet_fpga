----------------------------------------------------------------------------------
-- EF936x: drawing engine compatible with the Thomson EF9365 / EF9366 graphic
-- display processors, as used on the "HSG" (High Speed Graphics) board of the PET.
--
-- Only the drawing part of the chip is here; the picture is displayed by the
-- Viccy. The engine draws lines, characters and blocks into the video RAM, one
-- pixel at a time, with 1, 2 or 4 bits per pixel.
--
-- Registers: rs(4) = '0': the 16 registers of the chip, as in the datasheet
--            rs(4) = '1': extensions (where and how to draw), see VIDEO.md
-- The registers do not depend on the Viccy, so that they can also be mapped to
-- another address, with rs(4) = '0', to look like an HSG board.
--
-- Clocks:
-- - The CPU accesses the registers with phi2. All registers are in the qclk domain:
--   phi2 falls at F0 (dotclk = "11", see TIMING.md), where the written data is taken
--   into wr_data. It is used at F2 (dotclk = "01"), two qclk later. The next access
--   can end four qclk after F0 at the earliest.
-- - STATUS (st_vis) only changes at F2, so it is stable when phi2 falls. Reading it
--   clears the interrupt flags that were shown (st_seen), but not one that has
--   been set since.
--
-- Drawing:
-- - gen_p executes the commands and produces dots (g_*)
-- - pipe_p computes the address of the dot, and drops dots outside of the window
-- - mem_p reads the byte, changes the pixel, and writes the byte back.
--   mem_lock is set between the read and the write, so that the CPU cannot write
--   to the same byte in between.
-- A dot needs two RAM slots, a byte of the clear screen commands one.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity EF936x is
	Generic (
		-- '1': 1 MByte video RAM, bank bit 3 selects the upper byte lane
		HAS_EXT_RAM: std_logic := '0'
	);
	Port (
		-- CPU interface
		phi2: in std_logic;
		sel: in std_logic;
		rs: in std_logic_vector(4 downto 0);
		rwb: in std_logic;
		din: in std_logic_vector(7 downto 0);
		dout: out std_logic_vector(7 downto 0);
		irq: out std_logic;
		irq_clr: in std_logic;		-- when phi2 falls: clear the interrupt flags, as a read of STATUS

		qclk: in std_logic;
		dotclk: in std_logic_vector(1 downto 0);
		vblank: in std_logic;		-- '1' outside of the displayed lines

		-- video RAM. mem_gnt is sampled at F0, together with mem_req; the slot is
		-- from there to the next F0. mem_addr is stable during the slot. The write data
		-- is stable from F1 on, the read data is taken at the end of the slot.
		mem_req: out std_logic;
		mem_we: out std_logic;		-- type of the requested slot
		mem_lock: out std_logic;	-- write of a read-modify-write
		mem_gnt: in std_logic;
		mem_addr: out std_logic_vector(19 downto 0);
		mem_dout: out std_logic_vector(7 downto 0);
		mem_din: in std_logic_vector(7 downto 0);

		-- HSG card (see Top.vhd)
		hsg_xor: in std_logic := '0';	-- same as r85 bit 4
		hsg_page: in std_logic := '0';	-- draw in the other 16k page, i.e. invert address bit 14
		o_base: out std_logic_vector(7 downto 0);	-- r80
		o_bank: out std_logic_vector(3 downto 0);	-- r81
		o_256: out std_logic;		-- 256 lines, i.e. EF9366
		o_data: out std_logic_vector(7 downto 0);	-- r89

		reset: in std_logic
	);
end EF936x;

architecture Behavioral of EF936x is

	type T_GEN is (
		GEN_IDLE,	-- ready for a command
		GEN_DECODE,
		GEN_VMAX,	-- vector: use the larger projection for both
		GEN_VAXIS,	-- vector: ignore one projection
		GEN_VINIT,	-- vector: major and minor axis
		GEN_VDOT,	-- vector: one dot per state
		GEN_CFETCH,	-- character: wait for the ROM
		GEN_CDOT,	-- character: one dot per state
		GEN_CEND,	-- character: next position
		GEN_CLEAR,	-- one byte per state
		GEN_READ,	-- read the byte at X/Y
		GEN_DRAIN	-- wait until all is written
	);
	type T_MEM is (
		MS_IDLE,
		MS_REQ,	-- wait for a slot
		MS_RD,		-- read slot
		MS_WREQ,	-- wait for the slot to write back
		MS_WR		-- write slot
	);

	component EF936xFont is
		Port (
			qclk: in std_logic;
			addr: in std_logic_vector(9 downto 0);
			data: out std_logic_vector(7 downto 0)
		);
	end component;

	-- clock phases, for the falling edge of qclk
	signal ce_f0: std_logic;	-- end of a RAM slot, phi2 falls
	signal ce_f2: std_logic;	-- middle of a RAM slot

	-- register access, phi2 domain
	signal wr_data: std_logic_vector(7 downto 0);
	signal wr_rs: std_logic_vector(4 downto 0);
	signal wr_tgl: std_logic;
	signal clr_tgl: std_logic;
	signal st_seen: std_logic_vector(2 downto 0);
	-- the same, qclk domain
	signal wr_ack: std_logic;
	signal wr_stb: std_logic;
	signal wr_cmd: std_logic;
	signal clr_ack: std_logic;

	-- registers of the chip
	signal cmd: std_logic_vector(7 downto 0);
	signal ctrl1: std_logic_vector(6 downto 0);
	signal ctrl2: std_logic_vector(3 downto 0);
	signal csize: std_logic_vector(7 downto 0);
	signal deltax: unsigned(7 downto 0);
	signal deltay: unsigned(7 downto 0);
	signal xpos: unsigned(11 downto 0);
	signal ypos: unsigned(11 downto 0);

	-- extensions
	signal ext_base: std_logic_vector(7 downto 0);
	signal ext_bank: std_logic_vector(7 downto 0);
	signal ext_size: std_logic_vector(1 downto 0);
	signal ext_pen: std_logic_vector(3 downto 0);
	signal ext_ers: std_logic_vector(3 downto 0);
	signal ext_var: std_logic_vector(1 downto 0);
	signal ext_xor: std_logic;
	signal ext_bpl: std_logic_vector(7 downto 0);
	signal ext_hgt: std_logic_vector(9 downto 0);
	signal ext_data: std_logic_vector(7 downto 0);
	signal xor_on: std_logic;		-- r85 bit 4, or from the HSG card
	signal base: std_logic_vector(7 downto 0);	-- r80, with the page of the HSG card

	-- drawing window
	signal win_free: std_logic;		-- free size, no EF936x variant
	signal bpl: unsigned(8 downto 0);	-- bytes per line in memory
	signal win_w: unsigned(8 downto 0);	-- width in bytes
	signal win_h: unsigned(9 downto 0);	-- height in lines
	signal bank_ok: std_logic;

	-- status and interrupts
	signal ready: std_logic;
	signal ready_d: std_logic;
	signal outside: std_logic;
	signal vb_s: std_logic_vector(2 downto 0);
	signal lp_wait: std_logic;		-- light pen: wait for the start of the frame
	signal lp_run: std_logic;		-- light pen: wait for the end of the frame
	signal lp_done: std_logic;
	signal lp_done_d: std_logic;
	signal irq_flags: std_logic_vector(2 downto 0);	-- ready, vertical blanking, light pen
	signal st_vis: std_logic_vector(6 downto 0);

	-- command execution
	signal gen: T_GEN;
	signal v_dx: unsigned(7 downto 0);
	signal v_dy: unsigned(7 downto 0);
	signal v_steep: std_logic;
	signal v_maj: unsigned(7 downto 0);
	signal v_min: unsigned(7 downto 0);
	signal v_err: unsigned(7 downto 0);
	signal v_cnt: unsigned(7 downto 0);
	signal v_pat: unsigned(3 downto 0);
	signal v_on: std_logic;
	signal v_sum: unsigned(8 downto 0);
	signal v_dif: unsigned(8 downto 0);

	signal c_small: std_logic;		-- 4 x 4 block
	signal c_col: unsigned(2 downto 0);
	signal c_row: unsigned(2 downto 0);
	signal c_psub: unsigned(3 downto 0);
	signal c_qsub: unsigned(3 downto 0);
	signal c_x: unsigned(6 downto 0);	-- position in the character
	signal c_y: unsigned(6 downto 0);
	signal c_tx: unsigned(7 downto 0);	-- same as c_x, with tilt
	signal c_adv: unsigned(6 downto 0);
	signal rom_addr: std_logic_vector(9 downto 0);
	signal rom_data: std_logic_vector(7 downto 0);

	signal clr_byte: unsigned(7 downto 0);
	signal clr_line: unsigned(9 downto 0);
	signal clr_ers: std_logic;		-- clear screen always uses the eraser

	-- output of gen_p: X is in pixels, or in bytes for g_full
	signal g_valid: std_logic;
	signal g_full: std_logic;		-- write a full byte
	signal g_rd: std_logic;			-- only read
	signal g_ers: std_logic;		-- eraser, not pen
	signal g_x: unsigned(11 downto 0);
	signal g_y: unsigned(11 downto 0);

	-- address pipeline; all stages move at the same time
	signal p_ce: std_logic;
	signal a_valid, b_valid, c_valid, d_valid: std_logic;
	signal a_full, b_full, c_full, d_full: std_logic;
	signal a_rd, b_rd, c_rd, d_rd: std_logic;
	signal a_ers, b_ers, c_ers, d_ers: std_logic;
	signal a_sub, b_sub, c_sub, d_sub: std_logic_vector(2 downto 0);
	signal a_xb: unsigned(10 downto 0);
	signal a_y: unsigned(11 downto 0);
	signal b_ok, c_ok, d_ok: std_logic;
	signal b_xb, c_xb: unsigned(7 downto 0);
	signal b_line: unsigned(9 downto 0);
	signal c_offs: unsigned(18 downto 0);
	signal d_addr: unsigned(20 downto 0);
	signal d_in: std_logic;			-- in the window, and in the video RAM
	signal d_use: std_logic;		-- valid address in d_addr

	-- memory access
	signal mem: T_MEM;
	signal mem_last: std_logic;		-- last slot of an access
	signal m_load: std_logic;
	signal m_addr: std_logic_vector(19 downto 0);
	signal m_full: std_logic;
	signal m_rd: std_logic;
	signal m_ers: std_logic;
	signal m_mask: std_logic_vector(7 downto 0);
	signal m_rdata: std_logic_vector(7 downto 0);
	signal m_wdata: std_logic_vector(7 downto 0);

	function To_Std_Logic(L: BOOLEAN) return std_logic is
	begin
		if L then
			return('1');
		else
			return('0');
		end if;
	end function To_Std_Logic;

	-- X coordinate to byte in line
	function to_byte(x: unsigned(11 downto 0); size: std_logic_vector(1 downto 0)) return unsigned is
	begin
		case (size) is
		when "00" =>
			return "00" & x(11 downto 3);
		when "01" =>
			return "0" & x(11 downto 2);
		when others =>
			return x(11 downto 1);
		end case;
	end function to_byte;

	-- bits of a pixel in the byte. The leftmost pixel is in the highest bits
	function to_mask(x: std_logic_vector(2 downto 0); size: std_logic_vector(1 downto 0)) return std_logic_vector is
		variable m: std_logic_vector(7 downto 0);
	begin
		m := (others => '0');
		for i in 0 to 7 loop
			case (size) is
			when "00" =>
				m(7 - i) := To_Std_Logic(to_integer(unsigned(x)) = i);
			when "01" =>
				m(7 - i) := To_Std_Logic(to_integer(unsigned(x(1 downto 0))) = i / 2);
			when others =>
				m(7 - i) := To_Std_Logic(to_integer(unsigned(x(0 downto 0))) = i / 4);
			end case;
		end loop;
		return m;
	end function to_mask;

	-- a byte full of pixels of the same colour
	function to_fill(col: std_logic_vector(3 downto 0); size: std_logic_vector(1 downto 0)) return std_logic_vector is
		variable f: std_logic_vector(7 downto 0);
	begin
		case (size) is
		when "00" =>
			f := (others => col(0));
		when "01" =>
			f := col(1 downto 0) & col(1 downto 0) & col(1 downto 0) & col(1 downto 0);
		when others =>
			f := col & col;
		end case;
		return f;
	end function to_fill;

begin

	ce_f0 <= '1' when dotclk = "11" else '0';
	ce_f2 <= '1' when dotclk = "01" else '0';

	------------------------------------------------------
	-- register access

	cpu_p: process(phi2, reset)
	begin
		if (reset = '1') then
			wr_data <= (others => '0');
			wr_rs <= (others => '0');
			wr_tgl <= '0';
			clr_tgl <= '0';
			st_seen <= (others => '0');
		elsif (falling_edge(phi2)) then
			if (sel = '1' and rwb = '0') then
				wr_data <= din;
				wr_rs <= rs;
				wr_tgl <= not(wr_tgl);
			end if;
			if ((sel = '1' and rwb = '1' and rs = "00000") or irq_clr = '1') then
				st_seen <= st_vis(6 downto 4);
				clr_tgl <= not(clr_tgl);
			end if;
		end if;
	end process;

	wr_stb <= ce_f2 and (wr_tgl xor wr_ack);
	wr_cmd <= '1' when wr_stb = '1' and wr_rs = "00000" else '0';

	dout_p: process(rs, st_vis, ctrl1, ctrl2, csize, deltax, deltay, xpos, ypos,
			ext_base, ext_bank, ext_size, ext_pen, ext_ers, ext_var, ext_xor,
			ext_bpl, ext_hgt, ext_data)
	begin
		dout <= (others => '0');
		case (rs) is
		when "00000" =>
			dout(6 downto 0) <= st_vis;
			dout(7) <= st_vis(4) or st_vis(5) or st_vis(6);
		when "00001" =>
			dout(6 downto 0) <= ctrl1;
		when "00010" =>
			dout(3 downto 0) <= ctrl2;
		when "00011" =>
			dout <= csize;
		when "00101" =>
			dout <= std_logic_vector(deltax);
		when "00111" =>
			dout <= std_logic_vector(deltay);
		when "01000" =>
			dout(3 downto 0) <= std_logic_vector(xpos(11 downto 8));
		when "01001" =>
			dout <= std_logic_vector(xpos(7 downto 0));
		when "01010" =>
			dout(3 downto 0) <= std_logic_vector(ypos(11 downto 8));
		when "01011" =>
			dout <= std_logic_vector(ypos(7 downto 0));
		when "01100" | "01101" =>
			-- light pen position; no light pen
			dout <= (others => '0');
		when "00100" | "00110" | "01110" | "01111" =>
			-- reserved registers
			dout <= (others => '1');
		when "10000" =>
			dout <= ext_base;
		when "10001" =>
			dout <= ext_bank;
		when "10010" =>
			dout(1 downto 0) <= ext_size;
		when "10011" =>
			dout(3 downto 0) <= ext_pen;
		when "10100" =>
			dout(3 downto 0) <= ext_ers;
		when "10101" =>
			dout(1 downto 0) <= ext_var;
			dout(4) <= ext_xor;
		when "10110" =>
			dout <= ext_bpl;
		when "10111" =>
			dout <= ext_hgt(7 downto 0);
		when "11000" =>
			dout(1 downto 0) <= ext_hgt(9 downto 8);
		when "11001" =>
			dout <= ext_data;
		when others =>
			null;
		end case;
	end process;

	-- the extension registers are only changed by the CPU
	ext_p: process(qclk, reset)
	begin
		if (reset = '1') then
			ext_base <= (others => '0');
			ext_bank <= (others => '0');
			ext_size <= "00";
			ext_pen <= "0001";
			ext_ers <= "0000";
			ext_var <= "00";
			ext_xor <= '0';
			ext_bpl <= x"40";
			ext_hgt <= (others => '0');
		elsif (falling_edge(qclk)) then
			if (wr_stb = '1') then
				case (wr_rs) is
				when "10000" =>
					ext_base <= wr_data;
				when "10001" =>
					ext_bank <= wr_data;
				when "10010" =>
					ext_size <= wr_data(1 downto 0);
				when "10011" =>
					ext_pen <= wr_data(3 downto 0);
				when "10100" =>
					ext_ers <= wr_data(3 downto 0);
				when "10101" =>
					ext_var <= wr_data(1 downto 0);
					ext_xor <= wr_data(4);
				when "10110" =>
					ext_bpl <= wr_data;
				when "10111" =>
					ext_hgt(7 downto 0) <= wr_data;
				when "11000" =>
					ext_hgt(9 downto 8) <= wr_data(1 downto 0);
				when others =>
					null;
				end case;
			end if;
		end if;
	end process;

	hsg_p: process(qclk)
	begin
		if (falling_edge(qclk)) then
			xor_on <= ext_xor or hsg_xor;
			base <= ext_base;
			base(6) <= ext_base(6) xor hsg_page;
		end if;
	end process;

	o_base <= ext_base;
	o_bank <= ext_bank(3 downto 0);
	o_256 <= '1' when ext_var = "01" else '0';
	o_data <= ext_data;

	------------------------------------------------------
	-- drawing window

	win_free <= ext_var(1);

	-- 0 is 256 bytes per line
	bpl(8) <= '1' when ext_bpl = x"00" else '0';
	bpl(7 downto 0) <= unsigned(ext_bpl);

	-- the variants of the chip are always 64 bytes wide, i.e. 512, 256 or 128 pixels
	win_w <= bpl when win_free = '1' else
			to_unsigned(64, 9);
	win_h <= unsigned(ext_hgt) when win_free = '1' else
			to_unsigned(256, 10) when ext_var(0) = '1' else
			to_unsigned(512, 10);

	-- no writes when a bank is selected that does not exist
	bank_ok <= '1' when ext_bank(7 downto 4) = "0000" and (HAS_EXT_RAM = '1' or ext_bank(3) = '0')
			else '0';

	------------------------------------------------------
	-- status and interrupts

	ready <= '1' when gen = GEN_IDLE else '0';
	lp_done <= not(lp_wait or lp_run);
	outside <= '1' when to_byte(xpos, ext_size) >= win_w or ypos >= win_h else '0';

	status_p: process(qclk, reset)
	begin
		if (reset = '1') then
			wr_ack <= '0';
			clr_ack <= '0';
			vb_s <= (others => '0');
			ready_d <= '1';
			lp_done_d <= '1';
			lp_wait <= '0';
			lp_run <= '0';
			irq_flags <= (others => '0');
			st_vis <= "0000101";
			irq <= '0';
		elsif (falling_edge(qclk)) then
			vb_s <= vb_s(1 downto 0) & vblank;
			ready_d <= ready;
			lp_done_d <= lp_done;

			if (ce_f2 = '1') then
				wr_ack <= wr_tgl;
				clr_ack <= clr_tgl;
				if (clr_ack /= clr_tgl) then
					irq_flags <= irq_flags and not(st_seen);
				end if;
			end if;
			-- set on the rising edge of the signal only, and only if enabled
			if (lp_done = '1' and lp_done_d = '0' and ctrl1(4) = '1') then
				irq_flags(0) <= '1';
			end if;
			if (vb_s(1) = '1' and vb_s(2) = '0' and ctrl1(5) = '1') then
				irq_flags(1) <= '1';
			end if;
			if (ready = '1' and ready_d = '0' and ctrl1(6) = '1') then
				irq_flags(2) <= '1';
			end if;
			irq <= irq_flags(0) or irq_flags(1) or irq_flags(2);

			-- There is no light pen, so a light pen sequence always ends with the
			-- frame, without a position
			if (gen = GEN_DECODE and (cmd = x"08" or cmd = x"09")) then
				lp_wait <= '1';
				lp_run <= '0';
			elsif (vb_s(1) = '0' and vb_s(2) = '1' and lp_wait = '1') then
				lp_wait <= '0';
				lp_run <= '1';
			elsif (vb_s(1) = '1' and vb_s(2) = '0') then
				lp_run <= '0';
			end if;

			if (ce_f2 = '1') then
				st_vis(0) <= lp_done;
				st_vis(1) <= vb_s(1);
				-- not ready any more in the CPU cycle after the write to CMD
				st_vis(2) <= ready and not(wr_cmd);
				st_vis(3) <= outside;
				if (clr_ack /= clr_tgl) then
					st_vis(6 downto 4) <= irq_flags and not(st_seen);
				else
					st_vis(6 downto 4) <= irq_flags;
				end if;
			end if;
		end if;
	end process;

	------------------------------------------------------
	-- command execution

	-- Bresenham. The start value (v_maj / 2) gives the example in the datasheet
	v_sum <= ('0' & v_err) + ('0' & v_min);
	v_dif <= v_sum - ('0' & v_maj);

	-- continuous; 2 on, 2 off; 4 on, 4 off; 10 on, 2 off, 2 on, 2 off
	v_on <= '1' when ctrl2(1 downto 0) = "00" else
			not(v_pat(1)) when ctrl2(1 downto 0) = "01" else
			not(v_pat(2)) when ctrl2(1 downto 0) = "10" else
			To_Std_Logic(v_pat < 10 or v_pat(3 downto 1) = "110");

	c_tx <= ('0' & c_x) + ('0' & c_y) when ctrl2(2) = '1' else
			'0' & c_x;

	rom_addr <= cmd(6 downto 0) & std_logic_vector(c_col);

	font: EF936xFont
	port map (
		qclk,
		rom_addr,
		rom_data
	);

	gen_p: process(qclk, reset)
		variable g_free: std_logic;
		variable p1: unsigned(4 downto 0);
	begin
		if (reset = '1') then
			gen <= GEN_IDLE;
			cmd <= (others => '0');
			ctrl1 <= (others => '0');
			ctrl2 <= (others => '0');
			csize <= x"11";
			deltax <= (others => '0');
			deltay <= (others => '0');
			xpos <= (others => '0');
			ypos <= (others => '0');
			g_valid <= '0';
			g_full <= '0';
			g_rd <= '0';
			g_ers <= '0';
			g_x <= (others => '0');
			g_y <= (others => '0');
			v_dx <= (others => '0');
			v_dy <= (others => '0');
			v_steep <= '0';
			v_maj <= (others => '0');
			v_min <= (others => '0');
			v_err <= (others => '0');
			v_cnt <= (others => '0');
			v_pat <= (others => '0');
			c_small <= '0';
			c_col <= (others => '0');
			c_row <= (others => '0');
			c_psub <= (others => '0');
			c_qsub <= (others => '0');
			c_x <= (others => '0');
			c_y <= (others => '0');
			c_adv <= (others => '0');
			clr_byte <= (others => '0');
			clr_line <= (others => '0');
			clr_ers <= '0';
		elsif (falling_edge(qclk)) then

			if (wr_stb = '1') then
				case (wr_rs) is
				when "00001" =>
					ctrl1 <= wr_data(6 downto 0);
				when "00010" =>
					ctrl2 <= wr_data(3 downto 0);
				when "00011" =>
					csize <= wr_data;
				when "00101" =>
					deltax <= unsigned(wr_data);
				when "00111" =>
					deltay <= unsigned(wr_data);
				when "01000" =>
					xpos(11 downto 8) <= unsigned(wr_data(3 downto 0));
				when "01001" =>
					xpos(7 downto 0) <= unsigned(wr_data);
				when "01010" =>
					ypos(11 downto 8) <= unsigned(wr_data(3 downto 0));
				when "01011" =>
					ypos(7 downto 0) <= unsigned(wr_data);
				when others =>
					null;
				end case;
			end if;

			g_free := not(g_valid) or p_ce;
			if (p_ce = '1') then
				g_valid <= '0';
			end if;

			case (gen) is
			when GEN_IDLE =>
				-- a write to CMD while a command is executed is ignored
				if (wr_cmd = '1') then
					cmd <= wr_data;
					gen <= GEN_DECODE;
				end if;

			when GEN_DECODE =>
				gen <= GEN_DRAIN;
				g_full <= '0';
				g_rd <= '0';
				clr_ers <= '0';
				v_cnt <= (others => '0');
				v_pat <= (others => '0');
				c_small <= '0';
				c_col <= (others => '0');
				c_row <= (others => '0');
				c_psub <= (others => '0');
				c_qsub <= (others => '0');
				c_x <= (others => '0');
				c_y <= (others => '0');
				clr_byte <= (others => '0');
				clr_line <= (others => '0');

				if (cmd(7) = '1') then
					-- small vector
					v_dx <= "000000" & unsigned(cmd(6 downto 5));
					v_dy <= "000000" & unsigned(cmd(4 downto 3));
					gen <= GEN_VAXIS;
				elsif (cmd(6 downto 5) /= "00") then
					-- character
					gen <= GEN_CFETCH;
				elsif (cmd(4) = '1') then
					-- vector
					v_dx <= deltax;
					v_dy <= deltay;
					if (cmd(3) = '1') then
						gen <= GEN_VMAX;
					else
						gen <= GEN_VAXIS;
					end if;
				else
					case (cmd(3 downto 0)) is
					when x"0" =>
						ctrl1(1) <= '1';	-- pen
					when x"1" =>
						ctrl1(1) <= '0';	-- eraser
					when x"2" =>
						ctrl1(0) <= '1';	-- down
					when x"3" =>
						ctrl1(0) <= '0';	-- up
					when x"4" =>
						clr_ers <= '1';
						gen <= GEN_CLEAR;
					when x"5" =>
						xpos <= (others => '0');
						ypos <= (others => '0');
					when x"6" =>
						xpos <= (others => '0');
						ypos <= (others => '0');
						clr_ers <= '1';
						gen <= GEN_CLEAR;
					when x"7" =>
						xpos <= (others => '0');
						ypos <= (others => '0');
						ctrl1 <= (others => '0');
						ctrl2 <= (others => '0');
						csize <= x"11";
						deltax <= (others => '0');
						deltay <= (others => '0');
						clr_ers <= '1';
						gen <= GEN_CLEAR;
					when x"8" | x"9" =>
						null;	-- light pen, see status_p
					when x"a" =>
						gen <= GEN_CFETCH;
					when x"b" =>
						c_small <= '1';
						gen <= GEN_CFETCH;
					when x"c" =>
						gen <= GEN_CLEAR;
					when x"d" =>
						xpos <= (others => '0');
					when x"e" =>
						ypos <= (others => '0');
					when others =>
						gen <= GEN_READ;
					end case;
				end if;

			-- vectors. cmd(0) = '1': direction by the signs in cmd(1) for X and cmd(2)
			-- for Y; '0': along an axis, which is X if cmd(1) = cmd(2)
			when GEN_VMAX =>
				if (v_dx > v_dy) then
					v_dy <= v_dx;
				else
					v_dx <= v_dy;
				end if;
				gen <= GEN_VAXIS;
			when GEN_VAXIS =>
				if (cmd(0) = '0') then
					if (cmd(1) = cmd(2)) then
						v_dy <= (others => '0');
					else
						v_dx <= (others => '0');
					end if;
				end if;
				gen <= GEN_VINIT;
			when GEN_VINIT =>
				if (v_dy > v_dx) then
					v_steep <= '1';
					v_maj <= v_dy;
					v_min <= v_dx;
					v_err <= '0' & v_dy(7 downto 1);
				else
					v_steep <= '0';
					v_maj <= v_dx;
					v_min <= v_dy;
					v_err <= '0' & v_dx(7 downto 1);
				end if;
				gen <= GEN_VDOT;
			when GEN_VDOT =>
				if (g_free = '1') then
					g_valid <= ctrl1(0) and v_on;
					g_ers <= not(ctrl1(1));
					g_x <= xpos;
					g_y <= ypos;
					if (v_cnt = v_maj) then
						-- X and Y stay on the last dot
						gen <= GEN_DRAIN;
					else
						v_cnt <= v_cnt + 1;
						v_pat <= v_pat + 1;
						if (v_dif(8) = '0') then
							v_err <= v_dif(7 downto 0);
						else
							v_err <= v_sum(7 downto 0);
						end if;
						if (v_steep = '0' or v_dif(8) = '0') then
							if (cmd(1) = '1') then
								xpos <= xpos - 1;
							else
								xpos <= xpos + 1;
							end if;
						end if;
						if (v_steep = '1' or v_dif(8) = '0') then
							if (cmd(2) = '1') then
								ypos <= ypos - 1;
							else
								ypos <= ypos + 1;
							end if;
						end if;
					end if;
				end if;

			-- characters, column by column from the bottom to the top.
			-- X and Y only change at the end
			when GEN_CFETCH =>
				gen <= GEN_CDOT;
			when GEN_CDOT =>
				if (g_free = '1') then
					g_valid <= ctrl1(0) and rom_data(to_integer(c_row));
					g_ers <= not(ctrl1(1));
					if (ctrl2(3) = '1') then
						g_x <= xpos - c_y;
						g_y <= ypos + c_tx;
					else
						g_x <= xpos + c_tx;
						g_y <= ypos + c_y;
					end if;
					c_y <= c_y + 1;
					c_qsub <= c_qsub + 1;
					-- a scaling factor of 0 is 16
					if (c_qsub + 1 = unsigned(csize(3 downto 0))) then
						c_qsub <= (others => '0');
						c_row <= c_row + 1;
						if (c_row = 7 or (c_small = '1' and c_row = 3)) then
							c_row <= (others => '0');
							c_y <= (others => '0');
							c_x <= c_x + 1;
							c_psub <= c_psub + 1;
							if (c_psub + 1 = unsigned(csize(7 downto 4))) then
								c_psub <= (others => '0');
								c_col <= c_col + 1;
								gen <= GEN_CFETCH;
								if (c_col = 4 or (c_small = '1' and c_col = 3)) then
									gen <= GEN_CEND;
								end if;
							end if;
						end if;
					end if;
				end if;
				-- distance to the next character: 6 columns, or 4 for the 4 x 4 block
				p1(3 downto 0) := unsigned(csize(7 downto 4));
				p1(4) := To_Std_Logic(csize(7 downto 4) = "0000");
				if (c_small = '1') then
					c_adv <= p1 & "00";
				else
					c_adv <= (p1 & "00") + (p1 & "0");
				end if;
			when GEN_CEND =>
				if (ctrl2(3) = '1') then
					ypos <= ypos + c_adv;
				else
					xpos <= xpos + c_adv;
				end if;
				gen <= GEN_DRAIN;

			when GEN_CLEAR =>
				-- all bytes in the window
				if (g_free = '1') then
					g_valid <= '1';
					g_full <= '1';
					g_ers <= clr_ers or not(ctrl1(1));
					g_x <= "0000" & clr_byte;
					g_y <= "00" & clr_line;
					clr_byte <= clr_byte + 1;
					if (('0' & clr_byte) + 1 = win_w) then
						clr_byte <= (others => '0');
						clr_line <= clr_line + 1;
						if (clr_line + 1 = win_h) then
							gen <= GEN_DRAIN;
						end if;
					end if;
					if (win_h = 0) then
						g_valid <= '0';
						gen <= GEN_DRAIN;
					end if;
				end if;

			when GEN_READ =>
				if (g_free = '1') then
					g_valid <= '1';
					g_rd <= '1';
					g_x <= xpos;
					g_y <= ypos;
					gen <= GEN_DRAIN;
				end if;

			when GEN_DRAIN =>
				if (g_valid = '0' and a_valid = '0' and b_valid = '0' and c_valid = '0' and d_valid = '0'
						and mem = MS_IDLE) then
					gen <= GEN_IDLE;
				end if;
			end case;
		end if;
	end process;

	------------------------------------------------------
	-- address calculation
	-- Y counts from the bottom, the memory from the top of the picture

	-- nothing beyond the end of the video RAM
	d_in <= d_ok and not(d_addr(20)) and (HAS_EXT_RAM or not(d_addr(19)));
	d_use <= d_valid and d_in;
	p_ce <= not(d_use) or m_load;

	pipe_p: process(qclk, reset)
		variable xb: unsigned(10 downto 0);
		variable cyclic: std_logic;
	begin
		if (reset = '1') then
			a_valid <= '0';
			b_valid <= '0';
			c_valid <= '0';
			d_valid <= '0';
		elsif (falling_edge(qclk)) then
			if (p_ce = '1') then
				a_valid <= g_valid;
				b_valid <= a_valid;
				c_valid <= b_valid;
				d_valid <= c_valid;
			end if;
		end if;

		if (falling_edge(qclk)) then
			if (p_ce = '1') then
				-- a: byte in the line. In cyclic mode the upper bits of X and Y are ignored,
				-- otherwise there is nothing written outside of the window
				a_full <= g_full;
				a_rd <= g_rd;
				a_ers <= g_ers;
				a_sub <= std_logic_vector(g_x(2 downto 0));
				xb := to_byte(g_x, ext_size);
				a_y <= g_y;
				cyclic := ctrl1(3) and not(win_free);
				if (g_full = '1') then
					xb := g_x(10 downto 0);
				elsif (cyclic = '1') then
					xb(10 downto 6) := (others => '0');
					a_y(11 downto 9) <= (others => '0');
					a_y(8) <= g_y(8) and not(ext_var(0));
				end if;
				a_xb <= xb;

				-- b: window
				b_full <= a_full;
				b_rd <= a_rd;
				b_ers <= a_ers;
				b_sub <= a_sub;
				b_xb <= a_xb(7 downto 0);
				b_ok <= To_Std_Logic(a_xb < win_w and a_y < win_h) and bank_ok;
				b_line <= win_h - 1 - a_y(9 downto 0);

				-- c: start of the line
				c_full <= b_full;
				c_rd <= b_rd;
				c_ers <= b_ers;
				c_sub <= b_sub;
				c_xb <= b_xb;
				c_ok <= b_ok;
				c_offs <= b_line * bpl;

				-- d: address
				d_full <= c_full;
				d_rd <= c_rd;
				d_ers <= c_ers;
				d_sub <= c_sub;
				d_ok <= c_ok;
				d_addr <= ('0' & unsigned(ext_bank(3 downto 0)) & unsigned(base) & x"00")
						+ c_offs + c_xb;
			end if;
		end if;
	end process;

	------------------------------------------------------
	-- memory access

	mem_last <= '1' when mem = MS_WR or (mem = MS_RD and m_rd = '1') else '0';

	-- take the next address: when idle, or at the end of the last slot
	m_load <= d_use and (To_Std_Logic(mem = MS_IDLE) or (mem_last and ce_f0));

	mem_req <= '1' when mem = MS_REQ or mem = MS_WREQ or (mem = MS_RD and m_rd = '0')
			else mem_last and d_use;
	mem_we <= m_full when mem = MS_REQ else
			d_full when mem_last = '1' else
			'1';
	mem_lock <= '1' when mem = MS_WREQ or (mem = MS_RD and m_rd = '0')
			else '0';

	mem_addr <= m_addr;
	mem_dout <= m_wdata;

	mem_p: process(qclk, reset)
		variable fill: std_logic_vector(7 downto 0);
	begin
		if (reset = '1') then
			mem <= MS_IDLE;
			ext_data <= (others => '0');
		elsif (falling_edge(qclk)) then
			case (mem) is
			when MS_IDLE =>
				if (m_load = '1') then
					mem <= MS_REQ;
				end if;
			when MS_REQ =>
				if (ce_f0 = '1' and mem_gnt = '1') then
					if (m_full = '1') then
						mem <= MS_WR;
					else
						mem <= MS_RD;
					end if;
				end if;
			when MS_WREQ =>
				if (ce_f0 = '1' and mem_gnt = '1') then
					mem <= MS_WR;
				end if;
			when MS_RD | MS_WR =>
				if (ce_f0 = '1') then
					if (mem_last = '0') then
						if (mem_gnt = '1') then
							mem <= MS_WR;
						else
							mem <= MS_WREQ;
						end if;
					elsif (m_load = '0') then
						mem <= MS_IDLE;
					elsif (mem_gnt = '0') then
						mem <= MS_REQ;
					elsif (d_full = '1') then
						mem <= MS_WR;
					else
						mem <= MS_RD;
					end if;
					if (mem = MS_RD and m_rd = '1') then
						ext_data <= mem_din;
					end if;
				end if;
			end case;
			if (d_valid = '1' and d_in = '0' and d_rd = '1') then
				-- read outside of the window, or of the video RAM
				ext_data <= (others => '0');
			end if;
		end if;

		if (falling_edge(qclk)) then
			if (m_load = '1') then
				m_addr <= std_logic_vector(d_addr(19 downto 0));
				m_full <= d_full;
				m_rd <= d_rd;
				m_ers <= d_ers;
				if (d_full = '1') then
					m_mask <= (others => '1');
				else
					m_mask <= to_mask(d_sub, ext_size);
				end if;
			end if;
			if (mem = MS_RD and ce_f0 = '1') then
				m_rdata <= mem_din;
			end if;
			-- one qclk after m_rdata, or after the start of a slot that writes a full byte
			if (m_ers = '1') then
				fill := to_fill(ext_ers, ext_size);
			else
				fill := to_fill(ext_pen, ext_size);
			end if;
			if (xor_on = '1' and m_full = '0') then
				m_wdata <= m_rdata xor (fill and m_mask);
			else
				m_wdata <= (m_rdata and not(m_mask)) or (fill and m_mask);
			end if;
		end if;
	end process;

end Behavioral;
