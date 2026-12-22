----------------------------------------------------------------------------------
-- HdmiConverter: TMDS (DVI-compatible HDMI) output for the 27 MHz video of Top.
--
-- Pure VHDL. Everything FPGA-specific (PLL, global clock buffers, DDR output
-- registers) is in the entity HdmiPhy, which comes in two versions:
--   HdmiPhy_s6.vhd       Spartan-6: PLL_BASE, BUFG, ODDR2  (ISE builds)
--   HdmiPhy_generic.vhd  plain VHDL, clocks from clk_pix_in / clk_ser_in
--                        (GHDL, other FPGAs)
-- A project includes exactly one of the two files.
--
-- Clocks (all derived from the 54 MHz system clock, phase-aligned):
--   clk_pix  27 MHz   pixel clock: input registers and TMDS encoders
--   clk_ser 135 MHz   serial clock: 10 bits per pixel = 5 clocks x 2 bits (DDR)
--
-- Video inputs come from the 54 MHz domain of Top, where they change once
-- per pixel (every second qclk). They are registered on clk_pix, so every
-- pixel is sampled exactly once; the TMDS clock channel runs at 27 MHz.
-- The encoders have a full pixel period (37 ns) for the encoding logic; the
-- only logic at 135 MHz is a 10-bit shift register per channel.
--
-- bypass = '1' drives the eight output pins with the static levels in
-- bypass_val instead (the Ulti-PET 1.3a HDMI board uses the same pins for
-- analog VGA). bypass_val bit order is the same as the pin order:
--   0 clk_p, 1 clk_n, 2 d0_p, 3 d0_n, 4 d1_p, 5 d1_n, 6 d2_p, 7 d2_n
--
-- TMDS channels: D0 = blue (carries hsync/vsync in blanking), D1 = green,
-- D2 = red. The _n pins carry the inverted bit stream (pseudo-differential
-- LVCMOS33 outputs, as on the boards).
--
-- h_out/v_out: pixel counters (720x480p60 totals 858 x 525), free-running in
-- the pixel clock domain; kept for compatibility, not used for the timing.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity HdmiConverter is
	port (
		clk54      : in  std_logic;   -- 54 MHz system clock (q50m)
		reset_n    : in  std_logic;   -- active-low reset
		-- video inputs, 54 MHz domain, one value per pixel
		de         : in  std_logic;
		hsync      : in  std_logic;
		vsync      : in  std_logic;
		r          : in  std_logic_vector(7 downto 0);
		g          : in  std_logic_vector(7 downto 0);
		b          : in  std_logic_vector(7 downto 0);
		h_out      : out std_logic_vector(9 downto 0);
		v_out      : out std_logic_vector(9 downto 0);
		-- static pin levels instead of TMDS (see above)
		bypass     : in  std_logic := '0';
		bypass_val : in  std_logic_vector(7 downto 0) := (others => '0');
		-- clocks for HdmiPhy_generic only (27 and 135 MHz, aligned to clk54);
		-- ignored by HdmiPhy_s6, which makes them with its PLL
		clk_pix_in : in  std_logic := '0';
		clk_ser_in : in  std_logic := '0';
		-- TMDS outputs
		tmds_clk_p : out std_logic;
		tmds_clk_n : out std_logic;
		tmds_d0_p  : out std_logic;
		tmds_d0_n  : out std_logic;
		tmds_d1_p  : out std_logic;
		tmds_d1_n  : out std_logic;
		tmds_d2_p  : out std_logic;
		tmds_d2_n  : out std_logic
	);
end HdmiConverter;

