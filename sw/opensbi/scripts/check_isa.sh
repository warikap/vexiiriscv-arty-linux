#!/bin/sh
# Check that an ELF contains only RV32IMA + Zicsr + Zifencei instructions
# (VexiiRiscv Arty: no C, no F/D). Same rules as hw/bootrom/scripts/
# check_isa.sh, plus a few OpenSBI-specific exceptions that are only
# accepted inside a fixed list of functions (see below).
#
# Usage: check_isa.sh OBJDUMP file.elf [section-to-skip ...]
#   Sections given after the ELF are removed before disassembly (e.g.
#   .payload of fw_payload.elf, which holds a separately checked binary
#   including its data).
# Environment (optional):
#   CHECK_ISA_PMP_FUNCS     functions allowed to access PMP CSRs
#                           (default: see PMP_FUNCS below)
#   CHECK_ISA_HFENCE_PREFIX function name prefix allowed to hold HFENCE
#                           words (default: __sbi_hfence_)
# Returns 0 when clean, 1 when a forbidden instruction is found.
set -eu

OBJDUMP=${1:?objdump}
ELF=${2:?elf}
shift 2

OBJCOPY=$(echo "$OBJDUMP" | sed 's/objdump$/objcopy/')

# objdump selects the ISA from .riscv.attributes; drop that section so the
# default (all of G + C) disassembler is used and nothing is hidden as
# .2byte/.4byte.
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
rm_args="--remove-section=.riscv.attributes"
for s in "$@"; do
    rm_args="$rm_args --remove-section=$s"
done
# stderr: "empty loadable segment" warning once .payload is removed
# shellcheck disable=SC2086
$OBJCOPY $rm_args "$ELF" "$TMP" 2>/dev/null
DIS=$($OBJDUMP -d -M no-aliases "$TMP")

rc=0

# PMP CSR accesses (0x3a0-0x3ef). VexiiRiscv has no PMP: every access
# traps. OpenSBI only touches these CSRs
#   - in hart_detect_features() / hart_pmp_get_allowed_addr() (both
#     usually inlined into sbi_hart_init()), under an expected-trap
#     handler (csr_read_allowed / csr_write_allowed) or after a probe
#     write that did not trap;
#   - in the csr_read_num() / csr_write_num() switch tables, which are
#     only called with a PMP CSR by pmp_set() / pmp_get() when
#     pmp_count > 0.
# A PMP access anywhere else (e.g. new platform code) is an error.
PMP_FUNCS=${CHECK_ISA_PMP_FUNCS:-"sbi_hart_init hart_detect_features hart_pmp_get_allowed_addr csr_read_num csr_write_num"}
# HFENCE.VVMA / HFENCE.GVMA are emitted as .word in sbi_hfence.S
# (__sbi_hfence_*), only called when misa.H is set (VexiiRiscv has no H).
HFENCE_PREFIX=${CHECK_ISA_HFENCE_PREFIX:-__sbi_hfence_}

