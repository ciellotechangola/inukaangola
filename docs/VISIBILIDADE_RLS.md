# Visibilidade dos dados (RLS) — o «zero» que não é perda

## O que aconteceu

A lista de pedidos de revendedor apareceu a **zero**. Parecia que os pedidos
tinham desaparecido. Não tinham: o pedido `RV-2026-0001` (5 unidades,
75.000 Kz, estado «aprovado») continuou sempre na base.

O que desapareceu foram as **políticas de acesso** (RLS). Uma tabela com RLS
ligado e sem políticas devolve zero linhas a toda a gente — só a
`service_role` lá chega. Na interface, isso é indistinguível de «não há
dados».

## A causa

A migração `0002_rls.sql` tinha um ciclo que apagava **todas** as políticas do
esquema `public` e só recriava as suas:

```sql
FOR p IN SELECT schemaname, tablename, policyname FROM pg_policies WHERE schemaname = 'public'
LOOP
  EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', ...);
END LOOP;
```

As migrações seguintes (0021, 0023, 0025, 0026, 0034…) acrescentam as suas
próprias políticas. Se a 0002 voltar a ser executada **depois** delas — por
exemplo colando a `parte-01.sql` por cima de uma base já completa —, essas
políticas são apagadas e não voltam.

Tabelas afectadas nesta ocorrência: `revendedor_pedidos`,
`revendedor_pedido_itens`, `revendedores`, `revendedor_candidaturas`,
`precos_revenda`, `lojas`, `despesas`, `saldos_contabilisticos`, `sale_events`.

## A correcção

1. **Causa raiz** — a 0002 passou a fazer `DROP POLICY IF EXISTS` explícito,
   um por cada política que ela própria cria (82). Deixou de apagar o que não
   é dela. Verificado: colar a `parte-01` por cima de uma base completa já não
   esconde nenhuma tabela (165 políticas intactas).

2. **Reparação** — `supabase/REPARAR_RLS.sql` (gerado por
   `node supabase/build-reparar-rls.mjs`). Reaplica, por ordem cronológica,
   **apenas** `ALTER TABLE … ROW LEVEL SECURITY`, `DROP POLICY` e
   `CREATE POLICY`. Não tem nenhuma instrução que apague ou altere linhas.

3. **Detecção** — `public.diagnostico_rls()` (0045) devolve, para a gestão, as
   tabelas com RLS, quantas linhas têm e quantas políticas têm. `sem_politica`
   é a lista de alarme. A interface mostra um aviso vermelho em
   `/gerente/pedidos` e `/gerente/revendedores` quando há alguma.

4. **Silêncio** — as páginas de gestão passaram a mostrar o erro de cada
   consulta. Antes, uma consulta que falhava deixava a lista vazia sem dizer
   nada.

## A primeira reparação estava incompleta

A primeira versão do `REPARAR_RLS.sql` tinha um defeito: o extractor só
reconhecia instruções que **começassem** por `CREATE POLICY`. As que vinham
precedidas de comentários ficavam de fora — mas os `DROP` correspondentes
entravam. Resultado: o ficheiro apagava 15 políticas sem as recriar, e quatro
tabelas ficaram escondidas depois de «reparadas»:
`notifications`, `audit_logs`, `conversations`, `discount_requests`.

As 9 tabelas originais ficaram reparadas; estas 4 apareceram depois, no
diagnóstico.

Corrigido em dois sítios:

- o extractor passou a ignorar os comentários do início de cada instrução;
- **verificação obrigatória**: o gerador conta os `CREATE POLICY` das
  migrações e os que extraiu, e recusa-se a gravar o ficheiro se não
  baterem certo. Um ficheiro de reparação incompleto deixa de ser possível.

O teste passou a ter três sentinelas (`notifications`, `conversations`,
`discount_requests`) e a exigir, depois da reparação, que
`diagnostico_rls()` não reporte **nenhuma** tabela com linhas sem política.

## Como aplicar numa base afectada

1. Supabase → SQL Editor → colar `supabase/REPARAR_RLS.sql` → RUN.
2. Confirmar com a sessão de um gestor:
   ```sql
   SELECT count(*) FROM public.revendedor_pedidos;
   SELECT public.diagnostico_rls() -> 'sem_politica';   -- tem de ser []
   ```

O ficheiro é idempotente: pode voltar a executar.

## Regras para não repetir

