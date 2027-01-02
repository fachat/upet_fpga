
# VICCY-II

The Viccy-II is a re-implementation of the video code from the Micro-PET (nick-named Viccy), but using the full capabilities
of the Ultra-CPU's FPGA. In addition to the emulation of the few CRTC registers already done in the Micro-PET,
it adds a lot of other features similar to those from the C128's VDC, and the C64's VIC-II.

The Viccy-II, as the Viccy before, is using a fixed VGA-defined timing for outputting the video signal.
This means, that anything defined here just paints pixels onto that frame canvas.

Currently the Viccys support 720x576 at progressive 50Hz or 720x480 at 60 Hz VGA timing. Also, if "TV timing" is selected, "interlace" mode is supported too with half the pixel frequency, and half the vertical resolution. A 12" PET monitor can be used too.

As 80 character with 8 pixel width consume
640 pixels in the horizontal resolution and only 400 rows (interlace), there are borders that can be set to a specific colour, or used for sprites. The flexible VICCY-II geometry capabilities inherited from the CRTC specs allows resolutions up to the full supported VGA size.

## Overview

This is an overview on the register set. Registers are marked with which chip they should be
compatible with (roughly). Note, that the VDC is an extension to the CRTC. CRTC register are not additionally marked as VDC.

These are the memory locations seen by the CPU:

- $e880 (59520): status register (read), index register (write only)
- $e881 (59521): read/write access to register specified in index register
- $e882 (59522): read/write access to index register (new)
- $e883 (59523): read/write access to register as in $e881; each access increases index register by one (new)

Note that the last two registers are new and should provide easier access to the register file.

 [CRTC emulation](#crtc-emulation)

The following are the internal Viccy registers:

- r1: HDISP: horizontal displayed - defines how many characters are displayed on a character row. (CRTC)
  - note: if upet compatibility (r32.7) is set, this is always for 40 columns even if in 80 column mode.
  - note: the width of the display window is kept when switching between 40 and 80 columns with r8.7. If r32.7 is not set, a value of 40 written in 40 column mode reads back as 80 after switching to 80 columns.
- r5: HDISP_MM: if registers are memory-mapped (r32.6 = 1), same as r1.
- r6: VDISP: vertial displayed - the number of character rows displayed in a frame (CRTC)
- r8: MODE: mode register
  - bit 1-0: 
    - 00= normal display; every second rasterline stays dark, including border and sprites
    - 01= as 11, but every second rasterline stays dark
    - 10= interlace (show every scanline twice, i.e. r9 is effectivly twice its value)
    - 11= double vertical resolution
  - bit 4: if set in addition to TV timing, use sync timing for real PET monitor
  - bit 5: if set, use TV timing, i.e. 720x480i60 resp. 720x576i50 (halfs pixel clock)
  - bit 6: if set, use 720x480p60 instead of 720x576p50
  - bit 7: if set, use 80 columns instead of 40 columns (doubles pixel clock)
  Note: if upet compat mode is set, bits 4-7 are not modified on writes
- r9: CHEIGHT: (bits 3-0) scan lines per character - 1 (CRTC)
  - note: in upet compat mode, also sets the vertical position (r39): to 80 for values 0-7, and to 60 for values from 8. Values above 8 are limited to 8 (9 scan lines)
- r10: CRSR_STRT: cursor start scan line:  (CRTC)
  - bits 4-0: number of scan line where reverse video cursor starts (0=top)
  - bits 6-5: 
    - 00: solid cursor
    - 01: cursor off
    - 10: blink at 1/16th of the frame rate
    - 11: blink at 1/32th of the frame rate
- r11: CRSR_END: cursor end scan line + 1 (CRTC)
- r12: MEM_STRT_H: start of video memory high (CRTC)
  - note: if upet compat mode, high bit (A15) is inverted
  - note: if r40.0 is set, accesses the alternate video base address
- r13: MEM_STRT_L: start of video memory low (CRTC)
  - note: if r40.0 is set, accesses the alternate video base address
- r14: CRSR_POS_H: cursor position high (CRTC)
  - note: if upet compat mode, high bit (A15) is inverted
- r15: CRSR_POS_L: cursor position low (CRTC)
- r20: ATT_STRT_H: attribute start address high (VDC)
  - note: if r40.0 is set, accesses the alternate attribute base address
- r21: ATT_STRT_L: attribute start address low (VDC)
  - note: if r40.0 is set, accesses the alternate attribute base address
- r22: CHR_HDISP: Horizontal displayed pixel per char
  - bits 3-0: displayed: number of bits displayed from the character definition (not VDC!)
  - bits 7-4: n/a (note, in VDC this is total number of horizontal bits timed for a char, -1. But here fixed to 7)
- r23: CHR_VDISP: character displayed vertical: number of scan lines -1 of the displayed part of a character (VDC)
- r24: VSCRL: vertical smooth scroll (partly VDC, scroll similar to VIC-II)
  - bits 3-0: number of scan lines to scroll the screen up
  - bit 4: RSEL: if set, extend upper and lower border by one character row each (r9 + 1 scan lines) into the display window. The size of the border does not depend on the smooth scroll value
  - bit 5: character blink rate - 0 blinks characters in 1/16th frame rate, 1 in 1/32th (VDC)
  - bit 6: reverse screen - exchange foreground and background colours when set (VDC)
- r25: HSCRL: horizontal smooth scroll (partly VDC, scroll similar to VIC-II)
  - bits 2-0: number of pixels to shift the output to the right
  - bit 4: CSEL: if set, extend left border by 8 pixels and right border by 8 pixels
    - TODO: according to https://www.c64-wiki.de/wiki/VDC bit4=1 is 40 col mode
  - bit 5: unused (semigraphic mode (display the last pixel of a char in the intercharacter spacing, instead of background))
  - bit 6: -
  - bit 7: -
- r26: FGBG_COLS: default colours (VDC, not in full colour modes, other restrictions see video modes below))
  - bits 3-0: background color
  - bits 7-4: foreground color
- r27: ROW_INC: address increment per row: add this to the memory address after each character row (VDC)
- r28: CSET_STRT_H: character set start address
  - bits 7-5: character generator address bits A13-A15. (VDC)
- r29: ULINE: underline scan line count (VDC)

- r30: RLINE_L: read: rasterline counter low (bits 0-7); write: rasterline match value
- r31: RLINE_H: read: rasterline counter high (bits 8-9); write: rasterline match value
  - note: without interlace (r8.1 = 0), bit 0 of the match value is ignored, and the match is at the odd rasterline of the pair: both 80 and 81 match at rasterline 81. With interlace, the match is at the exact rasterline. With TV timing (r8.5), bit 0 is ignored too
  - note: the counter starts above the visible area. The first visible rasterline is 18 of 625 at 50 Hz, and 44 of 525 at 60 Hz
  - note: with TV timing, the counter has the same range, but goes up by two with each displayed line, and bit 0 always reads as 0. So wait until a rasterline is reached or passed, not for an exact value. FPGA builds from before the end of December 2026 return half the value with TV timing (while the match value is not halved)

