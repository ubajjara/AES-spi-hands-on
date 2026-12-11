module minisoc_memory(
    input logic MEM_SEL_AES,

    //Memory
    input logic [9:0] mem_i_addr,
    input logic [31:0] mem_i_data,
    input logic mem_i_wr_en,
    input logic mem_clk,


    //AES
    input logic [9:0] aes_i_addr,
    input logic [31:0] aes_i_data,
    input logic aes_i_wr_en,
    input logic aes_clk,   

    output logic [31:0] mem_o_data
);


logic [31:0] mem [1023:0];

logic        clk_m, wr;
logic [9:0]  addr;
logic [31:0] wdata;


assign clk_m = MEM_SEL_AES ? aes_clk     : mem_clk;
assign wr    = MEM_SEL_AES ? aes_i_wr_en : mem_i_wr_en;
assign addr  = MEM_SEL_AES ? aes_i_addr  : mem_i_addr;
assign wdata = MEM_SEL_AES ? aes_i_data  : mem_i_data;


always_ff @(posedge clk_m) begin
    if(wr)
        mem[addr] <= wdata;
    mem_o_data <= mem[addr];
end

endmodule