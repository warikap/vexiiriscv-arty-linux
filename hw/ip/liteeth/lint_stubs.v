// Behavioural models of the Xilinx primitives used by the wrapper (BUFG)
// and the generated netlist (FDPE), for Verilator lint only (not packaged).
`timescale 1ns / 1ps

module BUFG (output wire O, input wire I);
    assign O = I;
endmodule

module FDPE #(parameter [0:0] INIT = 1'b1)
    (output reg Q, input wire C, input wire CE, input wire D, input wire PRE);
    initial Q = INIT;
    always @(posedge C or posedge PRE)
        if (PRE)
            Q <= 1'b1;
        else if (CE)
            Q <= D;
endmodule