architecture Behavioral of HdmiConverter is

	component HdmiPhy is
		port (
			clk54      : in  std_logic;
			rst        : in  std_logic;
			clk_pix_in : in  std_logic;
			clk_ser_in : in  std_logic;
			clk_pix    : out std_logic;
			clk_ser    : out std_logic;
			locked     : out std_logic;
			d_rise     : in  std_logic_vector(7 downto 0);
			d_fall     : in  std_logic_vector(7 downto 0);
			pins       : out std_logic_vector(7 downto 0)
		);
	end component;

	component TmdsEncoder is
		port (
			clk : in std_logic;
			ce  : in std_logic;
			rst : in std_logic;
			de  : in std_logic;
			c0  : in std_logic;
			c1  : in std_logic;
			d   : in std_logic_vector(7 downto 0);
			q   : out std_logic_vector(9 downto 0)
		);
	end component;

	constant H_TOTAL : integer := 858;
	constant V_TOTAL : integer := 525;

	-- TMDS clock channel: five 0 then five 1 per pixel (q(0) first)
	constant CLK_WORD : std_logic_vector(9 downto 0) := "1111100000";

	type word_arr is array (0 to 3) of std_logic_vector(9 downto 0);
	type sh_arr   is array (0 to 3) of std_logic_vector(7 downto 0);

	signal reset   : std_logic;
	signal clk_pix : std_logic;
	signal clk_ser : std_logic;
	signal locked  : std_logic;
	signal rst_async : std_logic;

	-- pixel domain
	signal rst_p1, rst_pix : std_logic := '1';
	signal de_r, hs_r, vs_r : std_logic := '0';
	signal r_r, g_r, b_r : std_logic_vector(7 downto 0) := (others => '0');
	signal byp_r   : std_logic := '0';
	signal bypv_r  : std_logic_vector(7 downto 0) := (others => '0');
	signal w0, w1, w2 : std_logic_vector(9 downto 0);
	signal pix_tog : std_logic := '0';
	signal h_cnt   : integer range 0 to H_TOTAL - 1 := 0;
	signal v_cnt   : integer range 0 to V_TOTAL - 1 := 0;

	-- serial domain
	signal rst_s1, rst_ser : std_logic := '1';
	signal tog1, tog2 : std_logic := '0';
	signal sh      : sh_arr := (others => (others => '0'));
	signal bit_r   : std_logic_vector(3 downto 0) := (others => '0');	-- per channel, rising half
	signal bit_f   : std_logic_vector(3 downto 0) := (others => '0');	-- per channel, falling half
	signal d_rise  : std_logic_vector(7 downto 0) := (others => '0');
	signal d_fall  : std_logic_vector(7 downto 0) := (others => '0');
	signal pins    : std_logic_vector(7 downto 0);

