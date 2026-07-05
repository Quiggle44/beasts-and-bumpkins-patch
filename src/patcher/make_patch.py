#!/usr/bin/env python3
"""make_patch.py - generate a tiny self-contained binary patch (BBPATCH1 format)
from a SOURCE file to a TARGET file. Designed for the Beasts and Bumpkins clean
patcher: the SOURCE is the user's pristine original BEASTS.EXE, the TARGET is the
fully patched EXE. The patch contains only COPY (reuse a run of the user's own
bytes) and ADD (our new bytes) ops, so it ships none of the original game code
beyond the small deltas we actually changed.

The patch is applied at runtime by a pure-PowerShell routine in the launcher
(no external exe, no zlib/bzip2 dependency).

Limit: sizes and offsets are u32, so source/target must each be < 4 GiB.
(The game executable is ~900 KB, so this is irrelevant in practice.)

Format (all integers little-endian u32):
    magic[8] = "BBPATCH1"
    src_size u32
    src_md5  16 bytes
    tgt_size u32
    tgt_md5  16 bytes
    ops... until EOF:
        0x01 COPY: src_off u32, length u32
        0x02 ADD : length u32, bytes[length]

Usage:
    python make_patch.py SOURCE TARGET OUT.bbp
    python make_patch.py --selftest SOURCE TARGET
"""
import sys, hashlib, struct

MAGIC = b"BBPATCH1"
K = 16  # minimum match length / hash window


def build_index(src):
    idx = {}
    n = len(src)
    # cap offsets per key to keep memory/time bounded; first occurrences are fine
    CAP = 16
    for i in range(0, n - K + 1):
        key = hash(src[i:i + K])
        lst = idx.get(key)
        if lst is None:
            idx[key] = [i]
        elif len(lst) < CAP:
            lst.append(i)
    return idx


def diff(src, tgt):
    """Return list of ops: ('C', off, length) or ('A', bytes)."""
    idx = build_index(src)
    ops = []
    lit = bytearray()
    i = 0
    ntgt = len(tgt)
    nsrc = len(src)

    def flush_lit():
        if lit:
            ops.append(('A', bytes(lit)))
            lit.clear()

    while i < ntgt:
        best_len = 0
        best_off = -1
        if i + K <= ntgt:
            key = hash(tgt[i:i + K])
            for so in idx.get(key, ()):  # candidate source offsets
                if src[so:so + K] != tgt[i:i + K]:
                    continue  # hash collision
                l = K
                # extend the match as far as possible
                max_l = min(nsrc - so, ntgt - i)
                while l < max_l and src[so + l] == tgt[i + l]:
                    l += 1
                if l > best_len:
                    best_len = l
                    best_off = so
        if best_len >= K:
            flush_lit()
            ops.append(('C', best_off, best_len))
            i += best_len
        else:
            lit.append(tgt[i])
            i += 1
    flush_lit()
    return ops


def serialize(src, tgt, ops):
    out = bytearray()
    out += MAGIC
    out += struct.pack('<I', len(src))
    out += hashlib.md5(src).digest()
    out += struct.pack('<I', len(tgt))
    out += hashlib.md5(tgt).digest()
    for op in ops:
        if op[0] == 'C':
            out += b'\x01' + struct.pack('<II', op[1], op[2])
        else:
            data = op[1]
            out += b'\x02' + struct.pack('<I', len(data)) + data
    return bytes(out)


def apply_patch(src, patch):
    """Reference applier (mirrors the PowerShell routine)."""
    assert patch[:8] == MAGIC, "bad magic"
    o = 8
    src_size, = struct.unpack_from('<I', patch, o); o += 4
    src_md5 = patch[o:o + 16]; o += 16
    tgt_size, = struct.unpack_from('<I', patch, o); o += 4
    tgt_md5 = patch[o:o + 16]; o += 16
    assert len(src) == src_size, "source size mismatch"
    assert hashlib.md5(src).digest() == src_md5, "source md5 mismatch"
    out = bytearray()
    n = len(patch)
    while o < n:
        op = patch[o]; o += 1
        if op == 1:
            off, length = struct.unpack_from('<II', patch, o); o += 8
            out += src[off:off + length]
        elif op == 2:
            length, = struct.unpack_from('<I', patch, o); o += 4
            out += patch[o:o + length]; o += length
        else:
            raise ValueError("bad op %d at %d" % (op, o - 1))
    assert len(out) == tgt_size, "target size mismatch"
    assert hashlib.md5(out).digest() == tgt_md5, "target md5 mismatch"
    return bytes(out)


def main():
    args = sys.argv[1:]
    selftest = False
    if args and args[0] == '--selftest':
        selftest = True
        args = args[1:]
    if selftest:
        if len(args) != 2:
            print("usage: make_patch.py --selftest SOURCE TARGET"); sys.exit(2)
        src = open(args[0], 'rb').read()
        tgt = open(args[1], 'rb').read()
        ops = diff(src, tgt)
        patch = serialize(src, tgt, ops)
        rebuilt = apply_patch(src, patch)
        ok = rebuilt == tgt
        ncopy = sum(1 for x in ops if x[0] == 'C')
        nadd = sum(1 for x in ops if x[0] == 'A')
        addbytes = sum(len(x[1]) for x in ops if x[0] == 'A')
        print("src=%d tgt=%d patch=%d  ops: COPY=%d ADD=%d add_bytes=%d  ROUNDTRIP=%s"
              % (len(src), len(tgt), len(patch), ncopy, nadd, addbytes,
                 "OK" if ok else "FAIL"))
        sys.exit(0 if ok else 1)

    if len(args) != 3:
        print("usage: make_patch.py SOURCE TARGET OUT.bbp"); sys.exit(2)
    src = open(args[0], 'rb').read()
    tgt = open(args[1], 'rb').read()
    ops = diff(src, tgt)
    patch = serialize(src, tgt, ops)
    rebuilt = apply_patch(src, patch)
    if rebuilt != tgt:
        print("ERROR: internal round-trip failed, refusing to write patch"); sys.exit(1)
    open(args[2], 'wb').write(patch)
    print("wrote %s  (%d bytes; src %d -> tgt %d; src_md5=%s tgt_md5=%s)"
          % (args[2], len(patch), len(src), len(tgt),
             hashlib.md5(src).hexdigest(), hashlib.md5(tgt).hexdigest()))


if __name__ == '__main__':
    main()
