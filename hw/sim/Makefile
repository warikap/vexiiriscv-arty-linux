###################################################################
#
# Verilator simulation of the VexiiRiscv SoC.
#
# Two models:
#   build/model_soc/Vvexii_axi   IP wrapper vexii_axi (hw/ip/vexii/src +
#                                rtl) with C++ slave models: boot ROM,
#                                UART16550 or UART-Lite (+irq), GPIO, AXI Quad SPI +
#                                flash on pBus; MIG-like DDR on mBus
#                                (tb/tb_soc.cpp)                  [E2.3]
#   build/model/VVexiiArty       netlist top VexiiArty with a minimal
#                                pBus/mBus model (tb/tb_main.cpp) [E1.1]
#
# Host packages: verilator (>= 5.0), g++, python3, gcc-riscv64-unknown-elf
#
# Targets:
#   model-soc      build the wrapper model
#   rom            boot ROM rebuilt from hw/bootrom into build/rom (only
#                  to compare with the tracked hw/bootrom/bootrom.mem;
#                  the tests run the tracked bootrom.mem)
#   hello          hw/bootrom/examples/hello built into build/hello
#   soc-progs      bare-metal test programs tests/{timer,plic}
#   test           TESTS below + test-e11 (rc 0 = PASS)
#   test-<name>    one test of TESTS (tests/run.sh <name>)
#   model          build the E1.1 netlist model
#   test-e11       E1.1 regression (netlist model)
#   clean          remove build/
#
# TESTS (tests/run.sh):
#   rom-banner       banner, misa, DDR test PASS, prompt, ROM = tracked .mem
#   rom-hello        uart_load.py --dry-run hello frame -> K, OK, jump, hello
#   rom-neg          bad header CRC / range / entry, bad payload CRC, then OK
#   qspi-boot        sw[0]=1: hello frame from the QSPI flash model (32-bit
#                    transfers, SCK ratio 4) -> JEDEC ID, rate, crc OK, jump [E6.2-VS]
#   qspi-perf        256 KB frame from the flash at pBus latency 2/8/16/32:
#                    cycles per 32-bit word (<= 135), KB/s, 10.2 MB estimate
#   qspi-fallback    (alias rom-qspi-fallback) no controller (1 DECERR, no
#                    store to 0x9300xxxx), erased flash, bad magic / hdr_crc /
#                    payload CRC, sw[0]=0 (QSPI untouched); each -> UART hello
#   qspi-range       frame ending exactly at 0x8FFFF000 accepted, +1 B ->
#                    range (UART and QSPI)
# Extra (not in TESTS):
#   test-qspi-full   FLASH_IMG (default build/flash/flash-img.bin, segmented
#                    ~6.3 MB) from the flash to the jump + OpenSBI banner (~6 min)
#   test-qspi-seg-end  non-last frame up to the flash end (~12 min)
# Segmented images (E6.2b-VS): qspi-seg, qspi-seg-neg, uart-seg (in TESTS)
#   axi-w-before-aw  ROM + hello with random jitter, mBus slave accepting W
#                    before AW (AWREADY after the first W beat / after WLAST),
#                    out-of-order read data, pBus AW after W
#   rom-load         ROM receive loop cost at pBus latency 2/8/16 (flow
#                    controlled) and a 256 KB frame at the line rate
#                    (divisor 10: 1600 cycles/char) + jitter
#   timer            CLINT mtimecmp future/past, MTIP, M-mode trap, wfi, STIP
#   plic             UART16550 RX/THRE level irq -> PLIC -> MEIP/SEIP, priority,
#                    threshold, enable, claim/complete
#   plic-lite        E2.3 part 1: UART-Lite pulse irq, lost pulse reproduction
#   plic-edge        E7.1b-V: rising edge gateway of PLIC source 3 (irq_edge[3]
#                    one-cycle pulses): free / claim..complete / two pulses /
#                    enable 0 / priority 0 / level / sweep; probe model with
#                    the gateway monitor (no pulse lost)
#   mtopi            Smaia mtopi CSR: IID/priority, delegation, handler loop
#
# E4-VS (OpenSBI 1.4 + S-mode test payload, not part of TESTS):
#   opensbi-sim    simulation variant of sw/opensbi built in a private copy
#                  (build/opensbi/src, sw/opensbi is only read):
#                  FW_PAYLOAD_OFFSET=0x100000 PAYLOAD_TIMER_US=200
#   model-soc-probe  wrapper model + core probe (tb/probe.vlt, -DVEXII_PROBE)
#   test-opensbi   fw_payload.bin preloaded into the DDR model, stub ROM
#                  (tests/opensbi/stub.S) jumps to 0x80000000; checks the
#                  OpenSBI banner, PAYLOAD RESULT: PASS, timer windows,
#                  Smaia/MTOPI path (tests/run.sh opensbi). Extra variants:
#                  OSBI_VARIANTS="base jitter ooo jitter-ooo" (default: all)
#
# Parameters:
#   TESTS="..."    subset of the tests
#   JITTER=1       random AXI ready/valid delays in all tests
#   TRACE=1        FST waveform per run in build/logs/<run>.fst
#   UART_KIND=16550|lite  UART model (default 16550; lite = AXI UART-Lite for
#                  the part 1 ROM src-7e6a0cfd, ROM_IMG=build/rom-7e6a0cfd/bootrom.mem)
#   UART_CYCLES=n  fixed cycles per UART byte (default 16550: none, the model
#                  takes the character time 16 x divisor x 10 from the divisor
#                  the software programs; ROM divisor 10 = 1600 cycles =
#                  507812 bd at 81.25 MHz; lite: 1760 = 460800 bd)
#   UART_DIV=n     16550 divisor expected from the ROM / OpenSBI (default 10)
#   ROM_IMG=<file> ROM image for the rom-* tests (default: tracked bootrom.mem)
#   BUS_LOG=n, SIM_ARGS=...  (E1.1 model)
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

