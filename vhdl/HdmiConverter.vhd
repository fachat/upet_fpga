----------------------------------------------------------------------------------
-- Module:      HdmiTestTop
-- Description: 720x480p60 HDMI TMDS encoder / serialiser.
--              Requires only a 54 MHz input clock; accepts pixel video signals
--              (de, hsync, vsync, r, g, b) from the caller and outputs the TMDS
--              serial stream.  Pixel position (h_out, v_out) is exported so
--              the caller can generate the correct video signals for each pixel.
--
-- Video format: 720x480p 59.94/60 Hz (CEA-861 format 2/3)
--   ModeLine: 27.00 720 736 798 858 480 489 495 525 -HSync -VSync
--   Pixel clock : 27 MHz
--   TMDS serial : 270 MHz  (10x pixel clock, generated internally by PLL)
--
-- TMDS channel assignment (HDMI):
--   D0 = Blue  — carries VSYNC/HSYNC control codes during blanking
--   D1 = Green — carries 0/0 control codes during blanking
--   D2 = Red   — carries 0/0 control codes during blanking
--
-- Target: Xilinx Spartan-6 (uses PLL_BASE and BUFG from UNISIM)
--         Differential outputs are driven by simple inversion; constrain
--         the pins to TMDS_33 I/O standard in the UCF file.
----------------------------------------------------------------------------------
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

library UNISIM;
use UNISIM.VComponents.all;

entity HdmiConverter is
    Port (
        clk54      : in  std_logic;   -- 54 MHz board clock
        reset_n    : in  std_logic;   -- active-low reset
        -- Video inputs (driven combinatorially by caller based on h_out/v_out)
        de         : in  std_logic;                      -- data enable
        hsync      : in  std_logic;                      -- horizontal sync
        vsync      : in  std_logic;                      -- vertical sync
        r          : in  std_logic_vector(7 downto 0);   -- red channel
        g          : in  std_logic_vector(7 downto 0);   -- green channel
        b          : in  std_logic_vector(7 downto 0);   -- blue channel
        -- Audio inputs: current unsigned 8 bit sample of each channel
        audio_l    : in  std_logic_vector(7 downto 0) := "10000000";
        audio_r    : in  std_logic_vector(7 downto 0) := "10000000";
		  
        -- Pixel position outputs (for caller to generate video signals)
        h_out      : out std_logic_vector(9 downto 0);   -- horizontal pixel index
        v_out      : out std_logic_vector(9 downto 0);   -- vertical line index
        -- TMDS differential outputs
        tmds_clk_p : out std_logic;
        tmds_d0_p  : out std_logic;
        tmds_d1_p  : out std_logic;
        tmds_d2_p  : out std_logic
    );
end HdmiConverter;

