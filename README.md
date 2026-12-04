# vexiiriscv-arty-linux: stage 1 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 1: VexiiRiscv generation, IP
packaging and first simulation**.

VexiiRiscv RV32IMA + S/U + Sv32 generated with vexiiriscv.soc.litex.SocGen
at a pinned SHA (CLINT and PLIC inside), the committed netlist, an AXI
wrapper packaged as a Vivado IP core, and a Verilator testbench of the
netlist for reset vector, timer and fence.i.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
