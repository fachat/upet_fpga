----------------------------------------------------------------------------------
-- tb_extram: end-to-end test of the extended RAM of the Ultra-CPU 3.0a
--
-- DUT: ShellUCPU30a.vhd (entity ShellUltraHdmi) with Top, MapperPET etc.
--
-- * a bus-cycle model of the 65816 (bank byte on D while phi2 is low, address,
--   VDA, RWB; write data while phi2 is high; read data sampled at phi2 fall)
-- * models of the two 16-bit RAM chips, wired as on the board:
--     fast RAM:  word address FA(19:12) & A(11:0), both byte lanes on the CPU
--                data bus D, /CE = /FRAMSEL, /WE = CPU RWB, /LB /UB
--     video RAM: word address VA(18:0), data VD(15:0), /CE = /RAMCS,
--                /WE = /RAMWE, /LB /UB
-- * two passes: 1 MHz (reset default) and full speed ($e803 = 3); the same
--   offsets in banks $01/$07 (fast RAM), $09/$0F (video RAM), $21/$27 (fast
--   RAM upper byte) and $29/$2F (video RAM upper byte)
-- * then through the low 32k register: $e802 = $43 / $53 shows the same
--   memory as $218000 / $298000, and the same with the high 32k register
--   $e80b at $8000-$ffff (plus its reset value, readback and the SPI
--   registers next to it)
-- * checks:
--     - every byte written lands in the expected chip and byte lane, at the
--       expected word address (checked in the RAM models directly)
--     - lower and upper lane of the same word keep their own values
--     - reading back through the CPU returns what was written
--     - the fast RAM never has both lanes enabled while selected (they
--       share the CPU data bus), and the video RAM upper lane is only
--       enabled during CPU cycles to banks $28-$2F (video, sprites, DAC and
--       IPL always use the lower lane)
--
-- Run: make -f extram.mk test (see README.md)
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tb_extram is
end tb_extram;

architecture sim of tb_extram is

	constant T_Q : time := 18.518 ns;

	signal q50m  : std_logic := '0';
	signal nres  : std_logic := '0';
	signal done  : boolean := false;

	signal A     : std_logic_vector(15 downto 0);
	signal D     : std_logic_vector(7 downto 0);
	signal vda, vpa, rwb : std_logic := '0';
	signal phi2  : std_logic;

	signal VA    : std_logic_vector(18 downto 0);
	signal FA    : std_logic_vector(19 downto 12);
	signal VD    : std_logic_vector(15 downto 0);
	signal nvramsel, nvub, nvlb, nframsel, ramrwb, nframub, nframlb : std_logic;
	signal nnmi, nabort : std_logic;
	signal i2c_sda, i2c_scl : std_logic_vector(3 downto 0);

	-- RAM contents: one integer per word, low byte = lower lane, high byte = upper lane
	type mem_t is array (natural range <>) of integer range 0 to 65535;
	shared variable vram : mem_t(0 to 2**19 - 1) := (others => 0);
	shared variable fram : mem_t(0 to 2**20 - 1) := (others => 0);

	signal errors : integer := 0;
	signal both_lanes_fram : integer := 0;
	signal vram_hi_non_cpu : integer := 0;
	signal cpu_bank : integer := -1;	-- bank of the CPU cycle in progress, -1 = none
	signal low_page : integer := 0;		-- value written to the low 32k register $e802
	signal hi_page  : integer := 1;		-- value written to the high 32k register $e80b

	function hex(v : std_logic_vector) return string is
	begin
		return to_hstring(v);
	end function;

