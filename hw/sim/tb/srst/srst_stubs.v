// E10.3: stubs for the arty_vexii top level harness (tb_srst_top.v).
// Only what the soft reset logic needs is modelled; everything else is tied off.
`default_nettype none

module system_wrapper
(
     input  wire        CLK100MHZ
    ,input  wire        ck_rst
    ,output wire        uart_txd
    ,input  wire        uart_rxd
    ,output wire        ui_clk
    ,output wire [3:0]  gpio2_o
    ,input  wire [3:0]  sw
    ,output wire        init_calib_complete
    ,input  wire        qspi_io0_i
    ,output wire        qspi_io0_o
    ,output wire        qspi_io0_t
    ,input  wire        qspi_io1_i
    ,output wire        qspi_io1_o
    ,output wire        qspi_io1_t
    ,input  wire        qspi_ss_i
    ,output wire        qspi_ss_o
    ,output wire        qspi_ss_t
    ,output wire        eth_ref_clk_25
    ,input  wire        MII_col
    ,input  wire        MII_crs
    ,output wire        MII_rst_n
    ,input  wire        MII_rx_clk
    ,input  wire        MII_rx_dv
    ,input  wire        MII_rx_er
    ,input  wire [3:0]  MII_rxd
    ,input  wire        MII_tx_clk
    ,output wire        MII_tx_en
    ,output wire [3:0]  MII_txd
    ,output wire        MDIO_mdc
    ,inout  wire        MDIO_mdio_io
    ,output wire        rom_clk
    ,output wire        rom_en
    ,output wire        rom_rst
    ,output wire [3:0]  rom_we
    ,output wire [14:0] rom_addr
    ,output wire [31:0] rom_din
    ,input  wire [31:0] rom_dout
    ,output wire [13:0] DDR3_addr
    ,output wire [2:0]  DDR3_ba
    ,output wire        DDR3_cas_n
    ,output wire [0:0]  DDR3_ck_n
    ,output wire [0:0]  DDR3_ck_p
    ,output wire [0:0]  DDR3_cke
    ,output wire [0:0]  DDR3_cs_n
    ,output wire [1:0]  DDR3_dm
    ,inout  wire [15:0] DDR3_dq
    ,inout  wire [1:0]  DDR3_dqs_n
    ,inout  wire [1:0]  DDR3_dqs_p
    ,output wire [0:0]  DDR3_odt
    ,output wire        DDR3_ras_n
    ,output wire        DDR3_reset_n
    ,output wire        DDR3_we_n
);
    // driven by the C++ testbench through the harness inputs
    assign ui_clk              = tb_srst_top.ui_clk;
    assign eth_ref_clk_25      = tb_srst_top.clk_25;
    assign gpio2_o             = tb_srst_top.gpio2_drv;
    assign init_calib_complete = tb_srst_top.calib_drv;
    assign uart_txd            = tb_srst_top.uart_txd_drv;

    assign {qspi_io0_o, qspi_io0_t, qspi_io1_o, qspi_io1_t, qspi_ss_o, qspi_ss_t} = 6'b010101;
    assign {MII_rst_n, MII_tx_en, MII_txd, MDIO_mdc} = 7'b0;
    assign {rom_clk, rom_en, rom_rst, rom_we, rom_addr, rom_din} = 54'b0;
    assign {DDR3_addr, DDR3_ba, DDR3_cas_n, DDR3_ck_n, DDR3_ck_p, DDR3_cke, DDR3_cs_n,
            DDR3_dm, DDR3_odt, DDR3_ras_n, DDR3_reset_n, DDR3_we_n} = 28'b0;
endmodule

module IOBUF (input wire I, input wire T, output wire O, inout wire IO);
    assign O = I;
endmodule

module ODDR #(parameter DDR_CLK_EDGE = "SAME_EDGE", parameter INIT = 1'b0, parameter SRTYPE = "SYNC")
    (output wire Q, input wire C, input wire CE, input wire D1, input wire D2, input wire R, input wire S);
    assign Q = 1'b0;
endmodule

module bootrom_mem (input wire clk, input wire en, input wire rst, input wire [3:0] we,
                    input wire [14:0] addr, input wire [31:0] din, output wire [31:0] dout);
    assign dout = 32'b0;
endmodule

`default_nettype wire
