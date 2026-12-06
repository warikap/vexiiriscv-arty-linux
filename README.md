# VexiiRiscv + Linux on the Digilent Arty A7-35

A minimal Linux-capable RISC-V SoC on the Arty A7-35 board
(`xc7a35ticsg324-1L`, 256 MB DDR3, 16 MB QSPI flash, 100 Mbit Ethernet):

- **CPU:** [VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv) RV32IMA +
  Zicsr/Zifencei + S/U modes + MMU Sv32 (no C, F, D), generated to Verilog
  with `vexiiriscv.soc.litex.SocGen` (CLINT and PLIC inside) at a pinned
  SHA and packaged as a Vivado IP core. 2-way 8 KiB L1 caches, BTB + gshare
  + RAS, 1.437 DMIPS/MHz and 2.862 CoreMark/MHz on the board.
- **One clock domain:** the CPU, buses and peripherals all run on the MIG
  `ui_clk` (81.25 MHz); there are no clock domain crossings outside the MIG
  and the Ethernet PHY interface.
- **Boot chain:** BRAM boot ROM (UART loader or QSPI flash) -> upstream
  OpenSBI 1.4 (`generic` platform, `fw_payload` with a built-in device
  tree) -> Linux 6.6 with a bundled BusyBox initramfs (Yocto scarthgap,
  built with kas).
- **Console:** `ttyS0` on an AXI UART16550 at 500000 baud, one speed from
  the first boot ROM line to the Linux login.
- **Network:** AXI Ethernet Lite (MII), DHCP at boot, SSH (dropbear).
  A LiteEth MAC packaged as a Vivado IP core is included as an alternative.
- **Reboot:** `reboot` in Linux resets the whole SoC through OpenSBI
  `syscon-reboot` and a GPIO driven soft reset; the board boots again from
  the flash without a host.

