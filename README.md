# vexiiriscv-arty-linux: stage 0 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 0: Vivado batch flow and Arty A7-35
constraints**.

Shared Vivado batch flow (hw/common/vivado.mk: project, bitstream, JTAG
programming, configuration flash, block design export), the Arty A7-35
master constraints, timing constraints for a single clock domain on the MIG
ui_clk and a prepared, not yet used QSPI constraint file.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
