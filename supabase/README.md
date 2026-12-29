# Base de dados — INUKA Angola (Supabase)

## Ficheiro único

**`SETUP_COMPLETO.sql`** — cole tudo no Supabase → SQL Editor → RUN.

É idempotente: pode voltar a executar sem apagar dados nem duplicar objetos.

## Conteúdo

| Parte | Ficheiro fonte | O que faz |
|---|---|---|
| 1 | `migrations/0001_schema.sql` | Extensões, enums, 34 tabelas, índices, triggers |
| 2 | `migrations/0002_rls.sql` | RLS em 34 tabelas, 74 políticas, buckets + políticas de Storage |
| 3 | `migrations/0003_rpc.sql` | 40 funções de negócio, Realtime, permissões de execução |
| 4 | `migrations/0004_designer.sql` | Estúdio de design: 5 tabelas, 10 políticas (+4 Storage), 9 funções, bucket `design-assets` |
| 5 | `migrations/0005_provincias.sql` | Gestão multiprovincial: 2 tabelas, 18 províncias semeadas, 14 funções novas/reescritas, RLS provincial, stock por província, transferências |
| 6 | `migrations/0006_colaboradores.sql` | Identidade e gestão de colaboradores: 4 tabelas, referência com sequência por província, comissões, metas, RLS e 8 RPCs |

O ficheiro único é **gerado** — nunca o edite à mão:

```bash
npm run setup:sql     # concatena migrations/ em SETUP_COMPLETO.sql e gera setup/parte-*.sql
```

## Partes para o SQL Editor

O SQL Editor recusa o ficheiro único por ser demasiado grande. Use
`supabase/setup/parte-01.sql` … `parte-05.sql`, **por ordem**, sem cortar a
meio. A última parte cobre as migrações 0048 a 0056: logística
nacional, pagamentos/excepções provinciais, o checkout partilhado com os
revendedores, a Central de Pedidos (contagens reais + RLS de
`sequencias_rastreio`), o fluxo único de estados da encomenda, o avanço
para qualquer estado funcional do fluxo, a resposta ao solicitante sem mudar
de estado, os métodos de pagamento dinâmicos com taxa descritiva e as lojas
validadas com stock, caixa e levantamento nacional. Sem ela, `/revenda/checkout`,
`/revenda/encomendas` e os filtros CLIENTE/REVENDEDOR do painel de gestão não
encontram as colunas novas.

Se só faltar uma destas migrações numa base já actualizada, há patches
individuais idênticos às migrações:

