# Timing notes

Notes from the timing review of December 2026 (Ultra-CPU 1.4a / 2.1a builds):
what the timing constraints cover, what was fixed, and design changes that
were analysed but deliberately postponed.

## Clock and memory slot reference

- `qclk` (`q50m` pin) is 54 MHz, T = 18.52 ns. All memory slot timing is
  derived from it in `ClockVGA13M.vhd`.
- `dotclk_int` updates on the falling qclk edge; `memclk = dotclk_int(1)` is
  qclk/4: 74.07 ns period, 37.04 ns high/low. At full speed `phi2` follows
  memclk.
- The falling qclk edges are named F0..F3 after the `dotclk_int` value they
  produce:
  - **F0** (`cp10`): memclk/phi2 fall; `/RAMCS`, `/RAMWE`, `/FRAMSEL` are
    released; the next slot type (`VA_select`) is chosen.
  - **F1**: `ipl_va` (IPL RAM address) is updated.
  - **F2** (`cp01`): memclk/phi2 rise; `/RAMCS`, `/RAMWE`, `/FRAMSEL` are
    asserted for the slot; the slot registers sample the CPU address
    (`nvramsel_int`, `nframsel_int`, `ramrwb_int`).
  - **F3** (`cp11`): `do_cpu` is decided.
- `VA_select_d` (the VA/VD mux select) changes on the rising qclk edge after
  F0, i.e. 9.26 ns after the selects are released. That half period is the
  address/data hold time at the SRAM.
- The CS/A bus clock (`cphi2`) is 1 MHz (54 qclk). Its high phase is ended two
  qclk early for CPU bus cycles; the decision (`cshort`) is a register sampled
  at `clk_cnt` = 51, so `cphi2` comes straight from a register.

## Constraint set

The timing constraints are in the pinout files of all boards: 
`pinouts/pinoutUCPU14a.ucf`, `pinoutUCPU20a.ucf`, `pinoutUCPU21a.ucf`,
`pinoutUCPU30a.ucf`, `pinoutUPet12a.ucf`, `pinoutUPet13a.ucf`,
`pinoutUPet13aHdmi.ucf`, and `pinoutMPet30b.ucf`, `pinoutMPet31a.ucf` in the
`fpga` folder. They share one structure. The [GUARD] values are measured per
board, from the first build of each board with these constraints
(Ultra-CPU 1.4a and 2.1a in December 2026, all other boards on 2026-12-22). Each constraint is marked in its comment:

- **[REQ]** a requirement derived from the clock scheme and datasheets
  (main clock, memclk/phi2 periods, output delays of selects/address/data,
  CPU read path VD→D).
- **[GUARD]** the datasheet budget cannot be met with an external CPU on this
  pinout; the value is the last measured build plus some margin, so that
  regressions show up as timing errors (CPU write path D→VD, CPU address →
  VA/FA, CPU input setup).
- **[MEAS]** a loose value only there to make the timing tool report the
  number; turned into a GUARD after a build.

The datasheet budgets behind the GUARD values (W65C816S, 14 MHz column) are
written next to each constraint. The external CPU paths work because real
CPUs are faster than the datasheet maximum.

## Fixed in December 2026

- Clock constraint corrected from 50 MHz to the real 54 MHz; memclk/phi2
  periods, CPU input OFFSET IN, RAM output OFFSET OUT and pad-to-pad
  constraints added; ineffective MAXSKEW/MAXDELAY/BUFG constraints removed.
- DAC: `spi_done`/`dma_last` raced the phi2 falling edge; now re-sampled on
  rising phi2 (`DAC.vhd`, `sync_p`), with a TIG on the synchronizer inputs.
  (`DAC.vhd` is now `AudioDma.vhd`, instance `snd_dma`, signal `done`.)
- CS/A bus clock: `cphi2` was gated combinationally with `is_bus`, which is
  decoded from the CPU pins; decode glitches reached the bus clock and made the
  VIA timers miscount (burn-in T1/T2/bogus tests). Now registered in the clock
  module (`cshort`).
- Bogus cycles in slow modes: internal cycles were released based on the VDA/VPA
  of the cycle that had just ended, so real fetches after an internal cycle ran
  at full speed. Now only released while phi2 is high, i.e. VDA/VPA show the
  cycle to be released.
- Slow modes (1, 2, 4 MHz): phi2 fell one RAM slot after the trigger, before the
  slot of the CPU, which then was the first one of the next cycle. The CPU read
  the data from the open D lines, up to 1 us later. Now phi2 falls at the end of
  the CPU slot (`cpu_slot`), as at full speed. Internal cycles released early no
  longer use up a trigger.
