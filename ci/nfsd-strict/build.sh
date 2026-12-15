#!/bin/sh
# Build the running release's kernel and mountd with the change applied.
set -e
diff=$(pwd)/$1
rel=$(freebsd-version -k | sed 's/-p[0-9]*$//')
fetch -q -o /var/tmp/src.txz https://download.freebsd.org/releases/amd64/$rel/src.txz
tar -C / -xf /var/tmp/src.txz
cd /usr/src
patch -f -p1 -F0 -E -i "$diff" </dev/null
cp sys/sys/mount.h /usr/include/sys/mount.h
make -C usr.sbin/mountd all install >/var/tmp/md.log 2>&1 || { tail -50 /var/tmp/md.log; exit 1; }
echo "mountd: $(strings /usr/sbin/mountd | grep -c '^strictaccess$') strictaccess"
cd sys/amd64/conf && config GENERIC
cd ../compile/GENERIC
make -j$(sysctl -n hw.ncpu) MODULES_OVERRIDE= >/var/tmp/bk.log 2>&1 || { tail -60 /var/tmp/bk.log; exit 1; }
ls -l kernel
cp /boot/kernel/kernel /boot/kernel/kernel.orig
install -m 555 kernel /boot/kernel/kernel
sha256 -q /boot/kernel/kernel
