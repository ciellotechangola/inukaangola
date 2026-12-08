# Visibilidade dos dados (RLS) — o «zero» que não é perda

## O que aconteceu

A lista de pedidos de revendedor apareceu a **zero**. Parecia que os pedidos
tinham desaparecido. Não tinham: o pedido `RV-2026-0001` (5 unidades,
75.000 Kz, estado «aprovado») continuou sempre na base.

O que disappeared foram as **políticas de acesso** (RLS). Uma tabela com RLS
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

`supabase/tests/reparar_rls.test.mjs` (27 asserções) faz o ciclo completo numa
base real: constrói, confirma que está tudo visível, reaplica a 0002 (não pode
esconder nada), simula o comportamento antigo (esconde), aplica
`REPARAR_RLS.sql` (volta a ver tudo) e confirma que **nenhuma linha mudou**.
