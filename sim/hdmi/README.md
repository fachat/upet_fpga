# HDMI output test bench

Self-checking GHDL test bench for the HDMI output: `vhdl/HdmiConverter.vhd`,
`vhdl/TmdsEncoder.vhd` and one of the two `HdmiPhy` versions.

## Run

```bash
cd sim/hdmi
make -f hdmi.mk test       # generic PHY (HdmiPhy_generic.vhd), about 30 s
make -f hdmi.mk test-s6    # Spartan-6 PHY (HdmiPhy_s6.vhd) with the Xilinx models, about 1 min
make -f hdmi.mk wave       # generic PHY, also writes out/hdmi.ghw for GTKWave
```

Each run ends with `PASS` or `FAIL` from `check_hdmi.py`, and make stops with
an error on `FAIL`.

`test` needs only GHDL (tested with 4.1.0) and Python 3.

`test-s6` also needs the ISE installation: it compiles the UNISIM simulation
models it uses (BUFG, ODDR2, PLL_ADV, PLL_BASE) from
`$(XILINX)/vhdl/src/unisims` into `out/unisim` (default
`XILINX=/opt/Xilinx/14.7/ISE_DS/ISE`; set it for another location). The models
need two types from the IEEE VITAL packages, which some GHDL builds (Ubuntu's)
leave out; `vital_stub.vhd` declares just those two, and the makefile patches
a copy of `unisim_VPKG.vhd` to use it. The ISE files themselves are not changed.

## Design

```
Top (54 MHz) --de/sync/rgb--> HdmiConverter
                                |  27 MHz: input registers, 3 x TmdsEncoder
                                | 135 MHz: 10-bit shift register per channel, 2 bits/clock
                                v
                              HdmiPhy  (PLL 54 -> 27/135 MHz, DDR output per pin)
                                |
                              8 pins: clk, d0, d1, d2, each p and inverted n
```

- `TmdsEncoder.vhd` and `HdmiConverter.vhd` are plain VHDL (numeric_std only).
- `HdmiPhy_s6.vhd`: PLL_BASE (feedback through a BUFG, so the 27/135 MHz clocks
  are phase-aligned with the 54 MHz system clock), BUFGs, one ODDR2 per pin.
- `HdmiPhy_generic.vhd`: the same entity with the clocks taken from the ports
  `clk_pix_in`/`clk_ser_in` and a behavioural DDR output; for simulation, and
  as the starting point for another FPGA.
- A project uses exactly one of the two `HdmiPhy` files. The ISE projects
  (`ultipet13ahdmi`, `ultracpu30a`) use `HdmiPhy_s6.vhd`.

## What the test does

- Clocks: one 270 MHz base clock gives 54 MHz (`clk54`) and, for the generic
  PHY, aligned 27 and 135 MHz clocks. With the Spartan-6 PHY the UNISIM PLL
  model makes 27 and 135 MHz from `clk54`.
- A video source in the 54 MHz domain sends 4 frames of 40 x 6 pixels, a new
  pixel on every second falling `clk54` edge, as Top's colour mixer does:
  fixed patterns (00/FF/10/EF), then pseudo-random data, with hsync and vsync
  in the blanking. Every pixel is logged to `src.txt`.
- A receiver samples the eight pins in the middle of each bit, finds the word
  boundaries from the TMDS clock channel (five 0 then five 1 bits per pixel),
  and logs the three 10-bit words of every pixel to `dec.txt`. It counts
  samples where an `_n` pin is not the inverse of its `_p` pin.
- At the end the `bypass` input is checked: the pins must show the static
  `bypass_val` levels (used for VGA mode on the Ulti-PET 1.3a HDMI board).
- `check_hdmi.py` has its own model of the DVI 1.0 encoder. It checks:
  - the received words, word for word, against the model, including the
    running disparity;
  - that every word decodes back to the source pixel, and the control words
    in the blanking carry hsync/vsync on channel 0;
  - that every source pixel arrived exactly once;
  - that the running disparity stays small (DC balance).

A deliberate error in the encoder's disparity update makes the check fail,
so the test does catch encoder bugs.
