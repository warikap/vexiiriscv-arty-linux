###################################################################
#
# LiteEth MAC + MII PHY for Arty A7-35 (TI DP83848J), packaged as
# Vivado IP user.org:user:liteeth_axi:1.0
#
# Fetches migen, LiteX and LiteEth at pinned SHAs (not vendored,
# BSD-2-Clause) into upstream/, applies local patches to LiteEth and
# generates the Verilog netlist rtl/$(NETLIST).v with the LiteEth
# standalone generator (liteeth/gen.py, 'liteeth_gen') from liteeth.yml.
# Python runs in a local venv (venv/, only PyYAML and packaging from
# PyPI at pinned versions); migen/LiteX/LiteEth are used from upstream/
# through PYTHONPATH (no pip install of them, nothing global).
# The generated netlist IS committed, so the Vivado flow needs no
# Python: lint/ip/ip-check/ooc use rtl/ as plain sources.
#
# Targets:
#   fetch      clone upstreams into upstream/, check out the pinned SHAs,
#              create venv/ (stamp: upstream/.fetched)
#   patch      apply patches/*.patch to upstream/liteeth (stamp: upstream/.patched)
#   unpatch    restore pristine upstream sources
#   gen        run the generator with liteeth.yml
#              -> rtl/$(NETLIST).v, rtl/$(NETLIST).csr.csv (register map)
#                 and rtl/$(NETLIST).gen.txt (provenance, sha256)
#              deterministic: same inputs give byte-identical files
#   gen-repro  generate twice into build/repro{1,2} and compare the hashes
#              with each other and with rtl/
#   lint       lint-wrapper + lint-netlist
#   lint-wrapper  verilator -Wall on src/ with the netlist (warnings in the
#              generated netlist waived by lint.vlt)
#   lint-netlist  verilator on the netlist alone (informative, lint.log)
#   ip         package the IP into repo/ (Vivado batch, runs in build/)
#   ip-check   sanity-check the packaged IP in an in-memory block design
#   ooc        out-of-context synthesis + implementation of the wrapper on
#              xc7a35ticsg324-1L (ooc.tcl, ooc.xdc) -> build/ooc/*.rpt
#   clean      remove build/, repo/ and lint logs (keeps upstream/, venv/, rtl/)
#   distclean  clean + remove upstream/ and venv/ (rtl/ is kept: committed)
#
###################################################################

# Pinned upstream revisions: LiteX and LiteEth at release tag 2026.08,
# migen at its master HEAD at the time (LiteX 2026.08 works with it).
MIGEN_URL    ?= https://github.com/m-labs/migen.git
MIGEN_SHA    ?= e19524c963a8342952840983047557707fbe0b6a
LITEX_URL    ?= https://github.com/enjoy-digital/litex.git
LITEX_SHA    ?= b6ae9e0b227354aecffef5339d3e946f2395ac09
LITEETH_URL  ?= https://github.com/enjoy-digital/liteeth.git
LITEETH_SHA  ?= 914853c82db90401ab16f910aee3aef6fc138276

# PyPI packages of the venv (LiteX needs 'packaging', LiteEth 'yaml')
PY_REQS      = PyYAML==6.0.4 packaging==26.4

PYTHON3     ?= python3
VERILATOR   ?= verilator
VIVADO      ?= vivado

