# SPDX-License-Identifier: MIT
SUMMARY = "Network start-up for the VexiiRiscv Arty A7-35 (lo + eth0 DHCP)"
DESCRIPTION = "BusyBox init script that brings up lo and, in one \
background job, eth0 (AXI Ethernet Lite, link up) and udhcpc, so that \
the login prompt is delayed neither by the PHY start nor by a missing \
cable or DHCP server."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://arty-network"
S = "${WORKDIR}"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

# Started by /etc/init.d/rcS (BusyBox init, no update-rc.d in this image):
# /etc/rcS.d/S40arty-network, after mdev (S04/S06 if present), stopped
# from rcK (rc0.d/rc6.d)
do_install() {
    install -d ${D}${sysconfdir}/init.d ${D}${sysconfdir}/rcS.d \
        ${D}${sysconfdir}/rc0.d ${D}${sysconfdir}/rc6.d
    install -m 0755 ${S}/arty-network ${D}${sysconfdir}/init.d/arty-network
    ln -sf ../init.d/arty-network ${D}${sysconfdir}/rcS.d/S40arty-network
    ln -sf ../init.d/arty-network ${D}${sysconfdir}/rc0.d/K40arty-network
    ln -sf ../init.d/arty-network ${D}${sysconfdir}/rc6.d/K40arty-network
}

# ip, udhcpc, hostname, usleep: busybox; lease handling: busybox-udhcpc;
# /var/log (udhcpc log) on the tmpfs: arty-volatile (rcS.d/S01)
RDEPENDS:${PN} = "busybox busybox-udhcpc arty-volatile"
