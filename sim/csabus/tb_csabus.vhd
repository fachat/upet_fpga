----------------------------------------------------------------------------------
-- tb_csabus: CS/A bus of the Ultra-CPU 3.1a, with the board and with another
-- board as the bus master
--
-- DUT: ShellUCPU31a.vhd (entity ShellUltraHdmi) with Top etc., together with
-- models of the bus transceivers as they are connected on the board, a CPU
-- bus-cycle model, and a bus board with one register in the I/O area.
-- See README.md for the list of checks.
--
-- Run: make -f csabus.mk test
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;

-- 74LVC8T245 / 74LVC2T45: DIR = 1 drives B from A, DIR = 0 drives A from B
entity transceiver is
	generic (N : integer);
	port (dir, noe : in std_logic; a, b : inout std_logic_vector(N-1 downto 0));
end transceiver;

architecture sim of transceiver is
	constant TPD : time := 5 ns;
	signal a_q, b_q : std_logic_vector(N-1 downto 0) := (others => '0');
begin
	-- an open line keeps its level for a while (capacitance). In read cycles this
	-- is needed: PHI2 of the bus falls 37 ns before phi2 of the CPU
	keep_g: for i in 0 to N-1 generate
		a_q(i) <= to_x01(a(i)) when a(i) /= 'Z';
		b_q(i) <= to_x01(b(i)) when b(i) /= 'Z';
	end generate;

	process(all)
	begin
		if to_x01(noe) = '1' then
			a <= (others => 'Z') after TPD; b <= (others => 'Z') after TPD;
		elsif is_x(dir) or is_x(noe) then
			a <= (others => 'X'); b <= (others => 'X');
		elsif to_x01(dir) = '1' then
			a <= (others => 'Z') after TPD; b <= a_q after TPD;
		else
			b <= (others => 'Z') after TPD; a <= b_q after TPD;
		end if;
	end process;
end sim;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tb_csabus is
end tb_csabus;

architecture sim of tb_csabus is

	constant T_Q : time := 18.518 ns;
	constant REG : integer := 16#E8F0#;	-- not used by anything on the board

	signal q50m, nres : std_logic := '0';
	signal done  : boolean := false;

	-- CPU board
	signal A     : std_logic_vector(15 downto 0);
	signal D     : std_logic_vector(7 downto 0);
	signal FA    : std_logic_vector(19 downto 12);
	signal vda, vpa : std_logic := '0';
	signal rwb, phi2, cphi2, c2phi2, sync, niosel, nmemsel, nbe_out, nbe_dout : std_logic;
	signal ba_dir, db_dir, nbe_sel, crwb, rdyout : std_logic;
	signal VD    : std_logic_vector(15 downto 0);
	signal nirq, nnmi, nabort, ni2c_rst : std_logic;
	signal i2c_sda, i2c_scl : std_logic_vector(3 downto 0);
	signal D_s   : std_logic_vector(7 downto 0);	-- D 2 ns ago
	-- outputs of the CPU; switched off by cpu_nbe while the FPGA loads the boot
	-- code from the flash after reset
	signal cA    : std_logic_vector(15 downto 0);
	signal cD    : std_logic_vector(7 downto 0);
	signal crw, cpu_nbe : std_logic;
	signal cpu_on : std_logic := '0';
	signal booted : boolean := false;	-- boot code loaded, CPU runs

	-- fast RAM: one integer per word, low byte = lower byte lane
	type mem_t is array (natural range <>) of integer range 0 to 65535;
	impure function init return mem_t is
		variable m : mem_t(0 to 2**19 - 1);
	begin
		for i in m'range loop
			m(i) := (i * 73 + (i / 256) * 1291 + 17) mod 65536;
		end loop;
		return m;
	end function;
	shared variable vram, vexp : mem_t(0 to 2**19 - 1) := init;	-- video RAM; expected contents
	signal nvub, nvlb : std_logic;
	signal brdy : std_logic := '1';		-- RDY of the bus
	signal b_wait : integer := 0;		-- wait cycles of the bus board in each access
	signal b_cnt : integer := 0;
	signal b_pull, o_pull : boolean := false;	-- RDY pulled low by the bus board, by another board
	signal b_waits, o_waits : integer := 0;
	signal waits, wwaits, vhits, wait_max : integer := 0;
	shared variable fram : mem_t(0 to 2**19 - 1) := (others => 0);
	signal VA : std_logic_vector(18 downto 0);
	signal nvramsel, ramrwb : std_logic;
	signal VD_s : std_logic_vector(15 downto 0);
	signal nframsel, nframub, nframlb : std_logic;
	signal ext_wrs, ext_rds : integer := 0;	-- RAM accesses while the CPU is off its bus
	-- memory window as set by the CPU
	signal w_size, w_start, w_base : std_logic_vector(7 downto 0) := x"00";
	signal w_ctl : std_logic_vector(1 downto 0) := "00";
	signal hits, misses : integer := 0;

	-- CS/A bus
	signal BA    : std_logic_vector(19 downto 0);
	signal BD    : std_logic_vector(7 downto 0);
	signal ctl   : std_logic_vector(7 downto 0);	-- control signals, both sides of IC22
	signal brwb, niosel_b, nmemsel_b, bsync, bphi2 : std_logic;

	-- /BBE and the control signals of another bus master
	signal nbbe, nbbe_p : std_logic := 'H';
	signal be_in : std_logic;
	signal m_ctl : std_logic_vector(3 downto 0) := "ZZZZ";	-- R/-W, /IOSEL, /MEMSEL, SYNC
	signal m_ba  : std_logic_vector(19 downto 0) := (others => 'Z');
	signal m_bd  : std_logic_vector(7 downto 0) := (others => 'Z');
	signal m_run : boolean := false;	-- start the bus master process
	signal m_done : boolean := false;
	signal m_wr : boolean := false;		-- only writes, in each cycle
	signal m_quick : boolean := false;	-- release /BBE with the end of the first cycle
	-- register accesses of the bus master (io_test)
	signal m_io : integer := 0;		-- 1: enabled, 2: with changes of the register bank, 3: disabled in $e805
	signal m_io_done : integer := 0;
	signal io_rd, io_wr, io_waits, io_none : integer := 0;
	signal mb_wr, mb_rd : integer := 0;	-- accesses to the bus board
	signal m_count : integer := 0;		-- times that it had the bus
	signal m_hold : boolean := false;	-- /BBE low until this is false
	signal m_has  : boolean := false;	-- drives the bus
	signal dm_a, dm_b : std_logic;		-- unused transceiver channels

	signal reg_q : std_logic_vector(7 downto 0) := x"00";	-- register of the bus board
	signal bus_wr, bus_rd : integer := 0;
	signal errors : integer := 0;
