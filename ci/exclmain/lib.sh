# Shared by the measuring scripts; sourced.  The users and the tools come
# from users.sh, the built pieces from build.sh.
O=/var/tmp/or
export TERM=vt100
cd /var/tmp || exit 1
# A panic has to reboot the VM, not wait at a debugger prompt.
sysctl debug.debugger_on_panic=0 >/dev/null 2>&1

GRP='g:proj:rwxpDdaARWcs:fd:allow'	# members: all but write_acl, write_owner
GRPFULL='g:proj:full_set:fd:allow'	# members: everything
ORI='owner_rights@:c:fd:allow'		# the owner: read_acl only, inherited

# Use what build.sh built instead of the release's setfacl, getfacl, zpool
# and zfs.
built() {
	export PATH=$O/bin:$PATH
	export LD_LIBRARY_PATH=$O/lib
}

# Which kernel, module and tools the numbers below come from.
proof() {
	uname -v
	echo "bootfile $(sysctl -n kern.bootfile)"
	kldstat -q -m zfs || kldload zfs
	kldstat -v -n zfs.ko | grep -E 'zfs\.ko' | head -2
	for b in setfacl getfacl zpool zfs; do
		echo "$b: $(which $b) $(sha256 -q "$(which $b)" | cut -c1-12)"
	done
}

nproj() { getfacl -q "$1" 2>/dev/null | grep -c 'group:proj:'; }
nori() { getfacl -q "$1" 2>/dev/null | grep -c 'owner_rights@'; }

# hung PID: a command did not come back.  Show where its processes and
# the NFS threads sleep in the kernel, then kill the members' processes;
# nothing else runs as them in this VM.
hung() {
	echo "    HUNG after ${TMO:-60}s"
	for q in $(pgrep -U 2001,2002,2003) $(pgrep -S nfsd); do
		procstat -kk $q 2>/dev/null | sed 1d
	done | cut -c1-230 | head -30 | sed 's/^/    /'
	pkill -9 -U 2001,2002,2003
	sleep 1
}

# as USER COMMAND: run it, show rc and the first lines of output.
as() {
	if [ -n "${PIPE:-}" ]; then
		# The output goes down a pipe, as in $(...).
		su -m "$1" -c "$2" 2>&1 </dev/null | cat >$O/out/as.out &
	else
		su -m "$1" -c "$2" >$O/out/as.out 2>&1 </dev/null &
	fi
	p=$!; n=0
	while kill -0 $p 2>/dev/null; do
		n=$((n + 1))
		if [ $n -gt $((${TMO:-60} * 10)) ]; then hung $p; break; fi
		sleep 0.1
	done
	wait $p; r=$?
	# Down a pipe the status is cat's; only whether it came back counts.
	[ -z "${PIPE:-}" ] || r='-'
	echo "  rc=$r $1: $2" | cut -c1-120
	head -4 $O/out/as.out | sed 's/^/    out: /' | cut -c1-150
}

# state FILE [TRUTH]: mode, who can read and write, and the ACL as the
# server's own getfacl shows it (TRUTH, when FILE is seen through NFS).
state() {
	t=${2:-$1}
	if [ ! -e "$1" ]; then echo "  $1 is gone"; return; fi
	stat -f '  mode %Sp owner %Su:%Sg' "$1"
	for v in m1 m2 out; do
		timeout -k 2 20 su -m $v -c "cat $1" >/dev/null 2>&1 &&
		    r=r || r=-
		timeout -k 2 20 su -m $v -c "sh -c ': >> $1'" >/dev/null 2>&1 &&
		    w=w || w=-
		printf '  %s:%s%s' $v $r $w
	done
	echo "   named-proj=$(nproj "$t") owner_rights=$(nori "$t")"
	echo "  content: $(tr '\n' '|' <"$1" | cut -c1-40)"
}

fresh() {
	rm -f "$1"
	timeout -k 2 20 su -m m1 -c "umask 022; echo a > $1"
}

# The file every tool copies from, and a tar of it.
sources() {
	printf 'xx\n' > /var/tmp/src; chmod 644 /var/tmp/src
	touch -t 202601010000 /var/tmp/src
	(cd /var/tmp && rm -rf tt && mkdir tt && cp -p src tt/f &&
	    tar cf t.tar -C tt f)
}

# tools DIR LABEL [TRUTHDIR]: every action once, by the member who owns f,
# on a file made anew each time.
tools() {
	d=$1; f=$d/f; td=${3:-$d}; tf=$td/f
	echo; echo "##### $2 ($d)"
	sources
	try() { tu=$1; shift; fresh $f; as $tu "$*"; state $f $tf; }
	echo "--- f as created by m1"; fresh $f
	getfacl -q $tf | sed 's/^/    /'; state $f $tf
	try m1 "chmod 600 $f"
	try m1 "chmod 666 $f"
	try m1 "chmod 777 $f"
	try m2 "chmod 666 $f"
	try m1 "setfacl -m u:out:rw::allow $f"
	try m1 "setfacl -b $f"
	try m1 "chgrp solo $f"
	try m1 "sh -c 'echo 1 >> $f'"
	try m1 "cp /var/tmp/src $f"
	try m1 "cp -p /var/tmp/src $f"
	try m1 "install -m 640 /var/tmp/src $f"
	try m1 "install -S -m 640 /var/tmp/src $f"
	try m1 "tar -xpf /var/tmp/t.tar -C $d"
	try m1 "tar -xf /var/tmp/t.tar -C $d"
	try m1 "rsync -a /var/tmp/src $f"
	try m1 "rsync -rlt /var/tmp/src $f"
	try m1 "sh -c 'printf \"%%s/a/c/\\nwq\\n\" | ex -s $f'"
	try m1 "vim -u NONE -i NONE -es -c 'normal Ax' -c wq $f"
	try m1 "vim -u NONE -i NONE --cmd 'set backupcopy=no' -es -c 'normal Ay' -c wq $f"
	try m1 "sed -i '' s/a/b/ $f"
	try m1 "sh -c 'echo new > $d/t && mv $d/t $f'"
	try m2 "sh -c 'echo new > $d/t && mv $d/t $f'"
	echo "--- inheritance: a file and a directory by m1, a file in it by m2"
	rm -rf $d/n $d/sub
	as m1 "sh -c 'umask 022; echo n > $d/n; mkdir $d/sub'"
	as m2 "sh -c 'umask 022; echo s > $d/sub/s'"
	for x in n sub sub/s; do
		echo "  $d/$x"; getfacl -q $td/$x | sed 's/^/    /'
		[ -d $d/$x ] || state $d/$x $td/$x
	done
	echo "--- root: chmod 660, then setfacl"
	fresh $f; as root "chmod 660 $f"
	getfacl -q $tf | sed 's/^/    /'; state $f $tf
	as root "setfacl -m g:proj:rwxpDdaARWcs::allow,u:out:r::allow $f"
	getfacl -q $tf | sed 's/^/    /'; state $f $tf
}

# area DIR ACL: a directory of root:proj, mode 770, with the ACL added.
area() {
	mkdir -p $1; chown root:proj $1; chmod 770 $1
	setfacl -m "$2" $1; echo "  setfacl on $1 rc=$?"
	getfacl -q $1 | sed 's/^/    /'
}
