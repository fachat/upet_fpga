
# FPGA code for the MicroPET 3.x, Ultra-CPU 2.x, and Ulti-PET 1.x

This is part of a larger project with multiple boards, with [upet_family](https://github.com/fachat/upet_family) as parent repository.

The three boards from the title use a Spartan 6 FPGA, that is programmed with the 
VHDL code from this repository.

All three boards use the same basic architecture based on the [Ultra-CPU](https://github.com/fachat/csa_ultracpu), which
contains the CPU, RAM, FPGA, video output, etc, and uses I/O via the CS/A bus.
The [Micro-PET](https://github.com/fachat/cbm_micropet) uses this and integrates the standard PET I/O onto a single PCB.
The [Ulti-PET](https://github.com/fachat/cbm_ultipet) further integrates additional CS/A boards, and adds more functionality 
on top. See the linked pages for more information.

In these boards the FPGA sits between the 65816 CPU and the Video (Media) RAM. In addition to 
the video RAM access it provides the timing and memory mapping and controls select signals
for RAM directly connected to the CPU, a CS/A bus, and/or specific select signals
for PET I/O chips. Also, it provides a DMA engine for DAC audio output, and an
SPI interface for various other devices. On the Ultra-CPU 3.0A and 3.1A it also has an 
I2C interface for four I2C busses (keyboard, UEXT, CS/A bus and HDMI).

![Micro-PET architecture](images/upet-system-architecture.png)

The FPGA uses the video RAM
to create a VGA video output with 720x576 resolution at 50 Hz (or 720x480 at 60 Hz). When the CPU 
tries to access this memory, it is halted by stretching Phi2 until there is no 
access needed for video output or DAC DMA.

## Overview

The programmable logic implements a number of features that are addressable in the I/O area 
at $e8xx. In addition, there are standard locations for I/O that is provided by the
Ulti-PET board, or available as add-on-cards to the Ultra-CPU's CS/A bus.

The address ranges marked with "BUS" are routed to the CS/A bus connector and activated
by using the /IOSEL bus line. Either the boards on the CS/A bus or the Ulti-PET board
then decode the addresses further. The two PIAs and the VIA get their own select lines from
the FPGA in the Micro-PET though.

This is an overview on the address ranges and FPGA register set:

- $e800-$e807: System control ports (built-in, see below)
- $e808-$e80a: [SPI interface](SPI.md), built-in to the FPGA
- $e80b: High 32k bank (system control port, built-in, see below)
- $e80c-$e80f: BUS: [I2C interface](I2C.md); built-in to the FPGA on the Ultra-CPU 3.0A and 3.1A, with a switch for four I2C busses
- $e810-$e813: BUS: PET PIA 1 (directly in the Micro-PET)
- $e818-$e81f: BUS: UART 1 for RS232
- $e820-$e823: BUS: PET PIA 2 (directly in the Micro-PET)
- $e828-$e82f: BUS: UART 2 for TTL serial / UEXT serial
- $e830-$e83f: [DAC audio interface](DAC.md), built-in to the FPGA
- $e840-$e84f: BUS: PET VIA  (directly in the Micro-PET)
- $e850-$e85f: BUS: VIA for (Fast) IEC and 5V SPI
- $e860-$e87f: BUS: DUAL SID Board SID 1 
- $e880-$e8df: [Video interface](VIDEO.md) or [below](#crtc-emulation) (built-in to the FPGA; 96 bytes when memory-mapped)
- $e8e0-$e8ff: BUS: DUAL SID Board SID 2


The assumed default boards used are 
- [PETIO](http://www.6502.org/users/andre/csa/petio/index.html): provides all the PET I/O with the two PIAs and the VIA
- [DUALSID](http://www.6502.org/users/andre/csa/dualsid/index.html): provides up to two SID sound devices
- [IEC/UART](http://www.6502.org/users/andre/csa/iecuart/index.html): provides the second VIA for 5V SPI, and (fast) serial IEC bus

In addition, if enabled, the PET 8296 control port is available:

- $fff0 (65520)  [8296 memory control (8296 memory map only)](#8296-control-port)

## System Control Ports

This is an overview on the register set:

- $e800 (59392)  [Register bank select](#e800-59392-register-bank-select)
- $e801 (59393)  [Memory map control](#e801-59393-memory-map-control)
- $e802 (59394)  [Low32k bank](#e802-59394-low32k-bank)
- $e803 (59395)  [Speed control](#e803-59395-speed-control)
- $e804 (59396)  [bus window](#e804-59396-bus-window)
- $e805 (59397)  [video window map](#e805-59397-video-window)
- $e806 (59398)  [page 9 map](#e806-59398-page9-map)
- $e807 (59399)  [Video control](#e807-59399-video-control)
- $e80b (59403)  [High32k bank](#e80b-59403-high32k-bank)

### $e800 (59392) Register Bank Select

Select the register bank used at addresses $e801-$e80f. 
Functionality aims to implement the [Standard for CBM/PET Memory-Mapped Extensions](https://github.com/DLehenbauer/cbm-pet-extensions/blob/main/docs/core-standard.md) 
started by Daniel Lehenbauer.

Currently only these banks are supported:

- $ff - legacy Micro-/Ulti-PET page, with registers as described here.
- $00 - hardware detection, as per extension standard, see [below](#hardware-detection)
- $fe, $fd - readable system identification, as per extension standard, see [below](#hardware-detection)
- $fc - hardware extensions, see [below](#hardware-extensions-bank-fc). Only in FPGA builds with the drawing engine (`HAS_GDP`)
- $fb - memory window for other bus masters, only on the Ultra-CPU 3.1A.
  See [below](#other-bus-masters-on-the-csa-bus-ultra-cpu-31a)
- $fa - audio mixer: volume of the sound sources, see [DAC.md](DAC.md#mixer-register-bank-fa)
- $e8 - open bus, selected after reset

#### Hardware extensions (bank $fc)

- $e801: enable additional hardware in the address space
  - bit 0: HSG card: 1= $af00-$afff in bank 0 are the registers of the HSG card, see
    [VIDEO.md](VIDEO.md#hsg-card). Any write to $e801 also resets the mode register of the card
  - bit 1: HAL PCG-6500: 1= emulation of the programmable character generator on, see
    [VIDEO.md](VIDEO.md#hal-pcg-6500)
  - bit 2-7: unused, write 0
- $e802-$e80f: unused, read as 0

All bits are 0 after reset. They stay as they are when another register bank is selected.

To detect it, write $fc to $e800 and read it back: other builds keep the previous register bank.

#### Hardware detection

This is the discovery and identification scheme of the standard:

- Bank $e8: open bus. Reads from $e800-$e80f return $e8, writes to $e801-$e80f are ignored. 
  Selected on power-on reset, so the extensions are invisible until software selects another bank.
  Note: software (incl. the boot code) then has to select bank $ff before using the registers below.
- Bank $00: discovery and identification, see below.
- Bank $ff (and downwards): private Micro-/Ulti-PET registers.

Detection: select bank $e8 and check that $e801 reads $e8; then select bank $00 and check that $e801 reads $e2.

Bank $00 registers:

| Address | Name | Contents |
|---|---|---|
| $e801 | FORMAT | always $e2 |
| $e802 | HWID_L | hardware ID low byte: board family and FPGA generation (see below) |
| $e803 | HWID_H | hardware ID high byte: fixed $af |
| $e804 | HW_MAJOR | board version, major/minor as high/low nibble, e.g. $14 for 1.4, $31 for 3.1 |
| $e805 | HW_MINOR | feature version (see below) |
| $e806-$e80e | CAP | capability bits for standard banks (none defined yet) |
| $e80f | STR_BANK | first private bank with a printable ID string: $fe |

HWID_L high nibble (board family):

- $0x: Micro-PET
- $1x: Ultra-CPU
- $2x: Ulti-PET
- $3x: the xupet emulator (not used by an FPGA build)

HWID_L low nibble (hardware generation):

- 0: CPLD (for completeness only - the CPLD is too small to implement this scheme)
- 1: Spartan6 XC6SLX9, like most boards
- 2: Spartan6 XC6SLX25, like the Ultra-CPU 3

HW_MINOR (feature version):

- $00: no HSG
- $01: has HSG, i.e. the drawing engine and the HSG card (register bank $fc). This follows the generic `HAS_GDP` of the build

A board that is modified such that it needs a different FPGA build gets a new minor board
version (low nibble of HW_MAJOR). The revision letter is therefore not in the registers, only in the readable string.

| Project | HWID | HW_MAJOR | HW_MINOR | Readable string (without build date) |
|---|---|---|---|---|
| micropet30b | $af01 | $30 | $01 | MICROPET 3.0B |
| micropet30bp | $af01 | $30 | $01 | MICROPET 3.0BP (P = PLL, for boards with a 70 MHz oscillator) |
| micropet31a | $af01 | $31 | $01 | MICROPET 3.1A |
| ultracpu14a | $af11 | $14 | $01 | ULTRACPU 1.4A |
| ultracpu20a | $af11 | $20 | $01 | ULTRACPU 2.0A |
| ultracpu21a | $af11 | $21 | $01 | ULTRACPU 2.1A |
| ultracpu30a | $af12 | $30 | $01 | ULTRACPU 3.0A |
| ultracpu31a | $af12 | $31 | $01 | ULTRACPU 3.1A |
| ultipet12a | $af21 | $12 | $01 | ULTIPET 1.2A |
| ultipet13a | $af21 | $13 | $01 | ULTIPET 1.3A |
| ultipet13ahdmi | $af21 | $13 | $01 | ULTIPET 1.3AH (H = HDMI build) |

Banks $fe and $fd: readable string, e.g. `ULTRACPU 3.1A 20261231-1150`, with the date and (local) time of the build.
The string has up to 28 characters, and ends with a $00 byte if it is shorter.
It only uses characters that are the same in ASCII and PETSCII.

| Address | Contents |
|---|---|
| $e801-$e80e | 14 characters of the string |
| $e80f | bank with the next part of the string ($fd in bank $fe), or $00 (in bank $fd) |

The values are generics of the top level (shell) entity. They are set for each board as `boardGenerics` in
the .tcl script, and as "Generics, Parameters" (synthesis properties) in the .xise file. When changing them, change both.
The .tcl script adds the build date and time. A build from the Project Navigator has no build date in the string.


### $e801 (59393) Memory Map Control

- Bit 0: 0= allow cross-bank access in emulation mode, 1= lock CPU into bank 0 in emulation mode
- Bit 1: unused on current boards, must be 0 (only older, no longer supported boards used it to swap FRAM and VRAM during boot)
- Bit 2: unused, must be 0
- Bit 3: 0= 8296 mode is disabled / locked ($fff0 disabled); 1= 8296 control port $fff0 enabled
- Bit 4: 0= $009xxx is writable, 1= write protected
- Bit 5: 0= $00Axxx is writable, 1= write protected
- Bit 6: 0= $00Bxxx is writable, 1= write protected
- Bit 7: 0= $00C000-$00FFFF is writable, 1=write protected (except I/O window at $e8xx)

### $e802 (59394) Low32k Bank Control

- Bit 0-7: number of the 32k page mapped into the lowest 32k of bank 0:
  - $00-$0f: one of the 16 32k pages of the 512k Fast RAM ($000000-$07ffff)
  - $10-$1f: one of the 16 32k pages of the 512k Video RAM ($080000-$0fffff)
  - $20-$3f: the CS/A bus memory (via memsel)
  - $40-$4f: Ultra-CPU 3.0A: one of the 16 32k pages of the extended Fast RAM ($200000-$27ffff)
  - $50-$5f: Ultra-CPU 3.0A: one of the 16 32k pages of the extended Video RAM ($280000-$2fffff)
  - $40-$ff: nothing mapped (other boards: all of them; 3.0A: $60-$ff)

The value is the CPU address bits 22-15 of the page: page $41 is $208000-$20ffff.

This allows re-mapping the lower 32k of bank 0, i.e. including stack and zeropage/direct page
areas between multiple locations in fast or video RAM, or even bus memory.
The register can be read back. Older versions only used bits 0-3 (Fast RAM only), and read
back bits 4-7 as 0.

Note: the bus mapping is prepared, but not yet enabled (`low32k_memsel` in MapperPET.vhd).
For the bus, bits 0-4 select the 32k page in the 1MB bus address space (bit 4 as A19).

### $e80b (59403) High32k Bank

- Bit 0-7: number of the 32k page mapped into the upper 32k of bank 0, with the same values
  as $e802 ($00-$0f Fast RAM, $10-$1f Video RAM, $40-$5f extended RAM on the Ultra-CPU 3.0A;
  $20-$3f, the CS/A bus, is not enabled, like for $e802). Reset value: $01, i.e. the normal
  RAM at $008000-$00ffff.

The mapping covers $8000-$ffff of bank 0, except where something else takes the access:
the I/O page $e8xx, the screen window at $8000, the page 9 map, the bus windows, and write
protection ($e801), which still applies by address. In 8296 mode ($fff0 bit 7) the register
has no effect. Mapping another page also replaces the ROM images and the CPU vectors, so
code that changes $e80b must run in the low 32k, with interrupts disabled until the
original page ($01) is mapped back.

The register can be read back, and is only available in register bank $ff. Before this
register existed, the upper 32k mapping was fixed at $01; $e80b was an unused SPI address.

### $e803 (59395) Speed Control

- Bit 0/1: speed mode
  - 00 = 1 MHz
  - 01 = 2 MHz
  - 10 = 4 MHz
  - 11 = 13.5 MHz (full speed, with the 54 MHz main clock) with wait states for video access to VRAM
- Bit 2-6: unused, must be 0
- Bit 7: when set, do hide bogus CPU cycles (VPA=VDA=0) inside phi1 if not on full speed

### $e804 (59396) Bus window

The board uses all CPU banks between and including 0 and F, i.e. 1 MByte of RAM.
The 1 MB CS/A bus is actually mapped into the CPU address space as banks $10-$1F, so
all the memory is accessible. The Ultra-CPU 3.0A has another 1 MB of RAM in banks $20-$2F,
see the [memory map](#extended-ram-ultra-cpu-30a).

To allow to use some boards that have space in bank 0 on the CS/A bus that should be used
in bank 0 of the CPU, two windows of the CS/A bus can be mapped into bank 0 of the CPU:

- Bit 0: map $9xxx of the CS/A bus into $9xxx of CPU bank 0
- Bit 1: map $Cxxx of the CS/A bus into $Cxxx of CPU bank 0
- Bit 2: if bit 0=1, when set, maps $9xxx to CS/A I/O instead of memory
- Bit 3: n/a (if bit 1=1, when set, maps $cxxx to CS/A I/O instead of memory)
- Bit 4-7: unused, must be 0

Note that when using I/O instead of memory (i.e. /IOSEL instead of /MEMSEL on the expansion bus),
the window at $x8xx is reserved and will have the on-board I/O mapped to it.
That includes the PIAs, VIAs, UARTs, I2C, and SIDs.

### $e805 (59397) Video window

#### Char/Colour map mode (video control b3=0)

The video window applies to the non-8296 mode as follows:

- Bit 0-2: address of character video memory block the $80xx-$87ff window points to; possible addresses in VRAM bank 0 (CPU bank 8) are:
  - $80xx 
  - $88xx
  - $90xx
  - $98xx
  - $a0xx
  - $a8xx
  - $b0xx
  - $b8xx
- Bit 3-7: unused, must be 0

The start of the colour window in video RAM is moved according to the bits 0-2 of the video window register.
So, the colour RAM window at $8800-$8fff maps correspondingly to start at 
  - $c0xx
  - $c8xx
  - ...
  - $f8xx

#### Char only (8296) mode (video control b3=1)

In this mode, the colour window is switched off, and normal video memory is mapped instead (i.e. the full 4k of video window
is mapped into the character memory. 

Bits 0-2 still select the start of the window in 2k steps: $8000-$87ff shows the
selected 2k block, $8800-$8fff the next one (wrapping around from $b800 to $8000).

### $e806 (59398) Page 9 Map

Bit 7: enable mapping of page 9 ($9xxx) into the media RAM
Bit 0-6: A12-A18 for memory that is mapped from the low Megabyte of memory into the
window at $9xxx.

(TODO: define which has precedence)

### $e807 (59399) Video Control

- Bit 0: HDMI mode 1= HDMI output on shared VGA/HDMI output lines, 0= VGA output (default)
- Bit 1: set to 1 to force 80 column mode; 0= set 80 col mode from VICCY registers
- Bit 2: 0= screen character memory in bank 0, 1= character memory only in video bank (see memory map)
- Bit 3: 0= map char/colour RAM in $8xxx, 1= map only character memory
- Bit 4: only on the Ultra-CPU 3.0A and 3.1A
   - read: HDMI hot plug detect, 1= monitor connected (always 0 on other boards)
   - write: 1= reset the [I2C switch](I2C.md#i2c-switch-ultra-cpu-30a), 0= no effect. The reset ends by itself after about 1.2 us.
   - Note: when changing other bits with read-modify-write, clear bit 4 before writing the value back. Otherwise the I2C switch is reset when a monitor is connected.
- Bit 6-5: video window size
   - 00 = 1k
   - 01 = 2k
   - 10 = 4k
   - 11 = 8k (2nd 4k write only)
- Bit 7: 0= video enabled; 1= video disabled

#### Screen mirror in bank 0 (bit 2)

The CRTC reads its video data from the video bank in VRAM.
This is not mapped to bank 0 in the CPU address space, as it is "slow" memory, because
the available memory bandwidth is shared with the video access.

To allow the PET code to directly write to $8xxx for character video memory, Bit 2 maps
the $8xxx window in CPU bank 0 to the VRAM video bank.

Note that with the register $e805, the position of the video window in the video bank
can be changed (while it stays at $8xxx in the CPU memory bank 0). This allows 
for easy switching between multiple screens beyond the 4k limit of the PET video memory
window at $8xxx.

#### Colour RAM mapping (bit 3)

In normal mode (bit 3 = 0), the memory window at $8xxx is split into 2k of character memory
and 2k of colour memory. 
This conflicts with the 8296 video RAM mapping, as that machine has a full 4k of 
read/write character memory at $8xxx.
Set bit 3 to 1, to disable the colour memory map in $8800-$8fff.

Note, that the 8296 has another 4k of write only (!) video memory at $9xxx.
In this area, reads come from an option ROM (when used), while writes go to the
video memory. 

#### Video window size (bit 5/6)

These two bits define the size of the video mapping window. Options are

- 1k: for 40 column video without colour, the rest (3k) of the window are write-protected
- 2k: for 80 column video without colour, the rest (2k) of the window are write-protected
- 4k: for 40/80 column video with colour
- 8k: for 40/80 column video with colour, and enabling write-through to video RAM in $9xxx for 8296 compatibility

### 8296 control port

This write only control port at $fff0 (65520) enables the RAM mapping in the upper 32k of bank 0, as implemented
in the 8296 machine. The address of this port is $FFF0.
To enable it, bit 3 in the Memory Map Control register must be set.

- Bit 0: 0= write enable in $8000-$bfff, 1= write protected
- Bit 1: 0= write enable in $c000-$ffff, 1= write protected
- Bit 2: select one of two block to map for $8000-$bfff (starts either $010000 or $018000)
- Bit 3: select one of two block to map for $c000-$ffff (starts either $014000 or $01c000)
- Bit 4: - unused, must be 0 -
- Bit 5: 0= RAM in $8xxx, 1= screen peek-through the mapped RAM
- Bit 6: 0= RAM in $e8xx, 1= I/O peek-through the mapped RAM
- Bit 7: 0= RAM mapping disabled, 1=enabled

## Other bus masters on the CS/A bus (Ultra-CPU 3.1A)

Timing diagrams, and how it works in detail: [docs/external-bus-master.adoc](docs/external-bus-master.adoc)

A board on the CS/A bus can take over the bus by pulling /BE low. The Ultra-CPU then switches off all its
bus drivers except the clocks: PHI2, 2PHI2 and 8PHI2 always come from the Ultra-CPU and keep running.
The other bus master can access the fast RAM and the video RAM of the Ultra-CPU through a window, and the registers in the
FPGA. Both are switched on in register bank $fb, see below.

- The CPU goes on running from its own memory. An access to the bus (e.g. PIAs, VIA, disk) waits for as
  long as /BE is low. The registers in the FPGA, including I2C, can still be used.
- The bus is given away only while PHI2 is low. If /BE goes low while PHI2 is high, the running bus cycle is
  completed first.
- The bus is taken back immediately, 75-95 ns after /BE goes high, with /IOSEL and /MEMSEL inactive until
  the next bus cycle of the CPU. Only the last access of the other bus master to the memory or to the registers is completed first.

Rules for the other bus master:

- pull /BE low in the first 250 ns of PHI2 low, or while PHI2 is high
- do not drive any line before both PHI2 and /BE have been low for 100 ns
- drive address, R/-W, /IOSEL and /MEMSEL before PHI2 goes high
- at the end, stop driving after PHI2 has gone low, then release /BE, so that it is high at least 100 ns before
  PHI2 goes high

On the other boards, /BE only switches off the address and data drivers, and the CPU does not wait.

### RDY of the CS/A bus (Ultra-CPU 3.1A)

RDY of the CS/A bus goes to the FPGA only, and not to the CPU:

- When the CPU accesses the bus, and RDY is low at the end of the bus cycle, PHI2 of the CPU stays high (clock
  stretching), and the bus cycle is repeated with unchanged signals until RDY is high. RDY must be valid at least
  100 ns before PHI2 of the bus goes low.
- All other CPU cycles do not depend on RDY. In particular, RDY has no effect on the CPU while another bus master has
  the bus.
- The FPGA pulls RDY low for the video RAM accesses of another bus master, see below.

RDY of the 65816 is a separate pin of the FPGA. It is only an input with a pull-up, as the CPU pulls it low
during the WAI instruction.

### Memory window (register bank $fb)

Write $fb to $e800 to get these registers. They select which bus addresses go to the memory of the Ultra-CPU,
and where in the memory. The memory map of the CPU does not matter for this. After a reset, the window is off.

| Address | Name | Contents |
|---|---|---|
| $e801 | size | A12-A19: 1 = this address bit is compared with the start register |
| $e802 | start | bus address A12-A19. Only the bits that are set in the size register matter |
| $e803 | base | internal address A12-A19. Bits that are 0 in the size register come from the bus address |
| $e804 | - | reserved for the internal address A16-A23, reads 0 |
| $e805 | control | see below |

Control register $e805:

- Bit 0-1: memory for bus cycles with /MEMSEL low:
  - 0: none
  - 1: fast RAM
  - 2: video RAM
  - 3: bus address A19 = 0: fast RAM, A19 = 1: video RAM. A19 then does not also select the byte lane: with bit 7
    of the size register = 0, this is the lower lane of both RAMs, i.e. bus addresses $00000-$fffff are the CPU banks
    $00-$0f. With bit 7 = 1, bit 7 of the base register selects the lane
- Bit 2: 1 = registers in the FPGA for bus cycles with /IOSEL low, see "Registers in the FPGA" below
- Bit 3-7: unused, must be 0

The internal address counts the lower byte lane first: $00000-$7ffff is the lower lane (for the fast RAM CPU banks
$00-$07, for the video RAM $08-$0f), $80000-$fffff the upper lane (CPU banks $20-$27 and $28-$2f).

Examples:

- size $00: the full 1 MB of the bus. The start and base registers do not matter
- size $f0, start $10, base $90: the 64k at $10000 on the bus are the 64k at $90000 of the memory, i.e. CPU bank $21
  for the fast RAM

Set size, start and base while $e805 is 0, and then $e805.

Timing for the other bus master, in addition to the rules above:

- read: the data is on the bus at least 120 ns before PHI2 goes low, and 20 ns longer
- write: the data must be valid at least 50 ns before PHI2 goes low, and until it is low
- RDY: only for the video RAM and the I2C registers, in reads and in writes. The video logic has priority, so the RAM may not be free in time.
  RDY then goes low at least 200 ns before PHI2 goes low, and the bus master must repeat the cycle with the same
  address, R/-W, /MEMSEL or /IOSEL, and data, until RDY is high. RDY only changes back to high after PHI2 has gone low. This is
  what a 65C02 or 65816 does with RDY; an NMOS 6502 ignores RDY in writes, and would lose data. In most cases there is
  no wait. With eight active sprites it can be up to three cycles

The CPU is stopped during an access, from about 40 ns after PHI2 goes high until 100-250 ns after it goes low.
While the other bus master waits for RDY, the CPU goes on.
With an access in each bus cycle, it runs at a bit less than half of the full speed. For a bus cycle with /MEMSEL low outside
of the window, the CPU is stopped for about 250 ns, and for other bus cycles it is not stopped.

### Registers in the FPGA

With bit 2 of $e805 set, the other bus master can read and write all registers in the FPGA, in bus cycles with /IOSEL low.
The address window does not matter, and A12-A19 are ignored:

| A0-A11 | CPU address | Registers |
|---|---|---|
| $800-$80f | $e800-$e80f | control registers, SPI, I2C: whatever the current register bank shows |
| $830-$83f | $e830-$e83f | DAC |
| $880-$88f, or $880-$8df when the registers are mapped into memory | $e880-... | video |

- The FPGA does not answer at any other address. I/O boards on the bus can be used there as usual.
- The register bank in $e800 is the same for the CPU and the other bus master. So is each register that selects another
  one, like $e880, or the I2C pointer. The software has to make sure that only one of them uses these at a time.
- A read has the same side effects as a read of the CPU, e.g. in the SPI data register or in the video collision
  registers.
- Writes to the control registers take effect at once, also for the running CPU (speed, memory map).
- I2C registers: they need about 0.5 us after each access. If the CPU has just used them, RDY goes low for one
  cycle. Accesses of the other bus master in consecutive cycles are possible.
- The timing is the same as for the RAM, see above. The CPU is also stopped for a bus cycle with /IOSEL low at an address that is
  not in the FPGA (about 250 ns).

## CRTC emulation

The *Viccy* Video code (partially) emulates a subset of the CRTC registers - but adds a lot of more registers and functionality on top.

After reset, as usual with the CRTC, you have to write the register number to index register $e880 (59520),
the write the value to write to the register to $e881 (59521).
Viccy provides a way to read the index register, and auto-increment the index register on access to the data registers.
Also, the 96 Viccy registers can be mapped into I/O memory.

See the [Viccy](VIDEO.md) description for more details.

## Memory Map

The memory map looks as follows. There are 512k "Fast" RAM
that make up banks 0-7, and 512k "Video" RAM that make up banks 8-15.

### Standard Map

This map describes the standard memory map, that is enabled after the
SPI boot code has executed and initiated the memory map.

RAM bank 8 is the "video" bank in that hires graphics and character ROMs 
are mapped here. The character data is be mapped there as well but can be
mapped for writing to bank 0 using bit 2
of the control register (see below).

RAM bank 1 is the one used for the 8296 RAM extension (that is mapped into the
upper 32k of bank 0 when the 8296 control register at $fff0 is set.

    Video   +----+ $100000
    RAM     |    |         VRAM 
            |    |         bank 15 
            +----+ $0f0000
            |    |
             ...
            |    |
            +----+ $090000
            |    |         VRAM
            |    |	   bank 8 (video)
            +----+ $080000
    Fast    |    |         FRAM
    RAM     |    |         bank 7
            +----+ $070000
            |    |
             ...
            |    |
            +----+ $020000
            |    |         FRAM
            |    |         bank 1 (8296 mapped memory)
            +----+ $010000
            |    |         FRAM (PET ROM / I/O / 4k Video mapped from VRAM) $8000-$ffff
            |    |         FRAM (lower 32k)
            +----+ $000000


![MicroPET Typical memory map](images/mem-map.png)

### Extended RAM (Ultra-CPU 3.0A)

The Ultra-CPU 3.0A has 16 bit wide fast and video RAM chips (512k x 16, the same 19 address
bits as the 8 bit chips on the other boards), with the byte selects /FRAMLB, /FRAMUB (fast
RAM) and /RAMLB, /RAMUB (video RAM, pins NVLB and NVUB). The lower byte lane is the 1 MB described
above. The upper byte lanes are another 1 MB, mapped above the CS/A bus window:

    Video   +----+ $300000
    RAM     |    |         VRAM upper byte
    upper   |    |         banks $28-$2F
    byte    +----+ $280000
    Fast    |    |         FRAM upper byte
    RAM     |    |         banks $20-$27
    upper   +----+ $200000
    byte    |    |         CS/A bus memory (/MEMSEL)
            |    |         banks $10-$1F
            +----+ $100000
            |    |         lower byte lanes: FRAM banks $00-$07, VRAM banks $08-$0F
            +----+ $000000

- The extended RAM is plain CPU memory, reached with 24 bit addresses (long addressing,
  the data bank register, or program code running there), or in the low 32k of bank 0 with
  $e802 = $40-$5f, or in the upper 32k with $e80b = $40-$5f. It is not visible through the
  video window or 8296 mappings, and video, sprites and DAC DMA only read the lower byte lane
  of the video RAM.
- The fast RAM has both byte lanes on the CPU data bus, so exactly one of /FRAMLB and /FRAMUB
  is active. The video RAM has both lanes on the FPGA; the FPGA connects the upper lane
  (VD8-15) to the CPU for accesses to banks $28-$2F. 16 bit video RAM accesses (to save
  memory bandwidth) are not implemented.
- The lanes are set with the chip selects (at F2) and held until the next slot's F2, so
  they never change while a chip is selected.
- In emulation mode with $e801 bit 0 set, the CPU is locked into bank 0 as usual.
- On all other boards (generic `HAS_EXT_RAM = '0'` in `Top.vhd`), banks $20-$2F still
  mirror banks $00-$0F, as before. Banks $30 and above mirror the lower banks on all boards.

### Init Map

When the CPU boots, it tries to do so from bank 0. Here we have RAM, so we have to provide some 
initial mapping.

On reset, the FPGA loads the first 256 bytes of the SPI boot flash directly into the
top page of bank 0 in Fast RAM, where the CPU finds its reset vector. From there, the
boot code loads the rest of the system. 

Note: older, no longer supported boards could only write to Video RAM during boot. 
There, a bit in the memory map control register swapped the two RAM chips during boot 
(Video RAM in banks 0-7, Fast RAM in banks 8-15), and the boot code copied itself to Fast RAM 
before switching back. This is not used on current boards.

### Video Map

#### Character memory

The following diagram describes the way that the character video memory is addressed.

             Video    +----+ $090000
             BANK     |    |        
                      |    |	 
                      |    |	 
                      +----+ $08e000	 
     CPU              |    |	 
     Bank 0           |    |
       |              |    |	 
       |              +----+ $08c000
       |      /---->  |    |	BCtrl 4/5 -> 11 / CRTC12 -> $30
     $9000    |       +----+ $08b000
       | -----+---->  |    |	BCtrl 4/5 -> 10 / CRTC12 -> $20
     $8000    |       +----+ $08a000
       |      |\--->  |    |	BCtrl 4/5 -> 01 / CRTC12 -> $10
       |      |       +----+ $089000
       |      \---->  |    |	BCtrl 4/5 -> 00 / CRTC12 -> $00
       |              +----+ $088000
       |              |    |	 
                      |    |	 
                      |    |	 
                      +----+ $088000	 
                      |    |	 
                      |    |	 
                      |    |	 
                      +----+ $086000	 
                      |    |	 
                      |    |	 
                      |    |	 
                      +----+ $084000	 
                      |    |	 
                      |    |	 
                      |    |	 
                      +----+ $082000	 
                      |    |	 
                      |    |	 
                      |    |	 
                      +----+ $080000

       
Using the Bank control register, the $8xxx window in bank 0 (if enabled via Video control
register), maps to one of four 4k blocks in the video RAM. 
The four blocks start at $088000, $08a000, $08b000, and $08c000 repectively.

At the same time CRTC register 12 can be used to fetch the video data from 
any of the blocks starting at 1k boundaries from $088000 ... $08cc00.

This way one character video block can be mapped to CPU bank 0, while the CRTC
fetches its video output data from another video output block.
This can be used to implement double buffering, or even multiple virtual
"machines" 

#### Character generator memory

The following diagram describes the way that the char generator memory is addressed.
The Character generator memory is the memory that holds the pixel data for each character.
Each character has 16 consecutive bytes, so that the maximum of 9 pixel rows per
character can be handled. As a character has 16 bytes, a character set of 256 characters
has a character generator of 4k.

The Bank Control register allows to select 4 blocks of 8k for the character generator memory,
located at the lower half of the Video Bank 8.
In each 8k, there are two sets of character generators, of 4k each. The one to use is selected by the
VIA CA2 output pin as on the PET.


       Video    +----+ $090000
       BANK     |    |        
                |    |	 
                |    |	 
                +----+ $08e000	 
                |    |	 
                |    |
                |    |	 
                +----+ $08c000
                |    |
                |    |
                |    |
                +----+ $08a000
                |    |	 
                |    |
                |    |	 
                +----+ $088000	 
                |    |	      CRTC12.6/7 -> 11, VIA CA2=1 
                +----+ $087000	 
                |    |	      CRTC12.6/7 -> 11, VIA CA2=0 
                +----+ $086000	 
                |    |	      CRTC12.6/7 -> 10, VIA CA2=1 
                +----+ $085000	 
                |    |	      CRTC12.6/7 -> 10, VIA CA2=0
                +----+ $084000	 
                |    |	      CRTC12.6/7 -> 01, VIA CA2=1
                +----+ $083000	 
                |    |	      CRTC12.6/7 -> 01, VIA CA2=0
                +----+ $082000	 
                |    |	      CRTC12.6/7 -> 00, VIA CA2=1
                +----+ $081000	 
                |    |	      CRTC12.6/7 -> 00, VIA CA2=0
                +----+ $080000
        

## Code

The code contains three modules:

- VideoColorVGA.vhd: the video controller part
-- VideoVGACanvas70m.vhd: general VGA timing
-- VideoBorder.vhd: horizontal border
-- VideoVBorder.vhd: vertical border
-- Sprite.vhd: sprite code
- ClockVGA17M.vhd: clock generation
- MapperPET.vhd: memory mapping
- Top.vhd: glue logic and timing
- Spi.vhd: SPI module
- AudioDma.vhd: DMA sound ($e830-$e83f), see [DAC.md](DAC.md)
- AudioMixer.vhd: audio mixer, 48 kHz sample clock, mixer registers (bank $fa)
- AudioOutMCP48.vhd: output stage for the MCP4802 / MCP4822 audio DAC
- HalPcg.vhd: HAL PCG-6500 programmable character generator, see [VIDEO.md](VIDEO.md#hal-pcg-6500)
- AudioBeep.vhd: PET beeper (VIA CB2) as a sound source for the mixer, see [DAC.md](DAC.md#pet-beeper); only used for the Ultra-CPU 3.0A and 3.1A
- cbmio/petio/via6522*.vhd: VIA model, from the cbmio repository; the shadow copy of the user port VIA (`USERPORT_VIA`), only used for the Ultra-CPU 3.0A and 3.1A
- cbmio/petio/pca9665_master.vhd: I2C module, from the cbmio repository (get it with "make clone"; only used for the Ultra-CPU 3.0A and 3.1A)
- tca9548a.vhd: I2C switch, only used for the Ultra-CPU 3.0A and 3.1A
- ShellUltra.vhd: outermost module for the Ultra-CPU and Ulti-PET
- ShellMPet30bp.vhd, Clock70to54.vhd: outermost module for a Micro-PET 3.0A/3.0B that still has the original 70 MHz oscillator, and the two PLLs that make the 54 MHz system clock from it
- ShellUCPU30a.vhd, ShellUCPU31a.vhd: outermost modules for the Ultra-CPU 3.0A and 3.1A
- ShellUPet.vhd: outermost module for the Micro-PET

- pinoutSpartan14a.ucf: Pinout definition for Ultra-CPU and Ulti-PET
- pinoutUPet30b.ucf: Pinout definition for the Micro-PET

## Build

The VHDL code is compiled using the latest version of WebISE that still supports the Spartan 6 chips, i.e. version 14.7.
It can still be downloaded from the Xilinx website.

Note that you need to create separate builds for the Micro-PET on one side, and the Ultra-CPU and Ulti-PET on the other side
due to their minimally different pinout definitions and I/O select outputs.

The information on the setup, [build file](Build.md) is largely outdated and only kept for reference (for a while).
At this time, for each PCB (micropet, ultracpu, and ultipet), and sometimes different versions of a PCB, there is a WebISE .xise project file.
This file can be opened by the WebISE tool and is completely setup for the respective PCB, you just need to generate the programming file.
You can program the programming file to a connected PCB using the Xilinx programmer, if you want to quickly test some changes.
Alternatively, `xtclsh <project>.tcl run_process` does the build from the command line, and "rebuild.sh" does it for all boards
that have changed since their last build (`rebuild.sh -f` for all boards). Only these builds have the build date in the
[board identification](#hardware-detection).
The "mkbins.sh" shell script then converts the output to a bin file that can be programmed into the Flash PROM used to boot the FPGA.

## Theory of Operation

Some notes on how the timing is generated etc can be found in the [theory file](Theory.md).

The timing constraints, the timing fixes of December 2026 and postponed timing
changes (registered I/O) are described in the [timing notes](TIMING.md).


