
# SPI interface

## Overview

The SPI interface is as simple as I could make it, to save resources in the CPLD.

Nevertheless it has a transmit data register where data can be loaded to transmit, even if the
previous transmit is already in progress.
Also, there are two registers to read the data - one that just returns the current shift register value,
and another that automatically triggers reading a new byte from SPI.
These two features are implemented to increase throughput.

The CPHA and CPOL bits in the control register can be used to select the required SPI mode.

## Register Set

The SPI interface has three addresses, $e808-$e80a. ($e80b, its unused fourth address in
older versions, is now the high 32k bank register, see [README.md](README.md).)

- $e808 (59400): control register (read/write)
  - Bit 0-2: SPI device selection (write only)
  - Bit 3: 1: use slow clock, 0: use fast clock. The fast SPI clock is memclk/2 (6.75 MHz with the
    54 MHz system clock, 8.75 MHz with 70 MHz); the slow one is 500 kHz (one shift step per
    microsecond, from clk1m). The slow clock is a clock enable in the memclk domain, not a separate
    clock (see below).
  - Bit 4: CPHA (write only)
  - Bit 5: CPOL (write only)
  - Bit 6: 1: tx data register is occupied; 0: tx data register is free, you can reload it (read only)
  - Bit 7: 1: busy: a byte is being shifted, or waits to be shifted (written to the data register, or
    requested by reading the data register) (read only)

- $e809 (59401): data register (read/write)
  - Read: Bit 0-7: read the current state of the shift register, and trigger reading a new byte from SPI
  - Write: Bit 0-7: write to the transmit data register, and start shifting it out (waiting for a previous byte to finish if needed)

- $e80a (59402): data register (peek)
  - Read: Bit 0-7: read the current state of the shift register

## Devices

These devices are currently attached:

- 0: (SPI-10 3.3V on the Ulti-PET)
- 1: Flash ROM (CPU boot code and ROM)
- 2: USB (MAX3421E)
- 3: SD-Card
- 4: Network breakout: Ethernet (ENC28J60H) / Wifi (SPI UART to ESP32 WROOM)
- 5: RTC / battery buffered RAM
- 6: FPGA config flash ROM
- 7: none (inactive)

Note that the unused value is 7 - this is an all-high and is required by the 
boot process.

## Slow clock

Up to December 2026, the slow clock was a separate clock (clk1m, switched in with a clock
multiplexer), and the busy bit did not include a transfer requested by reading the data register.
With the slow clock, transfers were not reliable: reads of the EEPROM/RTC chip with the
read-and-trigger method could return a byte before it was shifted, a deselect in the middle of a
transfer (which also switches back to the fast clock) left the bit counter out of step for later
transfers, and on the real machine even single transfers were sometimes wrong (clock multiplexer
glitches, and handshakes across the two clocks).

Now all of the SPI logic runs on memclk. In slow mode, the shift register only advances on one
memclk edge per clk1m period (clock enable), and the busy bit includes a requested read.
The test bench in `sim/spi` checks both access methods with both clocks.