###################################################################
# E2.3: SoC model on the IP wrapper vexii_axi
###################################################################

ROM_SRC     := $(TOP_DIR)/hw/bootrom
WRAPPER     := $(IP_DIR)/src/vexii_axi.v
SOC_DIR     := $(BUILD)/model_soc
SOC_MODEL   := $(SOC_DIR)/Vvexii_axi
SOC_TB      := tb/tb_soc.cpp tb/qspi_model.h
JITTER      ?= 0
UART_CYCLES ?=
UART_KIND   ?= 16550
UART_DIV    ?= 10
ROM_IMG     ?= $(ROM_SRC)/bootrom.mem
TESTS       ?= rom-banner rom-hello rom-neg rom-load axi-w-before-aw timer plic plic-lite plic-edge mtopi \
               qspi-boot qspi-perf qspi-fallback qspi-range qspi-seg qspi-seg-neg uart-seg
# every test name tests/run.sh knows (test-<name> targets)
TEST_NAMES  := $(sort $(TESTS) rom-banner rom-hello rom-neg rom-qspi-fallback rom-load axi-w-before-aw timer plic \
               plic-lite plic-edge mtopi qspi-boot qspi-perf qspi-fallback qspi-range qspi-full \
               qspi-seg qspi-seg-neg qspi-seg-end uart-seg)
FLASH_IMG   ?= $(TOP_DIR)/build/flash/flash-img.bin
FULL_MAX_CYCLES ?= 600000000

SOC_VFLAGS := --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
              --trace-fst --top-module vexii_axi -Wno-fatal -Wno-lint -Wno-style \
              -CFLAGS "-O2 -std=c++17" -Mdir $(SOC_DIR) -o Vvexii_axi

.PHONY: opensbi-stub model-soc model-soc-probe rom hello soc-progs test opensbi-sim test-opensbi

model-soc: $(SOC_MODEL)

$(SOC_MODEL): $(SOC_TB) $(NETLIST) $(RAMS) $(WRAPPER)
	@mkdir -p $(SOC_DIR)
	$(VERILATOR) $(SOC_VFLAGS) $(RAMS) $(NETLIST) $(WRAPPER) $(abspath tb/tb_soc.cpp) > $(SOC_DIR).build.log 2>&1 \
		|| { tail -40 $(SOC_DIR).build.log; exit 1; }
	@echo "model: $@"

