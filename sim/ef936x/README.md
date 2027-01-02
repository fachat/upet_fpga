# Drawing engine test (EF9365 / EF9366)

GHDL tests of the drawing engine `vhdl/EF936x.vhd`. See the "Drawing engine" section of `VIDEO.md` for its registers.

## Run

```bash
cd sim/ef936x
make -f ef936x.mk unit      # the engine alone (takes some minutes)
make -f ef936x.mk system    # in the whole design; writes out/frame.png (takes some minutes)
make -f ef936x.mk hsg       # HSG card emulation; writes out/hsg*.png. Use -j3 to run its three parts at the same time
make -f ef936x.mk test      # all
```

The exit status is non-zero if a test fails.

## Engine alone (tb_ef936x.vhd)

Runs twice, with 512k and with 1M video RAM. A reference model in the test bench draws the same into a second memory,
and both memories and all registers are compared after each command. The model calculates each dot directly, it does
not step through the line or the character as the engine does.

- reset values and read back of all registers
- the dotted line of the datasheet (page 17), compared dot by dot with the coordinates printed there, and erased again
- the character "A" of the datasheet (page 21), in two sizes and all four orientations
- interrupts: ready, vertical blanking, light pen. An interrupt at any time around a read of STATUS is seen exactly once
- number of RAM slots, and time, for a line and for clear screen
- 1500 random commands, with random window, pixel size, colours, XOR, character size and orientation, line type, and position,
  also outside of the window and at the end of the video RAM. RAM slots are granted at random

The model has the glyphs of only four characters. The font itself (`vhdl/EF936xFont.vhd`) was read from the scans of both
documents in `docs`; all characters can be seen in `out/frame.png` of the system test.

## Whole design (tb_ef936x_sys.vhd)

`vhdl/ShellUltra.vhd` with a model of the 65816 bus cycles, one after the other without gaps, and models of both RAMs.

- the registers by the index register, and memory mapped; interrupt through r35/r36
- a picture is drawn twice: while the CPU does nothing else, and while it writes and reads the video RAM all the time, with
  DAC DMA. Both pictures must be the same, and the CPU must read what it wrote
- the CPU writes to bytes that the engine draws in at the same time; no write may get lost
- the CPU must need the same time for reads of the fast RAM while the engine clears the screen
- set-up and hold time of address and data at the end of each write
- a line at 1 MHz
- the displayed frame is written to `out/frame.ppm` and `out/frame.png`

`ghdl --elab-run ... tb_ef936x_sys -gHAS_GDP="'0'"` checks that a build without the engine does not accept r63 = 255.

## HSG card (tb_hsg.vhd)

The same model of the CPU, with the registers of the HSG card at $af00. Runs three times: 512x512, 512x256, and 512x512 at 60 Hz.

- register bank $fc; $afxx is RAM before the card is enabled, and has the same contents after it is disabled
- all registers of the card, also at 1 MHz; no access to them from other banks, or with the 8296 memory map
- XOR, reading pixels, and the two pages
- the frame after the display switch is compared pixel by pixel with the bitmap in the video RAM
- after switching back, the text screen must look exactly as before
