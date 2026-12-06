# vexiiriscv-arty-linux: stage 8 snapshot

Linux-capable VexiiRiscv SoC on the Digilent Arty A7-35, built in stages.
This commit is the state after **stage 8: Faster VexiiRiscv configuration
with branch prediction and 2-way caches**.

Configuration E2: 2-way 8 KiB L1 caches, BTB + gshare + RAS, asynchronous
register file in LUTRAM, LSU bypass and late ALU (about 2.1x Dhrystone and
1.7x CoreMark per MHz), with a synthesis gate against a register file
mapped to block RAM.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
