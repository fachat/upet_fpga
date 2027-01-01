
# DAC / Audio

The audio output is implemented by a MCP4802 digital-analog converter (8 bit; newer boards: MCP4822, 12 bit)
and provides stereo analog or audio output.

It is available on the FPGA-based boards: Micro-PET 3.x, Ultra-CPU from 1.3B, and Ulti-PET. The CPLD-based boards (Micro-PET 1.x and 2.x, Ultra-CPU up to 1.2B) do not have a DAC.

## Overview

The audio path in the FPGA has three parts:

    DMA sound ($e830-$e83f) --+
    PET beeper (VIA CB2) -----+--> mixer (bank $fa) --> output stage --> DAC chip
    SID (future) -------------+     48 kHz, 16 bit         (and later HDMI)

1. **DMA sound** (`AudioDma.vhd`): plays 8 bit samples from video RAM (DMA) or from direct register writes,
   at its own sample rate in Hz (register R6/R7). It gives one 16 bit signed sample per channel, which holds its
   value until the next sample (or, with `AUDIO_INTERP=1`, goes in a straight line to it).
2. **Mixer** (`AudioMixer.vhd`): takes all sound sources as 16 bit signed samples, scales each with its
   volume per channel, and adds them up (with saturation). It runs at a fixed output sample rate of
   48 kHz, independent of the DMA sound sample rate. The sources are sampled at 48 kHz. The DMA sound
   takes its samples on this 48 kHz grid, so its rate is limited to 48 kHz.
   The PET beeper is a source on the Ultra-CPU 3.0A and 3.1A only (`USERPORT_VIA=1`, see "PET beeper" below);
   on the other boards its input is 0.
3. **Output stage** (`AudioOutMCP48.vhd`): sends the mixed 48 kHz stereo samples to the DAC chip via SPI.
   Both channels are loaded into the DAC and then switched at the same time with the chip's /LDAC signal,
   so the output changes exactly every 1125 main clock cycles (54 MHz / 1125 = 48000 Hz).

The DAC chip is connected to the FPGA via dedicated SPI lines, independent from the other SPI devices.

The DMA engine has a 16 byte buffer that is filled from memory as soon as there is bandwidth available (from video - DAC DMA stops the CPU). Filling happens e.g. off-screen during horizontal blank periods. From that buffer the samples are taken at the DMA sample rate.

## Register Set

This is an overview on the register set. These are the memory locations seen by the CPU:

- $e830 (59440): DMA base address low (7-0)
- $e831 (59441): DMA base address mid (15-8)
- $e832 (59442): DMA base address high (18-16)
- $e833 (59443): DMA block length low (7-0)
- $e834 (59444): DMA block length mid (15-8)
- $e835 (59445): DMA block length high (18-16)
- $e836 (59446): DMA sample rate in Hz, low byte (7-0) (see "Sample rate" below)
- $e837 (59447): DMA sample rate in Hz, high byte (15-8)

- $e83c (59452): Channel 0: Write: set the sample value of channel 0 directly (not when DMA is active); read: current sample value of channel 0
- $e83d (59453): Channel 1: Write: set the sample value of channel 1 directly (not when DMA is active); read: current sample value of channel 1

  A direct write takes effect at the next 48 kHz output sample (within about 21 us). Writes can follow
  each other at any speed; the output shows the last value written when the next output sample is taken.
- $e83e (59454): Status (read only)
  - b7: busy: DMA is active (fetching & playing)
  - b6: interrupt is active (cleared by writing the control register)
  - b5: DMA has fetched all bytes, but buffer is not empty yet and data being sent to the DAC
  - b4: -
  - b3-0: number of bytes in the DMA buffer
- $e83f (59455): Control (r/w)
  - b4: enable IRQ when DMA is done (but SPI not yet finished)
  - b3: DMA channel (if not stereo) / Dual-Mono-Flag (if stereo)
  - b2: DMA stereo flag - data bytes are alternating between channel 0 and 1
  - b1: DMA loop flag: if set, and full DMA block has been read, continue from the beginning
  - b0: DMA active: set to start DMA. Will be reset to 0 when DMA ends


