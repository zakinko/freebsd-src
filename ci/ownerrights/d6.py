#!/usr/bin/env python3
"""The rest of draft-ietf-nfsv4-acls-update-06 on the FreeBSD server: the
ACL_Choice attribute and the new errors (5.9, 5.3), an ACL of no ACEs
(5.2), the dacl and the sacl with their flags (5.10, 5.11, 8.2.3), the
mask bits from the mode (6.3), deletion (8.3.20), the new mask bits
(8.3.1), EXECUTE for READ (8.3.5), APPEND for each WRITE (8.3.6),
ACE4_IDENTIFIER_GROUP on a user and ACE4_INHERITED_ACE in the acl (8.4.1),
the who values (8.4.3), the mode from the ACL (10.5), aclmode=full and
OWNER_RIGHTS@ under chmod (10.7.1), ACL4_DEFAULTED (10.10).

From pynfs's nfs4.1 directory, with "ssh freebsd" reaching the server and
its port 2049 forwarded here:
    d6.py BASE
BASE is a directory on ZFS, as a path from the server's root, whose
dataset this script may change the properties of.  The lines are the
measurement; the last says how many were not as expected.
"""
import os, struct, subprocess, sys
import nfs_ops, nfs4client, nfs4lib
from xdrdef.nfs4_const import *
from xdrdef.nfs4_type import *
from rpc.security import AuthSys
from server41tests.environment import create_file, close_file, use_obj
op = nfs_ops.NFS4ops()

base = sys.argv[1].strip('/').encode().split(b'/')
XDACL = 95
nfs4lib.bitnum2packer[XDACL] = 'pack_fattr4_dacl'
nfs4lib.bitnum2unpacker[XDACL] = 'unpack_fattr4_dacl'
stamp = b'%d' % os.getpid()
ZFS = 'env LD_LIBRARY_PATH=/var/tmp/or/lib /var/tmp/or/bin/zfs'
GETFACL = '/var/tmp/or/bin/getfacl'
fails = 0

# ACL_Choice, nfs4acas (5.9.1), with a packer and an unpacker of its own.
def _unpack_acc(self):
    bits = self.unpack_array(self.unpack_uint)
    items = self.unpack_array(lambda: (self.unpack_uint(), self.unpack_uint()))
    return (bits, items, self.unpack_opaque())
def _pack_acc(self, v):
    self.pack_array(v[0], self.pack_uint)
    self.pack_array(v[1], lambda i: (self.pack_uint(i[0]), self.pack_uint(i[1])))
    self.pack_opaque(v[2])
nfs4lib.FancyNFS4Unpacker.unpack_fattr4_aclchoice = _unpack_acc
nfs4lib.FancyNFS4Packer.pack_fattr4_aclchoice = _pack_acc
def acc_number(n):
    nfs4lib.bitnum2unpacker[n] = 'unpack_fattr4_aclchoice'
    nfs4lib.bitnum2packer[n] = 'pack_fattr4_aclchoice'
ACC = 94
acc_number(ACC)
# The errors of 5.3 at their tentative numbers, for the reply to decode.
for k, v in ((10195, 'NFS4ERR_ACLST_POORFIT'), (10196, 'NFS4ERR_ACLST_NOFIT'),
             (10197, 'NFS4ERR_ACLST_TOOBIG'), (10198, 'NFS4ERR_ACLFT_TOOBIG')):
    nfsstat4[k] = v
# pynfs refuses a status it does not list; take any.
nfs4lib.FancyNFS4Unpacker.unpack_nfsstat4 = lambda self: self.unpack_int()
acc_number(93)

def name(st):
    return nfsstat4.get(st, st) if isinstance(st, int) and not isinstance(st, bool) else st
def t(what, got, want):
    global fails
    if not isinstance(want, list) or (want and isinstance(want[0], tuple)) or \
       (not want and isinstance(got, list)):
        want = [want]
    ok = got in want
    print('%s %s: got %s, want %s' % ('ok    ' if ok else 'FAILED', what,
          name(got), [name(w) for w in want]))
    sys.stdout.flush()
    fails += not ok
def note(s):
    print('note   ' + s)
    sys.stdout.flush()

def srv(cmd):
    r = subprocess.run(['ssh', '-o', 'LogLevel=ERROR', 'freebsd', cmd],
                       capture_output=True, text=True)
    return r.returncode, (r.stdout + r.stderr).strip()
def sysctl(k, v, refused=False):
    rc, out = srv('sysctl -w %s=%d' % (k, v))
    if rc != 0 and not refused:
        print('FAILED sysctl %s=%d: %s' % (k, v, out))
    return rc

def session(tag, uid, gid, gids):
    c = nfs4client.NFS4Client(b'127.0.0.1', 2049, 1)
    c.set_cred(AuthSys().init_cred(uid=uid, gid=gid, name=b'x', gids=gids))
    return c.new_client_session(b'd6-' + tag + stamp)
root = session(b'root', 0, 0, [])
m1 = session(b'm1', 2001, 2000, [3000, 3001])
m2 = session(b'm2', 2002, 2000, [3000])
out = session(b'out', 2003, 2000, [])
ZERO = stateid4(0, b'\0' * 12)

