#!/bin/sh
# pnfs-mds.sh setup|start: on the second VM, the pNFS MDS.  setup makes the
# members' groups and a ZFS area with an inheritable ACE; start mounts the
# DS (the client VM's nfsd, through the runner's forward on 12050) and
# starts nfsd -p.  The DS is named 127.0.0.1 so that a client on the DS's
# own machine reaches it there; nfsd always gives port 2049 in the layout.
case $1 in
setup)
	pw groupadd orusers -g 2000; pw groupadd proj -g 3000; pw groupadd solo -g 3001
	pw useradd m1 -u 2001 -g orusers -G proj,solo -s /bin/sh
	kldload -n zfs
	truncate -s 256m /var/tmp/pn.img
	zpool create -f -m none pn /var/tmp/pn.img
	zfs create -o mountpoint=/xp pn/xp
	mkdir /xp/a; chown root:proj /xp/a; chmod 770 /xp/a
	setfacl -m g:proj:rwxpDdaARWcs:fd:allow /xp/a
	getfacl -q /xp/a
	printf 'V4: / -sec=sys\n/xp -maproot=root 127.0.0.1\n' >/etc/exports
	sysrc nfsv4_server_enable=YES >/dev/null
	sysctl vfs.nfsd.enable_stringtouid=1 vfs.nfs.enable_uidtostring=1
	uname -v
	;;
start)
	service nfsd onestop >/dev/null 2>&1; service mountd onestop >/dev/null 2>&1
	umount -f /data0 2>/dev/null; mkdir -p /data0
	timeout 60 mount -t nfs -o nfsv4,minorversion=2,soft,retrans=2,port=12050 192.168.122.2:/ /data0 ||
	    { echo "DS mount failed"; exit 1; }
	ls /data0 | head -3
	sysrc nfs_server_flags='-t -n 4 -p 127.0.0.1:/data0' >/dev/null
	service nfsd onestart
	sysctl vfs.nfsd.nfs_privport=0
	sockstat -4 -l | grep -w 2049
	;;
show)
	for f in /xp/a/*; do
		[ -e "$f" ] || continue
		stat -f '    mode %Sp owner %Su:%Sg %N' "$f"; getfacl -q "$f" | sed 's/^/    /'
	done
	rm -f /xp/a/*
	;;
esac