begin

	q50m <= not q50m after T_Q / 2 when not done;

	dut: entity work.ShellUltraHdmi
	port map (
		q50m => q50m, nres => nres, nirq => open, nnmi => nnmi, nabort => nabort,
		c8phi2 => open, c2phi2 => open, cphi2 => open, graphic => '0',
		A => A, D => D, vda => vda, vpa => vpa, rwb => rwb, rdy => '1',
		phi2 => phi2, vpb => '1', e => '0', mlb => '1',
		cpu_nbe => open, nbe_dout => open, sync => open, be_in => '1',
		nmemsel => open, niosel => open, extio => '0', ioinh => '0', nbe_out => open,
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
		i2c_sda => i2c_sda, i2c_scl => i2c_scl, ni2c_rst => open
	);
	nnmi <= 'H'; nabort <= 'H'; i2c_sda <= (others => 'H'); i2c_scl <= (others => 'H');

	---------------------------------------------------------------------------
	-- video RAM, 512k x 16
	---------------------------------------------------------------------------
	vram_p: process(nvramsel, ramrwb, nvlb, nvub, VA, VD)
		variable w, adr : integer;
	begin
		VD <= (others => 'Z');
		if nvramsel = '0' and not is_x(VA) then
			adr := to_integer(unsigned(VA));
			if ramrwb = '0' then
				w := vram(adr);
				if nvlb = '0' and not is_x(VD(7 downto 0)) then
					w := (w / 256) * 256 + to_integer(unsigned(VD(7 downto 0)));
				end if;
				if nvub = '0' and not is_x(VD(15 downto 8)) then
					w := (w mod 256) + 256 * to_integer(unsigned(VD(15 downto 8)));
				end if;
				vram(adr) := w;
			else
				w := vram(adr);
				if nvlb = '0' then VD(7 downto 0)  <= std_logic_vector(to_unsigned(w mod 256, 8)); end if;
				if nvub = '0' then VD(15 downto 8) <= std_logic_vector(to_unsigned(w / 256, 8)); end if;
			end if;
		end if;
	end process;

	---------------------------------------------------------------------------
	-- fast RAM, 16 bit wide, both lanes on the CPU data bus, /WE = CPU RWB
	---------------------------------------------------------------------------
	fram_p: process(nframsel, rwb, nframlb, nframub, FA, A, D)
		variable w, adr : integer;
	begin
		D <= (others => 'Z');
		if nframsel = '0' and not is_x(FA) and not is_x(A(11 downto 0)) then
			adr := to_integer(unsigned(FA(19 downto 12) & A(11 downto 0)));
			if rwb = '0' then
				w := fram(adr);
				if not is_x(D) then
					if nframlb = '0' then w := (w / 256) * 256 + to_integer(unsigned(D)); end if;
					if nframub = '0' then w := (w mod 256) + 256 * to_integer(unsigned(D)); end if;
				end if;
				fram(adr) := w;
			else
				w := fram(adr);
				if nframlb = '0' then D <= std_logic_vector(to_unsigned(w mod 256, 8));
				elsif nframub = '0' then D <= std_logic_vector(to_unsigned(w / 256, 8)); end if;
			end if;
		end if;
	end process;

	-- the two fast RAM lanes share D: never both enabled while selected;
	-- the video RAM upper lane only for CPU cycles to banks $28-$2F, or to the
	-- low 32k of bank 0 with $e802 = $50-$5F
	lane_chk_p: process(nframsel, nframlb, nframub, nvramsel, nvub)
	begin
		if nframsel = '0' and nframlb = '0' and nframub = '0' then
			both_lanes_fram <= both_lanes_fram + 1;
		end if;
		if nvramsel = '0' and nvub = '0' and not (cpu_bank >= 16#28# and cpu_bank <= 16#2F#)
		   and not (cpu_bank = 0 and A(15) = '0' and low_page >= 16#50# and low_page <= 16#5F#)
		   and not (cpu_bank = 0 and A(15) = '1' and hi_page >= 16#50# and hi_page <= 16#5F#) then
			vram_hi_non_cpu <= vram_hi_non_cpu + 1;
			report "video RAM upper lane enabled outside a CPU cycle to the extended video RAM" severity error;
		end if;
	end process;

	---------------------------------------------------------------------------
	-- the charge on the CPU data bus: at 1, 2 and 4 MHz phi2 stays high for a
	-- long time after the RAM access, and the read value is held by the bus
	-- capacitance until phi2 falls. Model it as a weak keeper.
	keeper_p: process
	begin
		D <= (others => 'Z');
		loop
			wait on D;
			for i in D'range loop
				if D(i) = '0' or D(i) = 'L' then D(i) <= 'L';
				elsif D(i) = '1' or D(i) = 'H' then D(i) <= 'H';
				end if;
			end loop;
		end loop;
	end process;

	---------------------------------------------------------------------------
	-- 65816 bus-cycle model
	---------------------------------------------------------------------------
	cpu_p: process

		procedure bus_cycle(bank : std_logic_vector(7 downto 0); addr : std_logic_vector(15 downto 0);
		                    wr : boolean; data : std_logic_vector(7 downto 0);
		                    result : out std_logic_vector(7 downto 0)) is
		begin
			wait until falling_edge(phi2);
			wait for 10 ns;			-- tADS
			A <= addr; vda <= '1'; vpa <= '0';
			cpu_bank <= to_integer(unsigned(bank));
			if wr then rwb <= '0'; else rwb <= '1'; end if;
			D <= bank;
			wait until rising_edge(phi2);
			wait for 3 ns;			-- bank hold, then data / turn-around
			if wr then D <= data; else D <= (others => 'Z'); end if;
			wait until falling_edge(phi2);
			result := D;
			wait for 5 ns;			-- data hold
			D <= (others => 'Z');
			vda <= '0';
			rwb <= '1';
			cpu_bank <= -1;
		end procedure;

		procedure wr(bank : integer; addr : integer; data : integer) is
			variable dummy : std_logic_vector(7 downto 0);
		begin
			bus_cycle(std_logic_vector(to_unsigned(bank, 8)), std_logic_vector(to_unsigned(addr, 16)),
				true, std_logic_vector(to_unsigned(data, 8)), dummy);
		end procedure;

		procedure rd_check(bank : integer; addr : integer; expect : integer) is
			variable v : std_logic_vector(7 downto 0);
		begin
			bus_cycle(std_logic_vector(to_unsigned(bank, 8)), std_logic_vector(to_unsigned(addr, 16)),
				false, x"00", v);
			if is_x(v) or to_integer(unsigned(v)) /= expect then
				report time'image(now) & " READ $" & hex(std_logic_vector(to_unsigned(bank, 8))) & ":" & hex(std_logic_vector(to_unsigned(addr, 16)))
					& " = $" & hex(v) & ", expected $" & hex(std_logic_vector(to_unsigned(expect, 8))) severity error;
				errors <= errors + 1;
			end if;
		end procedure;

		-- check a byte in a RAM model: chip 0 = fast RAM, 1 = video RAM
		procedure mem_check(chip : integer; word : integer; hi : boolean; expect : integer; what : string) is
			variable w, b : integer;
		begin
			if chip = 0 then w := fram(word); else w := vram(word); end if;
			if hi then b := w / 256; else b := w mod 256; end if;
			if b /= expect then
				report "RAM " & what & ": word $" & hex(std_logic_vector(to_unsigned(word, 20))) & " " &
					boolean'image(hi) & " = $" & hex(std_logic_vector(to_unsigned(b, 8))) &
					", expected $" & hex(std_logic_vector(to_unsigned(expect, 8))) severity error;
				errors <= errors + 1;
			end if;
		end procedure;

		alias boot is <<signal .tb_extram.dut.top_c.boot : std_logic>>;
		alias mode is <<signal .tb_extram.dut.top_c.mode : std_logic_vector(1 downto 0)>>;

		type tlist is array (natural range <>) of integer;
		-- (bank, address) pairs; the same offsets in several banks
		constant banks : tlist := (16#01#, 16#07#, 16#09#, 16#0F#, 16#21#, 16#27#, 16#29#, 16#2F#);
		constant addrs : tlist := (16#0000#, 16#1234#, 16#7FFF#, 16#8000#, 16#ABCD#, 16#FFFF#);
		variable val, word, chip, lowbanks_swap : integer;
		variable hi : boolean;
	begin
		A <= (others => 'Z'); D <= (others => 'Z'); vda <= '0'; vpa <= '0'; rwb <= '1';
		nres <= '0';
		wait for 2 us;
		nres <= '1';
		wait for 20 us;
		report "boot flag = " & std_logic'image(boot);

		for pass in 0 to 1 loop
			if pass = 1 then
				-- full speed: register bank $ff at $e800, speed $e803 = 3
				wr(0, 16#E800#, 16#FF#);
				wr(0, 16#E803#, 16#03#);
				wr(0, 16#E800#, 16#E8#);
			end if;
			report "pass " & integer'image(pass) & ": speed mode " & to_string(mode);
			-- write a distinct value to every (bank, address)
			for bi in banks'range loop
				for ai in addrs'range loop
					wr(banks(bi), addrs(ai), (banks(bi) * 7 + ai * 31 + 5 + pass * 101) mod 256);
				end loop;
			end loop;

			-- check the RAM models: chip, lane and word address
			for bi in banks'range loop
				for ai in addrs'range loop
					val  := (banks(bi) * 7 + ai * 31 + 5 + pass * 101) mod 256;
					-- bank(3) selects video RAM; the boot flag swaps it for $00-$0F only
					hi   := banks(bi) >= 16#20#;
					if (banks(bi) / 8) mod 2 = 1 then chip := 1; else chip := 0; end if;
					if not hi and boot = '1' then chip := 1 - chip; end if;
					word := (banks(bi) mod 8) * 65536 + addrs(ai);
					mem_check(chip, word, hi, val, "after write");
				end loop;
			end loop;

			-- read everything back through the CPU
			for bi in banks'range loop
				for ai in addrs'range loop
					rd_check(banks(bi), addrs(ai), (banks(bi) * 7 + ai * 31 + 5 + pass * 101) mod 256);
				end loop;
			end loop;
		end loop;

		-- low 32k register $e802 = CPU address bits 22-15: page $41 shows
		-- $208000-$20ffff (fast RAM upper byte), page $53 $298000-$29ffff (video
		-- RAM upper byte). Bank $21 / $29 were written above.
		wr(0, 16#E800#, 16#FF#);
		for pg in 0 to 1 loop
			if pg = 0 then wr(0, 16#E802#, 16#43#); low_page <= 16#43#;
			else           wr(0, 16#E802#, 16#53#); low_page <= 16#53#; end if;
			-- read what the bank $21 / $29 writes left at offset $8000/$ABCD/$FFFF
			-- ($e802 page $43 = $218000, page $53 = $298000)
			for ai in 3 to 5 loop
				rd_check(0, addrs(ai) - 16#8000#, (banks(4 + 2 * pg) * 7 + ai * 31 + 5 + 101) mod 256);
			end loop;
			-- write through the low 32k, read back through the bank
			wr(0, 16#0123#, 16#5A# + pg);
			rd_check(16#21# + 8 * pg, 16#8123#, 16#5A# + pg);
			mem_check(pg, 16#18123#, true, 16#5A# + pg, "low32k write");
		end loop;
		wr(0, 16#E802#, 16#00#); low_page <= 0;

		-- high 32k register $e80b: reset value $01, readable; the SPI registers
		-- at $e808-$e80a still work
		rd_check(0, 16#E80B#, 16#01#);
		wr(0, 16#E808#, 16#35#);
		rd_check(0, 16#E808#, 16#35#);
		wr(0, 16#E808#, 16#07#);
		rd_check(0, 16#E80B#, 16#01#);
		-- $e80b = $43 shows $218000-$21ffff at $8000-$ffff, $53 $298000-$29ffff
		for pg in 0 to 1 loop
			if pg = 0 then wr(0, 16#E80B#, 16#43#); hi_page <= 16#43#;
			else           wr(0, 16#E80B#, 16#53#); hi_page <= 16#53#; end if;
			rd_check(0, 16#E80B#, 16#43# + 16 * pg);
			-- $abcd and $ffff (outside the screen window), written through bank $21 / $29
			for ai in 4 to 5 loop
				rd_check(0, addrs(ai), (banks(4 + 2 * pg) * 7 + ai * 31 + 5 + 101) mod 256);
			end loop;
			wr(0, 16#C123#, 16#A5# + pg);
			rd_check(16#21# + 8 * pg, 16#C123#, 16#A5# + pg);
			mem_check(pg, 16#1C123#, true, 16#A5# + pg, "high 32k write");
			-- the I/O page stays I/O
			rd_check(0, 16#E802#, 16#00#);
		end loop;
		wr(0, 16#E80B#, 16#01#); hi_page <= 1;
		wr(0, 16#E800#, 16#E8#);

		wait for 1 us;
		report "TB done: errors " & integer'image(errors) &
			", fast RAM both lanes enabled " & integer'image(both_lanes_fram) &
			", video RAM upper lane outside CPU slots " & integer'image(vram_hi_non_cpu);
		if errors = 0 and both_lanes_fram = 0 and vram_hi_non_cpu = 0 then
			report "EXTRAM TEST PASSED";
		else
			report "EXTRAM TEST FAILED" severity error;
		end if;
		done <= true;
		wait;
	end process;


end sim;
