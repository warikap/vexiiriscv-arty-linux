## Configuration flash constraints for the AXI Quad SPI instance (standard SPI
## x1, legacy mode, STARTUPE2 use case), after PG153.
##
## NOT USED YET: enabled in E6.1; instance paths to be updated.
## Notes for E6.1:
## - add to XDC_FILES as qspi.xdc@impl, BEFORE timing.xdc (the clock group in
##   timing.xdc must see the generated clock qspi_sck);
## - the cell pattern *system_i/qspi_0 below is the instance name of the old
##   biRISC-V block design and must be changed to the new BD instance;
## - ext_spi_clk = s_axi_aclk = MIG ui_clk = 81.25 MHz (single clock domain),
##   so C_SCK_RATIO >= 4 is required (SCK <= 20.3125 MHz, as before);
## - the -edges list of qspi_sck and the multicycle values below were written
##   for C_SCK_RATIO = 2 (SCK = ext_spi_clk / 2, 40.625 MHz ext_spi_clk) and
##   must be recomputed for the chosen C_SCK_RATIO.
##
## SCK is driven by the IP into STARTUPE2/USRCCLKO and leaves the device on the
## CCLK pin. SPI mode 0: the flash samples MOSI on the SCK rising edge and
## launches MISO after the falling edge.
## Flash parameters: worst case of S25FL128S and MT25QL128 (both used on
## Arty A7 boards); board trace delays are estimates (short traces).
set qspi_cclk_delay  6.7  ;# STARTUPE2 USRCCLKO to CCLK pin, max (DS181)
set qspi_tco_max     8.0  ;# flash clock low to output valid
set qspi_tco_min     1.0  ;# flash output hold after clock low
set qspi_tsu         3.0  ;# flash data in setup to SCK rising
set qspi_th          3.0  ;# flash data in hold after SCK rising
set qspi_tdata_max   0.25
set qspi_tdata_min   0.25
set qspi_tclk_max    0.2
set qspi_tclk_min    0.2

set qspi_cell    [get_cells -hierarchical -filter {NAME =~ *system_i/qspi_0}]
set qspi_clk_pin [get_pins -of_objects $qspi_cell -filter {REF_PIN_NAME == ext_spi_clk}]
set qspi_sck_reg [get_pins -of_objects [get_cells -hierarchical -filter {NAME =~ *system_i/qspi_0/*SCK_O_reg_reg}] \
    -filter {REF_PIN_NAME == C}]
set qspi_usrcclk [get_pins -of_objects [get_cells -hierarchical -filter {NAME =~ *system_i/qspi_0/*STARTUP*_inst}] \
    -filter {REF_PIN_NAME == USRCCLKO}]
## ext_spi_clk carries ui_clk of both CLK100MHZ clock trees (see the clock
## groups in timing.xdc); SCK is derived from the clk_wiz tree (no _1 suffix),
## the duplicate tree is excluded from it by the clock groups
set qspi_clk     [get_clocks -of_objects $qspi_clk_pin -filter {NAME !~ *_1}]

## short, bounded route from the SCK register to the STARTUPE2 input
## (max only: -datapath_only already turns the hold check of this pair into a
## false path, and the route delay is part of the qspi_sck clock latency)
set_max_delay 1.5 -datapath_only -from $qspi_sck_reg -to $qspi_usrcclk

## SCK as seen at the CCLK pin: ext_spi_clk / 2 (C_SCK_RATIO = 2, see above),
## delayed by the STARTUPE2 path
create_generated_clock -name qspi_sck -source $qspi_clk_pin -master_clock $qspi_clk -add \
    -edges {3 5 7} -edge_shift [list $qspi_cclk_delay $qspi_cclk_delay $qspi_cclk_delay] \
    $qspi_usrcclk

## MISO (DQ1, and DQ0 as an input in the bidirectional IP model): launched by
## the flash after the SCK falling edge, captured by the IP on the second
## rising edge of ext_spi_clk after it
set_input_delay -clock qspi_sck -clock_fall -max \
    [expr {$qspi_tco_max + $qspi_tdata_max + $qspi_tclk_max}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_input_delay -clock qspi_sck -clock_fall -min \
    [expr {$qspi_tco_min + $qspi_tdata_min + $qspi_tclk_min}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_multicycle_path 2 -setup -from [get_clocks qspi_sck] -to $qspi_clk
set_multicycle_path 1 -hold -end -from [get_clocks qspi_sck] -to $qspi_clk

## MOSI (DQ0, and DQ1 as an output): driven by the IP on every second
## ext_spi_clk rising edge, sampled by the flash on the next SCK rising edge
set_output_delay -clock qspi_sck -max \
    [expr {$qspi_tsu + $qspi_tdata_max - $qspi_tclk_min}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_output_delay -clock qspi_sck -min \
    [expr {$qspi_tdata_min - $qspi_th - $qspi_tclk_max}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_multicycle_path 2 -setup -start -from $qspi_clk -to [get_clocks qspi_sck]
set_multicycle_path 1 -hold -from $qspi_clk -to [get_clocks qspi_sck]

## Chip select (qspi_cs): the IP changes SS only while SCK is idle, at least
## half an SCK period away from the nearest SCK edge (or under software
## control in manual slave select mode); this covers the flash tCSS/tCSH
## (<= 5 ns) by far, so the output is not timed against SCK.
set_false_path -to [get_ports qspi_cs]
