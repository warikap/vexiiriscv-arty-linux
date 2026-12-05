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
#   rom-qspi-fallback sw[0]=1: (a) no QSPI controller (DECERR -> guarded load
#                     fault) and (b) erased flash -> message, UART prompt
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
#   mtopi             Smaia mtopi CSR: IID/priority, delegation, OpenSBI-style
#                     handler loop (tests/mtopi/mtopi.S)              [E4-VS]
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
rom-qspi-fallback)
    mk model-soc
    run rom-qspi-nodev +rom="$ROM" "${UART[@]}" +sw=1 +qspi_absent +expect="Boot from QSPI flash (sw[0]=1)" \
        +expect="QSPI boot failed: no controller, falling back to UART" +expect="Waiting for image" \
        +fail_on=TRAP +max_cycles=$MAXC_ROM +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "sw[0]=1, no AXI Quad SPI (DECERR): 'QSPI boot failed: no controller', UART prompt" || fail "QSPI absent fallback"
    has "$LOG" "pBus DECERR read 0x93" && pass "DECERR at 0x9300_0000 handled by the ROM (guarded load -> access fault -> resume)" || fail "no DECERR seen"
    common_checks "$LOG"
    run rom-qspi-erased +rom="$ROM" "${UART[@]}" +sw=1 +expect="QSPI: JEDEC ID 0x00012018" \
        +expect="QSPI boot failed: no image (erased flash), falling back to UART" +expect="Waiting for image" \
        +fail_on=TRAP +max_cycles=$MAXC_ROM +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "sw[0]=1, erased flash model: JEDEC ID read, 'no image (erased flash)', UART prompt" || fail "erased flash fallback"
    common_checks "$LOG"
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
*)
    echo "unknown test $TEST"; exit 2 ;;
esac

if [ "$FAILS" = 0 ]; then echo "RESULT $TEST: PASS"; exit 0; else echo "RESULT $TEST: FAIL ($FAILS)"; exit 1; fi
