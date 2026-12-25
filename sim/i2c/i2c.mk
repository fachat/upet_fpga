# End-to-end test of the built-in I2C master ($e80c-$e80f) and I2C switch of the
# Ultra-CPU 3.0a: the whole 3.0a design with a CPU bus-cycle model and
# EDID-like I2C slaves on the four busses.
#
#   make -f i2c.mk test      build and run
#   make -f i2c.mk wave      also writes out/i2c.ghw for GTKWave
#
# Needs the cbmio repository ("make clone" in the fpga folder).

GHDL      ?= ghdl
GHDLFLAGS  = --std=08 --ieee=synopsys -fexplicit -frelaxed
ROOT      := ../..
V         := $(ROOT)/vhdl
OUT       := out
TB        := tb_i2c

SRC = $(V)/ClockVGA13M.vhd $(V)/MapperPET.vhd $(V)/palette_bram.vhd $(V)/SPI.vhd \
      $(V)/Sprite.vhd $(V)/SpriteEngine.vhd $(V)/VideoHBorder.vhd $(V)/VideoVBorder.vhd \
      $(V)/VideoVGACanvas54m.vhd $(V)/VideoColorVGA.vhd $(V)/DAC.vhd $(V)/Top.vhd \
      $(V)/TmdsEncoder.vhd $(V)/HdmiPhy_generic.vhd $(V)/HdmiConverter.vhd \
      $(ROOT)/cbmio/petio/pca9665_master.vhd $(V)/tca9548a.vhd \
      $(V)/ShellUCPU30a.vhd tb_i2c.vhd

RUNFLAGS = --stop-time=200ms --assert-level=failure --ieee-asserts=disable

.PHONY: all test wave clean

all: test

$(OUT)/work-obj08.cf: $(SRC)
	@mkdir -p $(OUT)
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(OUT) $(SRC)
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(OUT) $(TB)

test: $(OUT)/work-obj08.cf
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT) $(TB) $(RUNFLAGS) 2>&1 | tee $(OUT)/i2c.log
	@grep -q "I2C TEST PASSED" $(OUT)/i2c.log

wave: $(OUT)/work-obj08.cf
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT) $(TB) $(RUNFLAGS) --wave=$(OUT)/i2c.ghw

clean:
	rm -rf $(OUT)
