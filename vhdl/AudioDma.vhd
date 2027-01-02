----------------------------------------------------------------------------------
-- AudioDma: DMA sound source ($e830-$e83f)
--
-- Plays 8 bit unsigned samples from video RAM (DMA) or from direct CPU writes,
-- at the sample rate given in R6/R7 (in Hz). This module only produces the sound: it gives
-- one 16 bit signed sample per channel (snd_l, snd_r, qclk domain), which
-- holds its value until the next sample. The samples go to the AudioMixer,
-- which mixes them with the other sound sources at its own, fixed output
-- sample rate (48 kHz), and from there to the output stage (AudioOutMCP48,
-- the DAC chip). See DAC.md.
--
-- Register set (regsel):
--   R0-R2   DMA start address (20 bit)
--   R3-R5   DMA length (20 bit)
--   R6-R7   DMA sample rate in Hz (16 bit, 1 .. FS_HZ; higher values act as
--           FS_HZ, 0 stops the playback)
--   R12/R13 channel 0/1: write: set the output sample directly (not during DMA)
--           read: current output sample of the channel (high byte, unsigned)
--   R14     status (read only)
--   R15     control
--
-- Sample rate: the samples only matter at the output sample rate of the
-- mixer (FS_HZ, 48 kHz), so the rate is a phase accumulator that runs on the
-- mixer's output strobe (tick): each tick adds the rate, and when the sum
-- reaches FS_HZ, it wraps and the next sample is taken. That gives the exact
-- rate in Hz on average, with the same result as a timer on the main clock.
--
-- INTERP: linear interpolation between the last two samples, with the
-- fraction of the phase accumulator (one more sample of delay). Without it,
-- each sample is held until the next one.
--
-- Was DAC.vhd, which also drove the SPI DAC directly at the DMA rate.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.STD_LOGIC_unsigned.ALL;
use ieee.numeric_std.all;

entity AudioDma is
	Generic (
		FS_HZ:  integer := 48000;	-- tick rate (output sample rate of the mixer)
		INTERP: boolean := false	-- linear interpolation (uses 3 multipliers)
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

		-- output sample strobe of the mixer (FS_HZ, one qclk, falling edge),
		-- just after the mixer has taken snd_l/snd_r
		tick: in std_logic;

		-- sound output, 16 bit signed, qclk domain (changes on falling qclk)
		snd_l: out std_logic_vector(15 downto 0);
		snd_r: out std_logic_vector(15 downto 0);

		reset: in std_logic
	);

end AudioDma;

