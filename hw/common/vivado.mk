###################################################################
# 
# Xilinx Vivado FPGA Makefile
# 
# Based on verilog-ethernet project by Alex Forencich
# https://github.com/alexforencich/verilog-ethernet
# 
# Copyright (c) 2021-2024 Marcin Zaremba
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
# THE SOFTWARE.
#
###################################################################
#
# Parameters:
# FPGA_TOP - Top module name
# FPGA_PART - FPGA device (e.g. xcvu095-ffva2104-2-e)
# SYN_FILES - space-separated list of source files (optionally with @TYPE, e.g. file.vhd@VHDL_2008 -> file_type {VHDL 2008})
# XDC_FILES - space-separated list of timing constraint files
#             (optionally with @synth or @impl, e.g. timing.xdc@impl -> USED_IN_SYNTHESIS false)
# XCI_FILES - space-separated list of IP XCI files
# TCL_FILES - space-separated list of tcl script files with IP and block diagram definitions
#
# Optional (IP repositories and block designs):
# IP_REPO_PATHS - space-separated list of user IP repository directories, set as ip_repo_paths
#                 (absolute, resolved by make) before the TCL_FILES are sourced
# BD_NAME - block design name for 'make bd-export' (e.g. system)
# BD_TCL - block design script written by 'make bd-export' (e.g. src/bd/system.tcl);
#          after the TCL_FILES every block design of the project gets an HDL wrapper (make_wrapper)
#
# Optional (Zynq-7000 FSBL, targets xsa / fsbl / export):
# XSCT - xsct executable from Vitis (default: xsct from PATH)
# FSBL_PROC - processor instance for the FSBL (default: ps7_cortexa9_0)
# FSBL_DEBUG - 1: build the FSBL with FSBL_DEBUG_INFO (boot log on UART)
# EXPORT_DIR - directory for 'make export' (fsbl.elf + fpga.bin)
#
# Optional (JTAG programming and SPI configuration flash, targets program / mcs / flash):
# HW_SERVER - hw_server URL for connect_hw_server (default: localhost:3121)
# HW_TARGET - pattern of the JTAG target (cable) to open, e.g. *<serial>A
#             (default: empty, every target on HW_SERVER is opened in turn and the first one
#             with a HW_DEVICE device is used; targets that fail to open are skipped)
# HW_DEVICE - pattern of the JTAG device to program (default: xc7a35t*, first match is used)
# FLASH_PART - configuration memory part for create_hw_cfgmem
#              (default: s25fl128sxxxxxx0-spi-x1_x2_x4; newer Arty A7 boards: mt25ql128-spi-x1_x2_x4)
# FLASH_SIZE - flash size in MB for write_cfgmem (default: 16)
# FLASH_IFACE - write_cfgmem interface (default: SPIx4)
# FLASH_IMG - optional binary file stored in the flash as data (e.g. boot image), empty: bitstream only
# FLASH_IMG_OFFSET - flash byte offset of FLASH_IMG (default: 0x00400000, past the bitstream)
#
# Example:
#
# FPGA_TOP = fpga
# FPGA_PART = xcvu095-ffva2104-2-e
# SYN_FILES = rtl/fpga.v
# XDC_FILES = fpga.xdc
# XCI_FILES = ip/pcspma.xci
# include ../common/vivado.mk
#
###################################################################

# recipes below rely on bash-only IFS/here-string parsing (SYN_FILES @TYPE annotation)
SHELL := /bin/bash

# phony targets
.PHONY: all fpga vivado project syn route xsa fsbl export program mcs flash bd-export tmpclean clean distclean

PROJ_DIR ?= $(FPGA_TOP)

