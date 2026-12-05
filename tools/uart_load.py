#!/usr/bin/env python3
"""Load an image into DDR through the VexiiRiscv Arty boot ROM (UART).

Protocol (see hw/bootrom/main.c), all words little-endian:

  sync         host drains RX and sends '?' (repeated every second) until
               the ROM prints its prompt line "Waiting for image ...\\r\\n",
               then waits for 100 ms of silence. The ROM is now idle and
               prints nothing on its own (skipped with --no-wait).
  host -> ROM  header (24 B): magic 0x4C565242 ("BRVL"), load_addr, size,
               entry, crc32(payload), crc32(first 20 header bytes)
  ROM -> host  'K' (accepted) or "E <reason>\\r\\n" (rejected); this must be
               the very first byte received after the header
  host -> ROM  payload in 64 KB blocks; after every full block the host
               waits for '.' (or "E <reason>\\r\\n") as the next received
               byte before sending the next block
  ROM -> host  "OK\\r\\n" (crc ok) followed by "Jumping to 0x<entry>\\r\\n"
               and the jump, or "CRC ERR\\r\\n" / "E <reason>\\r\\n"
  Any other reply byte is a protocol error. After an error the ROM ignores
  RX until the line is silent for 50 ms and prints the prompt again.

Defaults: port $ARTY_UART or /dev/ttyUSB1, baud $ARTY_BAUD or 500000.

Input: an ELF (PT_LOAD segments are merged into one contiguous image
starting at the lowest physical address, entry taken from the ELF) or a
raw binary (--addr, --entry).

Typical use: the OpenSBI fw_payload (generic platform, FDT and Linux
built in), FW_TEXT_START = 0x80000000, which is also the default --addr:
  tools/uart_load.py build/tmp/deploy/images/arty-vexii/fw_payload.bin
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
GAP_WARN = 64 * 1024        # warn when PT_LOAD segments leave a bigger hole
HDR_FMT = "<6I"
HDR_SIZE = 24
BLOCK = 64 * 1024
DDR_BASE = 0x80000000
DDR_END = 0x90000000        # exclusive

# Seconds to wait for ROM replies
TMO_HDR = 2.0
TMO_BLOCK = 10.0            # 64 KB @ 500 kbaud = 1.3 s
TMO_FINAL = 5.0
TMO_SYNC = 10.0             # default for --wait-timeout (covers the DDR test)
QUIET = 0.1                 # silence after the prompt before the header


class LoadError(Exception):
    pass


# ---------------------------------------------------------------------------
# Image preparation
# ---------------------------------------------------------------------------
def parse_elf(data, include_bss=False):
    """Return (load_addr, image_bytes, entry) from an ELF file."""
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

    segs = []
    for i in range(e_phnum):
        f = struct.unpack_from(ph_fmt, data, e_phoff + i * e_phentsize)
        if ei_class == 1:
            p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz = f[:6]
        else:
            p_type, _flags, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz = f[:7]
        if p_type != 1 or p_memsz == 0:     # PT_LOAD only
            continue
        segs.append((p_paddr, p_vaddr, p_offset, p_filesz, p_memsz))
    if not segs:
        raise LoadError("ELF has no PT_LOAD segments")

    if include_bss:
        span = [(s[0], s[0] + s[4]) for s in segs]
    else:
        span = [(s[0], s[0] + s[3]) for s in segs if s[3]]
        if not span:
            raise LoadError("ELF has no file-backed PT_LOAD data")
    lo = min(a for a, _ in span)
    hi = max(b for _, b in span)
    end = None
    for a, b in sorted(span):
        if end is not None and a - end > GAP_WARN:
            sys.stderr.write(f"uart_load: warning: {a - end} B gap between "
                             f"PT_LOAD segments (0x{end:08x}-0x{a:08x}) is "
                             f"sent as zeros\n")
        end = b if end is None else max(end, b)
    img = bytearray(hi - lo)
    for paddr, _v, off, filesz, _m in segs:
        if filesz and paddr >= lo:
            img[paddr - lo:paddr - lo + filesz] = data[off:off + filesz]

    # e_entry is virtual; translate through the segment containing it
    entry = e_entry
    for paddr, vaddr, _o, _f, memsz in segs:
        if vaddr <= e_entry < vaddr + memsz:
            entry = e_entry - vaddr + paddr
            break
    return lo, bytes(img), entry


def build_frame_header(load_addr, payload, entry):
    crc_pl = zlib.crc32(payload) & 0xFFFFFFFF
    head = struct.pack("<5I", MAGIC, load_addr, len(payload), entry, crc_pl)
    crc_hdr = zlib.crc32(head) & 0xFFFFFFFF
    return head + struct.pack("<I", crc_hdr)


def check_range(load_addr, size, entry):
    if size == 0:
        raise LoadError("empty image")
    if not (DDR_BASE <= load_addr < DDR_END) or size > DDR_END - load_addr:
        raise LoadError(f"image 0x{load_addr:08x}+0x{size:x} outside DDR "
                        f"0x{DDR_BASE:08x}-0x{DDR_END - 1:08x}")
    if entry & 3 or not (load_addr <= entry < load_addr + size):
        raise LoadError(f"entry 0x{entry:08x} misaligned or outside the image "
                        f"0x{load_addr:08x}-0x{load_addr + size - 1:08x}")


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


def send_image(link, header, payload, quiet=False, wait=True,
               wait_timeout=TMO_SYNC):
    """Run the protocol on an open Link. Raises LoadError on failure.
    Returns bytes received after "OK\\r\\n" (start of the program output)."""
    if wait:
        link.sync(wait_timeout)
    else:
        link.drain()

    link.write(header)
    reply(link, b"K", TMO_HDR, "header rejected")

    total = len(payload)
    t0 = time.monotonic()
    sent = 0
    while sent < total:
        blk = payload[sent:sent + BLOCK]
        link.write(blk)
        sent += len(blk)
        if len(blk) == BLOCK:
            # Flow control: at most one 64 KB block in flight
            reply(link, b".", TMO_BLOCK, "transfer aborted")
        if not quiet:
            progress(sent, total, t0)

    first = link.byte(TMO_FINAL)
    res = link.line(first, TMO_FINAL)
    el = time.monotonic() - t0
    if not quiet:
        sys.stderr.write("\n")
    if res == "OK":
        sys.stderr.write(f"uart_load: {total} B in {el:.2f} s "
                         f"({total / el / 1024:.1f} KB/s), CRC OK\n")
        return link.take_rest()
    if res == "CRC ERR":
        raise LoadError("ROM reported CRC ERR")
    if res.startswith("E "):
        raise LoadError("transfer aborted: " + res)
    raise LoadError(f"unexpected final reply {res!r}")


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
    ap.add_argument("--term", action="store_true",
                    help="stay in a simple terminal after the jump")
    ap.add_argument("--dry-run", metavar="OUT",
                    help="write the frame (header + payload) to OUT "
                         "instead of a serial port")
    ap.add_argument("-q", "--quiet", action="store_true",
                    help="no progress bar")
    args = ap.parse_args(argv)

    data = open(args.file, "rb").read()
    try:
        if data[:4] == b"\x7fELF":
            load_addr, payload, entry = parse_elf(data, args.include_bss)
            kind = "ELF"
        else:
            load_addr, payload, entry = args.addr, data, args.addr
            kind = "bin"
        if args.entry is not None:
            entry = args.entry
        check_range(load_addr, len(payload), entry)
    except LoadError as e:
        sys.exit(f"uart_load: {e}")

    header = build_frame_header(load_addr, payload, entry)
    _m, _a, _s, _e, crc_pl, crc_hdr = struct.unpack(HDR_FMT, header)
    sys.stderr.write(
        f"uart_load: {args.file} ({kind}) load=0x{load_addr:08x} "
        f"size={len(payload)} entry=0x{entry:08x} crc=0x{crc_pl:08x} "
        f"hdr_crc=0x{crc_hdr:08x}\n")

    if args.dry_run:
        with open(args.dry_run, "wb") as f:
            f.write(header)
            f.write(payload)
        sys.stderr.write(f"uart_load: frame written to {args.dry_run} "
                         f"({HDR_SIZE + len(payload)} B)\n")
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
            rest = send_image(Link(ser), header, payload, args.quiet,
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
