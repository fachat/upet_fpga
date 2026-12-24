# MapperPET test suite

Self-checking GHDL test suite for `vhdl/MapperPET.vhd` (entity `Mapper`). It exists to freeze the
current mapper behaviour before the mapper is changed to give a 65C02 access to more memory.

## Run

```bash
cd sim/mapper
make test                  # all 17 groups, 200,000 random vectors (~5 s)
make test VECTORS=20000    # shorter random phase
make test SEED=42          # different random sequence
make wave                  # also writes out/mapper.ghw for GTKWave
make test DUT=path/to/OtherMapper.vhd   # run against another mapper file
```

The exit status is non-zero if any check fails. Each group prints one PASS/FAIL line, and the
first 20 mismatches of a failing group are printed in full (address, bank, `cfg_mp`, all outputs,
expected outputs, configuration). Use `-gVERBOSE=true` in the Makefile run line to print all of them.

Requires GHDL (tested with 4.1.0, mcode back end). Same flags as `sim/Makefile`.

## Files

| File | Content |
| --- | --- |
| `mapper_tb_pkg.vhd` | Reference model `map_ref()` and formatting helpers |
| `tb_mapper.vhd` | Bus-cycle driver, 17 test groups, random cross-check |
| `Makefile` | Build and run targets |

## How it works

Each bus cycle follows the CPU protocol the mapper expects:

1. phi2 low: the bank byte is on D; the bank latch is transparent.
2. phi2 high: D changes to a data value. This proves the bank stays latched.
3. Outputs are sampled and compared.

The 8296 register (`cfg_mp`) is written with `cfgld=1` and `rwb=0` while phi2 is high, and is
loaded on the falling edge of phi2. In `Top.vhd`, `cfgld` is decoded from `$FFF0` and `is8296`.
The testbench drives `cfgld` directly.

Every cycle is checked against the reference model: RA(19:8) plus `framsel`, `vramsel`, `iosel`,
`iowin`, `memsel`, `ffsel`, `is_valid_cycle` and `ublane`. The model is written as an address-decode
specification, not as a copy of the RTL. Each group also checks hand-derived literal values for
its feature, so the model is itself checked against the documented behaviour.

## Coverage

| Group | Input or feature | What is checked |
| --- | --- | --- |
| G01 | reset | `cfg_mp` cleared; bank forced to 0 while reset is held |
| G02 | vda, vpa, vpb | `is_valid_cycle`; all selects gated, including `memsel`; vpb has no effect |
| G03 | bank latch | All 256 banks: RA(19:16), `memsel` for $10-$1F, RAM/VRAM half; bank held while phi2 is high; latch transparent while phi2 is low |
| G04 | forceb0 | All D values give bank 0; asserting forceb0 while phi2 is low clears the latch; no effect while phi2 is high; forceb0 x D x page sweep |
| G05 | lowbank | All 256 values x all 128 lower pages x read/write: $00-$0F Fast RAM (RA19=0), $10-$1F Video RAM (RA19=1), $20-$3F CS/A bus (RA19=lowbank(4), see below), $40-$FF nothing; ignored outside bank 0 and in the upper 32K; also applies with forceb0, in 8296 mode and at boot (boot image from VRAM) |
| G06 | hibank | All 256 values x all 128 upper pages x `ext_ram`: $0x Fast RAM, $1x Video RAM, with `ext_ram` $4x/$5x extended Fast/Video RAM (`ublane`), else nothing; RA(19); I/O page; screen window and write protection win over a hibank page; no effect in 8296 mode; ignored outside bank 0 |
| G07 | 8296 register | Load protocol (cfgld, rwb, falling edge, independent of address); each bit 0-7 by literal value; all 256 values x upper pages x read/write, with and without screenb0 |
| G08 | boot | Banks 0-15 x all pages: RAM and VRAM halves swap; I/O still selected; RA unchanged |
| G09 | wp_rom9, wp_romA, wp_romB, wp_romPET | All 16 combinations x upper pages x read/write; no effect in the lower 32K, in bank 1 or in 8296 mode |
| G10 | bus_window_9, bus_window_c, bus_win_9_is_io, bus_win_c_is_io | All 16 combinations x all pages x banks 0/1: `memsel`, `iowin`, `framsel` |
| G11 | screenb0, vidblock, vsize | Literal checks for 1K/2K/4K/8K windows; sweep of screenb0 x vsize x vidblock x isnocolmap x $8000-$9FFF x read/write |
| G12 | isnocolmap | Colour RAM vs. vidblock+1 (with wrap) for all vidblocks; with 8296 peek-through; without peek |
| G13 | page9_map | All 256 values x $9000-$9FFF x screenb0 |
| G14 | ffsel, iosel | Banks 0-3 x all pages |
| G15 | is8296 | Has no effect inside the mapper |
| G16 | everything | Random configuration, `cfg_mp` loads and ignored loads, bank, page, rwb, vda/vpa, forceb0, `ext_ram`; banks $2x a quarter of the time |
| G17 | ext_ram, ublane | Banks 0-63 x 16 pages x read/write x boot x `ext_ram`: with `ext_ram=1`, $20-$27 = Fast RAM upper lane, $28-$2F = Video RAM upper lane (`ublane=1`, not swapped by boot); with `ext_ram=0`, and for all other banks, `ublane=0` and the old mirroring; low 32k with lowbank $38-$67: $40-$4F Fast RAM upper lane, $50-$5F Video RAM upper lane (RA(19)=lowbank(4)), only with `ext_ram=1` and not while booting |

