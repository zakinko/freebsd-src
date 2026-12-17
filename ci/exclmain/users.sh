#!/bin/sh
# The members and the tools the measurements use.  Once, on the first boot.
pw groupadd orusers -g 2000
pw groupadd proj -g 3000
pw groupadd solo -g 3001
pw useradd m1 -u 2001 -g orusers -G proj,solo -m -s /bin/sh
pw useradd m2 -u 2002 -g orusers -G proj -m -s /bin/sh
pw useradd out -u 2003 -g orusers -m -s /bin/sh
id m1; id m2; id out
env ASSUME_ALWAYS_YES=yes pkg install -y rsync vim perl5 >/var/tmp/or/out/pkg.log 2>&1 ||
    tail -5 /var/tmp/or/out/pkg.log
which rsync vim perl
