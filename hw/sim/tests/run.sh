#!/usr/bin/env bash
# Simulation tests of the VexiiRiscv IP wrapper with the boot ROM (step E2.3).
#
# Usage: tests/run.sh <test>      (normally 'make -C hw/sim test-<test>')
#
# Tests:
#   rom-banner        tracked hw/bootrom/bootrom.mem: banner with version
#                     src-<8 hex>, misa/mhartid, DDR test (1 MB) PASS, prompt;
#                     the version equals a ROM rebuilt from hw/bootrom sources
#   rom-hello         uart_load.py --dry-run frame of examples/hello: K, OK,
#                     Jumping to 0x80000000, Hello from DDR, hart=0 a1=0,
#                     DDR content at the first instruction fetch from DDR
#   rom-neg           bad header CRC, range, entry (rest of the frame keeps
#                     coming), bad payload CRC, then a good frame -> hello
#   qspi-boot         sw[0]=1, hello frame in the flash at 0x400000: JEDEC ID,
#                     FIFO depth, time and rate, crc OK, DDR content, jump,
#                     Hello from DDR, no UART RX                    [E6.2-VS]
#   qspi-perf         256 KB frame from the flash at pBus latency 2/8/16/32:
#                     cycles per 32-bit word (<= 135), KB/s, 10.2 MB estimate
#                     (QSPI_PERF_L="..." latencies, QSPI_PERF_MAX_L: the bound
#                     is checked only up to this L, default 16: L = 32 is
#                     CPU bound, deviation O1 accepted in E6.2-VS)
#   qspi-fallback     (alias rom-qspi-fallback) sw[0]=1 with no controller
#                     (1 DECERR, no store to 0x9300xxxx), erased flash, bad
#                     magic, bad hdr_crc, bad payload CRC; sw[0]=0 (QSPI window
#                     untouched); each followed by a UART hello load
#   qspi-range        frame ending exactly at 0x8FFFF000 accepted, 1 byte
#                     longer -> range; over the UART and from the flash
#   qspi-full         (not in TESTS, ~6 min) build/flash/flash-img.bin (all
#                     frames parsed and checked in DDR) from the flash to the
#                     jump and the OpenSBI banner (FLASH_IMG, FULL_MAX_CYCLES)
# Segmented images (E6.2b-VS, ROM src-f078d58c and later):
#   qspi-seg          3 frames from the flash (odd sizes, padding, unaligned
#                     load, entry in the last frame): per-frame lines, total,
#                     DDR per segment, padding not written, one jump
#   qspi-seg-neg      frame 2 erased / bad hdr_crc / bad crc / range / magic /
#                     size beyond the flash end -> reason, UART hello
#   qspi-seg-end      (not in TESTS, ~12 min) non-last frame up to the flash
#                     end -> 'no last segment (flash end)', UART hello
#   uart-seg          2 frames over the UART (K/OK/segment line x2), and
#                     'E magic' for a bad frame after a non-last frame
#   axi-w-before-aw   rom + hello with random AXI jitter on both buses and a
#                     slave that accepts W before AW: mBus AWREADY only after
#                     the first W beat (mode 1) or after WLAST (mode 2), pBus
#                     AWREADY after W; plus out-of-order read data on mBus
#   rom-load          receive loop cost (flow controlled, pBus latency 2/8/16)
#                     and a 256 KB frame at the line rate (1600 cycles/char)
#                     with jitter
#   timer             CLINT test program (tests/timer/timer.S)
#   plic              PLIC + UART16550 level irq (tests/plic/plic.S)
#   plic-lite         part 1: PLIC + UART-Lite pulse irq, reproduces the lost
#                     pulse during claim..complete (tests/plic_lite/plic_lite.S)
#   plic-edge         PLIC rising edge gateway of source 3 (irq_edge[3] pulses,
#                     tests/plic_edge/plic_edge.S) on the probe model with the
#                     gateway monitor: no lost edge, coverage of the windows [E7.1b-V]
#   mtopi             Smaia mtopi CSR: IID/priority, delegation, OpenSBI-style
#                     handler loop (tests/mtopi/mtopi.S)              [E4-VS]
#   reboot            E10.3: OpenSBI PAYLOAD_SRST=reboot (make opensbi-srst-reboot)
#                     booted by the ROM from the QSPI flash model (sw[0]=1):
#                     'Platform Reboot Device : syscon-reboot', SRST cold
#                     reboot -> syscon read + write of 0x94000008 (bit 3) ->
#                     SoC reset model (tb_soc.cpp) -> boot ROM banner, DDR
#                     test, QSPI boot and OpenSBI banner again (one reset);
#                     with and without AXI jitter (REBOOT_VARIANTS). Negative:
#                     PAYLOAD_SRST=shutdown -> SRST returns an error, no
#                     GPIO2 access after the jump, no reset (SRST_HOLD,
#                     REBOOT_NEG_POST cycles observed after the SRST call)
#   opensbi           OpenSBI 1.4 fw_payload (simulation variant, make
#                     opensbi-sim) preloaded into the DDR model, stub ROM;
#                     banner values, PAYLOAD RESULT: PASS, FDT no-map, timer
#                     windows, IPI, misaligned, Smaia/MTOPI probe; variants
#                     OSBI_VARIANTS (base jitter ooo jitter-ooo)      [E4-VS]
#
# Environment: BUILD, MAKE, JITTER=1 (+jitter on all runs), TRACE=1 (FST per
# run), UART_KIND (16550 | lite), UART_CYCLES (fixed cycles per UART byte;
# default for the 16550: none, the model derives the character time from the
# divisor the software programs, 16 x 10 x 10 = 1600 cycles = 507812 bd at
# 81.25 MHz for the ROM; lite: 1760), UART_DIV (16550 divisor expected from the
# ROM, default 10), ROM_IMG (ROM image, default tracked hw/bootrom/bootrom.mem).
# Exit code 0 = PASS.

set -u
SIM_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TOP=$(cd "$SIM_DIR/../.." && pwd)
BUILD=${BUILD:-$SIM_DIR/build}
MAKE=${MAKE:-make}
JITTER=${JITTER:-0}
TRACE=${TRACE:-0}
# UART_KIND=16550 (default, ROM src-73887194 and later) or lite (AXI UART-Lite,
# ROM src-7e6a0cfd of E2.3 part 1, e.g. ROM_IMG=build/rom-7e6a0cfd/bootrom.mem)
UART_KIND=${UART_KIND:-16550}
UART_CYCLES=${UART_CYCLES:-}
UART_DIV=${UART_DIV:-10}
if [ "$UART_KIND" = lite ]; then UART_CYCLES=${UART_CYCLES:-1760}; UART_SEL=(); else UART_SEL=(+uart16550); fi
# UART_CHAR: character time in cycles the checks compare against
if [ -n "$UART_CYCLES" ]; then
    UART_CHAR=$UART_CYCLES; UART_TX=(+tx_cycles="$UART_CYCLES"); UART_RX=(+rx_cycles="$UART_CYCLES")
else
    UART_CHAR=$((16 * UART_DIV * 10)); UART_TX=(); UART_RX=()   # rate from the programmed divisor (8N1)
fi
ROM=${ROM_IMG:-$TOP/hw/bootrom/bootrom.mem}
# QSPI model as in the block design: C_NUM_TRANSFER_BITS = 32, SCK = clock / 4
# (8 x 4 = 32 cycles per byte), STARTUPE2 swallowing the first 3 SCK cycles
QSPI_ARGS=(+qspi_bits=32 +qspi_byte_cycles=32 +qspi_startup_lost=3)
CPU_HZ=81250000
UART=("${UART_SEL[@]}" "${UART_RX[@]}" "${UART_TX[@]}")
LOGS=$BUILD/logs
FRAMES=$BUILD/frames
MODEL=$BUILD/model_soc/Vvexii_axi
mkdir -p "$LOGS" "$FRAMES"

TEST=${1:?usage: run.sh <test>}
FAILS=0
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; FAILS=$((FAILS + 1)); }
info() { echo "INFO: $*"; }

mk() { $MAKE --no-print-directory -s -C "$SIM_DIR" "$@" >/dev/null || { echo "FAIL: make $*"; exit 1; }; }

# run <name> <plusargs...>; sets RC and LOG
run() {
    local name=$1; shift
    LOG=$LOGS/$name.log
    local extra=()
    [ "$JITTER" = 1 ] && extra+=("+jitter=11")
    [ "$TRACE" = 1 ] && extra+=("+trace=$LOGS/$name.fst")
    local t0=$SECONDS
    "$MODEL" "$@" "${extra[@]}" +txlog="$LOGS/$name.tx" >"$LOG" 2>&1
    RC=$?
    info "$name: rc=$RC, $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1), $((SECONDS - t0)) s, log $LOG"
}

has() { grep -aqF -- "$2" "$1"; }
no_overrun() {   # $1 = log: overrun counter of the selected UART model is 0
    if [ "$UART_KIND" = 16550 ]; then grep -aqE "UART16550: rx_pops=[0-9]+ rx_overruns=0 " "$1"
    else grep -aqE "UART: tx=[0-9]+ rx_pops=[0-9]+ rx_overruns=0 " "$1"; fi
}

# line_rate <log> [rx]: every TX character (and with 'rx' every host RX byte)
# took exactly UART_CHAR cycles (16550 only)
line_rate() {
    [ "$UART_KIND" = 16550 ] || return 0
    local t r
    t=$(sed -nE 's/.*UART16550 line: TX ([0-9]+) chars at ([0-9]+)\.\.([0-9]+) cycles\/char.*/\1 \2 \3/p' "$1")
    set -- "$1" "${2:-}" $t
    [ "${4:-x}" = "$UART_CHAR" ] && [ "${5:-x}" = "$UART_CHAR" ] &&
        pass "UART TX line rate: ${3} chars, each $UART_CHAR cycles" || fail "UART TX line rate: '${t}' (expected $UART_CHAR)"
    if [ "$2" = rx ]; then
        r=$(sed -nE 's/.*UART host RX: ([0-9]+) bytes sent at ([0-9]+)\.\.([0-9]+) cycles\/byte.*/\1 \2 \3/p' "$1")
        set -- $r
        [ "${2:-x}" = "$UART_CHAR" ] && [ "${3:-x}" = "$UART_CHAR" ] &&
            pass "UART host RX line rate: $1 bytes, each $UART_CHAR cycles" || fail "UART host RX line rate: '$r' (expected $UART_CHAR)"
    fi
}

common_checks() {   # $1 = log
    has "$1" "AXI protocol violations by the masters: 0" && pass "no AXI protocol violations (VALID/payload hold, W count, AxSIZE/BURST, 4 KB, ID, constants)" ||
        { fail "AXI protocol violations"; grep -a "VIOLATION" "$1" | head -5; }
    has "$1" "TRAP" && fail "TRAP in the console" || true
}

# qspi_checks <log> <verbose 0|1> [label]: QSPI model without warnings,
# overruns, empty DRR reads or garbled commands; SS0 released at the end
qspi_checks() {
    local l=$1 pre=${3:-}
    grep -aq "QSPI: bytes=.*unknown 0).*warnings=0 (model) + 0 (flash)" "$l" &&
        pass "${pre}QSPI model: no warnings, no unknown flash command" || { fail "${pre}QSPI model warnings"; grep -a "WARNING" "$l" | head -5; }
    grep -aq "garbled commands=0, rx_overruns=0 tx_drops=0 drr_empty_reads=0, SS0 at the end=released" "$l" &&
        pass "${pre}QSPI: no garbled command, no FIFO overrun/drop, no empty DRR read, SS0 released" ||
        fail "${pre}QSPI: $(grep -a 'garbled commands' "$l" | sed 's/^.*QSPI: //')"
    if [ "${2:-0}" = 1 ]; then
        grep -a "QSPI window\|QSPI: bytes=\|QSPI: SS0\|QSPI READ data phase" "$l" | sed 's/^.*: \(QSPI\)/INFO:   \1/'
    fi
}

