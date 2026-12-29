----------------------------------------------------------------------------------
-- tca9548a: I2C bus switch, modelled after the TI TCA9548A
--
-- Sits between an I2C master inside the FPGA (upstream) and up to 8 open drain
-- I2C busses on FPGA pins (downstream). As in the chip:
--   - it is an I2C device at address ADDR ($70-$77) on the upstream side
--   - it has one 8 bit control register, without a register address: write
--     "ADDR+W, value", read "ADDR+R". Of several bytes written, the last counts
--   - control bit n connects bus n; any combination of busses is allowed
--   - a new value takes effect with the STOP condition, so that the lines are
--     high when a bus is connected or disconnected
--   - after reset, no bus is connected
--
-- Different from the chip:
--   - The chip connects the lines with analog switches. Here, the switch drives
--     all connected busses from the upstream side, and the upstream side sees
--     the wired-AND of all connected busses. Everything between the upstream
--     master and any device works, including clock stretching and arbitration
--     with another master on a connected bus. But two connected busses do not
--     see each other: a master on one bus cannot reach a device on another bus,
--     or this switch. (Passing external low levels on in both directions needs
--     a decision who drives a line, with a danger of lock-ups and glitches.)
--   - Control bits for busses above NUM_BUS-1 can be written and read, but do
--     nothing.
--
-- Logic levels: *_low = '1' pulls a line low, '0' releases it.
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity tca9548a is
	Generic (
		NUM_BUS: integer range 1 to 8 := 8;
		ADDR:    std_logic_vector(6 downto 0) := "1110000"	-- $70
	);
	Port (
		clk        : in std_logic;	-- well above the SCL frequency; same clock as the master
		nres       : in std_logic;	-- asynchronous reset
		srst       : in std_logic;	-- synchronous reset (the chip's /RESET pin, active high)

		-- upstream side: I2C master in the FPGA
		up_scl_low : in std_logic;
		up_sda_low : in std_logic;
		up_scl     : out std_logic;	-- state of the lines
		up_sda     : out std_logic;

		-- downstream side: open drain pins
		scl_in     : in std_logic_vector(NUM_BUS-1 downto 0);
		sda_in     : in std_logic_vector(NUM_BUS-1 downto 0);
		scl_low    : out std_logic_vector(NUM_BUS-1 downto 0);
		sda_low    : out std_logic_vector(NUM_BUS-1 downto 0)
	);
end tca9548a;

architecture rtl of tca9548a is

	signal ctrl: std_logic_vector(7 downto 0);	-- control register as written
	signal sel: std_logic_vector(7 downto 0);	-- connected busses (ctrl after STOP)

	-- lines on the upstream side
	signal scl_node, sda_node: std_logic;
	signal my_sda_low: std_logic;			-- ACK and read data from the switch

	-- synchronizer, and filter against short spikes (one clk cycle)
	signal scl_s, sda_s: std_logic_vector(2 downto 0);
	signal scl_f, sda_f, scl_d, sda_d: std_logic;

	type T_STATE is (S_IDLE, S_ADDR, S_ADDR_ACK, S_WRITE, S_WRITE_ACK, S_READ, S_READ_ACK);
	signal state: T_STATE;
	signal sr: std_logic_vector(7 downto 0);
	signal cnt: integer range 0 to 8;
	signal nack: std_logic;

	function is_low(s : std_logic) return boolean is
	begin
		return not (s = '1' or s = 'H');
	end function;

begin

	-- up_scl_low etc. only go to the busses and never come back into them through
	-- scl_in/sda_in, so there is no loop that could hold a line low
	node_p: process(up_scl_low, up_sda_low, my_sda_low, sel, scl_in, sda_in)
	begin
		scl_node <= not(up_scl_low);
		sda_node <= not(up_sda_low or my_sda_low);
		for i in 0 to NUM_BUS-1 loop
			scl_low(i) <= sel(i) and up_scl_low;
			sda_low(i) <= sel(i) and (up_sda_low or my_sda_low);
			if (sel(i) = '1' and is_low(scl_in(i))) then
				scl_node <= '0';
			end if;
			if (sel(i) = '1' and is_low(sda_in(i))) then
				sda_node <= '0';
			end if;
		end loop;
	end process;

	-- the master has its own synchronizers
	up_scl <= scl_node;
	up_sda <= sda_node;

	filter_p: process(clk, nres)
	begin
		if (nres = '0') then
			scl_s <= (others => '1');
			sda_s <= (others => '1');
			scl_f <= '1';
			sda_f <= '1';
			scl_d <= '1';
			sda_d <= '1';
		elsif (rising_edge(clk)) then
			scl_s <= scl_s(1 downto 0) & scl_node;
			sda_s <= sda_s(1 downto 0) & sda_node;
			if (scl_s(2) = scl_s(1)) then
				scl_f <= scl_s(2);
			end if;
			if (sda_s(2) = sda_s(1)) then
				sda_f <= sda_s(2);
			end if;
			scl_d <= scl_f;
			sda_d <= sda_f;
		end if;
	end process;

	-- the I2C device
	dev_p: process(clk, nres)
	begin
		if (nres = '0') then
			ctrl <= (others => '0');
			sel <= (others => '0');
			state <= S_IDLE;
			my_sda_low <= '0';
			sr <= (others => '0');
			cnt <= 0;
			nack <= '1';
		elsif (rising_edge(clk)) then
			if (srst = '1') then
				ctrl <= (others => '0');
				sel <= (others => '0');
				state <= S_IDLE;
				my_sda_low <= '0';
			elsif (scl_f = '1' and scl_d = '1' and sda_f /= sda_d) then
				my_sda_low <= '0';
				cnt <= 0;
				if (sda_f = '0') then
					-- START or repeated START
					state <= S_ADDR;
				else
					-- STOP
					state <= S_IDLE;
					sel <= ctrl;
				end if;
			elsif (scl_f = '1' and scl_d = '0') then
				-- SCL rises: sample
				case state is
				when S_ADDR | S_WRITE =>
					sr <= sr(6 downto 0) & sda_f;
					cnt <= cnt + 1;
				when S_READ_ACK =>
					nack <= sda_f;
				when others =>
					null;
				end case;
			elsif (scl_f = '0' and scl_d = '1') then
				-- SCL falls: next bit
				case state is
				when S_ADDR =>
					if (cnt = 8) then
						if (sr(7 downto 1) = ADDR) then
							my_sda_low <= '1';
							state <= S_ADDR_ACK;
						else
							state <= S_IDLE;
						end if;
					end if;
				when S_ADDR_ACK =>
					if (sr(0) = '1') then
						my_sda_low <= not(ctrl(7));
						sr <= ctrl(6 downto 0) & '1';
						cnt <= 1;
						state <= S_READ;
					else
						my_sda_low <= '0';
						cnt <= 0;
						state <= S_WRITE;
					end if;
				when S_WRITE =>
					if (cnt = 8) then
						my_sda_low <= '1';
						ctrl <= sr;
						state <= S_WRITE_ACK;
					end if;
				when S_WRITE_ACK =>
					my_sda_low <= '0';
					cnt <= 0;
					state <= S_WRITE;
				when S_READ =>
					if (cnt = 8) then
						my_sda_low <= '0';
						state <= S_READ_ACK;
					else
						my_sda_low <= not(sr(7));
						sr <= sr(6 downto 0) & '1';
						cnt <= cnt + 1;
					end if;
				when S_READ_ACK =>
					if (nack = '1') then
						state <= S_IDLE;
					else
						my_sda_low <= not(ctrl(7));
						sr <= ctrl(6 downto 0) & '1';
						cnt <= 1;
						state <= S_READ;
					end if;
				when others =>
					null;
				end case;
			end if;
		end if;
	end process;

end rtl;
