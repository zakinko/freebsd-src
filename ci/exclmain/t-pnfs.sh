#!/bin/sh
# t-pnfs.sh LABEL: a pNFS service in one VM.  A pNFS nfsd cannot run in a
# jail ("A pNFS nfsd cannot run in a jail", 2026-12-17), so the MDS is the
# host's nfsd and the DS a vnet jail with its own nfsd; the client is the
# host as well, although pnfsserver(4) wants it to be a separate system.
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
mkdir -p $J/ds /data0 /xp
# The DS root must not see the host's mount of the DS itself: with a
# nullfs of / as its root the DS nfsd waited on the vnode of that NFS
# mount (2026-12-18).  So the root is a tmpfs with the system read-only
# in it.
mount -t tmpfs tmpfs $J/ds
for d in bin sbin lib libexec usr etc; do
	mkdir -p $J/ds/$d; mount -t nullfs -o ro /$d $J/ds/$d
done
mkdir -p $J/ds/var/run $J/ds/var/db $J/ds/var/log $J/ds/tmp $J/ds/dev $J/ds/dsd
mount -t tmpfs tmpfs $J/ds/dsd
i=0; while [ $i -lt 20 ]; do mkdir $J/ds/dsd/ds$i; i=$((i + 1)); done
chmod 700 $J/ds/dsd $J/ds/dsd/ds*
zfs create -o mountpoint=/xp pn/xp
set +x
area /xp/a "$GRP"
set -x
e1=$(ifconfig epair create); e1=${e1%a}
ifconfig ${e1}a inet 10.9.2.1/24 up
jail -c name=ds path=$J/ds host.hostname=ds vnet vnet.interface=${e1}b \
    allow.nfsd enforce_statfs=1 mount.devfs devfs_ruleset=4 persist
jexec ds ifconfig lo0 127.0.0.1/8 up
jexec ds ifconfig ${e1}b inet 10.9.2.2/24 up
printf 'V4: /dsd -sec=sys\n/dsd -maproot=root -network 10.9.2.0/24\n' >/etc/exports.ds
jexec ds sh -c 'syslogd -s -P /var/run/syslog.pid -f /dev/null; rpcbind && mountd /etc/exports.ds && nfsd -t -n 4'
sleep 2
jexec ds sockstat -4 -l | grep -w 2049
timeout 60 mount -t nfs -o nfsv4,minorversion=2,soft,retrans=2 10.9.2.2:/ /data0
ls -la /data0 | head -4
printf 'V4: / -sec=sys\n/xp -maproot=root 127.0.0.1\n' >/etc/exports
sysctl vfs.nfsd.enable_stringtouid=1 vfs.nfs.enable_uidtostring=1 vfs.nfsd.server_max_nfsvers=4 vfs.nfsd.server_min_nfsvers=4
sysrc nfsv4_server_enable=YES nfs_server_flags='-t -n 4 -p 10.9.2.2:/data0'
service nfsd onestart
sleep 3
sockstat -4 -l | grep -w 2049
ps -axo pid,jid,command | grep -E '[n]fsd|[m]ountd'
rpcinfo -p 127.0.0.1
for q in $(pgrep -j none nfsd); do procstat -kk $q | cut -c1-200; done
sysctl vfs.nfsd.server_max_nfsvers vfs.nfsd.server_min_nfsvers vfs.nfsd.pnfsmirror 2>&1
dmesg | tail -15
grep -E 'nfsd|mountd|pNFS' /var/log/messages | tail -10
service nfscbd onestart || nfscbd
tail -8 /var/log/messages
tcpdump -i lo0 -s 0 -w $O/out/pnfs-$L.pcap tcp port 2049 >/dev/null 2>&1 &
p=$!
tcpdump -i ${e1}a -s 0 -w $O/out/pnfs-ds-$L.pcap tcp port 2049 >/dev/null 2>&1 &
p2=$!
sleep 2
mkdir -p /mnt/p
set +x
for v in 1 2; do
	echo "##### pNFS, NFSv4.$v"
	mount -t nfs -o nfsv4,minorversion=$v,pnfs 127.0.0.1:/xp /mnt/p &
	mp=$!; n=0
	while kill -0 $mp 2>/dev/null && [ $n -lt 40 ]; do sleep 1; n=$((n + 1)); done
	if kill -0 $mp 2>/dev/null; then
		echo "    mount still waiting after 40s"
		procstat -kk $mp | cut -c1-220
		echo "    DS jail:"
		for q in $(pgrep -j ds nfsd); do procstat -kk $q | sed 1d | cut -c1-220; done
		jexec ds sockstat -4 | grep -w 2049
		sockstat -4 | grep 10.9.2
		for q in $(pgrep -j none nfsd) $(pgrep nfscbd); do procstat -kk $q | sed 1d | cut -c1-220; done
		kill -9 $mp
		continue
	fi
	wait $mp || continue
	nfsstat -m | grep -A1 /mnt/p
	as m1 "mktemp /mnt/p/a/n$v.XXXXXX"
	for f in /xp/a/n$v.*; do
		[ -e $f ] || continue
		stat -f '    mode %Sp owner %Su:%Sg' $f
		getfacl -q $f | sed 's/^/    /'
	done
	as m1 "sh -c 'echo data > /mnt/p/a/w$v'"
	umount /mnt/p
done
echo "--- data files on the DS"
find $J/ds/dsd -type f | head
echo "--- client layout statistics"
nfsstat -c -E 2>/dev/null | grep -i -A2 'layout' | head -8
tail -8 /var/log/messages
set -x
sleep 1; kill $p $p2; wait $p $p2 2>/dev/null
service nfscbd onestop
service nfsd onestop; service mountd onestop
umount -f /data0
jail -r ds
umount -f $J/ds/dev $J/ds/dsd
for d in bin sbin lib libexec usr etc; do umount -f $J/ds/$d; done
umount -f $J/ds
zfs destroy -r pn/xp; zpool destroy pn
ifconfig ${e1}a destroy
rm -f /etc/exports.ds
sysrc -x nfs_server_flags nfsv4_server_enable
