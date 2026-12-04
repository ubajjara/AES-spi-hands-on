// Recebe quadros de 40 bits {RWb, ADDR[5:0], RSV, DATA[31:0]} em SPI Mode 0 (MOSI amostrado na
// subida, MISO atualizado na descida, MSB-first).
//   frame_o     : o quadro completo (estavel ate o proximo quadro)


module minisoc_spi_slave (
  input  logic        rst_n_i,
  input  logic        spi_sclk_i,
  input  logic        spi_cs_n_i,
  input  logic        spi_mosi_i,
  output logic        spi_miso_o,

  output logic [39:0] frame_o,        // quadro recebido 
  output logic        frame_tog_o,    // toggle: inverte a cada quadro completo
  input  logic [31:0] rdata_i         // valor a devolver no quadro NOP 
);

  localparam logic [5:0] ADDR_NOP = 6'h3F;

  logic [39:0] rx_shift_q;
  logic [5:0]  bit_cnt_q;             // bordas de subida ja vistas no quadro (0..40)
  logic        nop_q;                 // o quadro em curso tem ADDR = 0x3F
  logic        miso_q;
  logic [31:0] rd_sh;

  // contador e deslocador: zerados enquanto cs_n = 1
  always_ff @(posedge spi_sclk_i or posedge spi_cs_n_i or negedge rst_n_i) begin
    if (!rst_n_i || spi_cs_n_i) begin
      bit_cnt_q  <= '0;
      rx_shift_q <= '0;
      nop_q      <= 1'b0;
    end else if (bit_cnt_q < 6'd40) begin
      rx_shift_q <= {rx_shift_q[38:0], spi_mosi_i};
      bit_cnt_q  <= bit_cnt_q + 6'd1;
      if (bit_cnt_q == 6'd7) nop_q <= (rx_shift_q[5:0] == ADDR_NOP);   // ADDR do quadro
    end
  end


  // 40a borda de subida: quadro estavel e toggle invertido
  always_ff @(posedge spi_sclk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      frame_o     <= '0;
      frame_tog_o <= 1'b0;
    end else if (!spi_cs_n_i && bit_cnt_q == 6'd39) begin
      frame_o     <= {rx_shift_q[38:0], spi_mosi_i};
      frame_tog_o <= ~frame_tog_o;
    end
  end


  // subida e o de indice c; o DATA ocupa os indices 8..39.
  assign rd_sh = rdata_i >> (6'd39 - bit_cnt_q);     // 0 para c < 8 e c = 40

  always_ff @(negedge spi_sclk_i or posedge spi_cs_n_i or negedge rst_n_i) begin
    if (!rst_n_i || spi_cs_n_i) miso_q <= 1'b0;
    else                        miso_q <= nop_q & rd_sh[0];
  end

  assign spi_miso_o = miso_q;

endmodule
