`timescale 1ns/1ps
//  A. todos os registradores R/W: escrever e ler de volta (2 padroes cada)
//  B. registradores R (0x0C, 0x0D, 0x0F) nao mudam com escrita
//  C. PLL trava nos 4 divisores (passos 8 e 9 do modelo de programacao)
module tb_minisoc_week5;

  localparam real SCLK_HALF = 20.0;                 // 25 MHz
  localparam logic [31:0] VERSION = 32'h0001_0000;

  // ---------------------------------------------------------------- clock, reset, DUTs
  logic clk = 1'b0;
  always #0.25 clk = ~clk;                          // 2 GHz

  logic rst_n;
  logic spi_sclk = 1'b0, spi_cs_n = 1'b1, spi_mosi = 1'b0;
  wire  spi_miso;
  wire [127:0] cfg_key, cfg_iv;
  wire [63:0]  cfg_counter;
  wire [31:0]  cfg_num_blocks;
  wire [2:0]   cfg_mode;
  wire         cfg_decrypt, aes_start, mem_sel_aes, pll_enable, pll_locked, sys_clk;
  wire [1:0]   pll_div_sel;

  // status que o AES entregaria (aqui o testbench escolhe os valores)
  logic       sts_busy = 1'b1, sts_done = 1'b0, sts_error = 1'b1;
  logic [8:0] sts_blocks = 9'h155;

  minisoc_spi #(.VERSION(VERSION)) dut_spi (
    .clk_i(clk), .rst_n_i(rst_n),
    .spi_sclk_i(spi_sclk), .spi_cs_n_i(spi_cs_n), .spi_mosi_i(spi_mosi), .spi_miso_o(spi_miso),
    .cfg_key_o(cfg_key), .cfg_iv_o(cfg_iv), .cfg_counter_o(cfg_counter),
    .cfg_num_blocks_o(cfg_num_blocks), .cfg_mode_o(cfg_mode), .cfg_decrypt_o(cfg_decrypt),
    .aes_start_o(aes_start), .mem_sel_aes_o(mem_sel_aes),
    .pll_enable_o(pll_enable), .pll_div_sel_o(pll_div_sel),
    .sts_busy_i(sts_busy), .sts_done_i(sts_done), .sts_error_i(sts_error),
    .sts_blocks_done_i(sts_blocks), .pll_locked_i(pll_locked)
  );

  minisoc_pll_mock dut_pll (
    .clk_i(clk), .rst_n_i(rst_n), .enable_i(pll_enable), .div_sel_i(pll_div_sel),
    .locked_o(pll_locked), .sys_clk_o(sys_clk)
  );


                                           
    initial begin
      $fsdbDumpfile("waves.fsdb");
      $fsdbDumpvars(1, tb_minisoc_week5);                  // sinais do testbench
      $fsdbDumpvars(0, tb_minisoc_week5.dut_spi);          // tudo do SPI
    end

  // ---------------------------------------------------------------- conferencia
  int errors = 0;
  int checks = 0;

  task automatic check(input string what, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("  [ERRO] %-30s obtido %08h, esperado %08h", what, got, exp);
    end
  endtask

  initial begin
    #2_000_000;
    $display("TEST RESULT: FAIL (timeout)");
    $fatal(1, "timeout");
  end

  // ---------------------------------------------------------------- mestre SPI (Mode 0, MSB-first)
  // Um pacote de 40 bits: o mestre poe o bit no MOSI, sobe sclk (o escravo amostra o MOSI
  // e o mestre amostra o MISO) e desce sclk (o escravo troca o MISO).
  task automatic spi_frame(input logic [39:0] tx, output logic [39:0] rx);
    spi_cs_n = 1'b0;
    #(SCLK_HALF);
    for (int i = 0; i < 40; i++) begin
      spi_mosi = tx[39 - i];
      #(SCLK_HALF);
      spi_sclk = 1'b1;
      rx[39 - i] = spi_miso;
      #(SCLK_HALF);
      spi_sclk = 1'b0;
    end
    #(SCLK_HALF);
    spi_cs_n = 1'b1;
    #20;
  endtask

  // escrita: 1 pacote {RWb=0, ADDR, RSV=0, DATA}
  task automatic spi_write(input logic [5:0] addr, input logic [31:0] data);
    logic [39:0] rx;
    spi_frame({1'b0, addr, 1'b0, data}, rx);
  endtask

  // leitura: pacote 1 pede o endereco (RWb=1); pacote 2 e o NOP (0x3F) e devolve o valor
  task automatic spi_read(input logic [5:0] addr, output logic [31:0] data);
    logic [39:0] rx;
    spi_frame({1'b1, addr, 1'b0, 32'h0}, rx);
    spi_frame({1'b0, 6'h3F, 1'b0, 32'h0}, rx);
    data = rx[31:0];
  endtask

  task automatic expect_read(input string what, input logic [5:0] addr, input logic [31:0] exp);
    logic [31:0] v;
    spi_read(addr, v);
    check(what, v, exp);
  endtask

  // periodo medio de sys_clk (4 periodos)
  task automatic measure_period(output real period);
    realtime t0, t1;
    @(posedge sys_clk); t0 = $realtime;
    repeat (4) @(posedge sys_clk);
    t1 = $realtime;
    period = (t1 - t0) / 4.0;
  endtask

  // ---------------------------------------------------------------- cenarios
  logic [31:0] pat [0:14];
  logic [31:0] mask [0:14];
  logic [31:0] v;

  initial begin
    rst_n = 1'b0;
    repeat (8) @(posedge clk);
    rst_n = 1'b1;
    repeat (8) @(posedge clk);

    // ---- A. registradores R/W (0x00..0x0B e 0x0E), padrao e complemento
    $display("[A] Escrita e leitura dos registradores R/W");
    for (int a = 0; a <= 'h0E; a++) mask[a] = 32'hFFFF_FFFF;
    mask['h0B] = 32'h0000_001E;      // START nao e armazenado: so MODE[4:2] e DECRYPT[1]
    mask['h0E] = 32'h0000_000D;      // PLL_ENABLE (bit 1) fica 0 aqui; e testado em C
    for (int pass = 0; pass < 2; pass++) begin
      for (int a = 0; a <= 'h0E; a++) begin
        if (a != 'h0C && a != 'h0D) begin
          pat[a] = (pass == 0) ? $urandom : ~pat[a];
          if (a == 'h0B) pat[a] = pat[a] & ~32'h1;      // sem START
          if (a == 'h0E) pat[a] = pat[a] & ~32'h2;      // sem PLL_ENABLE
          spi_write(a[5:0], pat[a]);
        end
      end
      for (int a = 0; a <= 'h0E; a++) begin
        if (a != 'h0C && a != 'h0D)
          expect_read($sformatf("0x%02h passe %0d", a, pass), a[5:0], pat[a] & mask[a]);
      end
    end
    // as saidas cfg_* tem o mesmo valor escrito
    check("cfg_key[127:96]",  cfg_key[127:96],  pat[0]);
    check("cfg_key[31:0]",    cfg_key[31:0],    pat[3]);
    check("cfg_iv[127:96]",   cfg_iv[127:96],   pat[4]);
    check("cfg_iv[31:0]",     cfg_iv[31:0],     pat[7]);
    check("cfg_counter",      cfg_counter[63:32] ^ cfg_counter[31:0], pat[8] ^ pat[9]);
    check("cfg_num_blocks",   cfg_num_blocks,   pat[10]);

    // ---- B. registradores somente leitura
    $display("[B] Registradores R nao mudam com escrita");
    expect_read("AES_STATUS", 6'h0C, {20'b0, 9'h155, 1'b1, 1'b0, 1'b1});
    spi_write(6'h0C, 32'hFFFF_FFFF);
    spi_write(6'h0D, 32'hFFFF_FFFF);
    spi_write(6'h0F, 32'hFFFF_FFFF);
    expect_read("AES_STATUS apos escrita",    6'h0C, {20'b0, 9'h155, 1'b1, 1'b0, 1'b1});
    expect_read("VERSION apos escrita",       6'h0D, VERSION);
    expect_read("SYSTEM_STATUS apos escrita", 6'h0F, 32'h0);
    expect_read("NUM_BLOCKS intacto",         6'h0A, pat[10]);   // a escrita nao vazou

    // ---- C. PLL nos 4 divisores
    $display("[C] PLL: /1, /2, /4, /8");
    for (int d = 0; d < 4; d++) begin
      real period, exp_p;
      spi_write(6'h0E, {28'b0, d[1:0], 2'b00});         // divisor escolhido, PLL desligado
      check($sformatf("div %0d: locked=0 antes", d), pll_locked, 1'b0);
      spi_write(6'h0E, {28'b0, d[1:0], 2'b10});         // PLL_ENABLE = 1
      v = 0;
      for (int k = 0; k < 10 && !v[0]; k++) spi_read(6'h0F, v);   // espera PLL_LOCKED
      check($sformatf("div %0d: PLL_LOCKED", d), v, 32'h1);
      measure_period(period);
      exp_p = 0.5 * (1 << d);
      checks++;
      if (period < exp_p - 0.001 || period > exp_p + 0.001) begin
        errors++;
        $display("  [ERRO] div %0d: periodo %0.3f ns, esperado %0.3f ns", d, period, exp_p);
      end else begin
        $display("  [OK]   div %0d: sys_clk %0.3f ns", d, period);
      end
      spi_write(6'h0E, {28'b0, d[1:0], 2'b00});         // desliga o PLL
      repeat (20) @(posedge clk);
      check($sformatf("div %0d: locked=0 depois", d), pll_locked, 1'b0);
    end

    // ---- resultado
    $display("%0d conferencias, %0d erro(s)", checks, errors);
    if (errors == 0) begin
      $display("TEST RESULT: PASS");
    end else begin
      $display("TEST RESULT: FAIL");
      $fatal(1, "testbench falhou");
    end
    $finish;
  end

endmodule
