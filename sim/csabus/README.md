# CS/A bus test (Ultra-CPU 3.1a)

GHDL test of the CS/A bus of the Ultra-CPU 3.1a with the board as the bus master,
and of giving the bus to another bus master with /BBE. It runs the whole
design (`vhdl/ShellUCPU31a.vhd`) with models of the bus transceivers IC16, IC17 and IC20-22
as they are connected on the board, a bus-cycle model of the 65816, and a bus board with one register
at $e8f0.

```bash
make clone                 # once, in the fpga folder: gets cbmio
cd sim/csabus
make -f csabus.mk test     # about 5 minutes
make -f csabus.mk wave     # also writes out/csabus.ghw
```

The exit status is non-zero if the test fails. It checks:

- the hardware information in register bank 0
- at each of the four CPU speeds ($e803 = 0-3): writing and reading the register of the bus board, also
  directly after each other and mixed with accesses to registers in the FPGA
- the bus board sees exactly the expected number of writes and reads
- no two drivers work against each other for 6 ns or longer, on either side of the transceivers
- the data direction does not change while the data transceiver is enabled
- `ba_dir` does not change while one of IC17 and IC20-22 is enabled
- CPU speed at 1, 2 and 4 MHz with 0-4 internal cycles between the memory accesses, with and without hiding the
  internal cycles ($e803 bit 7). Read data must be driven until phi2 falls in all speed modes
- another bus master takes the bus about 700 times, at different times relative to the clocks, while the CPU
  uses the bus and the registers in the FPGA: no access of the CPU gets lost or happens twice, the bus is
  free for the other bus master, the control signals from the bus arrive at the FPGA, and are never open while
  PHI2 is high. PHI2 keeps running, and is not shortened for the other bus master
- RAM accesses of the other bus master through the window in register bank $fb, with 10 different windows at each CPU
  speed: reads and writes go to the right RAM, address and byte lane, exactly one fast RAM access per bus cycle in the
  window, none for cycles outside of the window or without /MEMSEL, RAM and bus timing. The CPU uses the fast RAM, the
  video RAM, registers, I2C, and the bus board at the same time, and always gets its own data. Also when the other bus
  master leaves the bus directly after a write
- video RAM: RDY has 200 ns of setup time, and does not change at the end of a cycle. Reads directly after a write, a
  write in each bus cycle, and all sprites on (32 RAM slots in a row for the video logic). At the end, the complete
  video RAM is compared with the expected contents
- register accesses of the other bus master with /IOSEL, while the CPU uses the RAM, the I2C registers and the bus: reads and
  writes of the control, DAC, video, SPI and I2C registers, in all register banks. Auto-increment and pointer registers show
  that each access is done exactly once. No RAM is accessed, and the FPGA does not answer at the address of the bus board, at
  other addresses, or with bit 2 of $e805 = 0
- RDY in accesses of the CPU: the bus board pulls RDY low for 0-3 cycles, 113 ns before PHI2 goes low, and has the
  right data only in the last cycle. Each access must be done exactly once, also when another bus master gets the
  bus in between
- RDY pulled low by another board while the other bus master has the bus does not stop the CPU
- while the bus is away for longer, registers in the FPGA (including I2C) still work, and an access to the bus waits
- short pulses on /BBE do no harm
- `rdyout` is only 0 while another bus master has the bus

The other bus master in the test keeps to the rules in the README.md of the FPGA ("Other bus masters on the
CS/A bus").

The transceivers keep the last level of an open line, like the capacitance of the real lines. Reading
from the bus needs this: PHI2 of the bus falls 37 ns before phi2 of the CPU. This is the same on the 3.0a.
