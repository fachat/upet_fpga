#!/bin/bash
# Runs tb_audio with ISim (ISE 14.7). Work files go to a temporary directory.
# Usage: sim/audio/run_isim.sh [workdir]
set -e
HERE=$(cd $(dirname $0); pwd)
V=$HERE/../../vhdl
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
cat > tb_audio.prj <<PRJ
vhdl work "$V/AudioDma.vhd"
vhdl work "$V/AudioMixer.vhd"
vhdl work "$V/AudioOutMCP48.vhd"
vhdl work "$HERE/tb_audio.vhd"
PRJ
fuse -intstyle silent -incremental -prj tb_audio.prj -o tb_audio.exe work.tb_audio
fuse -intstyle silent -incremental -prj tb_audio.prj -o tb_audio_i.exe -generic_top "TB_INTERP=true" work.tb_audio
echo "run all" > run.tcl
echo "quit" >> run.tcl
for x in tb_audio tb_audio_i; do
	echo "== $x"
	./$x.exe -tclbatch run.tcl | grep -v '^ *$' | grep -iv 'ISim\|Copyright\|Time resolution\|Simulator is doing'
done
