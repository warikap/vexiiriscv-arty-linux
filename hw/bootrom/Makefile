# VexiiRiscv Arty A7-35 boot ROM
#
#   make            build/bootrom.{elf,bin,lst,coe,mem}
#   make size       section sizes and BRAM usage
#   make check-isa  fail if the ELF contains C/F/D instructions
#   make install    copy bootrom.coe / bootrom.mem next to this Makefile, only
#                   when the content differs (keeps the mtime, so no needless
#                   bitstream rebuild)
#                   (tracked in git, used by the block design)
#   make clean
#
# The block design initialises the BRAM from the TRACKED hw/bootrom/bootrom.coe,
# not from build/. 'make all' alone does not update it: after every change
# of the ROM sources run 'make all check-isa install' and commit the sources
# together with the new bootrom.coe/.mem in ONE commit, before 'make fpga'
# (bitstream build).
#
# Options: MEMTEST_SIZE=<bytes> (default 1 MB), CPU_HZ=<Hz> (default 81.25 MHz),
#          UART_BAUD=<bd> (default 500000; divisor = round(CPU_HZ / 16 / UART_BAUD)),
#          BOOTROM_VERSION=<string>, BUILD_DATE=<string>
#
# BOOTROM_VERSION defaults to "src-" + the first 8 hex digits of a sha256
# over the ROM sources (sorted relative names + contents of *.c *.h *.S *.ld
# Makefile scripts/*; bootrom.coe/.mem, build/ and examples/ excluded).
# It does not use git, so the same sources always give a byte-identical
# bootrom.coe, in or outside the repository. BUILD_DATE is empty by default
# (banner without a date); set it explicitly to embed one.

CROSS_COMPILE ?= riscv64-unknown-elf-
CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump
SIZE    := $(CROSS_COMPILE)size

BUILD   := build
TARGET  := $(BUILD)/bootrom

BRAM_BYTES := 32768
BRAM_WORDS := $(shell echo $$(($(BRAM_BYTES) / 4)))

MEMTEST_SIZE    ?= 0x100000
CPU_HZ          ?= 81250000
UART_BAUD       ?= 500000
SRC_HASH_FILES   = $(sort $(wildcard *.c *.h *.S *.ld) Makefile \
                   $(filter-out %.pyc scripts/__pycache__,$(wildcard scripts/*)))
BOOTROM_VERSION ?= src-$(shell sha256sum $(SRC_HASH_FILES) | sha256sum | cut -c1-8)
BUILD_DATE      ?=

# Core ISA: RV32IMA + Zicsr + Zifencei, no C/F/D
ARCH_FLAGS := -march=rv32ima_zicsr_zifencei -mabi=ilp32
CFLAGS  := $(ARCH_FLAGS) -Os -g -ffreestanding -nostdlib -fno-builtin \
           -ffunction-sections -fdata-sections -fno-common \
           -Wall -Wextra -Werror -std=gnu11 \
           -DCRC32_TABLES_IN_DDR -DMEMTEST_SIZE=$(MEMTEST_SIZE)u -DCPU_HZ=$(CPU_HZ)u -DUART_BAUD=$(UART_BAUD)u \
           -DBOOTROM_VERSION='"$(BOOTROM_VERSION)"' \
           $(if $(BUILD_DATE),-DBUILD_DATE='"$(BUILD_DATE)"')
ASFLAGS := $(ARCH_FLAGS) -g
LDFLAGS := $(ARCH_FLAGS) -nostdlib -nostartfiles -static -T bootrom.ld \
           -Wl,--gc-sections -Wl,-Map,$(TARGET).map -Wl,--no-warn-rwx-segments
# libgcc: the multilib selected for rv32ima/ilp32 by the Ubuntu toolchain
LIBS    := -lgcc

SRCS_C  := main.c uart.c crc32.c memtest.c string.c image.c qspi.c
SRCS_S  := start.S
OBJS    := $(addprefix $(BUILD)/,$(SRCS_S:.S=.o) $(SRCS_C:.c=.o))

.PHONY: all size check-isa install clean

all: $(TARGET).elf $(TARGET).bin $(TARGET).lst $(BUILD)/bootrom.coe $(BUILD)/bootrom.mem

$(BUILD):
	mkdir -p $@

# Rebuild when version/date/options change
$(BUILD)/flags: FORCE | $(BUILD)
	@echo '$(CFLAGS)' | cmp -s - $@ || echo '$(CFLAGS)' > $@

$(BUILD)/%.o: %.c $(wildcard *.h) $(BUILD)/flags | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD)/%.o: %.S | $(BUILD)
	$(CC) $(ASFLAGS) -c $< -o $@

$(TARGET).elf: $(OBJS) bootrom.ld
	$(CC) $(LDFLAGS) $(OBJS) $(LIBS) -o $@

$(TARGET).bin: $(TARGET).elf
	$(OBJCOPY) -O binary $< $@

$(TARGET).lst: $(TARGET).elf
	$(OBJDUMP) -d -S -M no-aliases $< > $@

$(BUILD)/bootrom.coe $(BUILD)/bootrom.mem: $(TARGET).bin scripts/bin2mem.py
	python3 scripts/bin2mem.py $< --words $(BRAM_WORDS) \
		--coe $(BUILD)/bootrom.coe --mem $(BUILD)/bootrom.mem

size: $(TARGET).elf
	$(SIZE) -A -x $<
	@$(CROSS_COMPILE)nm $< | python3 scripts/romsize.py $(TARGET).bin $(BRAM_BYTES)

check-isa: $(TARGET).elf
	sh scripts/check_isa.sh $(OBJDUMP) $<

install: $(BUILD)/bootrom.coe $(BUILD)/bootrom.mem
	@for f in bootrom.coe bootrom.mem; do \
	  if cmp -s $(BUILD)/$$f $$f; then echo "install: $$f unchanged"; \
	  else cp $(BUILD)/$$f $$f && echo "install: $$f updated"; fi; \
	done

clean:
	rm -rf $(BUILD)

FORCE:
