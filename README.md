# vexiiriscv-arty-linux: stage 4-5 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 4-5: OpenSBI, Yocto layer for Linux
6.6 and a single 500 kbaud console**.

Upstream OpenSBI 1.4 (generic platform, fw_payload with built-in DTB) with
an S-mode test payload, the device tree, the Yocto scarthgap layer
meta-arty-vexii and kas configuration for Linux 6.6 with a bundled BusyBox
initramfs; OpenSBI and interrupt priority tests in the simulation; one
console speed of 500000 bd from the boot ROM to the Linux login.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
