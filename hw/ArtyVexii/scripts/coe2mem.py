#!/usr/bin/env python3
"""Convert a Xilinx .coe memory image (radix 16) into a $readmemh file.

Usage: coe2mem.py <in.coe> <out.mem> <words> <width>

The image must hold exactly <words> words of at most <width> bits. The output
(one zero-padded hex word per line) is written only when its content differs
from an existing <out.mem>, so its mtime is a content stamp for make.
"""
import os
import re
import sys


def fail(msg):
    sys.exit('ERROR: coe2mem: ' + msg)


def main():
    if len(sys.argv) != 5:
        fail('usage: coe2mem.py <in.coe> <out.mem> <words> <width>')
    src, dst, words, width = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
    text = open(src).read()
    # comment lines start with ';' (also the statement terminator, so only whole
    # lines are dropped)
    lines = [ln for ln in text.splitlines() if not ln.lstrip().startswith(';')]
    body = '\n'.join(lines)
    m = re.search(r'memory_initialization_radix\s*=\s*(\d+)\s*;', body, re.I)
    if not m or m.group(1) != '16':
        fail('%s: memory_initialization_radix=16 expected' % src)
    m = re.search(r'memory_initialization_vector\s*=(.*?);', body, re.I | re.S)
    if not m:
        fail('%s: memory_initialization_vector missing' % src)
    toks = [t for t in re.split(r'[\s,]+', m.group(1)) if t]
    digits = (width + 3) // 4
    vals = []
    for t in toks:
        if not re.fullmatch(r'[0-9a-fA-F]+', t):
            fail('%s: bad word %r' % (src, t))
        v = int(t, 16)
        if v >> width:
            fail('%s: word %r wider than %d bits' % (src, t, width))
        vals.append(v)
    if len(vals) != words:
        fail('%s: %d words, %d expected' % (src, len(vals), words))
    out = ''.join('%0*x\n' % (digits, v) for v in vals)
    old = open(dst).read() if os.path.exists(dst) else None
    if old == out:
        return
    tmp = dst + '.tmp'
    with open(tmp, 'w') as f:
        f.write(out)
    os.replace(tmp, dst)
    print('boot ROM image %s -> %s (%d words)' % (src, dst, words))


main()