ALLOW, DENY = ACE4_ACCESS_ALLOWED_ACE_TYPE, ACE4_ACCESS_DENIED_ACE_TYPE
FD = ACE4_FILE_INHERIT_ACE | ACE4_DIRECTORY_INHERIT_ACE
IO = ACE4_INHERIT_ONLY_ACE
RD = ACE4_READ_DATA | ACE4_READ_ATTRIBUTES | ACE4_READ_ACL | ACE4_SYNCHRONIZE
RW = RD | ACE4_WRITE_DATA | ACE4_APPEND_DATA
ALL = 0x1f01ff
READ_EXT, WRITE_EXT, SACL_ACCESS = 0x00200000, 0x00400000, 0x00800000
def ace(who, mask=RD, flag=0, typ=ALLOW):
    return nfsace4(typ, flag, mask, who)
def key(e, noinh=False):
    f = e.flag & ~ACE4_INHERITED_ACE if noinh else e.flag
    return (e.type, f, e.access_mask, e.who)
def keys(l, noinh=False):
    return [key(e, noinh) for e in l] if isinstance(l, list) else l
def show(l):
    if not isinstance(l, list):
        return name(l)
    return '[' + ' '.join('%s%s%s:%x' % (e.who.decode(),
        '+I' if e.flag & ACE4_INHERITED_ACE else '',
        '/D' if e.type == DENY else '', e.access_mask) for e in l) + ']'
OWNALL = ace(b'OWNER@', ALL)
# What ZFS keeps of it on a file: no DELETE_CHILD.
OWNF = ace(b'OWNER@', ALL & ~ACE4_DELETE_CHILD)

def fh_of(path, s=None):
    r = (s or root).compound(use_obj(path) + [op.getfh()])
    return r.resarray[-1].object if r.status == NFS4_OK else None
def attrs(s, fh, alist):
    r = s.compound([op.putfh(fh), op.getattr(nfs4lib.list2bitmap(alist))])
    return r.status if r.status != NFS4_OK else r.resarray[-1].obj_attributes
def get(s, fh, attr):
    a = attrs(s, fh, [attr])
    if not isinstance(a, dict):
        return a
    v = a.get(attr)
    if v is None or attr == FATTR4_ACL:
        return v
    return v.na41_aces if attr in (FATTR4_DACL, FATTR4_SACL, XDACL) else v
def getflag(fh, attr=FATTR4_DACL):
    a = attrs(root, fh, [attr])
    return a[attr].na41_flag if isinstance(a, dict) and attr in a else a
def setattrs(s, fh, d):
    return s.compound([op.putfh(fh), op.setattr(ZERO, d)]).status
def put(s, fh, attr, aces, flag=0):
    v = aces if attr == FATTR4_ACL else nfsacl41(flag, aces)
    return setattrs(s, fh, {attr: v})
def truth(fh):
    sysctl('vfs.nfsd.xdacl', 1)
    v = get(root, fh, XDACL)
    sysctl('vfs.nfsd.xdacl', 0)
    return v
def store(fh, aces):
    sysctl('vfs.nfsd.xdacl', 1)
    st = put(root, fh, XDACL, aces)
    sysctl('vfs.nfsd.xdacl', 0)
    if st != NFS4_OK:
        t('store an ACL through the xdacl %s' % show(aces), st, NFS4_OK)
def getfacl(path):
    rc, o = srv('%s -q /%s' % (GETFACL, b'/'.join(path).decode()))
    for l in o.splitlines():
        print('         | ' + l.strip())

n = [0]
def newfile(d, s=None, mode=0o664, data=b''):
    n[0] += 1
    p = d + [b'f%s-%d' % (stamp, n[0])]
    s = s or root
    r = create_file(s, p[-1], path=p, attrs={FATTR4_MODE: mode},
                    mode=GUARDED4, verifier=b'12345678')
    if r.status != NFS4_OK:
        t('create %s' % p[-1].decode(), r.status, NFS4_OK)
        return p, None
    fh, sid = r.resarray[-1].object, r.resarray[-2].stateid
    if data:
        s.compound([op.putfh(fh), op.write(sid, 0, FILE_SYNC4, data)])
    close_file(s, fh, sid)
    return p, fh
def mkdir(p, mode=0o777, s=None, at=None):
    a = {FATTR4_MODE: mode} if at is None else at
    r = (s or root).compound(use_obj(p[:-1]) + [op.create(createtype4(NF4DIR),
                                                      p[-1], a)])
    if r.status != NFS4_OK:
        t('mkdir %s' % p[-1].decode(), r.status, NFS4_OK)
        return None
    return fh_of(p)
def open_fh(s, fh, access):
    ow = open_owner4(0, b'own' + stamp)
    r = s.compound([op.putfh(fh), op.open(0, access, OPEN4_SHARE_DENY_NONE, ow,
        openflag4(OPEN4_NOCREATE), open_claim4(CLAIM_FH))])
    if r.status != NFS4_OK:
        return r.status, None
    return NFS4_OK, r.resarray[-1].stateid
def remove(s, p):
    return s.compound(use_obj(p[:-1]) + [op.remove(p[-1])]).status
def exists(p):
    return root.compound(use_obj(p)).status

# A directory of its own on the exported dataset, whose aclmode this
# script changes and puts back.
rc, o = srv('uname -v | cut -c1-60; zfs list -H -o name /' + b'/'.join(base).decode())
print(o)
DS = o.splitlines()[-1].split()[0]
rc, o = srv('%s get -H -o value aclmode %s' % (ZFS, DS))
MODE0 = o.strip()
print('aclmode of %s: %s' % (DS, MODE0))
B = base + [b'd6-' + stamp]
mkdir(B)
rc, o = srv('sysctl vfs.nfsd.acl_choice vfs.nfsd.acl_choice_attr '
            'vfs.zfs.acl_trivial_old vfs.zfs.acl_delete_old '
            'vfs.zfs.acl_mode_old; zpool get -H feature@acl_owner_rights tank')
print(o)