# build products
XPR_FILE = $(PROJ_DIR)/$(FPGA_TOP).xpr
SYN_DCP = $(PROJ_DIR)/$(FPGA_TOP).runs/synth_1/$(FPGA_TOP).dcp
ROUTE_DCP = $(PROJ_DIR)/$(FPGA_TOP).runs/impl_1/$(FPGA_TOP)_routed.dcp
BIT_FILE = $(PROJ_DIR)/$(FPGA_TOP).bit
BIN_FILE = $(PROJ_DIR)/$(FPGA_TOP).bin
XSA_FILE = $(PROJ_DIR)/$(FPGA_TOP).xsa
FSBL_ELF = $(PROJ_DIR)/fsbl.elf
MCS_FILE = $(PROJ_DIR)/$(FPGA_TOP).mcs
PRM_FILE = $(PROJ_DIR)/$(FPGA_TOP).prm

# FSBL settings
XSCT ?= xsct
FSBL_PROC ?= ps7_cortexa9_0
FSBL_DEBUG ?= 0
EXPORT_DIR ?=

# JTAG / configuration flash settings
HW_SERVER ?= localhost:3121
HW_TARGET ?=
HW_DEVICE ?= xc7a35t*
FLASH_PART ?= s25fl128sxxxxxx0-spi-x1_x2_x4
FLASH_SIZE ?= 16
FLASH_IFACE ?= SPIx4
FLASH_IMG ?=
FLASH_IMG_OFFSET ?= 0x00400000
# write_cfgmem runs inside PROJ_DIR, so the data image path must be absolute
FLASH_IMG_ABS = $(if $(strip $(FLASH_IMG)),$(abspath $(FLASH_IMG)))

# IP repositories / block design export
IP_REPO_PATHS ?=
IP_REPO_PATHS_ABS = $(foreach p,$(IP_REPO_PATHS),$(abspath $(p)))
BD_NAME ?=
BD_TCL ?=

# prevent make from deleting intermediate files and reports
# (list files explicitly: a bare '.SECONDARY:' marks every target as intermediate,
#  which hides all targets from bash tab completion)
.PRECIOUS: %.xpr %.bit %.mcs %.prm
.SECONDARY: $(XPR_FILE) $(SYN_DCP) $(ROUTE_DCP)

SYN_FILES_REL = $(patsubst %, ../%, $(SYN_FILES))
SYN_FILES_PATH = $(foreach f,$(SYN_FILES),$(firstword $(subst @, ,$(f))))
XCI_FILES_REL = $(patsubst %, ../%, $(XCI_FILES))
TCL_FILES_REL = $(patsubst %, ../%, $(TCL_FILES))
XDC_FILES_REL = $(patsubst %, ../%, $(XDC_FILES))
XDC_FILES_PATH = $(foreach f,$(XDC_FILES),$(firstword $(subst @, ,$(f))))

# Tcl appended to $(1) that opens the JTAG target: every target matching HW_TARGET
# (all targets when empty) is opened inside catch, the first one with a HW_DEVICE
# device stays open (current target), the others are closed again
# (a failed open_hw_target, e.g. a cable without devices, still leaves the target
#  marked as open, so it is closed as well - otherwise the next open fails)
HW_TARGET_PAT = $(if $(strip $(HW_TARGET)),$(strip $(HW_TARGET)),*)
define HW_OPEN_TARGET_TCL
echo 'set hw_sel ""' >> $(1)
echo 'foreach t [get_hw_targets -quiet {$(HW_TARGET_PAT)}] {' >> $(1)
echo '  if {[catch {open_hw_target $$t} err]} {' >> $(1)
echo '    puts "INFO: skipping JTAG target $$t: $$err"' >> $(1)
echo '    catch {close_hw_target $$t}' >> $(1)
echo '    continue' >> $(1)
echo '  }' >> $(1)
echo '  if {[llength [get_hw_devices -quiet {$(HW_DEVICE)}]] > 0} { set hw_sel $$t; break }' >> $(1)
echo '  puts "INFO: no $(HW_DEVICE) device on JTAG target $$t"' >> $(1)
echo '  close_hw_target $$t' >> $(1)
echo '}' >> $(1)
echo 'if {$$hw_sel eq ""} { puts "ERROR: no JTAG target $(HW_TARGET_PAT) with a $(HW_DEVICE) device on $(HW_SERVER)"; exit 1 }' >> $(1)
echo 'puts "INFO: using JTAG target $$hw_sel"' >> $(1)
endef