| Patch | Migração | O que resolve |
|---|---|---|
| `PATCH_CHECKOUT_REVENDEDOR.sql` | 0050 | `orders.tipo_conta`, `place_order(..., p_tipo_conta)` com preço de grosso e mínimo de unidades, autorização de pagamento combinado para contas revendedor |
| `PATCH_CENTRAL_PEDIDOS.sql` | 0051 | Política de leitura de `sequencias_rastreio` (só o dono) e `central_resumo()` com contagens exactas |
| `PATCH_FLUXO_UNICO_PEDIDOS.sql` | 0052 | Fluxo único `pending → confirmed → preparing → (ready_pickup \| in_delivery) → delivered → completed`, normalização dos estados antigos com histórico, `update_order_status` reescrito e `confirmar_recebimento_encomenda()` |
| `PATCH_ESTADOS_FUNCIONAIS.sql` | 0053 | `update_order_status` aceita qualquer estado à frente no fluxo da modalidade (com salto de passos), mantendo proibidas regressões, estados da outra modalidade, estados antigos e cancelamento depois de expedido; `confirmar_recebimento_encomenda()` passa a valer a partir de «Entregue» |
| `PATCH_RESPOSTA_SOLICITANTE.sql` | 0054 | `update_order_status` com o mesmo estado + nota grava a resposta da gestão no histórico, notifica o cliente e audita; `revendedor_pedidos` na publicação `supabase_realtime` |
| `PATCH_METODOS_PAGAMENTO.sql` | 0055 | Tabela `metodos_pagamento` (BAI, ATLÂNTICO, STANDER BANK, BCI EMBAIXADOR, BCI EMPRESA, EXPRESS) com CRUD do Gestor Máximo; `dados_pagamento_inuka()` com `metodos` + mensagem institucional; `orders.taxa_descricao`; `definir_taxa_encomenda` com descrição; `submeter_comprovativo` com método e bloqueio enquanto a taxa/total não estiverem fechados |
| `PATCH_LOJAS_VALIDACAO.sql` | 0056 | Validação de lojas (`pendente/em_analise/validada/rejeitada/suspensa`), `lojas_para_levantamento()` por província com stock real, `place_order` com `p_pickup_store_id` validado no servidor e taxa de entrega sempre pendente, stock movimentado na loja certa, caixa/fecho por loja e `loja_detalhe()`/`lojas_gestao()` |
| `PATCH_LOJAS_STOCK_NACIONAL.sql` | 0057 | Só LDA-01 e UIG-01 validadas (restantes em análise); lojas validadas acedem a TODO o stock (reserva nacional, baixa/libertação na loja que detinha o stock); `loja_detalhe()` devolve `stock_nacional` |
| `PATCH_LOJAS_STOCK_NACIONAL.sql` | 0057 | Só LDA-01 e UIG-01 validadas (restantes em análise); lojas validadas acedem a TODO o stock (reserva nacional, baixa/libertação na loja que detinha o stock); `loja_detalhe()` devolve `stock_nacional` |
| `PATCH_KITS_REVENDA_2027.sql` | 0060 | Kits de revenda INUKA Business Partners 2027: tabelas `revenda_kits` e `revenda_kit_componentes` (cinco kits oficiais com composição e valores exactos), `revenda_kits_catalogo()` (sem custos internos), `revenda_kit_selecionar()` (referências reais sorteadas dentro de cada categoria, sem repetir enquanto houver alternativas, stock respeitado), `gestao_kits_revenda()` (só gestão: custos, margens, stock para montagem e referências por encomenda), colunas `orders.kit_id/kit_nome/kit_slug` e `order_items.kit_categoria`, e `place_order(..., p_kit_id)` com preço fixo do kit, composição validada e reserva de stock pelo fluxo existente |
| `PATCH_SIMULACAO_PERFIS.sql` | 0061 | Simulação de perfis: `em_simulacao_de_perfil()` lê o cabeçalho `x-inuka-simulacao` e gatilhos `trg_inuka_simulacao_bloqueio` / `trg_inuka_simulacao_truncate` em todas as tabelas de `public` recusam INSERT/UPDATE/DELETE/TRUNCATE durante uma simulação (o modo fictício do browser nunca altera stock, vendas, pagamentos, comissões nem encomendas reais) |
| `PATCH_CATALOGO_INTEGRADO.sql` | 0062 | Catálogo integrado: gatilho `trg_produtos_catalogo_revenda` põe cada produto novo no catálogo de revenda (preço automático pelo desconto da empresa, editável); `stock_produtos` e `revendedor_catalogo` passam a devolver o stock nacional somado; `revenda_kit_referencias(p_kit_id, p_categoria)` lista as referências activas com stock para substituir num kit |
| `PATCH_KITS_9_NIVEIS.sql` | 0063 | Kits INUKA Business Partners 2027: escada de 9 níveis — acrescenta STARTER (7 un.), GROWTH (9 un.), ELITE ONLINE (50 un.) e PREMIUM ONLINE (60 un.), reordena os cinco existentes sem lhes alterar preços nem composição |
| `PATCH_MINIMO_5_UNIDADES.sql` | 0064 | Mínimo do pedido de revenda passa de 4 para 5 unidades nos acordos antigos (catálogo a grosso, kits e checkout), sem baixar a regra global de 10 unidades |
| `PATCH_MINIATURAS_3500.sql` | 0065 | Preço de aquisição do revendedor para «Miniaturas» actualizado de 3 000 Kz para 3 500 Kz, sem alterar preços de cliente nem os nove kits |
| `PATCH_CICLO_COMERCIAL_2027.sql` | 0066 | Renovação do ano comercial a 1 de Janeiro de 2027 e dos indicadores mensais ao dia 1; arquivo/comparação 2026 vs 2027; saldos financeiros intactos |

## Depois de executar

1. **Semear o catálogo**:
   ```bash
   node supabase/seed.mjs          # 11 categorias + 6 produtos [DEMO]
   node supabase/seed.mjs --limpar # remover os produtos [DEMO]
   node supabase/seed-provincias.mjs  # províncias nas contas + stock em Luanda e no Uíge
   ```
2. **Criar o primeiro gestor** (o utilizador já tem de estar registado na app):
   ```sql
   SELECT public.promote_to_manager('+244923000004');
   ```
