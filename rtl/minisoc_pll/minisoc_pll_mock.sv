// - Referência clk_i (2 GHz). Desabilitado: o_locked = 0 e sys_clk parado em 0.
// - Ao habilitar, espera LOCK_MIN + (LFSR[5:0]) ciclos de clk_i e então ergue locked;
// - div_sel: 00 -> /1, 01 -> /2, 10 -> /4, 11 -> /8. O divisor é amostrado enquanto o PLL

module minisoc_pll_mock #(
  parameter int unsigned    LOCK_MIN = 8,          // ciclos mínimos de clk_i até o lock
  parameter logic [15:0]    LFSR_SEED = 16'hACE1   // semente não nula: sequência reprodutível
) (
  input  logic       clk_i,
  input  logic       rst_n_i,
  input  logic       enable_i,
  input  logic [1:0] div_sel_i,
  output logic       locked_o,
  output logic       sys_clk_o
);

  logic [15:0] lfsr_q;
  logic [7:0]  lock_cnt_q;
  logic        armed_q, locked_q;
  logic [1:0]  sel_q;
  logic [2:0]  div_cnt_q;
  logic        gate_q;

  //aquisição de lock (clk_i)
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      lfsr_q     <= LFSR_SEED;
      lock_cnt_q <= '0;
      armed_q    <= 1'b0;
      locked_q   <= 1'b0;
      sel_q      <= 2'b00;
    end else begin
      lfsr_q <= {lfsr_q[14:0], lfsr_q[15] ^ lfsr_q[13] ^ lfsr_q[12] ^ lfsr_q[10]};

      if (!enable_i) begin
        armed_q  <= 1'b0;
        locked_q <= 1'b0;
        sel_q    <= div_sel_i;                 // acompanha o seletor enquanto desarmado
      end else if (!armed_q) begin
        armed_q    <= 1'b1;
        sel_q      <= div_sel_i;
        lock_cnt_q <= 8'(LOCK_MIN) + {2'b00, lfsr_q[5:0]};
      end else if (!locked_q) begin
        if (lock_cnt_q == 8'd1) locked_q <= 1'b1;
        else                    lock_cnt_q <= lock_cnt_q - 8'd1;
      end
    end
  end

  //  divisor e liberação do clock
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i)        div_cnt_q <= '0;
    else if (!locked_q)  div_cnt_q <= '0;
    else                 div_cnt_q <= div_cnt_q + 3'd1;
  end

  // enable do caminho /1 muda na borda de descida: sem glitch no AND
  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) gate_q <= 1'b0;
    else          gate_q <= locked_q;
  end

  always_comb begin
    case (sel_q)
      2'b00:   sys_clk_o = clk_i & gate_q;
      2'b01:   sys_clk_o = div_cnt_q[0];
      2'b10:   sys_clk_o = div_cnt_q[1];
      default: sys_clk_o = div_cnt_q[2];
    endcase
  end

  assign locked_o = locked_q;

endmodule
