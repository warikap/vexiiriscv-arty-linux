#!/usr/bin/env python3
"""Load an image into DDR through the VexiiRiscv Arty boot ROM (UART).

An image is a sequence of one or more frames (hw/bootrom/image.h). Every
frame but the last has entry = 0xFFFFFFFF ("more frames follow, do not
jump"); the last frame carries the real entry, which must lie inside it.
A one-frame image is the original protocol, unchanged.

Protocol (see hw/bootrom/main.c), all words little-endian:

  sync         host drains RX and sends '?' (repeated every second) until
               the ROM prints its prompt line "Waiting for image ...\\r\\n",
               then waits for 100 ms of silence. The ROM is now idle and
               prints nothing on its own (skipped with --no-wait).
  per frame:
  host -> ROM  header (24 B): magic 0x4C565242 ("BRVL"), load_addr, size,
               entry (0xFFFFFFFF = not the last frame), crc32(payload),
               crc32(first 20 header bytes)
  ROM -> host  'K' (accepted) or "E <reason>\\r\\n" (rejected); this must be
               the very first byte received after the header
  host -> ROM  payload in 64 KB blocks; after every full block the host
               waits for '.' (or "E <reason>\\r\\n") as the next received
               byte before sending the next block
  ROM -> host  "OK\\r\\n" (crc ok) or "CRC ERR\\r\\n" / "E <reason>\\r\\n".
               After "OK" the ROM prints the segment line
               "UART: segment <n>: 0x<load> + <size> B, crc 0x<crc>, ...".
               Not the last frame: the host waits for that line and sends
               the next header at once (no new sync). Last frame:
               "Jumping to 0x<entry>\\r\\n" follows and the ROM jumps;
               everything after "OK" is shown as program output (a ROM
               without segment support prints no segment line).
  Any other reply byte is a protocol error. After an error the ROM ignores
  RX until the line is silent for 50 ms and prints the prompt again; the
  whole sequence has to be sent again.

Defaults: port $ARTY_UART or /dev/ttyUSB1, baud $ARTY_BAUD or 500000.

Input:
  ELF  one frame per PT_LOAD segment with file data (p_filesz bytes from
       p_paddr; the zero-filled p_memsz - p_filesz tail is not sent, the
       program clears its .bss itself; --include-bss sends it). Segments
       closer than --gap bytes (default 64 KB) are merged into one frame,
       the hole in between sent as zeros. The frame holding the entry
       point is sent last (the ROM jumps to the entry of the last frame),
       the others in address order. --single merges everything into one
       frame (old ROMs without segment support).
  raw  binary: one frame at --addr (default 0x80000000), entry --entry.
Zero runs inside the file data are always sent: the DDR is not zeroed
before the load (DDR test patterns, earlier images), so skipping them
would change the loaded program.

Typical use: the OpenSBI fw_payload ELF (generic platform, FDT and Linux
built in, FW_TEXT_START = 0x80000000, Linux at 0x80400000): two frames,
OpenSBI (about 260 KB) and the Linux payload, without the 3.7 MB of zeros
in between that the flat fw_payload.bin contains:
  tools/uart_load.py build/tmp/deploy/images/arty-vexii/fw_payload.elf --term
The ROM jumps to the entry in M-mode with a0 = mhartid (0), a1 = 0.

Dependencies: Python 3 standard library + pyserial (not needed for
--dry-run).
"""
import argparse
import os
import struct
import sys
import threading
import time
import zlib

DEFAULT_PORT = "/dev/ttyUSB1"   # Arty UART (FT2232 interface 1); set $ARTY_UART for a by-id path
DEFAULT_BAUD = 500000       # must match UART_BAUD of the boot ROM (AXI UART16550, divisor 10)

