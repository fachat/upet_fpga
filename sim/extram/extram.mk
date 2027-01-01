# End-to-end test of the Ultra-CPU 3.0a extended RAM (banks $20-$2F):
# the whole 3.0a design (vhdl/ShellUCPU30a.vhd with the generic HDMI PHY),
# a 65816 bus-cycle model and models of the two 16 bit RAM chips.
#
#   make -f extram.mk test      build and run (about 10 s)
#   make -f extram.mk wave      also writes out/extram.ghw for GTKWave

GHDL      ?= ghdl
GHDLFLAGS  = --std=08 --ieee=synopsys -fexplicit -frelaxed
ROOT      := ../..
V         := $(ROOT)/vhdl
OUT       := out
TB        := tb_extram

SRC = $(V)/ClockVGA13M.vhd $(V)/MapperPET.vhd $(V)/palette_bram.vhd $(V)/SPI.vhd \
      $(V)/Sprite.vhd $(V)/SpriteEngine.vhd $(V)/VideoHBorder.vhd $(V)/VideoVBorder.vhd \
      $(V)/VideoVGACanvas54m.vhd $(V)/VideoColorVGA.vhd $(V)/AudioDma.vhd $(V)/AudioMixer.vhd $(V)/AudioOutMCP48.vhd $(V)/HalPcg.vhd $(V)/EF936xFont.vhd $(V)/EF936x.vhd $(V)/Top.vhd \
      $(V)/TmdsEncoder.vhd $(V)/HdmiPhy_generic.vhd $(V)/HdmiConverter.vhd \
      $(ROOT)/cbmio/petio/pca9665_master.vhd $(V)/tca9548a.vhd $(V)/ShellUCPU30a.vhd tb_extram.vhd

RUNFLAGS = --stop-time=20ms --assert-level=failure --ieee-asserts=disable

.PHONY: all test wave clean

all: test

$(OUT)/work-obj08.cf: $(SRC)
	@mkdir -p $(OUT)
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(OUT) $(SRC)
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(OUT) $(TB)

test: $(OUT)/work-obj08.cf
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT) $(TB) $(RUNFLAGS) 2>&1 | tee $(OUT)/extram.log
	@grep -q "EXTRAM TEST PASSED" $(OUT)/extram.log

wave: $(OUT)/work-obj08.cf
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT) $(TB) $(RUNFLAGS) --wave=$(OUT)/extram.ghw

clean:
	rm -rf $(OUT)