# number of threads
JOBS ?= $$(( $(shell nproc) - 2 ))

###################################################################
# Main Targets
#
# all: build everything
# project: create the Vivado project only (no GUI)
# syn: run synthesis
# route: run implementation (place & route)
# fpga: generate bitstream
# xsa: export the hardware platform (XSA, without bitstream)
# fsbl: build the Zynq-7000 FSBL from the XSA (needs Vitis xsct)
# export: copy fsbl.elf and the bitstream as fpga.bin to EXPORT_DIR
# program: load the existing bitstream into the FPGA over JTAG (volatile, does not build it)
# mcs: write the SPI flash image (.mcs/.prm) from the existing bitstream at 0x0 + optional
#      FLASH_IMG (does not build the bitstream)
# flash: write a fresh .mcs into the configuration flash over JTAG and reboot the FPGA
#        from it (does not build the bitstream)
# vivado: open the project in the Vivado GUI
# bd-export: write the block design BD_NAME of the project to BD_TCL
#            (write_bd_tcl -no_ip_version -keep_paths_as_is, MIG PRJ contents included)
# clean: remove output files and project files
###################################################################

all: fpga

project: $(XPR_FILE)

syn: $(SYN_DCP)

route: $(ROUTE_DCP)

fpga: $(BIT_FILE)

xsa: $(XSA_FILE)

fsbl: $(FSBL_ELF)

export: $(FSBL_ELF) $(BIT_FILE)
	@if [ -z "$(EXPORT_DIR)" ]; then echo "EXPORT_DIR is not set"; exit 1; fi
	mkdir -p $(EXPORT_DIR)
	cp $(FSBL_ELF) $(EXPORT_DIR)/fsbl.elf
	cp $(BIN_FILE) $(EXPORT_DIR)/fpga.bin
	@echo "Exported to $(EXPORT_DIR): fsbl.elf fpga.bin"

# the project is (re)created only if missing or if Makefile / IP scripts changed;
# RTL/XDC edits never recreate it
vivado: | $(XPR_FILE)
	cd $(PROJ_DIR) && vivado -nojournal -nolog $(FPGA_TOP).xpr

# block design export: the project's BD as a Tcl script for the repository
# - validate_bd_design + save_bd_design first, so the export does not depend on the
#   validation state of the project; any CRITICAL WARNING or ERROR fails the target
# - -no_ip_version: a newer Vivado reports CRITICAL WARNING BD::TCL 2040 instead of failing;
#   -keep_paths_as_is: relative paths such as a Coe_File relative to the IP directory stay
#   relative (otherwise write_bd_tcl makes them absolute)
# - written to a temporary file first; a script containing /home, /tmp or an absolute path
#   of this working tree (not portable) is rejected; BD_TCL is replaced only when the
#   content changed, so an unchanged export keeps its mtime and does not force a rebuild
# - no prerequisite on the project: an existing project must never be recreated here,
#   since that would discard the block design edits that are being exported
BD_EXPORT_TMP = $(PROJ_DIR)/bd_export_out.tcl
BD_PATH_ROOTS = $(abspath $(CURDIR)/..) $(shell git rev-parse --show-toplevel 2>/dev/null)

