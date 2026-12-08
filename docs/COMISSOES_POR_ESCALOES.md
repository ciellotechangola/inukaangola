# Modelo oficial de comissões — escalões, parcerias e revenda

Migração `0044_modelo_de_comissoes_por_escaloes.sql`. Substitui a taxa única
da 0043 por escalões mensais, e acrescenta as parcerias empresariais e o novo
mínimo de revenda.

---

## 1. As três modalidades

| Modalidade | Quem | Comissão | Base |
|---|---|---|---|
| Colaborador individual | `seller` com carteira | 10 / 15 / 18 % por escalão | Valor da venda, unidade a unidade |
| Parceria empresarial | `seller` que fecha contrato | 15 % | Valor **pago** pela empresa |
| Revendedor | conta de revenda | Margem de revenda | Preço de compra vs. preço de venda |

O revendedor não tem comissão da INUKA: compra mais barato e ganha na revenda.

---

## 2. Os escalões

Contam-se **unidades**, não vendas. Uma venda de 6 unidades vale 6.

| Unidades confirmadas no ciclo | Percentagem |
|---|---|
| 1 a 10 | 10 % |
| 11 a 18 | 15 % |
| 19 ou mais | 18 % |

### A regra é marginal, não retroactiva

Cada unidade paga a percentagem do escalão em que cai. Não há «correcção» das
unidades anteriores quando se sobe.

**Exemplo.** O colaborador já tem 8 unidades confirmadas e regista uma venda de
5 unidades a 10.000 Kz cada:

| Unidade do ciclo | Percentagem | Valor |
|---|---|---|
| 9 e 10 | 10 % | 2 × 1.000 = 2.000 |
| 11, 12 e 13 | 15 % | 3 × 1.500 = 4.500 |
| **Total da venda** | — | **6.500 Kz** |

A comissão guardada é 6.500 Kz; a taxa média (13 %) fica registada em
`sale_commissions.rate`, e o mapa por escalão em `detalhe`. A interface mostra
o mapa, não a média — a média sozinha engana.

### Só contam vendas pagas

O contador do escalão só avança com `estado_venda = 'pago'`. Uma venda
validada mas por receber recebe uma percentagem **provisória** (a do escalão
seguinte) e é reclassificada quando o pagamento é confirmado. Nada é pago por
antecipação.

### A ordem é a do dinheiro

Os escalões são atribuídos pela ordem de `payment_confirmed_at`, não pela data
em que a venda foi escrita. Duas vendas do mesmo dia ficam ordenadas por
pagamento; uma venda antiga paga hoje entra no lugar de hoje.

---

## 3. O ciclo começa ao dia 5

A 0043 punha o ciclo ao dia 8. Passa ao dia 5, **com corte**:

- `corte_dia_inicio = 2027-01-05` — antes desta data o dia é 8.
- `renovar_a_partir = 2027-01-08` — quando a renovação mensal passa a valer.

O ciclo em curso a 8 de Dezembro de 2026 (8 Dez → 7 Jan) fecha como estava. O
primeiro ciclo do dia 5 começa a 5 de Janeiro de 2027.

Nada do passado é recalculado: vendas anteriores a `corte_dia_inicio` mantêm a
taxa pessoal/empresa que tinham. É por isso que existem **duas** datas e não
uma — o ciclo pode já ter renovado (dia 8) e os escalões ainda não terem
começado (dia 5).

---

## 4. Prémios

Elegibilidade a partir de **20 unidades confirmadas** no ciclo. O limiar é
configuração (`platform_settings.premios_produtividade`), não constante.

O prémio em si continua a ser atribuído à mão em `/gerente/premios`. O que
mudou é que a elegibilidade passou a ser calculada: `minha_produtividade`
devolve `premio_falta` e `premio_elegivel`, e o ranking da gestão marca quem já
chegou lá.

---

## 5. Parcerias empresariais

Fluxo:

1. O colaborador regista a solicitação (`registar_solicitacao_empresarial`).
2. A gestão aprova ou rejeita (`decidir_solicitacao_empresarial`).
3. Quando a empresa paga, a gestão confirma o valor
   (`confirmar_pagamento_solicitacao`). **É aqui que a comissão nasce.**

A comissão é 15 % do valor **efectivamente pago**, não da proposta. Uma
proposta de 500.000 Kz que paga 400.000 gera 60.000 Kz de comissão, não 75.000.
É esta regra que impede a INUKA de pagar sobre dinheiro que não entrou.

Tabela: `solicitacoes_empresariais`. Estados: `registada → aprovada → paga`
(ou `rejeitada` / `anulada`).

---

## 6. Revenda: mínimo de 10 unidades

- `revenda_minimo_unidades = 10` (era 4).
- `revendedores.minimo_unidades` nasce a 10; acordos abaixo de 10 sobem para
  10. Acordos **acima** de 10 mantêm-se — são condições negociadas.
- Só afecta encomendas novas: o mínimo é lido no momento do pedido.

---

## 7. O que a gestão controla

`/gerente/comissoes`:

- tabela de escalões por província (ou padrão nacional);
- limiar do prémio;
- ranking do ciclo com escalão e elegibilidade;
- fila de parcerias (aprovar, rejeitar, confirmar pagamento).

