#!/usr/bin/env python3
"""Extract files from an InstallShield Suite setup.exe ("ISSetupStream", type 4).

Usage:
  isx.py SETUP.EXE --list
  isx.py SETUP.EXE OUTDIR [SUBSTR ...]   extract entries whose name contains any SUBSTR
                                         (case-insensitive); no SUBSTR = everything

Each entry is obfuscated with a key derived from its own name and then zlib-compressed.
"""
import os, struct, sys, zlib

MAGIC = (0x13, 0x35, 0x86, 0x07)
BLOCK = 1024                 # key offset restarts every BLOCK bytes when flag 4 is set
CHUNK = BLOCK * 4096         # 4 MiB, multiple of BLOCK so block boundaries stay aligned
ROT = bytes(((b << 4) | (b >> 4)) & 0xFF for b in range(256))


def key_for(name):
    seed = name.encode('latin-1', 'replace')
    return bytes(c ^ MAGIC[i % 4] for i, c in enumerate(seed))


def tables(key):
    # decoded = ~(key[pos] ^ rot4(b)); one translate table per distinct key byte
    return {k: bytes((~(k ^ ROT[b])) & 0xFF for b in range(256)) for k in set(key)}


def decode(buf, key, tabs, offset, block_reset):
    out = bytearray(buf)
    period = BLOCK if block_reset else len(key)
    for r in range(min(period, len(out))):
        k = key[(((offset + r) % BLOCK) if block_reset else (offset + r)) % len(key)]
        out[r::period] = out[r::period].translate(tabs[k])
    return bytes(out)


def entries(f):
    total = os.fstat(f.fileno()).st_size
    head = f.read(1 << 24)
    pos = head.find(b'ISSetupStream\x00')
    while pos >= 0:  # first hit can be a string inside the stub; the real header has type 4
        if pos + 46 <= len(head):
            nfiles, typ = struct.unpack_from('<HI', head, pos + 14)
            if typ == 4 and 0 < nfiles < 10000:
                break
        pos = head.find(b'ISSetupStream\x00', pos + 1)
    if pos < 0:
        sys.exit('isx: ISSetupStream (type 4) header not found; unsupported installer')
    off = pos + 46
    for _ in range(nfiles):
        if off + 48 > total:
            raise ValueError('truncated entry header')
        f.seek(off)
        name_len, flags, _unused, size = struct.unpack('<IIHI', f.read(14))
        data_off = off + 48 + name_len
        if not 0 < name_len <= 65534 or name_len % 2 or data_off + size > total:
            raise ValueError('invalid or truncated entry')
        f.seek(off + 48)
        name = f.read(name_len).decode('utf-16-le')
        yield name, flags, size, data_off
        off = data_off + size


def extract(f, name, flags, size, data_off, outdir):
    parts = name.split('\\')
    if any(part in ('', '.', '..') or any(char in part for char in '/:\0') for part in parts):
        raise ValueError(f'invalid entry name: {name!r}')
    key = key_for(name)
    tabs = tables(key)
    out = os.path.join(outdir, *parts)
    os.makedirs(os.path.dirname(out) or '.', exist_ok=True)
    z = zlib.decompressobj()
    f.seek(data_off)
    done = 0
    with open(out, 'wb') as o:
        while done < size:
            buf = f.read(min(CHUNK, size - done))
            if not buf:
                raise ValueError(f'truncated data: {name!r}')
            if flags & 6:
                buf = decode(buf, key, tabs, done, bool(flags & 4))
            o.write(z.decompress(buf))
            done += len(buf)
        if not z.eof or z.unused_data:
            raise ValueError(f'invalid compressed data: {name!r}')
        o.write(z.flush())


def _selftest():
    key = key_for('ab\\c.bin')
    plain = os.urandom(3 * BLOCK + 77)
    enc = bytes(ROT[(~p ^ key[(i % BLOCK) % len(key)]) & 0xFF] for i, p in enumerate(plain))
    assert decode(enc, key, tables(key), 0, True) == plain
    enc2 = bytes(ROT[(~p ^ key[i % len(key)]) & 0xFF] for i, p in enumerate(plain))
    assert decode(enc2, key, tables(key), 0, False) == plain


def main():
    _selftest()
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    exe = sys.argv[1]
    with open(exe, 'rb') as f:
        items = list(entries(f))
        if sys.argv[2] == '--list':
            for name, flags, size, _ in items:
                print(f'{size:>12} {flags} {name}')
            sys.exit(0)
        outdir, wanted = sys.argv[2], [s.lower() for s in sys.argv[3:]]
        for name, flags, size, off in items:
            if wanted and not any(s in name.lower() for s in wanted):
                continue
            extract(f, name, flags, size, off, outdir)
            print(name, flush=True)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, zlib.error) as exc:
        sys.exit(f'isx: {exc}')
