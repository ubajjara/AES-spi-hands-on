# Semana 6 — AES engine e memória compartilhada

Entrega: 27/11/2026 · Referências: Block Guide v1.0.0 (seções 7, 8 e 9), Microarquitetura v1.0 (seções 3, 4 e 8), FIPS-197

## 1. O que foi feito

| Arquivo | Conteúdo |
|---|---|
| `rtl/minisoc_mem/minisoc_memory.sv` | Memória 1024 × 32, porta única síncrona, sem reset; `MEM_SEL_AES` escolhe o dono do clock, endereço, dado e write-enable |
| `rtl/minisoc_aes/minisoc_aes_top.sv` | Controlador do engine: captura a configuração no START, laço de blocos (RD, CRYPT, WR), modos ECB, CBC e CTR nos dois sentidos, validação, BUSY, DONE, ERROR e BLOCKS_DONE |
| `models/aes_ref.py` | Modelo de referência: AES-128 escrito do zero, ECB, CBC e CTR; gera os vetores |
| `tb/vectors/week6_vectors.mem` | Vetores gerados pelo modelo (20 casos, 12709 palavras) |
| `tb/tb_minisoc_week6.sv` | Testbench de bloco: `minisoc_aes_top` + `minisoc_memory` |
| `makefile` | `LINT_RPT` e `TOP` da semana 6; alvo `make vectors` |
| `docs/reports/lint_semana_06.rpt` | Relatório de lint (gerado por `make syntax`) |

## 2. Projeto

### `minisoc_memory`

Um único `always_ff` no clock escolhido por `MEM_SEL_AES` (`aes_clk` ou `mem_clk`): escrita quando `wr` e leitura síncrona de `mem[addr]` para `mem_o_data` no mesmo flanco (read-first: durante uma escrita a saída traz o valor antigo). Leitura tem latência de 1 ciclo. Não há reset: a memória não é apagada por `rst_n`. O mux de clock é um mux simples em RTL, adequado ao modelo; um mux sem glitch é assunto de implementação física, e a troca de dono só ocorre com o AES ocioso (guia, 7.2).

### `minisoc_aes_top`

Um só clock (`clk_i`, o `sys_clk` quando integrado). A FSM tem sete estados: IDLE, CHECK, KSETUP, RD, CRYPT, WR e DONE.

| Estado | Ciclos | O que faz |
|---|---|---|
| IDLE | | START só é aceito aqui; no START captura KEY, IV, COUNTER, NUM_BLOCKS, MODE e DECRYPT e zera o índice do bloco |
| CHECK | 1 | Valida MODE e `1 ≤ NUM_BLOCKS ≤ 256`; emite `key_load` ao `dp` se válido; inválido vai a DONE com ERROR |
| KSETUP | 10 | Só na decifragem de ECB, CBC e PCBC: o `dp` leva a chave até a round key 10 |
| RD | 5 | Endereços `4i..4i+3` em 4 ciclos, mais 1 de latência da leitura síncrona; monta `blk_in` com a palavra 0 em `[127:96]` |
| CRYPT | 12 | `blk_start`, carga e 10 rodadas; sai quando `blk_done` vale 1 (o ciclo do `blk_done` conta) |
| WR | 4 | 1 palavra por ciclo em `4i..4i+3` (no lugar da entrada); no 4º ciclo atualiza `V` ou `ctr` e `blk_idx` |
| DONE | 1 | Volta a IDLE |

Por bloco são 5 + 12 + 4 = **21 ciclos**; por operação, 1 (CHECK) e, na decifragem de ECB e CBC, mais 10 (KSETUP). O laço de blocos é a seta WR → RD: a cada bloco o endereço avança porque `blk_idx` sobe; a chave não é recarregada (o `dp` volta sozinho à chave base).

