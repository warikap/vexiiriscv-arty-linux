#!/bin/sh
# Synthesis gate for the VexiiRiscv IP (defect D-E8.4-1).
#
# Usage: synth_check.sh <vexii synthesis log> <marker file>
#
# Checks the out-of-context synthesis log of the VexiiRiscv IP cell:
# - no 'Synth 8-6430' (block RAM with an absorbed read address register
#   that may return wrong data on a read/write address collision);
# - no Ram_1w_1ra memory (asynchronous read, RTL object 'ram_1ra' in
#   hw/ip/vexii/src/vexii_rams.v) in a Block RAM mapping report: these
#   memories must be distributed RAM (LUTRAM);
# - at least one Ram_1w_1ra memory in the Distributed RAM final mapping
#   report (proves that the reports were found and parsed).
# The marker is deleted first and written only on success.
set -u
log="$1"
marker="$2"
rm -f "$marker"

if [ ! -f "$log" ]; then
    echo "ERROR: synth_check: $log not found"
    exit 1
fi

fail=0

n6430=$(grep -c 'Synth 8-6430' "$log")
if [ "$n6430" -ne 0 ]; then
    echo "ERROR: synth_check: $n6430 x Synth 8-6430 (block RAM read/write collision) in $log:"
    grep 'Synth 8-6430' "$log" | sort -u
    fail=1
fi

# report section is set by the 'Block RAM:' / 'Distributed RAM:' headers
# and cleared by the 'Note:' line that ends every mapping table
bram=$(awk '
    /^Block RAM: /       { s = "bram"; next }
    /^Distributed RAM: / { s = (index($0, "Final") ? "dram_final" : "dram"); next }
    /^Note: /            { s = ""; next }
    s == "bram" && /ram_1ra/ { print }
' "$log")
if [ -n "$bram" ]; then
    echo "ERROR: synth_check: Ram_1w_1ra memories mapped to block RAM in $log:"
    echo "$bram"
    fail=1
fi

ndram=$(awk '
    /^Block RAM: /       { s = "bram"; next }
    /^Distributed RAM: / { s = (index($0, "Final") ? "dram_final" : "dram"); next }
    /^Note: /            { s = ""; next }
    s == "dram_final" && /ram_1ra/ { n++ }
    END { print n + 0 }
' "$log")
if [ "$ndram" -eq 0 ]; then
    echo "ERROR: synth_check: no Ram_1w_1ra memory in the Distributed RAM final mapping report of $log"
    fail=1
fi

if [ "$fail" -ne 0 ]; then
    exit 1
fi
echo "synth_check: OK, 0 x Synth 8-6430, $ndram Ram_1w_1ra memories in distributed RAM, none in block RAM ($log)"
echo "OK: 0 x Synth 8-6430, $ndram Ram_1w_1ra in distributed RAM" > "$marker"
