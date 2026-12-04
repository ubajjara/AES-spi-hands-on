# Semana 5 — SPI front-end e PLL mock

Entrega: 20/11/2026 · Referências: Block Guide v1.0.0 (seções 4.1, 5, 6, 9), Microarquitetura v1.0 (seções 5 e 6)

## 1. O que foi feito

| Arquivo | Conteúdo |
|---|---|
| `rtl/minisoc_spi/minisoc_spi.sv` | Módulo de ligação (mesmas portas do Block Guide): instancia o receptor SPI e o banco de registradores |
| `rtl/minisoc_spi/minisoc_spi_slave.sv` | Protocolo SPI no domínio `spi_sclk`: recepção, quadro completo + toggle, MISO |
| `rtl/minisoc_spi/minisoc_spi_regs.sv` | Domínio `clk`: sincronização do toggle, decodificação, banco de registradores e status |
| `rtl/minisoc_pll/minisoc_pll_mock.sv` | PLL mock: lock após atraso pseudoaleatório (LFSR), divisores /1 /2 /4 /8, `sys_clk` bloqueado sem lock |
| `tb/tb_minisoc_week5.sv` | Testbench dirigido: R/W, registradores R, PLL nos 4 divisores (SPI → `pll_enable`/`pll_div_sel` → PLL → `PLL_LOCKED`) |
| `docs/reports/lint_semana_05.rpt` | Relatório de lint |

## 2. Projeto

### `minisoc_spi` (separado em `minisoc_spi_slave` + `minisoc_spi_regs`)

A fronteira entre os dois submódulos é o cruzamento `spi_sclk` → `clk`: `frame_o` + `frame_tog_o` (slave → regs) e `rdata` (regs → slave, quasi-estático). O `minisoc_spi` mantém as portas do Block Guide; a separação é interna.

- **Recepção (`spi_sclk`).** Deslocador de 40 bits e contador de bordas, zerados enquanto `spi_cs_n = 1`. Na 40ª borda de subida o quadro é copiado para `frame_o` e `frame_tog_o` inverte. Bordas além da 40ª são ignoradas. Quadro com menos de 40 bordas é descartado (nenhum toggle).
- **CDC.** Em `clk`: dois flops sincronizam o toggle, um terceiro detecta a borda; `frame_q` captura `frame_o` no pulso e a decodificação ocorre no ciclo seguinte (`frame_vld_q`). Sem handshake (folga ~20× a 25 MHz, microarquitetura 5.1).
- **Escrita.** Uma transação; escrita em registrador somente leitura ou em endereço não mapeado não tem efeito.
- **Leitura.** O quadro com `RWb = 1` carrega `rdata_q` com o valor do registrador no instante do pedido. O quadro seguinte com `ADDR = 0x3F` (NOP) desloca `rdata_q` pelo MISO nos 32 bits do campo DATA (bordas 8 a 39), com MISO atualizado na descida, de modo que o mestre amostra o bit na subida seguinte. Em qualquer outro quadro o MISO fica em 0; com `cs_n = 1` também.
- **Mapa.** Conforme a seção 6: AES_CONTROL = `{MODE[4:2], DECRYPT[1], START[0]}`; START gera um pulso de 1 ciclo de `clk` (`aes_start_o`) e lê como 0. AES_STATUS = `{BLOCKS_DONE[11:3], ERROR[2], DONE[1], BUSY[0]}`. SYSTEM_CONTROL = `{PLL_DIV_SEL[3:2], PLL_ENABLE[1], MEM_SEL_AES[0]}`. SYSTEM_STATUS = `{PLL_LOCKED[0]}`. Bits reservados leem 0.
- **Saídas de configuração.** `cfg_key_o`, `cfg_iv_o`, `cfg_counter_o`, `cfg_num_blocks_o` (32 bits completos, para a validação 1..256 ser feita no AES), `cfg_mode_o`, `cfg_decrypt_o`, `aes_start_o`, `mem_sel_aes_o`, `pll_enable_o`, `pll_div_sel_o`. Entradas de status (domínio `clk`): `sts_busy_i`, `sts_done_i`, `sts_error_i`, `sts_blocks_done_i[8:0]`, `pll_locked_i`.

### `minisoc_pll_mock`

- Enable → espera `LOCK_MIN (8) + LFSR[5:0]` ciclos de `clk` (8 a 71, +1 de armação) → `locked = 1`. O LFSR de 16 bits corre livre com semente fixa: reprodutível em simulação, variável conforme o instante do enable.
- Divisor por contador de 3 bits (zerado sem lock); no /1 o clock passa por um AND com enable amostrado na borda de descida. Sem lock, `sys_clk` fica em 0.
- Desabilitar derruba `locked` em 1 ciclo de `clk`. O divisor escolhido é congelado ao armar.

## 3. Resultados