MAGIC = 0x4C565242          # b"BRVL"
SYNC_CMD = b"?"             # ROM reprints its prompt
PROMPT = b"Waiting for image"
GAP_DEFAULT = 64 * 1024     # merge PT_LOAD segments closer than this
ENTRY_CONTINUE = 0xFFFFFFFF # entry of a non-last frame: more frames follow
FLASH_ALIGN = 4             # frame start alignment in the flash image
HDR_FMT = "<6I"
HDR_SIZE = 24
BLOCK = 64 * 1024
DDR_BASE = 0x80000000
DDR_END = 0x90000000        # exclusive
# The ROM keeps its CRC-32 tables in the last 4 KB of the DDR
# (ROM_DDR_TABLES in hw/bootrom/platform.h): images must end below them
IMAGE_DDR_END = DDR_END - 0x1000

# Seconds to wait for ROM replies
TMO_HDR = 2.0
TMO_BLOCK = 10.0            # 64 KB @ 500 kbaud = 1.3 s
TMO_FINAL = 5.0
TMO_SEGLINE = 2.0           # segment line after "OK" of a non-last frame
TMO_SYNC = 10.0             # default for --wait-timeout (covers the DDR test)
QUIET = 0.1                 # silence after the prompt before the header


class LoadError(Exception):
    pass


# ---------------------------------------------------------------------------
# Image preparation
# ---------------------------------------------------------------------------
def parse_elf(data, include_bss=False):
    """Return ([(paddr, bytes), ...] sorted by address, entry) from an ELF
    file: one entry per PT_LOAD segment with file data (p_filesz bytes, or
    p_memsz with include_bss, the tail zero-filled)."""
    if data[:4] != b"\x7fELF":
        raise LoadError("not an ELF file")
    ei_class, ei_data = data[4], data[5]
    if ei_data != 1:
        raise LoadError("only little-endian ELF is supported")
    if ei_class == 1:
        (e_entry, e_phoff, e_phentsize, e_phnum) = (
            struct.unpack_from("<I", data, 0x18)[0],
            struct.unpack_from("<I", data, 0x1C)[0],
            struct.unpack_from("<H", data, 0x2A)[0],
            struct.unpack_from("<H", data, 0x2C)[0])
        ph_fmt = "<8I"   # type offset vaddr paddr filesz memsz flags align
    elif ei_class == 2:
        (e_entry, e_phoff, e_phentsize, e_phnum) = (
            struct.unpack_from("<Q", data, 0x18)[0],
            struct.unpack_from("<Q", data, 0x20)[0],
            struct.unpack_from("<H", data, 0x36)[0],
            struct.unpack_from("<H", data, 0x38)[0])
        ph_fmt = "<IIQQQQQQ"  # type flags offset vaddr paddr filesz memsz align
    else:
        raise LoadError("bad ELF class")

    phdrs = []
    for i in range(e_phnum):
        f = struct.unpack_from(ph_fmt, data, e_phoff + i * e_phentsize)
        if ei_class == 1:
            p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz = f[:6]
        else:
            p_type, _flags, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz = f[:7]
        if p_type != 1 or p_memsz == 0:     # PT_LOAD only
            continue
        if p_filesz > p_memsz or p_offset + p_filesz > len(data):
            raise LoadError(f"bad PT_LOAD at 0x{p_paddr:08x}")
        phdrs.append((p_paddr, p_vaddr, p_offset, p_filesz, p_memsz))
    if not phdrs:
        raise LoadError("ELF has no PT_LOAD segments")

    segs = []
    for paddr, _v, off, filesz, memsz in phdrs:
        size = memsz if include_bss else filesz
        if size:
            body = data[off:off + filesz] + bytes(size - filesz)
            segs.append((paddr, body))
    if not segs:
        raise LoadError("ELF has no file-backed PT_LOAD data")
    segs.sort(key=lambda s: s[0])

    # e_entry is virtual; translate through the segment containing it
    entry = e_entry
    for paddr, vaddr, _o, _f, memsz in phdrs:
        if vaddr <= e_entry < vaddr + memsz:
            entry = e_entry - vaddr + paddr
            break
    return segs, entry


