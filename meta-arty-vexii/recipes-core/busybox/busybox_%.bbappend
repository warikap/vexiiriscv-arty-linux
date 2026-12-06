# SPDX-License-Identifier: MIT
# busybox for VexiiRiscv (arty-vexii): config fragments merged by
# busybox.inc (merge_config.sh) on top of the poky defconfig.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# line-editing.cfg: longer ash command lines (pasting over the console)
# network.cfg: network applets for eth0 (AXI Ethernet Lite)
# devmem.cfg: devmem applet (register access for diagnostics)
SRC_URI:append:arty-vexii = " file://line-editing.cfg file://network.cfg file://devmem.cfg"

# udhcpc.d/50default: "ip addr replace" instead of "ip addr add", so a
# DHCP renew of the same lease does not print
# "ip: RTNETLINK answers: File exists". Fails if the upstream line changes.
do_install:append:arty-vexii() {
    f=${D}${sysconfdir}/udhcpc.d/50default
    if [ -f $f ]; then
        sed -i 's:/ip addr add dev \$interface local:/ip addr replace dev $interface local:' $f
        grep -q 'ip addr replace dev \$interface local' $f || \
            bbfatal "busybox: ip addr add not found in udhcpc.d/50default"
    fi
}