# E4-VS: same model plus read access to a few core signals (trap / MTOPI probe)
PROBE_DIR   := $(BUILD)/model_soc_probe
PROBE_MODEL := $(PROBE_DIR)/Vvexii_axi

model-soc-probe: $(PROBE_MODEL)

$(PROBE_MODEL): $(SOC_TB) tb/probe.vlt $(NETLIST) $(RAMS) $(WRAPPER)
	@mkdir -p $(PROBE_DIR)
	$(VERILATOR) $(subst $(SOC_DIR),$(PROBE_DIR),$(SOC_VFLAGS)) -CFLAGS -DVEXII_PROBE $(abspath tb/probe.vlt) \
		$(RAMS) $(NETLIST) $(WRAPPER) $(abspath tb/tb_soc.cpp) > $(PROBE_DIR).build.log 2>&1 \
		|| { tail -40 $(PROBE_DIR).build.log; exit 1; }
	@echo "model: $@"

# E4-VS: OpenSBI simulation variant, built from a private copy of sw/opensbi
# (the copy's 'patch' step resets its own upstream clone; sw/opensbi/build and
# sw/opensbi/upstream are never written)
OSBI_SW       := $(TOP_DIR)/sw/opensbi
OSBI_COPY     := $(BUILD)/opensbi/src
OSBI_SIM_OUT  := $(BUILD)/opensbi/out
OSBI_SIM_ARGS := FW_PAYLOAD_OFFSET=0x100000 PAYLOAD_TIMER_US=200 \
                 DTS=$(TOP_DIR)/sw/dts/arty-vexii.dts BUILD=$(OSBI_SIM_OUT)

opensbi-sim: FORCE
	@mkdir -p $(OSBI_COPY)
	rsync -a --delete --exclude=/build $(OSBI_SW)/ $(OSBI_COPY)/
	$(MAKE) -C $(OSBI_COPY) $(OSBI_SIM_ARGS) opensbi check-isa map > $(BUILD)/opensbi/build.log 2>&1 \
		|| { tail -40 $(BUILD)/opensbi/build.log; exit 1; }
	@sed -n '/== fw_payload.elf symbols/,$$p' $(BUILD)/opensbi/build.log

opensbi-stub: $(BUILD)/prog/opensbi_stub.bin

$(BUILD)/prog/opensbi_stub.bin: tests/opensbi/stub.S tests/soc.ld
	@mkdir -p $(BUILD)/prog
	$(CROSS)gcc $(SOC_PFLAGS) $< -o $(BUILD)/prog/opensbi_stub.elf
	$(CROSS)objcopy -O binary $(BUILD)/prog/opensbi_stub.elf $@
	$(CROSS)objdump -d -M no-aliases $(BUILD)/prog/opensbi_stub.elf > $(BUILD)/prog/opensbi_stub.lst

OSBI_VARIANTS ?= base jitter ooo jitter-ooo

test-opensbi: FORCE
	BUILD="$(BUILD)" MAKE="$(MAKE)" OSBI_VARIANTS="$(OSBI_VARIANTS)" TRACE=$(TRACE) UART_CYCLES=$(UART_CYCLES) \
	UART_DIV=$(UART_DIV) tests/run.sh opensbi

# Boot ROM rebuilt from the sources into build/rom (hw/bootrom is not touched)
rom: FORCE
	$(MAKE) -s -C $(ROM_SRC) BUILD=$(BUILD)/rom \
		$(BUILD)/rom/bootrom.bin $(BUILD)/rom/bootrom.mem

hello: FORCE
	$(MAKE) -s -C $(ROM_SRC)/examples/hello BUILD=$(BUILD)/hello $(BUILD)/hello/hello.elf $(BUILD)/hello/hello.bin

SOC_PROGS  := timer plic plic_lite plic_edge mtopi
SOC_PFLAGS := -march=rv32ima_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles -static \
              -T tests/soc.ld -Wl,--no-warn-rwx-segments