Modos (XOR de entrada e de saída fora do `dp`): ECB sem encadeamento; CBC cifra `E(P ^ V)` com próximo `V = C`, decifra `D(C) ^ V` com próximo `V = C` guardado em `blk_in` antes de a memória ser sobrescrita; CTR cifra `V ^ {64'b0, ctr}` e faz XOR com o bloco, com `ctr + 1` por bloco, igual nos dois sentidos.

Status: `done_q` sobe ao entrar em DONE e só cai com um START aceito (sticky); `err_q` sobe em CHECK quando a configuração é inválida e cai no START seguinte; `BUSY` vale 1 fora de IDLE e DONE, então nunca coincide com DONE; `BLOCKS_DONE = blk_idx` (9 bits, 0 a 256, e 0 se ERROR). Reset assíncrono só na FSM, nos contadores e no status; configuração, `V`, `ctr` e `blk_in` não têm reset.

## 3. Resultados

| Critério de aceite | Resultado |
|---|---|
| ECB, CBC e CTR conferem com o modelo nos dois sentidos | PASS: 20 casos (3 modos × cifra/decifra × 1, 2 e 256 blocos, mais FIPS-197 C.1 nos dois sentidos), todas as palavras da memória conferidas |
| ERROR nas configurações inválidas | PASS: `NUM_BLOCKS` = 0, 257 e `FFFFFFFF`; `MODE` = 110 e 111; ERROR e DONE em 1, `BLOCKS_DONE` = 0, memória intacta, encerra em poucos ciclos |
| Lint sem erros | Verilator `-Wall`: sem avisos em `minisoc_aes_top` e `minisoc_memory` (seção 4). Lint do `vlogan`: ver abaixo |

Testbench `tb_minisoc_week6`: **98131 conferências, 0 erros** (Icarus Verilog 12.0, `iverilog -g2012`). Cenários: (A) os 20 casos do modelo; (B) configurações inválidas e uma operação válida depois de um erro; (C) START com BUSY = 1.

Verificações presentes em todos os casos do cenário A: configuração embaralhada depois do START (o engine usa o que capturou); porta do usuário escrevendo lixo com `MEM_SEL_AES = 1` (a memória pertence ao AES); sentinela na palavra logo depois da região (nada escrito além de `4 × NUM_BLOCKS`); BUSY e DONE nunca juntos, a cada ciclo; `BLOCKS_DONE` monotônico; logo depois do START, BUSY = 1, DONE = 0 e ERROR = 0; DONE permanece em 1 depois do término.

**Latência medida** (ciclos do START ao DONE): 1 bloco 23 (cifra, ECB/CBC/CTR e decifra de CTR) ou 34 (decifra de ECB/CBC, +10 de KSETUP +1 de carga); 2 blocos 44 ou 55; 256 blocos 5378 ou 5389. Isso confere com 21 ciclos por bloco (5376 para 256 blocos).

**O testbench detecta defeitos.** 14 mutações no RTL terminam em FAIL: `V` do CBC na cifragem sem o texto cifrado; sem XOR com `V` na saída da decifragem do CBC; `ctr` que não incrementa; `ctr` de 32 bits; ordem das palavras na escrita trocada; `last_blk` com um bloco a menos; `NUM_BLOCKS = 257` aceito; `MODE = 110` aceito; DONE não sticky; ERROR não limpo pelo START; START aceito com BUSY = 1; `BLOCKS_DONE` ≠ 0 com ERROR; memória com `wr_en` somado em vez de escolhido por `MEM_SEL_AES`; memória com o endereço do usuário sempre ativo.

**Modelo de referência.** `models/aes_ref.py` implementa o AES-128 sem biblioteca (S-box gerada, expansão de chave, rodadas) e se autoverifica antes de gerar vetores: FIPS-197 C.1 (cifra, decifra e round key 10), Apêndice B e round key 10 do A.1. Além disso confere ECB e CBC com a biblioteca `cryptography` (200 casos aleatórios) e o ida e volta do CTR. O CTR do Block Guide (`E(IV ^ contador de 64 bits zero-extendido)`, contador a cada bloco) não é o CTR padrão, então só o `dp` e o modelo o implementam; os vetores de CTR incluem um contador que cruza 2³² (256 blocos) e outro que dá a volta em 2⁶⁴ (2 blocos).

