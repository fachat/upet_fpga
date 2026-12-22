# Self-checking test bench for vhdl/SPI.vhd
#
#   make -f spi.mk test                       run the test bench
#   make -f spi.mk test DUT=path/to/SPI.vhd   run it against another SPI.vhd
#   make -f spi.mk wave                       also write out/spi.ghw for GTKWave

GHDL      ?= ghdl
GHDLFLAGS  = --std=08 --ieee=synopsys -fexplicit -frelaxed --workdir=$(OUT)
ROOT      := ../..
OUT       := out
TB        := tb_spi
DUT       ?= $(ROOT)/vhdl/SPI.vhd

SRC = $(DUT) tb_spi.vhd

.PHONY: all build test wave clean

all: test

build:
	@mkdir -p $(OUT)
	$(GHDL) -a $(GHDLFLAGS) $(SRC)
	$(GHDL) -e $(GHDLFLAGS) $(TB)

test: build
	$(GHDL) -r $(GHDLFLAGS) $(TB) --assert-level=failure --ieee-asserts=disable

wave: build
	$(GHDL) -r $(GHDLFLAGS) $(TB) --assert-level=failure --ieee-asserts=disable \
		--wave=$(OUT)/spi.ghw

clean:
	rm -rf $(OUT) $(TB) *.cf
