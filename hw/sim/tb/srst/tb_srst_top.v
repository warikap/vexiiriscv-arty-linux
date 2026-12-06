// E10.3: Verilator harness of the unmodified top level
// hw/ArtyVexii/src/rtl/arty_vexii.v (soft reset logic, LED mapping, UART TX
// gate). The block design and the Xilinx primitives are replaced by stubs
// (srst_stubs.v); the stub system_wrapper takes its outputs (ui_clk, clk_25,
// gpio2_o, init_calib_complete, uart_txd) from the inputs of this module.
`default_nettype none
module tb_srst_top
(
     input  wire       clk_25           // clk_wiz CLKOUT2 (BUFG) model
    ,input  wire       ui_clk           // MIG ui_clk model (stopped by the C++ side in reset)
    ,input  wire       ck_rst           // RESET button (active low)
    ,input  wire [3:0] gpio2_drv        // gpio_0 gpio2_io_o (GPIO2_DATA register)
    ,input  wire       calib_drv        // MIG init_calib_complete
    ,input  wire       uart_txd_drv     // AXI UART16550 sout
    ,output wire [3:0] led
    ,output wire       uart_rxd_out
    ,output wire       sys_ck_rst       // what the BD port ck_rst (MIG sys_rst) sees
    ,output wire       srst_active
    ,output wire [14:0] srst_cnt
    ,output wire [1:0] srst_sync
    ,output wire       srst_prev
);
    wire [3:0]  dq;
    wire        mdio;
    wire [15:0] ddr_dq;
    wire [1:0]  ddr_dqs_n, ddr_dqs_p;

    arty_vexii u_dut
    (
         .CLK100MHZ    (1'b0)
        ,.ck_rst       (ck_rst)
        ,.uart_rxd_out (uart_rxd_out)
        ,.uart_txd_in  (1'b1)
        ,.led          (led)
        ,.sw           (4'b0)
        ,.btn          (4'b0)
        ,.qspi_cs      ()
        ,.qspi_dq      (dq)
        ,.eth_col      (1'b0)
        ,.eth_crs      (1'b0)
        ,.eth_mdc      ()
        ,.eth_mdio     (mdio)
        ,.eth_ref_clk  ()
        ,.eth_rstn     ()
        ,.eth_rx_clk   (1'b0)
        ,.eth_rx_dv    (1'b0)
        ,.eth_rxd      (4'b0)
        ,.eth_rxerr    (1'b0)
        ,.eth_tx_clk   (1'b0)
        ,.eth_tx_en    ()
        ,.eth_txd      ()
        ,.ddr3_addr    ()
        ,.ddr3_ba      ()
        ,.ddr3_cas_n   ()
        ,.ddr3_ck_n    ()
        ,.ddr3_ck_p    ()
        ,.ddr3_cke     ()
        ,.ddr3_cs_n    ()
        ,.ddr3_dm      ()
        ,.ddr3_dq      (ddr_dq)
        ,.ddr3_dqs_n   (ddr_dqs_n)
        ,.ddr3_dqs_p   (ddr_dqs_p)
        ,.ddr3_odt     ()
        ,.ddr3_ras_n   ()
        ,.ddr3_reset_n ()
        ,.ddr3_we_n    ()
    );

    assign sys_ck_rst  = u_dut.u_system.ck_rst;
    assign srst_active = u_dut.srst_active;
    assign srst_cnt    = u_dut.srst_cnt;
    assign srst_sync   = u_dut.srst_sync;
    assign srst_prev   = u_dut.srst_prev;
endmodule
`default_nettype wire
