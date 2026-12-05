# Host tools

Both tools talk to the VexiiRiscv Arty A7-35 boot ROM (`hw/bootrom/`).
Defaults: serial port `$ARTY_UART` (else `/dev/ttyUSB1`), baud
`$ARTY_BAUD` (else 500000, set by the boot ROM in the AXI UART16550:
divisor 10 at 81.25 MHz, i.e. 507812 bd, +1.56 %). The whole boot (ROM,
OpenSBI, Linux) runs at this one rate, so a single session shows it all:
`picocom -b 500000 /dev/serial/by-id/...`.

## uart_load.py

Loads an ELF or raw binary into DDR through the boot ROM UART protocol
(see the docstring and `hw/bootrom/main.c`). `--dry-run OUT` writes the
frames to a file (flash image layout) instead of a serial port.

### Segmented images

An image is a sequence of one or more frames (`hw/bootrom/image.h`), each
with its own header crc and payload crc. Every frame except the last has
`entry = 0xFFFFFFFF` ("more frames follow, do not jump"); the last frame
holds the real entry point, which must lie inside that last frame. A
one-frame image is exactly the original format, so raw binaries, the
`hello` example and the standalone OpenSBI still load unchanged. A ROM
without segment support rejects a non-last frame with `E entry` (0xFFFFFFFF
is not word aligned), i.e. it fails cleanly; `--single` builds one frame
for such a ROM.

ELF input: one frame per `PT_LOAD` with file data (`p_filesz` bytes at
`p_paddr`; the `p_memsz - p_filesz` .bss tail is not sent, the program
zeroes it itself, `--include-bss` sends it). Segments closer than `--gap`
(default 64 KB) are merged into one frame, the hole sent as zeros. The
frame holding the entry is sent last, the others in address order. Zero
runs inside file data are always sent: the DDR is not zeroed before the
load (DDR test patterns, earlier images).

Typical use: the OpenSBI `fw_payload.elf` (platform `generic`, FDT and
Linux built in, `FW_TEXT_START=0x80000000`, Linux at 0x80400000):

    tools/uart_load.py build/tmp/deploy/images/arty-vexii/fw_payload.elf --term

It gives two frames: the Linux payload (`.payload`, 0x80400000, about
5.8 MB) followed by OpenSBI (0x80000000, `.text` .. `.htif`, about 261 KB,
entry 0x80000000), about 6.3 MB in total instead of the 10.2 MB of the flat
`fw_payload.bin`, whose 3.7 MB of zeros between `_fw_end` and 0x80400000
(OpenSBI .bss, scratch, heap) are not needed: OpenSBI clears its .bss
and initialises scratch and heap itself. The ROM prints, per frame,
`OK` and `UART: segment <n>: 0x<load> + <size> B, crc 0x<crc>, more
follow|last`; the host sends the next header right after that line.

The ROM executes `fence; fence.i` once, after the last frame, and jumps to
the entry in M-mode with interrupts disabled, `a0 = mhartid (0)`, `a1 = 0`
(OpenSBI uses its built-in FDT). At 500000 bd (about 49.9 KB/s) loading
the segmented Linux image takes about 126 s (the flat `fw_payload.bin`
205 s); use the QSPI path below for regular booting.

## mk-flash-img.sh: boot from the SPI flash (sw[0] = 1)

The boot ROM boots from the 16 MB configuration flash when switch sw[0]
is on. Flash layout:

| Offset                  | Size   | Content                                              |
|-------------------------|--------|------------------------------------------------------|
| 0x000000 - 0x3FFFFF     | 4 MB   | FPGA bitstream (`make mcs`, about 1.1 MB)            |
| 0x400000 - 0xFFFFFF     | 12 MB  | boot image = UART frames (`uart_load.py --dry-run`)  |

Flash: Spansion S25FL128S (JEDEC 01 20 18), 16 MB, 3-byte addresses, read
with READ 0x03 over standard (x1) SPI through the AXI Quad SPI at
0x93000000 (legacy mode, 32-bit transfers, SCK = 81.25 MHz / 4).
`FLASH_IMG_OFFSET` = 0x400000 is fixed in `hw/bootrom/platform.h`,
`tools/mk-flash-img.sh` and `hw/common/vivado.mk`.

