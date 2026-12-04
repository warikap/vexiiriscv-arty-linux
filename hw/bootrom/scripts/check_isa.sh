#!/bin/sh
# Check that an ELF contains only RV32IMA + Zicsr + Zifencei instructions:
#   - A extension (lr.w, sc.w, amo*) is allowed (VexiiRiscv has it)
#   - no C extension (every instruction word must be 32 bits wide)
#   - no F/D (flw/fsw/fadd... and float CSR accessors)
#   - no access to CSR 0x3A0-0x3A2 (biRISC-V cache-control CSRs, pmpcfg0-2
#     on VexiiRiscv: a leftover from the brisv port would be a bug here)
# Usage: check_isa.sh OBJDUMP file.elf
# Returns 0 when clean, 1 when a forbidden instruction is found.
set -eu

OBJDUMP=${1:?objdump}
ELF=${2:?elf}

OBJCOPY=$(echo "$OBJDUMP" | sed 's/objdump$/objcopy/')

# objdump selects the ISA from .riscv.attributes; drop that section so the
# default (all of G + C) disassembler is used and nothing is hidden as
# .2byte/.4byte.
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
$OBJCOPY --remove-section=.riscv.attributes "$ELF" "$TMP"
DIS=$($OBJDUMP -d -M no-aliases "$TMP")

rc=0

# Instruction lines look like:  "     4c:\t00a12023 \tsw\ta0,0(sp)"
insns=$(printf '%s\n' "$DIS" | grep -E '^[[:space:]]*[0-9a-f]+:[[:space:]]' || true)

# C extension: a 16-bit encoding is printed as 4 hex digits
short=$(printf '%s\n' "$insns" | awk -F'\t' '{ gsub(/ /, "", $2); if (length($2) == 4) print }')
if [ -n "$short" ]; then
    echo "check-isa: 16-bit (C extension) instructions found:" >&2
    printf '%s\n' "$short" | head -20 >&2
    rc=1
fi

# F/D extension mnemonics
fp=$(printf '%s\n' "$insns" | awk -F'\t' '$3 ~ /^(f[a-z]+\.[sdq]|flw|fsw|fld|fsd|fmv\.|fcvt\.|fsgnj|fmadd|fmsub|fnm|fclass|feq|flt|fle|fmin|fmax|fsqrt|fdiv|fmul|fadd|fsub|frcsr|fscsr|frrm|fsrm|frflags|fsflags)/' )
if [ -n "$fp" ]; then
    echo "check-isa: F/D extension instructions found:" >&2
    printf '%s\n' "$fp" | head -20 >&2
    rc=1
fi

# CSR 0x3A0-0x3A2: decoded from the instruction word, not from the mnemonic
# (objdump prints these as pmpcfg0..2). SYSTEM opcode 0x73 with
# funct3 != 0 and != 4 is a Zicsr instruction, csr = word[31:20].
csr=$(printf '%s\n' "$insns" | awk -F'\t' '
    function hex(s,   i, v) {
        v = 0
        for (i = 1; i <= length(s); i++)
            v = v * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1
        return v
    }
    {
        w = $2; gsub(/ /, "", w)
        if (length(w) != 8) next
        v = hex(w)
        f3 = int(v / 4096) % 8
        if (v % 128 == 115 && f3 != 0 && f3 != 4) {
            c = int(v / 1048576)
            if (c >= 928 && c <= 930) print
        }
    }')
if [ -n "$csr" ]; then
    echo "check-isa: access to CSR 0x3a0-0x3a2 found:" >&2
    printf '%s\n' "$csr" | head -20 >&2
    rc=1
fi

# Undecodable words in code sections
unk=$(printf '%s\n' "$insns" | awk -F'\t' '$3 ~ /^\.(2byte|4byte|insn|word|short)/' )
if [ -n "$unk" ]; then
    echo "check-isa: undecodable words in code:" >&2
    printf '%s\n' "$unk" | head -20 >&2
    rc=1
fi

n=$(printf '%s\n' "$insns" | grep -c . || true)
if [ $rc -eq 0 ]; then
    echo "check-isa: $ELF OK ($n instructions, all 32-bit, no C/F/D, no CSR 0x3a0-0x3a2)"
fi
exit $rc
