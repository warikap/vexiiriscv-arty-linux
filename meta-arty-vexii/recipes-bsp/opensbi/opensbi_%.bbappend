# SPDX-License-Identifier: MIT
# OpenSBI (poky opensbi_1.4.bb, upstream v1.4 a2b255b8, the same SHA as the
# standalone build in sw/opensbi) for VexiiRiscv (arty-vexii):
# generic platform, rv32ima ilp32, fw_payload with the kernel Image (bundled
# initramfs) and arty-vexii.dtb built in. Deploys fw_payload.{bin,elf}.
#
# Patches from sw/opensbi/patches: 0001 and 0002 (upstream v1.5) are not
# needed here, they only fix linking with the bare-metal
# riscv64-unknown-elf binutils, while Yocto links with the Linux toolchain
# (--exclude-libs and -pie supported, FW_PIC=y as in the base recipe).
# 0003 (upstream v1.9, syscon regmap reg_stride in bytes) is needed by the
# board reboot (syscon-reboot at offset 0x8 of gpio_0, see sw/dts).

# The image embeds this machine's kernel and DTB
PACKAGE_ARCH:arty-vexii = "${MACHINE_ARCH}"

FILESEXTRAPATHS:prepend:arty-vexii := "${ARTY_VEXII_REPO}/sw/opensbi/scripts:${ARTY_VEXII_REPO}/sw/opensbi/patches:"

# Instruction set check of the firmware, shared with sw/opensbi; syscon
# regmap fix for the reboot (same patch file as the standalone build)
SRC_URI:append:arty-vexii = " \
    file://check_isa.sh \
    file://0003-lib-utils-regmap-Fix-reg_stride-calculation-in-syscon.patch \
"

# Image layout (same as sw/opensbi/Makefile):
#   0x80000000  OpenSBI (FW_TEXT_START, where the boot ROM loads the image)
#   0x80400000  kernel Image (rv32 Linux must start on a 4 MiB boundary)
#   0x82200000  FDT copy for the kernel (FW_PAYLOAD_FDT_ADDR)
ARTY_FW_TEXT_START = "0x80000000"
ARTY_FW_PAYLOAD_OFFSET = "0x400000"
ARTY_FW_PAYLOAD_ADDR = "0x80400000"
ARTY_FW_PAYLOAD_FDT_ADDR = "0x82200000"

EXTRA_OEMAKE:append:arty-vexii = " \
    PLATFORM_RISCV_XLEN=32 \
    PLATFORM_RISCV_ISA=rv32ima_zicsr_zifencei \
    PLATFORM_RISCV_ABI=ilp32 \
    FW_TEXT_START=${ARTY_FW_TEXT_START} \
    FW_PAYLOAD_OFFSET=${ARTY_FW_PAYLOAD_OFFSET} \
    FW_PAYLOAD_FDT_ADDR=${ARTY_FW_PAYLOAD_FDT_ADDR} \
"

# The base recipe already depends on virtual/kernel:do_deploy (the payload
# name contains "Image"); the FDT comes from arty-vexii-dtb
do_compile[depends] += "${@'arty-vexii-dtb:do_deploy' if d.getVar('MACHINE') == 'arty-vexii' else ''}"

# Layout and ISA checks of the image. No $((...)): the BitBake shell parser
# does not accept arithmetic expansion.
do_compile:append:arty-vexii() {
    fw=${B}/build/platform/generic/firmware/fw_payload.elf
    payload=${DEPLOY_DIR_IMAGE}/${RISCV_SBI_PAYLOAD}
    pa=$(${NM} $fw | awk '$3 == "payload_bin" { print $1 }')
    fe=$(${NM} $fw | awk '$3 == "_fw_end" { print $1 }')
    [ -n "$pa" -a -n "$fe" ] || bbfatal "payload_bin/_fw_end not found in fw_payload.elf"

    # The kernel must sit exactly at FW_TEXT_START + FW_PAYLOAD_OFFSET
    [ $(printf '%d' 0x$pa) -eq $(printf '%d' ${ARTY_FW_PAYLOAD_ADDR}) ] || \
        bbfatal "payload_bin at 0x$pa, expected ${ARTY_FW_PAYLOAD_ADDR}"

    # OpenSBI places the hart stack + scratch and its heap behind _fw_end
    # at run time: keep 64 KiB free below the kernel
    [ $(expr $(printf '%d' 0x$fe) + 65536) -le $(printf '%d' ${ARTY_FW_PAYLOAD_ADDR}) ] || \
        bbfatal "_fw_end 0x$fe + stack/heap reaches the kernel"

    # The kernel (incl. .bss: image_size at offset 16 of the RISC-V Image
    # header, "RSC\x05" magic at 56) must end below the FDT copy
    [ "$(od -An -c -j56 -N3 $payload | tr -d ' ')" = "RSC" ] || \
        bbfatal "$payload is not a RISC-V Image"
    isize=$(od -An -tu4 -j16 -N4 $payload | tr -d ' ')
    kend=$(expr $(printf '%d' ${ARTY_FW_PAYLOAD_ADDR}) + $isize)
    [ $kend -le $(printf '%d' ${ARTY_FW_PAYLOAD_FDT_ADDR}) ] || \
        bbfatal "kernel end $(printf '0x%x' $kend) overlaps the FDT at ${ARTY_FW_PAYLOAD_FDT_ADDR}"
    bbnote "kernel 0x80400000..$(printf '0x%x' $kend) (image_size $isize), FDT at ${ARTY_FW_PAYLOAD_FDT_ADDR}"

    # Board reboot (syscon-reboot in the DTB): the generic defconfig must
    # still enable the syscon reset and regmap drivers
    kc=${B}/build/platform/generic/kconfig/.config
    for o in CONFIG_FDT_RESET=y CONFIG_FDT_RESET_SYSCON=y CONFIG_FDT_REGMAP=y CONFIG_FDT_REGMAP_SYSCON=y; do
        grep -qx "$o" $kc || bbfatal "OpenSBI $kc: $o missing (needed by the reboot)"
    done

    # No C/F/D in the firmware (the kernel payload is checked separately)
    sh ${WORKDIR}/check_isa.sh ${OBJDUMP} $fw .payload || bbfatal "check_isa failed"
}
