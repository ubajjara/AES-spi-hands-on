`timescale 1ns/1ps
// Testbench da Semana 6: minisoc_aes_top + minisoc_memory (bloco AES com a memória compartilhada).
//
// Vetores: tb/vectors/week6_vectors.mem, gerados por models/aes_ref.py (rode da raiz do repositório).
// Cenários:
//   A. 20 casos do modelo: ECB, CBC e CTR, cifra e decifra, 1, 2 e 256 blocos (+ FIPS-197 C.1).
//      Em todos: configuração embaralhada depois do START (captura no START), porta do usuário
//      escrevendo lixo com MEM_SEL_AES = 1 (dono da memória), sentinela logo após a região,
//      BUSY/DONE nunca juntos, BLOCKS_DONE monotônico, DONE sticky e limpo pelo novo START.
//   B. Configurações inválidas: NUM_BLOCKS 0 e 257, MODE 110 e 111 (e 010/011/100, não implementados
//      na v1.0): ERROR e DONE, BLOCKS_DONE = 0, memória intacta.
//   C. START com BUSY = 1 é ignorado (CBC decifra, 4 blocos).
module tb_minisoc_week6;

  parameter string VEC_FILE = "tb/vectors/week6_vectors.mem";

  localparam int CYC_PER_BLK = 21;                  // RD 5 + CRYPT 12 + WR 4
  localparam logic [31:0] SENTINEL = 32'hA5A5_5A5A;
  localparam logic [31:0] BASE_FILL = 32'hC0DE_0000;

  // ---------------------------------------------------------------- DUT e memória
  logic         clk = 1'b0;
  logic         rst_n;
  always #5 clk = ~clk;

  logic         start;
  logic [127:0] cfg_key, cfg_iv;
  logic [63:0]  cfg_ctr;
  logic [31:0]  cfg_nblk;
  logic [2:0]   cfg_mode;
  logic         cfg_dec;

  logic [9:0]   aes_addr;
  logic [31:0]  aes_wdata, mem_rdata;
  logic         aes_we;
  logic         busy, done, err;
  logic [8:0]   blocks_done;

  logic         mem_sel;
  logic [9:0]   u_addr;
  logic [31:0]  u_wdata;
  logic         u_we;

  minisoc_aes_top dut (
    .clk_i(clk), .rst_n_i(rst_n), .start_i(start),
    .cfg_key_i(cfg_key), .cfg_iv_i(cfg_iv), .cfg_counter_i(cfg_ctr),
    .cfg_num_blocks_i(cfg_nblk), .cfg_mode_i(cfg_mode), .cfg_decrypt_i(cfg_dec),
    .mem_addr_o(aes_addr), .mem_wdata_o(aes_wdata), .mem_wr_en_o(aes_we), .mem_rdata_i(mem_rdata),
    .busy_o(busy), .done_o(done), .error_o(err), .blocks_done_o(blocks_done)
  );

  minisoc_memory u_mem (
    .MEM_SEL_AES(mem_sel),
    .mem_i_addr(u_addr), .mem_i_data(u_wdata), .mem_i_wr_en(u_we), .mem_clk(clk),
    .aes_i_addr(aes_addr), .aes_i_data(aes_wdata), .aes_i_wr_en(aes_we), .aes_clk(clk),
    .mem_o_data(mem_rdata)
  );

  // ---------------------------------------------------------------- contagem e relatório
  int errors = 0;
  int checks = 0;

  task automatic check(input string what, input logic [127:0] got, input logic [127:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("  [ERRO] %-34s obtido %h, esperado %h", what, got, exp);
    end
  endtask

  task automatic finish_tb;
    $display("%0d conferencias, %0d erro(s)", checks, errors);
    if (errors == 0) begin
      $display("TEST RESULT: PASS");
    end else begin
      $display("TEST RESULT: FAIL");
      $fatal(1, "testbench falhou");
    end
    $finish;
  endtask

  // ---------------------------------------------------------------- monitores contínuos
  logic [8:0] prev_blocks = '0;

  always @(posedge clk) begin
    if (rst_n) begin
      checks++;
      if (busy && done) begin
        errors++;
        $display("  [ERRO] %0t: BUSY e DONE juntos", $time);
      end
      if (busy) begin
        checks++;
        if (blocks_done < prev_blocks) begin
          errors++;
          $display("  [ERRO] %0t: BLOCKS_DONE diminuiu (%0d -> %0d)", $time, prev_blocks, blocks_done);
        end
      end
      prev_blocks <= busy ? blocks_done : '0;
    end
  end

  // ---------------------------------------------------------------- acesso à memória (porta do usuário)
  task automatic mem_write(input int addr, input logic [31:0] data);
    mem_sel = 1'b0;
    @(negedge clk);
    u_addr = addr[9:0]; u_wdata = data; u_we = 1'b1;
    @(negedge clk);
    u_we = 1'b0;
  endtask

  task automatic mem_read(input int addr, output logic [31:0] data);
    mem_sel = 1'b0;
    u_we = 1'b0;
    @(negedge clk);
    u_addr = addr[9:0];
    @(negedge clk);
    data = mem_rdata;
  endtask

  // ---------------------------------------------------------------- uma operação
  // extra_start_at >= 0: pulsa START de novo esse número de ciclos depois do primeiro (com BUSY = 1)
  // Devolve: ciclos entre o START e o DONE (cycles) e se terminou (finished).
  task automatic run_op(
    input  logic [2:0]   mode, input logic dec, input int nblk,
    input  logic [127:0] key,  input logic [127:0] iv, input logic [63:0] ctr,
    input  int           extra_start_at,
    output int           cycles, output bit finished
  );
    int limit;
    int n;
    limit = nblk * 30 + 200;
    cfg_mode = mode; cfg_dec = dec; cfg_nblk = nblk;
    cfg_key = key; cfg_iv = iv; cfg_ctr = ctr;
    u_we = 1'b1; u_addr = 10'h3FF; u_wdata = 32'hBAD0_C0DE;   // lixo na porta do usuário
    mem_sel = 1'b1;
    @(negedge clk);
    start = 1'b1;
    @(negedge clk);
    start = 1'b0;
    // configuração embaralhada: o engine capturou tudo no START
    cfg_mode = ~mode; cfg_dec = ~dec; cfg_nblk = 32'd7;
    cfg_key = ~key; cfg_iv = ~iv; cfg_ctr = ~ctr;
    // primeiro ciclo depois do START: BUSY = 1, DONE = 0, ERROR = 0
    checks += 3;
    if (busy !== 1'b1 || done !== 1'b0 || err !== 1'b0) begin
      errors++;
      $display("  [ERRO] logo apos o START: busy=%b done=%b error=%b (esperado 1,0,0)", busy, done, err);
    end
    cycles = 1; finished = 1'b0;
    n = 0;
    while (!done && n < limit) begin
      if (n == extra_start_at) begin                       // START com BUSY = 1
        start = 1'b1; @(negedge clk); start = 1'b0; cycles++; n++;
      end else begin
        @(negedge clk); cycles++; n++;
      end
    end
    finished = done;
    u_we = 1'b0;
  endtask

  // ---------------------------------------------------------------- vetores
  logic [31:0] vec [0:16383];
  int          pos;

  function automatic logic [127:0] get128(input int p);
    return {vec[p], vec[p+1], vec[p+2], vec[p+3]};
  endfunction

  task automatic case_check_idle_hold;       // DONE é sticky até o próximo START
    repeat (10) @(negedge clk);
    checks += 2;
    if (done !== 1'b1 || busy !== 1'b0) begin
      errors++;
      $display("  [ERRO] DONE nao ficou sticky (done=%b busy=%b)", done, busy);
    end
  endtask

  // ---------------------------------------------------------------- cenário A
  task automatic scenario_a;
    int ncases, k, w, nblk, base_in, base_exp, cyc, exp_cyc, errs_before;
    logic [2:0] mode; logic dec;
    logic [127:0] key, iv;
    logic [63:0] ctr;
    logic [31:0] got, exp;
    bit fin;
    string mname;

    ncases = vec[0];
    pos = 1;
    $display("--- Cenario A: %0d casos do modelo de referencia", ncases);
    for (k = 0; k < ncases; k++) begin
      mode = vec[pos][2:0]; dec = vec[pos+1][0]; nblk = vec[pos+2];
      key = get128(pos+3); iv = get128(pos+7); ctr = {vec[pos+11], vec[pos+12]};
      base_in  = pos + 13;
      base_exp = pos + 13 + 4*nblk;
      errs_before = errors;

      // carrega a entrada; sentinela logo depois da região
      for (w = 0; w < 4*nblk; w++) mem_write(w, vec[base_in + w]);
      if (nblk < 256) for (w = 0; w < 4; w++) mem_write(4*nblk + w, SENTINEL);

      run_op(mode, dec, nblk, key, iv, ctr, -1, cyc, fin);
      checks++;
      if (!fin) begin
        errors++;
        $display("  [ERRO] caso %0d: timeout sem DONE", k);
      end else begin
        checks += 3;
        if (err !== 1'b0 || busy !== 1'b0 || blocks_done !== nblk[8:0]) begin
          errors++;
          $display("  [ERRO] caso %0d: error=%b busy=%b blocks_done=%0d (esperado 0,0,%0d)", k, err, busy, blocks_done, nblk);
        end
        exp_cyc = 3 + ((dec && mode <= 3'b001) ? 10 : 0) + CYC_PER_BLK * nblk;   // folga do START/CHECK/DONE
        checks++;
        if (cyc > exp_cyc + 2) begin
          errors++;
          $display("  [ERRO] caso %0d: %0d ciclos, mais que o previsto (%0d)", k, cyc, exp_cyc);
        end
        case_check_idle_hold();
      end

      // devolve a memória ao usuário e confere
      mem_sel = 1'b0;
      for (w = 0; w < 4*nblk; w++) begin
        mem_read(w, got);
        exp = vec[base_exp + w];
        checks++;
        if (got !== exp) begin
          errors++;
          if (errors < 20)
            $display("  [ERRO] caso %0d palavra %0d: obtido %h, esperado %h", k, w, got, exp);
        end
      end
      if (nblk < 256) begin
        for (w = 0; w < 4; w++) begin
          mem_read(4*nblk + w, got);
          checks++;
          if (got !== SENTINEL) begin
            errors++;
            $display("  [ERRO] caso %0d: sentinela da palavra %0d alterada (%h)", k, 4*nblk + w, got);
          end
        end
      end

      case (mode) 3'b000: mname = "ECB"; 3'b001: mname = "CBC"; 3'b101: mname = "CTR"; default: mname = "???"; endcase
      $display("  caso %2d %s %s %3d bloco(s): %5d ciclos  %s", k, mname, dec ? "decifra" : "cifra  ", nblk, cyc,
               (errors == errs_before) ? "OK" : "FALHOU");
      pos = pos + 13 + 8*nblk;
    end
  endtask

  // ---------------------------------------------------------------- cenário B
  task automatic invalid_case(input string name, input logic [2:0] mode, input int nblk);
    int w, cyc;
    bit fin;
    logic [31:0] got;
    for (w = 0; w < 8; w++) mem_write(w, BASE_FILL + w);
    run_op(mode, 1'b0, nblk, 128'h1, 128'h2, 64'h3, -1, cyc, fin);
    checks += 5;
    if (!fin) begin errors++; $display("  [ERRO] %s: sem DONE", name); end
    if (err !== 1'b1) begin errors++; $display("  [ERRO] %s: ERROR nao sinalizado", name); end
    if (busy !== 1'b0) begin errors++; $display("  [ERRO] %s: BUSY ainda em 1", name); end
    if (blocks_done !== 9'd0) begin errors++; $display("  [ERRO] %s: BLOCKS_DONE=%0d (esperado 0)", name, blocks_done); end
    if (cyc > 6) begin errors++; $display("  [ERRO] %s: %0d ciclos (esperado encerrar de imediato)", name, cyc); end
    case_check_idle_hold();
    mem_sel = 1'b0;
    for (w = 0; w < 8; w++) begin                         // nada processado nem escrito
      mem_read(w, got);
      checks++;
      if (got !== BASE_FILL + w) begin errors++; $display("  [ERRO] %s: memoria alterada na palavra %0d", name, w); end
    end
    $display("  %-28s ERROR=%b DONE=%b BLOCKS_DONE=%0d", name, err, done, blocks_done);
  endtask

  task automatic scenario_b;
    $display("--- Cenario B: configuracoes invalidas");
    invalid_case("NUM_BLOCKS = 0",            3'b000, 0);
    invalid_case("NUM_BLOCKS = 257",          3'b000, 257);
    invalid_case("NUM_BLOCKS = 0xFFFFFFFF",   3'b001, 32'hFFFF_FFFF);
    invalid_case("MODE = 110 (reservado)",    3'b110, 1);
    invalid_case("MODE = 111 (reservado)",    3'b111, 1);
    invalid_case("MODE = 010 PCBC (nao impl)", 3'b010, 1);
    invalid_case("MODE = 011 CFB  (nao impl)", 3'b011, 1);
    invalid_case("MODE = 100 OFB  (nao impl)", 3'b100, 1);
    // depois de um erro, uma operação válida volta a funcionar e limpa ERROR
    begin
      int w, cyc; bit fin; logic [31:0] got;
      logic [127:0] key, pt, ct;
      key = 128'h000102030405060708090a0b0c0d0e0f;
      pt  = 128'h00112233445566778899aabbccddeeff;
      ct  = 128'h69c4e0d86a7b0430d8cdb78070b4c55a;
      for (w = 0; w < 4; w++) mem_write(w, pt[127 - 32*w -: 32]);
      run_op(3'b000, 1'b0, 1, key, 128'h0, 64'h0, -1, cyc, fin);
      checks += 3;
      if (!fin || err !== 1'b0 || blocks_done !== 9'd1) begin
        errors++;
        $display("  [ERRO] operacao valida apos erro: fin=%b error=%b blocks_done=%0d", fin, err, blocks_done);
      end
      mem_sel = 1'b0;
      for (w = 0; w < 4; w++) begin
        mem_read(w, got); checks++;
        if (got !== ct[127 - 32*w -: 32]) begin errors++; $display("  [ERRO] apos erro: palavra %0d = %h", w, got); end
      end
      $display("  operacao valida apos erro: ERROR=%b BLOCKS_DONE=%0d", err, blocks_done);
    end
  endtask

  // ---------------------------------------------------------------- cenário C
  task automatic scenario_c;
    int w, cyc, k; bit fin, found;
    logic [31:0] got;
    logic [127:0] key, iv;
    found = 1'b0;
    $display("--- Cenario C: START com BUSY = 1 e re-execucao");
    // CBC decifra, 4 blocos: o modelo gera o mesmo caso (mode=1, dec=1); aqui usamos o proprio
    // caso 2-blocos do modelo (primeiro CBC decifra com 2 blocos) com START extra a meio.
    pos = 1;
    for (k = 0; k < vec[0] && !found; k++) begin
      if (vec[pos] == 32'd1 && vec[pos+1] == 32'd1 && vec[pos+2] == 32'd2) begin
        key = get128(pos+3); iv = get128(pos+7);
        for (w = 0; w < 8; w++) mem_write(w, vec[pos + 13 + w]);
        run_op(3'b001, 1'b1, 2, key, iv, 64'h0, 15, cyc, fin);
        checks += 3;
        if (!fin || err !== 1'b0 || blocks_done !== 9'd2) begin
          errors++;
          $display("  [ERRO] START com BUSY=1 mudou o resultado de status (fin=%b error=%b blocks_done=%0d)", fin, err, blocks_done);
        end
        // se o START extra tivesse sido aceito, a operação duraria mais que a prevista
        if (cyc > 3 + 10 + 2*CYC_PER_BLK + 2) begin
          errors++; $display("  [ERRO] START extra pareceu reiniciar a operacao (%0d ciclos)", cyc);
        end
        mem_sel = 1'b0;
        for (w = 0; w < 8; w++) begin
          mem_read(w, got); checks++;
          if (got !== vec[pos + 13 + 8 + w]) begin
            errors++; $display("  [ERRO] palavra %0d: obtido %h, esperado %h", w, got, vec[pos + 13 + 8 + w]);
          end
        end
        $display("  START extra com BUSY=1 ignorado: %0d ciclos, BLOCKS_DONE=%0d", cyc, blocks_done);
        found = 1'b1;
      end else begin
        pos = pos + 13 + 8*vec[pos+2];
      end
    end
  endtask

  // ---------------------------------------------------------------- principal
  initial begin
    start = 1'b0; mem_sel = 1'b0; u_we = 1'b0; u_addr = '0; u_wdata = '0;
    cfg_key = '0; cfg_iv = '0; cfg_ctr = '0; cfg_nblk = '0; cfg_mode = '0; cfg_dec = 1'b0;
    rst_n = 1'b0;
    $readmemh(VEC_FILE, vec);
    repeat (4) @(negedge clk);
    rst_n = 1'b1;
    repeat (2) @(negedge clk);
    checks += 3;
    if (busy !== 1'b0 || done !== 1'b0 || err !== 1'b0) begin
      errors++; $display("  [ERRO] estado apos reset: busy=%b done=%b error=%b", busy, done, err);
    end

    scenario_a();
    scenario_b();
    scenario_c();
    finish_tb();
  end

  initial begin
    #200_000_000;
    $display("TEST RESULT: FAIL (timeout global)");
    $fatal(1, "timeout global");
  end

`ifdef DUMP
  initial begin
    $fsdbDumpfile("waves.fsdb");
    $fsdbDumpvars(0, tb_minisoc_week6);
  end
`endif

endmodule
