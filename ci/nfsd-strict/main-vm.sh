#!/bin/sh
# Run the strictaccess probe on a FreeBSD main snapshot VM (there are no
# dist sets for main, only VM images) under qemu/KVM.
# Usage: main-vm.sh boot | before | build <sha> | after
set -e
cd "$(dirname "$0")/../.."
S="ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -i key root@127.0.0.1"
waitssh() {
	i=0; until $S true 2>/dev/null; do i=$((i+1)); [ $i -lt 120 ] || exit 1; sleep 5; done
}
start() {
	qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 12288 -display none \
	    -drive file=vm.qcow2,if=virtio -nic user,model=virtio-net-pci,hostfwd=tcp::2222-:22 \
	    -serial unix:serial.sock,server,nowait -daemonize -pidfile qemu.pid
	sleep 2
	python3 ci/nfsd-strict/console.py serial.sock serial.log ${1:-}
}
case $1 in
boot)
	mkdir -p img
	[ -f img/$IMG ] || curl -fso img/$IMG https://download.freebsd.org/snapshots/VM-IMAGES/16.0-CURRENT/amd64/Latest/$IMG
	xz -dc img/$IMG > vm.raw
	qemu-img convert -O qcow2 vm.raw vm.qcow2 && rm vm.raw
	qemu-img resize vm.qcow2 +40G
	ssh-keygen -q -t ed25519 -N '' -f key
	start "$(cat key.pub)"
	waitssh
	$S 'service growfs onestart >/dev/null 2>&1 || true; df -h /; uname -a; cc --version | head -1'
	;;
build)
	$S "fetch -q -o /var/tmp/src.tgz https://codeload.github.com/$GITHUB_REPOSITORY/tar.gz/$2 &&
	    mkdir -p /usr/src && tar -C /usr/src --strip-components 1 -xzf /var/tmp/src.tgz && rm /var/tmp/src.tgz"
	$S 'cd /usr/src && cp sys/sys/mount.h /usr/include/sys/mount.h &&
	    { make -C usr.sbin/mountd all install >/var/tmp/md.log 2>&1 || { tail -50 /var/tmp/md.log; exit 1; }; } &&
	    echo "mountd: $(strings /usr/sbin/mountd | grep -c "^strictaccess$") strictaccess" &&
	    cp /boot/kernel/kernel /var/tmp/kernel.orig &&
	    { make -j5 buildkernel KERNCONF=GENERIC >/var/tmp/bk.log 2>&1 || { tail -60 /var/tmp/bk.log; exit 1; }; } &&
	    make installkernel KERNCONF=GENERIC >/var/tmp/ik.log 2>&1 &&
	    sha256 -q /usr/obj/usr/src/amd64.amd64/sys/GENERIC/kernel /boot/kernel/kernel'
	;;
before)
	$S 'mkdir -p /root/ci' && tar -C ci -cf - nfsd-strict | $S 'tar -C /root/ci -xf -'
	$S 'sysctl -n kern.version | head -1; cd /root/ci/nfsd-strict && sh setup.sh >/dev/null && sh probe.sh before'
	;;
after)
	$S 'shutdown -r now' || true
	sleep 20; waitssh
	$S 'sysctl -n kern.version | head -1; sha256 -q /boot/kernel/kernel;
	    cd /root/ci/nfsd-strict && sh probe.sh off && sh probe.sh on -strictaccess'
	;;
esac