def merge_segments(segs, gap):
    """Merge address-sorted (addr, bytes) segments whose distance is at
    most 'gap' bytes (overlapping ones always); holes become zeros."""
    out = []
    for addr, body in segs:
        if out:
            pa, pb = out[-1]
            if addr <= pa + len(pb) + gap:
                buf = bytearray(pb)
                end = addr - pa + len(body)
                if end > len(buf):
                    buf += bytes(end - len(buf))
                buf[addr - pa:end] = body
                out[-1] = (pa, bytes(buf))
                continue
        out.append((addr, bytes(body)))
    return out


def make_frames(segs, entry):
    """Order the segments as frames: the one holding the entry last, the
    others in address order. Returns [(load_addr, payload, entry_field)]."""
    last = [i for i, (a, b) in enumerate(segs) if a <= entry < a + len(b)]
    if not last:
        raise LoadError(f"entry 0x{entry:08x} is not inside any loaded "
                        f"segment")
    k = last[0]
    order = [s for i, s in enumerate(segs) if i != k] + [segs[k]]
    frames = [(a, b, ENTRY_CONTINUE) for a, b in order[:-1]]
    frames.append((order[-1][0], order[-1][1], entry))
    return frames


def build_frame_header(load_addr, payload, entry):
    crc_pl = zlib.crc32(payload) & 0xFFFFFFFF
    head = struct.pack("<5I", MAGIC, load_addr, len(payload), entry, crc_pl)
    crc_hdr = zlib.crc32(head) & 0xFFFFFFFF
    return head + struct.pack("<I", crc_hdr)


def check_range(load_addr, size, entry):
    """Per-frame checks of the ROM (image_parse_header). entry is not
    checked for ENTRY_CONTINUE."""
    if size == 0:
        raise LoadError("empty image")
    if not (DDR_BASE <= load_addr < IMAGE_DDR_END) or size > IMAGE_DDR_END - load_addr:
        raise LoadError(f"image 0x{load_addr:08x}+0x{size:x} outside DDR "
                        f"0x{DDR_BASE:08x}-0x{IMAGE_DDR_END - 1:08x} "
                        f"(the last 4 KB hold the ROM CRC tables)")
    if entry == ENTRY_CONTINUE:
        return
    if entry & 3 or not (load_addr <= entry < load_addr + size):
        raise LoadError(f"entry 0x{entry:08x} misaligned or outside the image "
                        f"0x{load_addr:08x}-0x{load_addr + size - 1:08x}")


def check_frames(frames):
    """Check every frame and the sequence: only the last frame has a real
    entry."""
    if not frames:
        raise LoadError("no frames")
    for i, (addr, payload, entry) in enumerate(frames):
        last = i == len(frames) - 1
        if last == (entry == ENTRY_CONTINUE):
            raise LoadError("only the last frame may (and must) have a real "
                            "entry point")
        check_range(addr, len(payload), entry)


def flash_image(frames):
    """Flash layout: the frames back to back, each starting at a
    FLASH_ALIGN boundary (zero padding between them, never sent on the
    UART). Returns (bytes, [offset of each frame])."""
    out = bytearray()
    offs = []
    for addr, payload, entry in frames:
        out += bytes(-len(out) % FLASH_ALIGN)
        offs.append(len(out))
        out += build_frame_header(addr, payload, entry)
        out += payload
    return bytes(out), offs