hx() { printf 0x%08x "$1"; }
crc_of() { python3 -c 'import sys,zlib; print("0x%08x" % zlib.crc32(open(sys.argv[1],"rb").read()))' "$1"; }

# seg_frames: frames s1, s2 (non-last) and hello (last) of the segment tests,
# the 3-frame flash image and the check_mem list (E6.2b-VS)
seg_frames() {
    python3 - "$FRAMES" <<'PY'
import random, sys
r = random.Random(17)
open(sys.argv[1] + "/s1.payload", "wb").write(r.randbytes(1001))
open(sys.argv[1] + "/s2.payload", "wb").write(r.randbytes(2050))
open(sys.argv[1] + "/guard3.bin", "wb").write(b"\xcc" * 3)
PY
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/s1.frm" --payload "$FRAMES/s1.payload" --addr 0x80100000 --entry 0xffffffff
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/s2.frm" --payload "$FRAMES/s2.payload" --addr 0x80200003 --entry 0xffffffff
    python3 "$SIM_DIR/scripts/mkframe.py" --cat --align 4 "$FRAMES/seg_123.flash" "$FRAMES/s1.frm" "$FRAMES/s2.frm" "$FRAMES/hello.frm"
    S2_OFF=$((0x400000 + (24 + 1001 + 3) / 4 * 4))
    S3_OFF=$((S2_OFF + (24 + 2050 + 3) / 4 * 4))
    info "flash: s1 @0x400000 (1025 B + 3 pad), s2 @$(hx $S2_OFF) (2074 B + 2 pad), hello @$(hx $S3_OFF); image $(stat -c %s "$FRAMES/seg_123.flash") B"
    # the 3 bytes after s1, the 3 bytes before and after s2 keep the DDR model fill 0xCC
    SEG_CHK=(+check_mem=0x80100000:"$FRAMES/s1.payload" +check_mem=0x80200003:"$FRAMES/s2.payload"
             +check_mem=0x80000000:"$FRAMES/hello.payload" +check_mem=0x801003e9:"$FRAMES/guard3.bin"
             +check_mem=0x80200000:"$FRAMES/guard3.bin" +check_mem=0x80200805:"$FRAMES/guard3.bin")
    SEG_UART_HELLO=(+rx="$FRAMES/hello.frm" +rx_proto +expect="Waiting for image" +expect="K" +expect="OK"
        +expect="UART: segment 1: 0x80000000 + 773 B, crc $(crc_of "$FRAMES/hello.payload"), last"
        +expect="Jumping to 0x80000000" +expect="Hello from DDR" +check_mem=0x80000000:"$FRAMES/hello.payload"
        +check_mem=0x80100000:"$FRAMES/s1.payload" +fail_on=TRAP +fail_on="E " +max_cycles=$MAXC_ROM +post_cycles=2000)
}

seg_mem_checks() {
    has "$1" "check_mem: DDR model holds the image (all 6 regions)" &&
        pass "DDR: every segment equals its payload; padding not written (3 B after s1, 3 B before/after s2 still 0xCC)" ||
        { fail "DDR content"; grep -a "check_mem" "$1" | sed 's/^/  /'; }
}

# seg_uart_hello_checks <name> <failure line>: QSPI failed after segment 1,
# UART hello loaded, DDR (segment 1 from the flash + hello), one jump
seg_uart_hello_checks() {
    has "$LOG" "RESULT: PASS" && pass "[$1] segment 1 OK, '$2', UART: K, OK, segment line, Jumping, Hello from DDR" ||
        fail "[$1] $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
    has "$LOG" "check_mem: DDR model holds the image (all 2 regions)" && pass "[$1] DDR: hello (UART) and segment 1 (flash)" || fail "[$1] DDR content"
    [ "$(tr -d '\r' <"$TX" | grep -ac 'Jumping to')" = 1 ] && pass "[$1] exactly one 'Jumping' (after the UART load)" || fail "[$1] jump count"
    no_overrun "$LOG" && pass "[$1] no UART RX overrun" || fail "[$1] UART RX overrun"
    common_checks "$LOG"
}

hello_frame() {
    mk hello
    python3 "$TOP/tools/uart_load.py" "$BUILD/hello/hello.elf" --dry-run "$FRAMES/hello.frm" \
        >"$FRAMES/hello.uart_load.txt" 2>&1 || { echo "FAIL: uart_load.py --dry-run"; cat "$FRAMES/hello.uart_load.txt"; exit 1; }
    tail -c +25 "$FRAMES/hello.frm" >"$FRAMES/hello.payload"
}

ROM_EXP=(+expect="VexiiRiscv Arty A7-35 boot ROM src-" +expect="misa=0x40141101 mhartid=0x00000000"
         +expect="DDR test" +expect="PASS" +expect="Waiting for image")
HELLO_EXP=(+expect="Waiting for image" +expect="K" +expect="OK" +expect="Jumping to 0x80000000"
           +expect="Hello from DDR" +expect="hart=0 a1=0x00000000 pc=0x8" +expect="blink 0")
# memory test: 1 MB, ~30 M cycles; hello at UART_CHAR cycles per byte
MAXC_ROM=60000000

check_hello_log() {   # $1 = log
    has "$1" "RESULT: PASS" && pass "K, OK, Jumping to 0x80000000, Hello from DDR, hart=0 a1=0x00000000, blink 0" ||
        fail "hello run ($(grep -a 'RESULT\|missing' "$1" | head -2 | tr '\n' ' '))"
    has "$1" "check_mem: DDR model holds the image" && pass "DDR holds the payload at the first instruction fetch from DDR (fence; fence.i done)" ||
        fail "DDR content at the jump"
    no_overrun "$1" && pass "no UART RX overrun" || fail "UART RX overrun"
    line_rate "$1" rx
    common_checks "$1"
}

case $TEST in
rom-banner)
    mk model-soc
    run rom-banner +rom="$ROM" "${UART[@]}" "${ROM_EXP[@]}" +fail_on=TRAP +fail_on=FAIL +max_cycles=$MAXC_ROM +post_cycles=20000
    has "$LOG" "RESULT: PASS" && pass "banner, misa=0x40141101 (RV32IMA+S+U), mhartid=0, DDR test PASS, prompt" || fail "banner run"
    common_checks "$LOG"
    banner=$(tr -d '\r' <"$LOGS/rom-banner.tx" | grep -m1 "^VexiiRiscv Arty A7-35 boot ROM")
    echo "$banner" | grep -qxE "VexiiRiscv Arty A7-35 boot ROM src-[0-9a-f]{8}" && pass "banner '$banner'" || fail "banner format: '$banner'"
    tr -d '\r' <"$LOGS/rom-banner.tx" | grep -a "DDR test" | sed 's/^/INFO:   ROM: /'
    # the tracked image must be what the sources build (same version, same bytes)
    mk rom
    tracked=$(python3 -c 'import sys,re; b=b"".join(int(l,16).to_bytes(4,"little") for l in open(sys.argv[1]) if re.match(r"^[0-9a-fA-F]{8}$",l.strip())); m=re.search(rb"src-[0-9a-f]{8}",b); print(m.group().decode() if m else "")' "$ROM")
    [ -n "$tracked" ] && [ "${banner##* }" = "$tracked" ] && pass "banner version = version in $ROM ($tracked)" || fail "banner '${banner##* }' vs image '$tracked'"
    if cmp -s <(grep -v '^@' "$BUILD/rom/bootrom.mem") <(grep -v '^@' "$TOP/hw/bootrom/bootrom.mem"); then
        pass "hw/bootrom/bootrom.mem == ROM rebuilt from the current sources ($BUILD/rom/bootrom.mem)"
    else
        fail "tracked hw/bootrom/bootrom.mem differs from a rebuild of the current sources"
    fi
    nw=$(sed -nE 's/.*ROM\/BRAM writes=([0-9]+).*/\1/p' "$LOG")
    [ "${nw:-0}" -gt 0 ] && pass "pBus writes to the ROM/BRAM at 0x0 (.bss, stack): $nw, ROM ran from them" || fail "no pBus writes at 0x0"
    if [ "$UART_KIND" = 16550 ]; then
        has "$LOG" "UART16550: divisor $UART_DIV, LCR 0x03, $UART_CHAR cycles/char" &&
            pass "UART16550 init: divisor $UART_DIV, LCR 0x03 (8N1) -> 16 x $UART_DIV x 10 = $UART_CHAR cycles/char ($((CPU_HZ / (16 * UART_DIV))) bd)" ||
            fail "UART16550 divisor/LCR ($(grep -a 'divisor' "$LOG"))"
        line_rate "$LOG"
    fi
    has "$LOG" "pBus: reads=" && grep -a "pBus: reads=\|mBus: AR=\|UART16550:" "$LOG" | sed 's/^.*: \(.Bus\|UART16550\)/INFO:   \1/'
    ;;
rom-hello)
    mk model-soc; hello_frame
    info "frame: $(tr '\n' ' ' <"$FRAMES/hello.uart_load.txt")"
    run rom-hello +rom="$ROM" "${UART[@]}" +rx="$FRAMES/hello.frm" +rx_proto "${HELLO_EXP[@]}" \
        +check_mem=0x80000000:"$FRAMES/hello.payload" +fail_on=TRAP +fail_on="CRC ERR" +fail_on="E " \
        +tx_end='Jumping to 0x80000000\r\n' \
        +max_cycles=$MAXC_ROM +post_cycles=2000
    check_hello_log "$LOG"
    has "$LOG" "tx_end: last character left the UART before the jump" &&
        pass "TEMT before the jump: 'Jumping to 0x80000000\\r\\n' completely sent before the first fetch from DDR" ||
        fail "UART TX not drained at the jump ($(grep -a 'first instruction fetch from DDR' "$LOG"))"
    grep -a "first instruction fetch from DDR" "$LOG" | sed 's/^.*: first/INFO:   first/'
    sl="UART: segment 1: 0x80000000 + $(stat -c %s "$FRAMES/hello.payload") B, crc $(crc_of "$FRAMES/hello.payload"), last"
    tr -d '\r' <"$LOGS/rom-hello.tx" | grep -aqxF "$sl" && pass "one-frame image: '$sl' after OK" || fail "no line '$sl'"
    [ "$(tr -d '\r' <"$LOGS/rom-hello.tx" | grep -ac 'Jumping to')" = 1 ] && pass "exactly one 'Jumping'" || fail "jump count"
    tr -d '\r' <"$LOGS/rom-hello.tx" | grep -a "Hello\|hart=" | sed 's/^/INFO:   console: /'
    ;;
