#!/bin/sh
# Build the boot image stored in the Arty SPI configuration flash.
#
# The flash image is the sequence of UART loader frames (24-byte header +
# payload each, 4-byte aligned, tools/uart_load.py --dry-run); the boot ROM
# reads it from flash offset 0x00400000 when sw[0] = 1 (hw/bootrom/main.c,
# boot_from_qspi) and jumps to the entry of the last frame.
#
# Usage: tools/mk-flash-img.sh [-o OUT] [IMAGE] [-- uart_load.py options]
#   IMAGE  ELF or raw binary (default: the Yocto OpenSBI fw_payload.elf:
#          one frame for OpenSBI at 0x80000000 and one for the Linux
#          payload at 0x80400000, entry 0x80000000; a raw binary gives a
#          single frame, see --addr/--entry)
#   OUT    output file (default: build/flash/flash-img.bin in the repository)
#   options after '--' are passed to uart_load.py (e.g. --addr/--entry for
#   a raw binary)
#
# Then write bitstream + image into the flash (vivado.mk targets):
#   make -C hw/ArtyVexii flash FLASH_IMG=<absolute OUT> FLASH_IMG_OFFSET=0x00400000
set -eu

TOP=$(cd "$(dirname "$0")/.." && pwd)
FLASH_SIZE=$((16 * 1024 * 1024))
FLASH_IMG_OFFSET=0x00400000

out="$TOP/build/flash/flash-img.bin"
img="$TOP/build/tmp/deploy/images/arty-vexii/fw_payload.elf"

while [ $# -gt 0 ]; do
    case "$1" in
    -o) out=${2:?-o needs a file}; shift 2 ;;
    -h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --) shift; break ;;
    -*) echo "mk-flash-img: unknown option $1" >&2; exit 2 ;;
    *) img=$1; shift ;;
    esac
done

[ -f "$img" ] || { echo "mk-flash-img: $img not found" >&2; exit 1; }
mkdir -p "$(dirname "$out")"

python3 "$TOP/tools/uart_load.py" --dry-run "$out" "$@" "$img"

size=$(wc -c < "$out")
max=$((FLASH_SIZE - FLASH_IMG_OFFSET))
if [ "$size" -gt "$max" ]; then
    echo "mk-flash-img: image $size B does not fit between $FLASH_IMG_OFFSET and the end of the 16 MB flash ($max B)" >&2
    rm -f "$out"
    exit 1
fi

abs=$(cd "$(dirname "$out")" && pwd)/$(basename "$out")
echo "mk-flash-img: $abs ($size B, flash $FLASH_IMG_OFFSET..$(printf '0x%08x' $((FLASH_IMG_OFFSET + size - 1))))"
echo "write it with:"
echo "  make -C $TOP/hw/ArtyVexii flash FLASH_IMG=$abs FLASH_IMG_OFFSET=$FLASH_IMG_OFFSET"