- **Nunca** colar uma parte do setup sozinha numa base que já tem migrações
  posteriores. Se for preciso, usar `REPARAR_RLS.sql`, que é inofensivo.
- Uma lista a zero **não** significa «não há dados». Antes de concluir isso,
  ver `diagnostico_rls()` ou contar com a `service_role`.
- Ao acrescentar políticas numa migração nova, não mexer na 0002.

## Testes

`supabase/tests/reparar_rls.test.mjs` (39 asserções) faz o ciclo completo numa
base real: constrói, confirma que está tudo visível, tenta reaplicar a 0002
(tem de ser recusada), reaplica-a com a excepção ligada (não pode esconder
nada), simula o comportamento antigo (esconde), aplica `REPARAR_RLS.sql`
(volta a ver tudo) e confirma que **nenhuma linha mudou**.

---

# Segunda ocorrência — a Central de Pedidos (0051)

## Três defeitos, um sintoma

A Central de Pedidos (`/gerente/pedidos`) mostrava zero encomendas com
registos na base. A auditoria à base real (3 encomendas, 1 pedido de grosso,
6 candidaturas a revendedor, 7 a colaborador) encontrou três causas
independentes:

1. **`sequencias_rastreio` sem política.** A 0048 ligou o RLS à tabela do
   contador de códigos e não criou política nenhuma. Ficou invisível para
   todos e o `diagnostico_rls()` passou a assinalá-la — o aviso que a gestão
   via. A escrita é feita por `gerar_codigo_rastreio()` (SECURITY DEFINER);
   faltava só a leitura. A 0051 acrescenta `sequencias_rastreio_select_dono`
   (só o proprietário lê) e retira os privilégios de escrita a `authenticated`.

2. **Contadores que não vinham da base.** As categorias mostravam o
   `length` das listas, e as listas têm um limite de 60. A partir da 61.ª
   encomenda o número deixava de ser o da base. A 0051 acrescenta
   `central_resumo()`, que conta na base **com o RLS de quem pergunta** —
   `SECURITY INVOKER`, de propósito: o número é o dos registos que aquela
   pessoa pode abrir, nem mais nem menos.

3. **Uma consulta ambígua parecia uma lista vazia.** `orders` tem duas
   chaves para `provincias` (`provincia_id` e `delivery_provincia_id`); um
   `select` com `provincia:provincias(nome)` responde 300 e devolve zero
   linhas. Passou a usar-se a chave explícita
   `provincias!orders_provincia_id_fkey`. E, mais importante, uma leitura que
   falha deixou de ser apresentada como «não há»: a categoria vai em `falhas`
   e o ecrã diz «não foi possível ler estes pedidos».

## O zero deixa de ser ambíguo

A página passou a mostrar o âmbito por extenso — «A ver: Luanda (a sua
província)» ou «A ver: Todo o país» — e quantas encomendas existem nesse
âmbito. Um gestor provincial com zero encomendas vê agora a explicação de que
as encomendas de outras províncias só são visíveis ao gestor nacional. Não é
um filtro novo: é o mesmo RLS, dito por palavras.

## A 0002 deixou de poder correr sozinha

A 0002 é de base. Numa base evoluída, repõe políticas antigas por cima das
actuais. Passou a recusar-se a correr quando `can_manage_province()` já existe
(0047+), com a indicação do caminho certo (`REPARAR_RLS.sql` ou o PATCH). Para
ferramentas e testes existe uma excepção explícita:

```sql
SELECT set_config('inuka.permitir_0002', 'on', false);
```

## Como aplicar

1. Supabase → SQL Editor → `supabase/PATCH_CENTRAL_PEDIDOS.sql` → RUN.
2. Confirmar com a sessão de um gestor:
   ```sql
   SELECT public.central_resumo();
   SELECT public.diagnostico_rls() -> 'sem_politica';   -- tem de ser []
   ```
3. A página `/gerente/pedidos` passa a mostrar os totais da base e o âmbito.

## Testes

`supabase/tests/central_pedidos.test.mjs` (41 asserções): contagens reais com
61 encomendas (acima do limite da lista), isolamento Luanda/Uíge/dono,
mensagens por responder, política do contador, ciclo completo
(criar → listar → abrir → mudar estado → histórico), resposta a um pedido de
grosso, decisão de uma candidatura e recusa do resumo a clientes e
revendedores.
