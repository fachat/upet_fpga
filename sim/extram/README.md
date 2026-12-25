# Extended RAM test (Ultra-CPU 3.0a)

End-to-end GHDL test of the extended RAM in banks $20-$2F of the Ultra-CPU 3.0a. It runs the
whole 3.0a design (`vhdl/ShellUCPU30a.vhd`, with `HdmiPhy_generic.vhd` instead of the Spartan-6
PHY) against:

- a bus-cycle model of the 65816: bank byte on D while phi2 is low, then address, VDA and RWB;
  write data while phi2 is high; read data sampled when phi2 falls
- a model of the 16 bit fast RAM: word address FA(19:12) & A(11:0), both byte lanes on the
  CPU data bus D, /WE = CPU RWB, /FRAMLB and /FRAMUB
- a model of the 16 bit video RAM: word address VA(18:0), data VD(15:0), /RAMCS, /RAMWE,
  /RAMLB (NVLB) and /RAMUB (NVUB)

## Run

```bash
cd sim/extram
make -f extram.mk test     # about 10 s
make -f extram.mk wave     # also writes out/extram.ghw
```

The exit status is non-zero if the test fails.

## What it checks

The test writes a different value to six offsets in each of the banks $01 and $07 (fast RAM),
$09 and $0F (video RAM), $21 and $27 (fast RAM upper byte) and $29 and $2F (video RAM upper
byte), then reads them all back. It does this twice: at 1 MHz (the reset default) and at full
speed ($e803 = 3). At full speed some of the video RAM accesses collide with video slots and
are retried in a later slot. Finally it maps the extended RAM into the low 32k of bank 0
($e802 = $43 and $53), reads there what was written through banks $21 and $29, and writes
values that it then reads back through those banks. It does the same with the high 32k
register ($e80b = $43 and $53, at $abcd, $ffff and $c123), after checking the register's reset
value and readback, and that the SPI registers at $e808-$e80a still work.

- After the writes, every byte is in the right chip, byte lane and word address. The test reads
  the RAM models directly to check this. Bank $01 and bank $21 use the same words in different
  lanes, so the test also shows that the two lanes of a word do not overwrite each other.
- Reading back through the CPU returns the written value.
- The fast RAM never has both lanes enabled while it is selected. Both lanes drive the same
  CPU data bus.
- The upper lane of the video RAM is only enabled during CPU cycles to banks $28-$2F, or to
  the low 32k with $e802 = $50-$5F, or to the upper 32k with $e80b = $50-$5F. Video, sprites, DAC DMA and IPL always use the lower lane.

## Model notes

- **Bus charge.** At 1, 2 and 4 MHz, phi2 stays high for a long time after the RAM slot. On
  the board, the read value stays on the CPU data bus as charge until phi2 falls. The test
  bench models this with a weak keeper on D. Without the keeper, every read at 1 MHz returns
  'Z'. This is how the existing design already behaves, not something the extended RAM
  changed. With a charge holding time in the microsecond range it works on the boards. If a
  board is ever unreliable at 1 MHz but fine at full speed, this is a place to look.
- **Sensitivity list.** In simulation, CPU reads from the video RAM failed when the access was
  retried after a video slot. The cause was that `vd_out_p` in `Top.vhd` was missing `vd_in`,
  `FA_select_d` and other signals from its sensitivity list. Synthesis ignores the list, so
  hardware was not affected. The list is now complete.