3. **Promover vendedores**:
   ```sql
   SELECT public.promote_to_seller('+244923000003', 'Luanda');
   ```
4. Copiar `Project URL`, `anon key` e `service_role` para `apps/web/.env.local`.

## Patches

| Ficheiro | Motivo |
|---|---|
| `PATCH_desconto_promocional.sql` | `decide_discount` passou a calcular o limite sobre o preço atual (promocional) em vez do preço oficial. Sem isto, descontos em produtos já em promoção eram recusados indevidamente. |
| `PATCH_2026-10-31_correcoes.sql` | Permissões com `COALESCE` (falha de segurança), estado inicial da encomenda, limite de desconto no pedido, FKs `SET NULL`, `profiles_select` para pares de conversa. |
| `PATCH_designer.sql` | Ativa o estúdio de design numa base já criada. É a migração 0004 isolada. |
| `PATCH_APLICAR_TUDO.sql` | **Recomendado.** Correções de 2026-10-31 + estúdio de design numa só execução. Idempotente. |
| `PATCH_PROVINCIAS.sql` | **Obrigatório para a gestão multiprovincial.** É a migração 0005 isolada: províncias, colunas `provincia_id`, RLS provincial, stock por província e transferências. Sem ele o site mostra o aviso "falta aplicar a migração provincial". |
| `PATCH_COLABORADORES.sql` | **Obrigatório** para referências por província, comissões, metas e perfis de colaborador. É a migração 0006 isolada. |
| `PATCH_CONTEUDOS.sql` | **Obrigatório** para comunicados, testemunhos, promoções e formação INUKA. É a migração 0007 isolada: 10 tabelas, 26 políticas, 11 funções, 6 gatilhos, bucket `content-media` e as 9 categorias de formação. |
| `PATCH_TAXAS_PEDIDOS.sql` | **Obrigatório** para a taxa de comissão da empresa, confirmação de entrega pelo cliente e candidaturas a revendedor. É a migração 0008 isolada. |
| `PATCH_RESERVAS.sql` | **Obrigatório** para a carteira de clientes. É a migração 0009 isolada: o colaborador deixa de criar contas e passa a reservar (`reserved_customers`), a venda aceita um telefone sem conta (`sales.customer_phone`), e o registo do próprio cliente liga a reserva e herda as compras (`ligar_reserva_ao_cliente`, `minhas_compras`). |
| `PATCH_TAXA_ENTREGA.sql` | **Obrigatório** para a entrega ao domicílio com preço: gratuita no Uíge, 2 000 Kz nas outras províncias (`orders.delivery_fee`, `taxa_entrega()`). É a migração 0010 isolada. |
| `PATCH_CHAT_EQUIPA.sql` | **Obrigatório** para o chat separado: o cliente fala em privado com a gestão e os grupos são só de membros da empresa, geridos pela gerência. É a migração 0011 isolada. |
| `PATCH_STOCK_PUBLICO.sql` | **Obrigatório** para «Esgotado» aparecer a quem não tem conta (`stock_produtos`). É a migração 0012 isolada. |
| `PATCH_PERFIS_LOJA.sql` | **Obrigatório** para o perfil «vendedor de loja», a separação de competências, a eliminação de produtos com histórico e os comunicados no feed do cliente. É a migração 0013 isolada. |
| `PATCH_ELIMINAR_FORCADO.sql` | Elimina um produto **e o histórico dele** (linhas de encomenda, venda e reserva, e os registos que ficam vazios). Para produtos fictícios, de demonstração ou de teste. É a migração 0014 isolada. Depende da 0013. |
| `PATCH_PROMOCOES_LEVANTAMENTOS.sql` | **Obrigatório** para promoções por província, comissões por produto vendido e pedidos de levantamento. É a migração 0015 isolada: `preco_efetivo` como única regra de preço, `taxa_entrega`, `solicitar_levantamento`/`decidir_levantamento` e `levantamento_resumo`. Depende da 0013. |
| `PATCH_ELIMINAR_COLABORADOR.sql` | **Obrigatório** para a gestão poder eliminar um colaborador **e as vendas dele**: `impacto_eliminar_colaborador` (só lê) e `eliminar_colaborador` (apaga com auditoria). É a migração 0016 isolada. Depende da 0015. |
| `PATCH_CLIENTE_DA_VENDA.sql` | **Obrigatório** para o cliente da venda entrar sozinho na carteira: `garantir_cliente_na_carteira` passa a ser a única regra de exclusividade, `register_sale_by_phone` deixa de recusar números com conta e aceita o nome, e `ligar_reserva_ao_cliente` passa a aceitar o colaborador dono da reserva. É a migração 0017 isolada. Depende da 0015. |
| `PATCH_TAREFAS_GESTOR.sql` | **Obrigatório** para a ficha do colaborador ter tarefas, gestor responsável e correcção de vendas: tabela `colaborador_tarefas` (o colaborador só muda o estado), `gestores_para_colaborador`/`definir_gestor_colaborador` e a política que deixa a gestão corrigir as linhas de uma venda — com guarda para não mexer em vendas com a comissão paga. É a migração 0018 isolada. Depende da 0015. |
| `PATCH_FEED_CLIENTES.sql` | **Obrigatório** para o feed separado: `comunicado` e `formacao` passam a ser exclusivos da equipa (`kind_so_equipa`/`pode_ver_kind`), o cliente só vê promoções e testemunhos, e a gestão passa a ver **quem** reagiu em cada publicação (`conteudo_reacoes`). É a migração 0019 isolada. Depende da 0013. |
| `PATCH_VENDA_GESTOR.sql` | **Obrigatório** para a gestão atribuir vendas a um colaborador: `register_sale` e `register_sale_by_phone` ganham `p_seller_id` (nulo = fica com quem registou). A comissão, a carteira do cliente e a reserva do telefone passam a ir para o colaborador escolhido; só a gestão pode escolher, e um gestor provincial só dentro da sua província. É a migração 0020 isolada. Depende da 0017. |
| `PATCH_DESPESAS_INVESTIMENTO.sql` | **Obrigatório** para as despesas e investimento da empresa: tabela `despesas`, `registar_despesa`/`pagar_despesa`/`anular_despesa` e o terceiro destino do levantamento (`solicitar_levantamento` ganha `p_destino` e `p_despesa_id`). A comissão de um colaborador passa a poder pagar uma despesa da INUKA em vez de sair para a mão dele; a gestão também pode descontar uma despesa do saldo de um colaborador. O dinheiro continua a fechar-se num só livro (`commission_payouts`, com `method = 'despesa_empresa'`). É a migração 0021 isolada. Depende da 0015 e da 0020. |

