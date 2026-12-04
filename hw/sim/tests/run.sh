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
#                     and a 256 KB frame at 800 cycles/char with jitter
#   timer             CLINT test program (tests/timer/timer.S)
#   plic              PLIC + UART16550 level irq (tests/plic/plic.S)
#   plic-lite         part 1: PLIC + UART-Lite pulse irq, reproduces the lost
#                     pulse during claim..complete (tests/plic_lite/plic_lite.S)
#
# Environment: BUILD, MAKE, JITTER=1 (+jitter on all runs), TRACE=1 (FST per
# run), UART_KIND (16550 | lite), UART_CYCLES (cycles per UART byte, default
# 800 = 16550 divisor 5 = 1 Mbd at 81.25 MHz; lite: 1760), ROM_IMG (ROM image, default tracked hw/bootrom/bootrom.mem).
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
if [ "$UART_KIND" = lite ]; then UART_CYCLES=${UART_CYCLES:-1760}; UART_SEL=(); else UART_CYCLES=${UART_CYCLES:-800}; UART_SEL=(+uart16550); fi
ROM=${ROM_IMG:-$TOP/hw/bootrom/bootrom.mem}
CPU_HZ=81250000
UART=("${UART_SEL[@]}" +rx_cycles="$UART_CYCLES" +tx_cycles="$UART_CYCLES")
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
# memory test: 1 MB, ~30 M cycles; hello at UART_CYCLES per byte
MAXC_ROM=60000000

check_hello_log() {   # $1 = log
    has "$1" "RESULT: PASS" && pass "K, OK, Jumping to 0x80000000, Hello from DDR, hart=0 a1=0x00000000, blink 0" ||
        fail "hello run ($(grep -a 'RESULT\|missing' "$1" | head -2 | tr '\n' ' '))"
    has "$1" "check_mem: DDR model holds the image" && pass "DDR holds the payload at the first instruction fetch from DDR (fence; fence.i done)" ||
        fail "DDR content at the jump"
    no_overrun "$1" && pass "no UART RX overrun" || fail "UART RX overrun"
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
        has "$LOG" "UART16550: divisor 5, LCR 0x03" && pass "UART16550 init: divisor 5 (16 x 5 x 10 = 800 cycles/char), LCR 0x03 (8N1)" ||
            fail "UART16550 divisor/LCR ($(grep -a 'divisor' "$LOG"))"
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
    # Receive loop cost and overrun margin of the ROM (16550, 800 cycles/char):
    #  (a) flow controlled RX (a byte whenever the FIFO has room) on a 64 KB
    #      frame, pBus latency L = 2, 8, 16, no jitter: cycles/byte = loop cost
    #  (b) 256 KB frame at 800 cycles/char, L = 2, 8, 16, random jitter on both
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
        ( run "load-flow-L$L" +rom="$ROM" "${UART_SEL[@]}" +tx_cycles="$UART_CYCLES" +rx_cycles=0 +io_lat=$L +rom_text_end="$TEXT_END" \
              +rx="$FRAMES/load64k.frm" +rx_proto "${HELLO_EXP[@]}" +check_mem=0x80000000:"$FRAMES/load64k.payload" \
              +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +max_cycles=200000000 +post_cycles=2000 ) &
        ( run "load-256k-L$L" +rom="$ROM" "${UART[@]}" +io_lat=$L +jitter=$((20 + L)) +rom_text_end="$TEXT_END" \
              +rx="$FRAMES/load256k.frm" +rx_proto "${HELLO_EXP[@]}" +check_mem=0x80000000:"$FRAMES/load256k.payload" \
              +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +max_cycles=400000000 +post_cycles=2000 ) &
    done
    wait
    for L in 2 8 16; do
        for n in "load-flow-L$L" "load-256k-L$L"; do
            LOG=$LOGS/$n.log
            info "$n: $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1)"
            has "$LOG" "RESULT: PASS" && pass "$n: frame received, CRC OK, hello runs" || fail "$n: $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"
            has "$LOG" "check_mem: DDR model holds the image" && pass "$n: DDR content" || fail "$n: DDR content"
            no_overrun "$LOG" && pass "$n: no RX overrun" || fail "$n: RX overrun"
            common_checks "$LOG"
            grep -a "UART payload RX" "$LOG" | sed "s/^.*UART payload RX/INFO:   $n: payload RX/"
            grep -a "pBus per payload byte" "$LOG" | sed "s/^.*pBus per payload byte/INFO:   $n: pBus per byte/"
        done
        avg=$(sed -nE 's/.*UART payload RX: [0-9]+ bytes, ([0-9.]+) cycles\/byte avg.*/\1/p' "$LOGS/load-flow-L$L.log")
        awk -v a="${avg:-99999}" -v b="$UART_CYCLES" 'BEGIN { exit !(a < b) }' &&
            pass "L=$L: receive loop $avg cycles/byte < $UART_CYCLES cycles/char" || fail "L=$L: receive loop ${avg:-?} cycles/byte >= $UART_CYCLES"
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
*)
    echo "unknown test $TEST"; exit 2 ;;
esac

if [ "$FAILS" = 0 ]; then echo "RESULT $TEST: PASS"; exit 0; else echo "RESULT $TEST: FAIL ($FAILS)"; exit 1; fi
