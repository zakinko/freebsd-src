#!/bin/sh
# pnfs2.sh LABEL: on the runner.  A pNFS service over two VMs: the MDS in
# a second VM (the release, started here once), the DS and the client in
# the VM with the kernel under test.  A pNFS nfsd cannot run in a jail, and
# a DS in a jail of the MDS's kernel deadlocked on the MDS's own mount of it
# (2026-12-18), hence two kernels.
if ! ssh -o ConnectTimeout=5 -o BatchMode=yes vma true 2>/dev/null; then
	[ -f anyvm.py ] || curl -fsSL -o anyvm.py https://raw.githubusercontent.com/anyvm-org/anyvm/v0.7.9/anyvm.py
	python3 anyvm.py --os freebsd --release 15.1 --ssh-name vma --ssh-port 10151 \
	    --mem 2048 --cpu 2 --data-dir "$HOME/anyvm-vma" -d >anyvm-vma.log 2>&1 ||
	    { tail -20 anyvm-vma.log; exit 1; }
	ssh -o ConnectTimeout=30 vma 'uname -a' || { tail -20 anyvm-vma.log; exit 1; }
	scp -q ci/exclmain/pnfs-mds.sh vma:/var/tmp/
	ssh vma 'sh /var/tmp/pnfs-mds.sh setup'
fi
ssh freebsd 'sh /var/tmp/or/ci/pnfs-ds.sh'
pkill -f -- '-L 12050:' ; pkill -f -- '-L 12051:'
ssh -f -N -o ExitOnForwardFailure=yes -L 12050:127.0.0.1:2049 freebsd
ssh -f -N -o ExitOnForwardFailure=yes -L 12051:127.0.0.1:2049 vma
sleep 2
ssh vma 'sh /var/tmp/pnfs-mds.sh start' || exit 1
ssh freebsd "sh /var/tmp/or/ci/t-pnfs2.sh $1"
echo "--- on the MDS"
ssh vma 'sh /var/tmp/pnfs-mds.sh show'
pkill -f -- '-L 12050:' ; pkill -f -- '-L 12051:'
