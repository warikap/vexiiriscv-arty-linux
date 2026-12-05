## Configuration flash constraints for the AXI Quad SPI instance qspi_0
## (standard SPI x1, legacy mode, STARTUPE2 inside the IP), after PG153.
## Used in implementation only and read BEFORE timing.xdc
## (XDC_FILES ... qspi.xdc@impl timing.xdc@impl): the clock group in
## timing.xdc (-include_generated_clocks CLK100MHZ) must see the generated
## clock qspi_sck created here.
##
## Clocks: s_axi_aclk = ext_spi_clk = MIG ui_clk (81.25 MHz, T = 12.308 ns),
## the single clock domain of the SoC. C_SCK_RATIO = 4:
## SCK = ext_spi_clk / 4 = 20.3125 MHz (49.23 ns), within the S25FL128S
## READ (0x03) limit of 50 MHz and the same SCK as on the biRISC-V board.
##
## SCK is the register SCK_O_reg (clocked by ext_spi_clk), driven into
## STARTUPE2/USRCCLKO and out on the CCLK pin. SPI mode 0: the flash samples
## MOSI on the SCK rising edge and launches MISO after the falling edge.
##
## Cycle relations of the IP for C_SCK_RATIO = 4 (axi_quad_spi v3.2,
## qspi_mode_0_module, OTHER_RATIO_GENERATE / RATIO_OF_4_GENERATE), with t = 0
## at the ext_spi_clk edge where SCK_O_reg rises:
##   - SCK_O_reg: rises at 0, falls at 2T, rises at 4T (toggles every 2 T);
##   - MOSI (Serial_Dout, no output register): changes at 2T, together with
##     the SCK falling edge, and is sampled by the flash at the next SCK
##     rising edge (4T + CCLK delay);
##   - MISO: the pin is sampled by the IO1_I_REG flip-flop at 4T (the edge
##     where SCK_O_reg rises again; sck_rising_edge then shifts this sample
##     into the receive register at 5T); the bit was launched by the flash
##     after the SCK falling edge at 2T (+ CCLK delay).
##
## Flash and board parameters: values of the biRISC-V project, unchanged
## (they do not depend on the SCK ratio):
##   - CCLK delay 6.7 ns: STARTUPE2 USRCCLKO to CCLK pin, max (DS181); used
##     for both corners (no min value given). Both directions keep a large
##     margin, so a smaller real delay does not break hold;
##   - tCO / output hold, tSU / tH: worst case of S25FL128S and MT25QL128
##     (both parts are fitted on Arty A7 boards; 'make flash-id' identifies
##     the one on this board), rounded to whole nanoseconds;
##   - board traces: short, 0.25 ns data and 0.2 ns clock (estimates).
set qspi_cclk_delay  6.7  ;# STARTUPE2 USRCCLKO to CCLK pin, max (DS181)
set qspi_tco_max     8.0  ;# flash clock low to output valid
set qspi_tco_min     1.0  ;# flash output hold after clock low
set qspi_tsu         3.0  ;# flash data in setup to SCK rising
set qspi_th          3.0  ;# flash data in hold after SCK rising
set qspi_tdata_max   0.25
set qspi_tdata_min   0.25
set qspi_tclk_max    0.2
set qspi_tclk_min    0.2

## instance of the IP in the top level (arty_vexii/u_system = system_wrapper,
## system_i = block design 'system')
set qspi_cell    [get_cells u_system/system_i/qspi_0]
set qspi_clk_pin [get_pins -of_objects $qspi_cell -filter {REF_PIN_NAME == ext_spi_clk}]
set qspi_sck_reg [get_pins -of_objects [get_cells -hierarchical -filter {NAME =~ u_system/system_i/qspi_0/*SCK_O_reg_reg}] \
    -filter {REF_PIN_NAME == C}]
set qspi_usrcclk [get_pins -of_objects [get_cells -hierarchical -filter {NAME =~ u_system/system_i/qspi_0/*STARTUP*_inst}] \
    -filter {REF_PIN_NAME == USRCCLKO}]
## ext_spi_clk carries ui_clk (clk_pll_i) of both CLK100MHZ clock trees (see
## the clock groups in timing.xdc); SCK is derived from the clk_wiz tree (no
## _1 suffix), the duplicate tree is excluded from it by the clock groups
set qspi_clk     [get_clocks -of_objects $qspi_clk_pin -filter {NAME !~ *_1}]

## short, bounded route from the SCK register to the STARTUPE2 input
## (max only: -datapath_only already turns the hold check of this pair into a
## false path, and the route delay is part of the qspi_sck clock latency)
set_max_delay 1.5 -datapath_only -from $qspi_sck_reg -to $qspi_usrcclk

## SCK as seen at the CCLK pin: ext_spi_clk / 4 (C_SCK_RATIO = 4), rising
## edge at master edge 1 (t = 0), falling at edge 5 (2T), next rising edge at
## edge 9 (4T); every edge delayed by the STARTUPE2 path
create_generated_clock -name qspi_sck -source $qspi_clk_pin -master_clock $qspi_clk -add \
    -edges {1 5 9} -edge_shift [list $qspi_cclk_delay $qspi_cclk_delay $qspi_cclk_delay] \
    $qspi_usrcclk

## MISO (DQ1, and DQ0 as an input in the bidirectional IP model): launched by
## the flash after the SCK falling edge (2T + CCLK delay), sampled at 4T.
## Default setup capture is the next ext_spi_clk edge (3T, T - CCLK delay
## after the launch); -setup 2 moves it to 4T (2T - CCLK delay = 17.9 ns),
## -hold 1 keeps the hold check at the launching edge.
set_input_delay -clock qspi_sck -clock_fall -max \
    [expr {$qspi_tco_max + $qspi_tdata_max + $qspi_tclk_max}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_input_delay -clock qspi_sck -clock_fall -min \
    [expr {$qspi_tco_min + $qspi_tdata_min + $qspi_tclk_min}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_multicycle_path 2 -setup -from [get_clocks qspi_sck] -to $qspi_clk
set_multicycle_path 1 -hold -end -from [get_clocks qspi_sck] -to $qspi_clk

## MOSI (DQ0, and DQ1 as an output): changes at 2T, sampled by the flash at
## 4T + CCLK delay. Default setup launch is the last ext_spi_clk edge before
## the SCK rising edge (4T, relation = CCLK delay only); -setup -start 3 moves
## the launch back by two ext_spi_clk periods to 2T (2T + CCLK delay =
## 31.3 ns). -hold -start 2 moves the hold launch to 5T (CCLK delay - T =
## -5.6 ns before the SCK edge; the next real change is at 6T, so this is
## conservative by one ext_spi_clk period).
set_output_delay -clock qspi_sck -max \
    [expr {$qspi_tsu + $qspi_tdata_max - $qspi_tclk_min}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_output_delay -clock qspi_sck -min \
    [expr {$qspi_tdata_min - $qspi_th - $qspi_tclk_max}] [get_ports {qspi_dq[0] qspi_dq[1]}]
set_multicycle_path 3 -setup -start -from $qspi_clk -to [get_clocks qspi_sck]
set_multicycle_path 2 -hold -start -from $qspi_clk -to [get_clocks qspi_sck]

## Chip select (qspi_cs): the IP changes SS only while SCK is idle, at least
## half an SCK period (24.6 ns) away from the nearest SCK edge (or under
## software control in manual slave select mode); this covers the flash
## tCSS/tCSH (<= 5 ns) by far, so the output is not timed against SCK.
set_false_path -to [get_ports qspi_cs]
