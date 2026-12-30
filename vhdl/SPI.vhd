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
-- Revision 0.02 - The slow clock is a clock enable in the spiclk domain
--                 instead of a separate clock (see below)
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

entity SPI is
	  Port (
	   phi2: in std_logic;
	   DIN : in  STD_LOGIC_VECTOR (7 downto 0);
	   DOUT : out  STD_LOGIC_VECTOR (7 downto 0);
	   RS: in std_logic_vector(1 downto 0);
	   RWB: in std_logic;
	   CS: in std_logic;

	   serin: in std_logic;
	   serout: out std_logic;
	   serclk: out std_logic;
	   sersel: out std_logic_vector(2 downto 0);	   -- 8 combinations (0= none)
	   spiclk : in std_logic;	-- memclk
	   spislowclk: in std_logic;	-- slow clock (pulse), used as clock enable

	   ipl: in std_logic;
	   reset : in std_logic
	 );
end SPI;

-- All of the shift logic runs on spiclk (memclk), which is in step with the
-- CPU clock. The slow mode does not switch to a different clock, but only
-- shifts on one spiclk edge per period of spislowclk (clock enable).
--
-- Before, the slow mode switched the shift logic to spislowclk (clk1m, a
-- 4 qclk pulse generated in logic) with a clock multiplexer. Its edges are
-- not in step with the CPU: the busy bit (run_sr or txd_valid) could read
-- as "idle" when a byte was just started (run_sr set and txd_valid cleared
-- on the same edge), the handshakes with phi2 (txd_valid, start_rx) crossed
-- clock domains, and the multiplexer could glitch when the clock was
-- switched. On the real machine, reads from the RTC chip with the slow
-- clock were not reliable.
--
-- The busy bit now also includes a pending read (start_rx), so that a read
-- of the data register (which starts the next transfer) shows as busy at once.

architecture Behavioral of SPI is

	signal sr: std_logic_vector(7 downto 0);	-- rx/tx shift register
	signal txd: std_logic_vector(7 downto 0);	-- tx data register
	signal sel: std_logic_vector(2 downto 0);
	signal stat: std_logic_vector(3 downto 0);	-- phase counter

	signal cpol: std_logic;				-- clock polarity
	signal cpha: std_logic;				-- clock phase
	signal slow: std_logic;

	signal start_rx: std_logic;
	signal run_sr_d: std_logic;
	signal run_sr: std_logic;
	signal txd_valid: std_logic;			-- txd is full
	signal ack_txd: std_logic;			-- ack txd is now taken and empty
	signal ack_rxtx: std_logic;
	signal serin_d: std_logic;
	signal rx_only: std_logic;			-- transfer started by reading the data register

	-- slow clock enable
	signal slow_s: std_logic_vector(2 downto 0);	-- synchronizer for spislowclk
	signal ce: std_logic;				-- shift on this spiclk edge
	signal ce_r: std_logic;				-- ce of the last rising edge

	function To_Std_Logic(L: BOOLEAN) return std_ulogic is
	begin
		if L then
			return('1');
		else
			return('0');
		end if;
	end function To_Std_Logic;

