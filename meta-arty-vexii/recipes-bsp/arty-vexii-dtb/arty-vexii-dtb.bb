# SPDX-License-Identifier: MIT
SUMMARY = "Device tree blob of the VexiiRiscv Arty A7-35 board"
DESCRIPTION = "Compiles sw/dts/arty-vexii.dts of this repository (the same \
source as the standalone OpenSBI build in sw/opensbi) and deploys \
arty-vexii.dtb, which OpenSBI embeds as FW_FDT_PATH."
# LICENSE describes the deployed DTB, i.e. the licence of the DTS (dual
# licensed, see its SPDX line, which LIC_FILES_CHKSUM tracks); this recipe
# file itself is MIT like the rest of the layer
LICENSE = "GPL-2.0-only | BSD-3-Clause"
LIC_FILES_CHKSUM = "file://arty-vexii.dts;beginline=1;endline=1;md5=04e7fcfa563b66dfa8c4981f29382dd8"

COMPATIBLE_MACHINE = "arty-vexii"
PACKAGE_ARCH = "${MACHINE_ARCH}"

# Single source of the DTS: sw/dts in this repository
FILESEXTRAPATHS:prepend := "${ARTY_VEXII_REPO}/sw/dts:"
SRC_URI = "file://arty-vexii.dts"

S = "${WORKDIR}"
B = "${WORKDIR}/build"

DEPENDS = "dtc-native"

inherit deploy nopackages

do_configure[noexec] = "1"
do_compile[cleandirs] = "${B}"

# Warnings are errors, as in sw/opensbi/Makefile
do_compile() {
    dtc -I dts -O dtb -o ${B}/arty-vexii.dtb ${S}/arty-vexii.dts 2> ${B}/dtc.log || {
        cat ${B}/dtc.log; bbfatal "dtc failed"; }
    if [ -s ${B}/dtc.log ]; then
        cat ${B}/dtc.log
        bbfatal "dtc warnings in arty-vexii.dts"
    fi
}

do_install[noexec] = "1"

do_deploy() {
    install -m 0644 ${B}/arty-vexii.dtb ${DEPLOYDIR}/arty-vexii.dtb
}
addtask deploy after do_compile before do_build