## Sample rate

R6/R7 ($e836/$e837) hold the DMA sample rate in Hz, 16 bit, low byte first. One sample (one byte, or one byte per
channel in stereo) is played per period. Useful values are 1-48000; higher values play at 48000 Hz, and 0 stops
the playback (the DMA waits).

| sample rate | R7 / R6 |
|------------:|--------:|
|     8000 Hz | $1f / $40 |
|    11025 Hz | $2b / $11 |
|    22050 Hz | $56 / $22 |
|    44100 Hz | $ac / $44 |
|    48000 Hz | $bb / $80 |

How it works: the samples only matter at the output sample rate of the mixer (48 kHz), so the rate is a phase
accumulator that runs on the mixer's 48 kHz strobe: each output sample adds the rate, and when the sum reaches
48000, 48000 is subtracted and the DMA takes its next sample. The rate is exact on average, and the result is the
same as with a timer on the main clock: at 8000 Hz each sample lasts exactly 6 output samples; at rates that do
not divide 48000, a sample lasts one output sample longer now and then (44100 Hz: 1 or 2).

With `AUDIO_INTERP=1` (Ultra-CPU 3.0A and 3.1A), the DMA sound goes in a straight line from the previous sample to
the current one instead, using the fraction in the phase accumulator (accumulator / 48000): linear interpolation.
This takes away most of the harsh images of the sample steps at low rates, and delays the sound by one sample.
It needs three multipliers (DSP48A1), which is why the LX9 boards do not have it.

The DMA samples change just after the mixer has taken them, so both channels of a stereo pair always reach the
mixer together. The last sample of a block is heard about one output sample (21 us) after the status shows the
end of the DMA.

Note: older FPGA versions had a sample period instead (54 MHz / (4 * (16 * R6/R7 + 1)), i.e. about 843750 Hz /
value, e.g. 105 for 8 kHz); programs written for them play much too slowly now.

## Data format

The data is byte-wide (8 bit), unsigned: $80 is the middle (silence), $00 the lowest and $ff the highest value.
Inside the FPGA, the byte becomes the high byte of a 16 bit signed value ($80 -> $0000, $ff -> $7f00,
$00 -> $8000).

Note: with the original output circuit of the boards, the analog output is not linear at the ends of the
range (about 10 to 220 is usable). See "Audio quality" in the board's README for the fix.

You can convert WAV or MP3 files using the "sox" utility like so:

sox input.wav -t raw -r 8000 -b 8 -e unsigned-integer output.raw

play -t raw -r 8000 -b 8 -e unsigned-integer simple-logo-149190.raw

Important are the options:
- -r 8000: data rate of 8000 Hz
- -t raw: raw output format
- -b 8: 8 bit format
- -e unsigned-integer: unsigned integer

## Stereo DMA

For stereo output using DMA, the data for both channels need to be interleaved. I.e. first byte channel 0, second byte channel 1. Both bytes of a pair are taken at the same time, so both channels change together.

Note that for stereo, CTRL.2 must be 1, and CTRL.3 must be zero

## Dual-Mono DMA

In this mode data is read from memory as mono data, i.e. one byte per time slot. However, the same data is sent to the DAC on both channels.

Note that for stereo, CTRL.2 must be 1, and CTRL.3 must be 1

## Interrupt 

When the DMA interrupt is enabled, the interrupt is triggered when the last byte of the defined DMA buffer has been read from memory into the 16 byte pipeline buffer. This enables the interrupt routine to re-set the data buffer address and size, and re-start the DMA with these values. So an uninterrupted data output can be achieved.

The interrupt routine re-starts the DMA by writing the control register with b0 (active) set. This write also clears the interrupt. The interrupt is triggered once per block (on the transition to "last byte fetched"), so a single write to the control register is enough; the routine is not entered a second time for the same block.