bd-export:
	@if [ -z "$(BD_NAME)" ] || [ -z "$(BD_TCL)" ]; then echo "BD_NAME and BD_TCL must be set"; exit 1; fi
	@if [ ! -f $(XPR_FILE) ]; then echo "ERROR: $(XPR_FILE) not found, run 'make project' first"; exit 1; fi
	rm -f $(BD_EXPORT_TMP)
	echo "open_project $(FPGA_TOP).xpr" > $(PROJ_DIR)/bd_export.tcl
	echo "open_bd_design [get_files $(BD_NAME).bd]" >> $(PROJ_DIR)/bd_export.tcl
	echo 'if {[catch {validate_bd_design} err]} { puts "ERROR: validate_bd_design: $$err"; exit 1 }' >> $(PROJ_DIR)/bd_export.tcl
	echo "save_bd_design" >> $(PROJ_DIR)/bd_export.tcl
	echo "write_bd_tcl -no_ip_version -keep_paths_as_is -force {$(abspath $(BD_EXPORT_TMP))}" >> $(PROJ_DIR)/bd_export.tcl
	# (severity name built at run time: the literal text would show up in the make log
	#  and confuse log scanners looking for real critical warnings)
	echo 'set ncw [get_msg_config -count -severity [string toupper {critical warning}]]' >> $(PROJ_DIR)/bd_export.tcl
	echo 'set nerr [get_msg_config -count -severity ERROR]' >> $(PROJ_DIR)/bd_export.tcl
	echo 'if {$$ncw > 0 || $$nerr > 0} { puts "ERROR: bd-export: $$ncw critical warning(s), $$nerr error(s)"; exit 1 }' >> $(PROJ_DIR)/bd_export.tcl
	echo "exit" >> $(PROJ_DIR)/bd_export.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source bd_export.tcl
	@test -s $(BD_EXPORT_TMP) || { echo "ERROR: $(BD_EXPORT_TMP) not written"; exit 1; }
	@for r in $(BD_PATH_ROOTS); do \
		if grep -nF "$$r" $(BD_EXPORT_TMP); then \
			echo "ERROR: exported block design contains absolute paths of this working tree ($$r)"; exit 1; fi; \
	done
	@if grep -nE '/home/|/tmp/' $(BD_EXPORT_TMP); then \
		echo "ERROR: exported block design contains /home or /tmp paths"; exit 1; fi
	@if cmp -s $(BD_EXPORT_TMP) $(BD_TCL); then \
		echo "bd-export: $(BD_TCL) unchanged"; rm -f $(BD_EXPORT_TMP); \
	else \
		mv $(BD_EXPORT_TMP) $(BD_TCL); echo "bd-export: $(BD_TCL) updated"; \
	fi

tmpclean:
	cd $(PROJ_DIR) && rm -rf *.log *.jou *.cache *.gen *.hbs *.hw *.ip_user_files *.runs *.xpr *.html *.xml *.sim *.srcs *.str .Xil
	cd $(PROJ_DIR) && rm -rf create_project.tcl run_synth.tcl run_impl.tcl generate_bit.tcl
	cd $(PROJ_DIR) && rm -rf generate_xsa.tcl generate_fsbl.tcl fsbl
	cd $(PROJ_DIR) && rm -rf generate_mcs.tcl program_flash.tcl

clean: tmpclean
	cd $(PROJ_DIR) && rm -rf *.bit *.bin *.ltx *.xsa *.mcs *.prm fsbl.elf program.tcl

distclean:
	rm -rf $(PROJ_DIR)
	rm -rf rev

###################################################################
# Target implementations
###################################################################

