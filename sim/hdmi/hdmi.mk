# Self-checking test bench for the HDMI output (vhdl/HdmiConverter.vhd,
# vhdl/TmdsEncoder.vhd and one of the two HdmiPhy versions)
#
#   make -f hdmi.mk test        generic PHY (vhdl/HdmiPhy_generic.vhd), plain GHDL
#   make -f hdmi.mk test-s6     Spartan-6 PHY (vhdl/HdmiPhy_s6.vhd) with the
#                               Xilinx UNISIM models from the ISE installation
#   make -f hdmi.mk wave        generic PHY, also writes out/hdmi.ghw for GTKWave
#   make -f hdmi.mk XILINX=/path/to/ISE test-s6    other ISE location

GHDL      ?= ghdl
GHDLFLAGS  = --std=08 --ieee=synopsys -fexplicit -frelaxed
PYTHON    ?= python3
ROOT      := ../..
OUT       := out
TB        := tb_hdmi
XILINX    ?= /opt/Xilinx/14.7/ISE_DS/ISE
UNISIM_SRC = $(XILINX)/vhdl/src/unisims
UNISIM_LIB = $(OUT)/unisim

COMMON = $(ROOT)/vhdl/TmdsEncoder.vhd
CONV   = $(ROOT)/vhdl/HdmiConverter.vhd tb_hdmi.vhd

.PHONY: all test test-s6 wave unisim clean

all: test

test:
	@mkdir -p $(OUT)/gen
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(OUT)/gen $(COMMON) $(ROOT)/vhdl/HdmiPhy_generic.vhd $(CONV)
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(OUT)/gen $(TB)
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT)/gen $(TB) -gGEN_CLOCKS=true -gOUT_DIR=$(OUT)/gen/ \
		--assert-level=error --ieee-asserts=disable
	$(PYTHON) check_hdmi.py $(OUT)/gen

wave:
	@mkdir -p $(OUT)/gen
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(OUT)/gen $(COMMON) $(ROOT)/vhdl/HdmiPhy_generic.vhd $(CONV)
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(OUT)/gen $(TB)
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT)/gen $(TB) -gGEN_CLOCKS=true -gOUT_DIR=$(OUT)/gen/ \
		--assert-level=error --ieee-asserts=disable --wave=$(OUT)/hdmi.ghw
	$(PYTHON) check_hdmi.py $(OUT)/gen

# The UNISIM models need two types from the IEEE VITAL packages, which some
# GHDL builds (e.g. Ubuntu's) leave out; vital_stub.vhd provides just those,
# and unisim_VPKG is patched to use it. Only the primitives used are compiled.
unisim: $(UNISIM_LIB)/unisim-obj08.cf

$(UNISIM_LIB)/unisim-obj08.cf:
	@test -d $(UNISIM_SRC) || { echo "UNISIM sources not found in $(UNISIM_SRC); set XILINX=..."; exit 1; }
	@mkdir -p $(UNISIM_LIB)
	sed -e 's/^use IEEE.VITAL_Timing.all;/use work.vital_stub.all;/' \
	    -e 's/^use IEEE.VITAL_Primitives.all;//' \
	    $(UNISIM_SRC)/unisim_VPKG.vhd > $(UNISIM_LIB)/unisim_VPKG_stub.vhd
	$(GHDL) -a $(GHDLFLAGS) --work=unisim --workdir=$(UNISIM_LIB) vital_stub.vhd \
		$(UNISIM_LIB)/unisim_VPKG_stub.vhd $(UNISIM_SRC)/unisim_VCOMP.vhd \
		$(UNISIM_SRC)/primitive/BUFG.vhd $(UNISIM_SRC)/primitive/ODDR2.vhd \
		$(UNISIM_SRC)/primitive/PLL_ADV.vhd $(UNISIM_SRC)/primitive/PLL_BASE.vhd

test-s6: unisim
	@mkdir -p $(OUT)/s6
	$(GHDL) -a $(GHDLFLAGS) --workdir=$(OUT)/s6 -P$(UNISIM_LIB) $(COMMON) $(ROOT)/vhdl/HdmiPhy_s6.vhd $(CONV)
	$(GHDL) -e $(GHDLFLAGS) --workdir=$(OUT)/s6 -P$(UNISIM_LIB) $(TB)
	$(GHDL) -r $(GHDLFLAGS) --workdir=$(OUT)/s6 -P$(UNISIM_LIB) $(TB) -gGEN_CLOCKS=false -gOUT_DIR=$(OUT)/s6/ \
		--stop-time=300us --assert-level=error --ieee-asserts=disable
	$(PYTHON) check_hdmi.py $(OUT)/s6

clean:
	rm -rf $(OUT) $(TB) *.cf
