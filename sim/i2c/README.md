# I2C master test (Ultra-CPU 3.0a)

End-to-end GHDL test of the built-in I2C master at $e80c-$e80f and the I2C switch behind it (see
`I2C.md`). It runs the whole 3.0a design (`vhdl/ShellUCPU30a.vhd` with `HdmiPhy_generic.vhd`) with a
bus-cycle model of the 65816. Each of the four I2C busses has pull-ups with a rise time of 0.8 us and
a slave that behaves like the EDID ROM of a monitor, at address $50 and at $54 + bus number.

The I2C protocol of the core itself is tested in `cbmio/petio/sim` (`make pca9665`).

## Run

```bash
make clone                 # once, in the fpga folder: gets cbmio
cd sim/i2c
make -f i2c.mk test        # about 75 s
make -f i2c.mk wave        # also writes out/i2c.ghw
make -f i2c.mk SHELL_VHD=ShellUCPU31a.vhd OUT=out31a test   # the same for the Ultra-CPU 3.1a
```

The exit status is non-zero if the test fails.

## What it checks

At each of the four CPU speeds ($e803 = 0-3), on bus 3 (HDMI):

- in register bank $e8 the I2C registers can neither be read nor written
- reset values, and register writes and reads in directly consecutive CPU cycles
- byte mode: write the offset, repeated START, read two bytes, STOP
- buffered mode: the same with 8 bytes, read from the buffer in consecutive CPU cycles
- no ACK from an address without a device
- /IRQ is active while SI is set, and inactive after STOP
- read data is actively driven on D until phi2 falls (no bus keeper in the model)
- no /IOSEL and no CS/A bus driver enable for $e80c-$e80f; both still active for $e810

For the I2C switch, at full speed:

- the control register can be read back, and with no bus connected all busses stay quiet
- each bus alone: the right slave answers, and the other busses stay quiet
- busses 0 and 2 together, and all four together, including a slave that stretches the clock
- a new value takes effect with STOP and not with a repeated START; the last byte written counts
- the software reset of the master does not change the switch
- with SDA of a connected bus held low, a write of 1 to $e807 bit 4 disconnects the bus, and a waiting
  START is sent; it also gives one pulse of 1-1.5 us on `ni2c_rst`; a write of 0 has no effect
- a system reset (/RES) in the middle of a transfer disconnects all busses, releases the lines and
  keeps `ni2c_rst` low

Also, the HDMI hot plug detect input in $e807 bit 4 follows the pin, and writes do not change it.

Over the whole run: SDA and SCL are never driven high, and the SCL period is 10-13 us.
