###################################################################
#
# VexiiRiscv SoC netlist (SpinalHDL SocGen) for Arty A7-35
#
# Fetches upstream VexiiRiscv at a pinned SHA (not vendored, MIT),
# with its submodules, applies local patches and generates the
# Verilog netlist rtl/$(NETLIST).v with vexiiriscv.soc.litex.SocGen.
# The generated netlist IS committed, so the Vivado flow needs no Java:
# lint/ip/ip-check use rtl/ as plain sources and never trigger SocGen.
# Packages the AXI wrapper + netlist as Vivado IP user.org:user:vexii_axi:1.0
# into repo/ (component.xml).
#
# Targets:
#   fetch      clone upstream into VexiiRiscv/, check out VEXII_SHA and
#              its submodules (stamp: VexiiRiscv/.fetched)
#   patch      apply patches/*.patch in order (stamp: VexiiRiscv/.patched)
#   unpatch    restore pristine upstream sources in VexiiRiscv/
#   gen        run SocGen with the options from gen.args
#              -> rtl/$(NETLIST).v + rtl/$(NETLIST).gen.txt (provenance,
#              deterministic: same inputs give byte-identical files)
#   lint       lint-wrapper + lint-netlist
#   lint-wrapper  verilator -Wall on src/ (wrapper + RAMs) with the netlist;
#              warnings in the generated netlist are waived by lint.vlt,
#              any other warning fails the target
#   lint-netlist  verilator on the netlist alone (informative, lint.log)
#   ip         package the IP into repo/ (Vivado batch, runs in build/)
#   ip-check   sanity-check the packaged IP in an in-memory block design
#   clean      remove build/, repo/ and lint logs (keeps the clone and rtl/)
#   distclean  clean + remove the upstream clone (rtl/ is kept: committed)
#
###################################################################

VEXII_URL  ?= https://github.com/SpinalHDL/VexiiRiscv.git
VEXII_SHA  ?= 235753e24f2d960e49a0852205bae1400bf22c19

JAVA_HOME  ?= /usr/lib/jvm/java-21-openjdk-amd64
export JAVA_HOME
export PATH := $(JAVA_HOME)/bin:$(PATH)

SBT        ?= sbt
VERILATOR  ?= verilator
VIVADO     ?= vivado

