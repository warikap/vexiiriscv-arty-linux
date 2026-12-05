# SPDX-License-Identifier: MIT
# linux-yocto 6.6 for VexiiRiscv (arty-vexii): rv32ima, no C/F/D, !SMP,
# OpenSBI (SBI 2.0), UART16550 console ttyS0, Image with the bundled
# initramfs (OpenSBI fw_payload payload).
#
# There is no BSP description for this machine in yocto-kernel-cache, so
# the configuration is the defconfig below (expanded with alldefconfig)
# plus the fragment arty-vexii.cfg (kernel-yocto audits that every option
# of the fragment ends up in the final .config). No kernel patches: the
# biRISC-V ones (FENCE.I via SBI, SBI v0.1) are not needed with VexiiRiscv
# (FENCE.I writes back the D-cache) and OpenSBI.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

COMPATIBLE_MACHINE:arty-vexii = "arty-vexii"
KMACHINE:arty-vexii = "arty-vexii"
KBRANCH:arty-vexii = "v6.6/standard/base"
KCONFIG_MODE:arty-vexii = "alldefconfig"
# No netfilter etc. from the standard kernel type
KERNEL_EXTRA_FEATURES:arty-vexii = ""

SRC_URI:append:arty-vexii = " \
    file://defconfig \
    file://arty-vexii.cfg \
"

# poky.conf appends features/debug/debug-kernel.scc (DEBUG_INFO etc.)
KERNEL_FEATURES:remove:arty-vexii = "features/debug/debug-kernel.scc"

# Compress the bundled initramfs with gzip. CONFIG_INITRAMFS_COMPRESSION_*
# only exists while CONFIG_INITRAMFS_SOURCE is set in .config, but
# kernel.bbclass passes the source on the make command line; usr/Makefile
# reads the compression symbol the same way.
KERNEL_EXTRA_ARGS:append:arty-vexii = " CONFIG_INITRAMFS_COMPRESSION_GZIP=y"