# Vivado project file
# depends only on what defines the project structure; RTL/XDC are added by reference,
# so their content changes are handled by the synthesis rule below
# (explicit targets: a pattern like '%.runs/synth_1/%.dcp' does not work in GNU make,
#  only the first '%' is a wildcard, the second one is a literal character)
$(XPR_FILE): Makefile $(XCI_FILES) $(TCL_FILES)
	mkdir -p $(PROJ_DIR)
	echo "create_project -force -part $(FPGA_PART) $(FPGA_TOP)" > $(PROJ_DIR)/create_project.tcl
	for x in $(SYN_FILES_REL); do \
		IFS='@' read -r f t <<< "$$x"; \
		echo "add_files -fileset sources_1 $$f" >> $(PROJ_DIR)/create_project.tcl; \
		if [ -n "$$t" ]; then \
			echo "set_property file_type {$${t//_/ }} [get_files $$f]" >> $(PROJ_DIR)/create_project.tcl; \
		fi; \
	done
	for x in $(XDC_FILES_REL); do \
		IFS='@' read -r f u <<< "$$x"; \
		echo "add_files -fileset constrs_1 $$f" >> $(PROJ_DIR)/create_project.tcl; \
		case "$$u" in \
			"") ;; \
			impl) echo "set_property USED_IN_SYNTHESIS false [get_files $$f]" >> $(PROJ_DIR)/create_project.tcl ;; \
			synth) echo "set_property USED_IN_IMPLEMENTATION false [get_files $$f]" >> $(PROJ_DIR)/create_project.tcl ;; \
			*) echo "unknown XDC annotation @$$u in $$x (use @synth or @impl)"; exit 1 ;; \
		esac; \
	done
	for x in $(XCI_FILES_REL); do echo "import_ip $$x" >> $(PROJ_DIR)/create_project.tcl; done
	if [ -n "$(IP_REPO_PATHS_ABS)" ]; then \
		echo "set_property ip_repo_paths [list $(IP_REPO_PATHS_ABS)] [current_project]" >> $(PROJ_DIR)/create_project.tcl; \
		echo "update_ip_catalog -rebuild" >> $(PROJ_DIR)/create_project.tcl; \
	fi
	for x in $(TCL_FILES_REL); do echo "source $$x" >> $(PROJ_DIR)/create_project.tcl; done
	# HDL wrapper for every block design (scripts from write_bd_tcl do not create one)
	echo 'foreach bd [get_files -quiet -of_objects [get_filesets sources_1] *.bd] {' >> $(PROJ_DIR)/create_project.tcl
	echo '  set w [make_wrapper -force -files $$bd -top]' >> $(PROJ_DIR)/create_project.tcl
	echo '  if {[get_files -quiet $$w] eq ""} { add_files -norecurse $$w }' >> $(PROJ_DIR)/create_project.tcl
	echo '}' >> $(PROJ_DIR)/create_project.tcl
	echo "update_compile_order -fileset sources_1" >> $(PROJ_DIR)/create_project.tcl
	echo "set_property top $(FPGA_TOP) [current_fileset]" >> $(PROJ_DIR)/create_project.tcl
	echo "set_property STEPS.WRITE_BITSTREAM.ARGS.BIN_FILE true [get_runs impl_1]" >> $(PROJ_DIR)/create_project.tcl
	echo "exit" >> $(PROJ_DIR)/create_project.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source create_project.tcl

# synthesis run
# the .xpr is order-only: Vivado rewrites it during every run, which must not force re-synthesis;
# a recreated project is still caught through Makefile / IP scripts
$(SYN_DCP): $(SYN_FILES_PATH) $(XDC_FILES_PATH) Makefile $(XCI_FILES) $(TCL_FILES) | $(XPR_FILE)
	echo "open_project $(FPGA_TOP).xpr" > $(PROJ_DIR)/run_synth.tcl
	echo "update_compile_order -fileset sources_1" >> $(PROJ_DIR)/run_synth.tcl
	echo "reset_run synth_1" >> $(PROJ_DIR)/run_synth.tcl
	# block diagram steps only when the project contains any *.bd (IP-only projects skip them)
	echo 'set bd_files [get_files -quiet -of_objects [get_fileset sources_1] *.bd]' >> $(PROJ_DIR)/run_synth.tcl
	echo 'if {[llength $$bd_files] > 0} {' >> $(PROJ_DIR)/run_synth.tcl
	echo '  reset_target all $$bd_files' >> $(PROJ_DIR)/run_synth.tcl
	echo '  delete_ip_run $$bd_files' >> $(PROJ_DIR)/run_synth.tcl
	echo '  generate_target all $$bd_files' >> $(PROJ_DIR)/run_synth.tcl
	echo '  export_ip_user_files -of_objects $$bd_files -no_script -sync -force -quiet' >> $(PROJ_DIR)/run_synth.tcl
	echo '  create_ip_run $$bd_files' >> $(PROJ_DIR)/run_synth.tcl
	echo '}' >> $(PROJ_DIR)/run_synth.tcl
	echo "launch_runs -jobs $(JOBS) synth_1" >> $(PROJ_DIR)/run_synth.tcl
	echo "wait_on_run synth_1" >> $(PROJ_DIR)/run_synth.tcl
	echo "exit" >> $(PROJ_DIR)/run_synth.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source run_synth.tcl

