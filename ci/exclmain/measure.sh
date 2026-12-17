#!/bin/sh
# measure.sh LABEL: t-excl.sh with the NFS traffic on lo0 recorded.
O=/var/tmp/or
tcpdump -i lo0 -s 0 -w $O/out/excl-$1.pcap tcp port 2049 >/dev/null 2>&1 &
p=$!
sleep 2
sh $O/ci/t-excl.sh built
sleep 1
kill $p; wait $p 2>/dev/null
ls -l $O/out/excl-$1.pcap
