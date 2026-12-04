//-----------------------------------------------------------------
// arty_vexii - top level of the VexiiRiscv SoC on the Digilent Arty A7-35
//
// - Block design 'system' (src/bd/system.tcl): clk_wiz (200 MHz MIG system
//   clock), MIG DDR3, VexiiRiscv (vexii_axi), boot ROM controller, AXI UART16550
//   (modem and user ports disabled in the IP, tied inactive inside), GPIO.
//   Single clock domain: everything runs on the MIG ui_clk (81.25 MHz).
// - Boot ROM memory (bootrom_mem, 32 KB BRAM) sits here, on the BD port 'rom'
//   (BRAM port A of rom_ctrl): synthesised globally in synth_1, so a changed
//   image can never come from a stale out-of-context IP run or the IP cache.
// - LEDs: led[0] = DDR3 calibration done (init_calib_complete),
//   led[3:1] = AXI GPIO channel 2 outputs; sw[3:0] = GPIO channel 1 inputs.
// - Configuration flash: no controller yet (AXI Quad SPI comes in E6). The
//   flash is kept deselected (CS# = 1), DQ0/DQ1 are released (IOBUF in
//   high impedance), DQ2/DQ3 (WP#/HOLD#) are driven high (inactive). SCK is
//   the CCLK pin (STARTUPE2, not a user port).
// - UART RX (uart_txd_in) is asynchronous to ui_clk: it passes a 2-FF
//   synchroniser (ASYNC_REG) clocked by ui_clk, exported by the BD, before
//   it reaches the AXI UART16550 (whose start bit detection uses its first
//   internal sampling FF directly).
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

// QSPI flash, inactive until the controller is added (E6)
// - chip select high: the flash stays deselected and ignores DQ
// - DQ0/DQ1 (MOSI/MISO in standard SPI x1) released: IOBUF with the output
//   disabled, same buffer structure as with the controller later
// - write protect and hold inactive (WP# = 1, HOLD#/RESET# = 1), driven through
//   IOBUFs with the output always enabled, since the ports are bidirectional
//   (a plain assignment to an inout port gives an output-only buffer, HPDR-1)
assign qspi_cs = 1'b1;

IOBUF u_qspi_dq0 (.I(1'b0), .T(1'b1), .O(), .IO(qspi_dq[0]));
IOBUF u_qspi_dq1 (.I(1'b0), .T(1'b1), .O(), .IO(qspi_dq[1]));
IOBUF u_qspi_dq2 (.I(1'b1), .T(1'b0), .O(), .IO(qspi_dq[2]));
IOBUF u_qspi_dq3 (.I(1'b1), .T(1'b0), .O(), .IO(qspi_dq[3]));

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

    ,.uart_txd            (uart_rxd_out)
    ,.uart_rxd            (uart_rx_sync[1])
    ,.ui_clk              (ui_clk)

    ,.gpio_led            (gpio_led)
    ,.sw                  (sw)
    ,.init_calib_complete (init_calib_complete)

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
