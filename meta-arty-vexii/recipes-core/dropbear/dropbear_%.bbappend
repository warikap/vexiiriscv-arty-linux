# SPDX-License-Identifier: MIT
# dropbear for VexiiRiscv (arty-vexii)
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# Backport from dropbear 2024.84: without an RSA host key, 2022.83 still
# offers rsa-sha2-256 and ssh-rsa as host key algorithms (disablekey()
# compared signature types with key types), and a client that picks one
# makes the server child exit with "Failed assertion (rsa.c:164)". The
# board has an ed25519 host key only (arty-ssh). RSA itself stays enabled,
# so RSA user keys in authorized_keys keep working.
SRC_URI:append:arty-vexii = " file://0001-Disable-rsa-signatures-when-no-rsa-hostkey.patch"
