# SPDX-License-Identifier: MIT
SUMMARY = "Minimal initramfs for VexiiRiscv on the Arty A7-35"
DESCRIPTION = "BusyBox (init, mdev, getty/login, shell) and base-files, \
bundled into the linux-yocto kernel as its initramfs. Root logs in \
without a password on the UART16550 console ttyS0; eth0 is configured \
by DHCP in the background."
LICENSE = "MIT"

# Explicit list instead of packagegroup-core-boot, which pulls in
# VIRTUAL-RUNTIME_dev_manager (eudev + kmod + openssl unless overridden):
# BusyBox (shell, init, getty/login, mdev) with its inittab, base-files,
# base-passwd and netbase; busybox-udhcpc (DHCP lease script) and
# arty-network (lo + eth0 with udhcpc in the background, rcS.d/S40);
# arty-volatile (rcS.d/S01: /var/volatile/{log,tmp} and /run/lock on the
# tmpfs mounts, in place of initscripts' populate-volatile.sh)
PACKAGE_INSTALL = "base-files base-passwd netbase busybox busybox-mdev busybox-inittab busybox-udhcpc arty-volatile arty-network ${ROOTFS_BOOTSTRAP_INSTALL}"

# Only the features requested in arty-vexii.yml (empty-root-password ...).
# bitbake.conf adds EXTRA_IMAGE_FEATURES with "+=" before the recipe is
# parsed, so a plain assignment here must include it again; otherwise
# zap_empty_root_password locks root ("root:*" in /etc/passwd).
IMAGE_FEATURES = "${EXTRA_IMAGE_FEATURES}"
IMAGE_LINGUAS = ""
# Keep busybox' recommended extras (syslog, ...) out of the image;
# busybox-udhcpc is listed explicitly above
NO_RECOMMENDATIONS = "1"

# The initramfs is bundled into the kernel: no kernel inside it
PACKAGE_EXCLUDE = "kernel-image-*"

IMAGE_FSTYPES = "${INITRAMFS_FSTYPES}"
IMAGE_NAME_SUFFIX ?= ""

# The machine adds opensbi to EXTRA_IMAGEDEPENDS, but opensbi embeds the
# kernel, which bundles this image: building it from here would be a
# circular dependency (opensbi -> kernel:do_deploy -> this image)
EXTRA_IMAGEDEPENDS:remove = "opensbi"

inherit core-image

IMAGE_ROOTFS_SIZE = "8192"
IMAGE_ROOTFS_EXTRA_SPACE = "0"

# image_types.bbclass adds /init -> /sbin/init (BusyBox init, which reads
# /etc/inittab: mounts, rcS, getty on ttyS0). The kernel opens /dev/console
# for /init before devtmpfs is mounted, so the node must be in the cpio.
ROOTFS_POSTPROCESS_COMMAND += "arty_initramfs_dev_console"
arty_initramfs_dev_console() {
    install -d -m 0755 ${IMAGE_ROOTFS}/dev
    [ -e ${IMAGE_ROOTFS}/dev/console ] || mknod -m 0600 ${IMAGE_ROOTFS}/dev/console c 5 1
}