- r32: CTRL: control register
  - bit 0: attribute enable (VDC)
  - bit 1: bitmap mode (hires)
  - bit 2: extended mode (enable full and multicolor text modes)
  - bit 3: -
  - bit 4: DEN: display enable
  - bit 5: palette select (legacy half-select bit)
  - bit 6: if set, map registers into memory (see below)
  - bit 7: PET/Micro-PET compatible (see r1,r8,r9,r12,r14,r39)

- r33: EXT_BGCOLS: extended background colour 
  - bits 3-0 background colour 1
  - bits 7-4 background colour 2
- r34: BRDR_COL: border colour
  - bits 3-0: border colour
- r35: IRQ_CTRL: IRQ control (VIC-II)
  - bit 0: raster match enable
  - bit 1: sprite/bitmap collision enable
  - bit 2: sprite/sprite collision enable
  - bit 3: sprite/border collision enable
  - bit 4: drawing engine enable (see [Drawing engine](#drawing-engine))
  - bit 7-5: unused
- r36: IRQ_STAT: IRQ status; read the interrupt status. Clear by writing 1s into relevant bits (VIC-II)
  - bit 0: raster match occured
  - bit 1: sprite/bitmap collision occured
  - bit 2: sprite/sprite collision occured
  - bit 3: sprite/border collision occured
  - bit 4: drawing engine interrupt. Same as bit 7 of its STATUS register r64 (when r63=255); writing 1 clears it there too
  - bit 6-5: unused
  - bit 7: one when interrupt has occurred
- r37: SYNC: sync status
  - bit 5: vsync
  - bit 6: hsync

- r38: HPOS: horizontal position (in chars); replaces r2
  - bit 0-6, defaults to 9 (on 54 MHz), which centers a 640 pixel wide window
- r39: VPOS: vertical position (in rasterlines) of start of raster screen; replaces r7
  - bit 0-7, defaults to 80; in upet compat mode, gets set when r9 is written (see there)
  - note: the display window starts at rasterline r39 + 1. With the default, 25 rows with 8 rasterlines/char are about centered at 60 Hz (37 lines above, 43 below the window), but are in the upper part of the screen at 50 Hz (63 lines above, 113 below)

- r40: ALT1: alternate register control I
  - bit 0: if set, enable access to alternate r12/r13 video memory, r20/r21 attribute memory addresses, and r25 horizontal shift/border
  - bit 1: alternate bitmap mode bit
  - bit 2: alternate attribute mode bit
  - bit 3: alternate extended mode bit
  - bit 4: if set, set palette to alternate palette on raster match - reset to original palette at start of screen 
  - bit 5: if set, set bitmap, attribute and extended mode bits to alternate values on raster match - reset to orig values at start of screen
  - bit 6: if set, set attribute address memory counter to alternate address on raster match (r38/39) - reset to orig values at start of screen
  - bit 7: if set, set video memory address counter to alternate address on raster match (r38/39) - reset to orig values at start of screen
- r41: ALT2: alternate register control II
  - bit 0-3: alternate raster row counter for a character cell
  - bit 6: if set, set set horizontal sync (R25.0-3) and horizontal border extension (R25.4) to alternate value on raster match
  - bit 7: if set, set the raster row counter to alternate value on raster match

Sprite registers (subject to change):

- r42: SPRT_BASE: sprite block base (high)
  - in 8-sprite builds, the top 8 bytes in the page given here are sprite pointers; in 16-sprite builds, the top 16 bytes are used
  - in addition, bits 7/6 are bits 15/14 of sprite data base address
  - initializes to $97, so mapped pointers are at $87f8-$87ff

- r43: SPRT_BRDR: sprite-border collision 
- r44: SPRT_SPRT: sprite-sprite collision (VIC-II) 
- r45: SPRT_RSTR: sprite-data collision (VIC-II) 

- r46: SPRT_MCOL1: sprite multicolor 0 (VIC-II)
- r47: SPRT_MCOL2: sprite multicolor 1 (VIC-II)

- r48: SPRT_BRDR2: sprite-border collision (reserved, sprites 8-15)
- r49: SPRT_SPRT2: sprite-sprite collision (VIC-II) (reserved, sprites 8-15)
- r50: SPRT_RSTR2: sprite-data collision (VIC-II) (reserved, sprites 8-15)

- r63: REGWIN_SEL: register window selector for r64-r95
  - reset value: 0
  - valid values:
    - 0: r64-r79 = normal palette entries 0-15; r80-r95 = alternate palette entries 0-15
    - 4: r64-r95 = sprite control registers (old r48-r79)
    - 5: if the shell/top-level build enables 16 sprites, r64-r95 = sprite control registers for sprites 8-15
    - 6: r64-r71 = sprite foreground colours for sprites 0-7; in 16-sprite builds r72-r79 = sprite foreground colours for sprites 8-15
    - 255: r64-r95 = drawing engine, see [Drawing engine](#drawing-engine). In builds without it, this value is ignored, and r63 does not read back as 255
  - writes with any other value are ignored

- r64-67: VCCY_SPRT_BASE_0: Sprite 0 (when r63=4)
- r64: X coordinate sprite 0 (VIC-II)
  - note: X coordinates are 2x2 pixels in 40 column modes, except fine mode is set (r67.6)
- r65: Y coordinate sprite 0 (VIC-II)
  - note: Y coordinates are 2x2 pixels in non-double modes (r8.0/1 != "11"), except fine mode is set (r67.6)
- r66: sprite 0 extra
  - bit 1-0: bits 9-8 of sprite 0 X coordinate (80 cols/fine) / bit 0 only in 40 col modes
  - bit 5-4: bits 9-8 of sprite 0 Y coordinate (double resolution/fine) / bit 4 only if non-double modes
  - note: X coordinates are 2 pixels wide in 40 column modes, except fine mode is set (r67.6)
  - note: Y coordinates are 2 pixel rows high in non-double-resolution modes (r8.0/1 != "11"), except fine mode is set (r67.6)
- r67: sprite 0 control
  - bit 0: enable
  - bit 1: X-expand
  - bit 2: Y-expand
  - bit 3: Multicolour flag
  - bit 4: sprite data priority: if set high, raster overlays the sprite
  - bit 5: sprite border flag (if set, show sprite over border)
  - bit 6: if set, use 80 col (X) / double resolution (Y) coordinates, and the 80 col pixel clock (sprite pixels are one VGA pixel wide instead of two)
  - bit 7: if set, use the alternative palette for the sprite
- r68-: SPRT_BASE_1: sprite 1 (when r63=4)
- r72-: SPRT_BASE_2: sprite 2 (when r63=4)
- r76-: SPRT_BASE_3: sprite 3 (when r63=4)
- r80-: SPRT_BASE_4: sprite 4 (when r63=4)
- r84-: SPRT_BASE_5: sprite 5 (when r63=4)
- r88-: SPRT_BASE_6: sprite 6 (when r63=4)
- r92-: SPRT_BASE_7: sprite 7 (when r63=4)

- r64-67: VCCY_SPRT_BASE_8: Sprite 8 (when r63=5 in a 16-sprite build)
- r68-: SPRT_BASE_9: sprite 9 (when r63=5 in a 16-sprite build)
- r72-: SPRT_BASE_10: sprite 10 (when r63=5 in a 16-sprite build)
- r76-: SPRT_BASE_11: sprite 11 (when r63=5 in a 16-sprite build)
- r80-: SPRT_BASE_12: sprite 12 (when r63=5 in a 16-sprite build)
- r84-: SPRT_BASE_13: sprite 13 (when r63=5 in a 16-sprite build)
- r88-: SPRT_BASE_14: sprite 14 (when r63=5 in a 16-sprite build)
- r92-: SPRT_BASE_15: sprite 15 (when r63=5 in a 16-sprite build)

- r64: SPRT_COL_0: color sprite 0 (VIC-II, when r63=6)
- r65: SPRT_COL_1: color sprite 1 (VIC-II, when r63=6)
- r66: SPRT_COL_2: color sprite 2 (VIC-II, when r63=6)
- r67: SPRT_COL_3: color sprite 3 (VIC-II, when r63=6)
- r68: SPRT_COL_4: color sprite 4 (VIC-II, when r63=6)
- r69: SPRT_COL_5: color sprite 5 (VIC-II, when r63=6)
- r70: SPRT_COL_6: color sprite 6 (VIC-II, when r63=6)
- r71: SPRT_COL_7: color sprite 7 (VIC-II, when r63=6)
- r72: SPRT_COL_8: color sprite 8 (VIC-II, when r63=6 in a 16-sprite build)
- r73: SPRT_COL_9: color sprite 9 (VIC-II, when r63=6 in a 16-sprite build)
- r74: SPRT_COL_10: color sprite 10 (VIC-II, when r63=6 in a 16-sprite build)
- r75: SPRT_COL_11: color sprite 11 (VIC-II, when r63=6 in a 16-sprite build)
- r76: SPRT_COL_12: color sprite 12 (VIC-II, when r63=6 in a 16-sprite build)
- r77: SPRT_COL_13: color sprite 13 (VIC-II, when r63=6 in a 16-sprite build)
- r78: SPRT_COL_14: color sprite 14 (VIC-II, when r63=6 in a 16-sprite build)
- r79: SPRT_COL_15: color sprite 15 (VIC-II, when r63=6 in a 16-sprite build)

Palette registers:

- when r63=0:
  - r64-r79: normal palette entries 0-15
  - r80-r95: alternate palette entries 0-15

- when r64=1,2,3:
  - reserved for larger palette entries, e.g. going to 24 bit colour depth in HDMI builds. Plan is to auto-set them when writing the r63=0 registers to keep compatibility.

The sprite count is selected by a generic passed from the shell/top-level VHDL into the Video block. In 8-sprite builds, only register windows 0, 4, and 6 are valid. In 16-sprite builds, window 5 is additionally enabled, sprite colour window 6 expands to r79, and the sprite pointer table grows from the top 8 bytes of the selected page to the top 16 bytes.

### Memory-mapped registers

If r32.6 is set, then the registers are not only accessible via the standard two bytes interface (and the extended 4 byte interface described above), but also mapped into I/O memory from $E884-$E8DF. The register number directly translates to the address by calculating $E880 + regnumber.

Note that the first four registers would not be available as memory-mapped. However, only register 1 is implemented for compatibility with the (Micro-) PET. Thus, register 1 is then directly accessible on address $E885 (as $E881 is still occupied by the 4 address interface).

## CRTC/VDC emulation

The Video code (partially) emulates only a subset of the CRTC registers, as given 
in the register description above.

As usual with the CRTC, you have to write the register number to $e880 (59520),
the write the value to write to the register to $e881 (59521). 
Alternatively, you can use register $e883 to read or write a CRTC register - but when you access it, the index register 
increases by one. This allows setting multiple consecutive values without having to reload the index register.

The video code emulates some kind of hybrid between the C128 VDC (which basically includes
the CRTC registers), the PET CRTC, and the C64 VIC-II. PET CRTC emulation is made as good as possible as makes sense
with a VGA timing running in the background. VDC is partially emulated, and features coming from the VIC-II are separate.

## Video modes

The following video modes are supported

### Text modes

For all the text modes, the hires bit in r32.1 must be zero.

1. single colour text mode (VDC/CRTC)

In this mode, extended mode and attribute memory are disabled in R32.2 and R32.0 respectively.

Each character data is read from character memory, and used as index in the character generator memory.
The data from the character generator memory is shifted out, using foreground (1-pixels) or background (0-pixels) colours
from R26.

This basically emulates a simple b/w screen, just with colours adjustable via R26.

2. attribute colour text mode (VDC)

This is the VDC's attribute colour mode. To achieve this, extended mode bit r32.2 must be 0, and attribute enable bit r32.0 must be 1.

Together with the character value an attribute value is being read from video memory.
This attribute byte contains the following bits:

- bit 7: alternate character set
- bit 6: reverse video attribute bit
- bit 5: underline attribute bit
- bit 4: blink attribute bit
- bit 3-0: foreground colour

Using the additional alternate character set bit from the attribute byte, the character bit value is loaded from memory
and streamed out. 1-bits get the foreground colour from the attribute byte. 0-bits get the background colour from r26.

Note, that the alternate character set bit and the graphics output from the VIA CA2 are XOR'd.

3. full colour text mode (ColourPET)

This is the Colour-PET video mode. To achieve it, the extended mode bit r32.2 must be set, and the attribute enable bit r32.0 must be 0.

In this mode, again character value and attributes are loaded from memory. The attribute byte contains the following information:

- bits 3-0: foreground colour
- bits 7-4: background colour

There is no alternate character set bit in the attribute byte, only VIA CA2 is used as usual in the PET. 
After reading the character bit data, it is streamed out using the foreground colour (for 1-bits) and 
background colour (for the 0-bits) from the attribute byte.

4. multicolour mode (partly VIC-II, partly VDC)

This mode is an extension to the C64's multicolour text mode, utilizing the additional bits in the attribute memory compared to the VIC-II's 4-bit video memory.
For this mode, extended bit r32.2 and attribute bit r32.0 must be set.

Character data and attribute data are being fetched. The attribute byte contains the following bits:

- bit 7: alternate character set
- bit 6: reverse video attribute bit (mc=0)
- bit 5: multicolour bit (mc)
- bit 4: blink attribute bit (mc=0)
- bit 3-0: foreground colour

Note the different meaning of bit 5 - it is used to disable multicolour for that character, or enable it.
With disabled multicolour the character is displayed as in attribute colour text mode, except there is no underline bit. 
With enabled multicolour bit, the character bits are fetched (alternate character set as in attribute colour text mode).
When streaming, two bits are lumped together and evaluated to give these colours:

- 00: background colour register r26
- 01: background colour 1 register r33 (bits 3-0)
- 10: background colour 2 register r33 (bits 7-4)
- 11: foreground colour from attribute byte

### High Resolution Modes

For all the hires modes, the hires bit in r32.1 must be set.

1. single colour hires mode

In this mode the bitmap is displayed in the two colours from r26.

To use this mode, extended mode bit r32.2 and attribute enable bit r32.0 must be zero.

2. attribute colour hires mode (VDC)

This mode works like the attribute colour text mode, only that not character data is read and displayed,
but pixel data. The background colour is taken from r26. The foreground colour is taken from the attribute byte.

Note that the attribute byte is read for a full character cell with 8 pixels width and height as defined with r9.
All bitmap pixels in that cell share the same colour information.

To use this mode, extended mode bit r32.2 is zero, and attribute enable bit r32.0 must be set.

3. full colour hires mode

Similar to the full colour text mode, the attribute byte provides both foreground and background colours
for all bitmap pixels in the attribute colour cell.

To use this mode, extended mode bit r32.2 is set, and attribute enable bit r32.0 must be clear.

4. multicolour hires mode

In this mode, bitmap data and attribute bytes are loaded from memory. 
The attribute byte contains the following information:

- bits 3-0: foreground colour
- bits 7-4: background colour

From the bit map data, every two bits of the pixel data are lumped together and used to determine the colour:

- 00: background colour from attribute byte
- 01: background colour 1 register r33 (bits 3-0)
- 10: background colour 2 register r33 (bits 7-4)
- 11: foreground colour from attribute byte
 
To use this mode, extended mode bit r32.2 is set, and attribute enable bit r32.0 must be set as well.


## Control Ports

There are system control ports in the FPGA that affect video operation as well, and relate to the integration of the
Video output into the system architecture. See the [FPGA README](README.md#system-control-ports) for the full description
of all control ports.

Note: earlier versions used $e800 as video control register, and bits 4-6 of $e802 for the video window. 
These functions have moved to $e807 and $e805 respectively. $e800 is now the register bank select register,
and $e802 only selects the low 32k bank.

#### $e807 (59399) Video Control

- Bit 0: HDMI mode 1= HDMI output on shared VGA/HDMI output lines, 0= VGA output (default)
- Bit 1: set to 1 to force 80 column mode; 0= set 80 col mode from VICCY registers
- Bit 2: 0= screen character memory in bank 0, 1= character memory only in video bank (see memory map)
- Bit 3: 0= map char/colour RAM in $8xxx, 1= map only character memory
- Bit 4: unused, must be 0
- Bit 6-5: video window size
   - 00 = 1k
   - 01 = 2k
   - 10 = 4k
   - 11 = 8k (2nd 4k write only)
- Bit 7: 0= video enabled; 1= video disabled

##### Screen mirror in bank 0

The CRTC reads its video data from the video bank in VRAM.
This is not mapped to bank 0 in the CPU address space, as it is "slow" memory, because
the available memory bandwidth is shared with the video access.

To allow the PET code to directly write to $8xxx for character video memory, Bit 2 maps
the $8xxx window in CPU bank 0 to the VRAM video bank.

Note that with the register $e805, the position of the video window in the video bank
can be changed (while it stays at $8xxx in the CPU memory bank 0). This allows 
for easy switching between multiple screens beyond the 4k limit of the PET video memory
window at $8xxx.

#### $e805 (59397) Video Window

In char/colour map mode (video control bit 3 = 0):

- Bit 0-2: map the 2k video window at $8000 and the 2k colour RAM window at $8800 as described below
- Bit 3-7: unused, must be 0

The three bits allow for eight configurations. These determine where in 
the video bank ($08xxxx) the video window at $008xxx is mapped:

  - $80xx
  - $88xx
  - $90xx
  - $98xx
  - $a0xx
  - $a8xx
  - $b0xx
  - $b8xx

Note that the colour RAM window at $8800-$8fff maps correspondingly to start at
  - $c0xx
  - $c8xx
  - ...
  - $f8xx

In char only (8296) mode (video control bit 3 = 1), the colour window is switched off, 
the full 4k video window is mapped to character memory, and only bits 1 and 2 are valid.

### Video memory mapping

The video memory is defined as follows:

#### Character mode

In character mode (see control port below) two memory areas are used:

1. Character memory (r12/r13) and
2. Character pixel data (usually "character ROM") (r28)
3. Character attribute data (r20/r21)

Character memory is mapped to bank 0 at boot, but can be unmapped and only be available in bank 8 (VRAM) using the control port
The address of the character memory in the video bank can be set with registers r12/r13.

The character attribute data address in the video bank can be set with registers r20/r21.

Note that for "usual" operation, it makes most sense to map the character and attribute data to places
in the video bank that can be mapped to the video windows at $8xxx in bank 0 with the control register described
above.

Typically the display is either 80 or 40 columns with 25 lines. 
Using other values for character cell height, character cell count, or characters displayed per line, this
area can be modified in certain ranges. 
As long as the ranges fit into the given 640x480 pixels of the VGA canvas, they will be displayed.
Anything outside the defined ranges will be displayed in border colour.

The character set is 8k in size: two character sets of 4k each, switchable with the 
VIA I/O pin given to the CRTC as in the PET. 
Note that each character occupies 16 bytes (not 8 as in the typical
Commodore character set), so the 9th (or more) rasterlines for a character may be used.
Character set data can be mapped to the full video bank in steps of 8k via register R28.

#### Hires mode

Hires mode is available in 40 as well as 80 "column" mode, i.e. mainly either in 320x200 or 640x200 pixels.
Using other values for character cell height, character cell count, or characters displayed per line, this
area can be modified. See comments on ranges above.

1. Bitmap data memory (r12/r13) and
2. Character attribute data (r20/r21)

#### Character generator memory

The following diagram describes the way that the char generator memory is addressed.
The Character generator memory is the memory that holds the pixel data for each character.
Each character has 16 consecutive bytes, so that the maximum of 9 pixel rows per
character can be handled. As a character has 16 bytes, a character set of 256 characters
has a character generator of 4k.

The Character set start address register allows to select 8 blocks of 8k for the character generator memory,
located at the Video Bank 8.
In each 8k, there are two sets of character generators, of 4k each. The one to use is selected by the
VIA CA2 output pin as on the PET.


       Video    +----+ $090000
                |    |	      r28.7/6/5 -> 111, VIA CA2=1 
                +----+ $08f000
                |    |	      r28.7/6/5 -> 111, VIA CA2=0 
                +----+ $08e000	 
                |    |	      r28.7/6/5 -> 110, VIA CA2=1 
                +----+ $08d000
                |    |	      r28.7/6/5 -> 110, VIA CA2=0
                +----+ $08c000
                |    |	      r28.7/6/5 -> 101, VIA CA2=1
                +----+ $08b000
                |    |	      r28.7/6/5 -> 101, VIA CA2=0
                +----+ $08a000
                |    |	      r28.7/6/5 -> 100, VIA CA2=1
                +----+ $089000
                |    |	      r28.7/6/5 -> 100, VIA CA2=0
                +----+ $088000	 
                |    |	      r28.7/6/5 -> 011, VIA CA2=1 
                +----+ $087000	 
                |    |	      r28.7/6/5 -> 011, VIA CA2=0 
                +----+ $086000	 
                |    |	      r28.7/6/5 -> 010, VIA CA2=1 
                +----+ $085000	 
                |    |	      r28.7/6/5 -> 010, VIA CA2=0
                +----+ $084000	 
                |    |	      r28.7/6/5 -> 001, VIA CA2=1
                +----+ $083000	 
                |    |	      r28.7/6/5 -> 001, VIA CA2=0
                +----+ $082000	 
                |    |	      r28.7/6/5 -> 000, VIA CA2=1
                +----+ $081000	 
                |    |	      r28.7/6/5 -> 000, VIA CA2=0
                +----+ $080000
        
The boot code loads the character sets to block 0 ($080000), and a copy to block 1 ($082000) for the
HAL PCG-6500 emulation (below).

#### HAL PCG-6500

The PCG-6500 (HAL Laboratory) was a programmable character generator for the PET 2001: it replaces screen
codes $40-$7F of the lower/upper case set (VIA CA2 = 1) with 64 characters in RAM, loaded through the user port.
`HalPcg.vhd` emulates it. It is switched on with bit 1 of $e801 in register bank $fc (README.md,
"Hardware extensions"). While it is on:

- The FPGA watches the CPU writes to the VIA at $e840 (the real chip on the PET board): port A output
  register ($e841, $e84f) and data direction register ($e843). The pin levels are ORA where DDRA is 1, and
  high where it is 0 (inputs; the card has TTL inputs). Reads and the other registers are ignored.
  On the Ultra-CPU 3.0A and 3.1A (`USERPORT_VIA=1`), port A comes instead from the shadow copy of the VIA
  that also makes the PET beeper sound (see DAC.md, "PET beeper"); its pins are sampled with the main
  clock (`EXT_PA` in HalPcg.vhd).
- User port protocol (from the card's manual and schematic, see docs/hal.png and docs/pcg6500.pdf):

  | PA7 | PA6 | PA5 | function |
  |---|---|---|---|
  | 1 | 1 | x | PA0-3 -> data bits 4-7 |
  | 1 | 0 | x | PA0-3 -> data bits 0-3 |
  | 0 | 1 | x | PA0-3 -> address bits 5-8 |
  | x | x | 0 -> 1 | write: address bits 0-3 from PA0-3, bit 4 from PA4 |

  The latches (74LS75 on the card) keep their value until they are selected again. Address = 8 * (code - $40)
  + line, code $40-$7F, line 0-7. Bit 7 is the leftmost pixel.
- Each byte is written into the copy in block 1, at $083000 + code * 16 + line, and inverted at code + $80
  (the Ultra-PET character set has the reverse characters as their own characters; the PET inverts the ROM
  output). These are two video RAM writes, through the write path of the drawing engine (`vx_p` in Top.vhd),
  with the lowest priority before the CPU, and not between a read and write back of the drawing engine.
- The video controller takes the character data from block 1 instead of the block in r28 bits 7-5
  (`HAL_BLOCK` / `hal_on` in VideoColorVGA.vhd).

The block is set with `HAL_BASE` in Top.vhd. It may move in future versions, together with the boot code; a
program that uses the card only through the user port does not notice.

Differences to the card: bytes are only taken while the emulation is on; lines 8-15 of each 16 byte character
keep the values of the copy; the card's own sound output (CB2 to a speaker) is not part of it (on the
Ultra-CPU 3.0A/3.1A, CB2 goes into the audio mixer anyway). As on the card,
switching the data direction register to inputs while PA5 is low makes a rising edge on PA5 (the pins go high),
and writes a byte. Simulation: sim/hal/run_isim.sh (both ways of getting port A).

### Sprites

The Sprites feature has been inspired by the VIC-II sprites.
Please see the extensive VIC-II documentation for a description and base understanding of the corresponding sprite registers

The sprite registers have been re-arranged a bit to allow for a more modular VHDL implementation.
Each sprite has a block of four registers (plus a separate colour register):

- 0: X coordinate sprite 0 (VIC-II)
  - note: X coordinates are 2x2 pixels in 40 column modes, except fine mode is set (r51.6)
- 1: Y coordinate sprite 0 (VIC-II)
  - note: Y coordinates are 2x2 pixels in non-double modes (r8.0/1 != "11"), except fine mode is set (r51.6)
- 2: sprite 0 extra
  - bit 1-0: bits 9-8 of sprite 0 X coordinate (80 cols/fine) / bit 0 only in 40 col modes
  - bit 5-4: bits 9-8 of sprite 0 Y coordinate (double resolution/fine) / bit 4 only if non-double modes
- 3: sprite 0 control
  - bit 0: enable
  - bit 1: X-expand
  - bit 2: Y-expand
  - bit 3: Multicolour flag
  - bit 4: sprite data priority: if set high, background overlays the sprite
  - bit 5: sprite border flag (if set, show sprite over border)
  - bit 6: if set, use 80 col (X) / double resolution (Y) coordinates, and sprite pixels that are one VGA pixel wide instead of two

The registers 0, 1, and 2 determine the position of the sprite on the screen. As the VGA canvas size allows for finer positioning,
both coordinates X and Y overflow bits from register 0 or 1 respectively to register 2.

The control bits have been combined into register 3. A sprite can be enabled, expanded in X and/or Y direction as in the VIC-II.
Also the multicolour mode can be set.

In multicolour mode, two bits of the sprite data select the colour of a pixel, which is then twice as wide. The order is the same as in the VIC-II:

- 00: transparent
- 01: sprite multicolour 0 (r46)
- 10: individual sprite colour (r64-r71 when r63=6; r72-r79 for sprites 8-15)
- 11: sprite multicolour 1 (r47)

Note that this is different from the multicolour text mode of the VIC-II, where 11 is the individual colour.
FPGA builds from before the end of December 2026 have a different order: 01 is r47, 10 is r46, and 11 is the individual sprite colour.

The sprite data priority determines, as in the VIC-II, if the sprite displays above the raster data (character or hires data).
The sprite border flag determines, if the sprite is being shown on top of the border - so, no need to "open borders" to get sprites in the border :-)

In 40 column and single Y-resolution modes, the X and Y coordinates count two pixels in their respective direction in relation to the VGA zero coordinate.
In 80 column mode the X coordinate counts single VGA pixels. This can also be achieved in 40 columns by setting the "fine resolution" bit 6 in the control register 3.
In 25 (character) row mode, the screen shows 200 raster lines on top of 400 VGA raster lines. The raster lines "in between" are either not shown (dark) or show the same line again depending on r8.0/1. Therefore the Y coordinate also only counts in increments of two VGA rasterlines. In 50 row mode (r8.0/1 = "11"), 400 real rasterlines are shown with separate data - so the sprite Y coordinate also counts single VGA raster lines. This can also be achieved in 25 row mode by setting the "fine resolution" bit 6 in the control register 3.

The mode at the time a coordinate register is written determines how it is counted. Changing the mode afterwards does not move the sprite, but the register reads back differently.

TV timing (r8.5) does not change how the coordinates are counted. FPGA builds from before the end of December 2026 always count single rasterlines for Y with TV timing, so there the sprites are at half the height, unless the "fine resolution" bit is set or r8.0/1 = "11".

The size of a sprite pixel does not depend on the 80 column or double resolution modes: it is two VGA pixels wide (one with the "fine resolution" bit set) and always two rasterlines high, each doubled by the X- and Y-expand bits.

In VGA pixels, with the first visible pixel being 0, a sprite is displayed from X - 39 on (X - 40 with the "fine resolution" bit), and the display window from r38 * 8 - 33 on. Bit 0 of X only has an effect with the "fine resolution" bit set. Vertically, a sprite is displayed from rasterline Y + 2 on, and the display window from rasterline r39 + 1 on (see r30/r31). Bit 0 of Y is ignored, the inverted bit 0 of r39 is used instead. So the sprite pixels, which are two rasterlines high, always line up with those of the display.

FPGA builds from before the end of December 2026 use bit 0 of r39 without inverting it, so there the sprites are always one rasterline too high or too low.

#### Sprite Mapping

Similar to the VIC-II, the Viccy reads pointers to sprite data before fetching the actual sprite data.
The VIC-II has a fixed screen size, so the address where the sprite pointers are read from can be easily defined as the last bytes in the screen memory.
The Viccy's geometry is much more flexible, so the pointer address needs to be defined separately. This is done with register r42.
R42 defines the page in the video bank that contains the sprite data pointers in its top bytes: 8 bytes for 8-sprite builds and 16 bytes for 16-sprite builds.

Each sprite data pointer defines address bits 6-13, so it points to a 64 byte block (of which 63 are used for sprite data). 
The uppermost two address bits 14 and 15 for the sprite data are also taken from r42, from bits 6 and 7.


## Drawing engine

The drawing engine draws lines, characters and blocks into the video RAM. It is compatible with the drawing part
of the Thomson EF9365 and EF9366 graphic display processors, that were used on the "HSG" (High Speed Graphics) board
for the PET. See the [datasheet](docs/EF9365.PDF) and the [HSG manual](docs/hsg-manual-english.pdf).

The engine only draws. To see the picture, set up a hires mode of the Viccy that displays the same memory.

Set r63 to 255 to access its registers in r64-r95. Before using it, write 255 to r63 and read it back: FPGA builds without
the engine do not accept this value.

### EF9365/EF9366 registers

These are the 16 registers of the original chip, at r64 plus the register number of the datasheet:

- r64: read: STATUS
  - bit 0: 1= no light pen sequence running
  - bit 1: vertical blanking, i.e. above or below the display window of the Viccy
  - bit 2: 1= ready for a command
  - bit 3: X/Y is outside of the drawing window
  - bit 4: interrupt: light pen sequence ended
  - bit 5: interrupt: vertical blanking started
  - bit 6: interrupt: ready for a command
  - bit 7: any of bits 4-6. Bits 4-7 are cleared by reading STATUS
- r64: write: CMD. Starts a command, see below. Ignored while bit 2 of STATUS is 0
- r65: CTRL1
  - bit 0: 1= pen down, 0= pen up, i.e. nothing is drawn
  - bit 1: 1= pen, 0= eraser
  - bit 2: high speed write; can be set, but has no effect, the engine is always as fast as possible
  - bit 3: cyclic screen: ignore the upper bits of X and Y, instead of not drawing outside of the window
  - bit 4-6: enable the interrupts of bits 4-6 in STATUS
- r66: CTRL2
  - bit 1-0: line type: 00= continuous, 01= dotted, 10= dashed, 11= dotted-dashed
  - bit 2: tilted characters
  - bit 3: characters along the vertical axis
- r67: CSIZE: character size, bit 7-4: X, bit 3-0: Y; 1-15, or 0 for 16
- r69: DELTAX: length of a line in X direction
- r71: DELTAY: length of a line in Y direction
- r72/r73: X position, high (4 bits) / low
- r74/r75: Y position, high (4 bits) / low. Y counts from the bottom of the drawing window
- r76/r77: light pen position; always 0, as there is no light pen
- r68, r70, r78, r79: reserved, read as 255

Commands:

| CMD | Function |
|-----|----------|
| $00 / $01 | select pen / eraser (CTRL1 bit 1) |
| $02 / $03 | pen down / up (CTRL1 bit 0) |
| $04 | clear screen |
| $05 | X = Y = 0 |
| $06 | X = Y = 0 and clear screen |
| $07 | clear screen, CSIZE = $11, all other registers r64-r79 = 0 |
| $08 / $09 | light pen sequence: ends at the end of the next frame, without a position |
| $0A | 5 x 8 block, in the size of CSIZE |
| $0B | 4 x 4 block, in the size of CSIZE |
| $0C | fill the screen with pen or eraser |
| $0D / $0E | X = 0 / Y = 0 |
| $0F | read the byte at X/Y into r89 |
| $10-$17 | line with DELTAX and DELTAY, see below |
| $18-$1F | same, but uses the larger one of DELTAX and DELTAY for both |
| $20-$7F | character (ASCII) |
| $80-$FF | short line: bits 6-5: DELTAX, bits 4-3: DELTAY (0-3), bits 2-0: direction |

The direction is in bits 2-0 of the line commands. Bit 1 is the sign of X, bit 2 the sign of Y (1= negative):

| Bits 2-0 | Direction | | Bits 2-0 | Direction |
|---|---|---|---|---|
| 001 | right and up | | 000 | right, ignores DELTAY |
| 011 | left and up | | 010 | up, ignores DELTAX |
| 101 | right and down | | 100 | down, ignores DELTAX |
| 111 | left and down | | 110 | left, ignores DELTAY |

X and Y are at the last dot after a line, and at the start of the next character after a character.

### Extended registers

These registers do not exist in the original chip. The commands, including $07, do not change them.
With the reset values, the engine works like an EF9365 with one bit per pixel.

- r80: base address (bits 8-15) of the drawing window in the bank. This is the top left corner
- r81: 64k bank of the video RAM
  - bit 2-0: bank
  - bit 3: upper half of the video RAM (Ultra-CPU 3.x only)
  - when any other bit is set (bits 7-4, and bit 3 on the other boards), nothing is drawn
  - note: the hires modes of the Viccy only display bank 0, i.e. $08xxxx in the CPU memory map. Only the display switch of the
    [HSG card](#hsg-card) can show the other banks 1-7
- r82: pixel size, bits 1-0: 0= 1 bit, 1= 2 bits, 2= 4 bits per pixel
- r83: pen value, bits 3-0 (1 after reset); uses as many of the lower bits as a pixel has
- r84: eraser value, bits 3-0 (0 after reset)
- r85: mode
  - bit 1-0: drawing window: 0= EF9365 (512 lines), 1= EF9366 (256 lines), 2= free size
  - bit 4: 1= XOR the pen or eraser value with the memory, instead of replacing it. Clear and fill always replace
- r86: bytes per line in memory, 0 means 256 (64 after reset)
- r87/r88: height of the drawing window for free size, low / high (2 bits)
- r89: read only: byte that was read by command $0F; 0 if X/Y is outside of the drawing window
- r90-r95: reserved, write 0

The drawing window has these sizes:

| r85 bits 1-0 | Width in bytes | 1 bit/pixel | 2 bits/pixel | 4 bits/pixel | Lines |
|---|---|---|---|---|---|
| 0: EF9365 | 64 | 512 | 256 | 128 | 512 |
| 1: EF9366 | 64 | 512 | 256 | 128 | 256 |
| 2: free size | r86 | r86 * 8 | r86 * 4 | r86 * 2 | r87/r88 |

With the EF9365 and EF9366 windows, r86 can be larger than 64, to draw into a part of a wider screen. The cyclic mode
(CTRL1 bit 3) is only available with these windows.

The leftmost pixel is in the highest bits of a byte, as in the hires modes of the Viccy. (The HSG board has it in bit 0.)

Nothing is written beyond the end of the video RAM. A window can cross a bank boundary.

The Viccy displays 1 bit per pixel in the hires modes, and 2 bits per pixel in the multicolour hires mode. There is no display mode
for 4 bits per pixel yet.

### Example

512 x 512 pixels at the start of the video bank, at 50 Hz, with memory-mapped registers (r32 bit 6):

    r32 = $52   hires, display enable, registers mapped, no PET compatibility
    r8  = $83   80 columns, double vertical resolution
    r5  = 64    64 * 8 = 512 pixels      (r1 without memory-mapped registers)
    r6  = 64    64 * 8 = 512 lines
    r9  = 7
    r12 = 0     video memory at $0000
    r13 = 0
    r38 = 17    centered
    r39 = 49
    r26 = $f0   white on black

    r63 = 255   drawing engine
    r80 = 0     same address
    r81 = 0
    r64 = $07   clear screen; wait until r64 bit 2 is 1 after each command
    r65 = $03   pen down
    r69 = 200   DELTAX
    r71 = 100   DELTAY
    r64 = $11   line to 200/100

Note that this overwrites the character set at $0000. At 60 Hz, only 480 of the 512 lines fit on the screen.

### HSG card

The "HSG" (High Speed Graphics) card for the CBM 8032 can be emulated, so that its ROM at $a000 and programs for it work. It is
enabled with bit 0 of $e801 in [register bank $fc](README.md#hardware-extensions-bank-fc). Then the page $af00-$afff in bank 0
contains the registers of the card, and not the RAM or ROM there:

- $af00-$af0f: mode register, write only, 0 after reset
  - bit 0: hardcopy mode on the card; no function here, the data byte can always be read
  - bit 1: page to draw in (512x256 only)
  - bit 2: 1= read-modify-write, i.e. XOR; same as r85 bit 4
  - bit 3: display switch, 1= graphics, 0= normal display
  - bit 4: page to display (512x256 only)
- $af10-$af1f: bit 0: light pen contact, always 0
- $af20-$af3f: read only: byte that was read by command $0F, as r89, but with the leftmost pixel in bit 0, and inverted, i.e. 0 is a set pixel
- $af70-$af7f: the registers of the EF9365/EF9366, same as r64-r79 with r63 = 255
- other addresses: read as 0

This is how the ROM of the card (324381-01, rev. 1b) uses the registers. It differs from the memory map in the manual, which has bits 3, 4 and 5
for read-modify-write, display switch and display page, and the data byte at $af30.

With the 8296 memory map, the registers are hidden while RAM is mapped to $a000 with $fff0.

Everything else is set up in the extended registers of the drawing engine, before the card is used:

- r85 selects the version of the card: 0= EF9365 (version A), 1= EF9366 (version B, two pages)
- r80/r81 define the memory for the bitmap, which is always 32k. The card has its own memory, so it is best to use a bank that is not
  used otherwise, e.g. r81 = 1, i.e. $090000-$097fff in the CPU memory map. The second page of version B starts 16k behind the first one
- r26 has the two colours of the display

With the display switch, the Viccy shows this bitmap from the next frame on, centered on the screen. All other registers of the
Viccy still have the values for the normal display, can be read and changed as usual, and are used again when the display is switched
back. Only r26, r34 (border colour), the palette, the sprites, and the video mode (50/60 Hz, TV) are still in effect.

At 60 Hz there are only 480 lines, so about 16 of the 512 lines are not visible at the top and at the bottom (or 8 of 256).

The boot ROM does all this when the option "HSG CARD" is set.

### Speed and memory use

A pixel needs two memory accesses (read and write), a byte of a clear screen command one. If the memory is not used
otherwise, a line of 256 pixels takes 38 us, and clearing 512 x 512 pixels 2.4 ms.

The engine uses the video RAM when it is not needed by the display, another bus master, or the DAC. The CPU has a lower priority,
but only waits when it accesses the video RAM itself. Then it gets the next free access after the current pixel. Programs in the
fast RAM do not become slower.

When the engine changes a pixel, the CPU cannot access the video RAM between the read and the write. So the CPU can
write to the same byte at any time. A write of another bus master (Ultra-CPU 3.1) in between would get lost, though.

### Design

This describes the VHDL implementation. The engine is in `vhdl/EF936x.vhd`, its character ROM in `vhdl/EF936xFont.vhd`. It is
instantiated in `vhdl/Top.vhd`, next to the DAC, and not in the Viccy. The Viccy only decodes the register window
(r63 = 255), and passes on the interrupt. With the generic `HAS_GDP` set to '0' in a shell, the engine is left out.

     CPU (phi2)                              qclk
    +-----------+   +-----------+   +-----------+   +-----------+   +-----------+
    | register  |-->| registers |-->| command   |-->| address   |-->| memory    |<--> video RAM
    | access    |   | and status|   | execution |   | pipeline  |   | access    |     arbiter in Top.vhd
    +-----------+   +-----------+   +-----------+   +-----------+   +-----------+
       cpu_p        ext_p, status_p     gen_p           pipe_p          mem_p
                                      ^
                                      character ROM

#### Registers and clocks

The CPU accesses the registers with phi2, but the engine changes some of them too (e.g. X and Y). So all registers are in the
clock domain of the main clock qclk (54 MHz). A CPU write is first stored with phi2, together with a flag that changes with
each write. The engine takes the value over in the middle of the following RAM slot, 37 ns later. That is before the next
CPU access can end, even at full speed.

STATUS only changes in the middle of a RAM slot, so it is stable when the CPU reads it. After a write to CMD, already the next
CPU cycle sees the engine as busy. Reading STATUS clears only those interrupt flags that the CPU has actually seen.
An interrupt that occurs during the read is kept for the next one.

The register number has five bits. With the upper bit 0, it selects the 16 registers of the original chip, with 1 the extended
registers. The engine does not depend on r63 or on the register mapping of the Viccy. For the HSG card, a
second address decoder selects the first 16 registers at the address of the card ($af70).

#### Command execution

A state machine executes the command and produces a sequence of dots, each with X, Y, and pen or eraser. Dots that are
not set (pen up, gaps in dashed lines, empty pixels of a character) are not passed on, and do not need any memory access.

- **Lines** use the Bresenham algorithm, as the original. The error value starts with half of the longer projection, which gives
  the same dots as the example in the datasheet. All variants of the line commands are first converted to a pair of
  projections. The pattern of dashed lines starts again with each line.
- **Characters** come from a ROM with 5 x 8 pixels per character, in one block RAM. It contains the two blocks ($0A and $0B)
  as well. The character is drawn column by column, from the bottom to the top. Each pixel is repeated as set in
  CSIZE. Tilting adds the vertical position in the character to the horizontal one. For characters along the vertical axis, both are
  exchanged. X and Y only change at the end of the character.
- **Clear and fill** go through all bytes of the drawing window, and write whole bytes. X and Y are not used for that.

#### Address calculation

Y counts from the bottom, but the memory starts at the top of the picture. So the address of a dot is

    base + (height - 1 - Y) * bytes per line + X * bits per pixel / 8

This is calculated in four pipeline steps:

1. byte in the line from X and the pixel size; remove the upper bits of X and Y in cyclic mode
2. check for the drawing window and a valid bank; line from the top
3. line * bytes per line, with a multiplier (DSP block) of the FPGA
4. add bank, base address, and the byte in the line

Dots outside of the drawing window, or beyond the end of the video RAM, are dropped here. So clipping does not need any memory
access, and the end positions of lines and characters do not depend on it.

#### Memory access

A dot is a read-modify-write of one byte, in two RAM slots of 74 ns. The next address is calculated in the meantime, so the
slots of consecutive dots can follow each other without a gap.

    RAM slot    |      read       |      write      |   read, next dot
    address     |     dot n       |      dot n      |    dot n + 1
    data        |            byte |>modify> new byte|

The byte is taken at the end of the read slot. The pixel is replaced, or XORed, in the first quarter of the write slot, before the
write pulse starts in the middle of the slot.

The arbiter in `Top.vhd` assigns each RAM slot at the end of the previous one, in this order:

1. boot loader (only after reset)
2. video, including sprites
3. another bus master (Ultra-CPU 3.1)
4. DAC
5. drawing engine
6. CPU

The engine has to come before the CPU: a slot is assigned when the CPU has not put out its new address yet. At full speed the CPU
therefore requests every slot, and the engine would never get one. A CPU cycle that does not use the video RAM just goes on
during a slot of the engine. If it does need the video RAM, it waits, and then has priority over the engine for the next slot.
The only exception is when the engine has read a byte: writing it back comes before the CPU.
Otherwise the CPU could change the byte in between, and the engine would overwrite this with the old value.

The slots of the engine use the same address and data registers as those of another bus master, so that they do not add delay to
the critical paths at the RAM pins. See [TIMING.md](TIMING.md) for details.

#### HSG card emulation

`MapperPET.vhd` switches off the RAM for the page $afxx, as for the I/O page $e8xx, and `Top.vhd` contains the mode register, the second
register select for the engine, and the read data. The page to draw in just inverts bit 14 of the base address.

For the display switch, `VideoColorVGA.vhd` has fixed values for the geometry, the video mode and the bitmap address. They replace
the ones from the registers (signals `e_*`) behind the register file. The switch takes place at the start of a frame (`ext_on`), so there
is never a mix of both. `Top.vhd` adds the bank from r81 to the address of the bitmap fetches; sprites are still read from bank 0.

#### Differences to the original chip

- No video timing, and no light pen: a light pen sequence ends without a position.
- Faster: up to 6.7 million dots per second, instead of 1.5 million. Clear screen does not wait for the start of a frame.
- CTRL1 bit 2 (high speed write) has no effect. In the original it switches the display off while drawing.
- Command $0F reads the byte into r89. In the original it only signals to external hardware that the memory is free.
- A command that is written while another one is executed is ignored. The datasheet does not allow this.

#### Tests

`sim/ef936x` has a test of the engine against a reference model, and one of the whole design. See the
[README](sim/ef936x/README.md) there.

## Colour Palette

The palette registers r64-r95 (with r63=0) contain a colour as `RRRGGGBB`, i.e. three bits for red (bits 7-5) and green (bits 4-2), and two for blue (bits 1-0).

Current hardware only has six bits for the video output, both for VGA and HDMI. There, only the bits `RRxGGxBB` are used, which gives four levels per colour, and 64 different colours. Bits 5 and 2 are stored, and can be read back, but have no effect. For future hardware, set them as if all eight bits are used.

Note that in FPGA builds from before the end of December 2026, reading a palette register at full CPU speed returns the value of the previous palette read. A program that needs to run on these can simply read each register twice.

The default colour palette is the same as the C128 VDC's.

- 0: black
- 1: dark grey
- 2: dark blue
- 3: light blue
- 4: dark green
- 5: light green
- 6: dark cyan
- 7: light cyan
- 8: dark red
- 9: light red
- A: dark purple
- B: light purple
- C: brown
- D: yellow
- E: light grey
- F: white
