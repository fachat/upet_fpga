#!/bin/bash

# pass the install path: without an argument, the sourced script sees
# this script's own arguments (e.g. -f) and takes them as the path
. /opt/Xilinx/14.7/ISE_DS/settings64.sh /opt/Xilinx/14.7/ISE_DS

# Each run of a .tcl script is a full build, as the build date is part of the
# design. So only run it when one of its files is newer than the .bit file.
# Use "rebuild.sh -f" to build all.
needs_build() {
	bit=`ls $dir/*.bit 2>/dev/null | head -1`
	test -n "$bit" || return 0
	for f in $i `sed -n 's/^ *xfile add "\(.*\)"/\1/p' $i`; do
		if test $f -nt $bit; then
			echo "$dir: $f has changed"
			return 0
		fi
	done
	return 1
}

for i in *.tcl; do 

	dir=`basename $i .tcl`

	# rebuild the .bit file
	if test "$1" = "-f" || needs_build; then
		xtclsh $i run_process
	fi

	# rebuild the .bin file

	echo "DIR: $dir"
	ls $dir/*.bit 

	if test $dir/*.bit -nt $dir.bin ; then 
		echo "make it"
		promgen -spi -p bin -w -u 0 $dir/*.bit -o $dir.bin
	fi;
done;

