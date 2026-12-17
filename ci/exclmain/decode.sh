#!/bin/sh
# decode.sh PCAP...: on the runner, the OPEN and SETATTR of each exclusive
# create: createmode, the attributes sent, attrset in the reply, and any
# SETATTR that follows.
for f; do
	echo "===== $(basename $f)"
	tshark -r "$f" -d tcp.port==12049,rpc \
	    -Y 'nfs.opcode == 18 || nfs.opcode == 34 || nfs.opcode == 50' \
	    -T fields -e frame.number -e _ws.col.Info 2>/dev/null |
	    cut -c1-220 | head -80
	case $f in *pnfs*) tshark -r "$f" -Y nfs -T fields -e frame.number -e _ws.col.Info 2>/dev/null | cut -c1-200 | head -80;; esac
	echo "--- the OPEN calls and replies in full"
	tshark -r "$f" -d tcp.port==12049,rpc -Y 'nfs.opcode == 18' -O nfs \
	    2>/dev/null > "${f%.pcap}.open.txt"
	wc -l "${f%.pcap}.open.txt"
done
