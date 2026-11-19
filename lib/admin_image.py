#!/usr/bin/env python3
"""Turn cabextract output + exported MSI tables into an uncompressed MSI source layout.

Usage: admin_image.py IDT_DIR CAB_OUT_DIR IMAGE_DIR
Moves every file from CAB_OUT_DIR (named by File key) to IMAGE_DIR/<source path>/<long name>
and writes File.idt / Media.idt with the compressed bit cleared into IDT_DIR/out/.
"""
import os, sys


def read_idt(path):
    with open(path, encoding='cp1252', newline='') as f:
        lines = f.read().splitlines()
    head, rows = lines[:3], [l.split('\t') for l in lines[3:] if l]
    return head, rows


def long_name(s):
    return s.split('|')[-1]


def source_part(default_dir):
    return default_dir.split(':')[-1]  # "target:source" -> source side when present


def main(idt, cabdir, image):
    _, dirs = read_idt(os.path.join(idt, 'Directory.idt'))
    parent = {d[0]: d[1] for d in dirs}
    ddir = {d[0]: d[2] for d in dirs}
    cache = {}

    def src_path(key):
        if key in cache:
            return cache[key]
        p = parent.get(key) or ''
        name = long_name(source_part(ddir[key]))
        base = src_path(p) if p and p != key else ''
        if not p or p == key:  # root (TARGETDIR = SourceDir)
            res = ''
        elif name == '.':
            res = base
        else:
            res = os.path.join(base, name)
        cache[key] = res
        return res

    _, comps = read_idt(os.path.join(idt, 'Component.idt'))
    comp_dir = {c[0]: c[2] for c in comps}
    fhead, files = read_idt(os.path.join(idt, 'File.idt'))
    missing = 0
    for r in files:
        src = os.path.join(cabdir, r[0])
        dst = os.path.join(image, src_path(comp_dir[r[1]]), long_name(r[2]))
        if not os.path.exists(src):
            missing += 1
            continue
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        os.replace(src, dst)
        a = int(r[6] or 0)
        r[6] = str((a & ~0x4000) | 0x2000)  # clear Compressed, set Noncompressed
    out = os.path.join(idt, 'out')
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, 'File.idt'), 'w', encoding='cp1252', newline='') as f:
        f.write('\r\n'.join(fhead + ['\t'.join(r) for r in files]) + '\r\n')
    mhead, media = read_idt(os.path.join(idt, 'Media.idt'))
    for m in media:
        m[3] = ''  # no cabinet: files are read from the source tree
    with open(os.path.join(out, 'Media.idt'), 'w', encoding='cp1252', newline='') as f:
        f.write('\r\n'.join(mhead + ['\t'.join(m) for m in media]) + '\r\n')
    print(f'files={len(files)} missing={missing}')
    assert missing == 0, 'some File keys were not found in the cab output'


if __name__ == '__main__':
    main(*sys.argv[1:4])