# Each section, from a line of #s to the next, runs on its own: one that
# breaks is counted, and the rest still run.  The sections are read from
# this file and run from here on; the end of the file is never reached.
import traceback
MARK = '#' * 64
_src = open(__file__).read()
_src = _src[_src.index('\n' + MARK + ' ACL_Choice') + 1:_src.rindex('\n' + MARK + ' end')]
for _sec in _src.split('\n' + MARK)[0:]:
    try:
        exec(_sec if _sec.startswith(MARK) else MARK + _sec, globals())
    except Exception:
        traceback.print_exc()
        sys.stdout.flush()
        print('FAILED the section %s broke' % _sec.splitlines()[0].strip('# '))
        fails += 1
sysctl('vfs.nfsd.acl_choice', 0)
srv('%s set aclmode=%s %s' % (ZFS, MODE0, DS))
print('unexpected: %d' % fails)
sys.exit(0)

################################################################ ACL_Choice
print('##### 5.9 ACL_Choice')
D = B + [b'acc']
dfh = mkdir(D)
fh = newfile(D)[1]
def supp(fh):
    a = attrs(root, fh, [FATTR4_SUPPORTED_ATTRS])
    return nfs4lib.bitmap2list(a[FATTR4_SUPPORTED_ATTRS])
sysctl('vfs.nfsd.acl_choice', 0)
t('off: supported_attrs has 94', ACC in supp(fh), False)
t('off: supported_attrs has the dacl and the sacl',
  [x in supp(fh) for x in (FATTR4_DACL, FATTR4_SACL)], [[True, True]])
a = attrs(root, fh, [FATTR4_TYPE, ACC])
t('off: GETATTR of 94 gives nothing for it', sorted(a.keys()), [[FATTR4_TYPE]])
t('off: VERIFY of 94', root.compound([op.putfh(fh), op.verify({ACC: ([0], [], b'')})]).status,
  NFS4ERR_ATTRNOTSUPP)
sysctl('vfs.nfsd.acl_choice', 1)
t('on: supported_attrs has 94', ACC in supp(fh), True)
a = attrs(root, fh, [ACC])
v = a.get(ACC) if isinstance(a, dict) else a
t('on: GETATTR of 94 gives a value', v is not None and not isinstance(v, int), True)
BN = {'SEPFWX': 1, 'MBCA': 7, 'SMJUST3': 8, 'SMOLD': 9, 'SMFULL': 10,
      'AUTHWHO': 12, 'INHFULL': 14, 'RVINV': 16, 'OTHWHO': 17, 'SVTX': 18,
      'SVTXOLD': 19, 'CRWHO': 20, 'ORIGHTSWHO': 21}
