# SPI test bench

Self-checking GHDL test bench for `vhdl/SPI.vhd`.

## Run

```bash
cd sim/spi
make -f spi.mk test                          # about 1 minute
make -f spi.mk test DUT=path/to/OtherSPI.vhd # run against another SPI.vhd
make -f spi.mk wave                          # also writes out/spi.ghw for GTKWave
```

The exit status is non-zero if any byte is wrong. Each run prints one line per
sequence with its error count.

Requires GHDL (tested with 4.1.0). Same flags as `sim/mapper`.

## What it does

- Clocks as in `ClockVGA13M.vhd`: 54 MHz qclk, `memclk` = qclk/4 (the SPI
  clock and, at full speed, the CPU clock `phi2`), and `clk1m` high for 4 of
  54 qclk (the slow SPI clock).
- A CPU model does one register access per `phi2` cycle, with random idle
  cycles between accesses, so that they fall on all phases of `clk1m`.
- A mode 0 SPI slave on device 5 (like the RTC chip) sends a known byte
  sequence and records the bytes it receives.
- Each sequence is run with the fast and the slow clock, in two styles:
  - **W**: write a byte to $e809, poll the busy bit in $e808, read $e80a
    (as the burn-in RTC test does). Received and sent bytes are checked.
  - **T**: read $e809, which returns the last byte and starts the next
    transfer, after polling the busy bit (as the boot code reads the EEPROM).

## Results

With the `SPI.vhd` from before December 2026 (slow mode clocked by `clk1m`
through a clock multiplexer, busy bit `run_sr or txd_valid`):

- slow clock, style T: almost every byte is wrong. The busy bit does not show
  a transfer that a read of $e809 has requested but that has not started yet,
  so the polling loop goes on before the byte is there.
- fast clock, style W, after slow transfers: every byte is wrong. The CPU
  deselects (and so switches back to the fast clock) while a slow transfer
  still runs, which leaves the bit counter out of step for all later transfers.

The test bench cannot show the timing problems of the old design on the real
machine (glitches of the clock multiplexer, and the busy bit and the phi2
handshakes against the `clk1m` edges, which are not in step with the CPU).
The current design avoids them by running all of the SPI logic on `memclk`.
