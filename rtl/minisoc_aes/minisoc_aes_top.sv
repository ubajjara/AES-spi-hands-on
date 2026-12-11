
module minisoc_aes_top (
  input  logic         clk_i, rst_n_i,
  input  logic         start_i,            // pulso de 1 ciclo
  input  logic [127:0] cfg_key_i, cfg_iv_i,
  input  logic [63:0]  cfg_counter_i,
  input  logic [31:0]  cfg_num_blocks_i,
  input  logic [2:0]   cfg_mode_i,
  input  logic         cfg_decrypt_i,
  // porta da memória
  output logic [9:0]   mem_addr_o,
  output logic [31:0]  mem_wdata_o,
  output logic         mem_wr_en_o,
  input  logic [31:0]  mem_rdata_i,
  // status
  output logic         busy_o, done_o, error_o,
  output logic [8:0]   blocks_done_o
);


  typedef enum logic [2:0] {
    S_IDLE, S_CHECK, S_KSETUP, S_RD, S_CRYPT, S_WR, S_DONE
  } state_t;

  state_t state_q, state_d;

  logic [127:0] key_q, v_q;           // chave e V (IV / encadeamento)
  logic [63:0]  ctr_q;               // contador do CTR
  logic [31:0]  num_block_q;
  logic [2:0]   mode_q;
  logic         dec_q;


  logic [8:0]   blk_idx_q;            // blocos concluídos (0..256)
  logic [2:0]   cnt_q;               // ciclo dentro de RD , CRYPT e WR 
  logic [127:0] blk_in_q;           // bloco lido da memória

 
  logic         key_load, dp_decrypt, key_ready;
  logic         blk_start, blk_done, dp_busy;
  logic [127:0] dp_in, dp_out, out_data;


  logic         done_q, err_q;

 
  logic         start_acc, cfg_ok, last_blk, wr_last;
  logic [31:0]  wr_word;



  // Decodificação e validação
  assign start_acc = start_i && (state_q == S_IDLE);   // START só vale em IDLE

  // Implementados: ECB, CBC, CTR. PCBC/CFB/OFB (010/011/100) viram ERROR
  logic mode_supported;
  assign mode_supported = (mode_q == 3'b000) ||     // ECB
                          (mode_q == 3'b001) ||    // CBC
                          (mode_q == 3'b101);     // CTR


  assign cfg_ok = mode_supported && (num_block_q >= 32'd1) && (num_block_q <= 32'd256);

  assign last_blk = (blk_idx_q + 9'd1 == num_block_q[8:0]);
  assign wr_last  = (state_q == S_WR) && (cnt_q == 3'd3);

 
  // Controle do datapath

  assign key_load   = (state_q == S_CHECK) && cfg_ok;
  assign blk_start  = (state_q == S_CRYPT) && (cnt_q == 3'd0);
  assign dp_decrypt = dec_q && (mode_q <= 3'b010);     // só ECB/CBC/PCBC usam a inversa

  minisoc_aes_dp u_dp (
    .clk_i(clk_i), .rst_n_i(rst_n_i),
    .key_load_i(key_load), .decrypt_i(dp_decrypt),
    .key_i(key_q), .key_ready_o(key_ready),
    .blk_start_i(blk_start), .blk_i(dp_in),
    .blk_o(dp_out), .blk_done_o(blk_done), .busy_o(dp_busy)
  );


  // Modos: XOR de entrada e de saída

  always_comb begin
    case (mode_q)
      3'b001:  dp_in = dec_q ? blk_in_q : (blk_in_q ^ v_q);     // CBC
      3'b101:  dp_in = v_q ^ {64'b0, ctr_q};                   // CTR
      default: dp_in = blk_in_q;                              // ECB
    endcase
  end

  always_comb begin
    case (mode_q)
      3'b001:  out_data = dec_q ? (dp_out ^ v_q) : dp_out;      // CBC
      3'b101:  out_data = blk_in_q ^ dp_out;                   // CTR
      default: out_data = dp_out;                             // ECB
    endcase
  end


  // FSM
 
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) state_q <= S_IDLE;
    else          state_q <= state_d;
  end

  always_comb begin
    state_d = state_q;
    case (state_q)
      S_IDLE:   if (start_i) state_d = S_CHECK;
      S_CHECK:  if (!cfg_ok)         state_d = S_DONE;      // inválido: fim, com ERROR
                else if (dp_decrypt) state_d = S_KSETUP;   // prepara round key 10
                else                 state_d = S_RD;
      S_KSETUP: if (key_ready)       state_d = S_RD;
      S_RD:     if (cnt_q == 3'd4)   state_d = S_CRYPT;
      S_CRYPT:  if (blk_done)        state_d = S_WR;
      S_WR:     if (cnt_q == 3'd3) begin
                  if (last_blk) state_d = S_DONE;      // último bloco escrito
                  else          state_d = S_RD;       // próximo bloco
                end
      S_DONE:                        state_d = S_IDLE;
      default:                       state_d = S_IDLE;
    endcase
  end



  // Registradores de configuração e encadeamento (sem reset)
 
  always_ff @(posedge clk_i) begin
    if (start_acc) begin
      key_q       <= cfg_key_i;
      v_q         <= cfg_iv_i;
      ctr_q       <= cfg_counter_i;
      num_block_q <= cfg_num_blocks_i;
      mode_q      <= cfg_mode_i;
      dec_q       <= cfg_decrypt_i;
    end else if (wr_last) begin
      case (mode_q)
        3'b001:  v_q   <= dec_q ? blk_in_q : dp_out;   // CBC: próximo V = texto cifrado
        3'b101:  ctr_q <= ctr_q + 64'd1;               // CTR: contador sobe
        default: ;
      endcase
    end
  end

  // bloco lido: a palavra 0 fica em [127:96]; dado chega 1 ciclo após o endereço
  always_ff @(posedge clk_i) begin
    if (state_q == S_RD && cnt_q != 3'd0)
      blk_in_q <= {blk_in_q[95:0], mem_rdata_i};
  end


  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      cnt_q     <= '0;
      blk_idx_q <= '0;
    end else if (start_acc) begin
      cnt_q     <= '0;
      blk_idx_q <= '0;
    end else begin
      case (state_q)
        S_RD:    cnt_q <= (cnt_q == 3'd4) ? 3'd0 : cnt_q + 3'd1;
        S_CRYPT: if (blk_done)         cnt_q <= '0;
                 else if (cnt_q == 0)  cnt_q <= 3'd1;
        S_WR: begin
          cnt_q <= (cnt_q == 3'd3) ? 3'd0 : cnt_q + 3'd1;
          if (cnt_q == 3'd3) blk_idx_q <= blk_idx_q + 9'd1;   // bloco terminado
        end
        default: ;
      endcase
    end
  end


  // Memória: bloco i ocupa 4i .. 4i+3
always_comb begin
  case (cnt_q[1:0])
    2'd0:    wr_word = out_data[127:96];
    2'd1:    wr_word = out_data[95:64];
    2'd2:    wr_word = out_data[63:32];
    default: wr_word = out_data[31:0];
  endcase
end

  assign mem_addr_o  = {blk_idx_q[7:0], cnt_q[1:0]};
  assign mem_wr_en_o = (state_q == S_WR);
  assign mem_wdata_o = wr_word;

  

  // Status: DONE sticky até novo START aceito; BUSY e DONE nunca juntos
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      done_q <= 1'b0;
      err_q  <= 1'b0;
    end else if (start_acc) begin
      done_q <= 1'b0;
      err_q  <= 1'b0;
    end else begin
      if (state_d == S_DONE) done_q <= 1'b1;
      if (state_q == S_CHECK && !cfg_ok) err_q <= 1'b1;
    end
  end

  assign busy_o        = (state_q != S_IDLE) && (state_q != S_DONE);
  assign done_o        = done_q;
  assign error_o       = err_q;
  assign blocks_done_o = blk_idx_q;     // 0 em caso de ERROR

  // dp_busy não é usado (a FSM usa blk_done)
  logic unused_ok;
  assign unused_ok = &{1'b0, dp_busy};

endmodule