rom-neg)
    mk model-soc; hello_frame
    P=$FRAMES/hello.payload
    PSIZE=$(stat -c %s "$P")
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg1.frm" --payload "$P" --bad-hdr-crc
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg2.frm" --payload "$P" --addr 0x70000000
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg3.frm" --payload "$P" --entry $((0x80000000 + PSIZE + 0x100))
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg4.frm" --payload "$P" --bad-data-crc
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg5.frm" --payload "$P"
    cmp -s "$FRAMES/neg5.frm" "$FRAMES/hello.frm" && pass "mkframe.py frame == uart_load.py --dry-run frame" || fail "mkframe.py and uart_load.py frames differ"
    # frame 4 (0-based) is a good frame with a line overrun injected after payload byte 100
    python3 "$SIM_DIR/scripts/mkframe.py" --cat "$FRAMES/neg.frm" "$FRAMES/neg1.frm" "$FRAMES/neg2.frm" \
        "$FRAMES/neg3.frm" "$FRAMES/neg4.frm" "$FRAMES/hello.frm" "$FRAMES/hello.frm"
    run rom-neg +rom="$ROM" "${UART[@]}" +rx="$FRAMES/neg.frm" +rx_proto +rx_send_rest +rx_oe_at=4:100 \
        +expect="E hdr-crc" +expect="E range" +expect="E entry" +expect="CRC ERR" +expect="E overrun" +expect="OK" \
        +expect="Jumping to 0x80000000" +expect="Hello from DDR" +expect="hart=0 a1=0x00000000" \
        +check_mem=0x80000000:"$P" +fail_on=TRAP +max_cycles=150000000 +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "E hdr-crc, E range, E entry, CRC ERR, then OK + Hello from DDR" || fail "negative sequence ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    has "$LOG" "host: header rejected: E hdr-crc" && pass "bad header CRC -> 'E hdr-crc' before the payload" || fail "E hdr-crc"
    has "$LOG" "host: header rejected: E range" && pass "load_addr 0x70000000 -> 'E range'" || fail "E range"
    has "$LOG" "host: header rejected: E entry" && pass "entry outside the image -> 'E entry'" || fail "E entry"
    has "$LOG" "host: CRC ERR" && pass "corrupted payload CRC -> 'CRC ERR'" || fail "CRC ERR"
    has "$LOG" "host: aborted: E overrun" && pass "line overrun (LSR.OE) injected during the payload -> 'E overrun'" || fail "E overrun"
    has "$LOG" "host: OK" && pass "next correct frame accepted" || fail "good frame after errors"
    has "$LOG" "check_mem: DDR model holds the image" && pass "DDR content of the good frame" || fail "DDR content"
    [ "$(grep -ac "keeps sending the rest" "$LOG")" = 3 ] && pass "rest of each rejected frame sent (3x) and drained by the ROM" || fail "rest of rejected frames not sent"
    tr -d '\r' <"$LOGS/rom-neg.tx" >"$LOGS/rom-neg.txt"
    bad=$(awk '/^(E |K?CRC ERR)/ { getline nxt; if (nxt != "Waiting for image on UART (h = help)") print "after [" $0 "]: [" nxt "]" }' "$LOGS/rom-neg.txt")
    [ -z "$bad" ] && pass "after every error the next console line is the prompt" || fail "unexpected output after an error: $bad"
    QUIET=$((CPU_HZ / 20))
    while read -r q; do
        [ "$q" -ge "$QUIET" ] && pass "prompt after $q cycles of RX silence (>= $QUIET = 50 ms)" || fail "prompt after only $q cycles (< $QUIET)"
    done < <(sed -nE 's/.*prompt ([0-9]+) cycles after the last RX byte.*/\1/p' "$LOG")
    common_checks "$LOG"
    ;;
qspi-boot)
    # E6.2-VS (1): small frame (hello) in the flash at 0x400000, sw[0]=1;
    # QSPI model in 32-bit mode, SCK ratio 4, STARTUPE2 swallowing 3 clocks
    mk model-soc; hello_frame
    run qspi-boot +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/hello.frm" \
        +expect="Boot from QSPI flash (sw[0]=1), image at 0x00400000" \
        +expect="QSPI: JEDEC ID 0x00012018 (16 MB), FIFO 256 words" \
        +expect="QSPI: image load=0x80000000 size=$(stat -c %s "$FRAMES/hello.payload") entry=0x80000000" \
        +expect="crc 0x$(python3 -c 'import sys,zlib; print("%08x" % zlib.crc32(open(sys.argv[1],"rb").read()))' "$FRAMES/hello.payload") OK" \
        +expect="Jumping to 0x80000000" +expect="Hello from DDR" +expect="hart=0 a1=0x00000000 pc=0x8" +expect="blink 0" \
        +check_mem=0x80000000:"$FRAMES/hello.payload" +tx_end='Jumping to 0x80000000\r\n' \
        +fail_on=TRAP +fail_on="QSPI boot failed" +fail_on="Waiting for image" +max_cycles=$MAXC_ROM +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "JEDEC ID 0x00012018 (16 MB), FIFO 256 words, header, crc OK, Jumping to 0x80000000, Hello from DDR" ||
        fail "QSPI boot ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    tl=$(tr -d '\r' <"$LOGS/qspi-boot.tx" | grep -a "^QSPI: [0-9]* B in")
    echo "$tl" | grep -qE "^QSPI: [0-9]+ B in [0-9]+ ms \([0-9]+ KB/s\), 1 segment OK$" && pass "time/rate line: '$tl'" || fail "time/rate line: '$tl'"
    sl="QSPI: segment 1: 0x80000000 + $(stat -c %s "$FRAMES/hello.payload") B, crc $(crc_of "$FRAMES/hello.payload") OK"
    tr -d '\r' <"$LOGS/qspi-boot.tx" | grep -aqxF "$sl" && pass "segment line '$sl'" || fail "no segment line '$sl'"
    tr -d '\r' <"$LOGS/qspi-boot.tx" | grep -aqF "(segment 1 at 0x00400000, last)" && pass "header line ends with '(segment 1 at 0x00400000, last)'" || fail "header line: no '(segment 1 at 0x00400000, last)'"
    has "$LOG" "check_mem: DDR model holds the image" && pass "DDR == payload at the first instruction fetch from DDR" || fail "DDR content at the jump"
    has "$LOG" "tx_end: last character left the UART before the jump" && pass "UART TX drained before the jump" || fail "UART TX not drained at the jump"
    [ "$(tr -d '\r' <"$LOGS/qspi-boot.tx" | grep -ac 'Jumping to')" = 1 ] && pass "exactly one jump" || fail "jump count"
    grep -aq "UART16550: rx_pops=0 " "$LOG" && pass "nothing received over the UART (pure QSPI boot)" || fail "UART RX used"
    qspi_checks "$LOG" 1
    common_checks "$LOG"
    grep -a "flash cmd\|STARTUPE2" "$LOG" | sed 's/^.*QSPI /INFO:   /'
    tr -d '\r' <"$LOGS/qspi-boot.tx" | grep -a "^QSPI\|^Boot from" | sed 's/^/INFO:   console: /'
    ;;
qspi-perf)
    # E6.2-VS (2): 256 KB frame from the flash, pBus latency L = 2, 8, 16, 32
    # (QSPI registers: L + qspi_axi_cycles); cycles per 32-bit word in the
    # READ data phase vs the SPI bound 32 bits x SCK ratio 4 = 128
    mk model-soc hello
    B=$BUILD/hello/hello.bin
    [ -f "$FRAMES/qspi256k.frm" ] || python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/qspi256k.frm" --payload "$B" \
        --pad-to 262144 --seed 7 --payload-out "$FRAMES/qspi256k.payload"
    PERF_L=${QSPI_PERF_L:-2 8 16 32}
    for L in $PERF_L; do
        ( run "qspi-perf-L$L" +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +io_lat=$L +qspi_img="$FRAMES/qspi256k.frm" \
              +expect="QSPI: JEDEC ID 0x00012018 (16 MB), FIFO 256 words" +expect="QSPI: image load=0x80000000 size=262144 entry=0x80000000" \
              +expect=" OK" +expect="Jumping to 0x80000000" +expect="Hello from DDR" \
              +check_mem=0x80000000:"$FRAMES/qspi256k.payload" +fail_on=TRAP +fail_on="QSPI boot failed" \
              +max_cycles=100000000 +post_cycles=2000 >/dev/null ) &
    done
    wait
    printf 'INFO: %-4s %-12s %-10s %-10s %-9s %-12s %s\n' L "cyc/word" "KB/s(SPI)" "ROM ms" "ROM KB/s" "SS idle" "10.2 MB (s)"
    for L in $PERF_L; do
        LOG=$LOGS/qspi-perf-L$L.log
        has "$LOG" "RESULT: PASS" && pass "L=$L: 256 KB frame, crc OK, DDR content, Hello from DDR" || fail "L=$L: $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
        has "$LOG" "check_mem: DDR model holds the image" && pass "L=$L: DDR content" || fail "L=$L: DDR content"
        qspi_checks "$LOG" 0
        common_checks "$LOG"
        cpw=$(sed -nE 's/.*QSPI READ data phase: .* largest 262144 bytes, ([0-9.]+) cycles\/word.*/\1/p' "$LOG")
        idle=$(sed -nE 's/.*SS0 asserted without shifting=([0-9]+) cycles.*/\1/p' "$LOG")
        read -r ms kbs < <(tr -d '\r' <"$LOGS/qspi-perf-L$L.tx" | sed -nE 's/^QSPI: 262144 B in ([0-9]+) ms \(([0-9]+) KB\/s\).*/\1 \2/p')
        awk -v c="${cpw:-0}" -v L=$L -v ms="${ms:-0}" -v kbs="${kbs:-0}" -v idle="${idle:-0}" -v hz=$CPU_HZ 'BEGIN {
            spi = hz * 4 / c / 1024; t = 10229616 / 4 * c / hz;
            printf "INFO: %-4s %-12.2f %-10.0f %-10s %-9s %-12s %.2f (data phase only), %.2f (at the ROM rate)\n", L, c, spi, ms, kbs, idle, t, 10229616 / 1024 / kbs }'
        if awk -v c="${cpw:-9999}" 'BEGIN { exit !(c <= 135) }'; then pass "L=$L: $cpw cycles/word <= 135"
        elif [ "$L" -gt "${QSPI_PERF_MAX_L:-16}" ]; then info "L=$L: $cpw cycles/word > 135 (CPU bound; above QSPI_PERF_MAX_L, not checked)"
        else fail "L=$L: $cpw cycles/word > 135 (CPU bound)"; fi
    done
    ;;
rom-qspi-fallback|qspi-fallback)
    # E6.2-VS (3): every QSPI failure falls back to the UART loader, which
    # then loads hello at 500 kbaud; sw[0]=0 never touches the QSPI window
    mk model-soc; hello_frame
    P=$FRAMES/hello.payload
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/qmagic.frm" --payload "$P" --bad-magic
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/qhdrcrc.frm" --payload "$P" --bad-hdr-crc
    python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/qcrc.frm" --payload "$P" --bad-data-crc
    UH=(+rx="$FRAMES/hello.frm" +rx_proto +expect="Waiting for image" +expect="K" +expect="OK" +expect="Jumping to 0x80000000"
        +expect="Hello from DDR" +expect="hart=0 a1=0x00000000" +check_mem=0x80000000:"$P" +fail_on=TRAP +fail_on="E "
        +max_cycles=$MAXC_ROM +post_cycles=2000)
    # name : sw : flash args : reason
    for v in "qfb-nodev:1:+qspi_absent:no controller" \
             "qfb-erased:1::no image (erased flash)" \
             "qfb-magic:1:+qspi_img=$FRAMES/qmagic.frm:magic" \
             "qfb-hdrcrc:1:+qspi_img=$FRAMES/qhdrcrc.frm:hdr-crc" \
             "qfb-crc:1:+qspi_img=$FRAMES/qcrc.frm:CRC ERR" \
             "qfb-sw0:0:+qspi_img=$FRAMES/hello.frm:"; do
        IFS=: read -r name sw fa reason <<<"$v"
        if [ -n "$reason" ]; then ex=(+expect="Boot from QSPI flash (sw[0]=1)" +expect="QSPI boot failed: $reason, falling back to UART")
        else ex=(+fail_on="Boot from QSPI"); fi
        # shellcheck disable=SC2086
        ( run "$name" +rom="$ROM" "${UART[@]}" +sw=$sw "${QSPI_ARGS[@]}" $fa "${ex[@]}" "${UH[@]}" >/dev/null ) &
    done
    wait
    for v in nodev erased magic hdrcrc crc sw0; do
        LOG=$LOGS/qfb-$v.log; TX=$LOGS/qfb-$v.tx
        msg=$(tr -d '\r' <"$TX" | grep -a "QSPI boot failed" || echo "(no QSPI attempt)")
        has "$LOG" "RESULT: PASS" && pass "[$v] '$msg', UART hello: K, OK, Jumping, Hello from DDR" ||
            fail "[$v] $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
        has "$LOG" "check_mem: DDR model holds the image" && pass "[$v] DDR holds the UART loaded hello at the jump" || fail "[$v] DDR content"
        [ "$(tr -d '\r' <"$TX" | grep -ac 'Jumping to')" = 1 ] && pass "[$v] exactly one jump (after the UART load)" || fail "[$v] jump count"
        no_overrun "$LOG" && pass "[$v] no UART RX overrun" || fail "[$v] UART RX overrun"
        line_rate "$LOG" rx
        common_checks "$LOG"
        win=$(sed -nE 's/.*QSPI window 0x93000000: pBus reads=([0-9]+) writes=([0-9]+).*/\1 \2/p' "$LOG")
        dec=$(sed -nE 's/.*pBus: reads=.* DECERR=([0-9]+)$/\1/p' "$LOG")
        case $v in
        nodev)
            [ "$dec" = 1 ] && pass "[nodev] exactly 1 DECERR on pBus ($(grep -a 'pBus DECERR' "$LOG" | sed 's/^.*: pBus/pBus/'))" || fail "[nodev] DECERR count $dec"
            [ "$win" = "1 0" ] && pass "[nodev] QSPI window: 1 read (probe), 0 writes" || fail "[nodev] QSPI window accesses: '$win'" ;;
        sw0)
            [ "$win" = "0 0" ] && pass "[sw0] QSPI window untouched: 0 reads, 0 writes" || fail "[sw0] QSPI window accesses: '$win'"
            [ "$dec" = 0 ] && pass "[sw0] no DECERR" || fail "[sw0] DECERR $dec" ;;
        *)
            [ "$dec" = 0 ] && pass "[$v] no DECERR" || fail "[$v] DECERR $dec"
            qspi_checks "$LOG" 0 "[$v] " ;;
        esac
    done
    ;;