## Mutation check

The suite was run against 24 copies of the mapper, each with one injected bug: bit swaps in
lowbank and hibank, the register loading on the wrong edge or ignoring rwb, swapped
write-protect inputs, forceb0, boot, screenb0 or isnocolmap ignored or inverted, wrong 8296 bits,
wrong vidblock offsets, vsize decode, page9 low bits, memsel and ffsel decode, valid gating, and
peek-through scope.

23 of the 24 are caught. The one missed is equivalent: adding write protection to the `$E8` I/O
page changes nothing observable, because I/O is never fast RAM.

## Behaviour the tests freeze that may be worth reviewing

These are characterisations of the current RTL. They are not necessarily bugs, but they will
show up as test failures if the new mapper changes them.

1. **bus_win_c_is_io has no effect.** The `$Cxxx` I/O window is commented out, so
   `bus_window_c=1` with `bus_win_c_is_io=1` selects nothing; the access goes to fast RAM (G10).
2. **page9_map only remaps RA(14:11) when screenb0=1.** With screenb0=0, only RA(18:15) comes
   from page9_map and RA(14:11) stays at A(14:11) (G13).
3. **8K screen writes to $9xxx go to both memories.** With vsize=11, a write to `$9xxx`
   asserts `vramsel` and `framsel` together (G11). This matches the RTL comment.
4. **hibank(0) replaces A15.** With hibank=0, the upper 32K of bank 0 maps onto physical
   $00000-$07FFF, the same 32K page as lowbank=0 (G06, G07).
5. **8296 peek-through falls back to page 1 of fast RAM.** With the scrpeek or iopeek bit set
   and the window not otherwise selected, RA(18:15)=0001. For example, scrpeek with screenb0=0
   reads `$8xxx` from fast RAM `$08xxx` (G07 sweep).
6. **Unused inputs.** `is8296`, `vpb` and `qclk` have no effect on the outputs.

## Low 32K bus mapping

`MapperPET.vhd` prepares mapping the low 32K to the CS/A bus (lowbank $20-$3F, 1MB, selected via
`memsel`, with bus address bit 19 from `lowbank(4)`), but `low32k_memsel` is still tied to `'0'`.
The model has a matching switch, `LOW32K_BUS_ENABLED` in `mapper_tb_pkg.vhd` (currently `false`).
To check the bus mapping, enable it in the RTL as

```vhdl
low32k_memsel <= '1' when lowbank(7 downto 5) = "001" else '0';
```

and set `LOW32K_BUS_ENABLED := true`; the suite then passes.

Careful with the slice width: `MapperPET.vhd` uses `ieee.std_logic_unsigned`, so `=` between vectors
of different length compares them as numbers. An earlier version of the commented-out line,
`lowbank(7 downto 3) = "001"`, compiles, but is true for lowbank $08-$0F. That selects the CS/A bus
*and* Fast RAM for Fast RAM pages 8-15, i.e. also for pages 14 and 15 that the firmware uses for its
USB, SD card, monitor and I/O drivers. The suite shows this as `fram=1 mem=1` for these pages.

## Simulation note

All signals read in process `ra_p` must be in its sensitivity list (`low32k`, `low32k_fram` and
`low32k_memsel` were missing for a while). Synthesis ignores the list, but in simulation the
physical address is then computed from stale values, and the suite reports many mismatches in
G01, G03, G04 and G05.

## Notes for the 65C02 change

- **Bank source.** The bank comes from D, latched while phi2 is low. A 65C02 does not put a bank
  byte there, so it needs forceb0=1 at all times, or a new bank source in the mapper. G04 checks
  that forceb0 overrides any D value.
- **Valid cycles.** A 65C02 has no VDA/VPA outputs. If `Top.vhd` ties them, G02 shows which
  selects depend on them.
- **Updating the model.** When the mapper gains new mapping registers, add them to `map_cfg_t`
  and describe the new mapping in `map_ref()`. Add a directed group for the new registers. Every
  existing group then checks that the old mappings still behave the same.
