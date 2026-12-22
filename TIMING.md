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

The timing constraints are in `pinouts/pinoutUCPU21a.ucf` and
`pinouts/pinoutUCPU14a.ucf` (same structure, values measured per board). Each
constraint is marked in its comment:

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
- CS/A bus clock: `cphi2` was gated combinationally with `is_bus`, which is
  decoded from the CPU pins; decode glitches reached the bus clock and made the
  VIA timers miscount (burn-in T1/T2/bogus tests). Now registered in the clock
  module (`cshort`).
- Bogus cycles in slow modes: internal cycles were released based on the VDA/VPA
  of the cycle that had just ended, so real fetches after an internal cycle ran
  at full speed. Now only released while the CPU waits (`do_cpu = '0'`).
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
  and R/W relative to its own bus timing (CS/A phi2, 1 MHz), asynchronous to
  qclk. The FPGA has to capture these inputs and run a VRAM/Fast RAM slot for
  them. That brings back externally timed inputs, now from the bus: registered
  input capture (IOB input registers, synchronised to qclk) is the natural
  design, and points 3 and 4 apply to this path instead of the CPU.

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