begin

	reset <= not reset_n;

	phy: HdmiPhy port map (
		clk54      => clk54,
		rst        => reset,
		clk_pix_in => clk_pix_in,
		clk_ser_in => clk_ser_in,
		clk_pix    => clk_pix,
		clk_ser    => clk_ser,
		locked     => locked,
		d_rise     => d_rise,
		d_fall     => d_fall,
		pins       => pins
	);

	rst_async <= reset or not locked;

	---------------------------------------------------------------------------
	-- pixel clock domain (27 MHz)
	---------------------------------------------------------------------------
	pix_rst_p: process(clk_pix, rst_async)
	begin
		if rst_async = '1' then
			rst_p1  <= '1';
			rst_pix <= '1';
		elsif rising_edge(clk_pix) then
			rst_p1  <= '0';
			rst_pix <= rst_p1;
		end if;
	end process;

	-- sample the video inputs once per pixel (54 MHz -> 27 MHz)
	pix_in_p: process(clk_pix)
	begin
		if rising_edge(clk_pix) then
			de_r   <= de;
			hs_r   <= hsync;
			vs_r   <= vsync;
			r_r    <= r;
			g_r    <= g;
			b_r    <= b;
			byp_r  <= bypass;
			bypv_r <= bypass_val;
			pix_tog <= not pix_tog;
		end if;
	end process;

	enc0: TmdsEncoder port map (clk => clk_pix, ce => '1', rst => rst_pix,
		de => de_r, c0 => hs_r, c1 => vs_r, d => b_r, q => w0);
	enc1: TmdsEncoder port map (clk => clk_pix, ce => '1', rst => rst_pix,
		de => de_r, c0 => '0', c1 => '0', d => g_r, q => w1);
	enc2: TmdsEncoder port map (clk => clk_pix, ce => '1', rst => rst_pix,
		de => de_r, c0 => '0', c1 => '0', d => r_r, q => w2);

	pos_p: process(clk_pix)
	begin
		if rising_edge(clk_pix) then
			if rst_pix = '1' then
				h_cnt <= 0;
				v_cnt <= 0;
			elsif h_cnt = H_TOTAL - 1 then
				h_cnt <= 0;
				if v_cnt = V_TOTAL - 1 then
					v_cnt <= 0;
				else
					v_cnt <= v_cnt + 1;
				end if;
			else
				h_cnt <= h_cnt + 1;
			end if;
		end if;
	end process;

	h_out <= std_logic_vector(to_unsigned(h_cnt, 10));
	v_out <= std_logic_vector(to_unsigned(v_cnt, 10));

	---------------------------------------------------------------------------
	-- serial clock domain (135 MHz), 2 bits per clock
	---------------------------------------------------------------------------
	ser_rst_p: process(clk_ser, rst_async)
	begin
		if rst_async = '1' then
			rst_s1  <= '1';
			rst_ser <= '1';
		elsif rising_edge(clk_ser) then
			rst_s1  <= '0';
			rst_ser <= rst_s1;
		end if;
	end process;

	ser_p: process(clk_ser)
		variable words : word_arr;
		variable load  : boolean;
	begin
		if rising_edge(clk_ser) then
			-- pix_tog changes once per pixel; the first clk_ser edge after a
			-- change (seen in tog1, not yet in tog2) loads the new words. The
			-- words changed on the same clk_pix edge as pix_tog, at least one
			-- clk_ser period earlier, so they are stable here.
			tog1 <= pix_tog;
			tog2 <= tog1;
			load := tog1 /= tog2;

			words := (CLK_WORD, w0, w1, w2);
			for ch in 0 to 3 loop
				if rst_ser = '1' then
					bit_r(ch) <= '0';
					bit_f(ch) <= '0';
					sh(ch)    <= (others => '0');
				elsif load then
					bit_r(ch) <= words(ch)(0);
					bit_f(ch) <= words(ch)(1);
					sh(ch)    <= words(ch)(9 downto 2);
				else
					bit_r(ch) <= sh(ch)(0);
					bit_f(ch) <= sh(ch)(1);
					sh(ch)    <= "00" & sh(ch)(7 downto 2);
				end if;
			end loop;
		end if;
	end process;

	-- p pins carry the bit, n pins its inverse; bypass drives static levels
	pin_p: process(clk_ser)
	begin
		if rising_edge(clk_ser) then
			for ch in 0 to 3 loop
				if byp_r = '1' then
					d_rise(2*ch)   <= bypv_r(2*ch);
					d_fall(2*ch)   <= bypv_r(2*ch);
					d_rise(2*ch+1) <= bypv_r(2*ch+1);
					d_fall(2*ch+1) <= bypv_r(2*ch+1);
				else
					d_rise(2*ch)   <= bit_r(ch);
					d_fall(2*ch)   <= bit_f(ch);
					d_rise(2*ch+1) <= not bit_r(ch);
					d_fall(2*ch+1) <= not bit_f(ch);
				end if;
			end loop;
		end if;
	end process;

	tmds_clk_p <= pins(0);
	tmds_clk_n <= pins(1);
	tmds_d0_p  <= pins(2);
	tmds_d0_n  <= pins(3);
	tmds_d1_p  <= pins(4);
	tmds_d1_n  <= pins(5);
	tmds_d2_p  <= pins(6);
	tmds_d2_n  <= pins(7);

end Behavioral;