- HDMI: display enable and syncs changed on the rising qclk edge, together with the
  pixel clock that samples them. The hold time depended on the router (missed by
  0.03 ns on the Ulti-PET 1.3a HDMI). Now registered on falling qclk in the
  shells, as the colours already were.
- MicroPET 3.1a: placer cost table 2 instead of 1 (`micropet31a.tcl`, `.xise`),
  as `/RAMWE` missed its 12 ns by 0.13 ns with 1. If this constraint fails
  again, try other values.
- Ultra-CPU 3.1a: constraints for the CS/A bus transceivers and the bus address,
  which is now taken 56 ns after the transceivers are on (was 37 ns).
- Video RAM read data (VD -> D, TS_vread): the build of the 3.1a of 28 December
  missed the 17 ns by 0.2 ns. In `Top.vhd`, this data now goes through one gate
  only (`d_vram`, `d_reg`) instead of several levels. The build of 29 December
  has 16.60 ns, and meets all constraints.
- Ultra-CPU 3.1a: the registers in the FPGA have their own copy of phi2
  (`phi2_ext`, in the same group as phi2), and TS_ext_sel for the register
  accesses of another bus master.
- IPL: the RAM address changed on the same edge that released `/RAMWE`
  (~0.5 ns margin); now `ipl_va` changes on F1. An extra IPL slot after the
  end of the load overwrote the last boot byte (`$0FFFF`) with `$00`; now
  suppressed with `ipl_end`.
- DAC DMA (functional bug, present since the first Ultra-CPU version, found
  while testing the timing changes): one DMA request could be granted two
  memory slots (the slot is chosen at F0 from the request of the previous
  slot), but the buffer-full check left room for one byte only, so the 16 byte
  buffer overran and looked empty: no or garbled audio. The DMA now keeps room
  for two bytes. Also fixed in `DAC.vhd`: an empty buffer ended the DMA even
  before the last fetch; direct writes to channel 1 (`$e83d`) sent the wrong
  byte; the IRQ was set as a level and could not be cleared by the re-arming
  write, so the ISR ran twice per block (now set on the edge of `dma_last`).
  See `DAC.md`.
- Fast slew on the on-board CPU/SRAM nets (`VD`, `VA`, `FA`, `D`, `/RAMCS`,
  `/FRAMSEL`, `/RAMWE`, `PHI2`).

## Drawing engine (EF936x.vhd)

- All of the engine runs on the falling edge of qclk. Its registers are written at F2, two qclk after phi2 falls (F0),
  from registers that are clocked by phi2. STATUS only changes at F2, 37 ns before phi2 can fall.
  The tools do not check these paths between phi2 and qclk.
- The video RAM slots use the path of the other bus master (`VRA_EXT`, `vx_addr`, `vx_data`), so the
  muxes at the VA and VD pins have no additional inputs. The address changes with `VA_select_d`. The write data is
  calculated at F1 from the data read at F0, and is on VD from the rising edge after F1 on, 9 ns before `/RAMWE` falls.
- `gdp_vgrant` depends on `vreq_video` and the other requests, and goes to `VA_select` and to the
  state machine of the engine, all within one qclk.
- Set the generic `HAS_GDP` of a shell to '0' to build without the engine.

## Deferred: registered I/O (IOB registers)

Analysed in December 2026, **not implemented**. To be revisited after these
features are in place, because both change the analysis:

1. a 65C02 core in the FPGA instead of the external 65816, and
2. external bus mastering: when `/BE` goes low on the bus, an external bus
   master can trigger a read or write.

Registering a pin does not delay a VRAM access by a whole CPU cycle. It moves
signals by half or one qclk (9.3 or 18.5 ns) inside the existing 74 ns slot,
which for some signals requires re-planning the slot. Per signal group:

1. **`/RAMCS`, `/RAMWE`, `/FRAMSEL`: no timing change.** They are already
   registers (`nvramsel_int`, `ramrwb_int`, `nframsel_int`) and only pass
   through a wire to the pin. Packing them into the IOB keeps every edge and
   gives a shorter, nearly constant clock-to-pad delay (about 4–5 ns instead
   of 5–11 ns). `ramrwb_int` also drives the VD output enable internally, so it
   needs a duplicate register for the pin. Makes the "selects released before
   address/data change" margins more robust. Lowest risk; do this first.
