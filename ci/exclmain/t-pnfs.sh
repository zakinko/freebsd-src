#!/bin/sh
# t-pnfs.sh LABEL: a pNFS service in one VM.  pnfsserver(4) wants the MDS,
# the DS and the client on separate systems, so the MDS and the DS are two
# vnet jails, each with its own nfsd, and the client is the host.  The jail
# roots are nullfs mounts of / with their own /var/run and /var/db.
. /var/tmp/or/ci/lib.sh
built
L=$1
J=/var/tmp/jr
set -x
hostname freebsd.test
service nfsd onestop; service mountd onestop
kldload -n if_epair
P=$O/pool; mkdir -p $P
rm -f $P/pn.img; truncate -s 256m $P/pn.img
zpool create -f -m none pn $P/pn.img || exit 1
for j in mds ds; do
	mkdir -p $J/$j
	mount -t nullfs / $J/$j
	mount -t tmpfs tmpfs $J/$j/var/run
	mount -t tmpfs tmpfs $J/$j/var/db
done
mkdir -p $J/mds/xp $J/mds/data0 $J/ds/dsd
zfs create -o mountpoint=$J/mds/xp pn/xp
mount -t tmpfs tmpfs $J/ds/dsd
i=0; while [ $i -lt 20 ]; do mkdir $J/ds/dsd/ds$i; i=$((i + 1)); done
chmod 700 $J/ds/dsd $J/ds/dsd/ds*
set +x
area $J/mds/xp/a "$GRP"
set -x
# No bridge: the host reaches each jail over its own epair, and the MDS
# reaches the DS only through the host's mount of it.
e0=$(ifconfig epair create); e0=${e0%a}
e1=$(ifconfig epair create); e1=${e1%a}
ifconfig ${e0}a inet 10.9.1.1/24 up
ifconfig ${e1}a inet 10.9.2.1/24 up
jail -c name=mds path=$J/mds host.hostname=mds vnet vnet.interface=${e0}b \
    allow.nfsd enforce_statfs=1 mount.devfs devfs_ruleset=4 persist
jail -c name=ds path=$J/ds host.hostname=ds vnet vnet.interface=${e1}b \
    allow.nfsd enforce_statfs=1 mount.devfs devfs_ruleset=4 persist
jexec mds ifconfig lo0 127.0.0.1/8 up
jexec mds ifconfig ${e0}b inet 10.9.1.2/24 up
jexec ds ifconfig lo0 127.0.0.1/8 up
jexec ds ifconfig ${e1}b inet 10.9.2.2/24 up
ping -c 1 -t 3 10.9.1.2; ping -c 1 -t 3 10.9.2.2
printf 'V4: /dsd -sec=sys\n/dsd -maproot=root -network 10.9.2.0/24\n' >/etc/exports.ds
printf 'V4: / -sec=sys\n/xp -maproot=root -network 10.9.1.0/24\n' >/etc/exports.mds
jexec ds sh -c 'syslogd -s -f /etc/syslog.conf -P /var/run/syslog.pid; rpcbind && mountd /etc/exports.ds && nfsd -u -t -n 4'
sleep 2
jexec ds sockstat -4 -l
timeout 60 mount -t nfs -o nfsv4,minorversion=2,soft,retrans=2 10.9.2.2:/ $J/mds/data0
ls -la $J/mds/data0 | head -4
jexec mds sh -c 'syslogd -s -f /etc/syslog.conf -P /var/run/syslog.pid; rpcbind && mountd /etc/exports.mds && nfsd -u -t -n 4 -p 10.9.2.2:/data0'
sleep 3
jexec mds sockstat -4 -l
jls
tail -30 /var/log/messages
ps -axo pid,jid,command | grep -E 'nfsd|mountd' | grep -v grep
service nfscbd onestart || nfscbd
tcpdump -i ${e0}a -s 0 -w $O/out/pnfs-$L.pcap >/dev/null 2>&1 &
p=$!
sleep 2
mkdir -p /mnt/p
jexec ds sockstat -4 -l; jexec mds sockstat -4 -l
set +x
for v in 1 2; do
	echo "##### pNFS, NFSv4.$v"
	timeout 60 mount -t nfs -o nfsv4,minorversion=$v,pnfs 10.9.1.2:/xp /mnt/p || continue
	nfsstat -m | grep -A1 /mnt/p
	as m1 "mktemp /mnt/p/a/n$v.XXXXXX"
	for f in $J/mds/xp/a/n$v.*; do
		[ -e $f ] || continue
		stat -f '    mode %Sp owner %Su:%Sg' $f
		getfacl -q $f | sed 's/^/    /'
	done
	as m1 "sh -c 'echo data > /mnt/p/a/w$v'"
	umount /mnt/p
done
echo "--- data files on the DS"
find $J/ds/dsd -type f | head
set -x
sleep 1; kill $p; wait $p 2>/dev/null
service nfscbd onestop
jail -r mds; umount -f $J/mds/data0; jail -r ds
umount -f $J/mds/dev $J/ds/dev 2>/dev/null
zfs destroy -r pn/xp; zpool destroy pn
for j in mds ds; do
	umount -f $J/$j/var/run; umount -f $J/$j/var/db
done
umount -f $J/ds/dsd
umount -f $J/mds; umount -f $J/ds
ifconfig ${e0}a destroy; ifconfig ${e1}a destroy
