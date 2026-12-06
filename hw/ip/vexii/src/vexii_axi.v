//-----------------------------------------------------------------
// vexii_axi - Vivado IP wrapper for the VexiiRiscv SoC netlist
//
// The core (rtl/VexiiArty.v) is generated with fixed options by
// vexiiriscv.soc.litex.SocGen (see gen.args): RV32IMA + S/U + Sv32,
// I$/D$ 8 KiB 2-way, BTB + gshare + RAS, CLINT @ 0xF001_0000 and
// PLIC @ 0xF0C0_0000 inside.
// The wrapper has no parameters: nothing here is configurable.
//
// - aclk / aresetn: single clock domain. aresetn is synchronised to
//   aclk (asynchronous assertion, synchronous release, 2 FF) and
//   inverted to the active-high litex_reset of the netlist, so the
//   wrapper is safe even without proc_sys_reset in front of it.
// - m_axi_mem (AXI4, 32-bit, ID 4): mBus, cacheable DDR region
//   0x8000_0000..0x8FFF_FFFF, 64-byte cache lines = 16-beat INCR
//   bursts. The netlist ID is 8 bits wide but only [1:0] is used,
//   so it is cut to 4 bits (MIG C_S_AXI_ID_WIDTH = 4); response IDs
//   are zero-extended back. Signals the netlist does not generate
//   (LOCK, CACHE, PROT, QOS, REGION) are constants. mBus_awallStrb
//   (sideband hint) is not exported.
// - m_axi_periph (AXI4-Lite, 32-bit): pBus, boot ROM and peripherals
//   (0x0000_0000 and 0x9000_0000..0x9FFF_FFFF).
// - irq[31:1]: active-high level interrupts, irq[n] is PLIC source n
//   (PLIC source 0 does not exist, port bit 0 is tied to 0). Sources
//   on level gateways (PlicGatewayActiveHigh) are ignored between claim
//   and complete, so a pulse arriving then is lost (shown by
//   'make -C hw/sim test-plic-lite'): the interface declares
//   SENSITIVITY LEVEL_HIGH (e.g. AXI UART16550 ip2intc_irpt).
// - irq_edge[31:1]: rising edge interrupts, irq_edge[n] is PLIC source n.
//   Only the sources listed in gen.args (--plic-edge-sources, patch
//   0001-plic-edge-sources) have rising edge gateways, which remember an
//   edge that arrives between claim and complete and raise it again after
//   the completion (e.g. AXI Ethernet Lite ip2intc_irpt, a one cycle
//   pulse). The interface declares SENSITIVITY EDGE_RISING.
//   Both ports are ORed per bit into the PLIC sources; the block design
//   hook (bd/bd.tcl) checks that every driven bit of irq is a level
//   source on a level gateway and every driven bit of irq_edge an edge
//   source on an edge gateway (IP parameter PLIC_EDGE_SOURCES, taken from
//   the SocGen command line in rtl/VexiiArty.gen.txt when packaging).
// - The debug[7:0] output of the netlist is left unconnected.
//-----------------------------------------------------------------
`timescale 1ns / 1ps
`default_nettype none

