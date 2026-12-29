# I2C interface

The I2C master is register compatible with the master mode of the NXP PCA9665. The code
(`petio/pca9665_master.vhd`, entity `pca9665_core`) comes from the [cbmio](https://github.com/fachat/csa_cbmio) repository,
where it is part of the PETIO 1.1A board; run `make clone` to get it before building.

- **Ultra-CPU 3.0A and 3.1A:** built into the FPGA (generic `HAS_I2C` in `Top.vhd`, set in `ShellUCPU30a.vhd` and `ShellUCPU31a.vhd`),
  together with an [I2C switch](#i2c-switch-ultra-cpu-30a) for four busses.
- **All other boards:** $e80c-$e80f go to the CS/A bus, e.g. to a PETIO 1.1A.

On the Ultra-CPU 3.0A and 3.1A, accesses to $e80c-$e80f do not appear on the CS/A bus. An I2C controller at
these addresses on a bus board cannot be reached there.

## Registers

Only available in register bank $ff ($e800 = $ff), like the other registers.

| Address | Read | Write |
|---|---|---|
| $e80c (59404) | I2CSTA status | INDPTR, selects the indirect register |
| $e80d (59405) | I2CDAT data/buffer | I2CDAT data/buffer |
| $e80e (59406) | selected indirect register | selected indirect register |
| $e80f (59407) | I2CCON control | I2CCON control (clears SI) |

Indirect registers: 0 = byte count, 1 = own address (stored only), 2 = SCL low time, 3 = SCL high
time, 4 = timeout, 5 = software reset (write $a5, then $5a), 6 = bus mode.

See the README of the cbmio repository for the functions implemented, and the PCA9665 data sheet
for the register bits and status codes. After setting ENSIO (bit 6 of I2CCON) the master needs
about 0.56 ms before the first START.

When ENSIO and SI are both set, the /IRQ line is active.

## Implementation notes

- **CPU cycles.** The registers are accessed with the 1 MHz timing of a CS/A bus cycle at any CPU
  speed, but without /IOSEL and with the bus drivers off. The core needs several cycles of its own
  clock to take over an access; at full speed, back-to-back accesses (such as 16 bit loads and
  stores) would be lost otherwise.
- **Clock.** The core runs on q50m/3 = 18 MHz. It was written for 18.432 MHz, so all I2C times are
  2.4% longer than there. The default setting gives an SCL period of about 10.6 us (94 kHz) plus
  the rise time of SCL.
- **Test.** See `sim/i2c`.

## I2C switch (Ultra-CPU 3.0A)

Between the I2C master and the pins is a model of the TCA9548A I2C switch (`vhdl/tca9548a.vhd`).
It connects the master to any combination of these busses:

| Bus | Control bit | Use | Pins |
|---|---|---|---|
| 0 | $01 | keyboard / internal | SDA = H4, SCL = H3 |
| 1 | $02 | UEXT | SDA = L7, SCL = K6 |
| 2 | $04 | CS/A bus | SDA = D3, SCL = F4 |
| 3 | $08 | HDMI DDC | SDA = N4, SCL = L3 |

The switch is an I2C device at address $70 (bytes $e0/$e1) with a single control register. To
connect busses, send $e0 and the sum of the control bits, then STOP: `$e0 $05` connects keyboard
and CS/A bus. To read the register, send $e1 and read one byte.

- **After reset no bus is connected.** Software has to set the control register first. The boot ROM
  connects bus 0 (keyboard / internal) when it finds the switch.
- A new value takes effect with the STOP condition, not with a repeated START.
- Writing 1 to bit 4 of $e807 resets the switch and disconnects all busses. This is needed when a
  device holds SDA or SCL low on a connected bus, because the switch cannot be reached over I2C then.
  The registers of the I2C master are not changed. A transfer that is running at that time is
  disturbed, so follow with a software reset of the master if there was one.
- The software reset of the I2C master ($a5, $5a to indirect register 5) does not change the switch.
- Reading bit 4 of $e807 returns the HDMI hot plug detect instead. When changing other bits of $e807
  with read-modify-write, clear bit 4 before writing back.
- Bits 4-7 can be written and read back, but have no function.
- $70 must not be used by another device on any bus.

**Difference from the chip:** the TCA9548A joins the connected busses electrically. Here, the switch
drives all of them from the I2C master, and the master sees a line low when it is low on any
connected bus. Clock stretching and arbitration work. But connected busses do not see each other: an
I2C master on the CS/A bus cannot reach devices on the keyboard bus or the switch itself.

### Pins

The pins are 3.3 V open drain; 5 V busses need level translation. The FPGA pull-ups are enabled
(on the 3.1A only for busses 0 and 1), but only keep open lines from floating, so each bus needs its own pull-up resistors.

| Bus | Ultra-CPU 3.0A | Ultra-CPU 3.1A |
|---|---|---|
| 0 keyboard | H4/H3, not connected | H4/H3, not connected |
| 1 UEXT | L7/K6, not connected | L7/K6, not connected |
| 2 CS/A bus | D3/F4, not connected | D3/F4, level translation to 5 V (U12), bus pins A13 (SDA) and A14 (SCL) |
| 3 HDMI | N4/L3 | N4/L3 |

(SDA/SCL. On the 3.1A, busses 2 and 3 have pull-up resistors on the board, so the FPGA pull-ups are off there.)

### Reset pin

`ni2c_rst` is an open drain output for the /RESET pin of an external TCA9548A. It is low during a
system reset and for about 1.2 us after writing 1 to bit 4 of $e807. It needs a pull-up resistor to
the supply of the switch, 3.3 V at most. It is assigned to G3, which is not connected on the boards.

### Bus 3: HDMI DDC

The pins are connected to the DDC pins of the HDMI re-driver U3 (PI3HDX511E), and through it to pins
16 (SDA) and 15 (SCL) of the HDMI connector. The EDID data of the monitor can be read at I2C address
$50 (bytes $a0/$a1). DDC allows up to 100 kHz, so leave the bus mode register at 0.

Whether a monitor is connected can be read in bit 4 of $e807 (hot plug detect).

The 3.1A board has the pull-up resistors for these lines, the 3.0A board does not. There, add 1.5 kOhm to 5 V on the connector side and
4.7-10 kOhm to 3.3 V on the FPGA side.

## Example: read 8 bytes of EDID

    set $e800 = $ff
    $e80f = $61           ENSIO, STA, buffered mode; wait for SI ($e80f bit 3), status $08
    $e80c = 0, $e80e = 2  byte count 2
    $e80d = $e0, $08      I2C switch: connect bus 3
    $e80f = $41           send; wait for SI, status $28
    $e80f = $51           STOP; wait until $e80c is $f8

    $e80f = $61           ENSIO, STA, buffered mode; wait for SI ($e80f bit 3), status $08
    $e80c = 0, $e80e = 2  byte count 2
    $e80d = $a0, $00      address (write), EDID offset 0
    $e80f = $41           send; wait for SI, status $28
    $e80c = 0, $e80e = $88  receive 8 bytes, bit 7: no ACK for the last one
    $e80d = $a1           address (read)
    $e80f = $61           repeated START; wait for SI, status $10
    $e80f = $41           transfer; wait for SI, status $58
    read $e80d 8 times    00 ff ff ff ff ff ff 00
    $e80f = $51           STOP

Status $20 after the first transfer means that no device acknowledged the address.