# implementation run
$(ROUTE_DCP): $(SYN_DCP)
	echo "open_project $(FPGA_TOP).xpr" > $(PROJ_DIR)/run_impl.tcl
	echo "reset_run impl_1" >> $(PROJ_DIR)/run_impl.tcl
	echo "launch_runs -jobs $(JOBS) impl_1" >> $(PROJ_DIR)/run_impl.tcl
	echo "wait_on_run impl_1" >> $(PROJ_DIR)/run_impl.tcl
	echo "exit" >> $(PROJ_DIR)/run_impl.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source run_impl.tcl

# bit file
$(BIT_FILE): $(ROUTE_DCP)
	echo "open_project $(FPGA_TOP).xpr" > $(PROJ_DIR)/generate_bit.tcl
	echo "open_run impl_1" >> $(PROJ_DIR)/generate_bit.tcl
	echo "write_bitstream -force -bin_file $(FPGA_TOP).bit" >> $(PROJ_DIR)/generate_bit.tcl
	# debug probes file (.ltx) for ILA/VIO - written automatically only by the GUI's write_bitstream run step
	echo "write_debug_probes -force $(FPGA_TOP).ltx" >> $(PROJ_DIR)/generate_bit.tcl
	echo "exit" >> $(PROJ_DIR)/generate_bit.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source generate_bit.tcl
	mkdir -p rev
	EXT=bit; COUNT=100; \
	while [ -e rev/$(FPGA_TOP)_rev$$COUNT.$$EXT ]; \
	do COUNT=$$((COUNT+1)); done; \
	cp $@ rev/$(FPGA_TOP)_rev$$COUNT.$$EXT; \
	if [ -e $(PROJ_DIR)/$(FPGA_TOP).ltx ]; then cp $(PROJ_DIR)/$(FPGA_TOP).ltx rev/$(FPGA_TOP)_rev$$COUNT.ltx; fi; \
	echo "Output: rev/$(FPGA_TOP)_rev$$COUNT.$$EXT";

# hardware platform (XSA) for the FSBL / BSP; the bitstream is not included
# (it is delivered separately, e.g. as fpga.bin)
$(XSA_FILE): $(BIT_FILE)
	echo "open_project $(FPGA_TOP).xpr" > $(PROJ_DIR)/generate_xsa.tcl
	echo "write_hw_platform -fixed -force -file $(FPGA_TOP).xsa" >> $(PROJ_DIR)/generate_xsa.tcl
	echo "exit" >> $(PROJ_DIR)/generate_xsa.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source generate_xsa.tcl

# Zynq-7000 FSBL (embeddedsw zynq_fsbl template) generated and built by xsct/hsi
$(FSBL_ELF): $(XSA_FILE)
	rm -rf $(PROJ_DIR)/fsbl
	echo "hsi open_hw_design $(FPGA_TOP).xsa" > $(PROJ_DIR)/generate_fsbl.tcl
	echo "hsi generate_app -hw [hsi current_hw_design] -os standalone -proc $(FSBL_PROC) -app zynq_fsbl -sw fsbl -dir fsbl" >> $(PROJ_DIR)/generate_fsbl.tcl
	echo "exit" >> $(PROJ_DIR)/generate_fsbl.tcl
	cd $(PROJ_DIR) && $(XSCT) generate_fsbl.tcl
	# debug flag set in the generated Makefile (a CFLAGS=... on the make command line
	# would also be passed down to the BSP build and replace its flags)
	if [ "$(FSBL_DEBUG)" = "1" ]; then \
		sed -i 's/^CFLAGS :=.*/CFLAGS := -DFSBL_DEBUG_INFO/' $(PROJ_DIR)/fsbl/Makefile; \
	fi
	$(MAKE) -C $(PROJ_DIR)/fsbl
	cp $(PROJ_DIR)/fsbl/executable.elf $@
	mkdir -p rev
	LAST=$$(ls rev/$(FPGA_TOP)_rev*.bit 2>/dev/null | sort -V | tail -1); \
	if [ -n "$$LAST" ]; then cp $@ $${LAST%.bit}_fsbl.elf; echo "Output: $${LAST%.bit}_fsbl.elf"; fi

