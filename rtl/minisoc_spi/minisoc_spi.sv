// minisoc_spi -- SPI front-end, banco de registradores e status (Block Guide, secoes 5 e 6).
//
// Modulo de ligacao: mesmas portas de antes, so instancia
//   u_slave : minisoc_spi_slave (protocolo SPI, dominio spi_sclk)
//   u_regs  : minisoc_spi_regs  (decodificacao, registradores e status, dominio clk)
// A fronteira entre os dois e o cruzamento spi_sclk -> clk: frame + toggle (slave -> regs) e
// rdata (regs -> slave, quasi-estatico).
module minisoc_spi #(
  parameter logic [31:0] VERSION = 32'h0001_0000     
) (
  input  logic         clk_i,           // 2 GHz, always-on
  input  logic         rst_n_i,         // reset do dominio de controle (rst_ctrl_n)

  input  logic         spi_sclk_i,
  input  logic         spi_cs_n_i,
  input  logic         spi_mosi_i,
  output logic         spi_miso_o,

  // configuracao (dominio clk_i; quasi-estatica para o sys_clk)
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

  logic [39:0] frame;
  logic        frame_tog;
  logic [31:0] rdata;

  minisoc_spi_slave u_slave (
    .rst_n_i     (rst_n_i),
    .spi_sclk_i  (spi_sclk_i),
    .spi_cs_n_i  (spi_cs_n_i),
    .spi_mosi_i  (spi_mosi_i),
    .spi_miso_o  (spi_miso_o),
    .frame_o     (frame),
    .frame_tog_o (frame_tog),
    .rdata_i     (rdata)
  );

  minisoc_spi_regs #(.VERSION(VERSION)) u_regs (
    .clk_i             (clk_i),
    .rst_n_i           (rst_n_i),
    .frame_i           (frame),
    .frame_tog_i       (frame_tog),
    .rdata_o           (rdata),
    .cfg_key_o         (cfg_key_o),
    .cfg_iv_o          (cfg_iv_o),
    .cfg_counter_o     (cfg_counter_o),
    .cfg_num_blocks_o  (cfg_num_blocks_o),
    .cfg_mode_o        (cfg_mode_o),
    .cfg_decrypt_o     (cfg_decrypt_o),
    .aes_start_o       (aes_start_o),
    .mem_sel_aes_o     (mem_sel_aes_o),
    .pll_enable_o      (pll_enable_o),
    .pll_div_sel_o     (pll_div_sel_o),
    .sts_busy_i        (sts_busy_i),
    .sts_done_i        (sts_done_i),
    .sts_error_i       (sts_error_i),
    .sts_blocks_done_i (sts_blocks_done_i),
    .pll_locked_i      (pll_locked_i)
  );

endmodule