architecture Behavioral of AudioDma is

	type AOA8 is array(natural range<>) of std_logic_vector(7 downto 0);

	signal dma_active: std_logic;
	signal dma_loop: std_logic;
	signal dma_stereo: std_logic;
	signal dma_channel: std_logic;	-- only if stereo == 0
	signal dma_start: std_logic_vector(19 downto 0);
	signal dma_len: std_logic_vector(19 downto 0);

	signal dma_ce: std_logic;
	signal dma_addr_int: std_logic_vector(19 downto 0);
	signal dma_count: std_logic_vector(19 downto 0);
	signal dma_active_d: std_logic;
	signal dma_load: std_logic;
	signal dma_last: std_logic;	-- last byte has been loaded
	signal dma_irqen: std_logic;

	signal data_avail: std_logic;

	signal dac_buf: AOA8(0 to 15);
	signal dac_wp: std_logic_vector(3 downto 0);
	signal dac_rp: std_logic_vector(3 downto 0);
	signal dac_rate: std_logic_vector(15 downto 0);		-- sample rate in Hz
	signal rate_eff: unsigned(16 downto 0);				-- limited to FS_HZ
	signal phacc: unsigned(16 downto 0);				-- 0 .. FS_HZ - 1
	signal tick_p: std_logic;							-- tick waits for smp_ce

	-- the previous samples, for the interpolation
	signal prev_l: std_logic_vector(7 downto 0);
	signal prev_r: std_logic_vector(7 downto 0);

	-- sample clock (one per sample period, from rate_p)
	signal smp_tick: std_logic;
	signal smp_ce: std_logic;

	-- current output samples (8 bit unsigned, as in memory)
	signal out_l: std_logic_vector(7 downto 0);
	signal out_r: std_logic_vector(7 downto 0);
	-- stereo: left sample taken, waiting for the right one
	signal need_r: std_logic;
	signal pend_l: std_logic_vector(7 downto 0);

	-- DMA has finished: buffer drained after the last fetch
	signal done: std_logic;

	-- direct writes (R12/R13), phi2 domain: value and a toggle per write
	signal dir_l: std_logic_vector(7 downto 0);
	signal dir_r: std_logic_vector(7 downto 0);
	signal dir_l_tgl: std_logic;
	signal dir_r_tgl: std_logic;
	-- the toggles in the qclk domain (dirl_s1/dirr_s1 are the synchronizers)
	signal dirl_s1, dirl_s2, dirl_s3: std_logic;
	signal dirr_s1, dirr_s2, dirr_s3: std_logic;

	signal irq_int: std_logic;

	-- done and dma_last as seen by the phi2-clocked registers (see sync_p)
	signal done_s: std_logic;
	signal dma_last_s: std_logic;
	signal dma_last_sd: std_logic;	-- dma_last_s one phi2 later, for the IRQ edge

	-- 8 bit unsigned (offset binary) to 16 bit signed (two's complement):
	-- the 8 bits become the high byte, so $80 (the middle) is 0, and the value
	-- is exactly the same as the 8 bit value at the 8 bit output stage
	function to_s16(v: std_logic_vector(7 downto 0)) return std_logic_vector is
	begin
		return (not v(7)) & v(6 downto 0) & x"00";
	end function;

begin

	-- dma_ce must enable same falling clock as memclk falling, to get DMA'd values writes
	dma_ce <= '1' when dotclk(0) = '1' and dotclk(1) = '1' else '0';
	-- the sample buffer is read on the same clock as it is written
	smp_ce <= '1' when dotclk(0) = '1' and dotclk(1) = '1' else '0';

	dma_load <= '1' when dma_active = '1' and dma_active_d = '0' else '0';

	dma_p: process(qclk, dma_ce, reset, dma_active)
	begin
		if (reset = '1' or dma_active = '0') then
			dac_wp <= (others => '0');
			dma_req <= '0';
			dma_last <= '0';
		elsif (falling_edge(qclk) and dma_ce = '1') then

			if (dma_load = '1' or dma_count = dma_len) then
				-- start DMA, or re-start in loop
				dma_addr_int <= dma_start;
				dma_count <= (others => '0');
				if (dma_load = '0' and dma_loop = '0') then
					-- not just loaded, and no loop - then last byte was loaded
					dma_last <= '1';
				else
					dma_last <= '0';
				end if;

			elsif (dma_ack = '1') then
				-- received a byte
				dma_addr_int <= dma_addr_int + 1;
				dma_count <= dma_count + 1;
				dac_buf(to_integer(unsigned(dac_wp))) <= vdin;
				-- incl. rollover from 15 to 0
				dac_wp <= dac_wp + 1;
				dma_req <= '0';

			elsif(not(dac_rp = dac_wp + 1) and not(dac_rp = dac_wp + 2)) then
				-- request a new byte, but only if still active and not last one received already.
				-- Keep room for two bytes: dma_req is only cleared on the first dma_ack,
				-- and by then the slot arbiter in Top (VA_select, decided at cp10 from
				-- dma_req of the previous slot) has already granted a second DAC slot.
				-- So one request can deliver two bytes; with room for one only, the
				-- write pointer ran over the read pointer and the buffer looked empty.
				if (dma_active = '1' and dma_last = '0') then
					dma_req <= '1';
				end if;
			end if;
		end if;
	end process;

	data_avail <= '0' when dac_wp = dac_rp
			else '1';

	dma_addr <= dma_addr_int;

	-- sample rate: phase accumulator on the mixer's tick, see the top.
	-- dac_rate is set in the phi2 domain; it is static while the DMA plays
	rate_eff <= to_unsigned(FS_HZ, 17) when unsigned(dac_rate) > FS_HZ
			else resize(unsigned(dac_rate), 17);

	rate_p: process(qclk)
		variable sum: unsigned(16 downto 0);
	begin
		if (falling_edge(qclk)) then
			if (reset = '1') then
				smp_tick <= '0';
				tick_p <= '0';
				phacc <= (others => '0');
			else
				if (tick = '1') then
					tick_p <= '1';
				end if;
				if (smp_ce = '1') then
					smp_tick <= '0';
					if (dma_active = '0') then
						-- the first tick after the start takes the first sample
						phacc <= to_unsigned(FS_HZ - 1, 17);
						tick_p <= '0';
					elsif (tick_p = '1') then
						tick_p <= tick;
						sum := phacc + rate_eff;
						if (sum >= FS_HZ) then
							phacc <= sum - FS_HZ;
							smp_tick <= '1';
						else
							phacc <= sum;
						end if;
					end if;
				end if;
			end if;
		end if;
	end process;

	-- takes the samples from the buffer (DMA) or from the direct registers
	smp_p: process(qclk, reset)
	begin
		if (reset = '1') then
			out_l <= x"80";
			out_r <= x"80";
			dac_rp <= (others => '0');
			need_r <= '0';
			done <= '0';
			dirl_s1 <= '0'; dirl_s2 <= '0'; dirl_s3 <= '0';
			dirr_s1 <= '0'; dirr_s2 <= '0'; dirr_s3 <= '0';
		elsif (falling_edge(qclk)) then

			-- synchronize the direct write toggles (every qclk)
			dirl_s1 <= dir_l_tgl;
			dirl_s2 <= dirl_s1;
			dirr_s1 <= dir_r_tgl;
			dirr_s2 <= dirr_s1;

			if (smp_ce = '1') then
				dirl_s3 <= dirl_s2;
				dirr_s3 <= dirr_s2;

				if (dma_active = '0') then
					dac_rp <= (others => '0');
					need_r <= '0';
					done <= '0';
					-- no interpolation from the last DMA sample to a direct value
					prev_l <= out_l;
					prev_r <= out_r;
					-- direct writes. dir_l/dir_r were written at least two qclk
					-- before the toggle arrives here, and are stable
					if (dirl_s2 /= dirl_s3) then
						out_l <= dir_l;
					end if;
					if (dirr_s2 /= dirr_s3) then
						out_r <= dir_r;
					end if;
				elsif (done = '0') then
					if (need_r = '1') then
						-- stereo: second byte of the sample pair. Both channels
						-- change together
						if (data_avail = '1') then
							prev_l <= out_l;
							prev_r <= out_r;
							out_l <= pend_l;
							out_r <= dac_buf(to_integer(unsigned(dac_rp)));
							dac_rp <= dac_rp + 1;
							need_r <= '0';
						elsif (dma_last = '1') then
							-- odd number of bytes: no right sample follows
							prev_l <= out_l;
							prev_r <= out_r;
							out_l <= pend_l;
							need_r <= '0';
						end if;
						-- else: underrun, wait for the byte
					elsif (smp_tick = '1' and data_avail = '1') then
						if (dma_stereo = '0' or dma_channel = '1') then
							prev_l <= out_l;
							prev_r <= out_r;
						end if;
						if (dma_stereo = '1' and dma_channel = '0') then
							-- stereo: left sample first
							pend_l <= dac_buf(to_integer(unsigned(dac_rp)));
							need_r <= '1';
						elsif (dma_stereo = '1') then
							-- dual mono: same data on both channels
							out_l <= dac_buf(to_integer(unsigned(dac_rp)));
							out_r <= dac_buf(to_integer(unsigned(dac_rp)));
						elsif (dma_channel = '0') then
							out_l <= dac_buf(to_integer(unsigned(dac_rp)));
						else
							out_r <= dac_buf(to_integer(unsigned(dac_rp)));
						end if;
						dac_rp <= dac_rp + 1;
					elsif (data_avail = '0' and dma_last = '1') then
						-- buffer drained after the last fetch: DMA is done.
						-- (An empty buffer before the last fetch is an underrun, not the end.)
						-- The outputs keep the last sample.
						done <= '1';
						prev_l <= out_l;
						prev_r <= out_r;
					elsif (smp_tick = '1') then
						-- underrun: hold the sample (no interpolation beyond it)
						prev_l <= out_l;
						prev_r <= out_r;
					end if;
				end if;
			end if;
		end if;
	end process;

	-- smp_tick is set for one smp_ce period (4 qclk), so each is seen once

	no_interp: if not INTERP generate
		snd_l <= to_s16(out_l);
		snd_r <= to_s16(out_r);
	end generate;

	interp_g: if INTERP generate
		-- about 2^32 / FS_HZ (integer arithmetic; 89476 at 48 kHz): phacc * FRAC_K
		-- / 2^16 is the fraction phacc / FS_HZ in 16 bit (at most 65533)
		constant FRAC_K: integer := (2**30 / FS_HZ) * 4;
		signal ip_cnt: unsigned(4 downto 0);
		signal frac: unsigned(33 downto 0);
		signal prod_l, prod_r: signed(26 downto 0);

		-- (cur - prev) * frac16, 9 x 17 bit
		function diff_mul(cur, prev: std_logic_vector(7 downto 0); f: unsigned(15 downto 0)) return signed is
			variable d: signed(8 downto 0);
		begin
			d := signed('0' & cur) - signed('0' & prev);
			return resize(d * signed('0' & f), 27);
		end function;

		function ip_out(prev: std_logic_vector(7 downto 0); p: signed(26 downto 0)) return std_logic_vector is
			variable y: signed(17 downto 0);
		begin
			y := resize(signed(to_s16(prev)), 18) + resize(shift_right(p, 8), 18);
			return std_logic_vector(y(15 downto 0));
		end function;
	begin
		-- 24 qclk after the tick, the samples and phacc of this tick are set
		-- (tick_p, smp_tick and the stereo pair take 4 qclk each). The result
		-- is there long before the mixer's next tick
		ip_p: process(qclk)
		begin
			if (falling_edge(qclk)) then
				if (reset = '1') then
					ip_cnt <= (others => '0');
					snd_l <= (others => '0');
					snd_r <= (others => '0');
				else
					if (tick = '1') then
						ip_cnt <= to_unsigned(1, 5);
					elsif (ip_cnt /= 0) then
						ip_cnt <= ip_cnt + 1;
					end if;
					if (ip_cnt = 24) then
						frac <= phacc * to_unsigned(FRAC_K, 17);
					end if;
					if (ip_cnt = 25) then
						prod_l <= diff_mul(out_l, prev_l, frac(31 downto 16));
						prod_r <= diff_mul(out_r, prev_r, frac(31 downto 16));
					end if;
					if (ip_cnt = 26) then
						snd_l <= ip_out(prev_l, prod_l);
						snd_r <= ip_out(prev_r, prod_r);
						ip_cnt <= (others => '0');
					end if;
				end if;
			end if;
		end process;
	end generate;

	irq <= irq_int;

	-- Clock domain crossing qclk -> phi2.
	-- done and dma_last change on the qclk falling edge selected by
	-- smp_ce/dma_ce (dotclk = "11"). That is the same qclk edge that makes
	-- phi2 fall, so phi2-falling registers sampling them directly raced the
	-- change (hold margin of a few tens of ps in the timing report), and
	-- dma_active / dma_active_d could see different values.
	-- Sample them once on the rising edge of phi2 instead (normally 37 ns after
	-- the change; on CS/A bus cycles phi2 is not phase-locked to dotclk, so this
	-- register is also the synchronizer) and use only these copies below.
	-- In normal operation the phi2 logic sees the change at the next phi2
	-- falling edge; irq_int is set synchronously at that edge.
	-- The .ucf files have a TIG on done_s and dma_last_s (TS_dac_sync).
	sync_p: process(reset, phi2)
	begin
		if (reset = '1') then
			done_s <= '0';
			dma_last_s <= '0';
		elsif (rising_edge(phi2)) then
			done_s <= done;
			dma_last_s <= dma_last;
		end if;
	end process;

	regw_p: process(reset, phi2, sel, regsel, rwb, done_s, dma_last_s, dma_irqen, dma_active)
	begin

		if (falling_edge(phi2)) then
			dma_last_sd <= dma_last_s;
			if (dma_irqen = '1' and dma_last_s = '1' and dma_last_sd = '0') then
				-- set on the rising edge of dma_last only. As a level, dma_last is
				-- still '1' when the ISR re-arms the DMA by writing R15 (it clears
				-- only on the restart one phi2 later), so the set kept winning over
				-- the clear and the IRQ stayed asserted, forcing a second ISR run.
				irq_int <= '1';
			elsif (reset = '1' or dma_irqen = '0' or (sel = '1' and rwb = '0' and regsel = "1111")) then
				-- write to register 15
				irq_int <= '0';
			end if;
		end if;

		if (reset = '1') then
			dma_active <= '0';
		elsif (falling_edge(phi2)) then
			dma_active_d <= dma_active;
			if (done_s = '1') then
				dma_active <= '0';
			elsif (sel = '1' and rwb = '0' and regsel = "1111") then
				-- write to register 15
				dma_active <= din(0);
				if (din(0) = '1' and dma_last_s = '1') then
					dma_active_d <= '0';
				end if;
			end if;
		end if;

		if (reset = '1') then
			dma_stereo <= '0';
			dma_channel <= '0';
			dma_loop <= '0';
			dma_irqen <= '0';
			dir_l_tgl <= '0';
			dir_r_tgl <= '0';
		elsif (falling_edge(phi2)) then

			if (sel = '1' and rwb = '0') then

				case (regsel) is
				when "0000" =>	-- R0
					dma_start(7 downto 0) <= din;
				when "0001" => -- R1
					dma_start(15 downto 8) <= din;
				when "0010" =>	-- R2
					dma_start(19 downto 16) <= din(3 downto 0);
				when "0011" =>	-- R3
					dma_len(7 downto 0) <= din;
				when "0100" =>	-- R4
					dma_len(15 downto 8) <= din;
				when "0101" =>	-- R5
					dma_len(19 downto 16) <= din(3 downto 0);
				when "0110" =>	-- R6
					dac_rate(7 downto 0) <= din;
				when "0111" =>	-- R7
					dac_rate(15 downto 8) <= din;
				when "1100" =>	-- R12: channel 0 direct (not during DMA)
					if (dma_active = '0') then
						dir_l <= din;
						dir_l_tgl <= not(dir_l_tgl);
					end if;
				when "1101" =>	-- R13: channel 1 direct (not during DMA)
					if (dma_active = '0') then
						dir_r <= din;
						dir_r_tgl <= not(dir_r_tgl);
					end if;
				when "1111" =>	-- R15
					dma_irqen <= din(4);
					dma_channel <= din(3);
					dma_stereo <= din(2);
					dma_loop <= din(1);
					--dma_active <= din(0); see above
				when others =>
					-- R8-R11 unused, R14 read only
					null;
				end case;
			end if;
		end if;
	end process;

	reqr_p: process(sel, rwb, regsel, dma_start, dma_len, dac_rate, dma_active, dma_channel, dma_stereo, dma_loop, dac_rp, dac_wp,
				irq_int, dma_last_s, dma_irqen, out_l, out_r)
	begin
		dout <= (others => '0');

		if (sel = '1' and rwb = '1') then

			case regsel is
			when "0000" =>	-- R0
				dout <= dma_start(7 downto 0);
			when "0001" =>	-- R1
				dout <= dma_start(15 downto 8);
			when "0010" => -- R2
				dout(3 downto 0) <= dma_start(19 downto 16);
			when "0011" => -- R3
				dout <= dma_len(7 downto 0);
			when "0100" => -- R4
				dout <= dma_len(15 downto 8);
			when "0101" => -- R5
				dout(3 downto 0) <= dma_len(19 downto 16);
			when "0110" => -- R6
				dout <= dac_rate(7 downto 0);
			when "0111" =>		-- R7
				dout <= dac_rate(15 downto 8);
			when "1100" =>		-- R12: current sample channel 0
				dout <= out_l;
			when "1101" =>		-- R13: current sample channel 1
				dout <= out_r;
			when "1110" =>		-- R14 status read only
				dout(7) <= dma_active;
				dout(6) <= irq_int;
				dout(5) <= dma_last_s;	-- same view of dma_last as irq_int
				dout(3 downto 0) <= dac_wp - dac_rp;
			when "1111" =>
				dout(4) <= dma_irqen;
				dout(3) <= dma_channel;
				dout(2) <= dma_stereo;
				dout(1) <= dma_loop;
				dout(0) <= dma_active;
			when others =>
				null;
			end case;
		end if;
	end process;

end Behavioral;
