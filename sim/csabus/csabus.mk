# CS/A bus of the Ultra-CPU 3.1a: the whole 3.1a design with models of the bus
# transceivers, a CPU bus-cycle model and a bus board with one register.
#
#   make -f csabus.mk test      build and run
#   make -f csabus.mk wave      also writes out/csabus.ghw for GTKWave
#
# Needs the cbmio repository ("make clone" in the fpga folder).

GHDL      ?= ghdl
GHDLFLAGS  = --std=08 --ieee=synopsys -fexplicit -frelaxed
ROOT      := ../..
V         := $(ROOT)/vhdl
OUT       := out
TB        := tb_csabus

SRC = $(V)/ClockVGA13M.vhd $(V)/MapperPET.vhd $(V)/palette_bram.vhd $(V)/SPI.vhd \
      $(V)/Sprite.vhd $(V)/SpriteEngine.vhd $(V)/VideoHBorder.vhd $(V)/VideoVBorder.vhd \
      $(V)/VideoVGACanvas54m.vhd $(V)/VideoColorVGA.vhd $(V)/AudioDma.vhd $(V)/AudioMixer.vhd $(V)/AudioOutMCP48.vhd $(V)/HalPcg.vhd $(V)/EF936xFont.vhd $(V)/EF936x.vhd $(V)/Top.vhd \
      $(V)/TmdsEncoder.vhd $(V)/HdmiPhy_generic.vhd $(V)/HdmiConverter.vhd \
      $(ROOT)/cbmio/petio/pca9665_master.vhd $(V)/tca9548a.vhd \
      $(V)/ShellUCPU31a.vhd tb_csabus.vhd

RUNFLAGS = --stop-time=60ms --assert-level=failure --ieee-asserts=disable

.PHONY: all test wave clean

all: test

$(OUT)/work-obj08.cf: $(SRC)
	@mkdir -p $(OUT)
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(OUT) $(SRC)
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(OUT) $(TB)

test: $(OUT)/work-obj08.cf
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT) $(TB) $(RUNFLAGS) 2>&1 | tee $(OUT)/csabus.log
	@grep -q "CSABUS TEST PASSED" $(OUT)/csabus.log

wave: $(OUT)/work-obj08.cf
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT) $(TB) $(RUNFLAGS) --wave=$(OUT)/csabus.ghw

clean:
	rm -rf $(OUT)
