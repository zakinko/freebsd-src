#!/bin/sh
# reboot.sh KERNEL: boot /boot/KERNEL next.  The caller waits for sshd.
sysrc -f /boot/loader.conf kernel="$1" || exit 1
service nfsd onestop >/dev/null 2>&1
service mountd onestop >/dev/null 2>&1
if [ -x /var/tmp/or/bin/zpool ]; then
	LD_LIBRARY_PATH=/var/tmp/or/lib /var/tmp/or/bin/zpool export -a
else
	zpool export -a
fi 2>/dev/null
nohup sh -c 'sleep 2; shutdown -r now' >/dev/null 2>&1 &