def decode(v):
    bits, items, pool = v
    on = [k for k, b in sorted(BN.items(), key=lambda x: x[1])
          if bits and bits[0] & (1 << b)]
    words = struct.unpack('>%dI' % (len(pool) // 4), pool)
    def item(i):
        off, ln = items[i]
        return list(words[off // 4:(off + ln) // 4]) if ln else None
    return on, len(items), [item(i) for i in range(len(items))], bits
def acc(fh):
    a = attrs(root, fh, [ACC])
    return decode(a[ACC]) if isinstance(a, dict) and ACC in a else a
if isinstance(v, tuple):
    on, ni, it, bits = decode(v)
    print('note   aca_bits %s; ditems %s; pool %d bytes' % (on, v[1], len(v[2])))
    t('aca_bits, aclmode=%s, the switches as they come' % MODE0, on,
      [['SEPFWX', 'SMOLD', 'INHFULL', 'SVTX', 'CRWHO', 'ORIGHTSWHO']])
    t('aca_ditems: six', ni, 6)
    NEED = ACE4_READ_DATA | ACE4_WRITE_DATA | ACE4_EXECUTE
    t('INFMB acmi_dir', it[0][0:3], [[0x1f01ff & ~ACE4_SYNCHRONIZE | READ_EXT |
      WRITE_EXT] * 2 + [NEED]])
    t('INFMB acmi_ofo', it[0][3:6], [[0x1f01ff & ~(ACE4_SYNCHRONIZE |
      ACE4_DELETE_CHILD) | READ_EXT | WRITE_EXT] * 2 + [NEED]])
    t('INFMB acmi_defall, acmi_defown', it[0][6:8],
      [[ACE4_DELETE, ACE4_READ_ACL | ACE4_WRITE_ACL]])
    t('ODDMB, STOREUA not given', [it[1], it[2]], [[None, None]])
    t('TSUPP', it[3], [[3]])
    t('WINSA A4A_WINPOB, A4PT_ATEND', it[4], [[3, 0]])
    t('ASLIM', it[5], [[124, 124, 0, 0, 0, 0, 124, 124, 0, 0]])
    t('VERIFY of the value', root.compound([op.putfh(fh), op.verify({ACC: v})]).status,
      NFS4_OK)
    t('NVERIFY of the value', root.compound([op.putfh(fh), op.nverify({ACC: v})]).status,
      NFS4ERR_SAME)
    w = (v[0], v[1], v[2][:-4] + b'\0\0\0\1')
    t('VERIFY of another value', root.compound([op.putfh(fh), op.verify({ACC: w})]).status,
      NFS4ERR_NOT_SAME)
    t('SETATTR of it (read-only)', setattrs(root, fh, {ACC: v}), NFS4ERR_INVAL)
    for prop, want in (('aclmode=discard', 'SMJUST3'), ('aclmode=full', 'SMFULL'),
                       ('aclmode=groupmask', 'SMOLD')):
        srv('%s set %s %s' % (ZFS, prop, DS))
        r = acc(fh)
        t('%s: the SM bit' % prop, [b for b in r[0] if b.startswith('SM')]
          if isinstance(r, tuple) else r, [[want]])
    srv('%s set aclmode=%s %s' % (ZFS, MODE0, DS))
    sysctl('vfs.zfs.acl_delete_old', 1)
    r = acc(fh)
    t('vfs.zfs.acl_delete_old=1: SVTXOLD, and no DELETE in acmi_defall',
      ('SVTXOLD' in r[0], 'SVTX' in r[0], r[2][0][6]), (True, False, 0))
    sysctl('vfs.zfs.acl_delete_old', 0)
    sysctl('vfs.zfs.acl_mode_old', 0)
    r = acc(fh)
    t('vfs.zfs.acl_mode_old=0: acms_needed with APPEND_DATA', r[2][0][2],
      ACE4_READ_DATA | ACE4_WRITE_DATA | ACE4_EXECUTE | ACE4_APPEND_DATA)
    sysctl('vfs.zfs.acl_mode_old', 1)
t('acl_choice_attr=82 (xattr_support) is refused',
  sysctl('vfs.nfsd.acl_choice_attr', 82, True) != 0, True)
sysctl('vfs.nfsd.acl_choice_attr', 93)
t('acl_choice_attr=93: supported_attrs has 93, not 94',
  [x in supp(fh) for x in (93, 94)], [[True, False]])
a = attrs(root, fh, [93])
t('acl_choice_attr=93: GETATTR of 93', isinstance(a, dict) and 93 in a, True)
sysctl('vfs.nfsd.acl_choice_attr', 94)
r = root.compound(use_obj(B) + [op.readdir(0, b'\0' * 8, 8192, 32768,
    nfs4lib.list2bitmap([ACC, FATTR4_RDATTR_ERROR]))])
t('READDIR with 94: in each entry', r.status == NFS4_OK and
  all(ACC in e.attrs for e in r.resarray[-1].reply.entries), True)

################################################################ 5.3
print('##### 5.3 the new errors, 5.5 and 12.4 the limits')
big = [ace(b'%d' % (5000 + i), RD) for i in range(125)]
huge = [ace(b'%d' % (5000 + i), RD) for i in range(255)]
fh = newfile(D)[1]
for on in (1, 0):
    sysctl('vfs.nfsd.acl_choice', on)
    w = 'ACL_Choice %s' % ('on' if on else 'off')
    t('%s: an acl of 124 ACEs' % w, put(root, fh, FATTR4_ACL, big[:124]), NFS4_OK)
    t('%s: an acl of 125 ACEs' % w, put(root, fh, FATTR4_ACL, big),
      10197 if on else NFS4ERR_ATTRNOTSUPP)
    t('%s: a dacl of 255 ACEs' % w, put(root, fh, FATTR4_DACL, huge),
      10197 if on else NFS4ERR_ATTRNOTSUPP)
    t('%s: VERIFY of an acl of 255 ACEs' % w,
      root.compound([op.putfh(fh), op.verify({FATTR4_ACL: huge})]).status,
      10198 if on else NFS4ERR_NOT_SAME)
sysctl('vfs.nfsd.acl_choice', 1)

################################################################ 5.2
print('##### 5.2 an ACL of no ACEs')
E = ace(b'OWNER_RIGHTS@', ACE4_READ_ACL)
U = ace(b'2003', RW)
TRIV = None
for attr, an in ((FATTR4_ACL, 'acl'), (FATTR4_DACL, 'dacl')):
    fh = newfile(D, mode=0o640)[1]
    store(fh, [U, E, OWNALL])
    m0 = attrs(root, fh, [FATTR4_MODE])[FATTR4_MODE]
    st = put(root, fh, attr, [], ACL4_AUTO_INHERIT)
    t('%s of no ACEs: SETATTR' % an, st, NFS4_OK)
    v = truth(fh)
    named = [e for e in v if not e.who.endswith(b'@')]
    t('%s of no ACEs: no named ACE left %s' % (an, show(v)), named, [[]])
    t('%s of no ACEs: OWNER_RIGHTS@ kept where the acl does not show it' % an,
      [e.who for e in v].count(b'OWNER_RIGHTS@'), 1)
    a = attrs(root, fh, [FATTR4_MODE])
    t('%s of no ACEs: the mode as it was' % an, a[FATTR4_MODE], m0)
    t('%s of no ACEs: out reads' % an, open_fh(out, fh, OPEN4_SHARE_ACCESS_READ)[0],
      NFS4ERR_ACCESS)
    if attr == FATTR4_DACL:
        t('dacl of no ACEs: its flag kept', getflag(fh), ACL4_AUTO_INHERIT)
fh = newfile(D, mode=0o600)[1]
store(fh, [U, E, OWNALL])
sysctl('vfs.nfsd.xdacl', 1)
t('xdacl of no ACEs: SETATTR', put(root, fh, XDACL, []), NFS4_OK)
sysctl('vfs.nfsd.xdacl', 0)
v = truth(fh)
t('xdacl of no ACEs: only OWNER@ GROUP@ EVERYONE@ %s' % show(v),
  sorted(set(e.who for e in v)), [[b'EVERYONE@', b'GROUP@', b'OWNER@']])

################################################################ dacl, sacl
print('##### 5.10, 5.11, 8.2.3, 10.10 the dacl and the sacl')
P = B + [b'plain']
pfh = mkdir(P)
fh = newfile(P)[1]
t('a new file where nothing is inherited: ACL4_DEFAULTED', getflag(fh),
  ACL4_DEFAULTED)
S = [ace(b'2003', RD), ace(b'2002', ACE4_WRITE_DATA, 0, DENY), OWNALL,
     ace(b'EVERYONE@', ACE4_READ_ATTRIBUTES | ACE4_READ_ACL)]
t('acl set', put(root, fh, FATTR4_ACL, S), NFS4_OK)
t('after the acl: ACL4_PROTECTED alone', getflag(fh), ACL4_PROTECTED)
t('the dacl is the acl', keys(get(root, fh, FATTR4_DACL)), [keys(get(root, fh, FATTR4_ACL))])
t('dacl set with AUTO_INHERIT', put(root, fh, FATTR4_DACL, S, ACL4_AUTO_INHERIT), NFS4_OK)
t('the flag read back', getflag(fh), ACL4_AUTO_INHERIT)
t('dacl with a flag this server does not know', put(root, fh, FATTR4_DACL, S, 8),
  NFS4ERR_INVAL)
I = [ace(b'2003', RD, ACE4_INHERITED_ACE), OWNF]
t('dacl with ACE4_INHERITED_ACE', put(root, fh, FATTR4_DACL, I), NFS4_OK)
t('dacl read back keeps it', keys(get(root, fh, FATTR4_DACL)), [keys(I)])
t('acl read leaves it out', keys(get(root, fh, FATTR4_ACL)), [keys(I, True)])
t('acl given ACE4_INHERITED_ACE is taken, without it (8.4.1)',
  put(root, fh, FATTR4_ACL, I), NFS4_OK)
t('dacl read back after that', keys(get(root, fh, FATTR4_DACL)), [keys(I, True)])
note('the flag before VERIFY: %s' % getflag(fh))
t('VERIFY of the dacl with its flag', root.compound([op.putfh(fh),
  op.verify({FATTR4_DACL: nfsacl41(ACL4_PROTECTED, get(root, fh, FATTR4_DACL))})]).status,
  NFS4_OK)
t('VERIFY of the dacl with another flag', root.compound([op.putfh(fh),
  op.verify({FATTR4_DACL: nfsacl41(0, get(root, fh, FATTR4_DACL))})]).status,
  NFS4ERR_NOT_SAME)
t('sacl: empty', (getflag(fh, FATTR4_SACL), get(root, fh, FATTR4_SACL)), (0, []))
t('sacl set empty', put(root, fh, FATTR4_SACL, []), NFS4_OK)
t('sacl set with an AUDIT ACE', put(root, fh, FATTR4_SACL, [ace(b'EVERYONE@',
  ACE4_READ_DATA, ACE4_SUCCESSFUL_ACCESS_ACE_FLAG, ACE4_SYSTEM_AUDIT_ACE_TYPE)]),
  NFS4ERR_ATTRNOTSUPP)
for other in (FATTR4_DACL, FATTR4_SACL):
    t('acl with the %s in one SETATTR' % ('dacl' if other == FATTR4_DACL else 'sacl'),
      setattrs(root, fh, {FATTR4_ACL: S, other: nfsacl41(0, [] if other == FATTR4_SACL else S)}),
      NFS4ERR_ATTRNOTSUPP)
# inherited ACEs
H = B + [b'inh']
hfh = mkdir(H)
put(root, hfh, FATTR4_ACL, [ace(b'3000', RW | ACE4_EXECUTE, FD | ACE4_IDENTIFIER_GROUP),
                           OWNALL])
fh = newfile(H, m1)[1]
d = get(root, fh, FATTR4_DACL)
t('a file made where an ACE is inherited: not DEFAULTED', getflag(fh), 0)
t('its dacl marks the inherited ACE %s' % show(d),
  any(e.who == b'3000' and e.flag & ACE4_INHERITED_ACE for e in d), True)
t('its acl does not', any(e.flag & ACE4_INHERITED_ACE for e in get(root, fh, FATTR4_ACL)),
  False)

################################################################ 6.3
print('##### 6.3 the ACEs made from the mode')
def modeaces(fh):
    return dict((e.who, e.access_mask) for e in get(root, fh, FATTR4_ACL)
                if e.type == ALLOW and e.who in (b'OWNER@', b'GROUP@', b'EVERYONE@'))
for old in (0, 1):
    sysctl('vfs.zfs.acl_trivial_old', old)
    fh = newfile(P, mode=0o640)[1]
    setattrs(root, fh, {FATTR4_MODE: 0o604})
    m = modeaces(fh)
    w = 'vfs.zfs.acl_trivial_old=%d' % old
    t('%s: no DELETE in OWNER@ GROUP@ EVERYONE@ (see zfs_acl_trivial_old)' % w,
      [bool(m.get(k, 0) & ACE4_DELETE) for k in (b'OWNER@', b'GROUP@', b'EVERYONE@')],
      [[False] * 3])
    t('%s: READ_EXT_ATTRS where the read bit is (OWNER@, EVERYONE@)' % w,
      [bool(m.get(k, 0) & READ_EXT) for k in (b'OWNER@', b'GROUP@', b'EVERYONE@')],
      [[not old, False, not old]])
    t('%s: READ_ATTRIBUTES and READ_ACL' % w,
      all(m.get(k, 0) & (ACE4_READ_ATTRIBUTES | ACE4_READ_ACL) ==
          ACE4_READ_ATTRIBUTES | ACE4_READ_ACL for k in m), True)
    note('%s: %s' % (w, ' '.join('%s:%x' % (k.decode(), v) for k, v in m.items())))
sysctl('vfs.zfs.acl_trivial_old', 0)

################################################################ 8.3.20
print('##### 8.3.20 deletion')
# A directory m2 may not write, files in it whose ACL grants DELETE to all,
# and a directory m2 may write, a file whose ACL denies m2 DELETE.
R = B + [b'ro']
rfh = mkdir(R, 0o755)
W = B + [b'rw']
wfh = mkdir(W, 0o777)
for old in (0, 1):
    sysctl('vfs.zfs.acl_delete_old', old)
    w = 'vfs.zfs.acl_delete_old=%d' % old
    p, fh = newfile(R)
    store(fh, [ace(b'EVERYONE@', ACE4_DELETE | RD), OWNALL])
    t('%s: DELETE granted, the directory not writable' % w, remove(m2, p),
      NFS4_OK if old else NFS4ERR_ACCESS)
    p, fh = newfile(W)
    store(fh, [ace(b'2002', ACE4_DELETE, 0, DENY), OWNALL,
               ace(b'EVERYONE@', RD)])
    t('%s: DELETE denied, the directory writable' % w, remove(m2, p),
      NFS4_OK if old else [NFS4ERR_ACCESS, NFS4ERR_PERM])
    p, fh = newfile(W)
    t('%s: DELETE not mentioned, the directory writable' % w, remove(m2, p), NFS4_OK)
    p, fh = newfile(R)
    t('%s: DELETE not mentioned, the directory not writable' % w, remove(m2, p),
      NFS4ERR_ACCESS)
sysctl('vfs.zfs.acl_delete_old', 0)

print('##### 8.3.15 acmi_defall: what is allowed without an ACE')
fh = newfile(P, data=b'x')[1]
put(root, fh, FATTR4_ACL, [OWNALL, ace(b'2003', ACE4_READ_DATA)])
a = attrs(m2, fh, [FATTR4_MODE])
note('m2, no ACE: GETATTR of the mode %s' % (name(a) if not isinstance(a, dict) else 'ok'))
a = attrs(out, fh, [FATTR4_MODE])
note('out, READ_DATA only: GETATTR of the mode %s' % (name(a) if not isinstance(a, dict) else 'ok'))
a = attrs(m2, fh, [FATTR4_ACL])
note('m2, no ACE: GETATTR of the acl %s' % (name(a) if not isinstance(a, dict) else 'ok'))

################################################################ 8.3.1
print('##### 8.3.1 the new mask bits')
fh = newfile(P)[1]
X = [ace(b'2003', RD | READ_EXT), ace(b'2002', WRITE_EXT, 0, DENY), OWNF]
t('READ_EXT_ATTRS and WRITE_EXT_ATTRS: SETATTR', put(root, fh, FATTR4_ACL, X), NFS4_OK)
t('read back', keys(get(root, fh, FATTR4_ACL)), [keys(X)])
t('SACL_ACCESS in an ALLOW ACE', put(root, fh, FATTR4_ACL,
  [ace(b'2003', RD | SACL_ACCESS), OWNALL]), NFS4ERR_INVAL)
t('WRITE_RETENTION', put(root, fh, FATTR4_ACL,
  [ace(b'2003', RD | 0x200), OWNALL]), NFS4ERR_ATTRNOTSUPP)
t('WRITE_RETENTION_HOLD', put(root, fh, FATTR4_ACL,
  [ace(b'2003', RD | 0x400), OWNALL]), NFS4ERR_ATTRNOTSUPP)

def xa(user, cmd, path):
    rc, o = srv("su -m %s -c '%s /%s' >/dev/null 2>&1; echo $?" % (user, cmd,
                b'/'.join(path).decode()))
    return 'ok' if o.strip() == '0' else 'refused'
p, fh = newfile(P, mode=0o644)
srv('setextattr user k v /%s' % b'/'.join(p).decode())
for what, A, want in (
        ('an ACL without the new bits', [ace(b'2003', RD), ace(b'2002', RD), OWNALL],
         ('ok', 'ok', 'refused')),
        ('READ_EXT_ATTRS for m2 only', [ace(b'2002', READ_EXT | ACE4_READ_ATTRIBUTES),
         ace(b'2003', RD), OWNALL], ('ok', 'refused', 'refused')),
        ('WRITE_EXT_ATTRS for m2, no WRITE_DATA', [ace(b'2002', RD | READ_EXT | WRITE_EXT),
         ace(b'2003', RD), OWNALL], ('ok', 'refused', 'ok')),
        ('READ_EXT_ATTRS denied to m2, READ_DATA given',
         [ace(b'2002', READ_EXT, 0, DENY), ace(b'EVERYONE@', RD | READ_EXT), OWNALL],
         ('refused', 'ok', 'refused'))):
    put(root, fh, FATTR4_ACL, A)
    t('extended attributes, %s: m2 reads, out reads, m2 writes' % what,
      (xa('m2', 'getextattr -q user k', p), xa('out', 'getextattr -q user k', p),
       xa('m2', 'setextattr user k w', p)), want)

################################################################ 8.3.5, 8.3.6
print('##### 8.3.5 EXECUTE for READ, 8.3.6 APPEND for each WRITE')
p, fh = newfile(P, data=b'0123456789')
store(fh, [ace(b'2003', ACE4_EXECUTE | ACE4_READ_ATTRIBUTES), OWNALL])
st, sid = open_fh(out, fh, OPEN4_SHARE_ACCESS_READ)
t('EXECUTE only: OPEN for reading', st, NFS4_OK)
if sid is not None:
    r = out.compound([op.putfh(fh), op.read(sid, 0, 10)])
    t('EXECUTE only: READ', (r.status, r.resarray[-1].data if r.status == NFS4_OK else b''),
      (NFS4_OK, b'0123456789'))
    close_file(out, fh, sid)
p, fh = newfile(P, data=b'0123456789')
store(fh, [ace(b'2003', ACE4_APPEND_DATA | RD), OWNALL])
st, sid = open_fh(out, fh, OPEN4_SHARE_ACCESS_BOTH)
t('APPEND only: OPEN for writing', st, NFS4_OK)
if sid is not None:
    for off, want in ((0, NFS4ERR_ACCESS), (5, NFS4ERR_ACCESS), (10, NFS4_OK),
                      (100, NFS4ERR_ACCESS)):
        r = out.compound([op.putfh(fh), op.write(sid, off, FILE_SYNC4, b'ab')])
        t('APPEND only: WRITE at %d of a file of %d bytes' % (off, 10 if off <= 10
          else 12), r.status, want)
    r = out.compound([op.putfh(fh), op.read(sid, 0, 100)])
    t('the file afterwards', r.resarray[-1].data if r.status == NFS4_OK else r.status,
      b'0123456789ab')
    close_file(out, fh, sid)
p, fh = newfile(P, data=b'0123456789')
store(fh, [ace(b'2003', RD), OWNALL])
st, sid = open_fh(out, fh, OPEN4_SHARE_ACCESS_BOTH)
t('neither WRITE nor APPEND: OPEN for writing', st, NFS4ERR_ACCESS)

################################################################ 8.4.3
print('##### 8.4.3 the who values')
fh = newfile(P)[1]
for who in (b'INTERACTIVE@', b'NETWORK@', b'DIALUP@', b'BATCH@', b'SERVICE@',
            b'ANONYMOUS@', b'AUTHENTICATED@', b'NOSUCH@'):
    t('%s' % who.decode(), put(root, fh, FATTR4_ACL, [ace(who), OWNALL]),
      NFS4ERR_BADOWNER)
C = B + [b'creator']
cfh = mkdir(C, 0o777)
CO = ace(b'CREATOR_OWNER@', RW, FD | IO)
CG = ace(b'CREATOR_GROUP@', RD, FD | IO)
sysctl('vfs.nfsd.xdacl', 1)
t('CREATOR_OWNER@ not inherit-only', put(root, cfh, XDACL,
  [ace(b'CREATOR_OWNER@', RD, FD), OWNALL]), NFS4ERR_INVAL)
t('CREATOR_GROUP@ on a file', put(root, newfile(P)[1], XDACL,
  [ace(b'CREATOR_GROUP@', RD, 0), OWNALL]), NFS4ERR_INVAL)
t('CREATOR_OWNER@ and CREATOR_GROUP@ inherit-only, through the xdacl',
  put(root, cfh, XDACL, [CO, CG, OWNALL,
  ace(b'EVERYONE@', ACE4_ADD_FILE | ACE4_ADD_SUBDIRECTORY | ACE4_EXECUTE | RD, FD)]),
  NFS4_OK)
sysctl('vfs.nfsd.xdacl', 0)
t('the acl leaves them out (acl_nfs4_extwho)',
  [e.who for e in get(root, cfh, FATTR4_ACL) if e.who.startswith(b'CREATOR')], [[]])
t('CREATOR_OWNER@ through the acl', put(root, newfile(P)[1], FATTR4_ACL,
  [CO, OWNALL]), [NFS4ERR_BADOWNER, NFS4ERR_INVAL])
p, fh = newfile(C, m1)
v = truth(fh)
# The directory is root's, group 0, which the file takes.  The xdacl
# shows no ACE4_INHERITED_ACE, as the acl.
t('a file made by m1: CREATOR_OWNER@ is 2001, CREATOR_GROUP@ the group 0 %s' % show(v),
  sorted((e.who, e.flag & ~ACE4_INHERITED_ACE, e.access_mask) for e in v
         if e.who in (b'2001', b'0')),
  [sorted([(b'2001', 0, RW), (b'0', ACE4_IDENTIFIER_GROUP, RD)])])
t('no CREATOR_*@ on the file', [e.who for e in v if e.who.startswith(b'CREATOR')],
  [[]])
sfh = mkdir(C + [b'sub%s' % stamp], 0o777, m1)
v = truth(sfh)
t('a directory made by m1: the user, and CREATOR_OWNER@ passed on %s' % show(v),
  sorted((e.who, e.flag & ~ACE4_INHERITED_ACE) for e in v
         if e.who in (b'2001', b'CREATOR_OWNER@')),
  [sorted([(b'2001', 0), (b'CREATOR_OWNER@', FD | IO)])])
p2, fh2 = newfile(C + [b'sub%s' % stamp], m2)
v = truth(fh2)
t('a file m2 makes in it: 2002 %s' % show(v),
  [e.who for e in v if e.who in (b'2001', b'2002')], [[b'2002']])
rc, o = srv('%s -q /%s' % (GETFACL, b'/'.join(C).decode()))
note('getfacl of the directory: ' + o.replace('\n', ' '))

################################################################ 10.5
print('##### 10.5 the mode from the ACL')
fh = newfile(P)[1]
A105 = [ace(b'GROUP@', ACE4_READ_DATA | ACE4_WRITE_DATA | ACE4_APPEND_DATA |
            ACE4_EXECUTE), ace(b'EVERYONE@', ACE4_READ_DATA)]
for old, want in ((1, 0o474), (0, 0o774)):
    sysctl('vfs.zfs.acl_mode_old', old)
    put(root, fh, FATTR4_ACL, A105)
    t('vfs.zfs.acl_mode_old=%d: GROUP@ rwx, EVERYONE@ r: the mode' % old,
      '%o' % attrs(root, fh, [FATTR4_MODE])[FATTR4_MODE], '%o' % want)
for mode in (0o754, 0o457, 0o640, 0o407, 0o070):
    setattrs(root, fh, {FATTR4_MODE: mode})
    note('vfs.zfs.acl_mode_old=0: chmod %o, the mode read back %o' % (mode,
         attrs(root, fh, [FATTR4_MODE])[FATTR4_MODE] & 0o777))
sysctl('vfs.zfs.acl_mode_old', 1)

################################################################ 10.7.1
print('##### 10.7.1 aclmode=full, and OWNER_RIGHTS@ under chmod')
srv('%s set aclmode=full %s' % (ZFS, DS))
fh = newfile(P, data=b'x')[1]
put(root, fh, FATTR4_ACL, [U, OWNALL, ace(b'2002', RD, 0, DENY)])
t('full: chmod 640', setattrs(root, fh, {FATTR4_MODE: 0o640}), NFS4_OK)
v = get(root, fh, FATTR4_ACL)
print('note   full: after chmod 640 %s' % show(v))
t('full: the mode', attrs(root, fh, [FATTR4_MODE])[FATTR4_MODE], 0o640)
t('full: six ACEs from the mode first', [(e.who, e.type) for e in v[:5]],
  [[(b'OWNER@', ALLOW), (b'OWNER@', DENY), (b'GROUP@', ALLOW), (b'GROUP@', DENY),
    (b'EVERYONE@', ALLOW)]])
t('full: the named ACEs kept after them',
  [e.who for e in v if not e.who.endswith(b'@')], [[b'2003', b'2002']])
t('full: 2003 no longer reads', open_fh(out, fh, OPEN4_SHARE_ACCESS_READ)[0],
  NFS4ERR_ACCESS)
t('full: a second chmod does not grow the ACL',
  setattrs(root, fh, {FATTR4_MODE: 0o644}) == NFS4_OK and
  len(get(root, fh, FATTR4_ACL)) <= len(v), True)
t('full: 2003 reads after chmod 644', open_fh(out, fh, OPEN4_SHARE_ACCESS_READ)[0],
  NFS4_OK)
srv('%s set aclmode=%s %s' % (ZFS, MODE0, DS))
fh = newfile(P, data=b'x')[1]
put(root, fh, FATTR4_ACL, [U, OWNALL])
setattrs(root, fh, {FATTR4_MODE: 0o640})
t('passthrough: 2003 still reads', open_fh(out, fh, OPEN4_SHARE_ACCESS_READ)[0], NFS4_OK)
OR = ace(b'OWNER_RIGHTS@', ACE4_READ_DATA | ACE4_WRITE_DATA | ACE4_EXECUTE |
         ACE4_READ_ACL)
for old in (0, 1):
    sysctl('vfs.zfs.acl_mode_old', old)
    fh = newfile(P)[1]
    store(fh, [OR, OWNALL])
    setattrs(root, fh, {FATTR4_MODE: 0o600})
    v = truth(fh)
    t('vfs.zfs.acl_mode_old=%d: OWNER_RIGHTS@ after chmod 600 %s' % (old, show(v)),
      [e.access_mask for e in v if e.who == b'OWNER_RIGHTS@'],
      [[ACE4_READ_ACL if old else OR.access_mask]])
    t('vfs.zfs.acl_mode_old=%d: the mode afterwards' % old,
      '%o' % (attrs(root, fh, [FATTR4_MODE])[FATTR4_MODE] & 0o777), '600')
sysctl('vfs.zfs.acl_mode_old', 1)


################################################################ 8.4.1
print('##### 8.4.1 the flags')
fh = newfile(P, data=b'x')[1]
rc, o = srv('sysctl vfs.nfsd.enable_stringtouid; id out')
note(o.replace('\n', '; '))
# Names are taken only through nfsuserd, which these measurements do not
# run otherwise; numbers are taken as of the kind the flag says.
# Last of all: once nfsuserd has run, a name nobody has is the default
# user or group, here and for everything after.
rc, o = srv('nfsuserd -domain d6test; sleep 10; pgrep -l nfsuserd | head -2')
note('nfsuserd: ' + o.replace('\n', '; '))
G = ace(b'out@d6test', RD, ACE4_IDENTIFIER_GROUP)
st = put(root, fh, FATTR4_ACL, [G, OWNF])
if st == NFS4_OK and [e.who for e in get(root, fh, FATTR4_ACL)][0] != b'2003':
    srv('sleep 10')
    st = put(root, fh, FATTR4_ACL, [G, OWNF])
t('ACE4_IDENTIFIER_GROUP on "out", a user and no group: SETATTR', st, NFS4_OK)
v = get(root, fh, FATTR4_ACL)
note('read back %s' % show(v))
t('ACE4_IDENTIFIER_GROUP on a user: out reads',
  open_fh(out, fh, OPEN4_SHARE_ACCESS_READ)[0], NFS4_OK)
t('ACE4_IDENTIFIER_GROUP on a user: m2 does not',
  open_fh(m2, fh, OPEN4_SHARE_ACCESS_READ)[0], NFS4ERR_ACCESS)
# With nfsuserd a name that is neither is the default group, as before.
st = put(root, fh, FATTR4_ACL, [ace(b'nosuch@d6test', RD, ACE4_IDENTIFIER_GROUP), OWNF])
note('a name neither user nor group, with nfsuserd: %s %s' % (name(st),
     show(get(root, fh, FATTR4_ACL))))

################################################################ end