qspi-range)
    # E6.2-VS (4): a frame ending exactly at IMAGE_DDR_END = 0x8FFFF000 is
    # accepted, one byte more gives 'range'; over the UART and from the flash.
    # Payload = position independent tests/qspi/boundary.S
    mk model-soc; hello_frame
    mkdir -p "$BUILD/prog"
    ${CROSS:-riscv64-unknown-elf-}gcc -march=rv32ima_zicsr -mabi=ilp32 -nostdlib -nostartfiles -static -Wl,-Ttext=0 \
        -Wl,--no-warn-rwx-segments "$SIM_DIR/tests/qspi/boundary.S" -o "$BUILD/prog/boundary.elf" || { echo "FAIL: boundary.S"; exit 1; }
    ${CROSS:-riscv64-unknown-elf-}objcopy -O binary "$BUILD/prog/boundary.elf" "$BUILD/prog/boundary.bin"
    END=$((0x8FFFF000))
    # unaligned: 3 filler bytes + program + 1024 filler bytes; aligned: program + 1024 bytes
    python3 - "$BUILD/prog/boundary.bin" "$FRAMES" <<'PY'
import random, sys
prog = open(sys.argv[1], "rb").read()
rnd = random.Random(11)
fill = lambda n: bytes(rnd.getrandbits(8) for _ in range(n))
open(sys.argv[2] + "/bnd_u.payload", "wb").write(fill(3) + prog + fill(1024))
open(sys.argv[2] + "/bnd_a.payload", "wb").write(prog + fill(1024))
PY
    for k in u a; do
        p=$FRAMES/bnd_$k.payload; n=$(stat -c %s "$p")
        addr=$((END - n)); off=$([ $k = u ] && echo 3 || echo 0)
        eval "ADDR_$k=$addr ENTRY_$k=$((addr + off))"
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/bnd_$k.frm" --payload "$p" --addr $addr --entry $((addr + off))
        head -c 1 /dev/zero | cat "$p" - >"$FRAMES/bnd_${k}1.payload"
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/bnd_${k}1.frm" --payload "$FRAMES/bnd_${k}1.payload" --addr $addr --entry $((addr + off))
        info "frame $k: load_addr $(printf 0x%08x $addr) size $n entry $(printf 0x%08x $((addr + off))) end $(printf 0x%08x $((addr + n))); +1 B: end $(printf 0x%08x $((addr + n + 1)))"
    done
    python3 "$SIM_DIR/scripts/mkframe.py" --cat "$FRAMES/bnd_uart.frm" "$FRAMES/bnd_u1.frm" "$FRAMES/bnd_u.frm"
    hx() { printf 0x%08x "$1"; }
    hxl() { printf 0x%08x "$1" | tr A-F a-f; }
    B_OK() { echo "Boundary payload running at pc=$(hxl "$1")"; }
    ( run bnd-uart +rom="$ROM" "${UART[@]}" +rx="$FRAMES/bnd_uart.frm" +rx_proto +rx_send_rest \
        +expect="E range" +expect="Waiting for image" +expect="K" +expect="OK" +expect="Jumping to $(hx $ENTRY_u)" +expect="$(B_OK $ENTRY_u)" \
        +check_mem=$ADDR_u:"$FRAMES/bnd_u.payload" +fail_on=TRAP +fail_on="CRC ERR" +max_cycles=$MAXC_ROM +post_cycles=2000 >/dev/null ) &
    for k in u a; do
        eval "a=\$ADDR_$k e=\$ENTRY_$k"
        ( run bnd-qspi-$k +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/bnd_$k.frm" \
            +expect="QSPI: image load=$(hx $a) size=$(stat -c %s "$FRAMES/bnd_$k.payload") entry=$(hx $e)" +expect=" OK" \
            +expect="Jumping to $(hx $e)" +expect="$(B_OK $e)" +check_mem=$a:"$FRAMES/bnd_$k.payload" \
            +fail_on=TRAP +fail_on="QSPI boot failed" +max_cycles=$MAXC_ROM +post_cycles=2000 >/dev/null ) &
    done
    ( run bnd-qspi-u1 +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/bnd_u1.frm" \
        +expect="QSPI boot failed: range, falling back to UART" "${HELLO_EXP[@]}" +rx="$FRAMES/hello.frm" +rx_proto \
        +check_mem=0x80000000:"$FRAMES/hello.payload" +fail_on=TRAP +max_cycles=$MAXC_ROM +post_cycles=2000 >/dev/null ) &
    wait
    LOG=$LOGS/bnd-uart.log
    has "$LOG" "RESULT: PASS" && pass "UART: frame ending at 0x8FFFF001 -> 'E range'; frame ending at 0x8FFFF000 (load $(hx $ADDR_u), unaligned) -> K, OK, jump, payload runs" ||
        fail "UART boundary: $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
    has "$LOG" "host: header rejected: E range" && pass "UART: +1 B frame rejected in the header ('E range')" || fail "UART: no E range"
    has "$LOG" "check_mem: DDR model holds the image" && pass "UART: DDR content up to 0x8FFFEFFF" || fail "UART: DDR content"
    common_checks "$LOG"
    for k in u a; do
        LOG=$LOGS/bnd-qspi-$k.log
        has "$LOG" "RESULT: PASS" && pass "QSPI ($k): frame ending exactly at 0x8FFFF000 accepted, crc OK, jump, payload runs" ||
            fail "QSPI boundary ($k): $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
        has "$LOG" "check_mem: DDR model holds the image" && pass "QSPI ($k): DDR content up to 0x8FFFEFFF" || fail "QSPI ($k): DDR content"
        qspi_checks "$LOG" 0 "($k) "
        common_checks "$LOG"
        grep -a "flash cmd 0x03" "$LOG" | sed "s/^.*QSPI /INFO:   ($k) /" | head -8
    done
    LOG=$LOGS/bnd-qspi-u1.log
    has "$LOG" "RESULT: PASS" && pass "QSPI: frame ending at 0x8FFFF001 -> 'QSPI boot failed: range', UART hello loads" ||
        fail "QSPI +1 B: $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
    has "$LOG" "check_mem: DDR model holds the image" && pass "QSPI +1 B: DDR holds the UART hello" || fail "QSPI +1 B: DDR content"
    grep -aqE "flash cmd 0x03 READ addr=0x400018" "$LOG" && fail "QSPI +1 B: payload read although the header was rejected" || pass "QSPI +1 B: no payload read after the rejected header"
    qspi_checks "$LOG" 0 "(u1) "
    common_checks "$LOG"
    ;;
qspi-full)
    # Optional, not in TESTS: the Yocto flash image build/flash/flash-img.bin
    # (E6.2b: segmented, Linux @0x80400000 + OpenSBI @0x80000000, ~6.3 MB)
    # from the flash to the jump and the OpenSBI banner. Every frame of the
    # image is parsed here and checked in DDR (check_mem per segment).
    mk model-soc
    IMG=${FLASH_IMG:-$TOP/build/flash/flash-img.bin}
    [ -f "$IMG" ] || { echo "FAIL: $IMG not found (tools/mk-flash-img.sh)"; exit 1; }
    info "image $IMG: $(stat -c %s "$IMG") B, md5 $(md5sum <"$IMG" | cut -c1-8)"
    # frames: "<load> <size> <entry> <crc> <flash offset>" + payload files full.<n>.payload
    mapfile -t FR < <(python3 - "$IMG" "$FRAMES" <<'PY'
import struct, sys, zlib
d = open(sys.argv[1], "rb").read()
off, n = 0, 0
while off + 24 <= len(d):
    m, a, sz, e, cp, ch = struct.unpack_from("<6I", d, off)
    assert m == 0x4C565242 and zlib.crc32(d[off:off + 20]) & 0xFFFFFFFF == ch, "bad header at %#x" % off
    pl = d[off + 24:off + 24 + sz]
    assert len(pl) == sz and zlib.crc32(pl) & 0xFFFFFFFF == cp, "bad payload at %#x" % off
    n += 1
    open("%s/full.%d.payload" % (sys.argv[2], n), "wb").write(pl)
    print("0x%08x %d 0x%08x 0x%08x 0x%08x" % (a, sz, e, cp, 0x400000 + off))
    if e != 0xFFFFFFFF:
        break
    off = (off + 24 + sz + 3) & ~3
PY
)
    [ "${#FR[@]}" -ge 1 ] || { echo "FAIL: no frame parsed"; exit 1; }
    EXP=(+expect="QSPI: JEDEC ID 0x00012018 (16 MB), FIFO 256 words"); CHK=(); total=0; i=0
    for f in "${FR[@]}"; do
        read -r a sz e c o <<<"$f"; i=$((i + 1)); total=$((total + sz))
        info "frame $i @flash $o: load $a size $sz entry $e crc $c"
        EXP+=(+expect="QSPI: segment $i: $a + $sz B, crc $c OK")
        CHK+=(+check_mem=$a:"$FRAMES/full.$i.payload")
        entry=$e
    done
    sg=$([ $i = 1 ] && echo segment || echo segments)
    run qspi-full +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$IMG" "${EXP[@]}" \
        +expect="QSPI: $total B in " +expect=", $i $sg OK" +expect="Jumping to $entry" +expect="OpenSBI v1.4" \
        "${CHK[@]}" +fail_on=TRAP +fail_on="QSPI boot failed" +max_cycles=${FULL_MAX_CYCLES:-600000000} +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "full image: $i frames, crc OK each, '$total B ..., $i $sg OK', jump to $entry, OpenSBI banner" || fail "full image: $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
    has "$LOG" "check_mem: DDR model holds the image" && pass "DDR == every segment payload at the first instruction fetch from DDR" || fail "DDR content"
    [ "$(tr -d '\r' <"$LOGS/qspi-full.tx" | grep -ac 'Jumping to')" = 1 ] && pass "exactly one 'Jumping'" || fail "jump count"
    qspi_checks "$LOG" 0
    common_checks "$LOG"
    tr -d '\r' <"$LOGS/qspi-full.tx" | grep -a "^QSPI" | sed 's/^/INFO:   console: /'
    grep -a "QSPI READ data phase\|first instruction fetch from DDR\|expect\[.*OpenSBI" "$LOG" | sed 's/^\[TB\] *\([0-9]*\): /INFO:   @\1 /'
    ;;
qspi-seg|qspi-seg-neg|qspi-seg-end|uart-seg)
    # E6.2b-VS: segmented images (ROM src-f078d58c and later). Frames:
    #   s1  1001 B random  @0x80100000, entry 0xFFFFFFFF (odd size: 3 B pad)
    #   s2  2050 B random  @0x80200003, entry 0xFFFFFFFF (unaligned load)
    #   s3  hello (773 B)  @0x80000000, entry 0x80000000 (last)
    # Flash image: frames at 4-byte boundaries (mkframe.py --cat --align 4)
    mk model-soc; hello_frame
    seg_frames
    case $TEST in
    qspi-seg)
        run qseg-3 +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/seg_123.flash" \
            +expect="QSPI: image load=0x80100000 size=1001 entry=0xffffffff (segment 1 at 0x00400000, more follow)" \
            +expect="QSPI: segment 1: 0x80100000 + 1001 B, crc $(crc_of "$FRAMES/s1.payload") OK" \
            +expect="QSPI: image load=0x80200003 size=2050 entry=0xffffffff (segment 2 at $(hx $S2_OFF), more follow)" \
            +expect="QSPI: segment 2: 0x80200003 + 2050 B, crc $(crc_of "$FRAMES/s2.payload") OK" \
            +expect="QSPI: image load=0x80000000 size=773 entry=0x80000000 (segment 3 at $(hx $S3_OFF), last)" \
            +expect="QSPI: segment 3: 0x80000000 + 773 B, crc $(crc_of "$FRAMES/hello.payload") OK" \
            +expect="QSPI: 3824 B in " +expect=", 3 segments OK" +expect="Jumping to 0x80000000" +expect="Hello from DDR" \
            +expect="hart=0 a1=0x00000000" "${SEG_CHK[@]}" +tx_end='Jumping to 0x80000000\r\n' \
            +fail_on=TRAP +fail_on="QSPI boot failed" +fail_on="Waiting for image" +max_cycles=$MAXC_ROM +post_cycles=2000
        has "$LOG" "RESULT: PASS" && pass "3 frames from the flash: header + 'segment n ... OK' per frame, '3824 B ..., 3 segments OK', jump, Hello from DDR" ||
            fail "3 frames: $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
        seg_mem_checks "$LOG"
        [ "$(tr -d '\r' <"$LOGS/qseg-3.tx" | grep -ac 'Jumping to')" = 1 ] && pass "exactly one 'Jumping' (after the last frame)" || fail "jump count"
        grep -aq "UART16550: rx_pops=0 " "$LOG" && pass "nothing received over the UART" || fail "UART RX used"
        tl=$(tr -d '\r' <"$LOGS/qseg-3.tx" | grep -a "^QSPI: [0-9]* B in")
        echo "$tl" | grep -qE "^QSPI: 3824 B in [0-9]+ ms \([0-9]+ KB/s\), 3 segments OK$" && pass "total line: '$tl'" || fail "total line: '$tl'"
        # the ROM reads exactly the frames: header + payload READs at the expected flash offsets
        for o in 0x400000 0x400018 $(printf '0x%x 0x%x' $S2_OFF $((S2_OFF + 24))) $(printf '0x%x 0x%x' $S3_OFF $((S3_OFF + 24))); do
            grep -aqE "flash cmd 0x03 READ addr=0x0*${o#0x} " "$LOG" && pass "flash READ at $o" || fail "no flash READ at $o"
        done
        qspi_checks "$LOG" 0
        common_checks "$LOG"
        tr -d '\r' <"$LOGS/qseg-3.tx" | grep -a "^QSPI\|^Jumping" | sed 's/^/INFO:   console: /'
        ;;
    qspi-seg-neg)
        # second frame broken in various ways; the first frame is loaded, then
        # the ROM falls back to the UART, which loads hello
        P=$FRAMES/hello.payload
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg_hdr.frm" --payload "$P" --bad-hdr-crc
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg_crc.frm" --payload "$P" --bad-data-crc
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg_magic.frm" --payload "$P" --bad-magic
        n=$(stat -c %s "$P")
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/neg_range.frm" --payload "$P" --addr $((0x8FFFF000 - n + 1)) --entry $((0x8FFFF000 - n + 4))
        # header only: size 12 MB (in DDR) beyond the flash end at this offset
        python3 - "$FRAMES/neg_size.frm" <<'PY'
