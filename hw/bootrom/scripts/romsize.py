#!/usr/bin/env python3
"""Print boot ROM BRAM usage. stdin: nm output, argv: image.bin bram_bytes."""
import sys

syms = {}
for line in sys.stdin:
    f = line.split()
    if len(f) == 3:
        syms[f[2]] = int(f[0], 16)

img = len(open(sys.argv[1], "rb").read())
bram = int(sys.argv[2])
bss = syms["_bss_end"] - syms["_bss_start"]
stack = syms["_stack_top"] - syms["_stack_bottom"]
free = syms["_stack_bottom"] - syms["_end"]
print(f"image (text+rodata): {img} B, bss: {bss} B, stack: {stack} B, "
      f"free: {free} B of {bram} B (used {100 * (bram - free) / bram:.1f} %)")
