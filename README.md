# vexiiriscv-arty-linux: stage 9 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 9: LiteEth MAC as a reusable Vivado
IP core**.

LiteEth (MAC + MII PHY) generated from pinned LiteX/LiteEth sources with
two LiteEth patches, packaged as an AXI4-Lite IP core with CDC constraints,
a Verilator testbench, design notes and integration notes; the Arty design
keeps AXI Ethernet Lite.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