import struct, sys, zlib
h = struct.pack("<5I", 0x4C565242, 0x80000000, 0x00C00000, 0xFFFFFFFF, 0)
open(sys.argv[1], "wb").write(h + struct.pack("<I", zlib.crc32(h) & 0xFFFFFFFF))
PY
        for k in hdr crc magic range size; do
            python3 "$SIM_DIR/scripts/mkframe.py" --cat --align 4 "$FRAMES/neg_$k.flash" "$FRAMES/s1.frm" "$FRAMES/neg_$k.frm"
        done
        cp "$FRAMES/s1.frm" "$FRAMES/neg_erased.flash"
        S1OK="QSPI: segment 1: 0x80100000 + 1001 B, crc $(crc_of "$FRAMES/s1.payload") OK"
        for v in "erased:missing segment (erased flash)" "hdr:hdr-crc" "crc:CRC ERR" "range:range" \
                 "magic:magic" "size:size (beyond flash end)"; do
            k=${v%%:*}; reason=${v#*:}
            ( run "qsegneg-$k" +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/neg_$k.flash" \
                +expect="$S1OK" +expect="QSPI boot failed: $reason, falling back to UART" \
                "${SEG_UART_HELLO[@]}" >/dev/null ) &
        done
        wait
        for v in erased hdr crc range magic size; do
            LOG=$LOGS/qsegneg-$v.log; TX=$LOGS/qsegneg-$v.tx
            msg=$(tr -d '\r' <"$TX" | grep -a "QSPI boot failed")
            seg_uart_hello_checks "$v" "$msg"
            tr -d '\r' <"$TX" | grep -aqE "^QSPI: [0-9]+ B in" && fail "[$v] total line printed after a failed frame" || pass "[$v] no total/'segments OK' line"
            qspi_checks "$LOG" 0 "[$v] "
            # only the CRC case gets past the header checks of frame 2
            if [ "$v" = crc ]; then
                tr -d '\r' <"$TX" | grep -aqF "(segment 2 at $(hx $S2_OFF), last)" && pass "[crc] header line of segment 2 printed before the payload check" || fail "[crc] no segment 2 header line"
            else
                tr -d '\r' <"$TX" | grep -aqF "(segment 2 at" && fail "[$v] segment 2 header line printed" || pass "[$v] frame 2 rejected in the header (no header line)"
            fi
        done
        ;;
    qspi-seg-end)
        # not in TESTS (~12 min): one non-last frame filling the flash up to
        # its end (0x400000 + 24 + 0xBFFFE8 = 0x1000000): the next header would
        # start past the end -> "no last segment (flash end)", then UART hello
        S=$((0xBFFFE8))
        # segment 1 is the 12 MB frame here, not s1
        SEG_UART_HELLO=("${SEG_UART_HELLO[@]/+check_mem=0x80100000:*/}")
        END_CHK=(+check_mem=0x80100000:"$FRAMES/end.payload")
        [ -f "$FRAMES/end.payload" ] || python3 -c 'import random,sys; open(sys.argv[1],"wb").write(random.Random(13).randbytes(int(sys.argv[2])))' "$FRAMES/end.payload" $S
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/end.frm" --payload "$FRAMES/end.payload" --addr 0x80100000 --entry 0xffffffff
        info "frame: 0x400000 + 24 + $S B = flash end $(printf 0x%x $((0x400000 + 24 + S)))"
        run qseg-end +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/end.frm" \
            +expect="QSPI: image load=0x80100000 size=$S entry=0xffffffff (segment 1 at 0x00400000, more follow)" \
            +expect="QSPI: segment 1: 0x80100000 + $S B, crc $(crc_of "$FRAMES/end.payload") OK" \
            +expect="QSPI boot failed: no last segment (flash end), falling back to UART" \
            "${SEG_UART_HELLO[@]/+max_cycles=*/+max_cycles=600000000}" "${END_CHK[@]}"
        TX=$LOGS/qseg-end.tx
        seg_uart_hello_checks end "$(tr -d '\r' <"$LOGS/qseg-end.tx" | grep -a 'QSPI boot failed')"
        qspi_checks "$LOG" 0
        grep -a "QSPI READ data phase" "$LOG" | sed 's/^.*: QSPI/INFO:   QSPI/'
        ;;
    uart-seg)
        # two frames over the UART, then the same with a bad-magic frame
        # after the non-last frame ('E magic'), followed by a good sequence
        python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/useg_bad.frm" --payload "$FRAMES/hello.payload" --bad-magic
        python3 "$SIM_DIR/scripts/mkframe.py" --cat "$FRAMES/useg_2.frm" "$FRAMES/s1.frm" "$FRAMES/hello.frm"
        python3 "$SIM_DIR/scripts/mkframe.py" --cat "$FRAMES/useg_magic.frm" "$FRAMES/s1.frm" "$FRAMES/useg_bad.frm" \
            "$FRAMES/s1.frm" "$FRAMES/hello.frm"
        L1="UART: segment 1: 0x80100000 + 1001 B, crc $(crc_of "$FRAMES/s1.payload"), more follow"
        L2="UART: segment 2: 0x80000000 + 773 B, crc $(crc_of "$FRAMES/hello.payload"), last"
        CHK=(+check_mem=0x80100000:"$FRAMES/s1.payload" +check_mem=0x80000000:"$FRAMES/hello.payload" +check_mem=0x801003e9:"$FRAMES/guard3.bin")
        ( run useg-2 +rom="$ROM" "${UART[@]}" +rx="$FRAMES/useg_2.frm" +rx_proto \
            +expect="Waiting for image" +expect="K" +expect="OK" +expect="$L1" +expect="K" +expect="OK" +expect="$L2" \
            +expect="Jumping to 0x80000000" +expect="Hello from DDR" +expect="hart=0 a1=0x00000000" "${CHK[@]}" \
            +tx_end='Jumping to 0x80000000\r\n' +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +max_cycles=$MAXC_ROM +post_cycles=2000 >/dev/null ) &
        ( run useg-magic +rom="$ROM" "${UART[@]}" +rx="$FRAMES/useg_magic.frm" +rx_proto +rx_send_rest \
            +expect="$L1" +expect="E magic" +expect="Waiting for image" +expect="$L1" +expect="$L2" \
            +expect="Jumping to 0x80000000" +expect="Hello from DDR" "${CHK[@]}" \
            +fail_on=TRAP +fail_on="CRC ERR" +max_cycles=$MAXC_ROM +post_cycles=2000 >/dev/null ) &
        wait
        for n in useg-2 useg-magic; do
            LOG=$LOGS/$n.log; TX=$LOGS/$n.tx
            has "$LOG" "RESULT: PASS" && pass "[$n] K/OK/'$L1', K/OK/'$L2', Jumping, Hello from DDR" ||
                fail "[$n] $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
            has "$LOG" "check_mem: DDR model holds the image (all 3 regions)" && pass "[$n] DDR: segment 1, segment 2 and the 3 bytes after segment 1 (untouched 0xCC)" || fail "[$n] DDR content"
            [ "$(tr -d '\r' <"$TX" | grep -ac 'Jumping to')" = 1 ] && pass "[$n] exactly one 'Jumping'" || fail "[$n] jump count"
            [ "$(grep -ac 'host: segment line ".*more follow"' "$LOG")" -ge 1 ] && pass "[$n] host sent the next header right after the 'more follow' line" || fail "[$n] host continuation"
            no_overrun "$LOG" && pass "[$n] no UART RX overrun" || fail "[$n] UART RX overrun"
            line_rate "$LOG" rx
            common_checks "$LOG"
        done
        has "$LOGS/useg-magic.log" "host: header rejected: E magic" && pass "[useg-magic] bad magic after a non-last frame -> 'E magic', sequence restarted from frame 1" || fail "[useg-magic] no E magic"
        bad=$(tr -d '\r' <"$LOGS/useg-magic.tx" | awk '/^E magic/ { getline nxt; if (nxt != "Waiting for image on UART (h = help)") print nxt }')
        [ -z "$bad" ] && pass "[useg-magic] prompt right after 'E magic'" || fail "[useg-magic] after E magic: '$bad'"
        tr -d '\r' <"$LOGS/useg-magic.tx" | grep -a "^UART: segment\|^E \|^Jumping" | sed 's/^/INFO:   console: /'
        ;;
    esac
    ;;