architecture Behavioral of HdmiConverter is

    ---------------------------------------------------------------------------
    -- 720x480p60 frame dimensions.
    -- Only the total counts are needed here; the caller supplies timing signals.
    --   H_TOTAL = H_DISPLAY(720) + H_FP(16) + H_SYNC_W(62) + H_BP(60) = 858
    --   V_TOTAL = V_DISPLAY(480) + V_FP(9)  + V_SYNC_W(6)  + V_BP(30) = 525
    ---------------------------------------------------------------------------
    constant H_TOTAL   : integer := 858;
    constant V_TOTAL   : integer := 525;
    constant H_DISPLAY_I : integer := 720;
    constant V_DISPLAY_I : integer := 480;

    ---------------------------------------------------------------------------
    -- PLL / clock signals
    --   PLL input  : 54 MHz
    --   VCO        : 54 * 10 = 540 MHz  (within Spartan-6 PLL VCO range 400-1000 MHz)
    --   CLKOUT0/2  : 540 / 2 = 270 MHz  (10x pixel clock, TMDS serial clock)
    ---------------------------------------------------------------------------
    signal pll_fb      : std_logic;
    signal pll_lock    : std_logic;
    signal clk_ser_raw : std_logic;
    signal clk_ser     : std_logic;   -- 270 MHz, global buffer

    signal reset       : std_logic;

    ---------------------------------------------------------------------------
    -- Video / serialiser state (all in the 270 MHz domain)
    --   One pixel = 10 serial clock cycles  (270 / 27 = 10)
    --   ser_cnt counts 0..9; at ser_cnt=9 the current pixel is encoded and
    --   the counters advance to the next pixel.
    ---------------------------------------------------------------------------
    signal h_cnt   : integer range 0 to H_TOTAL  - 1;
    signal v_cnt   : integer range 0 to V_TOTAL  - 1;
    signal ser_cnt : integer range 0 to 9;

    signal sr_clk  : std_logic_vector(9 downto 0);
    signal sr_d0   : std_logic_vector(9 downto 0);
    signal sr_d1   : std_logic_vector(9 downto 0);
    signal sr_d2   : std_logic_vector(9 downto 0);

    -- TMDS running-disparity accumulators
    signal rd_d0   : integer range -32 to 32;
    signal rd_d1   : integer range -32 to 32;
    signal rd_d2   : integer range -32 to 32;

    ---------------------------------------------------------------------------
    -- Audio / data island state
    ---------------------------------------------------------------------------
    type byte_arr is array (natural range <>) of std_logic_vector(7 downto 0);
    type par_arr  is array (0 to 3) of std_logic_vector(7 downto 0);
    type sub_arr  is array (0 to 3) of std_logic_vector(55 downto 0);

    signal aud_a1, aud_a2 : std_logic_vector(15 downto 0) := (others => '0');  -- input sync
    signal aud_s          : std_logic_vector(15 downto 0) := (others => '0');  -- stable sample (R & L)
    signal aud_acc        : integer range 0 to 374;         -- samples-per-line accumulator
    signal aud_fc         : integer range 0 to 191;         -- IEC 60958 frame counter

    -- packet slot 0: audio sample packet; slot 1: ACR / InfoFrames / null
    signal hdr0, hdr1     : std_logic_vector(23 downto 0);
    signal sub0, sub1     : sub_arr;
    signal par_h          : std_logic_vector(7 downto 0);
    signal par_s          : par_arr;

    ---------------------------------------------------------------------------
    -- TMDS helper functions (DVI 1.0 / HDMI 1.4 spec, Section 3.3)
    ---------------------------------------------------------------------------

    -- Count set bits in a byte.
    function count_ones(d : std_logic_vector(7 downto 0)) return integer is
        variable n : integer := 0;
    begin
        for i in 0 to 7 loop
            if d(i) = '1' then n := n + 1; end if;
        end loop;
        return n;
    end function;

    -- Return one of the four TMDS control tokens.
    function control_code(c1 : std_logic; c0 : std_logic)
            return std_logic_vector is
    begin
        if    c1 = '0' and c0 = '0' then return "1101010100";
        elsif c1 = '0' and c0 = '1' then return "0010101011";
        elsif c1 = '1' and c0 = '0' then return "0101010100";
        else                              return "1010101011";
        end if;
    end function;

    -- TMDS-encode one 8-bit data byte given the current running disparity.
    function tmds_encode(d : std_logic_vector(7 downto 0); rd_in : integer)
            return std_logic_vector is
        variable qm      : std_logic_vector(8 downto 0);
        variable code    : std_logic_vector(9 downto 0);
        variable ones_d  : integer;
        variable ones_q  : integer;
        variable bal_q   : integer;
    begin
        -- Step 1: build the 9-bit transition-minimised intermediate value.
        ones_d := count_ones(d);
        qm(0)  := d(0);
        if (ones_d > 4) or (ones_d = 4 and d(0) = '0') then
            for i in 1 to 7 loop qm(i) := qm(i-1) xnor d(i); end loop;
            qm(8) := '0';   -- XNOR
        else
            for i in 1 to 7 loop qm(i) := qm(i-1) xor  d(i); end loop;
            qm(8) := '1';   -- XOR
        end if;
        -- Step 2: DC balance.
        ones_q := 0;
        for i in 0 to 7 loop
            if qm(i) = '1' then ones_q := ones_q + 1; end if;
        end loop;
        bal_q := ones_q - (8 - ones_q);
        if rd_in = 0 or ones_q = 4 then
            code(9) := not qm(8);
            code(8) := qm(8);
            if qm(8) = '1' then
                code(7 downto 0) := qm(7 downto 0);
            else
                code(7 downto 0) := not qm(7 downto 0);
            end if;
        elsif (rd_in > 0 and bal_q > 0) or (rd_in < 0 and bal_q < 0) then
            code(9) := '1';
            code(8) := qm(8);
            code(7 downto 0) := not qm(7 downto 0);
        else
            code(9) := '0';
            code(8) := qm(8);
            code(7 downto 0) := qm(7 downto 0);
        end if;
        return code;
    end function;

    -- Compute the next running-disparity value after emitting 'code'.
    -- During blanking (de='0') disparity is reset to 0.
    function next_rd(rd_in : integer; code : std_logic_vector(9 downto 0);
                     de : std_logic) return integer is
        variable n  : integer := 0;
        variable rd : integer;
    begin
        if de = '0' then return 0; end if;
        for i in 0 to 9 loop
            if code(i) = '1' then n := n + 1; end if;
        end loop;
        rd := rd_in + (n - (10 - n));
        if    rd >  32 then return  32;
        elsif rd < -32 then return -32;
        else                return rd;
        end if;
    end function;

    ---------------------------------------------------------------------------
    -- HDMI data island helpers (HDMI 1.4 spec, sections 5.2 - 5.4)
    ---------------------------------------------------------------------------

    -- TERC4 coding of a 4 bit value.
    function terc4(d : std_logic_vector(3 downto 0)) return std_logic_vector is
    begin
        case d is
            when "0000" => return "1010011100";
            when "0001" => return "1001100011";
            when "0010" => return "1011100100";
            when "0011" => return "1011100010";
            when "0100" => return "0101110001";
            when "0101" => return "0100011110";
            when "0110" => return "0110001110";
            when "0111" => return "0100111100";
            when "1000" => return "1011001100";
            when "1001" => return "0100111001";
            when "1010" => return "0110011100";
            when "1011" => return "1011000110";
            when "1100" => return "1010001110";
            when "1101" => return "1001110001";
            when "1110" => return "0101100011";
            when others => return "1011000011";
        end case;
    end function;

    -- One step of the BCH(,8) parity generator (x^8 + x^2 + x + 1).
    function ecc_step(e : std_logic_vector(7 downto 0); b : std_logic)
            return std_logic_vector is
        variable r : std_logic_vector(7 downto 0);
    begin
        r := '0' & e(7 downto 1);
        if (e(0) xor b) = '1' then
            r := r xor "10000011";
        end if;
        return r;
    end function;

    function xor_red(d : std_logic_vector) return std_logic is
        variable x : std_logic := '0';
    begin
        for i in d'range loop x := x xor d(i); end loop;
        return x;
    end function;

    -- IEC 60958 channel status bit for the given frame index:
    -- consumer, LPCM, no copyright, channel 1/2, 48 kHz.
    function chan_bit(idx : integer; right : boolean) return std_logic is
    begin
        if idx = 2 or idx = 25 then return '1'; end if;
        if (not right and idx = 20) or (right and idx = 21) then return '1'; end if;
        return '0';
    end function;

    -- Audio sample subpacket for one stereo sample (unsigned 8 bit input,
    -- sent as the upper bits of a signed 24 bit word).
    function sample_sub(l : std_logic_vector(7 downto 0);
                        r : std_logic_vector(7 downto 0);
                        idx : integer) return std_logic_vector is
        variable l24, r24 : std_logic_vector(23 downto 0);
        variable csl, csr, pl, pr : std_logic;
    begin
        l24 := (not l(7)) & l(6 downto 0) & x"0000";
        r24 := (not r(7)) & r(6 downto 0) & x"0000";
        csl := chan_bit(idx, false);
        csr := chan_bit(idx, true);
        pl  := xor_red(l24) xor csl;
        pr  := xor_red(r24) xor csr;
        return pr & csr & '0' & '0' & pl & csl & '0' & '0' & r24 & l24;
    end function;

    -- Fill in the InfoFrame checksum (PB0).
    function with_csum(hb0, hb1, hb2 : std_logic_vector(7 downto 0);
                       pb : byte_arr(0 to 27)) return byte_arr is
        variable r : byte_arr(0 to 27) := pb;
        variable sum : unsigned(7 downto 0);
    begin
        sum := unsigned(hb0) + unsigned(hb1) + unsigned(hb2);
        for i in 1 to 27 loop sum := sum + unsigned(pb(i)); end loop;
        r(0) := std_logic_vector(to_unsigned(0, 8) - sum);
        return r;
    end function;

    -- Pack 7 packet bytes into subpacket i.
    function pack_sub(pb : byte_arr(0 to 27); i : integer)
            return std_logic_vector is
        variable r : std_logic_vector(55 downto 0);
    begin
        for k in 0 to 6 loop
            r(8*k+7 downto 8*k) := pb(7*i+k);
        end loop;
        return r;
    end function;

    function pack_all(pb : byte_arr(0 to 27)) return sub_arr is
        variable r : sub_arr;
    begin
        for i in 0 to 3 loop r(i) := pack_sub(pb, i); end loop;
        return r;
    end function;

    -- Audio clock regeneration: 48 kHz audio from a 27 MHz pixel clock.
    --   N = 6144, CTS = 27000 (128 * fs = 27 MHz * N / CTS)
    constant ACR_N   : std_logic_vector(19 downto 0) := x"01800";
    constant ACR_CTS : std_logic_vector(19 downto 0) := x"06978";
    constant ACR_SUB : std_logic_vector(55 downto 0) :=
        ACR_N(7 downto 0) & ACR_N(15 downto 8) & "0000" & ACR_N(19 downto 16)
        & ACR_CTS(7 downto 0) & ACR_CTS(15 downto 8) & "0000" & ACR_CTS(19 downto 16)
        & x"00";

    -- AVI InfoFrame: RGB, 4:3, VIC 2 (720x480p)
    constant AVI_PB : byte_arr(0 to 27) := with_csum(x"82", x"02", x"0D",
        (1 => x"00", 2 => x"18", 3 => x"00", 4 => x"02", others => x"00"));
    -- Audio InfoFrame: 2 channels, other values from stream header
    constant AIF_PB : byte_arr(0 to 27) := with_csum(x"84", x"01", x"0A",
        (1 => x"01", others => x"00"));
    constant AVI_SUB : sub_arr := pack_all(AVI_PB);
    constant AIF_SUB : sub_arr := pack_all(AIF_PB);

    -- Data island timing (positions within the 858 pixel line)
    --   724..731 preamble, 732..733 leading guard,
    --   734..797 two packets, 798..799 trailing guard
    --   848..855 video preamble, 856..857 video guard
    constant DI_PRE  : integer := H_DISPLAY_I + 4;
    constant DI_DATA : integer := H_DISPLAY_I + 14;
    constant DI_END  : integer := H_DISPLAY_I + 14 + 64;
    constant VP_START: integer := H_TOTAL - 10;
    constant VG_START: integer := H_TOTAL - 2;

