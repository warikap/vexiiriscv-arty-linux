###################################################################
#
# Verilator simulation of the VexiiRiscv SoC netlist (VexiiArty) with
# C++ slave models on pBus (AXI4-Lite: boot ROM, simulation control)
# and mBus (AXI4: DDR), see tb/tb_main.cpp.
#
# Host packages: verilator (>= 5.0), g++, gcc-riscv64-unknown-elf
#
# Targets:
#   model          build build/model/VVexiiArty
#   progs          test programs tests/e11/*.S -> build/prog/*.bin
#   test-e11       all E1.1 tests below (negative ones are informative)
#   test-e11-boot      first fetch after reset is pBus 0x0
#   test-e11-mtime     CLINT mtime: 1 tick per cycle
#   test-e11-fencei    code written to DDR via D$ runs after fence; fence.i
#   test-e11-nofence   same without any fence (informative, rc 0)
#   test-e11-fenceonly same with fence only (informative, rc 0)
#   test-e11-evict     D$ written back by eviction, no fence.i (informative, rc 0)
#   clean          remove build/
#
# Parameters:
#   TRACE=1        FST waveform per test in build/logs/<test>.fst
#   BUS_LOG=n      print the first n bus transactions
#   SIM_ARGS=...   extra plusargs
#
###################################################################

SHELL      := /bin/bash
TOP_DIR    := $(abspath ../..)
IP_DIR     := $(TOP_DIR)/hw/ip/vexii
BUILD      := $(abspath build)

VERILATOR  ?= verilator
CROSS      ?= riscv64-unknown-elf-
TRACE      ?= 0
BUS_LOG    ?= 0
SIM_ARGS   ?=

NETLIST    := $(IP_DIR)/rtl/VexiiArty.v
RAMS       := $(IP_DIR)/src/vexii_rams.v
OBJ_DIR    := $(BUILD)/model
MODEL      := $(OBJ_DIR)/VVexiiArty
TB_SRC     := tb/tb_main.cpp

VFLAGS := --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
          --trace-fst --top-module VexiiArty -Wno-fatal -Wno-lint -Wno-style \
          -CFLAGS "-O2 -std=c++17" -Mdir $(OBJ_DIR) -o VVexiiArty

PROG_FLAGS := -march=rv32ima_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles -static \
              -T tests/rom.ld -Wl,--no-warn-rwx-segments

.PHONY: all model progs clean test-e11 FORCE

all: model

model: $(MODEL)

$(MODEL): $(TB_SRC) $(NETLIST) $(RAMS)
	@mkdir -p $(OBJ_DIR)
	$(VERILATOR) $(VFLAGS) $(RAMS) $(NETLIST) $(abspath $(TB_SRC)) > $(OBJ_DIR).build.log 2>&1 \
		|| { tail -40 $(OBJ_DIR).build.log; exit 1; }
	@echo "model: $@"

###################################################################
# Test programs
###################################################################

# name:source:defines
E11_PROGS := boot:boot: mtime:mtime: \
             fencei:selfmod:-DSYNC_FENCEI fenceonly:selfmod:-DSYNC_FENCE \
             nofence:selfmod:-DSYNC_NONE evict:selfmod:-DSYNC_EVICT

define PROG_RULE
$(BUILD)/prog/$(1).bin: tests/e11/$(2).S tests/common.inc tests/rom.ld
	@mkdir -p $(BUILD)/prog
	$(CROSS)gcc $(PROG_FLAGS) $(3) tests/e11/$(2).S -o $(BUILD)/prog/$(1).elf
	$(CROSS)objcopy -O binary $(BUILD)/prog/$(1).elf $$@
	$(CROSS)objdump -d -M no-aliases $(BUILD)/prog/$(1).elf > $(BUILD)/prog/$(1).lst
endef
$(foreach p,$(E11_PROGS),$(eval $(call PROG_RULE,$(word 1,$(subst :, ,$(p))),$(word 2,$(subst :, ,$(p))),$(word 3,$(subst :, ,$(p))))))

progs: $(foreach p,$(E11_PROGS),$(BUILD)/prog/$(word 1,$(subst :, ,$(p))).bin)

###################################################################
# Tests (rc 0 = PASS; logs in build/logs/<test>.log)
###################################################################

# run <test> <prog> <plusargs>
define RUN
	@mkdir -p $(BUILD)/logs
	@echo "=== $(1)"
	@set -o pipefail; $(MODEL) +rom=$(BUILD)/prog/$(2).bin +bus_log=$(BUS_LOG) \
		$(if $(filter 1,$(TRACE)),+trace=$(BUILD)/logs/$(1).fst) $(3) $(SIM_ARGS) \
		2>&1 | tee $(BUILD)/logs/$(1).log | grep -E 'RESULT|INFO run|FAIL|first|mtime|logged|exit'
endef

E11_TESTS := boot mtime fencei nofence fenceonly evict

test-e11: $(addprefix test-e11-,$(E11_TESTS))

test-e11-boot: $(MODEL) $(BUILD)/prog/boot.bin
	$(call RUN,e11-boot,boot,+check_first_fetch=0x0)

test-e11-mtime: $(MODEL) $(BUILD)/prog/mtime.bin
	$(call RUN,e11-mtime,mtime,+check_mtime_rate +check_first_fetch=0x0)

test-e11-fencei: $(MODEL) $(BUILD)/prog/fencei.bin
	$(call RUN,e11-fencei,fencei,+expect_log=0xa +expect_log=0xb +check_first_fetch=0x0)

test-e11-nofence: $(MODEL) $(BUILD)/prog/nofence.bin
	$(call RUN,e11-nofence,nofence,+expect_log=0xa +expect_log=0xb +info)

test-e11-fenceonly: $(MODEL) $(BUILD)/prog/fenceonly.bin
	$(call RUN,e11-fenceonly,fenceonly,+expect_log=0xa +expect_log=0xb +info)

test-e11-evict: $(MODEL) $(BUILD)/prog/evict.bin
	$(call RUN,e11-evict,evict,+expect_log=0xa +expect_log=0xb +info)

clean:
	rm -rf $(BUILD)

FORCE:
