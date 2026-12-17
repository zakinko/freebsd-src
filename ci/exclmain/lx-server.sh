#!/bin/sh
# lx-server.sh: on the runner, a Linux knfsd exporting a directory with an
# inherited (default) ACL, on OpenZFS where the runner's kernel has it,
# otherwise on ext4.
set -x
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    nfs-kernel-server zfsutils-linux acl tshark >/dev/null
uname -r
if ! sudo modprobe zfs; then
	sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
	    "linux-modules-extra-$(uname -r)" >/dev/null
	sudo modprobe zfs
fi
sudo groupadd -g 2000 orusers; sudo groupadd -g 3000 proj
sudo useradd -u 2001 -g orusers -G proj m1
sudo mkdir -p /lx
if lsmod | grep -qw zfs; then
	modinfo zfs | grep -E '^version'
	sudo truncate -s 256m /var/tmp/lx.img
	sudo zpool create -f -m /lx lx /var/tmp/lx.img
	sudo zfs create -o acltype=posixacl -o xattr=sa lx/d
	zfs get -H acltype,xattr,aclinherit lx/d
else
	echo "no zfs module: ext4"
	sudo truncate -s 256m /var/tmp/lx.img
	sudo mkfs.ext4 -q /var/tmp/lx.img
	sudo mkdir -p /lx/d; sudo mount -o loop /var/tmp/lx.img /lx/d
fi
df -T /lx/d
sudo mkdir /lx/d/a; sudo chown root:proj /lx/d/a; sudo chmod 770 /lx/d/a
sudo setfacl -m g:proj:rwx,d:u::rwx,d:g::rwx,d:g:proj:rwx,d:m::rwx,d:o::--- /lx/d/a
getfacl -p /lx/d/a
echo '/lx/d 127.0.0.1(rw,insecure,no_root_squash,no_subtree_check,fsid=101)' |
    sudo tee /etc/exports
sudo exportfs -ra
sudo systemctl restart nfs-server
sudo cat /proc/fs/nfsd/versions; echo
echo "--- mkstemp on the server itself"
sudo -u m1 mktemp /lx/d/a/l.XXXXXX
sudo sh -c 'stat -c "%A %U:%G %n" /lx/d/a/l.*; getfacl -p /lx/d/a/l.*'
