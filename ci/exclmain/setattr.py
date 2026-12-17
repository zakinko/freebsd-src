#!/usr/bin/env python3
# setattr.py PCAP PORT: print each NFSv4 COMPOUND call carrying SETATTR,
# with the attribute bitmap and, for mode/time_*_set, the values.
import struct, sys

NAMES = {33: "mode", 48: "time_access_set", 54: "time_modify_set",
         4: "size", 36: "owner", 37: "owner_group", 12: "acl"}

def pcap(path):
    d = open(path, "rb").read()
    le = d[:4] == b"\xd4\xc3\xb2\xa1"
    e = "<" if le else ">"
    off = 24
    while off + 16 <= len(d):
        _, _, incl, _ = struct.unpack(e + "IIII", d[off:off + 16])
        yield d[off + 16:off + 16 + incl]
        off += 16 + incl

def tcp_payload(fr, port):
    # loopback (4-byte family) or ethernet
    if fr[:4] in (b"\x02\x00\x00\x00", b"\x00\x00\x00\x02"):
        ip = fr[4:]
    elif fr[12:14] == b"\x08\x00":
        ip = fr[14:]
    else:
        return None
    if ip[0] >> 4 != 4 or ip[9] != 6:
        return None
    ihl = (ip[0] & 15) * 4
    t = ip[ihl:]
    dp = struct.unpack(">H", t[2:4])[0]
    if dp != port:
        return None
    return t[(t[12] >> 4) * 4:]

def u32(b, o):
    return struct.unpack(">I", b[o:o + 4])[0], o + 4

def opaque(b, o):
    n, o = u32(b, o)
    return b[o:o + n], o + ((n + 3) & ~3)

def bitmap(b, o):
    n, o = u32(b, o)
    bits = []
    for i in range(n):
        w, o = u32(b, o)
        bits += [i * 32 + j for j in range(32) if w >> j & 1]
    return bits, o

def main(path, port):
    for n, fr in enumerate(pcap(path), 1):
        p = tcp_payload(fr, port)
        if not p or len(p) < 48:
            continue
        b = p[4:]          # record mark
        try:
            xid, o = u32(b, 0)
            mt, o = u32(b, o)
            if mt != 0:
                continue
            o += 12        # rpcvers, prog, vers
            proc, o = u32(b, o)
            if proc != 1:
                continue
            for _ in range(2):
                o += 4
                _, o = opaque(b, o)
            _, o = opaque(b, o)            # tag
            minor, o = u32(b, o)
            nops, o = u32(b, o)
            for _ in range(nops):
                op, o = u32(b, o)
                if op == 53:
                    o += 32
                elif op == 22:
                    _, o = opaque(b, o)
                elif op == 9:
                    _, o = bitmap(b, o)
                elif op == 34:
                    o += 16
                    bits, o = bitmap(b, o)
                    vals, o = opaque(b, o)
                    s = []
                    v = 0
                    for a in bits:
                        if a == 33:
                            s.append("mode=%o" % struct.unpack(">I", vals[v:v + 4])[0]); v += 4
                        elif a in (48, 54):
                            how = struct.unpack(">I", vals[v:v + 4])[0]; v += 4
                            if how == 1:
                                sec = struct.unpack(">q", vals[v:v + 8])[0]; v += 12
                                s.append("%s=client:%d" % (NAMES[a], sec))
                            else:
                                s.append("%s=server" % NAMES[a])
                        else:
                            s.append(NAMES.get(a, str(a)))
                    print("frame %d v4.%d SETATTR %s" % (n, minor, " ".join(s)))
                    break
                else:
                    break
        except Exception:
            continue

main(sys.argv[1], int(sys.argv[2]))