| Critério de aceite | Resultado |
|---|---|
| Todos os registradores R/W escritos e lidos via SPI | PASS: 0x00–0x0B e 0x0E, dois padrões (valor e complemento), com conferência também nas saídas `cfg_*` (KEY, IV, COUNTER, NUM_BLOCKS) |
| Registradores R não alterados por escrita | PASS: escrita de `FFFFFFFF` em 0x0C, 0x0D e 0x0F não altera nenhum deles nem o `NUM_BLOCKS` |
| PLL travando nos quatro divisores | PASS: `locked = 0` antes do enable, `PLL_LOCKED = 1` lido por SPI (polling de `SYSTEM_STATUS`), períodos de `sys_clk` 0,5 / 1 / 2 / 4 ns, `locked = 0` após o disable |
| Lint sem erros, avisos justificados | Verilator `-Wall`: sem erros, 4 avisos justificados na seção 4. Lint do `vlogan`: ver seção 4 |

Testbench `tb_minisoc_week5`: **53 conferências, 0 erros** (Icarus Verilog 12.0, `iverilog -g2012`). Cenários: (A) escrita e leitura de todos os registradores R/W; (B) registradores somente leitura; (C) PLL nos quatro divisores (passos 8 e 9 do modelo de programação, seção 9).

**O testbench detecta defeitos.** Mutações no RTL que terminam em FAIL: MISO deslocado em um bit, ordem das palavras da KEY trocada, VERSION gravável (escrita em 0x0D vazando para outro registrador).

**Fora do escopo deste testbench** (ficam para a verificação do parceiro): START (pulso de 1 ciclo), quadros curtos ou com bordas extras, NOP repetido, endereços não mapeados, reset durante a operação e a faixa de latência do lock (só 4 amostras, uma por divisor).

**Ferramentas do curso:**
- Simulação no VCS (`make run TOP=tb_minisoc_week5`): [preencher com a linha `TEST RESULT` obtida]
- Lint do `vlogan` (`make syntax`, relatório em `docs/reports/lint_semana_05.rpt`): [preencher: sem mensagens, ou listar os avisos]

## 4. Lint: avisos justificados

Avisos do Verilator (`--lint-only -Wall`, um top por vez). O `minisoc_pll_mock` não gerou avisos.

| Aviso | Justificativa |
|---|---|
| `UNUSEDSIGNAL rx_shift_q[39]` | O bit mais antigo do deslocador não é usado: o quadro de 40 bits é montado com `{rx_shift_q[38:0], mosi}` na 40ª borda |
| `UNUSEDSIGNAL rd_sh[31:1]` | Só o bit 0 do valor deslocado vai ao MISO |
| `UNUSEDSIGNAL frame_q[32]` | RSV é ignorado na decodificação |
| `SYNCASYNCNET spi_cs_n_i` | Intencional: `cs_n` zera o contador de bordas de forma assíncrona e também habilita a captura do quadro |

[Se o `vlogan` apontar outros avisos, acrescentar aqui com a justificativa.]

## 5. Decisões a confirmar (o Block Guide é omisso)

1. **Valores de reset:** todos os registradores em 0, inclusive `PLL_DIV_SEL` (microarquitetura, item 5).
2. **RSV (bit 32)** é ignorado, mesmo se vier 1. O guia diz só "deve ser enviado como 0".
3. **Quadro com mais de 40 bordas:** as bordas extras são ignoradas e o quadro de 40 é aceito.
4. **Quadro com ADDR = 0x3F é sempre NOP**, qualquer que seja `RWb`: não escreve, não altera `rdata_q`, e devolve o último valor lido no MISO (microarquitetura, item 4).
5. **Leitura de endereço não mapeado devolve 0.** Escrita em AES_CONTROL gera START mesmo com `BUSY = 1`, sem lock ou com `MEM_SEL_AES = 0`: o SPI só emite o pulso; ignorar o START inválido é papel do `minisoc_aes_top` (microarquitetura, item 1).
6. **PLL:** o intervalo de lock (9 a 72 ciclos de `clk` entre o enable e `locked`) é escolha do projeto; o guia pede só "quantidade pseudoaleatória de ciclos". `PLL_DIV_SEL` é amostrado enquanto o PLL não está armado e fica congelado até desabilitar; mudar o divisor com o PLL travado só vale no próximo enable.
7. **`cs_n` entre quadros** precisa ficar alto por um tempo mínimo que o guia não especifica.

## 6. Próximos passos

- Semana seguinte: `minisoc_aes_top` (FSM, modos, CDC de START/término/BLOCKS_DONE) e integração em `minisoc_top`, ligando `aes_start_o`, `sts_*` e `pll_locked` ao reset do `sys_clk`.
- Tratar `spi_cs_n`/`spi_sclk` como entradas assíncronas em SDC na síntese (cruzamentos 1 e 2 da seção 5 da microarquitetura).
- Levar à defesa os itens da seção 5 deste relatório.
