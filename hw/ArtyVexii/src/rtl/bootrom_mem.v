//-----------------------------------------------------------------
// bootrom_mem - boot ROM memory (32 KB block RAM, 8192 x 32)
//
// - Port A of the AXI BRAM controller rom_ctrl of the block design (exported
//   as the BD interface port 'rom'): byte address, one read latency cycle,
//   byte write enables. The boot ROM keeps .bss and its stack in this memory,
//   so it is writable (same behaviour as the former blk_mem_gen instance:
//   single port RAM, output latch reset by rst while en is high).
// - Initial contents: INIT_FILE ($readmemh, one 32-bit hex word per line),
//   resolved by Vivado synthesis among the project files. The Makefile
//   writes it into the project directory from hw/bootrom/bootrom.coe.
// - Lives in the top level RTL on purpose: it is synthesised globally in
//   synth_1 (no out-of-context IP run, no IP cache entry), see the Makefile.
//-----------------------------------------------------------------
`default_nettype none

module bootrom_mem
#(
     parameter INIT_FILE = "bootrom.mem"
)
(
     input  wire        clk
    ,input  wire        en
    ,input  wire        rst
    ,input  wire [ 3:0] we
    ,input  wire [14:0] addr     // byte address, bits [1:0] ignored
    ,input  wire [31:0] din
    ,output reg  [31:0] dout
);

(* ram_style = "block" *) reg [31:0] mem [0:8191];

initial $readmemh(INIT_FILE, mem);

wire [12:0] word = addr[14:2];
integer i;

// read-first: the read data of a write cycle is the old word
// (the AXI BRAM controller ignores it)
always @(posedge clk) begin
    if (en) begin
        for (i = 0; i < 4; i = i + 1)
            if (we[i])
                mem[word][i*8 +: 8] <= din[i*8 +: 8];
        if (rst)
            dout <= 32'd0;
        else
            dout <= mem[word];
    end
end

endmodule

`default_nettype wire
