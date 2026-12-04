# Hello example for DDR @ 0x80000000 (VexiiRiscv Arty), loaded with
# tools/uart_load.py
#
#   make            build/hello.{elf,bin,lst} and hello.bin
#   make check-isa
#   make clean

CROSS_COMPILE ?= riscv64-unknown-elf-
CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump

ROM     := ../..
BUILD   := build
CPU_HZ  ?= 81250000
UART_BAUD ?= 1000000

ARCH_FLAGS := -march=rv32ima_zicsr_zifencei -mabi=ilp32
CFLAGS  := $(ARCH_FLAGS) -Os -g -ffreestanding -nostdlib -fno-builtin \
           -ffunction-sections -fdata-sections -Wall -Wextra -Werror \
           -std=gnu11 -I$(ROM) -DCPU_HZ=$(CPU_HZ)u -DUART_BAUD=$(UART_BAUD)u
ASFLAGS := $(ARCH_FLAGS) -g
LDFLAGS := $(ARCH_FLAGS) -nostdlib -nostartfiles -static -T hello.ld \
           -Wl,--gc-sections -Wl,--no-warn-rwx-segments

OBJS := $(BUILD)/start.o $(BUILD)/main.o $(BUILD)/uart.o $(BUILD)/string.o

.PHONY: all check-isa clean

all: hello.bin $(BUILD)/hello.lst

$(BUILD):
	mkdir -p $@

$(BUILD)/%.o: %.c | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD)/%.o: $(ROM)/%.c | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD)/%.o: %.S | $(BUILD)
	$(CC) $(ASFLAGS) -c $< -o $@

$(BUILD)/hello.elf: $(OBJS) hello.ld
	$(CC) $(LDFLAGS) $(OBJS) -lgcc -o $@

$(BUILD)/hello.bin: $(BUILD)/hello.elf
	$(OBJCOPY) -O binary $< $@

hello.bin: $(BUILD)/hello.bin
	cp $< $@

$(BUILD)/hello.lst: $(BUILD)/hello.elf
	$(OBJDUMP) -d -S -M no-aliases $< > $@

check-isa: $(BUILD)/hello.elf
	sh $(ROM)/scripts/check_isa.sh $(OBJDUMP) $<

clean:
	rm -rf $(BUILD) hello.bin