# ---------------------------------------------------------------------------
# Serial helpers
# ---------------------------------------------------------------------------
class Link:
    """Serial port with a receive buffer and strict reply matching."""

    def __init__(self, ser):
        self.ser = ser
        self.rx = bytearray()

    def write(self, data):
        self.ser.write(data)

    def _fill(self, deadline):
        n = self.ser.in_waiting
        chunk = self.ser.read(n if n else 1)
        if chunk:
            self.rx += chunk
        elif time.monotonic() >= deadline:
            raise LoadError("timeout waiting for ROM, received "
                            f"{bytes(self.rx)!r}")

    def drain(self):
        self.ser.reset_input_buffer()
        self.rx.clear()

    def quiet(self, period, limit=2.0):
        """Discard input until nothing arrived for 'period' seconds."""
        self.rx.clear()
        t_end = time.monotonic() + limit
        last = time.monotonic()
        while time.monotonic() - last < period:
            if time.monotonic() > t_end:
                raise LoadError("ROM does not become silent")
            if self.ser.read(self.ser.in_waiting or 1):
                last = time.monotonic()

    def sync(self, timeout):
        """Send '?' until the prompt line arrives, then wait for silence."""
        self.drain()
        deadline = time.monotonic() + timeout
        next_cmd = 0.0
        while True:
            now = time.monotonic()
            if now >= next_cmd:
                self.write(SYNC_CMD)
                next_cmd = now + 1.0
            pos = self.rx.find(PROMPT)
            if pos >= 0 and self.rx.find(b"\n", pos) >= 0:
                break
            if now >= deadline:
                raise LoadError("no prompt from the boot ROM (reset the board "
                                "or use --no-wait), received "
                                f"{bytes(self.rx[-80:])!r}")
            self._fill(deadline + 1.0)
        # extra '?' may still produce prompts; wait until the ROM is silent
        self.quiet(QUIET)

    def byte(self, timeout):
        deadline = time.monotonic() + timeout
        while not self.rx:
            self._fill(deadline)
        b = self.rx[:1]
        del self.rx[:1]
        return bytes(b)

    def line(self, first, timeout):
        """Return first + the rest of the line (without CR/LF)."""
        deadline = time.monotonic() + timeout
        while b"\n" not in self.rx:
            try:
                self._fill(deadline)
            except LoadError:
                break
        nl = self.rx.find(b"\n")
        end = nl + 1 if nl >= 0 else len(self.rx)
        out = first + bytes(self.rx[:end])
        del self.rx[:end]
        return out.decode("ascii", "replace").strip()

    def take_rest(self):
        out = bytes(self.rx)
        self.rx.clear()
        return out


def reply(link, expected, timeout, what):
    """Read one protocol reply byte. Returns on 'expected', raises
    LoadError on "E <reason>" or on any unexpected byte."""
    b = link.byte(timeout)
    if b == expected:
        return
    if b == b"E":
        raise LoadError(f"{what}: " + link.line(b, 1.0))
    raise LoadError(f"{what}: unexpected reply {b + link.take_rest()!r} "
                    f"(expected {expected!r})")


def progress(sent, total, t0, out=sys.stderr):
    width = 40
    frac = sent / total if total else 1.0
    el = time.monotonic() - t0
    rate = sent / el if el > 0 else 0
    bar = "#" * int(frac * width)
    out.write(f"\r[{bar:<{width}}] {frac * 100:5.1f}% {sent}/{total} B "
              f"{rate / 1024:6.1f} KB/s")
    out.flush()


def _send_payload(link, payload, prog, quiet):
    """Send one payload in 64 KB blocks with '.' flow control."""
    sent = 0
    while sent < len(payload):
        blk = payload[sent:sent + BLOCK]
        link.write(blk)
        sent += len(blk)
        prog[0] += len(blk)
        if len(blk) == BLOCK:
            # Flow control: at most one 64 KB block in flight
            reply(link, b".", TMO_BLOCK, "transfer aborted")
        if not quiet:
            progress(prog[0], prog[1], prog[2])


def _final_reply(link):
    """Read the line after the payload; raise LoadError unless "OK"."""
    first = link.byte(TMO_FINAL)
    res = link.line(first, TMO_FINAL)
    if res == "OK":
        return
    if res == "CRC ERR":
        raise LoadError("ROM reported CRC ERR")
    if res.startswith("E "):
        raise LoadError("transfer aborted: " + res)
    raise LoadError(f"unexpected final reply {res!r}")


