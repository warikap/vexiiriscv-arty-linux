#!/usr/bin/env python3
"""Build boot ROM loader frames for the simulation tests.

The frame format follows hw/bootrom/main.c (and tools/uart_load.py):
24-byte header (magic, load_addr, size, entry, crc32 payload, crc32 header)
followed by the payload.

Usage:
  mkframe.py OUT [--payload FILE] [--pad-to N] [--seed S] [--addr A]
             [--entry E] [--bad-magic] [--bad-hdr-crc] [--bad-data-crc]
             [--payload-out F]
  mkframe.py --cat OUT IN1 IN2 ...      concatenate frames (UART stream)
  mkframe.py --cat --align 4 OUT IN...  flash image: every frame starts at the
                                        next 4-byte boundary (zero padding)
  Segmented images: --entry 0xffffffff marks a non-last frame.
"""
import argparse
import random
import struct
import sys
import zlib

MAGIC = 0x4C565242


def frame(payload, addr, entry, bad_hdr_crc=False, bad_data_crc=False, bad_magic=False):
    crc_pl = zlib.crc32(payload) & 0xFFFFFFFF
    if bad_data_crc:
        crc_pl ^= 0x00000001
    # bad magic: header CRC stays consistent with the (wrong) magic
    head = struct.pack("<5I", MAGIC ^ 0x00010000 if bad_magic else MAGIC, addr, len(payload), entry, crc_pl)
    crc_hdr = zlib.crc32(head) & 0xFFFFFFFF
    if bad_hdr_crc:
        crc_hdr ^= 0x80000000
    return head + struct.pack("<I", crc_hdr) + payload


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("inputs", nargs="*")
    ap.add_argument("--cat", action="store_true")
    ap.add_argument("--align", type=int, default=1)
    ap.add_argument("--pad-byte", type=lambda s: int(s, 0), default=0)
    ap.add_argument("--payload")
    ap.add_argument("--pad-to", type=lambda s: int(s, 0), default=0)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--addr", type=lambda s: int(s, 0), default=0x80000000)
    ap.add_argument("--entry", type=lambda s: int(s, 0))
    ap.add_argument("--bad-magic", action="store_true")
    ap.add_argument("--bad-hdr-crc", action="store_true")
    ap.add_argument("--bad-data-crc", action="store_true")
    ap.add_argument("--payload-out")
    a = ap.parse_args()

    if a.cat:
        with open(a.out, "wb") as f:
            n = 0
            for k, i in enumerate(a.inputs):
                if k and n % a.align:
                    pad = a.align - n % a.align
                    f.write(bytes([a.pad_byte]) * pad)
                    n += pad
                d = open(i, "rb").read()
                f.write(d)
                n += len(d)
        return 0

    payload = open(a.payload, "rb").read() if a.payload else b""
    if a.pad_to > len(payload):
        rnd = random.Random(a.seed)
        payload += bytes(rnd.getrandbits(8) for _ in range(a.pad_to - len(payload)))
    if not payload:
        sys.exit("mkframe: empty payload")
    entry = a.addr if a.entry is None else a.entry
    with open(a.out, "wb") as f:
        f.write(frame(payload, a.addr, entry, a.bad_hdr_crc, a.bad_data_crc, a.bad_magic))
    if a.payload_out:
        with open(a.payload_out, "wb") as f:
            f.write(payload)
    return 0


if __name__ == "__main__":
    sys.exit(main())
