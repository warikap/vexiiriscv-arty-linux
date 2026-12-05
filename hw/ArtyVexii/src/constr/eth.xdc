## Ethernet constraints: AXI Ethernet Lite eth_0 on the TI DP83848J PHY
## (MII, 100 Mbit/s), PHY reference clock output.
## Used in implementation only and read after qspi.xdc and BEFORE timing.xdc
## (XDC_FILES ... qspi.xdc@impl eth.xdc@impl timing.xdc@impl): the clock
## group in timing.xdc (-include_generated_clocks CLK100MHZ) must see the
## generated clock eth_ref_clk created here, and the queries below refer to
## clocks created by IP constraints (clk_wiz, MIG), black boxes in synthesis.
##
## Clocks
## - eth_rx_clk, eth_tx_clk: 25 MHz (100 Mbit/s MII), driven by the PHY.
##   They enter the IP directly (C_INCLUDE_GLOBAL_BUFFERS = 1, no internal
##   loopback: IBUF + BUFG for each clock inside the IP). The IP's own XDC creates
##   clocks on its phy_tx_clk/phy_rx_clk ports, which resolve to these
##   top-level ports (see below).
## - Clock domain crossings MII <-> s_axi_aclk (= ui_clk) are inside the IP
##   (lib_cdc synchronisers, XPM CDC macros and dual-port buffer memories).
##   The IP XDC sets false paths to its *cdc_to* synchroniser inputs, the XPM
##   macros add set_max_delay -datapath_only; the remaining crossings are
##   bounded at the end of this file (no clock group to ui_clk).
##
## MII timing, TI DP83848J data sheet (AC timing, "100 Mb/s MII Transmit
## Timing" / "100 Mb/s MII Receive Timing"):
## - receive: RX_CLK rising edge to RXD[3:0], RX_DV, RX_ER valid 10 ns min,
##   30 ns max (period 40 ns: data valid 10 ns before and 10 ns after the
##   capturing RX_CLK rising edge); the IP samples on the rising edge;
## - transmit: TXD[3:0], TX_EN setup 10 ns min and hold 0 ns min to the
##   TX_CLK rising edge at the PHY; the IP launches on the TX_CLK rising edge.
## Board traces (Arty A7, FPGA bank 15 to the PHY, a few cm): estimate 0.2 ns
## max, 0 ns min for both clock and data.
## - CRS and COL are asynchronous to the MII clocks (IEEE 802.3 clause 22);
##   the IP synchronises them. MDC/MDIO: MDC is a register output of the IP
##   on s_axi_aclk at <= 2.5 MHz, MDIO is sampled by the IP on s_axi_aclk
##   relative to MDC edges it generates itself (hundreds of ns of margin), so
##   no I/O timing on the AXI clock is needed. eth_rstn = peripheral_aresetn
##   (static).

set eth_tco_min    10.0  ;# PHY RX_CLK to RX data, min
set eth_tco_max    30.0  ;# PHY RX_CLK to RX data, max
set eth_tsu        10.0  ;# PHY TX data setup to TX_CLK
set eth_th          0.0  ;# PHY TX data hold after TX_CLK
set eth_trace_max   0.2
set eth_trace_min   0.0

## No create_clock here: the IP XDC (C_INCLUDE_GLOBAL_BUFFERS = 1) already
## creates both clocks, 40 ns, on the top-level ports, named after them
## (eth_rx_clk, eth_tx_clk); overriding a scoped IP clock is flagged by the
## methodology checks (XDCC-1/XDCC-7). Should the IP stop creating them, the
## get_clocks queries below fail with critical warnings.

## receive data, relative to RX_CLK at the FPGA pin: launch at the PHY clock
## pin (clock trace before the FPGA pin), plus the data trace
set eth_rx_ports [get_ports {eth_rxd[*] eth_rx_dv eth_rxerr}]
set_input_delay -clock eth_rx_clk -max [expr {$eth_tco_max + $eth_trace_max - $eth_trace_min}] $eth_rx_ports
set_input_delay -clock eth_rx_clk -min [expr {$eth_tco_min + $eth_trace_min - $eth_trace_max}] $eth_rx_ports

## transmit data, relative to TX_CLK at the FPGA pin: the PHY samples at its
## own TX_CLK pin, i.e. one clock trace before the FPGA pin sees the edge
set eth_tx_ports [get_ports {eth_txd[*] eth_tx_en}]
set_output_delay -clock eth_tx_clk -max [expr {$eth_tsu + $eth_trace_max + $eth_trace_max}] $eth_tx_ports
set_output_delay -clock eth_tx_clk -min [expr {$eth_trace_min + $eth_trace_min - $eth_th}] $eth_tx_ports

## asynchronous / static PHY signals (see above)
set_false_path -from [get_ports {eth_crs eth_col}]
set_false_path -to   [get_ports {eth_mdc eth_rstn}]
set_false_path -from [get_ports eth_mdio]
set_false_path -to   [get_ports eth_mdio]

## PHY reference clock: clk_wiz CLKOUT2 (25 MHz) forwarded by the ODDR
## u_eth_ref_clk in arty_vexii.v. Only the clk_wiz tree (no _1 suffix) is
## used as master; the duplicate sys_clk_pin tree is excluded by the clock
## groups in timing.xdc. No data is timed against this clock.
set eth_ref_oddr_c [get_pins u_eth_ref_clk/C]
create_generated_clock -name eth_ref_clk -source $eth_ref_oddr_c -add \
    -master_clock [get_clocks -of_objects $eth_ref_oddr_c -filter {NAME !~ *_1}] \
    -divide_by 1 [get_ports eth_ref_clk]

## Crossings MII <-> s_axi_aclk (ui_clk, clk_pll_i of both CLK100MHZ trees):
## the XPM CDC macros inside the IP carry their own point-to-point
## set_max_delay -datapath_only constraints, and the IP XDC sets false paths
## to its lib_cdc synchroniser inputs; a clock group would override both
## (TIMING-24). The remaining crossings get a datapath-only bound of one
## ui_clk period (the shorter of the two periods) in each direction; the more
## specific IP/XPM constraints keep precedence. The two MII clocks have no
## common paths (internal loopback disabled) and are asynchronous to each
## other.
set eth_axi_clks [get_clocks -of_objects [get_pins u_system/system_i/eth_0/s_axi_aclk]]
set eth_axi_period [get_property -min PERIOD $eth_axi_clks]
set_max_delay -datapath_only -from [get_clocks eth_rx_clk] -to $eth_axi_clks $eth_axi_period
set_max_delay -datapath_only -from $eth_axi_clks -to [get_clocks eth_rx_clk] $eth_axi_period
set_max_delay -datapath_only -from [get_clocks eth_tx_clk] -to $eth_axi_clks $eth_axi_period
set_max_delay -datapath_only -from $eth_axi_clks -to [get_clocks eth_tx_clk] $eth_axi_period
set_clock_groups -name eth_mii_async -asynchronous \
    -group [get_clocks eth_rx_clk] -group [get_clocks eth_tx_clk]
