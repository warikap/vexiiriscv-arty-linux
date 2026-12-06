//-----------------------------------------------------------------
// liteeth_axi - Vivado IP wrapper for the LiteEth MAC + MII PHY netlist
//
// The core (rtl/liteeth_core.v) is generated with fixed options by the
// LiteEth standalone generator from liteeth.yml: MII PHY, MAC with
// SRAM slot buffers (no DMA), 32-bit CSRs, native AXI4-Lite slave,
// system clock 81.25 MHz. The wrapper has no parameters.
//
// - aclk / aresetn: system clock domain (MIG ui_clk). aresetn passes a
//   2 FF synchroniser on aclk (synchronous assertion and release; aresetn
//   must therefore be held for at least 3 aclk cycles, as proc_sys_reset
//   does) and drives the active-high sys_reset of the core.
// - s_axi (AXI4-Lite, 32-bit data, 16-bit address = 64 KiB window):
//     0x0000-0x7FFF  CSR space of the core (core 0x0_0000-0x0_7FFF)
//       0x0800  ethphy CSRs (crg_reset, mdio_w, mdio_r)      "mdio"
//       0x1000  ethmac CSRs (sram_writer_*, sram_reader_*)   "mac"
//     0x8000-0xFFFF  ethmac slot buffers (core 0x1_0000-0x1_7FFF)
//       0x8000  RX slots, then TX slots (nrxslots/ntxslots x 2048 B)  "buffer"
//   i.e. core address = {15'b0, addr[15], 1'b0, addr[14:0]}. Accesses to
//   unmapped core addresses end with SLVERR after the core's bus timeout
//   (1024 cycles). AWPROT/ARPROT are not used by the core.
// - irq: interrupt of the core's EventManager, active-high level:
//   (RX slot available: level of the RX status FIFO | TX done: sticky
//   pending bit) AND enable, held until the driver clears ev_pending.
//   The interface declares SENSITIVITY LEVEL_HIGH.
// - MII (TI DP83848J, 100 Mbit/s): mii_tx_clk and mii_rx_clk (25 MHz,
//   from the PHY) each drive a BUFG here and clock the core's eth_tx /
//   eth_rx domains; the crossings to aclk are inside the core (async
//   FIFOs with gray pointers, pulse and reset synchronisers, see
//   doc/E9.1.md). mii_txd/mii_tx_en are registers on mii_tx_clk,
//   mii_rxd/mii_rx_dv are registered on mii_rx_clk. mii_rx_er, mii_col
//   and mii_crs are not used by the core (kept for the MII interface).
//   phy_rst_n (MII RST_N): low while the core is in reset, then 256
//   aclk cycles (3.2 us) after the reset release, and while the
//   ethphy crg_reset CSR is set.
// - MDIO: bit-banged by software through the ethphy mdio_w/mdio_r CSRs
//   (mdc, output enable, output data / input data, the input passes a
//   2 FF synchroniser on aclk); the tri-state buffer is outside the IP
//   (mdio_t = 1: input).
//-----------------------------------------------------------------
`timescale 1ns / 1ps
`default_nettype none

