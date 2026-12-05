# vexiiriscv-arty-linux: stage 6 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 6: Segmented boot images for the
UART and QSPI loaders**.

The boot ROM and tools/uart_load.py load an image as a sequence of frames,
so the Linux image skips the zeros between OpenSBI and the kernel (6.3 MB
instead of 10.2 MB); CRC tables in DDR for a QSPI copy at the SPI limit;
QSPI constraints for SCK = ui_clk / 4; flash image layout documented in
tools/README.md.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
