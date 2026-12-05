# vexiiriscv-arty-linux: stage 7 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 7: AXI Quad SPI and AXI Ethernet
Lite in the SoC, Linux networking**.

AXI Quad SPI (configuration flash, STARTUPE2) and AXI Ethernet Lite (MII,
DP83848J PHY) in the block design and the top level, a rising edge PLIC
gateway patch for the Ethernet pulse interrupt with its simulation test,
device tree and kernel driver, and init scripts that start DHCP at boot
without blocking the login.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
