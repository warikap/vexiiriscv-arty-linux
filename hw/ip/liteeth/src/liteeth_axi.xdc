## liteeth_axi: clock domain crossing constraints of the LiteEth core.
##
## Scoped to the IP instance and processed LATE (after the user XDC), so
## the clocks on aclk, mii_tx_clk and mii_rx_clk already exist: the IP
## creates no clocks. The user (top-level) XDC creates the two 25 MHz MII
## clocks on the PHY clock ports and must NOT put them into an
## asynchronous clock group with aclk (that would override the bounds
## below, TIMING-24); a clock group between eth_rx_clk and eth_tx_clk
## is fine (the core has no paths between them).
##
## Crossings inside the core (rtl/liteeth_core.v, see doc/E9.1.md):
## - TX async FIFO aclk -> eth_tx and RX async FIFO eth_rx -> aclk:
##   gray code pointers through 2 FF synchronisers (MultiReg, cells with
##   ASYNC_REG and mr_ff), data read from LUTRAM after the pointer;
## - 2 pulse synchronisers eth_rx -> aclk (preamble / CRC error counters,
##   toggle + 2 FF);
## - reset of eth_tx / eth_rx (AsyncResetSynchronizer: FDPE pair with
##   ars_ff1/ars_ff2, asynchronous preset from aclk logic).
## All aclk <-> MII paths get a datapath-only bound below the shorter clock
## period (gray pointer skew stays below one destination period). The
## bound is set between the aclk clock and the MII-clocked cells of the IP,
## not between the clocks: a scoped clock-to-clock exception
## would also cover paths outside the IP (TIMING-54). The MII side is the
## set of sequential cells (FF, LUTRAM) on the outputs of the two MII
## BUFGs of the wrapper (found structurally, only cells of the IP); the
## aclk side is the clock of aclk. Paths between the two exist only inside
## the IP. The file must also load without clocks: the IP's out-of-context
## synthesis reads it although it is meant for implementation (no MII
## clocks there): no all_registers -clock, no clock-derived values. The asynchronous preset of the reset
## synchronisers is a false path.
set liteeth_sys_clk [get_clocks -quiet -of_objects [get_ports aclk]]
set liteeth_mii_reg [get_cells -quiet -of_objects [get_pins -quiet -leaf -filter {IS_CLOCK} \
    -of_objects [get_nets -quiet -of_objects [get_pins {u_bufg_tx/O u_bufg_rx/O}]]]]
## Fixed bound (XDC has no conditionals to derive it from a clock that may
## not exist): 10 ns, below one period of aclk (12.308 ns) and of the MII
## clocks (40 ns); valid for aclk up to 100 MHz.
set liteeth_cdc_max 10.0
set_max_delay -quiet -datapath_only -from $liteeth_sys_clk -to $liteeth_mii_reg $liteeth_cdc_max
set_max_delay -quiet -datapath_only -from $liteeth_mii_reg -to $liteeth_sys_clk $liteeth_cdc_max

set liteeth_ars_ff  [get_cells -quiet -hierarchical -filter {ars_ff1 == TRUE || ars_ff2 == TRUE}]
set liteeth_ars_pre [get_pins -quiet -filter {REF_PIN_NAME == PRE} -of_objects $liteeth_ars_ff]
set_false_path -quiet -to $liteeth_ars_pre

## Waivers for the eth_tx / eth_rx reset synchronisers of LiteX
## (AsyncResetSynchronizer: FDPE pair, asynchronous preset, synchronous
## release in the MII domain). Their preset is driven by a LUT:
## crg_reset CSR | power-on counter (LiteEthPHYMIICRG), both registers on
## aclk, so a glitch needs both to change in the same cycle: the counter
## ends once, 256 cycles after the system reset, and crg_reset is not used
## (Linux 6.6 litex_liteeth never writes it; it would desynchronise the
## CDC FIFOs, doc/E9.1.md). Reported as CDC-10 (combinational logic before
## a synchroniser; out-of-context) or CDC-12 (multi-clock fan-in: in the
## system the MIG ui_clk exists twice, clk_pll_i and clk_pll_i_1) and as
## LUTAR-1 (LUT drives an asynchronous preset).
## The LUTAR-1 violation carries two object lists (the LUT cell and the
## PRE pins it drives), in this order; the waiver names both, like the
## output of write_waivers. With the cell list alone the waiver matched
## every LUTAR-1 of the design, also outside the IP (MIG, CPU reset).
set liteeth_ars_lut [get_cells -quiet -of_objects [get_pins -quiet -leaf -filter {DIRECTION == OUT} \
    -of_objects [get_nets -quiet -of_objects $liteeth_ars_pre]]]
create_waiver -quiet -type CDC -id CDC-10 -user liteeth_axi -to $liteeth_ars_pre \
    -description "LiteX AsyncResetSynchronizer preset from crg_reset | power-on counter (aclk registers), see liteeth_axi.xdc"
create_waiver -quiet -type CDC -id CDC-12 -user liteeth_axi -to $liteeth_ars_pre \
    -description "LiteX AsyncResetSynchronizer preset from crg_reset | power-on counter (aclk registers), see liteeth_axi.xdc"
create_waiver -quiet -type METHODOLOGY -id LUTAR-1 -user liteeth_axi \
    -objects $liteeth_ars_lut -objects $liteeth_ars_pre \
    -description "LiteX AsyncResetSynchronizer preset from crg_reset | power-on counter (aclk registers), see liteeth_axi.xdc"