begin

	-- slow clock: one spiclk cycle per (rising edge of) spislowclk
	slow_p: process(spiclk, reset)
	begin
		if (reset = '1') then
			slow_s <= (others => '0');
		elsif (rising_edge(spiclk)) then
			slow_s <= slow_s(1 downto 0) & spislowclk;
		end if;
	end process;

	ce <= '1' when slow = '0' else
		slow_s(1) and not(slow_s(2));

	-- read registers
	read_p: process (phi2, rs, rwb, cs, sr, sel, cpol, cpha, run_sr, txd_valid, start_rx, ack_rxtx, slow, ipl, reset)
	begin
		if (reset = '1') then
			start_rx <= '0';
		elsif (ack_rxtx = '1') then
			start_rx <= '0';
		elsif (falling_edge(phi2) and cs = '1' and rwb = '1' and rs = "01") then
			start_rx <= '1';
		end if;

		if (ipl = '1') then
			DOUT <= sr;
		elsif (cs = '1' and rwb = '1') then
			case rs is
			when "00" =>
				DOUT(7) <= run_sr or txd_valid or start_rx;
				DOUT(6) <= txd_valid;
				DOUT(5) <= cpol;
				DOUT(4) <= cpha;
				DOUT(3) <= slow;
				DOUT(2 downto 0) <= sel(2 downto 0);
			when "01" =>
				DOUT <= sr;
			when "10" =>
				DOUT <= sr;
			when others =>
				DOUT <= (others => '0');
			end case;
		else
			DOUT <= (others => '0');
		end if;
	end process;

	write_p: process (phi2, rs, rwb, cs, ack_txd, reset)
	begin
		if (reset = '1') then
			txd_valid <= '0';
		elsif (ack_txd = '1') then
			txd_valid <= '0';
		elsif (falling_edge(phi2)
			-- with falling memclk
			and cs = '1'
			and rs = "01"
			and rwb = '0') then
			txd_valid <= '1';
		end if;

		if (reset = '1') then
			sel <= (others => '1');
			txd <= (others => '0');
			cpol <= '0';
			cpha <= '0';
			slow <= '0';
		elsif (falling_edge(phi2)
			and cs = '1'
			and rwb = '0') then

			case rs is
			when "00" =>
				cpol <= DIN(5);
				cpha <= DIN(4);
				slow <= DIN(3);
				sel <= DIN(2 downto 0);
			when "01" =>
				txd <= DIN;
			when others =>
				null;
			end case;
		end if;
	end process;

	sersel <= sel;

	rxtx_p: process(sr, spiclk, serin, ack_rxtx, reset)
	begin
		if (reset = '1') then
			stat <= (others => '0');
			ack_txd <= '0';
			run_sr <= '0';
			rx_only <= '1';
			ce_r <= '0';
		elsif (rising_edge(spiclk)) then
			-- with rising memclk

			ack_txd <= '0';
			ce_r <= ce;

			if (ce = '1') then
				-- load SR
				if (run_sr_d = '0' and txd_valid = '1') then
					ack_txd <= '1';
					sr <= txd;
					run_sr <= '1';
					rx_only <= '0';

				elsif (run_sr_d = '0' and start_rx = '1') then
					run_sr <= '1';
					rx_only <= '1';

				elsif (ipl = '1' or run_sr_d = '1') then

					if (stat(0) = ipl) then
						-- sample at rising edge of spiclk
						serin_d <= serin;
					else
						-- falling edge of spiclk
						sr(7) <= sr(6);
						sr(6) <= sr(5);
						sr(5) <= sr(4);
						sr(4) <= sr(3);
						sr(3) <= sr(2);
						sr(2) <= sr(1);
						sr(1) <= sr(0);
						if (ipl = '0') then
							sr(0) <= serin_d;
						else
							sr(0) <= serin;
						end if;
					end if;

					if (stat = "1111") then
						run_sr <= '0';
					end if;

					stat <= stat + 1;

				end if;
			end if;
		end if;
	end process;

	ack_p: process(spiclk, stat, ce_r)
	begin
		if (falling_edge(spiclk) and ce_r = '1') then
			run_sr_d <= run_sr; -- or run_rx;
			if (stat = "1111") then
				ack_rxtx <= '1';
			else
				ack_rxtx <= '0';
			end if;
		end if;
	end process;

	-- Send ones when only reading. Otherwise the shift register sends out the
	-- byte received before, e.g. the whole boot image while loading from flash.
	-- An SD card is in SD mode after power up, where it ignores its select line
	-- and takes parts of that as commands.
	serout <= sr(7) or rx_only;
	serclk <= stat(0) xor cpol xor (run_sr and cpha);

end Behavioral;