# JTAG programming of the FPGA (volatile, lost on power cycle)
# no file target: the board state is not a build product, so it always runs
# - no prerequisites: it programs the bitstream that exists now and never starts the
#   build chain (a project may have always-checked prerequisites, e.g. FORCE rules,
#   in front of $(BIT_FILE)); run 'make fpga' first, a missing bitstream is an error
program:
	@test -f $(BIT_FILE) || { echo "ERROR: $(BIT_FILE) not found, build it with 'make fpga'"; exit 1; }
	echo "open_hw_manager" > $(PROJ_DIR)/program.tcl
	echo "connect_hw_server -url $(HW_SERVER)" >> $(PROJ_DIR)/program.tcl
	$(call HW_OPEN_TARGET_TCL,$(PROJ_DIR)/program.tcl)
	echo 'set dev [lindex [get_hw_devices {$(HW_DEVICE)}] 0]' >> $(PROJ_DIR)/program.tcl
	echo 'if {$$dev eq ""} { puts "ERROR: no $(HW_DEVICE) device on the JTAG chain"; exit 1 }' >> $(PROJ_DIR)/program.tcl
	echo 'current_hw_device $$dev' >> $(PROJ_DIR)/program.tcl
	echo 'refresh_hw_device -update_hw_probes false $$dev' >> $(PROJ_DIR)/program.tcl
	echo 'set_property PROGRAM.FILE {$(FPGA_TOP).bit} $$dev' >> $(PROJ_DIR)/program.tcl
	# attach debug probes when present, so ILA/VIO cores are usable right after programming
	echo 'if {[file exists {$(FPGA_TOP).ltx}]} { set_property PROBES.FILE {$(FPGA_TOP).ltx} $$dev } else { set_property PROBES.FILE {} $$dev }' >> $(PROJ_DIR)/program.tcl
	echo 'program_hw_devices $$dev' >> $(PROJ_DIR)/program.tcl
	echo 'refresh_hw_device $$dev' >> $(PROJ_DIR)/program.tcl
	echo "close_hw_target" >> $(PROJ_DIR)/program.tcl
	echo "disconnect_hw_server" >> $(PROJ_DIR)/program.tcl
	echo "close_hw_manager" >> $(PROJ_DIR)/program.tcl
	echo "exit" >> $(PROJ_DIR)/program.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source program.tcl

# SPI flash image: bitstream at offset 0, optional data image at FLASH_IMG_OFFSET
# (write_cfgmem fails if the two regions overlap); the .prm is written next to the .mcs
# - phony, no prerequisites (like 'program'): it uses the bitstream that exists now and
#   never starts the build chain (a project may have always-checked prerequisites,
#   e.g. FORCE rules, in front of $(BIT_FILE)); run 'make fpga' first, a missing
#   bitstream or data image is an error
# - always rewritten (a few seconds), so the .mcs can never be older than the
#   bitstream or the data image it is meant to contain
mcs:
	@test -f $(BIT_FILE) || { echo "ERROR: $(BIT_FILE) not found, build it with 'make fpga'"; exit 1; }
	@if [ -n "$(FLASH_IMG_ABS)" ] && [ ! -f "$(FLASH_IMG_ABS)" ]; then \
		echo "ERROR: FLASH_IMG $(FLASH_IMG_ABS) not found"; exit 1; fi
	rm -f $(MCS_FILE) $(PRM_FILE)
	echo "write_cfgmem -force -format mcs -size $(FLASH_SIZE) -interface $(FLASH_IFACE) \\" > $(PROJ_DIR)/generate_mcs.tcl
	echo "  -loadbit {up 0x0 $(FPGA_TOP).bit} \\" >> $(PROJ_DIR)/generate_mcs.tcl
	if [ -n "$(FLASH_IMG_ABS)" ]; then \
		echo "  -loaddata {up $(FLASH_IMG_OFFSET) $(FLASH_IMG_ABS)} \\" >> $(PROJ_DIR)/generate_mcs.tcl; \
	fi
	echo "  -file $(FPGA_TOP).mcs" >> $(PROJ_DIR)/generate_mcs.tcl
	echo "exit" >> $(PROJ_DIR)/generate_mcs.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source generate_mcs.tcl
	@test -f $(MCS_FILE) || { echo "ERROR: $(MCS_FILE) not written"; exit 1; }