def send_frames(link, frames, quiet=False, wait=True, wait_timeout=TMO_SYNC):
    """Run the protocol for a frame sequence [(load_addr, payload, entry)]
    on an open Link. Raises LoadError on failure. Returns bytes received
    after the "OK\\r\\n" of the last frame (start of the program output)."""
    if wait:
        link.sync(wait_timeout)
    else:
        link.drain()

    total = sum(len(p) for _a, p, _e in frames)
    prog = [0, total, time.monotonic()]
    for i, (addr, payload, entry) in enumerate(frames):
        link.write(build_frame_header(addr, payload, entry))
        reply(link, b"K", TMO_HDR, f"segment {i + 1} header rejected")
        _send_payload(link, payload, prog, quiet)
        _final_reply(link)
        if entry != ENTRY_CONTINUE:
            break
        # Segment line, then the ROM waits for the next header
        seg = link.line(b"", TMO_SEGLINE)
        if not (seg.startswith(f"UART: segment {i + 1}:")
                and seg.endswith("more follow")):
            raise LoadError(f"segment {i + 1}: unexpected segment line "
                            f"{seg!r}")

    el = time.monotonic() - prog[2]
    if not quiet:
        sys.stderr.write("\n")
    sys.stderr.write(f"uart_load: {total} B in {len(frames)} segment(s) in "
                     f"{el:.2f} s ({total / el / 1024:.1f} KB/s), CRC OK\n")
    return link.take_rest()


def send_image(link, header, payload, quiet=False, wait=True,
               wait_timeout=TMO_SYNC):
    """One-frame load with a prebuilt header (kept for existing callers).
    Raises LoadError on failure. Returns bytes received after "OK\\r\\n"."""
    _m, addr, _s, entry, _c, _h = struct.unpack(HDR_FMT, header)
    if header != build_frame_header(addr, payload, entry):
        # Deliberately broken headers (tests) are sent as they are
        if wait:
            link.sync(wait_timeout)
        else:
            link.drain()
        link.write(header)
        reply(link, b"K", TMO_HDR, "header rejected")
        prog = [0, len(payload), time.monotonic()]
        _send_payload(link, payload, prog, quiet)
        if not quiet:
            sys.stderr.write("\n")
        _final_reply(link)
        return link.take_rest()
    return send_frames(link, [(addr, payload, entry)], quiet, wait,
                       wait_timeout)