**Fora do escopo deste testbench** (ficam para a verificação do parceiro e para a integração): START e status atravessando os domínios `clk` e `sys_clk`; START sem `locked` ou com `MEM_SEL_AES = 0` (o `minisoc_top` precisa ignorá-lo, ponto 1 abaixo); reset durante a operação; PLL desligado com BUSY = 1; os divisores do PLL.

**Ferramentas do curso:**
- Simulação no VCS (`make vectors && make run TOP=tb_minisoc_week6`)
- Lint do `vlogan` (`make syntax`, relatório em `docs/reports/lint_semana_06.rpt`)

## 4. Lint: avisos justificados

Avisos do Verilator (`--lint-only -Wall`, um top por vez). `minisoc_aes_top` (com `dp`, `key_exp` e transformações) e `minisoc_memory` não geraram avisos. Único aviso do conjunto, em arquivos de semanas anteriores:

| Aviso | Justificativa |
|---|---|
| `EOFNEWLINE` em `minisoc_aes_dp.sv` e `minisoc_aes_key_exp.sv` | Falta só a quebra de linha final do arquivo; sem efeito no RTL |

O sinal `dp_busy` não é usado pela FSM (ela usa `blk_done`); está ligado a um `&{1'b0, dp_busy}` para não gerar aviso. 

## 5. Limitações conhecidas e decisões a confirmar (o Block Guide é omisso)

1. **PCBC, CFB e OFB (010, 011 e 100)** não estão implementados na v1.0 (ficam para a Semana 10). Hoje o engine os trata como configuração não suportada e sinaliza **ERROR**, como se fossem reservados. O guia reserva só 110 e 111, então um verificador que mande esses três modos verá ERROR em vez de dado processado. Comunicado ao verificador parceiro como limitação conhecida.
2. **START inválido** (BUSY = 1, sem `locked`, com `MEM_SEL_AES = 0`): o `aes_top` ignora o START fora de IDLE. Ignorar o START sem `locked` ou com `MEM_SEL_AES = 0` fica no `minisoc_top` (microarquitetura, ponto 1 da seção 8).
3. **ERROR e DONE:** configuração inválida termina com `ERROR = 1` **e** `DONE = 1`, `BLOCKS_DONE = 0`, para o laço de espera por DONE (guia, seção 9) terminar.
4. **START durante o ciclo de DONE:** o estado DONE dura 1 ciclo e só IDLE aceita START; um START nesse único ciclo é perdido. Na prática o software não envia nada nesse ciclo.
5. **Latência da memória:** 1 ciclo de leitura síncrona na porta (confirmado em `minisoc_memory`).
6. **Memória sem reset:** o conteúdo vem em X até ser escrito; o testbench pré-carrega toda região que vai ler.
7. **Domínio de clock do status:** `BUSY`, `DONE`, `ERROR` e `BLOCKS_DONE` do `aes_top` estão em `sys_clk` e são zerados por `rst_sys_n`. Para sobreviverem ao desligamento do PLL (microarquitetura, seção 1), o cruzamento para `clk` na integração precisa registrar o término (toggle) e o valor final de `BLOCKS_DONE` (Gray).
8. **CTR:** `{64'b0, ctr}` em `[63:0]` do IV, `ctr` em `COUNTER_HI:COUNTER_LO`, incremento por bloco com volta em 2⁶⁴.

## 6. Próximos passos

- Integração em `minisoc_top`: `aes_start_o`, `sts_*`, `mem_sel_aes_o` e `pll_locked`; CDC de START, término e `BLOCKS_DONE`; ignorar START sem `locked` ou com `MEM_SEL_AES = 0`.
- PCBC, CFB e OFB na Semana 10.
- Levar à defesa os itens da seção 5 deste relatório.
