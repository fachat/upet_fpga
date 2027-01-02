#!/bin/bash
# Runs tb_beep (via6522 CB2 into AudioBeep) with ISim (ISE 14.7). Work files go to a temporary directory.
# Usage: sim/beep/run_isim.sh [workdir]
set -e
HERE=$(cd $(dirname $0); pwd)
V=$HERE/../../vhdl
P=$HERE/../../cbmio/petio
W=${1:-$(mktemp -d)}
set --	# settings64.sh reads the script arguments
. /opt/Xilinx/14.7/ISE_DS/settings64.sh > /dev/null
mkdir -p $W
cd $W
# ISim compiles generated C code with /usr/bin/gcc (fixed path); gcc 14 and
# newer reject it (implicit declarations are errors). GCC_EXEC_PREFIX points
# gcc to a tree where cc1 is a wrapper that adds -fpermissive; everything else
# links to the real gcc files.
GM=$(gcc -dumpmachine)
GV=$(gcc -dumpversion)
CC1=$(gcc -print-prog-name=cc1)
GX=$W/gccx
rm -rf $GX
mkdir -p $GX/libexec/gcc/$GM/$GV $GX/a/b/$GM
for f in $(dirname $CC1)/*; do ln -s $f $GX/libexec/gcc/$GM/$GV/; done
rm $GX/libexec/gcc/$GM/$GV/cc1
printf '#!/bin/sh\nexec %s "$@" -fpermissive -w\n' $CC1 > $GX/libexec/gcc/$GM/$GV/cc1
chmod +x $GX/libexec/gcc/$GM/$GV/cc1
ln -s $(dirname $(gcc -print-libgcc-file-name)) $GX/a/b/$GM/$GV
export GCC_EXEC_PREFIX=$GX/a/b/
cat > tb_beep.prj <<PRJ
vhdl work "$V/AudioBeep.vhd"
vhdl work "$P/via6522_tmr_a.vhd"
vhdl work "$P/via6522_tmr_b.vhd"
vhdl work "$P/via6522_ser.vhd"
vhdl work "$P/via6522.vhd"
vhdl work "$HERE/tb_beep.vhd"
PRJ
# QDIV=54 (the real 54 MHz qclk) in the environment runs the slow version
fuse -intstyle silent -incremental -prj tb_beep.prj -o tb_beep.exe work.tb_beep ${QDIV:+-generic_top "QDIV=$QDIV"}
echo "run all" > run.tcl
echo "quit" >> run.tcl
for x in tb_beep; do
	echo "== $x"
	./$x.exe -tclbatch run.tcl | grep -v '^ *$' | grep -iv 'ISim\|Copyright\|Time resolution\|Simulator is doing'
done
