// minisoc_spi_regs -- banco de registradores e status (Block Guide, secao 6). Tudo em clk (always-on).
// Recebe o quadro e o toggle do minisoc_spi_slave (dominio spi_sclk), sincroniza o toggle,
// decodifica {RWb, ADDR, RSV, DATA} e escreve/le os registradores.
//  - RWb = 0: escrita. RWb = 1: pedido de leitura, que carrega rdata_o com o registrador de ADDR.

module minisoc_spi_regs #(
  parameter logic [31:0] VERSION = 32'h0001_0000      // v1.0.0 [A confirmar]
) (
  input  logic         clk_i,
  input  logic         rst_n_i,

  // do minisoc_spi_slave (dominio spi_sclk)
  input  logic [39:0]  frame_i,
  input  logic         frame_tog_i,
  output logic [31:0]  rdata_o,

  // configuracao
  output logic [127:0] cfg_key_o,
  output logic [127:0] cfg_iv_o,
  output logic [63:0]  cfg_counter_o,
  output logic [31:0]  cfg_num_blocks_o,
  output logic [2:0]   cfg_mode_o,
  output logic         cfg_decrypt_o,
  output logic         aes_start_o,     // pulso de 1 ciclo de clk_i
  output logic         mem_sel_aes_o,
  output logic         pll_enable_o,
  output logic [1:0]   pll_div_sel_o,

  // status (dominio clk_i)
  input  logic         sts_busy_i,
  input  logic         sts_done_i,
  input  logic         sts_error_i,
  input  logic [8:0]   sts_blocks_done_i,
  input  logic         pll_locked_i
);

  localparam logic [5:0] ADDR_NOP = 6'h3F;

  // cruzamento spi_sclk -> clk (toggle)
  logic        tog_s1_q, tog_s2_q, tog_s3_q;
  logic        frame_pulse, frame_vld_q;
  logic [39:0] frame_q;

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      tog_s1_q    <= 1'b0;
      tog_s2_q    <= 1'b0;
      tog_s3_q    <= 1'b0;
      frame_q     <= '0;
      frame_vld_q <= 1'b0;
    end else begin
      tog_s1_q    <= frame_tog_i;
      tog_s2_q    <= tog_s1_q;
      tog_s3_q    <= tog_s2_q;
      frame_vld_q <= frame_pulse;
      if (frame_pulse) frame_q <= frame_i;
    end
  end

  assign frame_pulse = tog_s2_q ^ tog_s3_q;

  wire        f_rwb  = frame_q[39];
  wire [5:0]  f_addr = frame_q[38:33];
  // frame_q[32] (RSV) e ignorado
  wire [31:0] f_data = frame_q[31:0];

  // registradores
  logic [127:0] key_q, iv_q;
  logic [63:0]  ctr_q;
  logic [31:0]  nblk_q;
  logic [2:0]   mode_q;
  logic         dec_q, start_q, mem_sel_q, pll_en_q;
  logic [1:0]   div_q;
  logic [31:0]  rdata_q;

  logic [31:0]  rd_mux;

  always_comb begin
    case (f_addr)
      6'h00, 6'h01, 6'h02, 6'h03: rd_mux = key_q[127 - 32*f_addr[1:0] -: 32];
      6'h04, 6'h05, 6'h06, 6'h07: rd_mux = iv_q[127 - 32*f_addr[1:0] -: 32];
      6'h08:   rd_mux = ctr_q[63:32];
      6'h09:   rd_mux = ctr_q[31:0];
      6'h0A:   rd_mux = nblk_q;
      6'h0B:   rd_mux = {27'b0, mode_q, dec_q, 1'b0};                       // START le 0
      6'h0C:   rd_mux = {20'b0, sts_blocks_done_i, sts_error_i, sts_done_i, sts_busy_i};
      6'h0D:   rd_mux = VERSION;
      6'h0E:   rd_mux = {28'b0, div_q, pll_en_q, mem_sel_q};
      6'h0F:   rd_mux = {31'b0, pll_locked_i};
      default: rd_mux = 32'h0;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      key_q     <= '0;
      iv_q      <= '0;
      ctr_q     <= '0;
      nblk_q    <= '0;
      mode_q    <= '0;
      dec_q     <= 1'b0;
      start_q   <= 1'b0;
      mem_sel_q <= 1'b0;
      pll_en_q  <= 1'b0;
      div_q     <= 2'b00;
      rdata_q   <= '0;
    end else begin
      start_q <= 1'b0;

      if (frame_vld_q && f_addr != ADDR_NOP) begin
        if (f_rwb) begin
          rdata_q <= rd_mux;
        end else begin
          case (f_addr)
            6'h00, 6'h01, 6'h02, 6'h03: key_q[127 - 32*f_addr[1:0] -: 32] <= f_data;
            6'h04, 6'h05, 6'h06, 6'h07: iv_q[127 - 32*f_addr[1:0] -: 32]  <= f_data;
            6'h08: ctr_q[63:32] <= f_data;
            6'h09: ctr_q[31:0]  <= f_data;
            6'h0A: nblk_q       <= f_data;
            6'h0B: begin
              mode_q  <= f_data[4:2];
              dec_q   <= f_data[1];
              start_q <= f_data[0];
            end
            6'h0E: begin
              mem_sel_q <= f_data[0];
              pll_en_q  <= f_data[1];
              div_q     <= f_data[3:2];
            end
            default: ;     // 0x0C, 0x0D, 0x0F (somente leitura) e enderecos nao mapeados
          endcase
        end
      end
    end
  end

  assign rdata_o          = rdata_q;
  assign cfg_key_o        = key_q;
  assign cfg_iv_o         = iv_q;
  assign cfg_counter_o    = ctr_q;
  assign cfg_num_blocks_o = nblk_q;
  assign cfg_mode_o       = mode_q;
  assign cfg_decrypt_o    = dec_q;
  assign aes_start_o      = start_q;
  assign mem_sel_aes_o    = mem_sel_q;
  assign pll_enable_o     = pll_en_q;
  assign pll_div_sel_o    = div_q;

endmodule
