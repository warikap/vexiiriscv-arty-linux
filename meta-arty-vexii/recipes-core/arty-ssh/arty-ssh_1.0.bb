# SPDX-License-Identifier: MIT
SUMMARY = "SSH server start-up for the VexiiRiscv Arty A7-35 (dropbear)"
DESCRIPTION = "BusyBox init script that creates an ed25519 host key and \
starts dropbear, both in one background job, so that the login prompt is \
not delayed by the key generation (which waits for the kernel random \
number generator) or by the server start."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://arty-ssh"
S = "${WORKDIR}"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

# Started by /etc/init.d/rcS (BusyBox init, no update-rc.d in this image):
# /etc/rcS.d/S50arty-ssh, after arty-network (S40); stopped from rcK
# (rc6.d) before the network (K40). The init script of the dropbear
# package itself (/etc/init.d/dropbear, RSA key) is not linked anywhere:
# without the sysvinit distro feature update-rc.d does nothing.
do_install() {
    install -d ${D}${sysconfdir}/init.d ${D}${sysconfdir}/rcS.d \
        ${D}${sysconfdir}/rc0.d ${D}${sysconfdir}/rc6.d
    install -m 0755 ${S}/arty-ssh ${D}${sysconfdir}/init.d/arty-ssh
    ln -sf ../init.d/arty-ssh ${D}${sysconfdir}/rcS.d/S50arty-ssh
    ln -sf ../init.d/arty-ssh ${D}${sysconfdir}/rc0.d/K30arty-ssh
    ln -sf ../init.d/arty-ssh ${D}${sysconfdir}/rc6.d/K30arty-ssh
}

# dropbear, dropbearkey: dropbear (/etc/default/dropbear: DROPBEAR_EXTRA_ARGS,
# -B added by the image feature allow-empty-password); cut, renice, usleep:
# busybox; /var/log on the tmpfs: arty-volatile (rcS.d/S01)
RDEPENDS:${PN} = "dropbear busybox arty-volatile"