### Ordem de aplicação numa base já existente

1. `PATCH_APLICAR_TUDO.sql` (se ainda não estiver aplicado)
2. `PATCH_PROVINCIAS.sql`
3. `PATCH_COLABORADORES.sql`
4. `PATCH_CONTEUDOS.sql`
5. `PATCH_TAXAS_PEDIDOS.sql`
6. `PATCH_RESERVAS.sql`
7. `PATCH_designer.sql` outra vez — acrescenta o gatilho que fecha a escrita do
   estúdio a quem não é gestão (o resto do ficheiro é idempotente)
8. `PATCH_TAXA_ENTREGA.sql`
9. `PATCH_CHAT_EQUIPA.sql`
10. `PATCH_STOCK_PUBLICO.sql`
11. `PATCH_PERFIS_LOJA.sql`
12. `PATCH_ELIMINAR_FORCADO.sql`
13. `PATCH_PROMOCOES_LEVANTAMENTOS.sql`
14. `PATCH_ELIMINAR_COLABORADOR.sql`
15. `PATCH_CLIENTE_DA_VENDA.sql`
16. `PATCH_TAREFAS_GESTOR.sql`
17. `PATCH_FEED_CLIENTES.sql`
18. `PATCH_VENDA_GESTOR.sql`
19. `PATCH_DESPESAS_INVESTIMENTO.sql`

`npm run estado` diz, item a item, o que ainda falta na base alojada.

A migração provincial **não apaga nada**. Os registos antigos ficam atribuídos à
província-sede (`is_default = true`, por omissão **Luanda**). Se a sede for
outra, mude antes de executar:

```sql
UPDATE public.provincias SET is_default = (codigo = 'UIG');
```

Depois, atribua as províncias às pessoas (ecrã **Gestão → Províncias** ou RPC):

```sql
SELECT public.assign_province('<uuid do utilizador>', '<uuid da província>');
```

## Funções RPC usadas pelo frontend

