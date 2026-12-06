## Timing constraints of the VexiiRiscv SoC on the Arty A7-35 (read after
## Arty-A7-35-Master.xdc; IP constraints of the block design come first).
## Used in implementation only (XDC_FILES ... timing.xdc@impl): the clock queries
## below refer to clocks created by IP constraints (clk_wiz, MIG), black boxes
## during synthesis.
##
## Single clock domain: clk_wiz turns CLK100MHZ into the 200 MHz MIG sys_clk_i;
## the MIG ui_clk (81.25 MHz) clocks the whole SoC (VexiiRiscv, interconnect,
## boot ROM, AXI UART16550, GPIO, Quad SPI ext_spi_clk). The MIG S_AXI port is on
## ui_clk as well, so there is no clock domain crossing and no clock converter.
## The CPU/peripheral reset follows ui_clk_sync_rst and init_calib_complete
## (proc_sys_reset on ui_clk).
##
## Quad SPI flash constraints (PG153, STARTUPE2) live in qspi.xdc, the
## Ethernet (MII, eth_ref_clk) constraints in eth.xdc; both are read before
## this file, so that their generated clocks qspi_sck and eth_ref_clk are
## covered by the CLK100MHZ clock group below. The MII clocks eth_rx_clk and
## eth_tx_clk (from the PHY) are asynchronous to everything (eth.xdc).

## Board-level asynchronous I/O: no timing relation to any internal clock.
##   ck_rst      - reset button, MIG sys_rst (synchronised inside the MIG)
##   sw, btn     - slow switches/buttons, read by AXI GPIO (software polling)
##   uart_txd_in - UART RX line, 2-FF synchroniser (ASYNC_REG) in arty_vexii.v on ui_clk
##   led, uart_rxd_out - outputs with no external timing requirement
##   qspi_dq[2], qspi_dq[3] - constant 1 (WP#, HOLD#/RESET# inactive)
set_false_path -from [get_ports {ck_rst sw[*] btn[*] uart_txd_in}]
set_false_path -to   [get_ports {led[*] uart_rxd_out qspi_dq[2] qspi_dq[3]}]

## Soft reset (arty_vexii.v): GPIO channel 2 bit 3 (register on ui_clk) is
## captured by a 2-FF synchroniser (ASYNC_REG) on the 25 MHz clk_wiz output.
## Both clocks come from CLK100MHZ, but the request is a level crossing with
## no phase relation needed (and ui_clk may stop while it is being sampled):
## no timing to the first synchroniser stage. The stretched pulse srst_active
## goes, like the ck_rst port, to the MIG sys_rst (asynchronous, synchronised
## inside the MIG) and to the UART TX gate (port uart_rxd_out, false path
## above): not timed. Only the path through the MIG sys_rst pin is cut; the
## soft reset counter itself (top level, clk_25) stays timed.
## Inside the MIG, sys_rst presets the reset synchronisers of the IDELAYCTRL
## (clk_200) and of the ui_clk domain (rstdiv0); ck_rst (port) and
## srst_active (clk_25) share that preset through and_sys_rst, which
## report_cdc flags as CDC-12 (multi-clock fan-in) and CDC-10 (LUT before
## the synchroniser). Both are level resets held for >= 1.31 ms (srst_active)
## or a button press, combined by one LUT (no glitch on a single input
## change): waived. What remains is the same as for ck_rst: CDC-8 (the MIG
## synchronisers carry no ASYNC_REG) and methodology TIMING-10 (Warning).
set_false_path -to   [get_cells {srst_sync_reg[0]}]
set_false_path -from [get_cells srst_active_reg] \
    -through [get_pins u_system/system_i/mig_7series_0/sys_rst]
create_waiver -quiet -type CDC -id CDC-12 -user arty_vexii \
    -from [get_pins srst_active_reg/C] \
    -description "Soft reset srst_active (clk_25) and ck_rst share the MIG sys_rst preset, see timing.xdc"
create_waiver -quiet -type CDC -id CDC-10 -user arty_vexii \
    -from [get_pins srst_active_reg/C] \
    -description "Soft reset srst_active (clk_25) and ck_rst share the MIG sys_rst preset, see timing.xdc"

## CLK100MHZ carries two primary clocks: sys_clk_pin from the master XDC
## (create_clock -add) and the one created by the clk_wiz IP on its input.
## They are the same physical clock, so the two clock trees must never be
## timed against each other (TIMING-6 / TIMING-56 otherwise). The clk_wiz
## clock is named after the port; the generated clocks of sys_clk_pin carry
## the suffix _1. Read last, so that all generated clocks of the clk_wiz tree
## (MIG clocks, ui_clk, qspi_sck, eth_ref_clk) are part of the CLK100MHZ group.
set_clock_groups -name clk100_duplicates -physically_exclusive \
    -group [get_clocks -include_generated_clocks sys_clk_pin] \
    -group [get_clocks -include_generated_clocks CLK100MHZ]
