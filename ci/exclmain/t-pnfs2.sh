#!/bin/sh
# t-pnfs2.sh LABEL: on the client VM, mkstemp through a pnfs mount of the
# MDS (the second VM, through the runner's forward on 12051).
. /var/tmp/or/ci/lib.sh
built
sysctl vfs.nfs.enable_uidtostring=1 >/dev/null
hostname freebsd.test
service nfscbd onestart >/dev/null 2>&1 || nfscbd
mkdir -p /mnt/p
tcpdump -i vtnet0 -s 0 -w $O/out/pnfs2-$1.pcap tcp port 12051 >/dev/null 2>&1 &
p=$!
sleep 2
for v in 1 2; do
	echo "##### pNFS, NFSv4.$v"
	timeout 60 mount -t nfs -o nfsv4,minorversion=$v,pnfs,port=12051 192.168.122.2:/xp /mnt/p ||
	    { echo "    mount failed"; continue; }
	nfsstat -m | grep -A1 /mnt/p | tail -1 | tr , '\n' | grep -E 'pnfs|minorversion'
	as m1 "mktemp /mnt/p/a/n$v.XXXXXX"
	as m1 "sh -c 'echo data > /mnt/p/a/w$v'"
	umount /mnt/p
done
echo "--- client: the RPCs of the pNFS paths"
nfsstat -c -E | grep -A1 -E 'OpenLayout|LayoutGet'
echo "--- data files on the DS"
find /dsd -type f | head
sleep 1; kill $p; wait $p 2>/dev/null
service nfscbd onestop >/dev/null 2>&1
