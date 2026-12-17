#!/bin/sh
# t-lx.sh LABEL: mkstemp through this kernel's client on the Linux knfsd of
# the runner, reached through the ssh forward on port 12049.
. /var/tmp/or/ci/lib.sh
built
sysctl vfs.nfs.enable_uidtostring=1 >/dev/null
mkdir -p /mnt/l
tcpdump -i lo0 -s 0 -w $O/out/lx-$1.pcap tcp port 12049 >/dev/null 2>&1 &
p=$!
sleep 2
for v in 1 2 0; do
	echo "##### Linux knfsd, NFSv4.$v"
	mount -t nfs -o nfsv4,minorversion=$v,port=12049 127.0.0.1:/lx/d /mnt/l ||
	    continue
	as m1 "mktemp /mnt/l/a/n$v.XXXXXX"
	for f in /mnt/l/a/n$v.*; do
		[ -e $f ] && stat -f '    seen by the client: mode %Sp %Su:%Sg %N' $f
	done
	umount /mnt/l
done
sleep 1
kill $p; wait $p 2>/dev/null