From power-on to the login prompt takes about 10.6 s (boot from the
flash). Measured results (boot times, network throughput, FPGA resources,
timing) are in [RESULTS.md](RESULTS.md). The comparison of CPU performance
with other soft cores (Dhrystone, CoreMark, VexiiRiscv configuration study,
biRISC-V) is in the companion repository
[riscv-softcore-bench](https://github.com/warikap/riscv-softcore-bench).

## Block diagram

```
                    CLK100MHZ
                        |
                    clk_wiz ---- 200 MHz ----> MIG 7-series ---- DDR3 256 MB
                        |                        | ui_clk 81.25 MHz (whole SoC)
                        +-- 25 MHz eth_ref_clk   |
                                                 | AXI4 32-bit (mBus)
    +--------------------------------------+     |
    | VexiiRiscv IP (vexii_axi)            |-----+
    |  RV32IMA S/U Sv32, L1 I$/D$ 8 KiB    |
    |  CLINT 0xF001_0000, PLIC 0xF0C0_0000 |
    +--------------------------------------+
                  | AXI4-Lite (pBus)
            periph crossbar
      +--------+----------+---------+-----------+--------------+
      |        |          |         |           |              |
   boot ROM  UART16550  Quad SPI   GPIO      Ethernet Lite
   32 KiB    ttyS0      S25FL128S  sw[3:0]   MII, DP83848J
   (BRAM)    irq 1      (x1, flash LEDs,     irq 3 (edge)
             (level)     boot)     soft reset
```

The soft reset (GPIO2 bit 3) drives a 1.3 ms pulse on the board reset
input of the MIG (`sys_rst`), so the whole SoC, including the DDR
controller, starts again; the FPGA keeps its configuration.

## Memory map

| Address | Size | Device | Bus | Interrupt |
|---|---|---|---|---|
| 0x0000_0000 | 32 KiB | Boot ROM (BRAM, executable, not cached) | pBus | |
| 0x8000_0000 | 256 MiB | DDR3 (MIG), cached | mBus | |
| 0x9200_0000 | 64 KiB | AXI UART16550 (16550 registers at +0x1000, 4 bytes apart) | pBus | PLIC 1, level |
| 0x9300_0000 | 64 KiB | AXI Quad SPI (configuration flash) | pBus | |
| 0x9400_0000 | 64 KiB | AXI GPIO: sw[3:0]; GPIO2: LED1-3, bit 3 = SoC soft reset | pBus | |
| 0x9500_0000 | 64 KiB | AXI Ethernet Lite | pBus | PLIC 3, rising edge |
| 0xF001_0000 | | CLINT (`mtime` at 81.25 MHz) | in the CPU IP | |
| 0xF0C0_0000 | | PLIC | in the CPU IP | |

The PLIC of VexiiRiscv has level gateways only; a patch
(`hw/ip/vexii/patches/0001-plic-edge-sources.patch`) adds a rising edge
gateway for source 3, because Ethernet Lite signals with a one-cycle pulse.

Boot ROM: `sw[0] = 1` boots from the QSPI flash (image at flash offset
0x400000), `sw[0] = 0` waits for an image on the UART. The last 4 KiB of
the DDR (0x8FFF_F000) hold the CRC tables of the ROM while it loads.

## Requirements

- Vivado 2024.2 (Artix-7, the free edition is enough).
- JDK 21 and sbt, only to regenerate the CPU netlist (`make -C hw/ip/vexii
  gen`); the generated netlist is committed.
- `riscv64-unknown-elf-gcc` (e.g. the Debian/Ubuntu package
  `gcc-riscv64-unknown-elf`) for the boot ROM and the standalone OpenSBI.
- `dtc` (device-tree-compiler), Python 3 with pyserial, Verilator >= 5.0
  for the simulation.
- [kas](https://kas.readthedocs.io/) and the usual Yocto host packages for
  Linux.
- A serial terminal, e.g. `picocom -b 500000 /dev/ttyUSB1` (the Arty UART
  is interface 1 of its FT2232; a `/dev/serial/by-id/...-if01-port0` path
  is more robust when several boards are connected).

## Build

```
source <Vivado install>/2024.2/settings64.sh

# CPU IP: package the committed netlist (add 'fetch gen' to regenerate it)
make -C hw/ip/vexii ip

# Boot ROM (bootrom.coe is committed; rebuild after changes)
make -C hw/bootrom all check-isa install

# Bitstream: hw/ArtyVexii/arty_vexii/arty_vexii.bit (about 7 minutes)
make -C hw/ArtyVexii fpga

# Linux: build/tmp/deploy/images/arty-vexii/fw_payload.{elf,bin}
kas build arty-vexii.yml

# Flash image for the QSPI boot: build/flash/flash-img.bin
tools/mk-flash-img.sh
```

The Vivado flow is a batch flow (`hw/common/vivado.mk`). The block design
is recreated from `hw/ArtyVexii/src/bd/system.tcl`, a script exported with
`write_bd_tcl -no_ip_version` (`make bd-export`); it is not edited by hand.
The build checks the boot ROM contents of the routed design against
`bootrom.coe` and the synthesis of the CPU register file (`rom_check`,
`synth_check`) before it writes a bitstream.

Optional settings of the Yocto build (mirrors, thread counts) go into
`build/conf/site.conf`, which kas does not overwrite.

## Program and boot

Over JTAG (volatile) and the UART:

```
make -C hw/ArtyVexii program            # HW_TARGET=*<serial>A selects a cable
# sw[0] = 0: the boot ROM waits for an image on the UART
tools/uart_load.py build/tmp/deploy/images/arty-vexii/fw_payload.elf --term
```

Loading Linux over the UART takes about 126 s (6.4 MB at 500000 baud).
`tools/uart_load.py` uses `$ARTY_UART` (default `/dev/ttyUSB1`) and
`--port`.

From the flash (persistent, about 2.7 s to load the image):

```
make -C hw/ArtyVexii flash FLASH_IMG=$PWD/build/flash/flash-img.bin \
    FLASH_IMG_OFFSET=0x00400000
# sw[0] = 1, then press the reset button or power cycle the board
```

Expected console output (abridged):

```
VexiiRiscv Arty A7-35 boot ROM src-<hash>
misa=0x40141101 mhartid=0x00000000
DDR test 0x80000000 +1024 KB: PASS (140 ms)
Boot from QSPI flash (sw[0]=1), image at 0x00400000
...
Jumping to 0x80000000
OpenSBI v1.4
...
Linux version 6.6...
...
arty-vexii login: root
```

The root login has no password (development image, see below).

## Network, SSH, reboot and power-off

- **Network:** `eth0` comes up at boot and `udhcpc` runs in the background,
  so the login does not wait for DHCP (an address follows a few seconds
  later; the board also boots without a cable). The MAC address
  `02:0a:35:00:00:01` is set in the device tree.
- **SSH:** dropbear starts in the background after the network (an
  ed25519 host key is created at every boot, log in
  `/var/log/arty-ssh.log`): `ssh root@<board-ip>`,
  `scp -O file root@<board-ip>:/tmp/` (no sftp server, hence `-O`). By
  default root logs in **without a password**
  (`ARTY_SSH_ALLOW_EMPTY_PASSWORD = "1"` in `arty-vexii.yml`): use it only
  on a private test network. Set it to `"0"` and give a public key in
  `ARTY_SSH_AUTHORIZED_KEYS`, see `meta-arty-vexii/README.md`.
- **reboot:** Linux -> SBI SRST -> OpenSBI `syscon-reboot` writes bit 3 of
  GPIO2_DATA of `gpio_0` (0x9400_0008) -> reset of the whole SoC, the same
  path as the reset button. The boot ROM starts again (flash with
  `sw[0] = 1`, UART with `sw[0] = 0`).
- **poweroff:** the board cannot switch its power off; Linux stops and
  the CPU waits in `wfi` until the reset button is pressed.

## Simulation

```
make -C hw/sim test          # boot ROM, UART, PLIC, timer, QSPI, AXI ordering
make -C hw/sim test-opensbi  # OpenSBI with a test payload (sw/opensbi)
make -C hw/sim test-reboot   # SBI reboot through the soft reset path
make -C hw/sim test-liteeth  # LiteEth IP testbench
```

The Verilator models use the CPU IP wrapper with C++ models of the boot
ROM, UART16550, GPIO, Quad SPI with a flash model and a MIG-like DDR
(`hw/sim/tb/tb_soc.cpp`). The header of `hw/sim/Makefile` lists all tests
and models; `make -C hw/sim test-srst-rtl` checks the soft reset logic of
the top level.

## Repository layout

| Path | Contents |
|---|---|
| `hw/common/vivado.mk` | shared Vivado batch flow: project, bitstream, program, mcs, flash, bd-export |
| `hw/ip/vexii/` | VexiiRiscv generation (`make fetch gen`, options in `gen.args`), PLIC edge patch, committed netlist `rtl/VexiiArty.v`, AXI wrapper and IP packaging (`make ip`) |
| `hw/ip/liteeth/` | LiteEth MAC + MII PHY as an AXI4-Lite IP core (generation, patches, CDC constraints, design notes in `doc/E9.1.md`, integration notes in `doc/integration/`) |
| `hw/ArtyVexii/` | Vivado project: block design script, top level (QSPI, soft reset), XDC, ROM and synthesis checks |
| `hw/bootrom/` | boot ROM: UART loader, QSPI boot with segmented images, DDR test |
| `hw/sim/` | Verilator testbenches and test programs |
| `sw/opensbi/` | standalone OpenSBI build with an S-mode test payload, upstream patches |
| `sw/dts/` | device tree of the SoC (used by both OpenSBI builds) |
| `meta-arty-vexii/` | Yocto layer: machine, OpenSBI, kernel configuration, initramfs image, network, SSH |
| `arty-vexii.yml` | kas configuration (poky scarthgap at a pinned commit) |
| `tools/` | host tools: `uart_load.py` (UART loader), `mk-flash-img.sh` (flash image) |

Comments and notes refer to the development steps as `E<stage>.<step>`
(for example E8.4) and to bitstream revisions as `revNNN`; RESULTS.md maps
them to the stages. The history of this repository has one commit per
stage.

## Licence

This project is released under the BSD 3-Clause License, see
[LICENSE](LICENSE). Files under another licence say so in an
`SPDX-License-Identifier` line (and, for the Yocto recipes, in their
`LICENSE` field); files without such a line are BSD-3-Clause. The licence
texts are in [LICENSES/](LICENSES) (REUSE layout).

Files of this repository under another licence:

| Files | Origin | Licence |
|---|---|---|
| `sw/dts/arty-vexii.dts` | own device tree of the board, used by Linux and built into OpenSBI | GPL-2.0-only OR BSD-3-Clause |
| `meta-arty-vexii/recipes-kernel/linux/files/arty-vexii.cfg`, `defconfig` | Linux kernel configuration | GPL-2.0-only, as Linux |
| `meta-arty-vexii/` (recipes, bbappends, `conf/`, init scripts, BusyBox configuration fragments, `README.md`), `arty-vexii.yml` | Yocto layer and kas configuration | MIT, as poky/OpenEmbedded; the `LICENSE` field of `arty-vexii-dtb.bb` describes the DTB it deploys (`GPL-2.0-only \| BSD-3-Clause`, as the DTS) |
| `hw/common/vivado.mk` | derived from the `vivado.mk` of [verilog-ethernet](https://github.com/alexforencich/verilog-ethernet) (Alex Forencich) | MIT (licence text in the file) |
| `hw/ArtyVexii/src/constr/Arty-A7-35-Master.xdc` | [Digilent master XDC](https://github.com/Digilent/digilent-xdc), Copyright (c) Digilent, Inc. | MIT |
| `hw/ip/vexii/patches/` | patch to [VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv) (PLIC edge gateway) | MIT, as VexiiRiscv |
| `hw/ip/liteeth/patches/` | patches to [LiteEth](https://github.com/enjoy-digital/liteeth) | BSD-2-Clause, as LiteEth |
| `sw/opensbi/patches/*.patch` | backports of upstream [OpenSBI](https://github.com/riscv-software-src/opensbi) commits | BSD-2-Clause, as OpenSBI |
| `meta-arty-vexii/recipes-core/dropbear/files/*.patch` | backport of an upstream [Dropbear](https://github.com/mkj/dropbear) commit | MIT (Dropbear licence) |

Generated files (no licence header; origin and licence here):

| Files | Generated by | Licence |
|---|---|---|
| `hw/ip/vexii/rtl/VexiiArty.v` | SpinalHDL from [VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv) (SHA and command in `VexiiArty.gen.txt`); the netlist consists of VexiiRiscv and SpinalHDL library code | MIT, as VexiiRiscv and the SpinalHDL library (the LGPL of the SpinalHDL compiler does not extend to its output) |
| `hw/ip/liteeth/rtl/liteeth_core.v`, `liteeth_core.csr.csv` | [LiteEth](https://github.com/enjoy-digital/liteeth), [LiteX](https://github.com/enjoy-digital/litex) and [Migen](https://github.com/m-labs/migen) (SHAs in `liteeth_core.gen.txt`) | BSD-2-Clause, as LiteEth/LiteX/Migen |
| `hw/ip/*/rtl/*.gen.txt` | the Makefiles of `hw/ip/vexii` and `hw/ip/liteeth` (provenance) | BSD-3-Clause |
| `hw/ArtyVexii/src/bd/system.tcl` | Vivado `write_bd_tcl` export of the block design, with the MIG 7-series project; instantiates Xilinx IP (MIG, AXI UART16550, AXI Quad SPI, AXI GPIO, AXI Ethernet Lite, interconnect, clocking wizard, processor system reset) | BSD-3-Clause; the IP cores themselves are licensed by AMD/Xilinx with Vivado |
| `hw/bootrom/bootrom.coe`, `bootrom.mem` | the boot ROM build of `hw/bootrom` | BSD-3-Clause |

Not included, fetched at build time: VexiiRiscv, SpinalHDL, LiteX,
LiteEth, Migen, OpenSBI, Linux, poky/Yocto, BusyBox, Dropbear, each
under its own licence.

`hw/sim/tb/qspi_model.h` and `hw/common/vivado.mk` come from the companion
biRISC-V project of the same author, [biriscv-arty-linux](https://github.com/warikap/biriscv-arty-linux).
