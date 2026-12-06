# SPDX-License-Identifier: MIT
SUMMARY = "Minimal initramfs for VexiiRiscv on the Arty A7-35"
DESCRIPTION = "BusyBox (init, mdev, getty/login, shell) and base-files, \
bundled into the linux-yocto kernel as its initramfs. Root logs in \
without a password on the UART16550 console ttyS0; eth0 is configured \
by DHCP in the background; dropbear (SSH, ed25519 host key) starts in \
the background, with root logins without a password when \
ARTY_SSH_ALLOW_EMPTY_PASSWORD = 1."
LICENSE = "MIT"

# Explicit list instead of packagegroup-core-boot, which pulls in
# VIRTUAL-RUNTIME_dev_manager (eudev + kmod + openssl unless overridden):
# BusyBox (shell, init, getty/login, mdev) with its inittab, base-files,
# base-passwd and netbase; busybox-udhcpc (DHCP lease script) and
# arty-network (lo + eth0 with udhcpc in the background, rcS.d/S40);
# arty-volatile (rcS.d/S01: /var/volatile/{log,tmp} and /run/lock on the
# tmpfs mounts, in place of initscripts' populate-volatile.sh);
# dropbear (SSH server, scp) and arty-ssh (rcS.d/S50: ed25519 host key and
# dropbear in the background)
PACKAGE_INSTALL = "base-files base-passwd netbase busybox busybox-mdev busybox-inittab busybox-udhcpc arty-volatile arty-network dropbear arty-ssh ${ROOTFS_BOOTSTRAP_INSTALL}"

# Only the features requested in arty-vexii.yml (empty-root-password ...).
# bitbake.conf adds EXTRA_IMAGE_FEATURES with "+=" before the recipe is
# parsed, so a plain assignment here must include it again; otherwise
# zap_empty_root_password locks root ("root:*" in /etc/passwd).
IMAGE_FEATURES = "${EXTRA_IMAGE_FEATURES}"

###############################################################################
# SSH (dropbear), see meta-arty-vexii/README.md
#
# ARTY_SSH_ALLOW_EMPTY_PASSWORD (set in arty-vexii.yml):
#   "1" (default): image feature allow-empty-password, i.e. "-B" in
#       DROPBEAR_EXTRA_ARGS of /etc/default/dropbear: root (empty password)
#       logs in over SSH without a password;
#   "0": no -B, dropbear refuses empty passwords: root logs in over SSH only
#       with a key from ARTY_SSH_AUTHORIZED_KEYS (or after setting a root
#       password). The console login on ttyS0 is not affected.
# The variable wins over an allow-empty-password in EXTRA_IMAGE_FEATURES.
###############################################################################
ARTY_SSH_ALLOW_EMPTY_PASSWORD ??= "1"
IMAGE_FEATURES:append = "${@' allow-empty-password' if d.getVar('ARTY_SSH_ALLOW_EMPTY_PASSWORD') == '1' else ''}"
IMAGE_FEATURES:remove = "${@'' if d.getVar('ARTY_SSH_ALLOW_EMPTY_PASSWORD') == '1' else 'allow-empty-password'}"

# Optional public keys for root: a file on the build host (one key per
# line, authorized_keys format), installed as ~root/.ssh/authorized_keys.
# The initramfs is rebuilt when the file changes.
ARTY_SSH_AUTHORIZED_KEYS ??= ""
do_rootfs[file-checksums] += "${@'%s:True' % d.getVar('ARTY_SSH_AUTHORIZED_KEYS') if d.getVar('ARTY_SSH_AUTHORIZED_KEYS') else ''}"

python () {
    v = d.getVar('ARTY_SSH_ALLOW_EMPTY_PASSWORD')
    if v not in ('0', '1'):
        bb.fatal('ARTY_SSH_ALLOW_EMPTY_PASSWORD must be "0" or "1", not "%s"' % v)
}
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

# authorized_keys for root, and a check that dropbear's -B matches
# ARTY_SSH_ALLOW_EMPTY_PASSWORD. Must run after the IMAGE_FEATURES
# post-process commands ssh_allow_empty_password / ssh_allow_root_login:
# rootfs-postcommands.bbclass is inherited deferred, so its "+=" lands
# after this recipe's "+="; ":append" is applied after all of them.
ROOTFS_POSTPROCESS_COMMAND:append = " arty_ssh_config"
arty_ssh_config() {
    keys="${ARTY_SSH_AUTHORIZED_KEYS}"
    if [ -n "$keys" ]; then
        [ -r "$keys" ] || bbfatal "ARTY_SSH_AUTHORIZED_KEYS: cannot read $keys"
        install -d -m 0700 ${IMAGE_ROOTFS}${ROOT_HOME}/.ssh
        install -m 0600 "$keys" ${IMAGE_ROOTFS}${ROOT_HOME}/.ssh/authorized_keys
        bbnote "arty-ssh: $(grep -c . "$keys") key(s) from $keys in ${ROOT_HOME}/.ssh/authorized_keys"
    fi

    f=${IMAGE_ROOTFS}${sysconfdir}/default/dropbear
    [ -f $f ] || bbfatal "$f missing (dropbear not installed?)"
    args=$(sed -n 's/^DROPBEAR_EXTRA_ARGS="*\([^"]*\)"*$/\1/p' $f)
    case " $args " in
    *" -w "*) bbwarn "$f: -w in '$args': root cannot log in over SSH (image feature allow-root-login missing)" ;;
    esac
    case " $args " in
    *" -B "*) b=1 ;;
    *) b=0 ;;
    esac
    [ "$b" = "${ARTY_SSH_ALLOW_EMPTY_PASSWORD}" ] || \
        bbfatal "$f: DROPBEAR_EXTRA_ARGS='$args' does not match ARTY_SSH_ALLOW_EMPTY_PASSWORD=${ARTY_SSH_ALLOW_EMPTY_PASSWORD}"
    bbnote "arty-ssh: DROPBEAR_EXTRA_ARGS='$args' (ARTY_SSH_ALLOW_EMPTY_PASSWORD=${ARTY_SSH_ALLOW_EMPTY_PASSWORD})"
}