define SOC_PROG_RULE
$(BUILD)/prog/$(1).bin: tests/$(1)/$(1).S tests/soc.inc tests/soc.ld
	@mkdir -p $(BUILD)/prog
	$(CROSS)gcc $(SOC_PFLAGS) tests/$(1)/$(1).S -o $(BUILD)/prog/$(1).elf
	$(CROSS)objcopy -O binary $(BUILD)/prog/$(1).elf $$@
	$(CROSS)objdump -d -M no-aliases $(BUILD)/prog/$(1).elf > $(BUILD)/prog/$(1).lst
endef
$(foreach p,$(SOC_PROGS),$(eval $(call SOC_PROG_RULE,$(p))))

soc-progs: $(foreach p,$(SOC_PROGS),$(BUILD)/prog/$(p).bin)

test: $(addprefix test-,$(TESTS)) test-e11

$(addprefix test-,$(TEST_NAMES)): test-%: FORCE
	BUILD="$(BUILD)" MAKE="$(MAKE)" JITTER=$(JITTER) TRACE=$(TRACE) UART_CYCLES=$(UART_CYCLES) UART_KIND=$(UART_KIND) \
	UART_DIV=$(UART_DIV) ROM_IMG="$(ROM_IMG)" FLASH_IMG="$(FLASH_IMG)" FULL_MAX_CYCLES=$(FULL_MAX_CYCLES) tests/run.sh $*

###################################################################
# E9.2: LiteEth IP (hw/ip/liteeth, read only) on its own
###################################################################
#   model-liteeth  Verilator model of liteeth_axi (wrapper + generated
#                  netlist, primitive models tb/liteeth_prims.v)
#   test-liteeth   tb/tb_liteeth.cpp for every run of LE_RUNS
#                  (seed:jitter:rx_ppm): reset/phy_rst_n, CSR, bus timeout,
#                  MDIO, crg_reset, TX->RX loopback on an MII model,
#                  RX direct, level irq, RX overflow; rc 0 = PASS,
#                  logs in build/logs/liteeth-<seed>.log
#   LE_WAIVE=a,b   known defects reported as KNOWN instead of FAIL
#                  (ifg, crc, preamble, crgfifo; hw/ip/liteeth/doc/E9.1.md, section 12)

LITEETH_DIR := $(TOP_DIR)/hw/ip/liteeth
LE_DIR      := $(BUILD)/model_liteeth
LE_MODEL    := $(LE_DIR)/Vliteeth_axi
LE_SRCS     := tb/liteeth_prims.v $(LITEETH_DIR)/rtl/liteeth_core.v $(LITEETH_DIR)/src/liteeth_axi.v
LE_RUNS     ?= 1:0:0 2:1:0 3:1:100 4:1:-100 5:0:-50 6:1:0
LE_VFLAGS   := --cc --exe --build -j 0 -O2 --x-assign unique --x-initial unique \
               --trace-fst --top-module liteeth_axi -Wno-fatal -Wno-lint -Wno-style \
               -CFLAGS "-O2 -std=c++17" -Mdir $(LE_DIR) -o Vliteeth_axi

.PHONY: model-liteeth test-liteeth

model-liteeth: $(LE_MODEL)

$(LE_MODEL): tb/tb_liteeth.cpp $(LE_SRCS)
	@mkdir -p $(LE_DIR)
	$(VERILATOR) $(LE_VFLAGS) $(abspath $(LE_SRCS)) $(abspath tb/tb_liteeth.cpp) > $(LE_DIR).build.log 2>&1 \
		|| { tail -40 $(LE_DIR).build.log; exit 1; }
	@echo "model: $@"

test-liteeth: $(LE_MODEL)
	@mkdir -p $(BUILD)/logs
	@rc=0; for r in $(LE_RUNS); do \
		IFS=: read seed jit ppm <<< "$$r"; \
		log=$(BUILD)/logs/liteeth-$$seed.log; \
		$(LE_MODEL) +seed=$$seed +jitter=$$jit +rx_ppm=$$ppm $(if $(LE_WAIVE),+waive=$(LE_WAIVE)) \
			$(if $(filter 1,$(TRACE)),+trace=$(BUILD)/logs/liteeth-$$seed.fst) > $$log 2>&1; \
		st=$$?; res=$$(grep -h '^RESULT' $$log); \
		echo "liteeth seed=$$seed jitter=$$jit rx_ppm=$$ppm: $${res:-no RESULT} (rc $$st)"; \
		grep -h '^FAIL' $$log | head -5; \
		[ $$st -eq 0 ] && [ "$$res" = "RESULT: PASS" ] || rc=1; \
	done; \
	[ $$rc -eq 0 ] && echo "test-liteeth: PASS" || { echo "test-liteeth: FAIL"; exit 1; }