Gravar a tabela recalcula as comissões **por pagar** do ciclo. As pagas nunca
são tocadas.

### Escalões por província

O padrão nacional (`provincia_id IS NULL`) é a tabela do Uíge e serve todas as
províncias que ainda não tenham tabela própria. Criar uma tabela provincial é
gravar com a província seleccionada; a partir daí, só essa província a usa.

A tabela tem de ser contínua: começa em 1, cada escalão começa onde o anterior
acaba, e o último não tem tecto. `definir_escaloes` recusa buracos e
sobreposições.

---

## 8. Base de dados

### Tabelas

| Tabela | Papel |
|---|---|
| `comissao_escaloes` | Escalões por província (`NULL` = padrão nacional) |
| `solicitacoes_empresariais` | Contratos com empresas e a sua comissão |

### Colunas novas em `sale_commissions`

| Coluna | Conteúdo |
|---|---|
| `unidades` | Quantas unidades a venda contou para o escalão |
| `escalao` | Escalão mais alto atingido (`"15.0%"`, `"manual"`, `"anterior"`) |
| `detalhe` | Mapa por escalão: `[{"taxa":0.15,"unidades":3,"valor":4500}, …]` |

### Funções

| Função | Para quê |
|---|---|
| `ciclo_dia_inicio(data)` | Dia do ciclo naquela data (8 antes do corte, 5 depois) |
| `escaloes_comissao(provincia)` | Tabela que se aplica |
| `taxa_escalao(provincia, unidade)` | Taxa da unidade nº N |
| `comissao_marginal(provincia, inicio, linhas)` | Conta de uma venda, unidade a unidade |
| `recalcular_comissoes_ciclo(seller, inicio)` | Recalcula o ciclo de uma pessoa |
| `definir_escaloes(provincia, escaloes)` | Gestão; valida e grava |
| `recalcular_escaloes_do_ciclo(provincia)` | Aplica a tabela nova ao ciclo corrente |
| `minha_produtividade(seller)` | Cartão do colaborador |
| `produtividade_gestao(provincia)` | Ranking da gestão |
| `definir_limiar_premio(unidades)` | Limiar dos prémios |
| `registar_solicitacao_empresarial(...)` | Colaborador regista |
| `decidir_solicitacao_empresarial(id, estado, motivo)` | Gestão aprova/rejeita |
| `confirmar_pagamento_solicitacao(id, valor)` | Gestão confirma; nasce a comissão |
| `minhas_parcerias()` / `solicitacoes_gestao(estado)` | Leituras |

### Gatilho

`trg_fill_commission` deixou de calcular uma taxa única. Passa a chamar
`recalcular_comissoes_ciclo` — porque uma venda nova desloca o escalão de
todas as seguintes. Qualquer caminho que escreva em `sales` (RPC, correcção,
importação) passa pela mesma regra.

---

## 9. Protecções

- **Comissão paga nunca é reescrita.** O recálculo salta `status = 'paid'`.
- **Vendas por validar não têm comissão.** Nem linha em `sale_commissions`.
- **Vendas rejeitadas/anuladas** ficam com comissão `cancelled` e valor 0.
- **Parcerias sem pagamento** não geram comissão; a comissão é sempre ≤ 15 % do
  que entrou.
- **Pagamento de comissões** (`pagar_comissoes`) junta as duas origens num só
  recibo e devolve `vendas` e `parcerias` separados.

---

## 10. Testes

```bash
cd supabase/tests
node modelo_comissoes.test.mjs ..
```

Cobre: corte do dia 5, conta marginal (incluindo vendas que atravessam
escalões), ordem pelo pagamento, comissão paga intocável, prémio aos 20,
edição de escalões com recusa de buracos, parcerias (aprovação, pagamento
parcial, comissão), pagamento conjunto e mínimo de revenda.

O teste antigo do ciclo (`ciclo_mensal.test.mjs`) foi actualizado para a nova
fronteira do dia 5.

---

## 11. Como aplicar

**Base que já tem as migrações até à 0043** — só falta a 0044 (79 KB, cabe
folgado no SQL Editor):

```
supabase/migrations/0044_modelo_de_comissoes_por_escaloes.sql
```

**Base nova ou reconstrução** — o `SETUP_COMPLETO.sql` tem ~1,2 MB e o SQL
Editor do Supabase recusa acima de ~1 MB («Query is too large»). Duas opções:

1. Ligação directa: `psql "$DATABASE_URL" -f supabase/SETUP_COMPLETO.sql`
2. SQL Editor: `supabase/setup/parte-01.sql` → `parte-04.sql`, **por ordem**.
   Cada parte são migrações inteiras (~340 KB), idempotentes.

Gerar de novo: `npm run setup:sql` (escreve o ficheiro único e as 4 partes).

Confirmar depois de aplicar:

```sql
SELECT public.ciclo_atual();
-- hoje (antes do corte): dia_inicio 8 · corte_dia_inicio 2027-01-05
--                         renovar_a_partir 2027-01-08 · renovada false
-- a partir de 2027-01-05: dia_inicio 5
SELECT public.escaloes_comissao(NULL);
-- 1–10 a 10 %, 11–18 a 15 %, 19+ a 18 %
```

Depois abrir `/gerente/comissoes` e rever a tabela antes de 5 de Janeiro de
2027.
