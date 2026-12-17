#!/bin/sh
# t-excl.sh [built]: what an exclusive create (mkstemp) makes of the mode
# and of an inherited ACL, on ZFS itself and through the NFSv4.1 client of
# the same kernel.  Run by the release's kernel and by the built one.
. /var/tmp/or/ci/lib.sh
[ "${1:-}" = built ] && built
proof
P=$O/pool
mkdir -p $P /mnt/x
rm -f $P/xcl.img; truncate -s 256m $P/xcl.img
zpool create -f -m /xcl xcl $P/xcl.img || exit 1
zfs create -o aclinherit=passthrough -o aclmode=passthrough xcl/s
zfs create xcl/d
zfs create -o aclmode=restricted xcl/r
chmod 755 /xcl
area /xcl/s/stock "$GRP"
area /xcl/d/stock "$GRP"
area /xcl/r/stock "$GRP"
[ "${1:-}" = built ] && area /xcl/s/or "$ORI,$GRP"
sh /var/tmp/or/ci/nfs-server.sh /xcl/s /xcl/d /xcl/r 2>&1 | grep -E 'probe|^[0-9]'
show() { stat -f '    mode %Sp owner %Su:%Sg' $1; getfacl -q $1 | sed 's/^/    /'; }
for v in 1 0; do
	for ds in s d r; do
		mount -t nfs -o nfsv4,minorversion=$v 127.0.0.1:/xcl/$ds /mnt/x ||
		    continue
		for a in stock or; do
			[ -d /xcl/$ds/$a ] || continue
			echo "##### xcl/$ds/$a, NFSv4.$v"
			rm -f /xcl/$ds/$a/l.* /xcl/$ds/$a/n.*
			as m1 "mktemp /xcl/$ds/$a/l.XXXXXX"
			for f in /xcl/$ds/$a/l.*; do [ -e $f ] && show $f; done
			as m1 "mktemp /mnt/x/$a/n.XXXXXX"
			for f in /xcl/$ds/$a/n.*; do [ -e $f ] && show $f; done
			# What an editor does next, where the create failed.
			fresh /mnt/x/$a/f
			as m1 "vim -u NONE -i NONE -es -c 'normal Ax' -c wq /mnt/x/$a/f"
			echo "    content: $(tr '\n' '|' </xcl/$ds/$a/f)"
			PIPE=1 as m1 "vim -u NONE -i NONE -es -c 'normal Ay' -c wq /mnt/x/$a/f"
			echo "    content: $(tr '\n' '|' </xcl/$ds/$a/f)"
		done
		umount /mnt/x
	done
done
service nfsd onestop >/dev/null 2>&1; service mountd onestop >/dev/null 2>&1
zpool destroy xcl