If the 16 byte buffer runs empty before the last byte has been fetched (e.g. if the interrupt routine re-starts too late), output pauses until new data arrives; the DMA only ends when the buffer is empty after the last fetch (and loop is not set).

## Mixer (register bank $fa)

The mixer volume registers are in register bank $fa of the system control ports: write $fa to $e800,
then the registers are at $e801-$e80f. To detect the mixer, write $fa to $e800 and read it back: builds
without the mixer keep the previous register bank.

| Address | Register | Reset |
|---|---|---|
| $e800 | register bank select, reads $fa | |
| $e801 | DMA sound volume, left (channel 0) | $80 |
| $e802 | DMA sound volume, right (channel 1) | $80 |
| $e803 | PET beeper volume, left (Ultra-CPU 3.0A/3.1A) | $80 |
| $e804 | PET beeper volume, right (Ultra-CPU 3.0A/3.1A) | $80 |
| $e805 | SID volume, left (future) | $80 |
| $e806 | SID volume, right (future) | $80 |
| $e807-$e80e | reserved, read as 0, write 0 | |
| $e80f | output stage (read only): 0 = MCP4802 (8 bit), 1 = MCP4822 (12 bit) | |

A volume is a factor of value / 128: $00 = off, $40 = 0.5, $80 = 1.0 (unity), $ff = 1.99.
Per output channel, the mixer adds up all sources times their volumes, and limits the result to the
16 bit range (it clips instead of wrapping around). So with all volumes at $80, a single source passes
unchanged; with more sources playing at full level at the same time, reduce their volumes to avoid clipping.

The beeper is a mono source; its two volumes set how much of it goes to each output channel.

The registers keep their values when another register bank is selected; they are reset to $80 only on reset.
A change takes effect with the next output sample.

## PET beeper

The PET makes its sound with the user port VIA ($e840, on the PET board): the shift register shifts a bit
pattern out on CB2, free running at the rate of timer 2 (ACR = $10); the pattern and the rate make the tone.
On the Ultra-CPU 3.0A and 3.1A (generic `USERPORT_VIA=1` in Top.vhd) the FPGA has a shadow copy of that VIA
(`cbmio/petio/via6522.vhd`, the same model as on the PET board). It is clocked with the bus phi2, and sees
every access of the CPU to $x840-$x84f with /IOSEL as on the bus, reads as well as writes (reads start the
shift register and clear flags). So its timers and shift register run in step with the real chip, and its
CB2 is the level on the real pin (high when CB2 is an input, as with the pull-up).

`AudioBeep.vhd` turns CB2 into a 16 bit sample for the mixer:

- CB2 changes at up to 500 kHz. Instead of taking one value per output sample (which would alias badly),
  it counts the main clock cycles CB2 is high during each 48 kHz output sample period, and gives the
  average level (box filter): -16384 .. +16384 for CB2 low .. high, i.e. a square wave at half scale.
- A DC blocker (first order high pass, about 30 Hz) takes the resting level away: CB2 stays high or low
  after a sound, depending on the program, and the output returns to 0 within about 50 ms, without a thump.

The mixer volumes are at $e803/$e804 of register bank $fa; $80 (after reset) gives the half scale square
wave. The real VIA's CB2 still goes to the user port of the PET board as before.

Not seen by the shadow VIA: accesses of another bus master to the VIA, and the external inputs of the real
chip (port B, CA1, CB1). They are high in the copy. This only matters for the shift register with an
external clock on CB1, or for timer 2 counting pulses on PB6, which are not used for sound.

Simulation: `sim/beep/run_isim.sh` (tones of 500 Hz, 1 kHz and 4 kHz, sound off, CB2 as manual output).

## Output stage

The output stage is selected when the FPGA is built, with the `AUDIO_DAC` generic (set in the board's
`.tcl` and `.xise` files, "Generics, Parameters"):

