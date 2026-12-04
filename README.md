# vexiiriscv-arty-linux: stage 2-3 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 2-3: Boot ROM, SoC simulation and
block design with UART16550**.

BRAM boot ROM with UART image loader, DDR test and a QSPI flash boot path
with UART fallback; host tools uart_load.py and mk-flash-img.sh; Vivado
block design (MIG DDR3, AXI UART16550, AXI GPIO, interconnect), top level
with the boot ROM memory and its content check of the routed design; SoC
simulation with AXI slave models, a QSPI flash model and UART, PLIC and
timer tests.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
