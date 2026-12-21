#!/usr/bin/env python3
# Log in as root on the serial console of a fresh FreeBSD VM image (root
# has no password there) and let the given key in over ssh.
import socket, sys, time
sock, log, key = sys.argv[1], sys.argv[2], sys.argv[3]
s = socket.socket(socket.AF_UNIX); s.connect(sock); s.settimeout(1)
out = open(log, 'ab'); buf = b''
def wait(pat, limit):
    global buf
    end = time.time() + limit
    while time.time() < end:
        try:
            d = s.recv(4096)
        except socket.timeout:
            continue
        out.write(d); out.flush(); buf += d
        if pat in buf:
            buf = b''; return
    sys.exit('console: no %r' % pat)
wait(b'login:', 600)
s.sendall(b'root\r'); wait(b'# ', 60)
for c in ['mkdir -p -m 700 /root/.ssh',
          'echo "%s" > /root/.ssh/authorized_keys' % key,
          'echo "PermitRootLogin prohibit-password" >> /etc/ssh/sshd_config',
          'sysrc sshd_enable=YES growfs_enable=YES', 'service sshd start', 'exit']:
    s.sendall(c.encode() + b'\r'); time.sleep(2)