The image is the frame sequence described above, the frames back to back:
the first header at 0x400000, every next header at the first 4-byte
boundary after the end of the previous payload (zero padding in between,
never sent on the UART; with payload sizes that are multiples of 4, as
for fw_payload, there is none and the image equals the UART byte stream).
Each frame (all words little-endian, as on the UART):

| Offset | Field                                         |
|--------|-----------------------------------------------|
| +0     | magic 0x4C565242 ("BRVL")                     |
| +4     | load_addr                                     |
| +8     | size of the payload in bytes                  |
| +12    | entry, 0xFFFFFFFF = more frames follow        |
| +16    | crc32 (zlib) of the payload                   |
| +20    | crc32 (zlib) of bytes +0..+19                 |
| +24    | payload                                       |

The ROM reads frames until the one with a real entry; every frame must
lie inside the flash (`size (beyond flash end)`), a header that would
start past the flash end gives `no last segment (flash end)`, an erased
header after the first frame `missing segment (erased flash)`. Every
payload must lie in DDR below 0x8FFFF000: the last 4 KB of the DDR hold
the ROM CRC-32 tables (cached by the D$, which keeps the copy loop SPI
bound; `uart_load.py` checks this). Default image from `fw_payload.elf`:

| Flash offset | Load address | Size        | Content                         |
|--------------|--------------|-------------|---------------------------------|
| 0x400000     | 0x80400000   | 6 035 288 B | Linux Image with initramfs      |
| 0x9C1770     | 0x80000000   | 267 392 B   | OpenSBI (+ FDT), entry 0x80000000 |

6 302 728 B in total, flash 0x400000..0xA02C07.

1. Build the image (default input: the Yocto
   `build/tmp/deploy/images/arty-vexii/fw_payload.elf`, default
   output `build/flash/flash-img.bin`; the frames are listed):

       tools/mk-flash-img.sh [-o OUT] [IMAGE] [-- uart_load.py options]

2. Write bitstream + image into the flash and reconfigure the FPGA from it
   (targets of `hw/common/vivado.mk`; pass an absolute path, `make -C`
   changes the directory):

       make -C hw/ArtyVexii flash \
           FLASH_IMG=$PWD/build/flash/flash-img.bin FLASH_IMG_OFFSET=0x00400000

   `make ... mcs` with the same variables only builds the `.mcs`. Neither
   target builds the bitstream: they use the existing
   `hw/ArtyVexii/arty_vexii/arty_vexii.bit` as it is (error if missing;
   build it first with `make -C hw/ArtyVexii fpga`), so no
   `-o arty_vexii/arty_vexii.bit` is needed.

3. Set sw[0] = 1 and press reset (or power cycle). The ROM prints the
   JEDEC ID and capacity, then per frame the header, a '.' per 512 KB and
   the checked crc32, then the total time and rate, and jumps to the entry
   of the last frame. Expected console output (500000 bd):

       Boot from QSPI flash (sw[0]=1), image at 0x00400000
       QSPI: JEDEC ID 0x00012018 (16 MB), FIFO 256 words
       QSPI: image load=0x80400000 size=6035288 entry=0xffffffff (segment 1 at 0x00400000, more follow)
       ............
       QSPI: segment 1: 0x80400000 + 6035288 B, crc 0x<crc> OK
       QSPI: image load=0x80000000 size=267392 entry=0x80000000 (segment 2 at 0x009c1770, last)
       .
       QSPI: segment 2: 0x80000000 + 267392 B, crc 0x<crc> OK
       QSPI: 6302680 B in <ms> ms (<KB/s> KB/s), 2 segments OK
       Jumping to 0x80000000

   The copy is bounded by the SPI clock (32 bits = 128 CPU cycles), about
   2.3-2.5 MB/s, i.e. roughly 2.5-2.8 s for 6.3 MB. On any error the ROM
   prints `QSPI boot failed: <reason>, falling back to UART` and waits
   for an image on the UART as usual.

Reasons: `no controller` (bitstream without AXI Quad SPI), `spi timeout`,
`no flash` (JEDEC ID 000000/FFFFFF), `no image (erased flash)`, `magic`,
`hdr-crc`, `size`, `range`, `entry` (as in the UART protocol),
`size (beyond flash end)`, `CRC ERR` (payload crc32), and for the
following frames `missing segment (erased flash)`, `no last segment
(flash end)`.
