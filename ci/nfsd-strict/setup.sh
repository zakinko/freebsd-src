#!/bin/sh
set -e
cc -O -Wall -o /var/tmp/probe "$(dirname "$0")/probe.c"
kldload -n zfs
truncate -s 512m /var/tmp/p.img
zpool create tp /var/tmp/p.img
zfs create -o aclmode=passthrough -o aclinherit=passthrough tp/e
chmod 1777 /tp/e
pw useradd u1 -u 2001 -m; pw useradd u2 -u 2002 -m
printf '/tp/e -alldirs -maproot=root\nV4: / -sec=sys\n' > /etc/exports
sysrc -q rpcbind_enable=YES nfs_server_enable=YES nfsv4_server_enable=YES nfsuserd_enable=YES mountd_enable=YES zfs_enable=YES
service rpcbind start; service nfsuserd start; service mountd start; service nfsd start
sysctl vfs.nfs.nfs_directio_enable=1
echo 'vfs.nfs.nfs_directio_enable=1' >> /etc/sysctl.conf