module liteeth_axi
(
    // Clock / reset / interrupt
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME aclk, ASSOCIATED_BUSIF s_axi, ASSOCIATED_RESET aresetn" *)
     input  wire        aclk
    ,(* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME aresetn, POLARITY ACTIVE_LOW" *)
     input  wire        aresetn
    ,(* X_INTERFACE_INFO = "xilinx.com:signal:interrupt:1.0 irq INTERRUPT" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME irq, SENSITIVITY LEVEL_HIGH" *)
     output wire        irq

    // Register / buffer slave (AXI4-Lite)
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWADDR" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME s_axi, PROTOCOL AXI4LITE, READ_WRITE_MODE READ_WRITE, DATA_WIDTH 32, ADDR_WIDTH 16, HAS_PROT 0, HAS_WSTRB 1, HAS_BRESP 1, HAS_RRESP 1, MAX_BURST_LENGTH 1, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 1, SUPPORTS_NARROW_BURST 0" *)
     input  wire [15:0] s_axi_awaddr
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWVALID" *)
     input  wire        s_axi_awvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWREADY" *)
     output wire        s_axi_awready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WDATA" *)
     input  wire [31:0] s_axi_wdata
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WSTRB" *)
     input  wire [ 3:0] s_axi_wstrb
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WVALID" *)
     input  wire        s_axi_wvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WREADY" *)
     output wire        s_axi_wready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BRESP" *)
     output wire [ 1:0] s_axi_bresp
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BVALID" *)
     output wire        s_axi_bvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BREADY" *)
     input  wire        s_axi_bready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARADDR" *)
     input  wire [15:0] s_axi_araddr
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARVALID" *)
     input  wire        s_axi_arvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARREADY" *)
     output wire        s_axi_arready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RDATA" *)
     output wire [31:0] s_axi_rdata
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RRESP" *)
     output wire [ 1:0] s_axi_rresp
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RVALID" *)
     output wire        s_axi_rvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RREADY" *)
     input  wire        s_axi_rready

    // MII to the PHY (same interface as AXI Ethernet Lite: MII / MDIO)
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII TX_CLK" *)
     input  wire        mii_tx_clk
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII TXD" *)
     output wire [ 3:0] mii_txd
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII TX_EN" *)
     output wire        mii_tx_en
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII RX_CLK" *)
     input  wire        mii_rx_clk
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII RXD" *)
     input  wire [ 3:0] mii_rxd
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII RX_DV" *)
     input  wire        mii_rx_dv
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII RX_ER" *)
     input  wire        mii_rx_er
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII COL" *)
     input  wire        mii_col
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII CRS" *)
     input  wire        mii_crs
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mii:1.0 MII RST_N" *)
     output wire        phy_rst_n
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mdio:1.0 MDIO MDC" *)
     output wire        mdc
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mdio:1.0 MDIO MDIO_I" *)
     input  wire        mdio_i
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mdio:1.0 MDIO MDIO_O" *)
     output wire        mdio_o
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:mdio:1.0 MDIO MDIO_T" *)
     output wire        mdio_t
);

//-----------------------------------------------------------------
// Reset synchroniser: 2 FF, synchronous assertion and release. The
// core resets synchronously (it registers sys_reset once more); no
// asynchronous set here, since this reset reaches the enables of the
// slot block RAMs (DRC REQP-1840 for asynchronously reset drivers).
//-----------------------------------------------------------------
(* ASYNC_REG = "TRUE" *) reg [1:0] rst_sync_q = 2'b11;

always @(posedge aclk)
    rst_sync_q <= {rst_sync_q[0], ~aresetn};

wire sys_reset = rst_sync_q[1];

//-----------------------------------------------------------------
// MII clocks: global buffers (the core uses them as plain clocks)
//-----------------------------------------------------------------
wire eth_tx_clk;
wire eth_rx_clk;

BUFG u_bufg_tx (.I(mii_tx_clk), .O(eth_tx_clk));
BUFG u_bufg_rx (.I(mii_rx_clk), .O(eth_rx_clk));

//-----------------------------------------------------------------
// Address map: 64 KiB window -> core CSR (0x0_0000) / ethmac (0x1_0000)
//-----------------------------------------------------------------
wire [31:0] core_awaddr = {15'd0, s_axi_awaddr[15], 1'b0, s_axi_awaddr[14:0]};
wire [31:0] core_araddr = {15'd0, s_axi_araddr[15], 1'b0, s_axi_araddr[14:0]};

wire mdio_oe;
assign mdio_t = ~mdio_oe;

//-----------------------------------------------------------------
// Core
//-----------------------------------------------------------------
liteeth_core u_core
(
     .sys_clock     (aclk)
    ,.sys_reset     (sys_reset)
    ,.interrupt     (irq)

    ,.bus_awaddr    (core_awaddr)
    ,.bus_awprot    (3'd0)
    ,.bus_awvalid   (s_axi_awvalid)
    ,.bus_awready   (s_axi_awready)
    ,.bus_wdata     (s_axi_wdata)
    ,.bus_wstrb     (s_axi_wstrb)
    ,.bus_wvalid    (s_axi_wvalid)
    ,.bus_wready    (s_axi_wready)
    ,.bus_bresp     (s_axi_bresp)
    ,.bus_bvalid    (s_axi_bvalid)
    ,.bus_bready    (s_axi_bready)
    ,.bus_araddr    (core_araddr)
    ,.bus_arprot    (3'd0)
    ,.bus_arvalid   (s_axi_arvalid)
    ,.bus_arready   (s_axi_arready)
    ,.bus_rdata     (s_axi_rdata)
    ,.bus_rresp     (s_axi_rresp)
    ,.bus_rvalid    (s_axi_rvalid)
    ,.bus_rready    (s_axi_rready)

    ,.mii_clocks_tx (eth_tx_clk)
    ,.mii_clocks_rx (eth_rx_clk)
    ,.mii_tx_data   (mii_txd)
    ,.mii_tx_en     (mii_tx_en)
    ,.mii_rx_data   (mii_rxd)
    ,.mii_rx_dv     (mii_rx_dv)
    ,.mii_rx_er     (mii_rx_er)
    ,.mii_col       (mii_col)
    ,.mii_crs       (mii_crs)
    ,.mii_rst_n     (phy_rst_n)
    ,.mii_mdc       (mdc)
    ,.mii_mdio_i    (mdio_i)
    ,.mii_mdio_o    (mdio_o)
    ,.mii_mdio_oe   (mdio_oe)
);

endmodule

`default_nettype wire