# ---------------------------------------------------------------------------
# Terminal
# ---------------------------------------------------------------------------
def terminal(ser, pending=b""):
    import termios
    import tty

    sys.stderr.write("--- terminal, exit with Ctrl-] ---\n")
    out = sys.stdout.buffer
    if pending:
        out.write(pending)
        out.flush()
    stop = threading.Event()

    def reader():
        while not stop.is_set():
            try:
                data = ser.read(ser.in_waiting or 1)
            except Exception:
                break
            if data:
                out.write(data)
                out.flush()

    th = threading.Thread(target=reader, daemon=True)
    th.start()
    fd = sys.stdin.fileno()
    is_tty = os.isatty(fd)
    old = termios.tcgetattr(fd) if is_tty else None
    try:
        if is_tty:
            tty.setraw(fd)
        while True:
            ch = os.read(fd, 1)
            if not ch or ch == b"\x1d":     # EOF or Ctrl-]
                break
            ser.write(ch)
    finally:
        if is_tty:
            termios.tcsetattr(fd, termios.TCSADRAIN, old)
        stop.set()
        th.join(0.5)
        sys.stderr.write("\n--- exit ---\n")


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def auto_int(s):
    return int(s, 0)


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Load an ELF or binary into DDR through the VexiiRiscv "
                    "Arty boot ROM.")
    ap.add_argument("file", help="ELF or raw binary image")
    ap.add_argument("-p", "--port",
                    default=os.environ.get("ARTY_UART", DEFAULT_PORT),
                    help="serial port (default: $ARTY_UART or %(default)s)")
    ap.add_argument("-b", "--baud", type=int,
                    default=int(os.environ.get("ARTY_BAUD", DEFAULT_BAUD)),
                    help="baud rate (default: $ARTY_BAUD or %(default)s)")
    ap.add_argument("--no-wait", action="store_true",
                    help="do not synchronise on the ROM prompt ('?')")
    ap.add_argument("--wait-timeout", type=float, default=TMO_SYNC,
                    help="seconds to wait for the ROM prompt (default 10)")
    ap.add_argument("--addr", type=auto_int, default=DDR_BASE,
                    help="load address for raw binaries (default 0x80000000)")
    ap.add_argument("--entry", type=auto_int,
                    help="entry point (default: ELF e_entry or --addr)")
    ap.add_argument("--include-bss", action="store_true",
                    help="ELF: send zeroed .bss (memsz) tails too")
    ap.add_argument("--gap", type=auto_int, default=GAP_DEFAULT,
                    help="ELF: merge segments closer than this many bytes "
                         "into one frame (default 0x10000 = 64 KB)")
    ap.add_argument("--single", action="store_true",
                    help="ELF: one frame for all segments (holes as zeros), "
                         "for boot ROMs without segment support")
    ap.add_argument("--term", action="store_true",
                    help="stay in a simple terminal after the jump")
    ap.add_argument("--dry-run", metavar="OUT",
                    help="write the frames (flash image layout: frames back "
                         "to back, 4-byte aligned) to OUT instead of a "
                         "serial port")
    ap.add_argument("-q", "--quiet", action="store_true",
                    help="no progress bar")
    args = ap.parse_args(argv)

    data = open(args.file, "rb").read()
    try:
        if data[:4] == b"\x7fELF":
            segs, entry = parse_elf(data, args.include_bss)
            gap = (1 << 32) if args.single else args.gap
            segs = merge_segments(segs, gap)
            kind = "ELF"
        else:
            segs, entry = [(args.addr, data)], args.addr
            kind = "bin"
        if args.entry is not None:
            entry = args.entry
        frames = make_frames(segs, entry)
        check_frames(frames)
    except LoadError as e:
        sys.exit(f"uart_load: {e}")

    total = sum(len(p) for _a, p, _e in frames)
    img, offs = flash_image(frames)
    sys.stderr.write(f"uart_load: {args.file} ({kind}) {len(frames)} "
                     f"segment(s), {total} B, entry=0x{entry:08x}\n")
    for i, ((addr, payload, ent), off) in enumerate(zip(frames, offs)):
        hdr = build_frame_header(addr, payload, ent)
        _m, _a, _s, _e, crc_pl, crc_hdr = struct.unpack(HDR_FMT, hdr)
        what = "more follow" if ent == ENTRY_CONTINUE else f"last, entry=0x{ent:08x}"
        sys.stderr.write(
            f"uart_load:   segment {i + 1}: load=0x{addr:08x} "
            f"size={len(payload)} end=0x{addr + len(payload):08x} "
            f"crc=0x{crc_pl:08x} hdr_crc=0x{crc_hdr:08x} "
            f"image_off=0x{off:06x} ({what})\n")

    if args.dry_run:
        with open(args.dry_run, "wb") as f:
            f.write(img)
        sys.stderr.write(f"uart_load: frames written to {args.dry_run} "
                         f"({len(img)} B)\n")
        return 0

    try:
        import serial
    except ImportError:
        sys.exit("uart_load: pyserial is required (pip install pyserial)")

    try:
        ser = serial.Serial(args.port, args.baud, timeout=0.05)
    except serial.SerialException as e:
        sys.exit(f"uart_load: {e}")

    with ser:
        try:
            rest = send_frames(Link(ser), frames, args.quiet,
                               not args.no_wait, args.wait_timeout)
        except LoadError as e:
            sys.stderr.write("\n")
            sys.exit(f"uart_load: {e}")
        if args.term:
            terminal(ser, rest)
        elif rest:
            sys.stdout.buffer.write(rest)
    return 0


if __name__ == "__main__":
    sys.exit(main())
