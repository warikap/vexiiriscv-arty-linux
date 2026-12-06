// Memory primitives for the SpinalHDL-generated VexiiRiscv netlist.
//
// SocGen enables SpinalHDL standard memory blackboxing, so the generated
// netlist (rtl/VexiiArty.v) instantiates Ram_1w_1rs and Ram_1w_1ra without
// defining them. These are vendor-neutral behavioural implementations
// (same ports and generics as spinal.core.MemBlackBox) that Vivado infers
// as block RAM with byte-write enables (Ram_1w_1rs) and distributed RAM
// with asynchronous read (Ram_1w_1ra).

`timescale 1ns / 1ps
`default_nettype none

// Two modules in one file, named after the SpinalHDL blackboxes.
/* verilator lint_off DECLFILENAME */

// One write port, one synchronous read port (read latency 1).
// Used by the LSU L1 data bank (byte-masked writes).
module Ram_1w_1rs #(
    // Generics not used here are kept to match the blackbox interface
    /* verilator lint_off UNUSEDPARAM */
    parameter integer wordCount      = 0,
    parameter integer wordWidth      = 0,
    parameter         clockCrossing  = 1'b0,
    parameter         technology     = "auto",
    parameter         readUnderWrite = "dontCare",
    parameter integer wrAddressWidth = 0,
    parameter integer wrDataWidth    = 0,
    parameter integer wrMaskWidth    = 0,
    parameter         wrMaskEnable   = 1'b0,
    parameter integer rdAddressWidth = 0,
    parameter integer rdDataWidth    = 0,
    parameter integer rdLatency      = 1    // only 1 is supported
    /* verilator lint_on UNUSEDPARAM */
) (
    input  wire                      wr_clk,
    input  wire                      wr_en,
    input  wire [wrMaskWidth-1:0]    wr_mask,
    input  wire [wrAddressWidth-1:0] wr_addr,
    input  wire [wrDataWidth-1:0]    wr_data,
    input  wire                      rd_clk,
    input  wire                      rd_en,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire                      rd_dataEn,  // unused (rdLatency = 1)
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [rdAddressWidth-1:0] rd_addr,
    output wire [rdDataWidth-1:0]    rd_data
);
    localparam integer COL_WIDTH = wrDataWidth / wrMaskWidth;

    reg [wrDataWidth-1:0] ram_block [0:wordCount-1];
    reg [rdDataWidth-1:0] ram_rd_data;
    integer i;

    always @(posedge wr_clk) begin
        if (wr_en) begin
            for (i = 0; i < wrMaskWidth; i = i + 1) begin
                if (wr_mask[i] || !wrMaskEnable)
                    ram_block[wr_addr][i*COL_WIDTH +: COL_WIDTH] <= wr_data[i*COL_WIDTH +: COL_WIDTH];
            end
        end
    end

    always @(posedge rd_clk) begin
        if (rd_en)
            ram_rd_data <= ram_block[rd_addr];
    end

    assign rd_data = ram_rd_data;
endmodule

// One write port, one asynchronous read port.
// Used by the MMU translation storages (TLBs), the RAS stack, small context
// buffers and, with --regfile-async, the integer register file.
// The memory is forced into distributed RAM (LUTRAM): the read address of
// some users (register file) comes straight from a register, and without
// the attribute Vivado absorbs that register into a block RAM. A block RAM
// returns old/undefined data when the write and the registered read hit the
// same address in one cycle, while the asynchronous read returns the new
// data (Synth 8-6430). The memory is named ram_1ra so that the synthesis
// gate of hw/ArtyVexii (scripts/synth_check.sh) can find it in the reports.
module Ram_1w_1ra #(
    // Generics not used here are kept to match the blackbox interface
    /* verilator lint_off UNUSEDPARAM */
    parameter integer wordCount      = 0,
    parameter integer wordWidth      = 0,
    parameter         technology     = "auto",
    parameter         readUnderWrite = "dontCare",
    parameter integer wrAddressWidth = 0,
    parameter integer wrDataWidth    = 0,
    parameter integer wrMaskWidth    = 0,
    parameter         wrMaskEnable   = 1'b0,
    parameter integer rdAddressWidth = 0,
    parameter integer rdDataWidth    = 0
    /* verilator lint_on UNUSEDPARAM */
) (
    input  wire                      clk,
    input  wire                      wr_en,
    input  wire [wrMaskWidth-1:0]    wr_mask,
    input  wire [wrAddressWidth-1:0] wr_addr,
    input  wire [wrDataWidth-1:0]    wr_data,
    input  wire [rdAddressWidth-1:0] rd_addr,
    output wire [rdDataWidth-1:0]    rd_data
);
    localparam integer COL_WIDTH = wrDataWidth / wrMaskWidth;

    (* ram_style = "distributed" *)
    reg [wrDataWidth-1:0] ram_1ra [0:wordCount-1];
    integer i;

    always @(posedge clk) begin
        if (wr_en) begin
            for (i = 0; i < wrMaskWidth; i = i + 1) begin
                if (wr_mask[i] || !wrMaskEnable)
                    ram_1ra[wr_addr][i*COL_WIDTH +: COL_WIDTH] <= wr_data[i*COL_WIDTH +: COL_WIDTH];
            end
        end
    end

    assign rd_data = ram_1ra[rd_addr];
endmodule

`default_nettype wire