| Função | Quem chama | Efeito |
|---|---|---|
| `place_order(items, method, address, phone, notes, client_ref)` | Cliente | Cria encomenda, reserva stock, valida preços |
| `update_order_status(id, status, notes)` | Gestor / vendedor | Muda estado, converte reserva em saída, notifica |
| `my_orders()` | Cliente | Lista as suas encomendas |
| `create_reservation(items, expires_at, notes)` | Cliente | Reserva stock com expiração |
| `cancel_reservation(id)` | Cliente / gestor | Liberta stock reservado |
| `register_sale(items, customer, method, status, notes, client_ref)` | Vendedor | Venda idempotente, baixa de stock, snapshot do produto |
| `seller_stats(from, to)` | Vendedor | Indicadores do período |
| `link_customer_by_phone(phone)` | Vendedor | Associa cliente sem duplicar |
| `request_discount(product, price, reason)` | Cliente | Pedido de desconto |
| `decide_discount(id, approve, final_price)` | Gestor | Aprova/recusa respeitando limite |
| `get_or_create_direct_conversation(user)` | Cliente / vendedor | Abre chat sem duplicar |
| `mark_conversation_read(id)` | Todos | Marca como lido |
| `set_product_stock(product, qty, reason, provincia_id)` | Gestor | Ajuste de stock **da província** com movimento registado |
| `dashboard_stats(from, to, provincia_id)` | Gestor | Indicadores nacionais ou de uma província |
| `assign_province(user, provincia)` | Gestor | Atribui a província (valida quem atribui) |
| `province_overview()` | Administração nacional | Comparação de stock/vendas/equipas por província |
| `request_stock_transfer(product, from, to, qty, notes)` | Gestor | Pedido de transferência entre províncias |
| `decide_stock_transfer(id, approve)` | Administração nacional | Aprova/recusa e move as quantidades |
| `my_province()` / `is_national()` / `can_see_province()` / `can_manage_province()` | RLS | Identidade provincial usada nas políticas |
| `colaborador_painel(id, from, to)` | Colaborador / gestor | Cartões, séries de 6 meses, histórico e alertas de meta |
| `colaborador_ficha(id)` | Colaborador / gestor | Ficha completa (BI incluído) com verificação de permissão |
| `pesquisar_colaboradores(texto, provincia, municipio, estado, ordem)` | Gestor | Pesquisa por referência, nome, BI ou telefone |
| `colaboradores_overview(from, to)` | Gestor | Totais da rede, análise por província e ranking |
| `definir_meta(seller, provincia, inicio, fim, valor, vendas)` | Gestor | Meta individual ou da província |
| `pagar_comissoes(seller, metodo, notas)` | Gestor | Fecha as comissões pendentes num pagamento |
| `atualizar_perfil_colaborador(id, campos)` | Colaborador / gestor | Campos pessoais (próprio) e profissionais (gestão) |
| `proxima_referencia(provincia)` | Trigger | Próximo `INK-<código>-<número>` da província |
| `sync_push(operations)` | App mobile | Processa fila offline idempotente |
| `expire_reservations()` | Cron | Expira reservas vencidas |

## Segurança aplicada

- `role` nunca vem do cliente: no registo é sempre `customer`; metadados com `role` são ignorados.
- Alterar `role` ou `is_active` sem ser gestor levanta exceção `42501`.
- Operações administrativas diretas (SQL Editor / `service_role`, sem JWT) são permitidas para permitir o bootstrap.
- Funções `SECURITY DEFINER` com `search_path` fixo e validação interna de permissões.
- Preços e stock são sempre recalculados no servidor — o valor enviado pelo cliente é ignorado.
- `sale_items.product_snapshot` guarda nome e preço no momento da venda.
- `audit_logs` só tem política de SELECT para gestores; escrita apenas por trigger.

## Testes

```bash
cd supabase/tests && npm run check      # validação + 225 testes funcionais (PGlite)
node supabase/tests/live.test.mjs       # 30 testes de aceitação contra o Supabase real
```

| Suite | Alvo | Resultado |
|---|---|---|
| `validate.mjs` + `functional.test.mjs` | PostgreSQL em WASM (PGlite) | 225/225 |
| `live.test.mjs` | projeto Supabase real via HTTP | 30 testes |

A suite local corre sobre PGlite (PostgreSQL real em WASM) com stubs de `auth` e
`storage`, por isso não precisa de Docker nem de um projeto Supabase.

A suite ao vivo exercita Auth, PostgREST, RLS e RPC com JWT reais. Requer o
servidor web a correr (usa `POST /api/auth/registo`) e limpa os dados de teste
no início e no fim.
