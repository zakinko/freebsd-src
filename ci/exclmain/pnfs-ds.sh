#!/bin/sh
# pnfs-ds.sh: on the client VM, its own nfsd as the pNFS DS, a plain
# NFSv4 server.  The MDS reaches it through the runner's ssh forward, so
# the connections come from 127.0.0.1 and from no reserved port.
service nfsd onestop >/dev/null 2>&1; service mountd onestop >/dev/null 2>&1
mkdir -p /dsd
mount | grep -q ' /dsd ' || mount -t tmpfs tmpfs /dsd
i=0; while [ $i -lt 20 ]; do mkdir -p /dsd/ds$i; i=$((i + 1)); done
chmod 700 /dsd /dsd/ds*
printf 'V4: /dsd -sec=sys\n/dsd -maproot=root 127.0.0.1\n' >/etc/exports
sysrc nfsv4_server_enable=YES nfs_server_flags='-t -n 4' >/dev/null
sysctl vfs.nfsd.enable_stringtouid=1 vfs.nfs.enable_uidtostring=1
service nfsd onestart
sysctl vfs.nfsd.nfs_privport=0
sockstat -4 -l | grep -w 2049
