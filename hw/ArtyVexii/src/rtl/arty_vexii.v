//-----------------------------------------------------------------
// arty_vexii - top level of the VexiiRiscv SoC on the Digilent Arty A7-35
//
// - Block design 'system' (src/bd/system.tcl): clk_wiz (200 MHz MIG system
//   clock), MIG DDR3, VexiiRiscv (vexii_axi), boot ROM controller, AXI UART16550
//   (modem and user ports disabled in the IP, tied inactive inside), GPIO,
//   AXI Quad SPI, AXI Ethernet Lite.
//   Single clock domain: everything runs on the MIG ui_clk (81.25 MHz).
// - Boot ROM memory (bootrom_mem, 32 KB BRAM) sits here, on the BD port 'rom'
//   (BRAM port A of rom_ctrl): synthesised globally in synth_1, so a changed
//   image can never come from a stale out-of-context IP run or the IP cache.
// - LEDs: led[0] = DDR3 calibration done (init_calib_complete),
//   led[3:1] = AXI GPIO channel 2 outputs; sw[3:0] = GPIO channel 1 inputs.
// - Configuration flash: AXI Quad SPI qspi_0 (0x93000000, standard SPI x1,
//   legacy mode). SCK goes through the STARTUPE2 primitive inside the IP to
//   the CCLK pin (no qspi_sck port); chip select and DQ0/DQ1 are buffered
//   here, DQ2/DQ3 (WP#/HOLD#) are driven high (inactive).
// - UART RX (uart_txd_in) is asynchronous to ui_clk: it passes a 2-FF
//   synchroniser (ASYNC_REG) clocked by ui_clk, exported by the BD, before
//   it reaches the AXI UART16550 (whose start bit detection uses its first
//   internal sampling FF directly).
// - Ethernet: AXI Ethernet Lite eth_0 (0x95000000) on the TI DP83848J PHY
//   (MII, 100 Mbit/s, MDIO). The MII clocks eth_tx_clk/eth_rx_clk (25 MHz)
//   come from the PHY and enter the IP directly (IBUF + BUFG inside the IP,
//   clock domain crossing to ui_clk inside the IP). The MDIO tri-state buffer
//   is in the BD wrapper. eth_rstn is the IP's phy_rst_n output, i.e. the
//   peripheral reset (peripheral_aresetn): the PHY is held in reset from the
//   end of the configuration until the DDR3 calibration is done, and again on
//   every ck_rst. The PHY's 25 MHz reference clock (clk_wiz CLKOUT2, BUFG) is
//   forwarded to the eth_ref_clk pin through an ODDR; nothing else uses it.
//   Its interrupt (ip2intc_irpt, a one cycle pulse) is PLIC source 3 on the
//   rising edge port irq_edge of the CPU (edge gateway, gen.args
//   --plic-edge-sources=3); the UART interrupt is level source 1 on irq.
// - UART TX (uart_rxd_out) is forced high (idle) while the SoC clock is not
//   running or the SoC is in reset: the transmit register of the AXI UART16550
//   has no power-up value (INIT 0 after configuration) and a synchronous
//   reset on ui_clk, and ui_clk is stopped while the MIG PLL is held in reset
//   (before clk_wiz locks and while ck_rst is low). Without the gate the line
//   is low after configuration until the first ui_clk edges, and it keeps
//   whatever level it had while ck_rst is low, which the host receives as a
//   0x00 byte (framing error / break).
// - Port names follow src/constr/Arty-A7-35-Master.xdc; the DDR3 pins are
//   constrained by the MIG IP itself.
// - Every port constrained in the master XDC exists here, so that the XDC
//   applies without "No ports matched" critical warnings:
//     btn[3:0]  - not used yet (inputs left unconnected)
//-----------------------------------------------------------------
`default_nettype none

module arty_vexii
(
    // 100 MHz oscillator, reset button (active low, "RESET" next to the USB port)
     input  wire        CLK100MHZ
    ,input  wire        ck_rst

    // USB-UART (FTDI): names seen from the host side
    ,output wire        uart_rxd_out
    ,input  wire        uart_txd_in

    // user I/O
    ,output wire [ 3:0] led
    ,input  wire [ 3:0] sw
    ,input  wire [ 3:0] btn

    // QSPI configuration flash (SCK = CCLK through STARTUPE2)
    ,output wire        qspi_cs
    ,inout  wire [ 3:0] qspi_dq

    // Ethernet PHY (TI DP83848J, MII)
    ,input  wire        eth_col
    ,input  wire        eth_crs
    ,output wire        eth_mdc
    ,inout  wire        eth_mdio
    ,output wire        eth_ref_clk
    ,output wire        eth_rstn
    ,input  wire        eth_rx_clk
    ,input  wire        eth_rx_dv
    ,input  wire [ 3:0] eth_rxd
    ,input  wire        eth_rxerr
    ,input  wire        eth_tx_clk
    ,output wire        eth_tx_en
    ,output wire [ 3:0] eth_txd

    // DDR3L (MT41K128M16, bank 34)
    ,output wire [13:0] ddr3_addr
    ,output wire [ 2:0] ddr3_ba
    ,output wire        ddr3_cas_n
    ,output wire [ 0:0] ddr3_ck_n
    ,output wire [ 0:0] ddr3_ck_p
    ,output wire [ 0:0] ddr3_cke
    ,output wire [ 0:0] ddr3_cs_n
    ,output wire [ 1:0] ddr3_dm
    ,inout  wire [15:0] ddr3_dq
    ,inout  wire [ 1:0] ddr3_dqs_n
    ,inout  wire [ 1:0] ddr3_dqs_p
    ,output wire [ 0:0] ddr3_odt
    ,output wire        ddr3_ras_n
    ,output wire        ddr3_reset_n
    ,output wire        ddr3_we_n
);

// QSPI flash, standard SPI x1: DQ0 = MOSI, DQ1 = MISO (both bidirectional at
// the IP, as for dual/quad modes)
wire qspi_io0_i, qspi_io0_o, qspi_io0_t;
wire qspi_io1_i, qspi_io1_o, qspi_io1_t;
wire qspi_ss_o, qspi_ss_t;

IOBUF u_qspi_dq0 (.I(qspi_io0_o), .T(qspi_io0_t), .O(qspi_io0_i), .IO(qspi_dq[0]));
IOBUF u_qspi_dq1 (.I(qspi_io1_o), .T(qspi_io1_t), .O(qspi_io1_i), .IO(qspi_dq[1]));

// write protect and hold inactive (WP# = 1, HOLD#/RESET# = 1); driven through
// IOBUFs with the output always enabled, since the ports are bidirectional
// (a plain assignment to an inout port gives an output-only buffer, HPDR-1)
IOBUF u_qspi_dq2 (.I(1'b1), .T(1'b0), .O(), .IO(qspi_dq[2]));
IOBUF u_qspi_dq3 (.I(1'b1), .T(1'b0), .O(), .IO(qspi_dq[3]));

// chip select: a released select (master disabled) is driven high, so the
// flash stays deselected; the IP reads its own select back on ss_i
wire qspi_cs_int = qspi_ss_t | qspi_ss_o;
assign qspi_cs = qspi_cs_int;

// DDR3 calibration status on LED0 (the CPU reset is also held until
// calibration completes, see the BD)
wire init_calib_complete;
wire [2:0] gpio_led;

// MIG ui_clk (81.25 MHz), the single clock domain of the SoC
wire ui_clk;

// UART RX synchroniser: 2 FF, no reset, power-up value 1 (UART idle level)
(* ASYNC_REG = "TRUE" *) reg [1:0] uart_rx_sync = 2'b11;

always @(posedge ui_clk)
    uart_rx_sync <= {uart_rx_sync[0], uart_txd_in};

assign led = {gpio_led, init_calib_complete};

// UART TX idle (high) while the SoC is not running: ck_rst low (MIG PLL and
// therefore ui_clk stopped, transmit register frozen) or DDR3 calibration
// not done yet (covers the time after configuration, when the transmit
// register still holds its INIT value 0 and ui_clk does not run yet;
// init_calib_complete is a MIG register with INIT 0). The reset release
// (end of calibration) comes 16 ui_clk cycles before the CPU leaves reset,
// so no character of the boot ROM is affected.
wire uart_txd;
assign uart_rxd_out = uart_txd | ~ck_rst | ~init_calib_complete;

// PHY reference clock: 25 MHz from clk_wiz (global clock buffer) forwarded
// to the pin through an output DDR register (D1 = 1, D2 = 0), the 7-series
// way of driving a clock off chip
wire eth_ref_clk_25;

ODDR #(
     .DDR_CLK_EDGE ("SAME_EDGE")
    ,.INIT         (1'b0)
    ,.SRTYPE       ("SYNC")
) u_eth_ref_clk (
     .Q  (eth_ref_clk)
    ,.C  (eth_ref_clk_25)
    ,.CE (1'b1)
    ,.D1 (1'b1)
    ,.D2 (1'b0)
    ,.R  (1'b0)
    ,.S  (1'b0)
);

// boot ROM memory on BRAM port A of the BD's rom_ctrl
wire        rom_clk;
wire        rom_en;
wire        rom_rst;
wire [ 3:0] rom_we;
wire [14:0] rom_addr;
wire [31:0] rom_din;
wire [31:0] rom_dout;

bootrom_mem u_rom
(
     .clk  (rom_clk)
    ,.en   (rom_en)
    ,.rst  (rom_rst)
    ,.we   (rom_we)
    ,.addr (rom_addr)
    ,.din  (rom_din)
    ,.dout (rom_dout)
);

system_wrapper u_system
(
     .CLK100MHZ           (CLK100MHZ)
    ,.ck_rst              (ck_rst)

    ,.uart_txd            (uart_txd)
    ,.uart_rxd            (uart_rx_sync[1])
    ,.ui_clk              (ui_clk)

    ,.gpio_led            (gpio_led)
    ,.sw                  (sw)
    ,.init_calib_complete (init_calib_complete)

    ,.qspi_io0_i          (qspi_io0_i)
    ,.qspi_io0_o          (qspi_io0_o)
    ,.qspi_io0_t          (qspi_io0_t)
    ,.qspi_io1_i          (qspi_io1_i)
    ,.qspi_io1_o          (qspi_io1_o)
    ,.qspi_io1_t          (qspi_io1_t)
    ,.qspi_ss_i           (qspi_cs_int)
    ,.qspi_ss_o           (qspi_ss_o)
    ,.qspi_ss_t           (qspi_ss_t)

    ,.eth_ref_clk_25      (eth_ref_clk_25)
    ,.MII_col             (eth_col)
    ,.MII_crs             (eth_crs)
    ,.MII_rst_n           (eth_rstn)
    ,.MII_rx_clk          (eth_rx_clk)
    ,.MII_rx_dv           (eth_rx_dv)
    ,.MII_rx_er           (eth_rxerr)
    ,.MII_rxd             (eth_rxd)
    ,.MII_tx_clk          (eth_tx_clk)
    ,.MII_tx_en           (eth_tx_en)
    ,.MII_txd             (eth_txd)
    ,.MDIO_mdc            (eth_mdc)
    ,.MDIO_mdio_io        (eth_mdio)

    ,.rom_clk             (rom_clk)
    ,.rom_en              (rom_en)
    ,.rom_rst             (rom_rst)
    ,.rom_we              (rom_we)
    ,.rom_addr            (rom_addr)
    ,.rom_din             (rom_din)
    ,.rom_dout            (rom_dout)

    ,.DDR3_addr           (ddr3_addr)
    ,.DDR3_ba             (ddr3_ba)
    ,.DDR3_cas_n          (ddr3_cas_n)
    ,.DDR3_ck_n           (ddr3_ck_n)
    ,.DDR3_ck_p           (ddr3_ck_p)
    ,.DDR3_cke            (ddr3_cke)
    ,.DDR3_cs_n           (ddr3_cs_n)
    ,.DDR3_dm             (ddr3_dm)
    ,.DDR3_dq             (ddr3_dq)
    ,.DDR3_dqs_n          (ddr3_dqs_n)
    ,.DDR3_dqs_p          (ddr3_dqs_p)
    ,.DDR3_odt            (ddr3_odt)
    ,.DDR3_ras_n          (ddr3_ras_n)
    ,.DDR3_reset_n        (ddr3_reset_n)
    ,.DDR3_we_n           (ddr3_we_n)
);

endmodule

`default_nettype wire
