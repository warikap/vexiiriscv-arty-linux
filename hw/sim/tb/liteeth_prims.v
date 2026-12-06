// Behavioural models of the Xilinx primitives instantiated by the LiteEth
// IP (wrapper: BUFG, netlist: FDPE) for the Verilator testbench
// tb_liteeth.cpp. Written for the simulation only (independent of the
// lint stubs of hw/ip/liteeth).
`timescale 1ns / 1ps

module BUFG (output wire O, input wire I);
    assign O = I;
endmodule

// D flip-flop with clock enable and asynchronous preset (UG953 FDPE)
module FDPE #(parameter [0:0] INIT = 1'b1, parameter [0:0] IS_C_INVERTED = 1'b0,
              parameter [0:0] IS_D_INVERTED = 1'b0, parameter [0:0] IS_PRE_INVERTED = 1'b0)
    (output reg Q, input wire C, input wire CE, input wire D, input wire PRE);
    initial Q = INIT;
    always @(posedge C or posedge PRE)
        if (PRE)
            Q <= 1'b1;
        else if (CE)
            Q <= D;
endmodule