2. **VA in video, DAC and IPL slots: possible without delay, with rework.** The
   sources are registers, but they pass through the `VA_select_d` mux, which
   switches on the rising edge after F0. Registering the mux output on that
   edge would add a cycle, so the next address has to be computed one edge
   earlier and loaded on the edge where the mux switches today.
3. **VA in CPU slots: the slot timing changes.** Today the CPU address goes
   combinationally from the A pins to VA (about 19 ns, through the mapper). A
   register would sample the address on F2, where the slot registers already
   sample it, so the CPU requirement does not get worse. The address then
   reaches the SRAM about 5 ns after F2, while `/RAMCS` and `/RAMWE` go low on
   F2, so `/RAMWE` must move to the rising edge after F2 (write pulse 28 ns
   instead of 37 ns; the SRAM needs about 8 ns). Today's combinational path
   delivers the address even later, so the registered version is earlier and
   predictable.
4. **CPU write data D → VD: the end of the write moves past phi2.** The CPU
   data is only reliably valid at the end of phi2 high. Registering means
   sampling D on F0 and driving VD from an IOB register; `/RAMWE` then has to
   rise on the next rising edge (about 9 ns after phi2 falls), and the address
   has to hold until then, which pushes the next slot's address by half a
   qclk. The write completes about 9 ns later, not a cycle later. This is the
   only way to remove the write path that relies on the CPU being faster than
   its datasheet (FPGA delay ~15 ns against a datasheet budget of ~2 ns).
5. **CPU read data VD → D: leave combinational.** It meets its 17 ns budget
   (14.5–15.3 ns before fast slew). Registering would sample VD at a fixed edge
   with only about 3.5 ns to the read deadline; no benefit.
6. **phi2: do not register.** It is gated from several registers (memclk,
   `do_cpu`, `ipl`, `is_bus_a`, `csetup`). An IOB register would either shift
   the CPU clock by 18.5 ns against everything else, or need its next state
   computed one edge ahead, i.e. a redesign of the CPU clock gating.

General implications: pin delays become nearly constant, so most GUARD
constraints could become real requirements. Each pin has one output register,
so any mux has to sit in front of it (the reason for points 2–4). Points 3
and 4 change the slot waveforms and need the boot simulation (`sim/`) plus a
CPU read/write test before going on a board, because mistakes corrupt video
RAM rather than failing a timing check.

### How the planned features change this

- **65C02 core in the FPGA.** The CPU address, data, R/W and phi2 become
  internal registers. Points 3, 4 and 6 then no longer involve external CPU
  timing: the core's address and data are known on a qclk edge, and the
  slot timing can be chosen freely around them. The GUARD constraints that
  exist only because of the external CPU (TS_vwrite, TS_cpu_addr, the CPU
  input OFFSET IN groups) are replaced by internal paths. Whatever is still
  driven to Fast RAM over A/D/RWB becomes an FPGA output with its own output
  timing, a natural place for IOB registers.
- **External bus master (`/BE` low).** An external master drives address, data
  and R/W relative to the bus clock (CS/A phi2, 1 MHz), which comes from this
  board, but with unknown delays to qclk. Giving the bus away and taking it back
  is implemented for the Ultra-CPU 3.1a (`HAS_EXT_BUS` in `Top.vhd`), and the
  access to the fast RAM too (`ext_p`): address and data are taken into registers
  on fixed qclk edges of the bus cycle, with 37 ns or more of setup time, and the
  RAM slot runs from these registers. VRAM accesses use the next slot that the
  video logic does not need; RDY of the bus goes low if this takes too long.

Suggested order when revisiting: point 1 on its own; then the slot timing for
the internal 65C02 and the external bus master together, which covers
points 3 and 4; point 2 optional.

## Other open items

- Section C of the review: move to one clock (qclk) with clock enables instead
  of the gated phi2 clock and the derived memclk/video strobes. This also
  removes the remaining qclk → phi2 crossings, e.g. `h_zero` into the
  asynchronous reset of `mode_set_flag` (0.26 ns hold on 1.4a; not reachable in
  normal operation, but a crossing).
- The main clock's worst path depends on placement (long route from the
  `dotclk_int` registers across the chip); 0.8–1.8 ns slack in recent builds.
- Ultra-CPU 2.1a: repaired; burn-in and DAC playback pass with the December changes.

## Results per board (build 2026-12-22)

All nine configurations meet all constraints (score 0). Values in ns.
"CPU address budget" is how long after phi2 falls (at the pin) the CPU may
take to drive A/VDA/VPA/RWB: 37.04 - slot setup - phi2 clock-to-pad. The
datasheet allows tADS = 30 ns at 5 V; boards that are known to work have
15.8-17.8 ns.

