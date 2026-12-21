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
	    -drive file=seed.iso,media=cdrom -serial file:serial.log -daemonize -pidfile qemu.pid
}
case $1 in
boot)
	xz -T0 -dc img/$IMG > vm.qcow2
	qemu-img resize vm.qcow2 +40G
	ssh-keygen -q -t ed25519 -N '' -f key
	# NoCloud seed for nuageinit: let the key in as root.
	mkdir -p seed
	printf 'instance-id: nfsd-strict\nlocal-hostname: fbsd\n' > seed/meta-data
	{
		echo '#cloud-config'
		echo 'ssh_authorized_keys:'
		echo "  - $(cat key.pub)"
		echo 'runcmd:'
		echo '  - mkdir -p -m 700 /root/.ssh'
		echo "  - echo '$(cat key.pub)' > /root/.ssh/authorized_keys"
		echo "  - echo 'PermitRootLogin prohibit-password' >> /etc/ssh/sshd_config"
		echo '  - service sshd restart'
	} > seed/user-data
	genisoimage -quiet -o seed.iso -V cidata -J -r seed
	start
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
	    { make installkernel KERNCONF=GENERIC >/var/tmp/ik.log 2>&1 || { tail -40 /var/tmp/ik.log; exit 1; }; } &&
	    ls /usr/obj/usr/src/*/sys/GENERIC/kernel && sha256 -q /usr/obj/usr/src/*/sys/GENERIC/kernel /boot/kernel/kernel'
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