clean:
	rm -rf $(BUILD)

FORCE:

###################################################################
# E10.3: soft reset logic of the top level arty_vexii.v (read only)
###################################################################
#   test-srst-rtl  hw/ArtyVexii/src/rtl/arty_vexii.v unmodified, block design
#                  and primitives stubbed (tb/srst/): one srst_active pulse of
#                  32768 clk_25 cycles, soc_rstn / UART TX gate / LED mapping,
#                  no second pulse (bit 3 kept, dropped or toggled during the
#                  pulse), none after power-up, ck_rst alone; rc 0 = PASS
#   test-reboot    OpenSBI PAYLOAD_SRST=reboot from the QSPI flash model:
#                  syscon-reboot read + write 0x94000008 <- 0x8 -> SoC reset
#                  model (tb_soc.cpp) -> boot ROM banner again; negative run
#                  PAYLOAD_SRST=shutdown (no write, no reset)  (tests/run.sh reboot)

TOP_RTL     := $(TOP_DIR)/hw/ArtyVexii/src/rtl/arty_vexii.v
SRST_DIR    := $(BUILD)/model_srst
SRST_MODEL  := $(SRST_DIR)/Vtb_srst_top
SRST_SRCS   := tb/srst/tb_srst_top.v tb/srst/srst_stubs.v

.PHONY: model-srst test-srst-rtl test-reboot

# OpenSBI simulation variant (as opensbi-sim) with PAYLOAD_SRST=<v>, built from
# the private copy into build/opensbi-srst-<v> (sw/opensbi is only read)
opensbi-srst-%: FORCE
	@mkdir -p $(OSBI_COPY) $(BUILD)/opensbi-srst-$*
	rsync -a --delete --exclude=/build $(OSBI_SW)/ $(OSBI_COPY)/
	$(MAKE) -C $(OSBI_COPY) $(filter-out BUILD=%,$(OSBI_SIM_ARGS)) BUILD=$(BUILD)/opensbi-srst-$* PAYLOAD_SRST=$* \
		opensbi check-isa map > $(BUILD)/opensbi-srst-$*.build.log 2>&1 \
		|| { tail -40 $(BUILD)/opensbi-srst-$*.build.log; exit 1; }

test-reboot: FORCE
	BUILD="$(BUILD)" MAKE="$(MAKE)" JITTER=$(JITTER) TRACE=$(TRACE) UART_CYCLES=$(UART_CYCLES) UART_KIND=16550 \
	UART_DIV=$(UART_DIV) ROM_IMG="$(ROM_IMG)" tests/run.sh reboot

model-srst: $(SRST_MODEL)

$(SRST_MODEL): tb/srst/tb_srst.cpp $(SRST_SRCS) $(TOP_RTL)
	@mkdir -p $(SRST_DIR)
	$(VERILATOR) --cc --exe --build -j 0 -O2 --trace-fst --top-module tb_srst_top -Wno-fatal -Wno-lint -Wno-style \
		-CFLAGS "-O2 -std=c++17" -Mdir $(SRST_DIR) -o Vtb_srst_top \
		$(abspath $(SRST_SRCS)) $(TOP_RTL) $(abspath tb/srst/tb_srst.cpp) > $(SRST_DIR).build.log 2>&1 \
		|| { tail -40 $(SRST_DIR).build.log; exit 1; }
	@echo "model: $@"

test-srst-rtl: $(SRST_MODEL)
	@mkdir -p $(BUILD)/logs
	@set -o pipefail; $(SRST_MODEL) $(if $(filter 1,$(TRACE)),+trace=$(BUILD)/logs/srst-rtl.fst) 2>&1 | tee $(BUILD)/logs/srst-rtl.log
