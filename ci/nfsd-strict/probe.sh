#!/bin/sh
# Run probe as the owner (u1) and a non-owner given the same rights by
# the ACL (u2), over NFSv3 and NFSv4, with the given export options.
# Usage: probe.sh label [export options]
label=$1; shift
cat > /etc/exports <<EOX
/tp/e -alldirs -maproot=root $*
V4: / -sec=sys
EOX
service mountd reload >/dev/null; sleep 1
mkdir -p /m3 /m4
mount -t nfs -o nfsv3 localhost:/tp/e /m3
mount -t nfs -o nfsv4 localhost:/tp/e /m4
for m in m3 m4; do
  for who in u1 u2; do
    f=/tp/e/$m-$who
    rm -f $f; printf 'hello\n' > $f; chown u1 $f
    setfacl -b $f; chmod 600 $f
    setfacl -m user:u2:rwxpaRAWcCos::allow $f
    sd=/var/tmp/sync-$m-$who; rm -rf $sd; mkdir -m 777 $sd
    su -m $who -c "/var/tmp/probe /$m/$m-$who $sd" > /var/tmp/out-$m-$who 2>&1 &
    pid=$!
    i=0; while [ ! -e $sd/ready ] && [ $i -lt 1800 ]; do sleep 0.1; i=$((i+1)); done
    [ -e $sd/ready ] || { echo "$label $m $who: probe did not open"; cat /var/tmp/out-$m-$who; continue; }
    setfacl -b $f; chmod 000 $f
    touch $sd/go; wait $pid || true
    v=v3; [ $m = m4 ] && v=v4
    w=owner; [ $who = u2 ] && w=non-owner
    sed "s/^/$label $v $w /" /var/tmp/out-$m-$who
  done
done
[ -x /var/tmp/probe-create ] || cc -O -Wall -o /var/tmp/probe-create "$(dirname "$0")/create.c"
for m in m3 m4; do
  v=v3; [ $m = m4 ] && v=v4
  rm -f /tp/e/c-$m
  su -m u1 -c "/var/tmp/probe-create /$m/c-$m" 2>&1 | sed "s/^/$label $v owner-ro /"
done
umount -f /m3 /m4
