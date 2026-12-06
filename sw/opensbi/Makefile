###############################################################################
# Stage 4: standalone upstream OpenSBI (generic platform, FDT) for the
# VexiiRiscv Arty A7-35, as fw_payload with an S-mode SBI test payload and
# the board device tree (sw/dts/arty-vexii.dts) built in.
#
#   make             fetch + patch + dtb + payload + fw_payload + check-isa
#                    + frame + map
#   make fetch       clone upstream OpenSBI at the pinned SHA (upstream/)
#   make patch       reset upstream to the pinned SHA, apply patches/*.patch
#   make dtb         build/arty-vexii.dtb (dtc, warnings are errors)
#   make payload     build/payload/payload.{elf,bin,lst}
#   make opensbi     build/fw_payload.{elf,bin} (+ .lst)
#   make check-isa   no C/F/D in fw_payload.elf (firmware part) and payload
#   make frame       tools/uart_load.py --dry-run -> build/fw_payload.frame
#   make map         symbols / layout of the image
#   make clean       remove build/
#   make distclean   remove build/ and upstream/
#
# Load on the board (boot ROM jumps to 0x80000000 in M-mode, a0 = 0, a1 = 0):
#   python3 tools/uart_load.py --term sw/opensbi/build/fw_payload.bin
#
# Options:
#   PAYLOAD_TIMER_US=10000   timer test period in microseconds (simulation:
#                            e.g. 1000 or 200 to save cycles)
#   PAYLOAD_TIMER_N=4        number of timer rounds (last one uses wfi)
#   PAYLOAD_SRST=shutdown    last action of the payload: SRST "shutdown"
#                            (not supported on this board: OpenSBI returns
#                            an error, the payload ends in a wfi loop),
#                            "reboot" (cold reboot: OpenSBI's syscon-reboot
#                            sets bit 3 of gpio_0 GPIO2_DATA, the SoC resets)
#                            or "none" (wfi loop)
#   FW_PAYLOAD_OFFSET=0x400000  payload offset from FW_TEXT_START
#   FW_PAYLOAD_FDT_ADDR=0x82200000  where OpenSBI copies the FDT for the
#                            next stage (upstream generic default)
#   DTS=<file>               device tree source
#   CROSS_COMPILE=riscv64-unknown-elf-
#   FW_PIC=y|n               default: y if the linker supports -pie
###############################################################################

TOP            := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
REPO           := $(abspath $(TOP)/../..)
UPSTREAM       := $(TOP)/upstream
BUILD          ?= $(TOP)/build