# programming of the configuration flash through the indirect (JTAG-to-SPI) bitstream,
# followed by a reconfiguration of the FPGA from the flash (boot_hw_device)
# (the .mcs is rewritten first by 'mcs' from the existing bitstream, no build)
flash: mcs
	echo "open_hw_manager" > $(PROJ_DIR)/program_flash.tcl
	echo "connect_hw_server -url $(HW_SERVER)" >> $(PROJ_DIR)/program_flash.tcl
	$(call HW_OPEN_TARGET_TCL,$(PROJ_DIR)/program_flash.tcl)
	echo 'set dev [lindex [get_hw_devices {$(HW_DEVICE)}] 0]' >> $(PROJ_DIR)/program_flash.tcl
	echo 'if {$$dev eq ""} { puts "ERROR: no $(HW_DEVICE) device on the JTAG chain"; exit 1 }' >> $(PROJ_DIR)/program_flash.tcl
	echo 'current_hw_device $$dev' >> $(PROJ_DIR)/program_flash.tcl
	echo 'refresh_hw_device -update_hw_probes false $$dev' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set part [lindex [get_cfgmem_parts {$(FLASH_PART)}] 0]' >> $(PROJ_DIR)/program_flash.tcl
	echo 'if {$$part eq ""} { puts "ERROR: unknown cfgmem part $(FLASH_PART)"; exit 1 }' >> $(PROJ_DIR)/program_flash.tcl
	echo 'create_hw_cfgmem -hw_device $$dev -mem_dev $$part' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set cfg [get_property PROGRAM.HW_CFGMEM $$dev]' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.ADDRESS_RANGE {use_file} $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.FILES [list {$(FPGA_TOP).mcs}] $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.PRM_FILE {$(FPGA_TOP).prm} $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.UNUSED_PIN_TERMINATION {pull-none} $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.BLANK_CHECK 0 $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.ERASE 1 $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.CFG_PROGRAM 1 $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.VERIFY 1 $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	echo 'set_property PROGRAM.CHECKSUM 0 $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	# load the JTAG-to-SPI bridge bitstream unless the device already runs it
	echo 'if {![string equal [get_property PROGRAM.HW_CFGMEM_TYPE $$dev] [get_property MEM_TYPE [get_property CFGMEM_PART $$cfg]]]} {' >> $(PROJ_DIR)/program_flash.tcl
	echo '  create_hw_bitstream -hw_device $$dev [get_property PROGRAM.HW_CFGMEM_BITFILE $$dev]' >> $(PROJ_DIR)/program_flash.tcl
	echo '  program_hw_devices $$dev' >> $(PROJ_DIR)/program_flash.tcl
	echo '  refresh_hw_device $$dev' >> $(PROJ_DIR)/program_flash.tcl
	echo '}' >> $(PROJ_DIR)/program_flash.tcl
	echo 'program_hw_cfgmem -hw_cfgmem $$cfg' >> $(PROJ_DIR)/program_flash.tcl
	# reconfigure the FPGA from the freshly written flash
	echo 'boot_hw_device $$dev' >> $(PROJ_DIR)/program_flash.tcl
	echo "close_hw_target" >> $(PROJ_DIR)/program_flash.tcl
	echo "disconnect_hw_server" >> $(PROJ_DIR)/program_flash.tcl
	echo "close_hw_manager" >> $(PROJ_DIR)/program_flash.tcl
	echo "exit" >> $(PROJ_DIR)/program_flash.tcl
	cd $(PROJ_DIR) && vivado -nojournal -nolog -mode batch -source program_flash.tcl
