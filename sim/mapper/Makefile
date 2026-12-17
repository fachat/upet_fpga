# Self-checking test suite for vhdl/MapperPET.vhd
#
#   make -f mapper.mk test                 run all groups (200k random vectors)
#   make -f mapper.mk test VECTORS=20000   shorter random phase
#   make -f mapper.mk test SEED=42         different random sequence
#   make -f mapper.mk wave                 run and write out/mapper.ghw for GTKWave

GHDL      ?= ghdl
GHDLFLAGS  = --std=08 --ieee=synopsys -fexplicit -frelaxed --workdir=$(OUT)
ROOT      := ../..
OUT       := out
TB        := tb_mapper
VECTORS   ?= 200000
SEED      ?= 1
DUT       ?= $(ROOT)/vhdl/MapperPET.vhd

SRC = $(DUT) mapper_tb_pkg.vhd tb_mapper.vhd

.PHONY: all build test wave clean

all: test

build:
	@mkdir -p $(OUT)
	$(GHDL) -a $(GHDLFLAGS) $(SRC)
	$(GHDL) -e $(GHDLFLAGS) $(TB)

test: build
	$(GHDL) -r $(GHDLFLAGS) $(TB) -gRANDOM_VECTORS=$(VECTORS) -gSEED=$(SEED) \
		--assert-level=failure --ieee-asserts=disable

wave: build
	$(GHDL) -r $(GHDLFLAGS) $(TB) -gRANDOM_VECTORS=$(VECTORS) -gSEED=$(SEED) \
		--assert-level=failure --ieee-asserts=disable --wave=$(OUT)/mapper.ghw

clean:
	rm -rf $(OUT) $(TB) *.cf
