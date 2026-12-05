# SPDX-License-Identifier: MIT
SUMMARY = "Volatile directories for the VexiiRiscv Arty A7-35 initramfs"
DESCRIPTION = "BusyBox init script that creates /var/volatile/log, \
/var/volatile/tmp and /run/lock on the tmpfs mounts, so the base-files \
links /var/log, /var/tmp and /var/lock resolve. Replaces initscripts' \
populate-volatile.sh, which this image does not install."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://arty-volatile"
S = "${WORKDIR}"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

# Started by /etc/init.d/rcS (BusyBox init, no update-rc.d in this image)
# first: /etc/rcS.d/S01arty-volatile, after "mount -a" in /etc/inittab
do_install() {
    install -d ${D}${sysconfdir}/init.d ${D}${sysconfdir}/rcS.d
    install -m 0755 ${S}/arty-volatile ${D}${sysconfdir}/init.d/arty-volatile
    ln -sf ../init.d/arty-volatile ${D}${sysconfdir}/rcS.d/S01arty-volatile
}

RDEPENDS:${PN} = "busybox"