NETLIST     = VexiiArty
SRC_DIR     = VexiiRiscv
RTL_DIR     = rtl
BUILD_DIR   = build
GEN_ARGS    = gen.args
PATCHES     = $(sort $(wildcard patches/*.patch))

FETCH_STAMP = $(SRC_DIR)/.fetched
PATCH_STAMP = $(SRC_DIR)/.patched
NETLIST_V   = $(RTL_DIR)/$(NETLIST).v
NETLIST_TXT = $(RTL_DIR)/$(NETLIST).gen.txt
# Implementations of the SpinalHDL memory blackboxes used by the netlist
RAMS_V      = src/vexii_rams.v
# Vivado IP top: AXI wrapper around the netlist
WRAPPER_V   = src/vexii_axi.v
# Block design hooks of the IP (irq sensitivity check)
BD_HOOKS    = src/bd/bd.tcl
REPO_DIR    = repo
IP_XML      = $(REPO_DIR)/component.xml

# Verilator config waiving warnings in the generated netlist only
LINT_VLT    = lint.vlt

# gen.args: one or more options per line, '#' starts a comment
GEN_OPTS    = $(strip $(shell sed -e 's/\#.*//' $(GEN_ARGS) | tr '\n' ' '))

.PHONY: all fetch patch unpatch gen lint lint-wrapper lint-netlist ip ip-check clean distclean

all: gen

###################################################################
# Fetch
###################################################################

fetch: $(FETCH_STAMP)

# The stamp records the SHA; a different VEXII_SHA forces a re-checkout.
# Submodules are checked out at the commits recorded by VEXII_SHA.
$(FETCH_STAMP):
	@if [ -d $(SRC_DIR)/.git ] && [ "$$(git -C $(SRC_DIR) rev-parse HEAD)" = "$(VEXII_SHA)" ]; then \
		echo "VexiiRiscv already at $(VEXII_SHA)"; \
	else \
		if [ ! -d $(SRC_DIR)/.git ]; then \
			rm -rf $(SRC_DIR); \
			git clone --no-checkout $(VEXII_URL) $(SRC_DIR) || exit 1; \
		fi; \
		git -C $(SRC_DIR) fetch --quiet origin $(VEXII_SHA) 2>/dev/null || git -C $(SRC_DIR) fetch --quiet origin; \
		git -C $(SRC_DIR) reset --quiet --hard; \
		git -C $(SRC_DIR) checkout --quiet --detach $(VEXII_SHA) || exit 1; \
		rm -f $(PATCH_STAMP); \
	fi
	git -C $(SRC_DIR) submodule sync --quiet --recursive
	git -C $(SRC_DIR) submodule update --init --recursive
	@echo "$(VEXII_SHA)" > $@

# Re-checkout if the pinned SHA in the stamp does not match
ifneq ($(wildcard $(FETCH_STAMP)),)
ifneq ($(shell cat $(FETCH_STAMP)),$(VEXII_SHA))
.PHONY: $(FETCH_STAMP)
endif
endif

###################################################################
# Patch
###################################################################

patch: $(PATCH_STAMP)

$(PATCH_STAMP): $(FETCH_STAMP) $(PATCHES)
	@if [ -f $@ ]; then $(MAKE) --no-print-directory unpatch; fi
	@for p in $(PATCHES); do \
		echo "Applying $$p"; \
		git -C $(SRC_DIR) apply --whitespace=nowarn $(CURDIR)/$$p || exit 1; \
	done
	@touch $@

# Restore pristine upstream (keeps the clone, sbt caches and the fetch stamp);
# files added by patches (untracked, all below src/) are removed as well
unpatch:
	@if [ -d $(SRC_DIR)/.git ]; then \
		git -C $(SRC_DIR) checkout --quiet -- . ; \
		git -C $(SRC_DIR) clean -fdq -- src ; \
		echo "VexiiRiscv restored to pristine $(VEXII_SHA)"; \
	fi
	@rm -f $(PATCH_STAMP)

###################################################################
# Generate
###################################################################

gen: $(NETLIST_TXT)

# SocGen writes into build/ (--netlist-directory); only the netlist and
# a provenance note are copied into the committed rtl/ directory.
# The provenance note is the rule target, so rtl/$(NETLIST).v has no
# rule and the targets below use it as a plain (committed) source.
# No date in the note: regenerating with the same inputs changes nothing.
$(NETLIST_TXT): $(PATCH_STAMP) $(GEN_ARGS)
	@mkdir -p $(BUILD_DIR) $(RTL_DIR)
	rm -f $(BUILD_DIR)/$(NETLIST).v
	@start=$$(date +%s); \
	cd $(SRC_DIR) && $(SBT) -batch \
		"runMain vexiiriscv.soc.litex.SocGen $(GEN_OPTS) --netlist-directory=$(CURDIR)/$(BUILD_DIR) --netlist-name=$(NETLIST)" \
		|| exit 1; \
	echo "SocGen took $$(( $$(date +%s) - start )) s"
	@test -f $(BUILD_DIR)/$(NETLIST).v
	cp $(BUILD_DIR)/$(NETLIST).v $(NETLIST_V)
	@{ \
		echo "# Generated by hw/ip/vexii/Makefile (make gen) - do not edit"; \
		echo "upstream: $(VEXII_URL)"; \
		echo "sha:      $(VEXII_SHA)"; \
		echo "patches:  $(notdir $(PATCHES))"; \
		echo "java:     $$(java -version 2>&1 | head -1)"; \
		echo "command:  runMain vexiiriscv.soc.litex.SocGen $(GEN_OPTS) --netlist-name=$(NETLIST)"; \
		echo "sha256:   $$(sha256sum $(NETLIST_V) | cut -d' ' -f1)"; \
		echo ""; \
		echo "# gen.args"; \
		cat $(GEN_ARGS); \
	} > $(NETLIST_TXT)
	@echo "Generated $(NETLIST_V) ($$(wc -c < $(NETLIST_V)) bytes)"

###################################################################
# Lint
###################################################################

lint: lint-wrapper lint-netlist

# Hand-written sources with full -Wall; the netlist is needed for
# elaboration, its warnings are waived by lint.vlt (generated, not edited).
lint-wrapper: $(WRAPPER_V) $(RAMS_V) $(NETLIST_V) $(LINT_VLT)
	$(VERILATOR) --lint-only -Wall --top-module vexii_axi $(LINT_VLT) $(RAMS_V) $(NETLIST_V) $(WRAPPER_V)
	@echo "lint-wrapper: clean"

# Generated netlist alone (informative, the netlist is not edited)
lint-netlist: $(NETLIST_V) $(RAMS_V)
	-$(VERILATOR) --lint-only -Wno-fatal --top-module $(NETLIST) $(RAMS_V) $(NETLIST_V) > lint.log 2>&1
	@echo "lint-netlist: $$(grep -c '^%Warning' lint.log) warnings, $$(grep -c '^%Error' lint.log) errors (see lint.log)"

###################################################################
# IP packaging
###################################################################

# Vivado runs inside build/ so its scratch files (.Xil, logs, the
# throw-away packaging project) never land next to the tracked sources.
ip: $(IP_XML)

$(IP_XML): $(WRAPPER_V) $(RAMS_V) $(NETLIST_V) $(BD_HOOKS) package_ip.tcl
	rm -rf $(REPO_DIR)
	mkdir -p $(BUILD_DIR) && cd $(BUILD_DIR) && $(VIVADO) -mode batch -nojournal -nolog -source $(CURDIR)/package_ip.tcl
	@test -f $@

ip-check: $(IP_XML) check_ip.tcl
	mkdir -p $(BUILD_DIR) && cd $(BUILD_DIR) && $(VIVADO) -mode batch -nojournal -nolog -source $(CURDIR)/check_ip.tcl

###################################################################
# Clean
###################################################################

clean:
	rm -rf $(BUILD_DIR) $(REPO_DIR) lint.log

distclean: clean
	rm -rf $(SRC_DIR)