axi-w-before-aw)
    mk model-soc; hello_frame
    # name : plusargs
    for v in "wbaw-m1:+jitter=3 +m_aw_mode=1 +p_aw_mode=1" \
             "wbaw-m2:+jitter=5 +m_aw_mode=2 +p_aw_mode=1" \
             "wbaw-ooo:+jitter=7 +m_aw_mode=1 +m_r_ooo +mem_lat=30" \
             "wbaw-wnaw:+jitter=9 +m_w_needs_aw"; do
        name=${v%%:*}; args=${v#*:}
        # shellcheck disable=SC2086
        run "$name" +rom="$ROM" "${UART[@]}" +rx="$FRAMES/hello.frm" +rx_proto "${ROM_EXP[@]}" \
            +expect="K" +expect="OK" +expect="Jumping to 0x80000000" +expect="Hello from DDR" +expect="hart=0 a1=0x00000000" \
            +check_mem=0x80000000:"$FRAMES/hello.payload" +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +fail_on=FAIL \
            +max_cycles=$((MAXC_ROM * 2)) +post_cycles=2000 $args
        has "$LOG" "RESULT: PASS" && pass "$name ($args): ROM banner + DDR test + hello" ||
            { fail "$name ($args): $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"; grep -a "state:" "$LOG" | sed 's/^/  /'; }
        has "$LOG" "check_mem: DDR model holds the image" && pass "$name: DDR content at the jump" || fail "$name: DDR content"
        common_checks "$LOG"
        grep -a "mBus: AR=\|pBus: reads=" "$LOG" | sed 's/^.*: \(.Bus\)/INFO:   \1/'
    done
    n1=$(sed -nE 's/.*mBus: .*W-before-AW bursts=([0-9]+).*/\1/p' "$LOGS/wbaw-m1.log")
    n2=$(sed -nE 's/.*AW-after-WLAST=([0-9]+).*/\1/p' "$LOGS/wbaw-m2.log")
    np=$(sed -nE 's/.*pBus: .*W-before-AW=([0-9]+).*/\1/p' "$LOGS/wbaw-m1.log")
    no=$(sed -nE 's/.*out-of-order R bursts=([0-9]+).*/\1/p' "$LOGS/wbaw-ooo.log")
    [ "${n1:-0}" -gt 0 ] && pass "mode 1 exercised: $n1 mBus write bursts started with W before AW" || fail "mode 1: no W-before-AW burst"
    [ "${n2:-0}" -gt 0 ] && pass "mode 2 exercised: $n2 mBus AWs accepted only after WLAST" || fail "mode 2: no AW after WLAST"
    [ "${np:-0}" -gt 0 ] && pass "pBus: $np writes with W accepted before AW" || fail "pBus: no W-before-AW write"
    mo=$(sed -nE 's/.*max outstanding R=([0-9]+).*/\1/p' "$LOGS/wbaw-ooo.log")
    # Reordering needs two outstanding reads with different IDs; the ROM +
    # hello workload may never produce that (coverage note, not a failure)
    if [ "${no:-0}" -gt 0 ]; then pass "out-of-order mBus read data exercised ($no bursts)"
    else info "out-of-order mode not exercised: at most ${mo:-?} read burst(s) outstanding on mBus in this workload"; fi
    ;;
rom-load)
    # Receive loop cost and overrun margin of the ROM (16550, UART_CHAR cycles/char):
    #  (a) flow controlled RX (a byte whenever the FIFO has room) on a 64 KB
    #      frame, pBus latency L = 2, 8, 16, no jitter: cycles/byte = loop cost
    #  (b) 256 KB frame at the line rate, L = 2, 8, 16, random jitter on both
    #      buses: no overrun, image intact, hello runs
    mk model-soc hello rom
    # end of .text of the ROM rebuilt from the same sources (equality with the
    # tracked image is checked in rom-banner)
    TEXT_END=$(${CROSS:-riscv64-unknown-elf-}objdump -h "$BUILD/rom/bootrom.elf" | awk '$2 == ".text" { printf "0x%x", strtonum("0x" $4) + strtonum("0x" $3) }')
    info "ROM .text = [0, $TEXT_END)"
    B=$BUILD/hello/hello.bin
    [ -f "$FRAMES/load64k.frm" ] || python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/load64k.frm" --payload "$B" \
        --pad-to 65536 --seed 3 --payload-out "$FRAMES/load64k.payload"
    [ -f "$FRAMES/load256k.frm" ] || python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/load256k.frm" --payload "$B" \
        --pad-to 262144 --seed 5 --payload-out "$FRAMES/load256k.payload"
    for L in 2 8 16; do
        ( run "load-flow-L$L" +rom="$ROM" "${UART_SEL[@]}" "${UART_TX[@]}" +rx_cycles=0 +io_lat=$L +rom_text_end="$TEXT_END" \
              +rx="$FRAMES/load64k.frm" +rx_proto "${HELLO_EXP[@]}" +check_mem=0x80000000:"$FRAMES/load64k.payload" \
              +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +max_cycles=200000000 +post_cycles=2000 ) &
        ( run "load-256k-L$L" +rom="$ROM" "${UART[@]}" +io_lat=$L +jitter=$((20 + L)) +rom_text_end="$TEXT_END" \
              +rx="$FRAMES/load256k.frm" +rx_proto "${HELLO_EXP[@]}" +check_mem=0x80000000:"$FRAMES/load256k.payload" \
              +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +max_cycles=$((300 * 1024 * UART_CHAR + 60000000)) +post_cycles=2000 ) &
    done
    wait
    for L in 2 8 16; do
        for n in "load-flow-L$L" "load-256k-L$L"; do
            LOG=$LOGS/$n.log
            info "$n: $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1)"
            has "$LOG" "RESULT: PASS" && pass "$n: frame received, CRC OK, hello runs" || fail "$n: $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
            has "$LOG" "check_mem: DDR model holds the image" && pass "$n: DDR content" || fail "$n: DDR content"
            no_overrun "$LOG" && pass "$n: no RX overrun" || fail "$n: RX overrun"
            [ "$n" = "load-256k-L$L" ] && line_rate "$LOG" rx
            common_checks "$LOG"
            grep -a "UART payload RX" "$LOG" | sed "s/^.*UART payload RX/INFO:   $n: payload RX/"
            grep -a "pBus per payload byte" "$LOG" | sed "s/^.*pBus per payload byte/INFO:   $n: pBus per byte/"
        done
        avg=$(sed -nE 's/.*UART payload RX: [0-9]+ bytes, ([0-9.]+) cycles\/byte avg.*/\1/p' "$LOGS/load-flow-L$L.log")
        awk -v a="${avg:-99999}" -v b="$UART_CHAR" 'BEGIN { exit !(a < b) }' &&
            pass "L=$L: receive loop $avg cycles/byte < $UART_CHAR cycles/char" || fail "L=$L: receive loop ${avg:-?} cycles/byte >= $UART_CHAR"
    done
    ;;
plic-lite)
    # E2.3 part 1 reproduction: AXI UART-Lite pulse interrupt and the PLIC gateway
    mk model-soc soc-progs
    run plic-lite +rom="$BUILD/prog/plic_lite.bin" +max_cycles=5000000
    [ "$RC" = 0 ] && has "$LOG" "PLIC PASS" && pass "UART-Lite PLIC program PA..PF PASS" || fail "UART-Lite PLIC program"
    grep -a "^PG" "$LOG" | tr -d '\r' | sed 's/^/INFO:   /'
    has "$LOG" "LOST (byte in RX FIFO" && pass "PG reproduced: UART-Lite pulse during claim..complete is lost (reason for the switch to UART16550)" ||
        fail "PG: lost pulse not reproduced"
    common_checks "$LOG"
    ;;
timer)
    mk model-soc soc-progs
    run timer +rom="$BUILD/prog/timer.bin" +max_cycles=5000000
    [ "$RC" = 0 ] && has "$LOG" "TIMER PASS" && pass "timer program: all subtests PASS" || fail "timer program"
    grep -a "^T[A-G]\|^reset" "$LOG" | tr -d '\r' | sed 's/^/INFO:   /'
    common_checks "$LOG"
    ;;
plic-edge)
    # E7.1b-V: rising edge gateway of source 3 (patch 0001-plic-edge-sources);
    # probe model: the testbench monitors the gateway (ip/waitCompletion/pending)
    mk model-soc-probe soc-progs
    MODEL=$BUILD/model_soc_probe/Vvexii_axi
    run plic-edge +rom="$BUILD/prog/plic_edge.bin" +uart16550 +max_cycles=20000000
    [ "$RC" = 0 ] && has "$LOG" "PLIC EDGE PASS" && pass "PLIC edge program: all subtests EA..EL PASS" || fail "PLIC edge program"
    grep -a "^E[A-L] \|^irq_edge pulses\|^failed" "$LOG" | tr -d '\r' | sed 's/^/INFO:   /'
    gw=$(grep -a "plic gw3:" "$LOG" | tail -1 | sed 's/^.*plic gw3: //')
    info "gateway 3 monitor: $gw"
    grep -aqE "plic gw3: .* lost=0 bad_forward=0" "$LOG" && pass "monitor: no edge lost, every pending edge forwarded after the complete" ||
        fail "monitor: lost edge or pending not forwarded"
    n_srv=$(echo "$gw" | sed -nE 's/.*claim\.\.complete=([0-9]+).*/\1/p')
    n_cpl=$(echo "$gw" | sed -nE 's/.*in the completion cycle=([0-9]+).*/\1/p')
    n_que=$(echo "$gw" | sed -nE 's/.*request not claimed=([0-9]+).*/\1/p')
    n_mrg=$(echo "$gw" | sed -nE 's/.*merged into pending=([0-9]+).*/\1/p')
    [ "${n_srv:-0}" -ge 10 ] && [ "${n_que:-0}" -ge 10 ] && [ "${n_mrg:-0}" -ge 1 ] &&
        pass "coverage: edges in claim..complete=$n_srv (in the completion cycle=$n_cpl), before the claim=$n_que, merged=$n_mrg" ||
        fail "coverage: claim..complete=${n_srv:-?} before the claim=${n_que:-?} merged=${n_mrg:-?}"
    common_checks "$LOG"
    MODEL=$BUILD/model_soc/Vvexii_axi
    ;;
plic)
    mk model-soc soc-progs
    run plic +rom="$BUILD/prog/plic.bin" +uart16550 +max_cycles=5000000
    [ "$RC" = 0 ] && has "$LOG" "PLIC PASS" && pass "PLIC program on the UART16550 model (level irq): all subtests PA..PH PASS" || fail "PLIC program"
    grep -a "^P[A-H]\|^priority\|^UART irq" "$LOG" | tr -d '\r' | sed 's/^/INFO:   /'
    common_checks "$LOG"
    ;;
mtopi)
    mk model-soc soc-progs
    run mtopi +rom="$BUILD/prog/mtopi.bin" +max_cycles=2000000
    [ "$RC" = 0 ] && has "$LOG" "MTOPI PASS" && pass "mtopi program: all subtests MA..MG PASS" || fail "mtopi program"
    grep -a "^M[A-G] " "$LOG" | tr -d '\r' | sed 's/^/INFO:   /'
    common_checks "$LOG"
    ;;
