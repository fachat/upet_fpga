# Test of the EF9365 / EF9366 drawing engine (vhdl/EF936x.vhd)
#
#   make -f ef936x.mk test      all of the following
#   make -f ef936x.mk unit      the engine alone, against a reference model, with
#                               512k and with 1M video RAM
#   make -f ef936x.mk system    the whole Ulti-PET 1.3 design; writes out/frame.png
#   make -f ef936x.mk hsg       the HSG card emulation in the whole design; writes out/hsg*.png
#   make -f ef936x.mk wave      system, also writes out/ef936x.ghw for GTKWave

GHDL      ?= ghdl
GHDLFLAGS  = --std=08 --ieee=synopsys -fexplicit -frelaxed
ROOT      := ../..
V         := $(ROOT)/vhdl
OUT       := out

SRC = $(V)/ClockVGA13M.vhd $(V)/MapperPET.vhd $(V)/palette_bram.vhd $(V)/SPI.vhd \
      $(V)/Sprite.vhd $(V)/SpriteEngine.vhd $(V)/VideoHBorder.vhd $(V)/VideoVBorder.vhd \
      $(V)/VideoVGACanvas54m.vhd $(V)/VideoColorVGA.vhd $(V)/AudioDma.vhd $(V)/AudioMixer.vhd $(V)/AudioOutMCP48.vhd $(V)/HalPcg.vhd \
      $(V)/EF936xFont.vhd $(V)/EF936x.vhd $(V)/Top.vhd \
      $(V)/ShellUltra.vhd tb_ef936x.vhd tb_ef936x_sys.vhd tb_hsg.vhd

RUNFLAGS = --stop-time=2000ms --assert-level=failure --ieee-asserts=disable

.PHONY: all test unit system hsg wave clean

all: test

test: unit system hsg

$(OUT)/work-obj08.cf: $(SRC)
	@mkdir -p $(OUT)
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(OUT) $(SRC)

unit: $(OUT)/work-obj08.cf
	$(GHDL) --elab-run $(GHDLFLAGS) --workdir=$(OUT) tb_ef936x $(RUNFLAGS) 2>&1 | tee $(OUT)/unit.log
	@grep -q "EF936X TEST PASSED" $(OUT)/unit.log
	$(GHDL) --elab-run $(GHDLFLAGS) --workdir=$(OUT) tb_ef936x -gEXT_RAM="'1'" $(RUNFLAGS) 2>&1 | tee $(OUT)/unit1m.log
	@grep -q "EF936X TEST PASSED" $(OUT)/unit1m.log

system: $(OUT)/work-obj08.cf
	$(GHDL) --elab-run $(GHDLFLAGS) --workdir=$(OUT) tb_ef936x_sys $(RUNFLAGS) 2>&1 | tee $(OUT)/system.log
	@grep -q "EF936X SYSTEM TEST PASSED" $(OUT)/system.log
	-python3 frame2png.py $(OUT)/frame.ppm $(OUT)/frame.png

hsg: $(OUT)/hsg0.log $(OUT)/hsg1.log $(OUT)/hsg2.log
	@for i in 0 1 2; do grep -q "HSG TEST PASSED" $(OUT)/hsg$$i.log || exit 1; done
	-for i in $(OUT)/hsg*.ppm; do python3 frame2png.py $$i $${i%.ppm}.png; done

$(OUT)/hsg%.log: $(OUT)/work-obj08.cf
	$(GHDL) --elab-run $(GHDLFLAGS) --workdir=$(OUT) tb_hsg -gRUN=$* $(RUNFLAGS) > $@ 2>&1; grep -v warning $@ | grep "ps:"

wave: $(OUT)/work-obj08.cf
	$(GHDL) --elab-run $(GHDLFLAGS) --workdir=$(OUT) tb_ef936x_sys $(RUNFLAGS) --wave=$(OUT)/ef936x.ghw

clean:
	rm -rf $(OUT)