- `AUDIO_DAC=0`: MCP4802 (all boards so far). The 16 bit samples are reduced to 8 bit with TPDF dither
  (triangular noise of +-1 LSB) and rounding. Dither makes the quantization error independent of the
  signal, so quiet or volume-scaled sounds do not get distorted, at the cost of a slightly higher
  noise floor. When a channel's input has not changed for 1024 samples (about 21 ms, e.g. silence, or
  the last value after the DMA ended), the dither is switched off for that channel, so that silence is silent.
  Unchanged 8 bit samples at volume $80 come out with exactly their 8 bit value.
- `AUDIO_DAC=1`: MCP4822 (12 bit), same, with 12 bit samples.
- `AUDIO_DAC=2`: reserved for an I2S DAC (e.g. PCM5102A) on the same four pins.

The DAC is used with gain 1x (2.048 V full scale from its internal reference). Gain 2x would need 4.096 V,
more than the 3.3 V supply. SPI runs at 6.75 MHz (54 MHz / 8), mode 0; one stereo sample takes about 5.5 us.

Two options for the MCP48x2 stage. They need logic that the LX9 boards have no room for, so they are
only set for the LX25 boards (ultracpu30a, ultracpu31a), together with `AUDIO_INTERP=1` (interpolation of
the DMA sound, see "Sample rate" above):

- `AUDIO_DROOP=n`: treble lift. The DAC holds each sample for a full sample period, which rolls off the
  treble (sin(x)/x: -0.6 dB at 10 kHz, -2.6 dB at 20 kHz); an RC filter after the DAC adds to that. A 3 tap
  filter, y(n) = x(n-1) + a * (2 x(n-1) - x(n) - x(n-2)) with a = n / 256, makes up for it:

  | Board output | `AUDIO_DROOP` | Response to 20 kHz |
  |---|---|---|
  | no RC filter (ultracpu30a, 31a) | 21 | within +-0.4 dB (without: -2.6 dB) |
  | 1 k / 4.7 nF (MCP4822 board) | 33 | within +-0.6 dB (without: -3.9 dB) |

  Gain is 1 at DC and rises to 1 + 4a (1.33 at 21) at 24 kHz, so treble near full scale saturates; normal
  audio has little energy there. The filter delays by one sample. 0 = off (default).
- `AUDIO_SOFT=1`: soft start. The MCP48x2 starts in shutdown, so the output coupling capacitor is
  charged to 0 V, and the first sample at the middle of the range would be a loud click. Instead, the
  first 32768 samples after configuration (0.68 s) ramp the output from 0 to the middle; the sound is
  muted meanwhile. A reset does not restart the ramp, since the output is already at the middle then.

## Implementation notes

- The buffer is filled through memory slots (see `TIMING.md`). One DMA request can be granted two memory slots, because the slot for the next cycle is chosen before the request is withdrawn. The DMA engine therefore only requests a new byte while at least two buffer entries are free.
- The DMA engine, mixer and output stage run on the main clock (54 MHz); the register interfaces run on phi2. The "DMA done" and "last byte fetched" signals are re-sampled on the rising edge of phi2 before they are used by the registers and the interrupt. Direct writes ($e83c/$e83d) are passed to the main clock domain with a toggle per write, which is synchronized.
- The mixer uses one multiplier (DSP48A1) for all products, 12 clock cycles per output sample.
- The 48 kHz sample clock comes from a phase accumulator (add 480, wrap at 540000 per 54 MHz clock), so other main clock or output rates can be set with the mixer's generics. At 54 MHz it is simply every 1125th clock.
- Stereo DMA: both bytes of a sample pair are taken from the buffer before the output changes, so both channels always change together.
- Stopping the DMA (writing 0 to b0 of the control register) now also resets the buffer read pointer; before, a stopped and re-started DMA could play stale bytes.
- The testbench `sim/audio/tb_audio.vhd` checks the audio path (run `sim/audio/run_isim.sh`, ISim from ISE 14.7).