opensbi)
    mk model-soc-probe opensbi-stub soc-progs
    $MAKE --no-print-directory -s -C "$SIM_DIR" opensbi-sim >"$LOGS/opensbi-build.txt" 2>&1 || { echo "FAIL: make opensbi-sim"; tail -20 "$LOGS/opensbi-build.txt"; exit 1; }
    OSBI=$BUILD/opensbi/out
    FW_ELF=$OSBI/fw_payload.elf
    PROBE=$BUILD/model_soc_probe/Vvexii_axi
    fw_end=$(${CROSS:-riscv64-unknown-elf-}nm "$FW_ELF" | awk '$3 == "_fw_end" { print $1 }')
    pl=$(${CROSS:-riscv64-unknown-elf-}nm "$FW_ELF" | awk '$3 == "payload_bin" { print $1 }')
    info "fw_payload.bin $(stat -c %s "$OSBI/fw_payload.bin") B md5 $(md5sum <"$OSBI/fw_payload.bin" | cut -c1-8), _fw_end 0x$fw_end, payload_bin 0x$pl"
    grep -a "Timer test:" "$LOGS/opensbi-build.txt" | sed 's/^/INFO:   /'
    # the sw/opensbi copy must be the tracked sources (no local edits in the copy)
    diff -rq --exclude=build --exclude=upstream "$TOP/sw/opensbi" "$BUILD/opensbi/src" >/dev/null && pass "OpenSBI variant built from an exact copy of sw/opensbi" || fail "copy of sw/opensbi differs"
    [ "$pl" = 80100000 ] && pass "payload_bin at 0x80100000 (FW_PAYLOAD_OFFSET=0x100000)" || fail "payload_bin at 0x$pl"

    for v in ${OSBI_VARIANTS:-base jitter ooo jitter-ooo}; do
        case $v in
        base)       vargs=() ;;
        jitter)     vargs=(+jitter=11) ;;
        ooo)        vargs=(+m_r_ooo +mem_lat=30) ;;
        jitter-ooo) vargs=(+jitter=23 +m_r_ooo +mem_lat=30) ;;
        *) echo "unknown variant $v"; exit 2 ;;
        esac
        [ "$TRACE" = 1 ] && vargs+=(+trace="$LOGS/opensbi-$v.fst")
        name=opensbi-$v
        LOG=$LOGS/$name.log; TX=$LOGS/$name.tx
        t0=$SECONDS
        "$PROBE" +rom="$BUILD/prog/opensbi_stub.bin" +uart16550 "${UART_RX[@]}" "${UART_TX[@]}" \
            +ddr_load=0x80000000:"$OSBI/fw_payload.bin" \
            +expect="OpenSBI v1.4" +expect="PAYLOAD RESULT: " +expect="SRST" +expect=$'\n' +post_cycles=1000 \
            +fail_on="unhandled local interrupt" +fail_on="UNEXPECTED S-MODE TRAP" \
            +max_cycles=40000000 +trap_log="$LOGS/$name.trap" +txlog="$TX" "${vargs[@]}" >"$LOG" 2>&1
        RC=$?
        info "$name: rc=$RC, $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1), $((SECONDS - t0)) s, log $LOG"
        T=$(tr -d '\r' <"$TX")
        line() { echo "$T" | grep -a -m1 "^$1" ; }
        val() { line "$1" | sed 's/^[^:]*: *//'; }
        [ "$RC" = 0 ] && pass "[$v] run rc=0 (expects seen, no fail_on text, no AXI violation)" || fail "[$v] run rc=$RC ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
        # the stub ROM leaves the UART alone: the divisor comes from OpenSBI
        # (uart8250 with clock-frequency / current-speed of the DTB)
        dl=$(grep -a "UART16550: divisor" "$LOG")
        [ "$(echo "$dl" | grep -c .)" = 1 ] && echo "$dl" | grep -qF "UART16550: divisor $UART_DIV, LCR 0x03, $UART_CHAR cycles/char" &&
            pass "[$v] OpenSBI programs the UART16550: divisor $UART_DIV, LCR 0x03 -> $UART_CHAR cycles/char" ||
            fail "[$v] UART16550 programming by OpenSBI: '$(echo $dl)'"
        line_rate "$LOG"
        line "OpenSBI v1.4" >/dev/null && pass "[$v] banner '$(line "OpenSBI v")'" || fail "[$v] no OpenSBI v1.4 banner"
        chk() {   # chk <label> <expected value>
            local got; got=$(val "$1")
            [ "$got" = "$2" ] && pass "[$v] $1: $got" || fail "[$v] $1: '$got' (expected '$2')"
        }
        chk "Platform Name" "Arty A7-35 VexiiRiscv"
        chk "Platform HART Count" "1"
        chk "Platform IPI Device" "aclint-mswi"
        chk "Platform Timer Device" "aclint-mtimer @ 81250000Hz"
        chk "Platform Console Device" "uart8250"
        chk "Domain0 Next Address" "0x80100000"
        chk "Domain0 Next Arg1" "0x82200000"
        chk "Domain0 Next Mode" "S-mode"
        # OpenSBI 1.4 misa_string() prints only "iemafdqclbjtpvnhkorwxyzg":
        # S and U never appear (misa = 0x40141101 has them, see rom-banner)
        chk "Boot HART Base ISA" "rv32ima"
        chk "Boot HART PMP Count" "0"
        echo "$T" | grep -a "ISA Extensions" | grep -q "smaia" && pass "[$v] Smaia detected: '$(val "Boot HART ISA Extensions")'" || fail "[$v] Smaia not detected"
        for k in "Boot HART Priv Version" "Boot HART ISA Extensions" "Boot HART MIDELEG" "Boot HART MEDELEG" "Platform Features" "Firmware Size" "Firmware RW Size" "Firmware Heap Offset" "Firmware Heap Size"; do
            info "[$v]   $k: $(val "$k")"
        done
        echo "$T" | grep -a "^Domain0 Region" | sed "s/^/INFO: [$v]   /"
        echo "$T" | grep -aq "unhandled local interrupt" && fail "[$v] unhandled local interrupt" || pass "[$v] no 'unhandled local interrupt'"
        echo "$T" | grep -aq "UNEXPECTED S-MODE TRAP" && fail "[$v] UNEXPECTED S-MODE TRAP" || pass "[$v] no UNEXPECTED S-MODE TRAP"
        echo "$T" | grep -aq "\[FAIL\]" && { fail "[$v] payload check failed"; echo "$T" | grep -a "\[FAIL\]"; } || true
        echo "$T" | grep -aq "^PAYLOAD RESULT: PASS" && pass "[$v] PAYLOAD RESULT: PASS" || fail "[$v] PAYLOAD RESULT: $(echo "$T" | grep -a 'PAYLOAD RESULT')"
        # FDT: OpenSBI no-map region at 0x80000000, contiguous coverage beyond _fw_end
        r0=$(echo "$T" | grep -a "mmode_resv[0-9]*@80000000: 0x80000000\.\..* no-map")
        [ -n "$r0" ] && pass "[$v] FDT reserved-memory '$(echo $r0)'" || fail "[$v] no mmode_resv*@80000000 no-map"
        echo "$T" | grep -a "    mmode_resv" | sed "s/^ */INFO: [$v]   /"
        cov=$(echo "$T" | grep -a "no-map coverage from 0x80000000" | sed 's/.*up to 0x\([0-9a-f]*\).*/\1/')
        [ -n "$cov" ] && [ $((16#$cov)) -ge $((16#$fw_end)) ] && pass "[$v] no-map coverage up to 0x$cov >= _fw_end 0x$fw_end" || fail "[$v] no-map coverage '0x$cov' vs _fw_end 0x$fw_end"
        # firmware heap (offset + size) inside the coverage too
        ho=$(val "Firmware Heap Offset"); hs=$(val "Firmware Heap Size" | sed 's/ KB.*//')
        hend=$(( 0x80000000 + ${ho:-0} + ${hs:-0} * 1024 ))
        [ -n "$cov" ] && [ $((16#$cov)) -ge $hend ] && pass "[$v] firmware heap end $(printf 0x%x $hend) inside the no-map coverage" || fail "[$v] heap end $(printf 0x%x $hend) outside the no-map coverage"
        # misaligned + IPI
        echo "$T" | grep -aq "\[PASS\] misaligned loads" && echo "$T" | grep -aq "\[PASS\] misaligned store" && pass "[$v] misaligned load/store emulated: $(echo "$T" | grep -a 'lw @+1' | sed 's/^ *//')" || fail "[$v] misaligned"
        echo "$T" | grep -aq "\[PASS\] IPI to self delivered as SSIP" && pass "[$v] IPI: '$(echo "$T" | grep -a 'send_ipi(self)' | sed 's/^ *//')'" || fail "[$v] IPI"
        # timer windows [T, T + 10 % + 100 us], recomputed here
        TT=$(echo "$T" | grep -a "^Timer:" | sed 's/.* rounds, \([0-9]*\) ticks.*/\1/')
        n=0; bad=0
        while read -r r d; do
            n=$((n + 1))
            if [ "$d" -ge "$TT" ] && [ "$d" -lt $((TT + TT / 10 + 8125)) ]; then info "[$v]   timer round $r: $d ticks, +$((d - TT)) (window $TT..$((TT + TT / 10 + 8125 - 1)))"
            else bad=$((bad + 1)); info "[$v]   timer round $r: $d ticks OUTSIDE $TT..$((TT + TT / 10 + 8125 - 1))"; fi
        done < <(echo "$T" | grep -a "^  round [0-9]" | sed 's/^  round \([0-9]*\)[^:]*: \([0-9]*\) ticks.*/\1 \2/')
        [ "$n" -ge 4 ] && [ "$bad" = 0 ] && pass "[$v] timer: $n rounds of $TT ticks, all inside [T, T+10%+100us]" || fail "[$v] timer: $n rounds, $bad outside the window"
        # Smaia / MTOPI path (core probe)
        grep -a "probe:" "$LOG" | sed "s/^\[TB\] *[0-9]*: /INFO: [$v]   /"
        m7=$(grep -ao "M-mode interrupt code 7: [0-9]*" "$LOG" | awk '{print $NF}')
        others=$(grep -a "M-mode interrupt code" "$LOG" | grep -vc "code 7:")
        read -r reads zero i7 i3 i11 oth < <(grep -a "probe: MTOPI reads=" "$LOG" | sed 's/.*reads=\([0-9]*\) zero=\([0-9]*\) iid7=\([0-9]*\) iid3=\([0-9]*\) iid11=\([0-9]*\) other=\([0-9]*\).*/\1 \2 \3 \4 \5 \6/')
        read -r mt noread fz mism maxnz loops < <(grep -a "probe: M-mode interrupt traps=" "$LOG" | sed 's/.*traps=\([0-9]*\) without MTOPI read=\([0-9]*\) first MTOPI=0 (spurious)=\([0-9]*\) first IID != mcause=\([0-9]*\) max non-zero MTOPI per trap=\([0-9]*\) traps with >1 non-zero MTOPI=\([0-9]*\).*/\1 \2 \3 \4 \5 \6/')
        stuck=$(grep -ao "longest armed without trap=[0-9]*" "$LOG" | sed 's/.*=//')
        [ "${m7:-0}" -ge "$n" ] && [ "${i7:-0}" = "${m7:-x}" ] && [ "$others" = 0 ] && pass "[$v] MTIP via MTOPI: $m7 M-mode timer traps, $i7 MTOPI reads with IID 7, no other M-mode interrupt" || fail "[$v] MTOPI: M timer traps ${m7:-0}, IID7 reads ${i7:-0}, other M irqs $others"
        [ "${noread:-1}" = 0 ] && [ "${fz:-1}" = 0 ] && [ "${mism:-1}" = 0 ] && [ "${loops:-1}" = 0 ] && [ "${oth:-1}" = 0 ] && pass "[$v] MTOPI loop: every M interrupt trap read MTOPI, first IID = mcause, exactly one non-zero MTOPI per trap (no spurious, no re-loop)" || fail "[$v] MTOPI loop: no-read=$noread spurious=$fz mismatch=$mism loops=$loops other=$oth"
        [ "${stuck:-999999}" -lt 100 ] && pass "[$v] MTIP pending+enabled -> M trap within ${stuck} cycles (no lost timer interrupt)" || fail "[$v] MTIP armed for ${stuck} cycles without a trap"
        # bus statistics
        grep -a "mBus: AR=" "$LOG" | sed "s/^\[TB\] *[0-9]*: /INFO: [$v]   /"
        if [[ $v == *ooo* ]]; then
            ooo=$(grep -ao "out-of-order R bursts=[0-9]*" "$LOG" | sed 's/.*=//')
            [ "${ooo:-0}" -gt 0 ] && pass "[$v] out-of-order read responses exercised: $ooo bursts" || info "[$v] out-of-order read responses not exercised (no two IDs in flight)"
        fi
        grep -aqE "mBus: AR=.* DECERR=0 IDs" "$LOG" && grep -aqE "pBus: reads=.* DECERR=0$" "$LOG" && pass "[$v] no DECERR on mBus/pBus" || fail "[$v] DECERR"
        common_checks "$LOG"
        grep -ao "\[TB\] *[0-9]*: expect\[1\] seen" "$LOG" | sed "s/^\[TB\] *\([0-9]*\):.*/INFO: [$v]   PAYLOAD RESULT at cycle \1/"
    done
    ;;
reboot)
    mk model-soc
    for sv in reboot shutdown; do
        $MAKE --no-print-directory -s -C "$SIM_DIR" opensbi-srst-$sv >"$LOGS/opensbi-srst-$sv.txt" 2>&1 ||
            { echo "FAIL: make opensbi-srst-$sv"; tail -20 "$LOGS/opensbi-srst-$sv.txt"; exit 1; }
        sh "$TOP/tools/mk-flash-img.sh" -o "$FRAMES/srst-$sv.img" "$BUILD/opensbi-srst-$sv/fw_payload.elf" \
            >"$FRAMES/srst-$sv.mkimg.txt" 2>&1 || { echo "FAIL: mk-flash-img.sh ($sv)"; cat "$FRAMES/srst-$sv.mkimg.txt"; exit 1; }
        info "OpenSBI PAYLOAD_SRST=$sv: fw_payload.elf md5 $(md5sum <"$BUILD/opensbi-srst-$sv/fw_payload.elf" | cut -c1-8), flash image $(stat -c %s "$FRAMES/srst-$sv.img") B ($(grep -c '^' <(grep -a 'frame' "$FRAMES/srst-$sv.mkimg.txt")) frame lines)"
    done
    # the SRST type of each variant is checked on the console ("system_reset(cold reboot)" / "(shutdown)")
    grep -q "reg_stride = srm->reg_io_width;" "$BUILD/opensbi/src/upstream/opensbi/lib/utils/regmap/fdt_regmap_syscon.c" &&
        pass "patch 0003 (regmap syscon reg_stride in bytes) applied in the OpenSBI copy" || fail "patch 0003 not applied"
    BANNER="VexiiRiscv Arty A7-35 boot ROM src-"
    HOLD=${SRST_HOLD:-2000}
    FAIL_ON=(+fail_on=TRAP +fail_on="QSPI boot failed" +fail_on="Waiting for image" +fail_on="unhandled local interrupt" +fail_on="UNEXPECTED S-MODE TRAP")
    # tb_lines <log> <regex>: TB lines (line number:cycle:text)
    tbl() { grep -anE "$2" "$1" | sed -E 's/^([0-9]+):\[TB\] *([0-9]+): /\1:\2:/'; }
    for v in ${REBOOT_VARIANTS:-base jitter}; do
        case $v in base) vargs=() ;; jitter) vargs=(+jitter=17) ;; *) echo "unknown variant $v"; exit 2 ;; esac
        name=reboot-$v
        run $name +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/srst-reboot.img" "${vargs[@]}" \
            +srst_hold=$HOLD +srst_max=1 \
            +expect="$BANNER" +expect="Jumping to 0x80000000" +expect="OpenSBI v1.4" +expect="Platform Reboot Device" \
            +expect="PAYLOAD RESULT: PASS" +expect="SRST: system_reset(cold reboot" \
            +expect="$BANNER" +expect="PASS" +expect="Jumping to 0x80000000" +expect="OpenSBI v1.4" +expect="Platform Reboot Device" \
            "${FAIL_ON[@]}" +fail_on="SRST returned" +max_cycles=${REBOOT_MAX_CYCLES:-150000000} +post_cycles=1000
        TX=$LOGS/$name.tx; T=$(tr -d '\r' <"$TX")
        [ "$RC" = 0 ] && pass "[$v] run rc=0: banner, QSPI boot, OpenSBI, SRST cold reboot, banner, QSPI boot, OpenSBI again" ||
            fail "[$v] run rc=$RC ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
        rd=$(echo "$T" | grep -a -m1 "^Platform Reboot Device" | sed 's/^[^:]*: *//')
        [ "$rd" = "syscon-reboot" ] && pass "[$v] OpenSBI: 'Platform Reboot Device : $rd'" || fail "[$v] Platform Reboot Device '$rd'"
        nb=$(echo "$T" | grep -ac "^$BANNER")
        [ "$nb" = 2 ] && pass "[$v] boot ROM banner twice (power-up + after the SoC reset)" || fail "[$v] ROM banner count $nb (expected 2)"
        nd=$(echo "$T" | grep -acE "^DDR test 0x80000000 \+1024 KB: .* PASS")
        [ "$nd" = 2 ] && pass "[$v] ROM DDR test PASS in both boots" || fail "[$v] DDR test PASS count $nd"
        nj=$(echo "$T" | grep -ac "^Jumping to 0x80000000"); no=$(echo "$T" | grep -ac "^OpenSBI v1.4")
        [ "$nj" = 2 ] && [ "$no" = 2 ] && pass "[$v] two QSPI boots to 0x80000000 and two OpenSBI banners" || fail "[$v] jumps $nj, OpenSBI banners $no"
        # TB event order: first DDR fetch (boot 1) -> DATA2 read -> DATA2 write bit 3 -> edge -> reset -> release
        if1=$(tbl "$LOG" "first instruction fetch from DDR" | head -1)
        rs=$(tbl "$LOG" "SoC reset #1: aresetn=0" | head -1)
        rel=$(tbl "$LOG" "SoC reset #1 released" | head -1)
        nrs=$(grep -ac "SoC reset #[0-9]*: aresetn=0" "$LOG")
        [ "$nrs" = 1 ] && [ -n "$rs" ] && [ -n "$rel" ] && pass "[$v] exactly one SoC reset (start and release logged)" || fail "[$v] SoC resets: $nrs"
        l_if1=${if1%%:*}; l_rs=${rs%%:*}
        win=$(awk -v a="${l_if1:-0}" -v b="${l_rs:-0}" 'NR > a && NR < b' "$LOG" | grep -a "GPIO DATA2\|GPIO2 bit 3")
        echo "$win" | sed "s/^\[TB\] */INFO: [$v]   /"
        acc=$(echo "$win" | grep -a "GPIO DATA2" | sed -E 's/.*GPIO DATA2 (read|write)( -> )? ?(0x[0-9a-f]{8}).*/\1 \3/' | tr '\n' ',')
        [ "$acc" = "read 0x00000000,write 0x00000008," ] &&
            pass "[$v] after the jump: syscon read-modify-write of 0x94000008: read 0x0, write 0x8 (nothing else)" ||
            fail "[$v] GPIO DATA2 accesses after the jump: '$acc'"
        cw=$(echo "$win" | grep -a "GPIO DATA2 write" | sed -E 's/^\[TB\] *([0-9]+):.*/\1/')
        cr=${rs#*:}; cr=${cr%%:*}
        [ -n "$cw" ] && [ $((cr - cw)) = 10 ] && pass "[$v] reset starts $((cr - cw)) cycles after the write (+srst_delay 10)" || fail "[$v] write cycle '$cw', reset cycle '$cr'"
        cl=${rel#*:}; cl=${cl%%:*}
        [ -n "$cl" ] && [ $((cl - cr)) = "$HOLD" ] && pass "[$v] aresetn low for $HOLD cycles" || fail "[$v] reset hold $((cl - cr))"
        echo "$rs" | sed -E "s/^[0-9]+:[0-9]+:/INFO: [$v]   /"
        lost=$(echo "$rs" | sed -nE 's/.*UART TX characters lost: ([0-9]+).*/\1/p')
        info "[$v] UART TX characters lost by the reset: ${lost:-?}; console before the 2nd banner: '$(echo "$T" | grep -a -B2 -m2 "^$BANNER" | tail -3 | head -2 | tr '\n' '|')'"
        # the second boot starts from the reset vector: first pBus fetch after the release is the ROM
        nf=$(grep -ac "first instruction fetch from DDR" "$LOG")
        [ "$nf" = 2 ] && pass "[$v] second boot reaches DDR (first DDR fetch logged again, boot 2 after SoC reset #1)" || fail "[$v] first DDR fetch lines: $nf"
        ud=$(grep -ac "UART16550: divisor $UART_DIV, LCR 0x03" "$LOG")
        [ "$ud" -ge 3 ] && pass "[$v] UART16550 reprogrammed after the reset (divisor lines: $ud)" || fail "[$v] divisor lines: $ud"
        grep -a "GPIO: led" "$LOG" | sed "s/^\[TB\] *[0-9]*: /INFO: [$v]   /"
        qspi_checks "$LOG" 0 "[$v] "
        common_checks "$LOG"
    done
    # negative: SRST shutdown is not supported -> no syscon access, no reset
    name=reboot-neg
    run $name +rom="$ROM" "${UART[@]}" +sw=1 "${QSPI_ARGS[@]}" +qspi_img="$FRAMES/srst-shutdown.img" +srst_hold=$HOLD +srst_max=0 \
        +expect="$BANNER" +expect="Jumping to 0x80000000" +expect="OpenSBI v1.4" +expect="Platform Reboot Device" \
        +expect="PAYLOAD RESULT: PASS" +expect="SRST: system_reset(shutdown)" +expect="SRST returned, error" +expect=$'\n' \
        "${FAIL_ON[@]}" +max_cycles=${REBOOT_MAX_CYCLES:-150000000} +post_cycles=${REBOOT_NEG_POST:-1000000}
    TX=$LOGS/$name.tx; T=$(tr -d '\r' <"$TX")
    [ "$RC" = 0 ] && pass "[neg] run rc=0: SRST shutdown returned, observed ${REBOOT_NEG_POST:-1000000} more cycles" ||
        fail "[neg] run rc=$RC ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    info "[neg] console: '$(echo "$T" | grep -a "^SRST")'"
    er=$(echo "$T" | grep -a -m1 "^SRST returned, error" | sed 's/.*error //')
    [ -n "$er" ] && [ "$er" -lt 0 ] && pass "[neg] SRST shutdown returns error $er (not supported)" || fail "[neg] SRST error '$er'"
    grep -aq "SoC reset #" "$LOG" && fail "[neg] SoC reset in the log" || pass "[neg] no SoC reset"
    nb=$(echo "$T" | grep -ac "^$BANNER")
    [ "$nb" = 1 ] && pass "[neg] boot ROM banner once" || fail "[neg] ROM banner count $nb"
    if1=$(tbl "$LOG" "first instruction fetch from DDR" | head -1)
    n2=$(awk -v a="${if1%%:*}" 'NR > a' "$LOG" | grep -ac "GPIO DATA2")
    [ -n "$if1" ] && [ "$n2" = 0 ] && pass "[neg] no GPIO DATA2 (0x94000008) read or write after the jump to OpenSBI" || fail "[neg] GPIO DATA2 accesses after the jump: $n2"
    grep -a "GPIO: led" "$LOG" | sed "s/^\[TB\] *[0-9]*: /INFO: [neg]   /"
    common_checks "$LOG"
    ;;
*)
    echo "unknown test $TEST"; exit 2 ;;
esac

if [ "$FAILS" = 0 ]; then echo "RESULT $TEST: PASS"; exit 0; else echo "RESULT $TEST: FAIL ($FAILS)"; exit 1; fi