# Pinned upstream: OpenSBI v1.4, the version of opensbi_1.4.bb in Yocto
# scarthgap
OSBI_URL       := https://github.com/riscv-software-src/opensbi.git
OSBI_SHA       := a2b255b88918715173942f2c5e1f97ac9e90c877
OSBI_SRC       := $(UPSTREAM)/opensbi
PATCHES        := $(sort $(wildcard $(TOP)/patches/*.patch))

CROSS_COMPILE  ?= riscv64-unknown-elf-
CC             := $(CROSS_COMPILE)gcc
OBJCOPY        := $(CROSS_COMPILE)objcopy
OBJDUMP        := $(CROSS_COMPILE)objdump
NM             := $(CROSS_COMPILE)nm
SIZE           := $(CROSS_COMPILE)size
READELF        := $(CROSS_COMPILE)readelf
DTC            ?= dtc

# Core: RV32IMA + Zicsr + Zifencei, no C/F/D, soft-float ilp32
ISA            := rv32ima_zicsr_zifencei
ABI            := ilp32
TIMEBASE_HZ    := 81250000

# Image layout
FW_TEXT_START       := 0x80000000
# rv32 Linux must start on a 4 MiB boundary. The test payload does not care:
# FW_PAYLOAD_OFFSET=0x100000 shrinks the UART frame from 4.2 MB to 1.1 MB
# (the gap between OpenSBI and the payload is sent as zeros).
FW_PAYLOAD_OFFSET   ?= 0x400000
# FDT copy for the next stage: 30 MiB above the payload, far beyond a
# kernel Image with a bundled ~6-7 MiB initramfs (+ .bss)
FW_PAYLOAD_FDT_ADDR ?= 0x82200000
PAYLOAD_BASE        := $(shell printf '0x%08X' $$(( $(FW_TEXT_START) + $(FW_PAYLOAD_OFFSET) )))

PAYLOAD_TIMER_US ?= 10000
PAYLOAD_TIMER_N  ?= 4
PAYLOAD_SRST     ?= shutdown
# SBI SRST reset type (0 shutdown, 1 cold reboot), -1: no SRST call
PAYLOAD_SRST_TYPE := $(or $(if $(filter shutdown,$(PAYLOAD_SRST)),0),$(if $(filter reboot,$(PAYLOAD_SRST)),1),$(if $(filter none,$(PAYLOAD_SRST)),-1))
$(if $(PAYLOAD_SRST_TYPE),,$(error PAYLOAD_SRST must be shutdown, reboot or none))
PAYLOAD_TICKS    := $(shell echo $$(( $(PAYLOAD_TIMER_US) * ($(TIMEBASE_HZ) / 10000) / 100 )))

DTS            ?= $(REPO)/sw/dts/arty-vexii.dts
DTB            := $(BUILD)/arty-vexii.dtb

PAYLOAD_DIR    := $(TOP)/payload
PAYLOAD_OUT    := $(BUILD)/payload
PAYLOAD_ELF    := $(PAYLOAD_OUT)/payload.elf
PAYLOAD_BIN    := $(PAYLOAD_OUT)/payload.bin
PAYLOAD_CFLAGS := -march=$(ISA) -mabi=$(ABI) -mcmodel=medany -O2 -g \
                  -ffreestanding -fno-builtin -nostdlib -fno-common \
                  -fno-pic -mstrict-align -std=gnu11 \
                  -Wall -Wextra -Werror \
                  -DTIMEBASE_HZ=$(TIMEBASE_HZ)u -DTIMER_TICKS=$(PAYLOAD_TICKS)u \
                  -DTIMER_N=$(PAYLOAD_TIMER_N) -DFW_TEXT_START=$(FW_TEXT_START)u \
                  -DSRST_TYPE=$(PAYLOAD_SRST_TYPE) \
                  -DFDT_ADDR=$(FW_PAYLOAD_FDT_ADDR)u
PAYLOAD_LDFLAGS := -march=$(ISA) -mabi=$(ABI) -nostdlib -nostartfiles -static \
                  -T $(PAYLOAD_DIR)/payload.ld -Wl,--defsym=PAYLOAD_BASE=$(PAYLOAD_BASE) \
                  -Wl,-Map,$(PAYLOAD_OUT)/payload.map -Wl,--no-warn-rwx-segments
PAYLOAD_OBJS   := $(PAYLOAD_OUT)/start.o $(PAYLOAD_OUT)/main.o

# Position-independent firmware as in Yocto (opensbi_1.4.bb), if the linker
# can do -pie. The Ubuntu bare-metal binutils (riscv64-unknown-elf, 2.42)
# cannot ("-pie not supported"), so the standalone build falls back to a
# static link at FW_TEXT_START, which is where the boot ROM loads it anyway.
LD_PIE_OK      := $(shell echo 'void _start(void){}' | $(CC) -march=$(ISA) -mabi=$(ABI) \
                    -fPIE -nostdlib -Wl,-pie -Wl,--no-dynamic-linker -x c - -o /dev/null \
                    >/dev/null 2>&1 && echo y || echo n)
FW_PIC         ?= $(LD_PIE_OK)

OSBI_OUT       := $(BUILD)/opensbi
OSBI_FW        := $(OSBI_OUT)/platform/generic/firmware
OSBI_MAKE_ARGS := CROSS_COMPILE=$(CROSS_COMPILE) \
                  PLATFORM=generic \
                  PLATFORM_RISCV_XLEN=32 \
                  PLATFORM_RISCV_ISA=$(ISA) \
                  PLATFORM_RISCV_ABI=$(ABI) \
                  FW_TEXT_START=$(FW_TEXT_START) \
                  FW_PIC=$(FW_PIC) \
                  FW_DYNAMIC=n FW_JUMP=n FW_PAYLOAD=y \
                  FW_PAYLOAD_OFFSET=$(FW_PAYLOAD_OFFSET) \
                  FW_PAYLOAD_PATH=$(PAYLOAD_BIN) \
                  FW_FDT_PATH=$(DTB) \
                  FW_PAYLOAD_FDT_ADDR=$(FW_PAYLOAD_FDT_ADDR)

FW_ELF         := $(BUILD)/fw_payload.elf
FW_BIN         := $(BUILD)/fw_payload.bin

CHECK_ISA      := $(TOP)/scripts/check_isa.sh
UART_LOAD      := $(REPO)/tools/uart_load.py

FETCH_STAMP    := $(UPSTREAM)/.fetched-$(OSBI_SHA)
PATCH_STAMP    := $(BUILD)/.patched

# Fixed committer identity for 'git am' (the committer date is the author
# date of each patch): the commit hashes of the patched tree, and with them
# OPENSBI_VERSION_GIT (git describe, printed in the boot banner), do not
# depend on who builds the image
GIT_ID         := -c user.name=arty-vexii -c user.email=build@localhost

.PHONY: all fetch patch dtb payload opensbi check-isa frame map clean distclean FORCE

all: opensbi check-isa frame map
	@echo "FW_PIC=$(FW_PIC)"

###############################################################################
# Fetch / patch (always from a clean pinned tree)
###############################################################################
fetch: $(FETCH_STAMP)

$(FETCH_STAMP):
	mkdir -p $(UPSTREAM)
	test -d $(OSBI_SRC)/.git || git clone $(OSBI_URL) $(OSBI_SRC)
	git -C $(OSBI_SRC) cat-file -e $(OSBI_SHA)^{commit} || git -C $(OSBI_SRC) fetch origin
	git -C $(OSBI_SRC) cat-file -e $(OSBI_SHA)^{commit}
	touch $@

patch: $(PATCH_STAMP)

$(PATCH_STAMP): $(FETCH_STAMP) $(PATCHES) $(TOP)/Makefile
	git -C $(OSBI_SRC) am --abort >/dev/null 2>&1 || true
	git -C $(OSBI_SRC) checkout -q -f -B arty-vexii $(OSBI_SHA)
	git -C $(OSBI_SRC) clean -q -fdx
	$(if $(PATCHES),git -C $(OSBI_SRC) $(GIT_ID) am -q --committer-date-is-author-date $(PATCHES))
	rm -rf $(OSBI_OUT)
	mkdir -p $(BUILD)
	touch $@

###############################################################################
# Device tree
###############################################################################
dtb: $(DTB)

$(DTB): $(DTS)
	mkdir -p $(BUILD)
	$(DTC) -I dts -O dtb -o $@.tmp $< 2> $@.log; rc=$$?; cat $@.log; \
	  test $$rc -eq 0 || { rm -f $@.tmp; exit $$rc; }; \
	  test ! -s $@.log || { echo "error: dtc warnings in $<" >&2; rm -f $@.tmp; exit 1; }
	mv $@.tmp $@

###############################################################################
# S-mode test payload
###############################################################################
payload: $(PAYLOAD_BIN)

# Rebuild when the options change
$(PAYLOAD_OUT)/flags: FORCE
	@mkdir -p $(PAYLOAD_OUT)
	@echo '$(PAYLOAD_CFLAGS) $(PAYLOAD_LDFLAGS)' | cmp -s - $@ || \
	  echo '$(PAYLOAD_CFLAGS) $(PAYLOAD_LDFLAGS)' > $@

# Separate compile and link steps: a one-shot "gcc -o x.elf a.c b.S"
# leaves the random name of its temporary object in .strtab
$(PAYLOAD_OUT)/%.o: $(PAYLOAD_DIR)/%.c $(PAYLOAD_DIR)/sbi.h $(PAYLOAD_OUT)/flags
	$(CC) $(PAYLOAD_CFLAGS) -c -o $@ $<

$(PAYLOAD_OUT)/%.o: $(PAYLOAD_DIR)/%.S $(PAYLOAD_DIR)/sbi.h $(PAYLOAD_OUT)/flags
	$(CC) $(PAYLOAD_CFLAGS) -c -o $@ $<

$(PAYLOAD_ELF): $(PAYLOAD_OBJS) $(PAYLOAD_DIR)/payload.ld
	$(CC) $(PAYLOAD_LDFLAGS) -o $@ $(PAYLOAD_OBJS)

$(PAYLOAD_BIN): $(PAYLOAD_ELF)
	$(OBJCOPY) -O binary $< $@
	$(OBJDUMP) -d $< > $(PAYLOAD_OUT)/payload.lst

###############################################################################
# OpenSBI fw_payload
###############################################################################
opensbi: $(FW_ELF) $(FW_BIN)

# The firmware objects .incbin the payload and the DTB, which the upstream
# dependency files do not track: they are always rebuilt (a few seconds).
# ELF and bin are copied in the same step, so any target that relinks the
# firmware (check-isa, map, ...) also refreshes fw_payload.bin.
$(FW_ELF): $(PATCH_STAMP) $(DTB) $(PAYLOAD_BIN) FORCE
	rm -rf $(OSBI_FW)
	$(MAKE) -C $(OSBI_SRC) O=$(OSBI_OUT) $(OSBI_MAKE_ARGS)
	cp $(OSBI_FW)/fw_payload.elf $@
	cp $(OSBI_FW)/fw_payload.bin $(FW_BIN)
	$(OBJDUMP) -d $@ > $(BUILD)/fw_payload.lst
	@# Payload must sit exactly at FW_TEXT_START + FW_PAYLOAD_OFFSET
	@pa=$$($(NM) $@ | awk '$$3 == "payload_bin" { print $$1 }'); \
	  test $$(( 0x$$pa )) -eq $$(( $(PAYLOAD_BASE) )) || \
	  { echo "error: payload at 0x$$pa, expected $(PAYLOAD_BASE)" >&2; exit 1; }
	@# OpenSBI places the hart stack + scratch (8 KiB) and the heap
	@# (0x8800 + TLB fifo) behind _fw_end at run time: keep 64 KiB free
	@fe=$$($(NM) $@ | awk '$$3 == "_fw_end" { print $$1 }'); \
	  test $$(( 0x$$fe + 0x10000 )) -le $$(( $(PAYLOAD_BASE) )) || \
	  { echo "error: _fw_end 0x$$fe + stack/heap reaches the payload" >&2; exit 1; }
	@# Board reboot (syscon-reboot in the DTB, patch 0003): the generic
	@# defconfig must still enable the syscon reset and regmap drivers
	@for o in CONFIG_FDT_RESET=y CONFIG_FDT_RESET_SYSCON=y CONFIG_FDT_REGMAP=y CONFIG_FDT_REGMAP_SYSCON=y; do \
	  grep -qx "$$o" $(OSBI_OUT)/platform/generic/kconfig/.config || \
	  { echo "error: OpenSBI .config: $$o missing (needed by the reboot)" >&2; exit 1; }; \
	done

# Written by the $(FW_ELF) recipe
$(FW_BIN): $(FW_ELF) ;

###############################################################################
# Checks / frame / map
###############################################################################
check-isa: $(FW_ELF) $(PAYLOAD_ELF)
	sh $(CHECK_ISA) $(OBJDUMP) $(FW_ELF) .payload
	sh $(CHECK_ISA) $(OBJDUMP) $(PAYLOAD_ELF)

frame: $(BUILD)/fw_payload.frame

$(BUILD)/fw_payload.frame: $(FW_BIN)
	python3 -I $(UART_LOAD) --dry-run $@ --addr $(FW_TEXT_START) --entry $(FW_TEXT_START) $<

map: $(FW_ELF) $(PAYLOAD_ELF)
	@echo "== fw_payload.elf sections"
	@$(SIZE) -A -x $(FW_ELF)
	@echo "== fw_payload.elf symbols"
	@$(NM) -n $(FW_ELF) | grep -E ' (_fw_start|_fw_rw_start|_fw_end|_fw_reloc_end|fw_fdt_bin|payload_bin)$$'
	@$(READELF) -lW $(FW_ELF) | grep -E 'LOAD|Entry'
	@echo "== payload.elf"
	@$(SIZE) -A -x $(PAYLOAD_ELF) | grep -E '^\.(text|rodata|data|bss|stack) '
	@$(NM) -n $(PAYLOAD_ELF) | grep -E ' (_start|_bss_start|_bss_end|_stack_top|_payload_end)$$'
	@echo "== files"
	@ls -l $(FW_ELF) $(FW_BIN) $(DTB) $(PAYLOAD_BIN) $(wildcard $(BUILD)/fw_payload.frame)
	@echo "FDT for the next stage: $(FW_PAYLOAD_FDT_ADDR) (totalsize $$(( $$(od -An -tu1 -j4 -N4 $(DTB) | awk '{ print $$1*16777216 + $$2*65536 + $$3*256 + $$4 }') )) B + fixups)"
	@echo "Timer test: $(PAYLOAD_TIMER_N) x $(PAYLOAD_TICKS) ticks ($(PAYLOAD_TIMER_US) us)"
	@echo "Payload end: PAYLOAD_SRST=$(PAYLOAD_SRST)"

clean:
	rm -rf $(BUILD)

distclean: clean
	rm -rf $(UPSTREAM)

FORCE:
