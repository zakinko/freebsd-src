#!/bin/sh
# boot.sh KERNEL: from the runner, reboot the VM into /boot/KERNEL, wait
# for it, and fail unless that is the kernel it came up with.
ssh freebsd "sh /var/tmp/or/ci/reboot.sh $1" || true
sleep 40
i=0
b=
while [ $i -lt 60 ]; do
	b=$(ssh -o ConnectTimeout=5 freebsd 'sysctl -n kern.bootfile' \
	    2>/dev/null) && break
	i=$((i + 1)); sleep 5
done
echo "bootfile $b"
ssh freebsd 'uname -v; uptime'
[ "$b" = "/boot/$1/kernel" ]
