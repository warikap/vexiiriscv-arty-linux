# SPDX-License-Identifier: MIT
# busybox for VexiiRiscv (arty-vexii): config fragments merged by
# busybox.inc (merge_config.sh) on top of the poky defconfig.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# line-editing.cfg: longer ash command lines (pasting over the console)
SRC_URI:append:arty-vexii = " file://line-editing.cfg"