module vexii_axi
(
    // Clock / reset / interrupts
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME aclk, ASSOCIATED_BUSIF m_axi_mem:m_axi_periph, ASSOCIATED_RESET aresetn" *)
     input  wire        aclk
    ,(* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME aresetn, POLARITY ACTIVE_LOW" *)
     input  wire        aresetn
    ,(* X_INTERFACE_INFO = "xilinx.com:signal:interrupt:1.0 irq INTERRUPT" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME irq, SENSITIVITY LEVEL_HIGH" *)
     input  wire [31:1] irq
    ,(* X_INTERFACE_INFO = "xilinx.com:signal:interrupt:1.0 irq_edge INTERRUPT" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME irq_edge, SENSITIVITY EDGE_RISING" *)
     input  wire [31:1] irq_edge

    // Memory master (AXI4) -> MIG
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWID" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME m_axi_mem, PROTOCOL AXI4, READ_WRITE_MODE READ_WRITE, DATA_WIDTH 32, ADDR_WIDTH 32, ID_WIDTH 4, MAX_BURST_LENGTH 16, HAS_BURST 1, HAS_LOCK 0, HAS_CACHE 1, HAS_PROT 1, HAS_QOS 0, HAS_REGION 0, HAS_WSTRB 1, HAS_BRESP 1, HAS_RRESP 1, AWUSER_WIDTH 0, ARUSER_WIDTH 0, WUSER_WIDTH 0, RUSER_WIDTH 0, BUSER_WIDTH 0" *)
     output wire [ 3:0] m_axi_mem_awid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWADDR" *)
     output wire [31:0] m_axi_mem_awaddr
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWLEN" *)
     output wire [ 7:0] m_axi_mem_awlen
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWSIZE" *)
     output wire [ 2:0] m_axi_mem_awsize
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWBURST" *)
     output wire [ 1:0] m_axi_mem_awburst
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWLOCK" *)
     output wire        m_axi_mem_awlock
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWCACHE" *)
     output wire [ 3:0] m_axi_mem_awcache
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWPROT" *)
     output wire [ 2:0] m_axi_mem_awprot
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWQOS" *)
     output wire [ 3:0] m_axi_mem_awqos
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWREGION" *)
     output wire [ 3:0] m_axi_mem_awregion
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWVALID" *)
     output wire        m_axi_mem_awvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem AWREADY" *)
     input  wire        m_axi_mem_awready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem WDATA" *)
     output wire [31:0] m_axi_mem_wdata
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem WSTRB" *)
     output wire [ 3:0] m_axi_mem_wstrb
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem WLAST" *)
     output wire        m_axi_mem_wlast
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem WVALID" *)
     output wire        m_axi_mem_wvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem WREADY" *)
     input  wire        m_axi_mem_wready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem BID" *)
     input  wire [ 3:0] m_axi_mem_bid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem BRESP" *)
     input  wire [ 1:0] m_axi_mem_bresp
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem BVALID" *)
     input  wire        m_axi_mem_bvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem BREADY" *)
     output wire        m_axi_mem_bready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARID" *)
     output wire [ 3:0] m_axi_mem_arid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARADDR" *)
     output wire [31:0] m_axi_mem_araddr
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARLEN" *)
     output wire [ 7:0] m_axi_mem_arlen
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARSIZE" *)
     output wire [ 2:0] m_axi_mem_arsize
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARBURST" *)
     output wire [ 1:0] m_axi_mem_arburst
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARLOCK" *)
     output wire        m_axi_mem_arlock
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARCACHE" *)
     output wire [ 3:0] m_axi_mem_arcache
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARPROT" *)
     output wire [ 2:0] m_axi_mem_arprot
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARQOS" *)
     output wire [ 3:0] m_axi_mem_arqos
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARREGION" *)
     output wire [ 3:0] m_axi_mem_arregion
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARVALID" *)
     output wire        m_axi_mem_arvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem ARREADY" *)
     input  wire        m_axi_mem_arready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem RID" *)
     input  wire [ 3:0] m_axi_mem_rid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem RDATA" *)
     input  wire [31:0] m_axi_mem_rdata
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem RRESP" *)
     input  wire [ 1:0] m_axi_mem_rresp
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem RLAST" *)
     input  wire        m_axi_mem_rlast
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem RVALID" *)
     input  wire        m_axi_mem_rvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_mem RREADY" *)
     output wire        m_axi_mem_rready

    // Peripheral master (AXI4-Lite) -> boot ROM, UART, QSPI, GPIO
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph AWADDR" *)
     (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME m_axi_periph, PROTOCOL AXI4LITE, READ_WRITE_MODE READ_WRITE, DATA_WIDTH 32, ADDR_WIDTH 32, ID_WIDTH 0, HAS_PROT 1, HAS_WSTRB 1, HAS_BRESP 1, HAS_RRESP 1" *)
     output wire [31:0] m_axi_periph_awaddr
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph AWPROT" *)
     output wire [ 2:0] m_axi_periph_awprot
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph AWVALID" *)
     output wire        m_axi_periph_awvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph AWREADY" *)
     input  wire        m_axi_periph_awready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph WDATA" *)
     output wire [31:0] m_axi_periph_wdata
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph WSTRB" *)
     output wire [ 3:0] m_axi_periph_wstrb
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph WVALID" *)
     output wire        m_axi_periph_wvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph WREADY" *)
     input  wire        m_axi_periph_wready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph BRESP" *)
     input  wire [ 1:0] m_axi_periph_bresp
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph BVALID" *)
     input  wire        m_axi_periph_bvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph BREADY" *)
     output wire        m_axi_periph_bready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph ARADDR" *)
     output wire [31:0] m_axi_periph_araddr
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph ARPROT" *)
     output wire [ 2:0] m_axi_periph_arprot
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph ARVALID" *)
     output wire        m_axi_periph_arvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph ARREADY" *)
     input  wire        m_axi_periph_arready
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph RDATA" *)
     input  wire [31:0] m_axi_periph_rdata
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph RRESP" *)
     input  wire [ 1:0] m_axi_periph_rresp
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph RVALID" *)
     input  wire        m_axi_periph_rvalid
    ,(* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 m_axi_periph RREADY" *)
     output wire        m_axi_periph_rready
);

//-----------------------------------------------------------------
// Reset synchroniser: async assert, sync release (2 FF)
//-----------------------------------------------------------------
(* ASYNC_REG = "TRUE" *) reg [1:0] rst_sync_q;

always @(posedge aclk or negedge aresetn)
    if (!aresetn)
        rst_sync_q <= 2'b11;
    else
        rst_sync_q <= {rst_sync_q[0], 1'b0};

wire litex_reset = rst_sync_q[1];

//-----------------------------------------------------------------
// Constant AXI4 attributes not generated by the netlist
//-----------------------------------------------------------------
localparam [3:0] AXI_CACHE  = 4'b0011; // normal non-cacheable bufferable
localparam [2:0] AXI_PROT   = 3'b000;  // unprivileged, secure, data
localparam [3:0] AXI_QOS    = 4'b0000;
localparam [3:0] AXI_REGION = 4'b0000;

assign m_axi_mem_awlock   = 1'b0;
assign m_axi_mem_awcache  = AXI_CACHE;
assign m_axi_mem_awprot   = AXI_PROT;
assign m_axi_mem_awqos    = AXI_QOS;
assign m_axi_mem_awregion = AXI_REGION;
assign m_axi_mem_arlock   = 1'b0;
assign m_axi_mem_arcache  = AXI_CACHE;
assign m_axi_mem_arprot   = AXI_PROT;
assign m_axi_mem_arqos    = AXI_QOS;
assign m_axi_mem_arregion = AXI_REGION;

//-----------------------------------------------------------------
// mBus ID: 8 bits in the netlist, only [1:0] used -> 4 bits on AXI
//-----------------------------------------------------------------
wire [7:0] mbus_awid;
wire [7:0] mbus_arid;

assign m_axi_mem_awid = mbus_awid[3:0];
assign m_axi_mem_arid = mbus_arid[3:0];

// Outputs of the netlist that are intentionally not exported
wire       mbus_awallstrb;
wire [7:0] core_debug;

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, mbus_awid[7:4], mbus_arid[7:4], mbus_awallstrb, core_debug};
/* verilator lint_on UNUSEDSIGNAL */

//-----------------------------------------------------------------
// Core
//-----------------------------------------------------------------
VexiiArty u_core
(
     .litex_clk                          (aclk)
    ,.litex_reset                        (litex_reset)
    ,.peripheral_externalInterrupts_port ({irq | irq_edge, 1'b0})

    ,.mBus_awvalid   (m_axi_mem_awvalid)
    ,.mBus_awready   (m_axi_mem_awready)
    ,.mBus_awaddr    (m_axi_mem_awaddr)
    ,.mBus_awid      (mbus_awid)
    ,.mBus_awlen     (m_axi_mem_awlen)
    ,.mBus_awsize    (m_axi_mem_awsize)
    ,.mBus_awburst   (m_axi_mem_awburst)
    ,.mBus_awallStrb (mbus_awallstrb)
    ,.mBus_wvalid    (m_axi_mem_wvalid)
    ,.mBus_wready    (m_axi_mem_wready)
    ,.mBus_wdata     (m_axi_mem_wdata)
    ,.mBus_wstrb     (m_axi_mem_wstrb)
    ,.mBus_wlast     (m_axi_mem_wlast)
    ,.mBus_bvalid    (m_axi_mem_bvalid)
    ,.mBus_bready    (m_axi_mem_bready)
    ,.mBus_bid       ({4'b0000, m_axi_mem_bid})
    ,.mBus_bresp     (m_axi_mem_bresp)
    ,.mBus_arvalid   (m_axi_mem_arvalid)
    ,.mBus_arready   (m_axi_mem_arready)
    ,.mBus_araddr    (m_axi_mem_araddr)
    ,.mBus_arid      (mbus_arid)
    ,.mBus_arlen     (m_axi_mem_arlen)
    ,.mBus_arsize    (m_axi_mem_arsize)
    ,.mBus_arburst   (m_axi_mem_arburst)
    ,.mBus_rvalid    (m_axi_mem_rvalid)
    ,.mBus_rready    (m_axi_mem_rready)
    ,.mBus_rdata     (m_axi_mem_rdata)
    ,.mBus_rid       ({4'b0000, m_axi_mem_rid})
    ,.mBus_rresp     (m_axi_mem_rresp)
    ,.mBus_rlast     (m_axi_mem_rlast)

    ,.pBus_awvalid   (m_axi_periph_awvalid)
    ,.pBus_awready   (m_axi_periph_awready)
    ,.pBus_awaddr    (m_axi_periph_awaddr)
    ,.pBus_awprot    (m_axi_periph_awprot)
    ,.pBus_wvalid    (m_axi_periph_wvalid)
    ,.pBus_wready    (m_axi_periph_wready)
    ,.pBus_wdata     (m_axi_periph_wdata)
    ,.pBus_wstrb     (m_axi_periph_wstrb)
    ,.pBus_bvalid    (m_axi_periph_bvalid)
    ,.pBus_bready    (m_axi_periph_bready)
    ,.pBus_bresp     (m_axi_periph_bresp)
    ,.pBus_arvalid   (m_axi_periph_arvalid)
    ,.pBus_arready   (m_axi_periph_arready)
    ,.pBus_araddr    (m_axi_periph_araddr)
    ,.pBus_arprot    (m_axi_periph_arprot)
    ,.pBus_rvalid    (m_axi_periph_rvalid)
    ,.pBus_rready    (m_axi_periph_rready)
    ,.pBus_rdata     (m_axi_periph_rdata)
    ,.pBus_rresp     (m_axi_periph_rresp)

    ,.debug          (core_debug)
);

endmodule

`default_nettype wire
