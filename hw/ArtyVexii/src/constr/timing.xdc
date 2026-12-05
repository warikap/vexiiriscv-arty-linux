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