begin

	q50m <= not q50m after T_Q / 2 when not done;

	dut: entity work.ShellUltraHdmi
	generic map (BUILD_DATE => x"20261231", BUILD_TIME => x"1150")
	port map (
		q50m => q50m, nres => nres, nirq => nirq, nnmi => nnmi, nabort => nabort,
		c8phi2 => open, c2phi2 => c2phi2, cphi2 => cphi2, graphic => '0',
		A => A, D => D, vda => vda, vpa => vpa, rwb => rwb, rdy => brdy, cpu_rdy => '1',
		phi2 => phi2, vpb => '1', e => '0', mlb => '1',
		cpu_nbe => cpu_nbe, nbe_dout => nbe_dout, sync => sync, be_in => be_in,
		nmemsel => nmemsel, niosel => niosel, extio => '0', ioinh => '0', nbe_out => nbe_out,
		ba_dir => ba_dir, db_dir => db_dir, nbe_sel => nbe_sel, crwb => crwb, rdyout => rdyout,
		VA => VA, FA => FA, VD => VD,
		nvramsel => nvramsel, nvub => nvub, nvlb => nvlb,
		nframsel => nframsel, ramrwb => ramrwb, nframub => nframub, nframlb => nframlb,
		pet_vsync => open,
		hdmi_ck_n => open, hdmi_ck_p => open, hdmi_d0_n => open, hdmi_d0_p => open,
		hdmi_d1_n => open, hdmi_d1_p => open, hdmi_d2_n => open, hdmi_d2_p => open,
		hdmi_hpd_src => '0',
		spi_out => open, spi_clk => open, spi_in1 => '1', spi_in3 => '1',
		spi_nsel2 => open, spi_nsel3 => open, spi_nsel4 => open, spi_nsel5 => open,
		spi_flash => open, spi_fpga_boot => open,
		spi_naudio => open, spi_aclk => open, spi_amosi => open, nldac => open,
		i2c_sda => i2c_sda, i2c_scl => i2c_scl, ni2c_rst => ni2c_rst
	);
	nnmi <= 'H'; nabort <= 'H'; nirq <= 'H'; ni2c_rst <= 'H';
	i2c_sda <= (others => 'H'); i2c_scl <= (others => 'H');
	-- data sheet: 30 ns after BE goes high
	cpu_on <= '1' after 30 ns when cpu_nbe = '0' else '0' after 15 ns;
	A <= cA when cpu_on = '1' else (others => 'Z');
	D <= cD when cpu_on = '1' else (others => 'Z');
	rwb <= crw when cpu_on = '1' else 'Z';
	D_s <= transport D after 2 ns;

	---------------------------------------------------------------------------
	-- transceivers as on the board
	---------------------------------------------------------------------------
	ic16: entity work.transceiver generic map (8) port map (db_dir, nbe_dout, D, BD);
	ic17: entity work.transceiver generic map (8) port map (ba_dir, nbe_out, FA, BA(19 downto 12));
	ic20: entity work.transceiver generic map (8) port map (ba_dir, nbe_out, A(11 downto 4), BA(11 downto 4));
	-- the unused channels of IC21 and IC22 are connected
	dm_a <= 'L'; dm_b <= 'L';		-- R20, R19
	ic21: entity work.transceiver generic map (8) port map (ba_dir, nbe_out,
		a(7) => dm_a, a(6) => dm_a, a(5) => dm_a, a(4) => dm_a, a(3 downto 0) => A(3 downto 0),
		b(7) => dm_b, b(6) => dm_b, b(5) => dm_b, b(4) => dm_b, b(3 downto 0) => BA(3 downto 0));
	ic22: entity work.transceiver generic map (8) port map (ba_dir, nbe_sel,
		a(7) => dm_a, a(6) => dm_a, a(5) => dm_a, a(4) => dm_a,
		a(3) => sync, a(2) => crwb, a(1) => nmemsel, a(0) => niosel,
		b(7) => dm_b, b(6) => dm_b, b(5) => dm_b, b(4) => dm_b,
		b(3) => bsync, b(2) => brwb, b(1) => nmemsel_b, b(0) => niosel_b);
	bphi2 <= cphi2 after 5 ns;
	be_in <= not(to_x01(nbbe) and to_x01(nbbe_p)) after 5 ns;		-- IC14
	BA <= m_ba; BD <= m_bd;
	brwb <= m_ctl(3); niosel_b <= m_ctl(2); nmemsel_b <= m_ctl(1); bsync <= m_ctl(0);
	-- pull-ups of the FPGA (UCF)
	sync <= 'H'; niosel <= 'H'; nmemsel <= 'H'; crwb <= 'H';
	ctl <= crwb & niosel & nmemsel & sync & brwb & niosel_b & nmemsel_b & bsync;

	---------------------------------------------------------------------------
	-- fast RAM, 512k x 16, both byte lanes on D, /WE = RWB
	---------------------------------------------------------------------------
	fram_p: process
		variable adr, w : integer;
	begin
		D <= (others => 'Z') after 5 ns;
		wait until nframsel = '0' and nres = '1';
		if nframlb = nframub then
			report "fast RAM byte lanes" severity failure;
		end if;
		wait for 1 ns;
		if is_x(A(11 downto 0)) or is_x(FA(18 downto 12)) or is_x(to_x01(rwb)) then
			report "fast RAM address open: " & to_string(FA) & " " & to_string(A) severity failure;
		end if;
		adr := to_integer(unsigned(to_x01(std_logic_vector'(FA(18 downto 12) & A(11 downto 0)))));
		w := fram(adr);
		if rwb = '1' then
			if nframlb = '1' then w := w / 256; end if;
			D <= std_logic_vector(to_unsigned(w mod 256, 8)) after 9 ns;
			if cpu_nbe = '1' then ext_rds <= ext_rds + 1; end if;
			wait until nframsel = '1' or rwb /= '1';
		else
			wait until nframsel = '1' or rwb = '1';
			if cpu_nbe = '1' and booted and
					(rwb /= '0' or A'last_event < 30 ns or FA'last_event < 30 ns or D'last_event < 30 ns) then
				report "fast RAM write timing for the other bus master" severity failure;
			end if;
			if is_x(D) and booted then
				report "fast RAM write data open" severity failure;
			end if;
			if is_x(D) then
				null;	-- first bits from the SPI flash
			elsif nframlb = '0' then
				fram(adr) := (w / 256) * 256 + to_integer(unsigned(D));
			else
				fram(adr) := (w mod 256) + 256 * to_integer(unsigned(D));
			end if;
			if cpu_nbe = '1' then ext_wrs <= ext_wrs + 1; end if;
		end if;
	end process;

	-- video RAM, 512k x 16. The FPGA ends /RAMWE and the data together
	VD_s <= transport VD after 1 ns;
	vram_p: process
		variable adr, w : integer;
	begin
		VD <= (others => 'L');
		wait until nvramsel = '0' and nres = '1';
		wait for 1 ns;
		-- (sprite addresses are open until the first fetch)
		if booted and ((is_x(VA) and ramrwb = '0') or nvub = nvlb) then
			report "video RAM address or byte lanes" severity failure;
		end if;
		if is_x(VA) then
			wait until nvramsel = '1';
		elsif ramrwb = '1' then
			w := vram(to_integer(unsigned(VA)));
			if nvlb = '0' then
				VD(7 downto 0) <= std_logic_vector(to_unsigned(w mod 256, 8)) after 9 ns;
			else
				VD(15 downto 8) <= std_logic_vector(to_unsigned(w / 256, 8)) after 9 ns;
			end if;
			wait until nvramsel = '1';
		else
			adr := to_integer(unsigned(VA));
			wait until nvramsel = '1' or ramrwb = '1';
			if VA'last_event < 30 ns or nvlb'last_event < 30 ns then
				report "video RAM write timing: VA " & time'image(VA'last_event) & ", lane " & time'image(nvlb'last_event) severity failure;
			end if;
			w := vram(adr);
			if nvlb = '0' and not is_x(VD_s(7 downto 0)) then
				vram(adr) := (w / 256) * 256 + to_integer(unsigned(to_x01(VD_s(7 downto 0))));
			elsif nvlb = '1' and not is_x(VD_s(15 downto 8)) then
				vram(adr) := (w mod 256) + 256 * to_integer(unsigned(to_x01(VD_s(15 downto 8))));
			elsif booted then
				report "video RAM write data open" severity failure;
			end if;
		end if;
	end process;

	-- RDY of the bus falls fast, and rises slowly with a pull-up. IC14 and IC18
	-- connect it to the FPGA, but not to the CPU
	brdy <= '0' after 25 ns when rdyout = '0' or (b_pull and niosel_b = '0') or o_pull else '1' after 330 ns;

	---------------------------------------------------------------------------
	-- bus board: 8 bit register at $e8f0 (/IOSEL). It can pull RDY low for some
	-- cycles, first with little setup time (110 ns). Until RDY is high, it sends the
	-- wrong data, and does not take data
	---------------------------------------------------------------------------
	BD <= reg_q xor x"FF" after 20 ns when niosel_b = '0' and BA(11 downto 0) = x"8F0" and brwb = '1' and bphi2 = '1' and b_cnt > 0
		else reg_q after 20 ns when niosel_b = '0' and BA(11 downto 0) = x"8F0" and brwb = '1' and bphi2 = '1'
		else (others => 'Z') after 10 ns;
	b_rdy_p: process
	begin
		wait until rising_edge(bphi2);
		if niosel_b = '0' and BA(11 downto 0) = x"8F0" and b_cnt > 0 then
			if not b_pull then
				wait for 325 ns;	-- PHI2 is high for 463 ns, RDY falls in 25 ns
				b_pull <= true;
			end if;
		else
			b_pull <= false;
		end if;
		wait until falling_edge(bphi2);
		wait for 200 ns;
		if b_cnt = 0 or niosel_b /= '0' then b_pull <= false; end if;
	end process;
	board_p: process(bphi2)
	begin
		if falling_edge(bphi2) and niosel_b = '0' and BA(11 downto 0) = x"8F0" then
			if b_cnt > 0 then
				b_cnt <= b_cnt - 1;
				b_waits <= b_waits + 1;
				if brdy /= '0' then
					report "RDY model" severity failure;
				end if;
			else
				b_cnt <= b_wait;
				if brwb = '0' then
					reg_q <= to_x01(BD);
					bus_wr <= bus_wr + 1;
				else
					bus_rd <= bus_rd + 1;
				end if;
			end if;
		elsif falling_edge(bphi2) then
			b_cnt <= b_wait;	-- access was interrupted by another bus master
		end if;
	end process;
	---------------------------------------------------------------------------
	-- two drivers against each other show as X
	---------------------------------------------------------------------------
	x_p: process
		constant LIMIT : time := 6 ns;	-- shorter overlaps are ignored
		function bad(v : std_logic_vector) return boolean is
		begin
			for i in v'range loop
				if v(i) = 'X' then return true; end if;
			end loop;
			return false;
		end function;
	begin
		-- R/-W is open while the FPGA loads the boot code
		wait until cpu_nbe = '0' and falling_edge(phi2);
		loop
			wait on A, D, FA, BA, BD, ctl, dm_a, dm_b;
			if bad(A) or bad(D) or bad(FA) or bad(BA) or bad(BD) or bad(ctl) or bad(dm_a & dm_b) then
				wait for LIMIT;
				if bad(dm_a & dm_b) or bad(A) or bad(D) or bad(FA) or bad(BA) or bad(BD) or bad(ctl) then
					report "bus conflict: A=" & to_string(A) & " D=" & to_string(D) & " FA=" & to_string(FA)
						& " BA=" & to_string(BA) & " BD=" & to_string(BD) & " control=" & to_string(ctl) severity failure;
				end if;
			end if;
		end loop;
	end process;

	-- the data direction must be stable while the data transceiver is on
	dir_p: process(db_dir, nbe_dout)
	begin
		if nres = '1' and db_dir'event and nbe_dout = '0' and nbe_dout'last_event > 0 ns then
			report "db_dir changes while IC16 is enabled" severity failure;
		end if;
	end process;

	-- the other direction must be stable while a transceiver is on
	dir2_p: process(ba_dir)
	begin
		if now > 100 ns and ba_dir'event and not (nbe_out = '1' and nbe_sel = '1') then
			report "ba_dir changes while IC17, IC20-22 are enabled" severity failure;
		end if;
	end process;

	-- address and data transceivers are off while the bus is given away, except
	-- when the CPU is off its bus for a memory access of the other bus master
	off_p: process(ba_dir, nbe_out, nbe_dout, cpu_nbe)
	begin
		if now > 100 ns and ba_dir = '0' and cpu_nbe = '0' and not (nbe_out = '1' and nbe_dout = '1') then
			report "address or data transceivers on with ba_dir = 0 and the CPU on the bus" severity failure;
		end if;
	end process;

	const_p: process
	begin
		while not done loop
			wait for 1 us;
			if rdyout /= '1' and not m_has then
				report "RDY low without another bus master" severity failure;
			end if;
		end loop;
		wait;
	end process;

	-- R/-W, /IOSEL and /MEMSEL are driven by somebody whenever PHI2 is high, and
	-- /IOSEL and /MEMSEL do not change then. The bus clock never stops
	sel_p: process
		variable t0, t1 : time;
	begin
		wait until nres = '1';
		wait until rising_edge(bphi2);
		loop
			t0 := now;
			while bphi2 = '1' loop
				if not m_done and (brwb = 'Z' or niosel_b = 'Z' or nmemsel_b = 'Z') then
					report "control signals of the bus open while PHI2 is high" severity failure;
				end if;
				wait on bphi2, brwb, niosel_b, nmemsel_b;
				if bphi2 = '1' and (niosel_b'event or nmemsel_b'event) and now - t0 > 0 ns
						and niosel_b'last_value /= 'X'
						and not (m_done and niosel_b /= '0' and nmemsel_b /= '0') then
					report "select changes while PHI2 is high: /IOSEL=" & to_string(niosel_b)
						& " /MEMSEL=" & to_string(nmemsel_b) severity failure;
				end if;
			end loop;
			t1 := now;
			if (t1 - t0) < 460 ns or (m_has and (t1 - t0) < 499 ns) then
				report "PHI2 high for " & time'image(t1 - t0) severity failure;
			end if;
			wait until rising_edge(bphi2);
			if now - t0 < 999 ns or now - t0 > 1001 ns then
				report "PHI2 period " & time'image(now - t0) severity failure;
			end if;
		end loop;
	end process;

	---------------------------------------------------------------------------
	-- another bus master. It keeps to these rules (see README.md):
	-- - it pulls /BBE low in the first 250 ns of PHI2 low, or while PHI2 is high
	-- - it does not drive anything before PHI2 and /BBE have been low for 100 ns
	-- - it drives all signals before PHI2 goes high
	-- - it stops driving after PHI2 has gone low, and then releases /BBE
	---------------------------------------------------------------------------
	master_p: process
		variable seed : integer := 1;
		impure function rnd(n : integer) return integer is
		begin
			seed := (seed * 1103 + 12345) mod 65521;
			return seed / 7 mod n;
		end function;
		variable ba_v, ma_v : std_logic_vector(19 downto 0);
		variable bd_v : std_logic_vector(7 downto 0);
		variable rw, ms : std_logic;
		variable hit, hitv, last_v : boolean := false;
		variable last_ba : std_logic_vector(19 downto 0);
		variable adr, w, n, n_wr, n_rd, n_cyc, o_n : integer;
		variable io_v, x, y : std_logic_vector(7 downto 0);
		variable io_mode : integer;	-- m_io at the start of the turn

		-- one bus cycle with /IOSEL low. claim: the FPGA or the bus board answers
		procedure io(ad : integer; wr : boolean; dt : std_logic_vector(7 downto 0); claim : boolean := true) is
			variable a20 : std_logic_vector(19 downto 0);
			variable n : integer := 0;
			variable r0, w0 : integer;
		begin
			a20 := std_logic_vector(to_unsigned(rnd(256) * 4096 + ad, 20));	-- A12-A19 do not matter
			r0 := ext_rds; w0 := ext_wrs;
			if wr then m_ctl <= "0010"; else m_ctl <= "1010"; end if;
			m_ba <= a20;
			wait until rising_edge(bphi2);
			loop
				if wr then
					wait for 200 ns; m_bd <= dt; wait for 100 ns;
				else
					wait for 300 ns;
				end if;
				exit when brdy /= '0';
				if n > 1 or ad < 16#80C# or ad > 16#80F# then
					report "RDY low in a register access to $" & to_hstring(a20) severity failure;
				end if;
				wait until falling_edge(bphi2);
				m_bd <= (others => 'Z') after 30 ns;
				n := n + 1;
				wait until rising_edge(bphi2);
			end loop;
			io_waits <= io_waits + n;
			if not wr then
				wait for 80 ns;		-- 120 ns before the end
				io_v := BD;
				if claim and is_x(BD) then
					report "register read: data bus " & to_string(BD) severity failure;
				elsif not claim and BD /= "ZZZZZZZZ" then
					report "FPGA answers at $" & to_hstring(a20) severity failure;
				end if;
			end if;
			wait until falling_edge(bphi2);
			if brdy = '0' then
				report "RDY goes low at the end of a cycle" severity failure;
			end if;
			wait for 20 ns;
			if not wr and ad /= 16#8F0# and (BD /= io_v or BD'last_event < 135 ns) then
				report "register data not stable until 20 ns after PHI2" severity failure;
			end if;
			m_bd <= (others => 'Z') after 10 ns;
			m_ctl(2 downto 1) <= "11"; m_ba <= not a20;
			wait for 250 ns;
			if ext_rds /= r0 or ext_wrs /= w0 then
				report "RAM access in a register access" severity failure;
			end if;
			if not claim then io_none <= io_none + 1;
			elsif wr then io_wr <= io_wr + 1; else io_rd <= io_rd + 1; end if;
		end procedure;

		procedure iochk(ad : integer; ex : std_logic_vector(7 downto 0); what : string) is
		begin
			io(ad, false, x"00");
			if io_v /= ex then
				report "bus master: " & what & " = $" & to_hstring(io_v) & ", expected $" & to_hstring(ex) severity failure;
			end if;
		end procedure;

		-- accesses with side effects show if each is done exactly once
		procedure io_test is
		begin
			x := std_logic_vector(to_unsigned(rnd(256), 8)); y := not x;
			if io_mode = 3 then
				-- bit 2 in $e805 is 0
				io(16#800#, false, x"00", false);
				io(16#806#, true, x"55", false);
				io(16#831#, false, x"00", false);
				return;
			end if;
			case rnd(8) is
			when 0 =>	-- control registers
				io(16#806#, true, x); iochk(16#806#, x, "$e806");
				io(16#806#, true, y); iochk(16#806#, y, "$e806");
				iochk(16#800#, x"FF", "$e800");
				io(16#803#, true, "000000" & x(1 downto 0));	-- CPU speed
				iochk(16#803#, "000000" & x(1 downto 0), "$e803");
			when 1 =>	-- DAC
				io(16#830#, true, x); io(16#831#, true, y); io(16#833#, true, x);
				iochk(16#830#, x, "DAC R0"); iochk(16#831#, y, "DAC R1"); iochk(16#833#, x, "DAC R3");
			when 2 =>	-- video registers, with auto-increment at $e883
				io(16#880#, true, x"30");
				iochk(16#882#, x"30", "video register number");
				io(16#883#, false, x"00"); iochk(16#882#, x"31", "video register number +1");
				io(16#883#, false, x"00"); io(16#883#, false, x"00");
				iochk(16#882#, x"33", "video register number +3");
				io(16#880#, true, x"21"); io(16#881#, true, x);
				iochk(16#881#, x, "video R33");
			when 3 =>	-- SPI: a write to $e809 sends one byte, MISO is 1
				io(16#808#, true, x"07"); iochk(16#808#, x"07", "SPI control");
				io(16#809#, true, x);
				io(16#808#, false, x"00"); io(16#808#, false, x"00"); io(16#808#, false, x"00");
				iochk(16#808#, x"07", "SPI control, idle"); iochk(16#80A#, x"FF", "SPI data");
				io(16#80A#, false, x"00"); iochk(16#808#, x"07", "SPI control");
			when 4 | 5 =>	-- I2C: the buffer pointer counts each access once
				io(16#80F#, true, x"01");			-- buffered mode
				io(16#80C#, true, x"00"); io(16#80E#, true, x"05");	-- count, clears the pointer
				for i in 0 to 5 loop io(16#80D#, true, x xor std_logic_vector(to_unsigned(i * 37, 8))); end loop;
				io(16#80C#, true, x"00"); io(16#80E#, true, x"05");
				for i in 0 to 5 loop
					iochk(16#80D#, x xor std_logic_vector(to_unsigned(i * 37, 8)), "I2C buffer " & integer'image(i));
				end loop;
				iochk(16#80E#, x"05", "I2C count");
			when 6 =>	-- register of the bus board: the FPGA must not answer
				io(16#8F0#, true, x); io(16#8F0#, false, x"00");
				if to_x01(io_v) /= x then report "bus master: bus board" severity failure; end if;
				mb_wr <= mb_wr + 1; mb_rd <= mb_rd + 1;
			when others =>	-- not in the FPGA
				io(16#890#, false, x"00", false); io(16#820#, false, x"00", false);
				io(16#810#, true, x, false); io(16#906#, false, x"00", false); io(16#980#, false, x"00", false);
				io(16#806#, true, x); io(16#906#, true, y, false); io(16#C06#, true, y, false); iochk(16#806#, x, "$e806");
				 io(16#C80#, false, x"00", false);
				io(16#000#, false, x"00", false);
			end case;
			if io_mode = 2 then
				-- other register banks
				io(16#800#, true, x"FE"); iochk(16#80F#, x"FD", "ID string, next bank");
				iochk(16#801#, x"55", "ID string");
				io(16#800#, true, x"FD"); iochk(16#80F#, x"00", "ID string, last bank");
				io(16#800#, true, x"00"); iochk(16#80F#, x"FE", "$e80f in bank 0"); iochk(16#804#, x"31", "HW_MAJOR");
				io(16#800#, true, x"FB"); iochk(16#805#, x"06", "$e805");
				io(16#801#, true, x); iochk(16#801#, x, "window size"); io(16#801#, true, x"00");
				io(16#800#, true, x"E8"); iochk(16#80D#, x"E8", "bank $e8");
				io(16#800#, true, x"FF"); iochk(16#800#, x"FF", "$e800");
			end if;
		end procedure;
	begin
		loop
			while m_io /= 0 loop
				wait for rnd(3000) * 1 ns;
				exit when m_io = 0;
				io_mode := m_io;
				if bphi2 = '0' then wait until rising_edge(bphi2); end if;
				nbbe <= '0';
				wait until falling_edge(bphi2); wait for 100 ns;
				m_has <= true; m_ctl <= "1110";
				for i in 0 to rnd(3) loop io_test; end loop;
				m_ctl <= "ZZZZ"; m_ba <= (others => 'Z');
				m_has <= false; m_io_done <= m_io_done + 1;
				wait for rnd(100) * 1 ns;
				nbbe <= 'H';
				wait for 1 us;
			end loop;
			if not (m_run or m_hold or m_done) then
				wait until m_run or m_hold or m_done or m_io /= 0;
			end if;
			next when m_io /= 0;
			exit when m_done;
			wait for rnd(5000) * 1 ns;
			if bphi2 = '0' and bphi2'last_event > 250 ns then
				wait until rising_edge(bphi2);
				wait for rnd(300) * 1 ns;
			end if;
			nbbe <= '0';
			wait for 0 ns;
			if bphi2 = '1' then
				wait until falling_edge(bphi2);
			end if;
			wait for 100 ns;
			m_has <= true;
			n_cyc := rnd(9);
			if m_wr then n_cyc := 40; end if;
			for i in 0 to n_cyc loop
				-- before the final values, anything can be on the bus
				m_ctl <= (3 => std_logic'val(2 + rnd(2)), 2 => '1', 1 => std_logic'val(2 + rnd(2)), 0 => '0');
				m_ba <= std_logic_vector(to_unsigned(rnd(256) * 4096 + rnd(4096), 20));
				wait for rnd(140) * 1 ns;
				rw := std_logic'val(2 + rnd(2));
				ms := '0';
				if rnd(5) = 0 then ms := '1'; end if;
				-- mostly in the window, but not in the 4k that the CPU uses
				ba_v := std_logic_vector(to_unsigned(rnd(256) * 4096 + rnd(4096), 20));
				if rnd(4) /= 0 then
					ba_v(19 downto 12) := (ba_v(19 downto 12) and not w_size) or (w_start and w_size);
				end if;
				if last_v and rnd(3) = 0 then
					-- read back directly after a write
					ba_v := last_ba; rw := '1';
				end if;
				if m_wr then rw := '0'; ms := '0'; end if;
				last_v := rw = '0'; last_ba := ba_v;
				hit := ms = '0' and ((ba_v(19 downto 12) xor w_start) and w_size) = x"00"
					and w_ctl /= "00";
				ma_v := ((ba_v(19 downto 12) and not w_size) or (w_base and w_size)) & ba_v(11 downto 0);
				hitv := false;
				if hit and (w_ctl = "10" or (w_ctl = "11" and ba_v(19) = '1')) then
					hit := false; hitv := true;
					if w_ctl = "11" then
						ma_v(19) := w_size(7) and w_base(7);
					end if;
					-- not the screen of the CPU, at $9000 in the video RAM
					if ma_v(18 downto 12) = "0001001" then
						ms := '1'; hitv := false;
					end if;
				elsif hit and ma_v(19 downto 12) = x"01" then
					ms := '1'; hit := false;
				end if;
				adr := to_integer(unsigned(ma_v(18 downto 0)));
				n_wr := ext_wrs; n_rd := ext_rds;
				m_ctl <= (3 => rw, 2 => '1', 1 => ms, 0 => '0');
				m_ba <= ba_v;
				o_n := 0;
				if ms = '1' and rnd(3) = 0 then
					o_n := 1 + rnd(3);	-- another board needs time
					o_pull <= true;
				end if;
				wait until rising_edge(bphi2);
				n := 0;
				loop
					if rw = '0' then
						wait for 200 ns;
						if n = 0 then
							bd_v := std_logic_vector(to_unsigned(rnd(256), 8));
						end if;
						m_bd <= bd_v;
						wait for 100 ns;
					else
						wait for 300 ns;
					end if;
					-- RDY setup time 200 ns
					exit when brdy /= '0';
					if (not hitv and o_n = 0) or n > 9 then
						report "RDY low" severity failure;
					end if;
					wait until falling_edge(bphi2);
					if brdy /= '0' then
						report "RDY goes high at the end of a cycle" severity failure;
					end if;
					-- the bus master repeats the cycle, reads and writes
					m_bd <= (others => 'Z') after 30 ns;
					n := n + 1;
					if n = o_n then
						o_pull <= false after 20 ns;
						o_waits <= o_waits + n;
					end if;
					wait until rising_edge(bphi2);
				end loop;
				if o_n > 0 then
					if n /= o_n then
						report "RDY of another board" severity failure;
					end if;
				elsif rw = '0' then
					wwaits <= wwaits + n;
				else
					waits <= waits + n;
				end if;
				wait_max <= maximum(wait_max, n);
				if rw = '1' then
					wait for 80 ns;			-- 120 ns before the end
					if hitv then w := vexp(adr); else w := fram(adr); end if;
					if ma_v(19) = '1' then w := w / 256; end if;
					bd_v := std_logic_vector(to_unsigned(w mod 256, 8));
					if (hit or hitv) and BD /= bd_v then
						report "bus master read $" & to_hstring(ba_v) & " = " & to_string(BD)
							& ", expected " & to_string(bd_v) severity failure;
					end if;
					if not hit and not hitv and BD /= "ZZZZZZZZ" then
						report "data on the bus outside of the window" severity failure;
					end if;
				end if;
				wait for 1 ns;
				if to_x01(ctl(7 downto 4)) /= to_x01(ctl(3 downto 0)) then
					report "control signals from the bus: " & to_string(ctl) severity failure;
				end if;
				if BA /= m_ba or (rw = '0' and BD /= m_bd) then
					report "bus not free for the other bus master" severity failure;
				end if;
				wait until falling_edge(bphi2);
				if brdy = '0' then
					report "RDY goes low at the end of a cycle" severity failure;
				end if;
				wait for 20 ns;
				if rw = '1' and (hit or hitv) and (BD /= bd_v or BD'last_event < 135 ns) then
					report "data on the bus not stable until 20 ns after PHI2" severity failure;
				end if;
				m_bd <= (others => 'Z') after 10 ns;
				m_ctl(2 downto 1) <= "11"; m_ba <= not ba_v;
				if m_quick and i = 0 then
					-- leave the bus directly after a write
					m_ctl <= "ZZZZ"; m_ba <= (others => 'Z');
					nbbe <= 'H';
				end if;
				wait for 250 ns;
				-- RAM access must be complete, exactly one if in the window
				if hitv then vhits <= vhits + 1; end if;
				if hit or hitv then hits <= hits + 1; else misses <= misses + 1; end if;
				if (hit and rw = '0' and (ext_wrs /= n_wr + 1 or ext_rds /= n_rd))
						or (hit and rw = '1' and (ext_wrs /= n_wr or ext_rds /= n_rd + 1))
						or (not hit and (ext_wrs /= n_wr or ext_rds /= n_rd)) then
					report "wrong number of RAM accesses for $" & to_hstring(ba_v) & ": "
						& integer'image(ext_wrs - n_wr) & " writes, " & integer'image(ext_rds - n_rd)
						& " reads" severity failure;
				end if;
				if hitv and rw = '0' then
					w := vexp(adr);
					if ma_v(19) = '1' then
						vexp(adr) := (w mod 256) + 256 * to_integer(unsigned(bd_v));
					else
						vexp(adr) := (w / 256) * 256 + to_integer(unsigned(bd_v));
					end if;
				end if;
				if hit and rw = '0' then
					w := fram(adr);
					if ma_v(19) = '1' then w := w / 256; end if;
					if w mod 256 /= to_integer(unsigned(bd_v)) then
						report "bus master write to $" & to_hstring(ba_v) & " not in the RAM" severity failure;
					end if;
				end if;
				exit when m_quick and i = 0;
				while m_hold loop
					wait until rising_edge(bphi2) or not m_hold;
					if bphi2 = '1' then
						wait until falling_edge(bphi2);
						wait for 20 ns;
					end if;
				end loop;
			end loop;
			m_ctl <= "ZZZZ"; m_ba <= (others => 'Z'); m_bd <= (others => 'Z');
			m_has <= false;
			wait for rnd(100) * 1 ns;
			nbbe <= 'H';
			m_count <= m_count + 1;
			wait for rnd(3) * 1 us;
		end loop;
		wait;
	end process;

	---------------------------------------------------------------------------
	-- CPU: 65816 bus-cycle model with data sheet delays (30 ns address, R/-W)
	---------------------------------------------------------------------------
	cpu_p: process
		variable v : std_logic_vector(7 downto 0);

		procedure cycle(addr : integer; wr : boolean; data : std_logic_vector(7 downto 0)) is
		begin
			wait for 30 ns;
			cD <= x"00";			-- bank 0
			cA <= std_logic_vector(to_unsigned(addr, 16)); vda <= '1';
			if wr then crw <= '0'; else crw <= '1'; end if;
			wait until rising_edge(phi2);
			wait for 3 ns;
			if wr then cD <= data; else cD <= (others => 'Z'); end if;
			wait until falling_edge(phi2);
			v := D_s;	-- must be driven until the end
			cD <= (others => 'Z') after 10 ns;	-- hold times
			vda <= '0' after 10 ns;
			crw <= '1' after 10 ns;
		end procedure;

		procedure idle(n : integer) is
		begin
			for i in 1 to n loop
				-- no valid access, but the CPU sends the bank anyway
				wait for 30 ns;
				cD <= x"00";
				wait until rising_edge(phi2);
				wait for 3 ns;
				cD <= (others => 'Z');
				wait until falling_edge(phi2);
			end loop;
		end procedure;

		procedure rd(addr : integer; expect : std_logic_vector(7 downto 0); what : string) is
		begin
			cycle(addr, false, x"00");
			if to_x01(v) /= expect then
				report what & " = $" & to_hstring(v) & " (" & to_string(v) & "), expected $" & to_hstring(expect) severity error;
				errors <= errors + 1;
			end if;
			idle(3);
		end procedure;

		-- memory window for the other bus master, register bank $fb
		procedure window(size, start, base, control : std_logic_vector(7 downto 0)) is
		begin
			cycle(16#E800#, true, x"FB");
			cycle(16#E801#, true, size); cycle(16#E802#, true, start);
			cycle(16#E803#, true, base); cycle(16#E805#, true, control); idle(1);
			w_size <= size; w_start <= start; w_base <= base; w_ctl <= control(1 downto 0);
			rd(16#E800#, x"FB", "$e800 in bank $fb");
			rd(16#E801#, size, "window size"); rd(16#E802#, start, "window start");
			rd(16#E803#, base, "window base"); rd(16#E804#, x"00", "$e804 in bank $fb");
			rd(16#E805#, control, "window control");
			cycle(16#E800#, true, x"FF"); idle(1);
		end procedure;

		type win_t is array (natural range <>) of std_logic_vector(31 downto 0);
		constant WINS : win_t := (
			x"F0109001",	-- 64k at $10000 to $90000 (upper byte lane)
			x"FF374201",	-- 4k at $37000 to $42000
			x"80004003",	-- lower half to $40000 of the fast RAM
			x"00000003",	-- all, video RAM in the upper half
			x"00000001",	-- all, fast RAM only
			x"F0102002",	-- video RAM: 64k at $10000 to $20000
			x"FF50C302",	-- video RAM: 4k at $50000 to $43000, upper byte lane
			x"00000002",	-- all, video RAM only
			x"00000000",	-- off
			x"C0C7FF01");	-- unused bits set in start and base
		variable t : std_logic_vector(7 downto 0);
		variable vr, r6 : std_logic_vector(7 downto 0);
		variable n_reg : integer := 0;
		variable n, c0, h0, m0, v0, w0, ww0 : integer;
		constant ID_STRING : string(1 to 28) := "ULTRACPU 3.1A 20261231-1150" & NUL;
		alias spr_on is <<signal .tb_csabus.dut.top_c.viccy.sprite_engine.sprite_enabled : std_logic_vector(15 downto 0)>>;
		variable t0, t1 : time;
	begin
		cA <= (others => '0'); cD <= (others => 'Z'); crw <= '1';
		wait for 2 us; nres <= '1';
		wait until cpu_nbe = '0' and falling_edge(phi2);
		booted <= true;
		vexp := vram;
		idle(4);

		-- hardware information
		cycle(16#E800#, true, x"00"); idle(3);
		rd(16#E802#, x"12", "HWID_L"); rd(16#E803#, x"AF", "HWID_H");
		rd(16#E804#, x"31", "HW_MAJOR"); rd(16#E805#, x"01", "HW_MINOR");
		rd(16#E80F#, x"FE", "STR_BANK");
		-- readable identification, 2 * 14 characters in banks $fe and $fd
		for i in ID_STRING'range loop
			if i = 1 then
				cycle(16#E800#, true, x"FE"); idle(3); rd(16#E800#, x"FE", "bank select");
			elsif i = 15 then
				rd(16#E80F#, x"FD", "next STR_BANK");
				cycle(16#E800#, true, x"FD"); idle(3); rd(16#E800#, x"FD", "bank select");
			end if;
			rd(16#E801# + (i - 1) mod 14, std_logic_vector(to_unsigned(character'pos(ID_STRING(i)), 8)),
				"ID string character " & integer'image(i));
		end loop;
		rd(16#E80F#, x"00", "last STR_BANK");
		cycle(16#E800#, true, x"FF"); idle(3);

		for speed in 0 to 3 loop
			cycle(16#E803#, true, std_logic_vector(to_unsigned(speed, 8))); idle(3);
			for i in 0 to 7 loop
				t := std_logic_vector(to_unsigned(i * 73 + speed * 29 + 1, 8));
				cycle(REG, true, t); idle(i mod 3);		-- also without a gap
				rd(REG, t, "bus register");
				-- write, read, write directly after each other
				cycle(REG, true, not t); cycle(REG, false, x"00");
				if v /= not t then
					report "back-to-back read = " & to_string(v) severity error; errors <= errors + 1;
				end if;
				cycle(REG, true, t); cycle(16#E803#, false, x"00");	-- register in the FPGA
				if v(1 downto 0) /= std_logic_vector(to_unsigned(speed, 2)) then
					report "$e803 = " & to_string(v) severity error; errors <= errors + 1;
				end if;
				rd(REG, t, "bus register after FPGA register");
			end loop;
		end loop;

		-- another bus master takes the bus again and again, while the CPU uses the
		-- bus, and registers in the FPGA. No access may get lost or happen twice
		n := bus_wr;
		b_wait <= 1;
		m_run <= true;
		for speed in 0 to 3 loop
			cycle(16#E803#, true, std_logic_vector(to_unsigned(speed, 8))); idle(2);
			for i in 0 to 149 loop
				b_wait <= (i / 8) mod 4;	-- RDY low for 0-3 cycles in each access
				t := std_logic_vector(to_unsigned((i * 73 + speed * 29 + 1) mod 256, 8));
				cycle(REG, true, t);
				idle((i * 7) mod 5);
				if i mod 25 = 24 then
					-- built-in I2C master: write and read directly after each other
					cycle(16#E80C#, true, x"00"); cycle(16#E80E#, true, t(7 downto 1) & '0');
					cycle(16#E80C#, true, x"00"); cycle(16#E80E#, false, x"00");
					if v /= t(7 downto 1) & '0' then
						report "I2C register with bus master = " & to_string(v) severity error; errors <= errors + 1;
					end if;
				end if;
				cycle(REG, false, x"00");
				if v /= t then
					report "read with bus master = " & to_string(v) & ", expected " & to_string(t) severity error;
					errors <= errors + 1;
				end if;
				cycle(16#E803#, false, x"00");
				if v(1 downto 0) /= std_logic_vector(to_unsigned(speed, 2)) then
					report "$e803 with bus master = " & to_string(v) severity error; errors <= errors + 1;
				end if;
				idle((i * 11) mod 7);
			end loop;
		end loop;
		m_run <= false;
		wait for 12 us; wait until falling_edge(phi2); idle(2);
		if m_count < 100 then
			report "bus master only had the bus " & integer'image(m_count) & " times" severity error;
			errors <= errors + 1;
		end if;
		report "bus master had the bus " & integer'image(m_count) & " times";

		-- CPU timing: with hide_bogus ($e803 bit 7), internal cycles run fast, but all
		-- other cycles must still take their time
		cycle(16#E800#, true, x"FF");
		for hide in 0 to 1 loop
			for speed in 0 to 3 loop
				cycle(16#E803#, true, std_logic_vector(to_unsigned(speed + 128 * hide, 8))); idle(5);
				for pat in 0 to 4 loop
					-- real cycles: fast RAM, video RAM, or registers; with
					-- 0-4 internal cycles in between
					cycle(16#1000#, true, x"A7"); cycle(16#8000#, true, x"59");
					cycle(16#1000#, false, x"00");
					t0 := now;
					for i in 1 to 60 loop
						idle(pat);
						if i mod 3 = 0 then
							cycle(16#1000#, false, x"00"); t := x"A7";
						elsif i mod 3 = 1 then
							cycle(16#8000#, false, x"00"); t := x"59";
						else
							cycle(16#E803#, false, x"00"); t := std_logic_vector(to_unsigned(speed + 128 * hide, 8));
						end if;
						if to_x01(v) /= t then
							report "timing test: read " & to_string(v) & ", expected " & to_string(t) severity error;
							errors <= errors + 1;
						end if;
					end loop;
					t1 := now - t0;
					-- 1000 ns, 500 ns or 250 ns for each cycle that counts. (At 4 MHz,
					-- up to two internal cycles fit in.) Full speed
					-- depends on the video RAM slots, not checked
					n := 60 * (1000 / 2**speed);
					if hide = 0 then n := n * (pat + 1); end if;
					if speed < 3 and (t1 > n * 1 ns + 600 ns
								or t1 < n * 1 ns - 600 ns)
							and not (speed = 2 and hide = 1 and pat > 2) then
						report "CPU speed: hide_bogus=" & integer'image(hide) & ", $e803=" & integer'image(speed) & ", "
							& integer'image(pat) & " internal cycles: " & time'image(t1) & ", expected "
							& integer'image(n) & " ns" severity error;
						errors <= errors + 1;
					end if;
				end loop;
			end loop;
		end loop;
		idle(2);

		-- accesses of the other bus master to the RAM, while the CPU uses the RAM
		-- itself, at all speeds and with different windows
		for win in WINS'range loop
			window(WINS(win)(31 downto 24), WINS(win)(23 downto 16), WINS(win)(15 downto 8), WINS(win)(7 downto 0));
			for speed in 0 to 3 loop
				cycle(16#E803#, true, std_logic_vector(to_unsigned(speed, 8)));
				m_quick <= speed = 2;
				m_wr <= WINS(win) = x"00000002" and speed = 3;
				-- all sprites active: 32 video RAM slots in a row in each line
				if speed mod 2 = 1 then
					spr_on <= force x"FFFF";
				else
					spr_on <= release;
				end if;
				v0 := vhits; w0 := waits; ww0 := wwaits;
				m_run <= true;
				t0 := now; c0 := 0; h0 := hits; m0 := misses;
				while now - t0 < 400 us loop
					t := std_logic_vector(to_unsigned((c0 * 73 + speed * 29 + 1) mod 256, 8));
					cycle(16#1000# + c0 mod 4096, true, t);
					cycle(16#1000# + (c0 + 1) mod 4096, true, not t);
					cycle(16#1000# + c0 mod 4096, false, x"00");
					if v /= t then
						report "CPU RAM read = " & to_string(v) & ", expected " & to_string(t) severity error;
						errors <= errors + 1;
					end if;
					cycle(16#1000# + (c0 + 1) mod 4096, false, x"00");
					if v /= not t then
						report "CPU RAM read = " & to_string(v) & ", expected " & to_string(not t) severity error;
						errors <= errors + 1;
					end if;
					if c0 mod 16 = 6 then
						-- video RAM (screen), registers in the FPGA, I2C master
						cycle(16#8000# + c0 mod 2048, true, t);
						cycle(16#8001# + c0 mod 2048, true, not t);
						cycle(16#8000# + c0 mod 2048, false, x"00"); vr := v;
						cycle(16#E806#, true, t and x"7F");		-- page 9 map
						cycle(16#E80C#, true, x"00"); cycle(16#E80E#, true, t(7 downto 1) & '0');
						cycle(16#E806#, false, x"00"); r6 := v;
						cycle(16#E80C#, true, x"00"); cycle(16#E80E#, false, x"00");
						if to_x01(vr) /= t or r6 /= (t and x"7F") or v /= t(7 downto 1) & '0' then
							report "CPU: video RAM " & to_string(vr) & ", $e806 " & to_string(r6) & ", I2C "
								& to_string(v) & "; expected " & to_string(t) severity error;
							errors <= errors + 1;
						end if;
					elsif c0 mod 64 = 34 then
						-- bus board: waits for the end of the other bus master
						cycle(REG, true, t); cycle(REG, false, x"00");
						n_reg := n_reg + 1;
						if v /= t then
							report "bus register = " & to_string(v) & ", expected " & to_string(t) severity error;
							errors <= errors + 1;
						end if;
					end if;
					idle(c0 mod 3);
					c0 := c0 + 2;
				end loop;
				m_run <= false;
				wait for 60 us; wait until falling_edge(phi2); idle(2);
				report "window $" & to_hstring(WINS(win)) & " speed " & integer'image(speed) & ": "
					& integer'image(hits - h0) & " hits (video RAM: " & integer'image(vhits - v0)
					& ", waits: " & integer'image(waits - w0) & " reads, "
					& integer'image(wwaits - ww0) & " writes), " & integer'image(misses - m0) & " other cycles; CPU: "
					& integer'image(c0 * 2) & " fast RAM accesses in 400 us";
				if (hits - h0 < 15) /= (w_ctl = "00") then
					report "number of hits" severity error; errors <= errors + 1;
				end if;
			end loop;
		end loop;
		m_quick <= false; m_wr <= false;
		spr_on <= release;
		report "RDY low for " & integer'image(b_waits) & " cycles from the bus board, " & integer'image(o_waits)
			& " cycles from another board";
		if b_waits < 1000 or o_waits < 100 then
			report "too few RDY cycles" severity error; errors <= errors + 1;
		end if;
		report "longest wait: " & integer'image(wait_max) & " cycles";
		-- the other bus master uses the registers in the FPGA (/IOSEL), while the CPU uses
		-- the RAM, the I2C registers, and the bus. The bus master changes the CPU speed
		b_wait <= 0;
		for phase in 1 to 3 loop
			if phase = 3 then window(x"00", x"00", x"00", x"00"); else window(x"00", x"00", x"00", x"06"); end if;
			if phase = 3 then cycle(16#E806#, true, x"A5"); end if;
			idle(2);
			m_io <= phase;
			c0 := 0; m0 := m_io_done;
			while m_io_done < m0 + 250 / phase loop
				t := std_logic_vector(to_unsigned((c0 * 73 + 1) mod 256, 8));
				cycle(16#1000# + c0 mod 4096, true, t); cycle(16#8000# + c0 mod 2048, true, not t);
				cycle(16#1000# + c0 mod 4096, false, x"00"); vr := v;
				cycle(16#8000# + c0 mod 2048, false, x"00");
				if to_x01(vr) /= t or to_x01(v) /= not t then
					report "CPU RAM read = " & to_string(vr) & ", " & to_string(v) & ", expected " & to_string(t) severity error;
					errors <= errors + 1;
				end if;
				if phase /= 2 then
					if c0 mod 32 < 16 then	-- no pause for the other bus master
						for i in 1 to 8 loop cycle(16#E80F#, false, x"00"); end loop;
					end if;
					cycle(16#E80F#, false, x"00");
					if v(7 downto 1) /= "0000000" then
						report "CPU: I2C control register = " & to_string(v) severity error; errors <= errors + 1;
					end if;
				end if;
				if c0 mod 64 = 34 then
					cycle(REG, true, t); cycle(REG, false, x"00");
					n_reg := n_reg + 1;
				end if;
				idle(c0 mod 5);
				c0 := c0 + 1;
			end loop;
			m_io <= 0;
			wait until not m_has and to_x01(nbbe) = '1' for 1 ms;
			wait for 4 us; wait until falling_edge(phi2); idle(2);
			if phase = 3 then rd(16#E806#, x"A5", "$e806 without /IOSEL access"); end if;
			report "/IOSEL, phase " & integer'image(phase) & ": " & integer'image(io_rd) & " reads, " & integer'image(io_wr)
				& " writes, " & integer'image(io_waits) & " waits, " & integer'image(io_none) & " not for the FPGA; CPU: "
				& integer'image(c0) & " loops";
		end loop;
		if io_waits < 5 or io_rd < 1000 then
			report "too few register accesses" severity error; errors <= errors + 1;
		end if;
		cycle(16#E80F#, true, x"00"); cycle(16#E803#, true, x"03"); idle(2);

		n := 0;
		for i in vram'range loop
			if vram(i) /= vexp(i) and i / 4096 /= 9 then
				n := n + 1;
				if n < 5 then
					report "video RAM word " & integer'image(i) & " = " & integer'image(vram(i))
						& ", expected " & integer'image(vexp(i));
				end if;
			end if;
		end loop;
		if n > 0 then
			report integer'image(n) & " wrong words in the video RAM" severity error;
			errors <= errors + 1;
		end if;

		-- the bus is away for longer: registers in the FPGA and the built-in I2C
		-- master can still be used, an access to the bus waits
		m_hold <= true;
		wait until m_has; wait until falling_edge(phi2);
		t0 := now;
		cycle(16#E80C#, true, x"00"); cycle(16#E80E#, true, x"54"); idle(1);	-- I2C count register
		cycle(16#E803#, false, x"00"); idle(1);
		cycle(16#E80C#, true, x"00"); cycle(16#E80E#, false, x"00");
		if v /= x"54" then
			report "I2C register without the bus = " & to_string(v) severity error; errors <= errors + 1;
		end if;
		if now - t0 > 12 us or not m_has then
			report "FPGA registers have waited for the bus" severity error; errors <= errors + 1;
		end if;
		m_hold <= false after 20 us;
		t0 := now;
		cycle(REG, true, x"C3");
		if now - t0 < 20 us or m_has then
			report "bus access did not wait for the bus" severity error; errors <= errors + 1;
		end if;
		idle(1);
		rd(REG, x"C3", "bus register after waiting");

		-- short pulses on /BBE, with no other bus master. The bus may be open for a
		-- short time, but no transceivers may conflict, and no access may get lost
		m_done <= true;
		for i in 1 to 60 loop
			nbbe_p <= '0'; wait for i * 3 ns; nbbe_p <= 'H'; wait for 171 ns;
		end loop;
		wait until falling_edge(phi2);
		cycle(REG, true, x"5A");
		rd(REG, x"5A", "bus register after short pulses");

		wait for 0 ns;
		if bus_wr /= 4 * (8 * 3 + 150) + 2 + n_reg + mb_wr or bus_rd /= 4 * (8 * 3 + 150) + 2 + n_reg + mb_rd then
			report "bus board has seen " & integer'image(bus_wr) & " writes, " & integer'image(bus_rd) & " reads" severity error;
			errors <= errors + 1;
		end if;
		wait for 1 ns;
		done <= true;
		if errors = 0 then report "CSABUS TEST PASSED";
		else report integer'image(errors) & " errors" severity failure; end if;
		wait;
	end process;
end sim;
