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
frame (24-byte header + payload) to a file instead of a serial port.

Typical use: the OpenSBI `fw_payload.bin` (platform `generic`, FDT and
Linux built in, `FW_TEXT_START=0x80000000`), loaded at the default
`--addr 0x80000000`:

    tools/uart_load.py build/tmp/deploy/images/arty-vexii/fw_payload.bin --term

The ROM executes `fence; fence.i` and jumps to the entry in M-mode with
interrupts disabled, `a0 = mhartid (0)`, `a1 = 0` (OpenSBI uses its built-in
FDT). At 500000 bd loading the Linux `fw_payload.bin` takes about 205 s;
use the QSPI path below for regular booting.

## mk-flash-img.sh: boot from the SPI flash (sw[0] = 1)

The boot ROM boots from the 16 MB configuration flash when switch sw[0]
is on. Flash layout:

| Offset                  | Content                                             |
|-------------------------|-----------------------------------------------------|
| 0x000000 - 0x3FFFFF     | FPGA bitstream (`make mcs`)                         |
| 0x400000 - 0xFFFFFF     | boot image = UART frame (`uart_load.py --dry-run`)  |

1. Build the image (default input: the Yocto
   `build/tmp/deploy/images/arty-vexii/fw_payload.bin`, default
   output `build/flash/flash-img.bin`):

       tools/mk-flash-img.sh [-o OUT] [IMAGE] [-- uart_load.py options]

2. Write bitstream + image into the flash and reconfigure the FPGA from it
   (targets of `hw/common/vivado.mk`; pass an absolute path, `make -C`
   changes the directory):

       make -C hw/ArtyVexii flash \
           FLASH_IMG=$PWD/build/flash/flash-img.bin FLASH_IMG_OFFSET=0x00400000

   `make ... mcs` with the same variables only builds the `.mcs`.

3. Set sw[0] = 1 and press reset (or power cycle). The ROM prints the
   JEDEC ID, the image header and a '.' per 512 KB, checks the crc32 and
   jumps to the entry point. On any error it prints
   `QSPI boot failed: <reason>, falling back to UART` and waits for an
   image on the UART as usual.

Reasons: `no controller` (bitstream without AXI Quad SPI), `spi timeout`,
`no flash` (JEDEC ID 000000/FFFFFF), `no image (erased flash)`, `magic`,
`hdr-crc`, `size`, `range`, `entry` (as in the UART protocol),
`size (beyond flash end)`, `CRC ERR` (payload crc32).