| Board            | qclk period | in fall | in rise | slot setup | vwrite | vread | cpu_addr | CPU address budget |
|------------------|------:|------:|------:|------:|------:|------:|------:|------:|
| Micro-PET 3.0B   | 15.18 | 12.88 | 11.87 | 10.06 | 15.14 | 14.97 | 19.95 | 16.1 |
| Micro-PET 3.1A   | 13.79 | 10.94 | 11.43 |  7.06 | 16.49 | 14.39 | 19.14 | 18.7 |
| Ulti-PET 1.2A    | 15.24 | 13.41 | 13.65 |  9.84 | 15.15 | 14.46 | 19.80 | 16.6 |
| Ulti-PET 1.3A    | 12.68 | 12.47 | 12.93 | 11.29 | 15.20 | 14.09 | 18.37 | 14.6 |
| Ulti-PET 1.3A HDMI | 14.39 | 12.73 | 13.27 | 12.48 | 16.65 | 14.44 | 17.64 | 13.2 |
| Ultra-CPU 1.4A   | 16.29 | 12.89 | 12.45 |  8.66 | 15.14 | 14.80 | 19.21 | 17.8 |
| Ultra-CPU 2.0A   | 16.36 | 12.16 | 12.52 |  9.56 | 15.16 | 14.37 | 18.19 | 16.6 |
| Ultra-CPU 2.1A   | 15.24 | 10.36 | 11.10 |  8.91 | 15.57 | 14.34 | 17.27 | 17.3 |
| Ultra-CPU 3.0A   | 17.73 | 13.94 | 15.35 | 11.26 | 16.23 | 16.14 | 20.77 | 14.8 |

Requirements: qclk 18.52, vread 17 [REQ]; the others are guards.

Points to watch:

- Ulti-PET 1.3A HDMI (13.2 ns), Ulti-PET 1.3A (14.6 ns) and Ultra-CPU 3.0A
  (14.8 ns) give the CPU less address time than any board tested so far. If
  one of them shows memory errors at full speed, look here first.
- Ultra-CPU 3.0A: qclk slack 0.8 ns and vread 16.14 of 17 ns, the tightest of
  all boards.
- Micro-PET 3.1A and Ulti-PET 1.3A HDMI have the longest D -> VD write path
  (16.5 / 16.7 ns, against 15.6 ns on the working 2.1a).
- HDMI builds: the first build had no derived constraints for the HDMI PLL
  clocks, because TS_dac_sync referenced qclk_grp. Fixed (TIG now FROM "FFS").

## HDMI output (Ulti-PET 1.3A HDMI, Ultra-CPU 3.0A)

With the PLL clock constrained, the 3.0A rebuild showed that the former
`HdmiConverter` could not work reliably: it did all of its work, including the
TMDS encoding (~9 ns of logic), on a 270 MHz clock (3.7 ns), and it sampled
the 54 MHz video signals on that clock with a PLL phase that was not
compensated (~4 ns skew, hold violations of ~2.7 ns): 227 timing errors.

New design (December 2026), see `sim/hdmi/README.md`:

- PLL from the 54 MHz clock with BUFG feedback, so the new clocks are
  phase-aligned with qclk: 27 MHz pixel clock, 135 MHz serial clock.
- Video sampled once per pixel on the 27 MHz clock; the three TMDS encoders
  run on it (37 ns per pixel instead of 3.7 ns).
- 135 MHz: only a 10-bit shift register per channel, 2 bits per clock into
  an ODDR2 per pin (270 Mbit/s). Each pin has its own ODDR2, so the pins stay
  LVCMOS33 and need not be FPGA differential pairs.
- VGA mode on the Ulti-PET 1.3A HDMI pins: the `bypass` input of the converter
  drives static levels through the same ODDR2s.
- Split into plain VHDL (`TmdsEncoder.vhd`, `HdmiConverter.vhd`) and the PHY
  (`HdmiPhy_s6.vhd` for ISE, `HdmiPhy_generic.vhd` for GHDL or other FPGAs).
  Tested in GHDL with both PHYs, the Spartan-6 one with the Xilinx UNISIM
  models.
- No UCF change: TS_qclk derives the 27 and 135 MHz PLL clocks itself.

To check in the next HDMI build: the derived constraints for the two PLL
clocks are met, and so are the paths between qclk and the 27 MHz clock.
