#!/bin/sh
# build.sh SRC: in the VM, with the compiler of the release it runs.  Builds
# four kernels with the ZFS module from the tree, and, where the release's
# make can, setfacl, getfacl, zpool and zfs of the tree:
#	/boot/kernel.or	the tree: the client with the change
#	/boot/kernel.so	the files under /var/tmp/or/srvonly in place of the
#			tree's: the client before the change
#	/boot/kernel.go	kernel.or with the client sending GUARDED4 for an
#			exclusive create, as it does on a persistent session
#	/boot/kernel.gs	kernel.so, likewise
# Nothing of the release is replaced; the tools go to /var/tmp/or.
set -eu
S=$1
O=/var/tmp/or
J=$(sysctl -n hw.ncpu)
mkdir -p $O/bin $O/lib $O/out $O/obj/acl
uname -a
df -h / | tail -1
cc --version | head -1

tools() {
	I=$O/inc
	mkdir -p $I/sys
	cp $S/sys/sys/acl.h $I/sys/acl.h
	P=$S/lib/libc/posix1e
	for f in $P/acl_*.c $S/sys/kern/subr_acl_nfs4.c; do
		b=$(basename $f .c)
		[ $b = acl_compat ] && continue
		cc -O2 -D_ACL_PRIVATE -I$I -I$S/lib/libc/include -I$P -c $f \
		    -o $O/obj/acl/$b.o || return 1
	done
	rm -f $O/obj/libacl.a
	ar rcs $O/obj/libacl.a $O/obj/acl/*.o
	cc -O2 -I$I -o $O/bin/setfacl $S/bin/setfacl/*.c $O/obj/libacl.a &&
	cc -O2 -I$I -o $O/bin/getfacl $S/bin/getfacl/*.c $O/obj/libacl.a ||
	    return 1
	M="make -j$J WITHOUT_TESTS=yes WITHOUT_MAN=yes WITHOUT_DEBUG_FILES=yes"
	for l in libspl libzfs; do
		(cd $S/cddl/lib/$l && $M >$O/out/$l.log 2>&1) ||
		    { tail -20 $O/out/$l.log; return 1; }
	done
	L=$(cd $S/cddl/lib/libzfs && make -V .OBJDIR)
	cp $L/libzfs.so.* $O/lib/
	for p in zpool zfs; do
		(cd $S/cddl/sbin/$p && $M LDFLAGS=-L$L >$O/out/$p.log 2>&1) ||
		    { tail -20 $O/out/$p.log; return 1; }
		cp "$(cd $S/cddl/sbin/$p && make -V .OBJDIR)/$p" $O/bin/
	done
}
echo "=== setfacl, getfacl, zpool, zfs of the tree"
if ! tools; then
	echo "the tools of the tree did not build; the release's are used"
	find /var/tmp/or/bin /var/tmp/or/lib -type f -delete
fi
ls -l $O/bin $O/lib

echo "=== kernels"
cat >$S/sys/amd64/conf/EXCLMAIN <<C
include GENERIC
ident EXCLMAIN
options INVARIANTS
options INVARIANT_SUPPORT
makeoptions MODULES_OVERRIDE="zfs nullfs if_epair if_bridge tmpfs"
C
(cd $S/sys/amd64/conf && config EXCLMAIN)
K=$S/sys/amd64/compile/EXCLMAIN
KM="make -j$J DEBUG="
R=$S/sys/fs/nfsclient/nfs_clrpcops.c
kbuild() {
	date
	(cd $K && $KM >$O/out/kernel-$1.log 2>&1) || {
		grep -n -E 'error:|\*\*\* ' $O/out/kernel-$1.log | head -40
		tail -30 $O/out/kernel-$1.log; exit 1; }
	(cd $K && $KM KODIR=/boot/kernel.$1 install >>$O/out/kinstall.log 2>&1) ||
	    { tail -30 $O/out/kinstall.log; exit 1; }
}
# Persistent sessions are offered by neither FreeBSD's nfsd nor Linux's,
# so the GUARDED4 branch is taken by force.
guarded() {
	cp $R $O/obj/clrpcops.c
	sed -i '' 's|if (NFSHASSESSPERSIST(nmp)) {|if (1) {	/* test: GUARDED4 */|' $R
	[ "$(grep -c 'test: GUARDED4' $R)" = 2 ] || { echo "guarded: not 2"; exit 1; }
	kbuild $1
	cp $O/obj/clrpcops.c $R; touch $R
}
kbuild or
guarded go
(cd $O/srvonly && find . -type f) >$O/obj/swapped
tar -C $S -cf $O/obj/full.tar -T $O/obj/swapped
tar -C $O/srvonly -cf - . | tar -C $S -xmf -
cat $O/obj/swapped
kbuild so
guarded gs
tar -C $S -xf $O/obj/full.tar
(cd $S && xargs touch) <$O/obj/swapped
sha256 /boot/kernel/kernel /boot/kernel.??/kernel