# Classify every instruction line, keeping track of the enclosing symbol
# ("80001234 <name>:"). Instruction lines look like
#   "     4c:\t00a12023 \tsw\ta0,0(sp)".
# Accepted exceptions:
#   - zero padding (0000 / 00000000) directly after an instruction that
#     never falls through (jal zero, jalr zero, mret, sret) or after more
#     padding: alignment fill, never executed;
#   - HFENCE words inside functions named $HFENCE_PREFIX*;
#   - PMP CSR accesses inside the functions in $PMP_FUNCS.
# Everything else that is 16-bit, F/D, undecodable, or an exception outside
# its allowed functions is an error.
res=$(printf '%s\n' "$DIS" | awk -F'\t' -v pmpfuncs="$PMP_FUNCS" -v hfpfx="$HFENCE_PREFIX" '
    function hex(s,   i, v) {
        v = 0
        for (i = 1; i <= length(s); i++)
            v = v * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1
        return v
    }
    BEGIN {
        nf = split(pmpfuncs, pf, " ")
        for (i = 1; i <= nf; i++) pmpok[pf[i]] = 1
        fn = "?"
    }
    /^[0-9a-f]+ <.*>:$/ {
        fn = $0; sub(/^[0-9a-f]+ </, "", fn); sub(/>:$/, "", fn)
        next
    }
    !/^[[:space:]]*[0-9a-f]+:[[:space:]]/ { next }
    {
        ninsn++
        w = $2; gsub(/ /, "", w)
        m = $3; sub(/[ \t].*/, "", m)
        a = $4
        if (w ~ /^0+$/ && (prev_nofall || prev_pad)) {
            npad++; prev_pad = 1; prev_nofall = 0; next
        }
        prev_pad = 0
        v = (length(w) == 8) ? hex(w) : -1
        # HFENCE.GVMA (funct7 0x31) / HFENCE.VVMA (funct7 0x11), rd = 0,
        # funct3 = 0, opcode SYSTEM
        if (v >= 0 && v % 32768 == 115 && (int(v / 33554432) == 49 || int(v / 33554432) == 17)) {
            if (substr(fn, 1, length(hfpfx)) == hfpfx && hfpfx != "") {
                nhf++; prev_nofall = 0; next
            }
            print "H\t" fn "\t" $0; prev_nofall = 0; next
        }
        # Zicsr access (opcode SYSTEM, funct3 != 0/4) to CSR 0x3a0-0x3ef
        if (v >= 0 && v % 128 == 115) {
            f3 = int(v / 4096) % 8
            c = int(v / 1048576)
            if (f3 != 0 && f3 != 4 && c >= 928 && c <= 1007) {
                if (fn in pmpok) { npmp++; pmpin[fn]++ }
                else print "P\t" fn "\t" $0
            }
        }
        if (length(w) == 4)
            print "C\t" fn "\t" $0
        else if (m ~ /^\.(2byte|4byte|insn|word|short)/)
            print "U\t" fn "\t" $0
        else if (m ~ /^(f[a-z]+\.[sdq]|flw|fsw|fld|fsd|fmv\.|fcvt\.|fsgnj|fmadd|fmsub|fnm|fclass|feq|flt|fle|fmin|fmax|fsqrt|fdiv|fmul|fadd|fsub|frcsr|fscsr|frrm|fsrm|frflags|fsflags)/)
            print "F\t" fn "\t" $0
        prev_nofall = (m == "mret" || m == "sret" || \
                       ((m == "jal" || m == "jalr") && a ~ /^zero,/))
    }
    END {
        s = ""
        for (f in pmpin) s = s (s == "" ? "" : ",") f ":" pmpin[f]
        print "N\t" ninsn + 0 "\t" npad + 0 "\t" nhf + 0 "\t" npmp + 0 "\t" s
    }')

report() {
    # $1 = class, $2 = message
    hits=$(printf '%s\n' "$res" | awk -F'\t' -v c="$1" '$1 == c' | cut -f2-)
    if [ -n "$hits" ]; then
        echo "check-isa: $2 (function, then objdump line):" >&2
        printf '%s\n' "$hits" | head -20 >&2
        rc=1
    fi
}
report C "16-bit (C extension) instructions found"
report F "F/D extension instructions found"
report U "undecodable words in code"
report H "HFENCE outside ${HFENCE_PREFIX}*"
report P "PMP CSR access outside the allowed functions ($PMP_FUNCS)"

summ=$(printf '%s\n' "$res" | awk -F'\t' '$1 == "N"')
n=$(printf '%s\n' "$summ" | cut -f2)
npad=$(printf '%s\n' "$summ" | cut -f3)
nhf=$(printf '%s\n' "$summ" | cut -f4)
npmp=$(printf '%s\n' "$summ" | cut -f5)
pmpwhere=$(printf '%s\n' "$summ" | cut -f6)

if [ $rc -eq 0 ]; then
    echo "check-isa: $ELF OK ($n instructions, all 32-bit, no C/F/D; $npmp PMP CSR accesses (trap-probed${pmpwhere:+: $pmpwhere}), $npad padding halfwords/words after jumps, $nhf hfence words in ${HFENCE_PREFIX}*)"
fi
exit $rc