begin

    reset <= not reset_n;

    -- Export pixel position so the caller can compute video signals.
    h_out <= std_logic_vector(to_unsigned(h_cnt, 10));
    v_out <= std_logic_vector(to_unsigned(v_cnt, 10));

    ---------------------------------------------------------------------------
    -- PLL: 54 MHz → 270 MHz serial clock
    --   CLKFBOUT_MULT=10, DIVCLK_DIVIDE=1 → VCO = 540 MHz
    --   CLKOUT0_DIVIDE=2                  → 270 MHz
    ---------------------------------------------------------------------------
    pll_inst : PLL_BASE
    generic map (
        BANDWIDTH          => "OPTIMIZED",
        CLKFBOUT_MULT      => 10,
        CLKFBOUT_PHASE     => 0.0,
        CLKIN_PERIOD       => 18.519,   -- 54 MHz
        CLKOUT0_DIVIDE     => 2,        -- 270 MHz
        CLKOUT0_DUTY_CYCLE => 0.5,
        CLKOUT0_PHASE      => 0.0,
        DIVCLK_DIVIDE      => 1,
        REF_JITTER         => 0.010
    )
    port map (
        CLKFBIN  => pll_fb,
        CLKIN    => clk54,
        RST      => reset,
        CLKFBOUT => pll_fb,
        CLKOUT0  => clk_ser_raw,
        CLKOUT1  => open,
        CLKOUT2  => open,
        CLKOUT3  => open,
        CLKOUT4  => open,
        CLKOUT5  => open,
        LOCKED   => pll_lock
    );

    -- Route the high-speed clock through a global buffer.
    bufg_ser : BUFG
    port map (I => clk_ser_raw, O => clk_ser);

    ---------------------------------------------------------------------------
    -- Main process — runs entirely at 270 MHz
    --
    -- Pixel boundary:  every 10 serial clock cycles (ser_cnt 0..9)
    -- At ser_cnt = 9 : encode the pixel at (h_cnt, v_cnt), load the shift
    --                  registers, then advance h_cnt / v_cnt.
    -- At ser_cnt = 0..8 : shift the registers right, serialising bits 1..9.
    --                  Bit 0 of each 10-bit code is output on the load cycle
    --                  (ser_cnt=9) via the bottom of the freshly loaded register.
    --
    -- Initialising ser_cnt=9 in reset ensures the very first active clock
    -- immediately triggers a load, preventing stale data from being shifted out.
    ---------------------------------------------------------------------------
    main_p : process(clk_ser)
        -- Pixel-domain variables (evaluated once per pixel at the load cycle)
        variable code_d0  : std_logic_vector(9 downto 0);
        variable code_d1  : std_logic_vector(9 downto 0);
        variable code_d2  : std_logic_vector(9 downto 0);
        variable ip       : integer range 0 to 63;
        variable pc       : integer range 0 to 31;
        variable cur_hdr  : std_logic_vector(23 downto 0);
        variable cur_sub  : sub_arr;
        variable hbit     : std_logic;
        variable bit_e    : std_logic_vector(3 downto 0);
        variable bit_o    : std_logic_vector(3 downto 0);
        variable vid_next : boolean;
        variable ns       : integer range 1 to 2;
        variable acc_n    : integer range 0 to 1023;
        variable pres     : std_logic_vector(3 downto 0);
        variable bflags   : std_logic_vector(3 downto 0);
        variable sl, sr   : std_logic_vector(7 downto 0);
    begin
        if rising_edge(clk_ser) then
            -- Synchronise audio input; only accept values stable for 2 clocks.
            aud_a1 <= audio_r & audio_l;
            aud_a2 <= aud_a1;
            if aud_a1 = aud_a2 then
                aud_s <= aud_a2;
            end if;

            if reset = '1' or pll_lock = '0' then
                -- Hold everything in reset; start with ser_cnt=9 so the first
                -- active cycle immediately executes the load path.
                ser_cnt <= 9;
                h_cnt   <= 0;
                v_cnt   <= 0;
                sr_clk  <= "1111100000";
                sr_d0   <= control_code('0', '0');
                sr_d1   <= control_code('0', '0');
                sr_d2   <= control_code('0', '0');
                rd_d0   <= 0;
                rd_d1   <= 0;
                rd_d2   <= 0;
                aud_acc <= 0;
                aud_fc  <= 0;
                hdr0    <= (others => '0');
                hdr1    <= (others => '0');
                sub0    <= (others => (others => '0'));
                sub1    <= (others => (others => '0'));
                par_h   <= (others => '0');
                par_s   <= (others => (others => '0'));

            elsif ser_cnt = 9 then
                ---------------------------------------------------------------
                -- Load cycle: encode the pixel at the current position.
                -- de/hsync/vsync/r/g/b are driven combinatorially by the
                -- caller based on h_out/v_out and are stable by this edge.
                ---------------------------------------------------------------
                ser_cnt <= 0;

                -- Video guard band and preamble are only sent if active video
                -- follows on this or the next line.
                vid_next := (v_cnt = V_TOTAL - 1) or (v_cnt < V_DISPLAY_I - 1);
                ip := 0;
                pc := 0;
                if h_cnt >= DI_DATA and h_cnt < DI_END then
                    ip := h_cnt - DI_DATA;
                    pc := ip mod 32;
                end if;

                -- TMDS encoding.
                if de = '1' then
                    -- Active pixels: encode RGB data.
                    -- D0 = Blue, D1 = Green, D2 = Red  (HDMI channel mapping).
                    code_d0 := tmds_encode(b, rd_d0);
                    code_d1 := tmds_encode(g, rd_d1);
                    code_d2 := tmds_encode(r, rd_d2);
                elsif vid_next and h_cnt >= VG_START then
                    -- Video guard band
                    code_d0 := "1011001100";
                    code_d1 := "0100110011";
                    code_d2 := "1011001100";
                elsif vid_next and h_cnt >= VP_START then
                    -- Video preamble: CTL = 1000
                    code_d0 := control_code(vsync, hsync);
                    code_d1 := control_code('0', '1');
                    code_d2 := control_code('0', '0');
                elsif h_cnt >= DI_PRE and h_cnt < DI_PRE + 8 then
                    -- Data island preamble: CTL = 1010
                    code_d0 := control_code(vsync, hsync);
                    code_d1 := control_code('0', '1');
                    code_d2 := control_code('0', '1');
                elsif (h_cnt >= DI_PRE + 8 and h_cnt < DI_DATA)
                        or (h_cnt >= DI_END and h_cnt < DI_END + 2) then
                    -- Data island leading / trailing guard band
                    code_d0 := terc4("11" & vsync & hsync);
                    code_d1 := "0100110011";
                    code_d2 := "0100110011";
                elsif h_cnt >= DI_DATA and h_cnt < DI_END then
                    -- Data island: header on D0, subpackets on D1 / D2
                    if ip < 32 then
                        cur_hdr := hdr0;
                        cur_sub := sub0;
                    else
                        cur_hdr := hdr1;
                        cur_sub := sub1;
                    end if;
                    if pc < 24 then
                        hbit := cur_hdr(pc);
                    else
                        hbit := par_h(pc - 24);
                    end if;
                    for j in 0 to 3 loop
                        if pc < 28 then
                            bit_e(j) := cur_sub(j)(2*pc);
                            bit_o(j) := cur_sub(j)(2*pc + 1);
                        else
                            bit_e(j) := par_s(j)(2*pc - 56);
                            bit_o(j) := par_s(j)(2*pc - 55);
                        end if;
                    end loop;
                    if pc = 0 then
                        code_d0 := terc4('0' & hbit & vsync & hsync);
                    else
                        code_d0 := terc4('1' & hbit & vsync & hsync);
                    end if;
                    code_d1 := terc4(bit_e);
                    code_d2 := terc4(bit_o);
                else
                    -- Blanking: carry sync polarity in D0 control codes.
                    code_d0 := control_code(vsync, hsync);
                    code_d1 := control_code('0', '0');
                    code_d2 := control_code('0', '0');
                end if;

                -- BCH parity generation, two subpacket bits / one header bit
                -- per pixel; parity is sent in the last four pixels.
                if h_cnt >= DI_DATA and h_cnt < DI_END then
                    if pc < 28 then
                        for j in 0 to 3 loop
                            par_s(j) <= ecc_step(ecc_step(par_s(j), cur_sub(j)(2*pc)),
                                                 cur_sub(j)(2*pc + 1));
                        end loop;
                        if pc < 24 then
                            par_h <= ecc_step(par_h, cur_hdr(pc));
                        end if;
                    elsif pc = 31 then
                        par_h <= (others => '0');
                        par_s <= (others => (others => '0'));
                    end if;
                else
                    par_h <= (others => '0');
                    par_s <= (others => (others => '0'));
                end if;

                -- Once per line: queue the audio sample packet. 48 kHz audio
                -- on a 31468.5 Hz line rate gives 572/375 samples per line.
                if h_cnt = 0 then
                    acc_n := aud_acc + 572;
                    if acc_n >= 750 then
                        ns := 2;
                        aud_acc <= acc_n - 750;
                        pres := "0011";
                    else
                        ns := 1;
                        aud_acc <= acc_n - 375;
                        pres := "0001";
                    end if;
                    sl := aud_s(7 downto 0);
                    sr := aud_s(15 downto 8);
                    bflags := "0000";
                    sub0 <= (others => (others => '0'));
                    for k in 0 to 3 loop
                        if k < ns then
                            sub0(k) <= sample_sub(sl, sr, (aud_fc + k) mod 192);
                            if (aud_fc + k) mod 192 = 0 then
                                bflags(k) := '1';
                            end if;
                        end if;
                    end loop;
                    hdr0 <= bflags & "0000" & "000" & '0' & pres & x"02";
                    aud_fc <= (aud_fc + ns) mod 192;
                end if;

                -- Slot 1 rotates through ACR, AVI InfoFrame, Audio InfoFrame, null.
                if h_cnt = 1 then
                    case v_cnt mod 4 is
                        when 0 =>
                            hdr1 <= x"000001";
                            sub1 <= (others => ACR_SUB);
                        when 1 =>
                            hdr1 <= x"0D0282";
                            sub1 <= AVI_SUB;
                        when 2 =>
                            hdr1 <= x"0A0184";
                            sub1 <= AIF_SUB;
                        when others =>
                            hdr1 <= x"000000";
                            sub1 <= (others => (others => '0'));
                    end case;
                end if;

                -- Load the TMDS clock channel (always "1111100000" = pixel clock).
                sr_clk <= "1111100000";
                sr_d0  <= code_d0;
                sr_d1  <= code_d1;
                sr_d2  <= code_d2;

                -- Update running disparity.
                rd_d0 <= next_rd(rd_d0, code_d0, de);
                rd_d1 <= next_rd(rd_d1, code_d1, de);
                rd_d2 <= next_rd(rd_d2, code_d2, de);

                -- Advance pixel / line counters.
                if (h_cnt = H_TOTAL - 1) then
                    h_cnt <= 0;
                    if (v_cnt = V_TOTAL - 1) then
                        v_cnt <= 0;
                    else
                        v_cnt <= v_cnt + 1;
                    end if;
                else
                    h_cnt <= h_cnt + 1;
                end if;

            else
                ---------------------------------------------------------------
                -- Shift cycles: serialise bits 1..9.
                ---------------------------------------------------------------
                ser_cnt <= ser_cnt + 1;
                sr_clk  <= '0' & sr_clk(9 downto 1);
                sr_d0   <= '0' & sr_d0(9 downto 1);
                sr_d1   <= '0' & sr_d1(9 downto 1);
                sr_d2   <= '0' & sr_d2(9 downto 1);
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- TMDS differential outputs.
    -- Bit 0 of each shift register is the current serial output bit.
    -- The inverted signal drives the complementary pin of each LVDS pair.
    -- Constrain both members of each pair to TMDS_33 in the UCF file.
    ---------------------------------------------------------------------------
    tmds_clk_p <= sr_clk(0);
--    tmds_clk_n <= not sr_clk(0);
    tmds_d0_p  <= sr_d0(0);
--    tmds_d0_n  <= not sr_d0(0);
    tmds_d1_p  <= sr_d1(0);
--    tmds_d1_n  <= not sr_d1(0);
    tmds_d2_p  <= sr_d2(0);
--    tmds_d2_n  <= not sr_d2(0);

end Behavioral;