NETLIST      = liteeth_core
UP_DIR       = upstream
VENV_DIR     = venv
VENV_PY      = $(VENV_DIR)/bin/python
RTL_DIR      = rtl
BUILD_DIR    = build
CONFIG       = liteeth.yml
GEN_PY       = gen_liteeth.py
PATCHES      = $(sort $(wildcard patches/*.patch))
REPOS        = migen litex liteeth

FETCH_STAMP  = $(UP_DIR)/.fetched
PATCH_STAMP  = $(UP_DIR)/.patched
NETLIST_V    = $(RTL_DIR)/$(NETLIST).v
NETLIST_CSV  = $(RTL_DIR)/$(NETLIST).csr.csv
NETLIST_TXT  = $(RTL_DIR)/$(NETLIST).gen.txt
WRAPPER_V    = src/liteeth_axi.v
WRAPPER_XDC  = src/liteeth_axi.xdc
REPO_DIR     = repo
IP_XML       = $(REPO_DIR)/component.xml
LINT_VLT     = lint.vlt
# Models of BUFG/FDPE for Verilator (lint only, not packaged)
LINT_STUBS   = lint_stubs.v

FETCH_ID     = $(MIGEN_SHA) $(LITEX_SHA) $(LITEETH_SHA) $(PY_REQS)

# Environment of the generator: upstream sources on PYTHONPATH, fixed
# timestamps (commit time of LITEETH_SHA), UTC, fixed hash seed
GEN_ENV = PYTHONPATH=$(CURDIR)/$(UP_DIR)/migen:$(CURDIR)/$(UP_DIR)/litex:$(CURDIR)/$(UP_DIR)/liteeth \
	SOURCE_DATE_EPOCH=$$(git -C $(CURDIR)/$(UP_DIR)/liteeth log -1 --format=%ct HEAD) \
	TZ=UTC PYTHONHASHSEED=0 PYTHONDONTWRITEBYTECODE=1

.PHONY: all fetch patch unpatch gen gen-repro lint lint-wrapper lint-netlist ip ip-check ooc clean distclean

all: gen

###################################################################
# Fetch
###################################################################

fetch: $(FETCH_STAMP)

# Each repository is cloned once and checked out (detached) at its SHA;
# the stamp records the SHAs and the venv requirements, a change forces
# a re-checkout.
$(FETCH_STAMP):
	@mkdir -p $(UP_DIR)
	@set -e; for r in $(REPOS); do \
		case $$r in \
			migen)   url=$(MIGEN_URL);   sha=$(MIGEN_SHA);; \
			litex)   url=$(LITEX_URL);   sha=$(LITEX_SHA);; \
			liteeth) url=$(LITEETH_URL); sha=$(LITEETH_SHA);; \
		esac; \
		d=$(UP_DIR)/$$r; \
		if [ -d $$d/.git ] && [ "$$(git -C $$d rev-parse HEAD)" = "$$sha" ]; then \
			echo "$$r already at $$sha"; \
		else \
			if [ ! -d $$d/.git ]; then rm -rf $$d; git clone --quiet --no-checkout $$url $$d; fi; \
			git -C $$d cat-file -e $$sha^{commit} 2>/dev/null || git -C $$d fetch --quiet origin; \
			git -C $$d reset --quiet --hard; \
			git -C $$d checkout --quiet --detach $$sha; \
			echo "$$r checked out at $$sha"; \
			rm -f $(PATCH_STAMP); \
		fi; \
	done
	rm -rf $(VENV_DIR)
	$(PYTHON3) -m venv $(VENV_DIR)
	$(VENV_DIR)/bin/pip install --quiet --disable-pip-version-check $(PY_REQS)
	@echo "$(FETCH_ID)" > $@

ifneq ($(wildcard $(FETCH_STAMP)),)
ifneq ($(shell cat $(FETCH_STAMP)),$(FETCH_ID))
.PHONY: $(FETCH_STAMP)
endif
endif

###################################################################
# Patch (LiteEth only)
###################################################################

patch: $(PATCH_STAMP)

$(PATCH_STAMP): $(FETCH_STAMP) $(PATCHES)
	@if [ -f $@ ]; then $(MAKE) --no-print-directory unpatch; fi
	@for p in $(PATCHES); do \
		echo "Applying $$p"; \
		git -C $(UP_DIR)/liteeth apply --whitespace=nowarn $(CURDIR)/$$p || exit 1; \
	done
	@touch $@

unpatch:
	@for r in $(REPOS); do \
		if [ -d $(UP_DIR)/$$r/.git ]; then git -C $(UP_DIR)/$$r checkout --quiet -- . ; fi; \
	done
	@rm -f $(PATCH_STAMP)
	@echo "upstream sources restored"

###################################################################
# Generate
###################################################################

gen: $(NETLIST_TXT)

# gen-into <dir>: run the generator with the output directory <dir>
define gen-into
	rm -rf $(1)
	cd $(BUILD_DIR) && $(GEN_ENV) $(CURDIR)/$(VENV_PY) $(CURDIR)/$(GEN_PY) $(CURDIR)/$(CONFIG) \
		--name $(NETLIST) --output-dir $(1) --no-compile-software > $(1).log 2>&1 \
		|| { tail -30 $(1).log; exit 1; }
	@test -f $(1)/gateware/$(NETLIST).v
endef

# The provenance note is the rule target; rtl/$(NETLIST).v has no rule and
# the targets below use it as a plain (committed) source.
$(NETLIST_TXT): $(PATCH_STAMP) $(CONFIG) $(GEN_PY)
	@mkdir -p $(BUILD_DIR) $(RTL_DIR)
	$(call gen-into,$(CURDIR)/$(BUILD_DIR)/gen)
	cp $(BUILD_DIR)/gen/gateware/$(NETLIST).v $(NETLIST_V)
	cp $(BUILD_DIR)/gen/csr.csv $(NETLIST_CSV)
	@{ \
		echo "# Generated by hw/ip/liteeth/Makefile (make gen) - do not edit"; \
		echo "migen:    $(MIGEN_URL) $(MIGEN_SHA)"; \
		echo "litex:    $(LITEX_URL) $(LITEX_SHA)"; \
		echo "liteeth:  $(LITEETH_URL) $(LITEETH_SHA)"; \
		echo "patches:  $(notdir $(PATCHES))"; \
		echo "python:   $$($(VENV_PY) --version 2>&1) $(PY_REQS)"; \
		echo "command:  $(GEN_PY) $(CONFIG) --name $(NETLIST)"; \
		echo "sha256:   $$(sha256sum $(NETLIST_V) | cut -d' ' -f1)  $(NETLIST).v"; \
		echo "sha256:   $$(sha256sum $(NETLIST_CSV) | cut -d' ' -f1)  $(NETLIST).csr.csv"; \
		echo ""; \
		echo "# $(CONFIG)"; \
		cat $(CONFIG); \
	} > $(NETLIST_TXT)
	@echo "Generated $(NETLIST_V) ($$(wc -c < $(NETLIST_V)) bytes)"

gen-repro: $(PATCH_STAMP)
	@mkdir -p $(BUILD_DIR)
	$(call gen-into,$(CURDIR)/$(BUILD_DIR)/repro1)
	$(call gen-into,$(CURDIR)/$(BUILD_DIR)/repro2)
	@set -e; for f in gateware/$(NETLIST).v csr.csv; do \
		h1=$$(sha256sum $(BUILD_DIR)/repro1/$$f | cut -d' ' -f1); \
		h2=$$(sha256sum $(BUILD_DIR)/repro2/$$f | cut -d' ' -f1); \
		echo "$$f: $$h1 / $$h2"; \
		[ "$$h1" = "$$h2" ] || { echo "gen-repro: $$f differs between runs"; exit 1; }; \
	done
	@cmp $(BUILD_DIR)/repro1/gateware/$(NETLIST).v $(NETLIST_V) && cmp $(BUILD_DIR)/repro1/csr.csv $(NETLIST_CSV) \
		&& echo "gen-repro: identical to rtl/" || { echo "gen-repro: rtl/ differs (stale, run make gen)"; exit 1; }

###################################################################
# Lint
###################################################################

lint: lint-wrapper lint-netlist

lint-wrapper: $(WRAPPER_V) $(NETLIST_V) $(LINT_VLT) $(LINT_STUBS)
	$(VERILATOR) --lint-only -Wall --top-module liteeth_axi $(LINT_VLT) $(LINT_STUBS) $(NETLIST_V) $(WRAPPER_V)
	@echo "lint-wrapper: clean"

lint-netlist: $(NETLIST_V) $(LINT_STUBS)
	-$(VERILATOR) --lint-only -Wall -Wno-fatal --top-module $(NETLIST) $(LINT_STUBS) $(NETLIST_V) > lint.log 2>&1
	@echo "lint-netlist: $$(grep -c '^%Warning' lint.log) warnings, $$(grep -c '^%Error' lint.log) errors (see lint.log)"

###################################################################
# IP packaging
###################################################################

ip: $(IP_XML)

# rtl/ files are plain (committed) sources here: no dependency on the
# generator, so the Vivado targets never trigger fetch/gen.
$(IP_XML): $(WRAPPER_V) $(WRAPPER_XDC) $(NETLIST_V) $(NETLIST_CSV) package_ip.tcl
	rm -rf $(REPO_DIR)
	mkdir -p $(BUILD_DIR) && cd $(BUILD_DIR) && $(VIVADO) -mode batch -nojournal -nolog -source $(CURDIR)/package_ip.tcl
	@test -f $@

ip-check: $(IP_XML) check_ip.tcl
	mkdir -p $(BUILD_DIR) && cd $(BUILD_DIR) && $(VIVADO) -mode batch -nojournal -nolog -source $(CURDIR)/check_ip.tcl

###################################################################
# Out-of-context implementation (resource / timing estimate)
###################################################################

ooc: $(WRAPPER_V) $(WRAPPER_XDC) $(NETLIST_V) ooc.tcl ooc.xdc
	mkdir -p $(BUILD_DIR)/ooc && cd $(BUILD_DIR)/ooc && $(VIVADO) -mode batch -nojournal -log ooc.log -source $(CURDIR)/ooc.tcl

###################################################################
# Clean
###################################################################

clean:
	rm -rf $(BUILD_DIR) $(REPO_DIR) lint.log

distclean: clean
	rm -rf $(UP_DIR) $(VENV_DIR)
