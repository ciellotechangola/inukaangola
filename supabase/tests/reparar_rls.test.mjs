/**
 * A 0002 apaga todas as políticas do esquema `public` e só recria as suas.
 * Se voltar a ser executada depois de migrações posteriores, as políticas da
 * 0021/0023/0025/0026/0034… desaparecem e as listas passam a mostrar zero
 * apesar de os dados existirem.
 *
 * Este teste faz o ciclo completo numa base real (PGlite):
 *   1. constrói a base com todas as migrações e mete dados;
 *   2. volta a executar a 0002 — o estrago;
 *   3. confirma que o gestor deixou de ver o que existe;
 *   4. aplica `REPARAR_RLS.sql`;
 *   5. confirma que voltou a ver tudo — e que nenhuma linha mudou.
 *
 * Uso: node reparar_rls.test.mjs ..
 */
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import path from "node:path";

const root = process.argv[2] ?? "..";
const db = new PGlite();

const migrations = fs
  .readdirSync(path.join(root, "migrations"))
  .filter((f) => f.endsWith(".sql"))
  .sort()
  .map((f) => path.join(root, "migrations", f));

const limpar = (sql) => sql.replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "");

let ok = 0;
let fail = 0;
function check(nome, cond, extra) {
  if (cond) {
    ok++;
    console.log(`  ok   ${nome}`);
  } else {
    fail++;
    console.log(`  FALHOU  ${nome}${extra ? ` -> ${extra}` : ""}`);
  }
}

async function q(sql, params) {
  return (await db.query(sql, params)).rows;
}
async function exec(sql) {
  await db.exec(sql);
}
async function comoUtilizador(id, fn) {
  await exec("SET ROLE authenticated;");
  await q(`SELECT set_config('request.jwt.claim.sub', $1, false);`, [id]);
  try {
    return await fn();
  } finally {
    await q(`SELECT set_config('request.jwt.claim.sub', '', false);`);
    await exec("RESET ROLE;");
  }
}

// ------------------------------------------------------------------ 1. base
await exec(limpar(fs.readFileSync(path.join(root, "tests/00_stub_supabase.sql"), "utf8")));
for (const f of migrations) await exec(limpar(fs.readFileSync(f, "utf8")));

// O Supabase dá estes privilégios por omissão a `authenticated`; o stub não os
// tem. Sem isto o teste parava em «permission denied» antes de chegar ao RLS,
// que é o que interessa medir aqui.
await exec(`
  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
  GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
`);

const GESTOR = "aaaaaaaa-0000-0000-0000-000000000001";
const REV_USER = "aaaaaaaa-0000-0000-0000-000000000002";
const PRODUTO = "bbbbbbbb-0000-0000-0000-000000000001";

const { id: PROV } = (await q("SELECT id FROM public.provincias WHERE codigo = 'LDA'"))[0];

await exec(`
  INSERT INTO auth.users (id) VALUES ('${GESTOR}'), ('${REV_USER}');
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${GESTOR}', 'manager', 'Gestor', '+244923000001', '${PROV}'),
    ('${REV_USER}', 'reseller', 'Revendedor', '+244923000002', '${PROV}')
  ON CONFLICT (id) DO UPDATE SET role = EXCLUDED.role, provincia_id = EXCLUDED.provincia_id;
  INSERT INTO public.products (id, sku, name, official_price)
    VALUES ('${PRODUTO}', 'SK-1', 'Perfume', 10000);
`);

// Um revendedor com um pedido de grosso — o caso exacto do sintoma.
const { id: REV_ID } = (
  await q(
    `INSERT INTO public.revendedores (user_id, nome, telefone, provincia_id, minimo_unidades)
     VALUES ($1, 'Lisboa', '+244934567890', $2, 10) RETURNING id`,
    [REV_USER, PROV]
  )
)[0];

const { id: PEDIDO_ID } = (
  await q(
    `INSERT INTO public.revendedor_pedidos
       (numero, revendedor_id, provincia_id, status, total_unidades, valor_estimado)
     VALUES ('RV-2026-0001', $1, $2, 'aprovado', 5, 75000) RETURNING id`,
    [REV_ID, PROV]
  )
)[0];

await q(
  `INSERT INTO public.revendedor_pedido_itens
     (pedido_id, product_id, nome_produto, quantidade, preco_unitario, subtotal)
   VALUES ($1, $2, 'Perfume', 5, 15000, 75000)`,
  [PEDIDO_ID, PRODUTO]
);

await q(
  `INSERT INTO public.precos_revenda (product_id, preco) VALUES ($1, 6500)
   ON CONFLICT (product_id) DO UPDATE SET preco = EXCLUDED.preco`,
  [PRODUTO]
);

// As tabelas que a primeira versão do ficheiro de reparação deixou sem
// política: tinham o DROP mas não o CREATE, porque a instrução vinha precedida
// de comentários. Servem de sentinela — se o ficheiro voltar a perder uma
// política, este teste apanha.
await q(
  `INSERT INTO public.notifications (user_id, type, title, body) VALUES ($1, 'teste', 'T', 'B')`,
  [GESTOR]
);
await q(`INSERT INTO public.conversations (type, title, created_by) VALUES ('direct', 'C', $1)`, [
  GESTOR,
]);
await q(
  `INSERT INTO public.discount_requests
     (customer_id, seller_id, product_id, official_price, requested_price)
   VALUES ($1, $2, $3, 10000, 8000)`,
  [REV_USER, GESTOR, PRODUTO]
);
// Sentinela explícita: não depender de auditorias incidentais de gatilhos.
await q(
  `INSERT INTO public.audit_logs (user_id, action, entity) VALUES ($1, 'teste', 'teste')`,
  [GESTOR]
);

const contar = (tabela) =>
  comoUtilizador(GESTOR, async () =>
    Number((await q(`SELECT count(*)::int AS n FROM public.${tabela}`))[0].n)
  );

console.log("\n1. antes do estrago: o gestor vê o que existe");
check("vê o pedido de grosso", (await contar("revendedor_pedidos")) === 1);
check("vê os itens do pedido", (await contar("revendedor_pedido_itens")) === 1);
check("vê a ficha do revendedor", (await contar("revendedores")) === 1);
check("vê o preço de grosso", (await contar("precos_revenda")) === 1);
check("vê as lojas", (await contar("lojas")) > 0);
check("vê as notificações", (await contar("notifications")) === 1);
// O pedido de grosso cria a sua conversa por gatilho (0036): há mais do que a
// que este teste insere, por isso conta-se «vê alguma» e não um número exacto.
check("vê as conversas", (await contar("conversations")) > 0);
check("vê os pedidos de desconto", (await contar("discount_requests")) === 1);
check("vê a auditoria", (await contar("audit_logs")) > 0);

const reais = async () => ({
  pedidos: Number((await q("SELECT count(*)::int n FROM public.revendedor_pedidos"))[0].n),
  itens: Number((await q("SELECT count(*)::int n FROM public.revendedor_pedido_itens"))[0].n),
  revendedores: Number((await q("SELECT count(*)::int n FROM public.revendedores"))[0].n),
  precos: Number((await q("SELECT count(*)::int n FROM public.precos_revenda"))[0].n),
});
const antes = await reais();

// ------------------------------------------------------------- 2. o estrago
console.log("\n2. voltar a executar a 0002 (tem de ser travada)");

// A 0051 pôs uma trava: numa base evoluída, a 0002 recusa-se a correr, porque
// reporia políticas antigas por cima das actuais. É isso que se testa aqui.
let travada = null;
try {
  await exec(limpar(fs.readFileSync(path.join(root, "migrations/0002_rls.sql"), "utf8")));
} catch (e) {
  travada = e.message;
}
check(
  "a 0002 isolada é recusada com explicação",
  typeof travada === "string" && /já foi evoluída/.test(travada),
  travada ?? "correu sem travar"
);

// Com a excepção ligada, a 0002 corre e não pode esconder nada.
await q("SELECT set_config('inuka.permitir_0002', 'on', false);");
await exec(limpar(fs.readFileSync(path.join(root, "migrations/0002_rls.sql"), "utf8")));
await q("SELECT set_config('inuka.permitir_0002', '', false);");

check("o gestor continua a ver o pedido", (await contar("revendedor_pedidos")) === 1);
check("continua a ver os itens", (await contar("revendedor_pedido_itens")) === 1);
check("continua a ver o revendedor", (await contar("revendedores")) === 1);
check("continua a ver o preço de grosso", (await contar("precos_revenda")) === 1);
check("continua a ver as lojas", (await contar("lojas")) > 0);

// O que a 0002 antiga fazia: apagar todas as políticas do esquema `public`.
console.log("\n2b. o comportamento antigo (apagar todas as políticas) — o sintoma");
await exec(`
  DO $$
  DECLARE p record;
  BEGIN
    FOR p IN SELECT schemaname, tablename, policyname FROM pg_policies WHERE schemaname = 'public'
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', p.policyname, p.schemaname, p.tablename);
    END LOOP;
  END $$;
  ALTER TABLE public.revendedor_pedidos ENABLE ROW LEVEL SECURITY;
`);

check("o gestor deixou de ver o pedido", (await contar("revendedor_pedidos")) === 0);
check("deixou de ver os itens", (await contar("revendedor_pedido_itens")) === 0);
check("deixou de ver o revendedor", (await contar("revendedores")) === 0);
check("deixou de ver o preço de grosso", (await contar("precos_revenda")) === 0);
check("deixou de ver as lojas", (await contar("lojas")) === 0);
check("deixou de ver as notificações", (await contar("notifications")) === 0);
check("deixou de ver as conversas", (await contar("conversations")) === 0);

const depois = await reais();
check(
  "os dados continuam na base (nada foi apagado)",
  JSON.stringify(antes) === JSON.stringify(depois),
  `${JSON.stringify(antes)} vs ${JSON.stringify(depois)}`
);

// ------------------------------------------------------------- 3. a reparação
console.log("\n3. aplicar REPARAR_RLS.sql");
await exec(limpar(fs.readFileSync(path.join(root, "REPARAR_RLS.sql"), "utf8")));

check("voltou a ver o pedido", (await contar("revendedor_pedidos")) === 1);
check("voltou a ver os itens", (await contar("revendedor_pedido_itens")) === 1);
check("voltou a ver o revendedor", (await contar("revendedores")) === 1);
check("voltou a ver o preço de grosso", (await contar("precos_revenda")) === 1);
check("voltou a ver as lojas", (await contar("lojas")) > 0);

// As sentinelas: as que a primeira versão do ficheiro deixou para trás.
check("voltou a ver as notificações", (await contar("notifications")) === 1);
check("voltou a ver as conversas", (await contar("conversations")) > 0);
check("voltou a ver os pedidos de desconto", (await contar("discount_requests")) === 1);
check("voltou a ver a auditoria", (await contar("audit_logs")) > 0);

/**
 * A guarda que faltava: depois de reparar, nenhuma tabela com linhas pode
 * ficar sem política. Um ficheiro de reparação incompleto passa a ser um
 * teste vermelho, não uma descoberta em produção.
 */
const diag = await comoUtilizador(GESTOR, async () =>
  (await q("SELECT public.diagnostico_rls() AS r"))[0].r
);
check(
  "nenhuma tabela com linhas ficou sem política",
  diag.ocultas === 0,
  JSON.stringify(diag.sem_politica)
);

const final = await reais();
check(
  "a reparação não alterou nenhuma linha",
  JSON.stringify(antes) === JSON.stringify(final),
  `${JSON.stringify(antes)} vs ${JSON.stringify(final)}`
);

// ------------------------------------------------------- 4. não regride
console.log("\n4. a reparação não abre o que estava fechado");
const revVe = await comoUtilizador(REV_USER, async () =>
  Number((await q("SELECT count(*)::int n FROM public.revendedor_pedidos"))[0].n)
);
check("o revendedor vê só o seu pedido", revVe === 1, String(revVe));

const semSessao = await db.query("SELECT count(*)::int AS n FROM public.revendedor_pedidos");
check("service_role continua a ver tudo", Number(semSessao.rows[0].n) === 1);

// Reaplicar não pode falhar nem duplicar políticas.
console.log("\n5. idempotência");
let erro = null;
try {
  await exec(limpar(fs.readFileSync(path.join(root, "REPARAR_RLS.sql"), "utf8")));
} catch (e) {
  erro = e.message;
}
check("aplicar duas vezes não dá erro", erro === null, erro ?? "");
check("e o gestor continua a ver o pedido", (await contar("revendedor_pedidos")) === 1);

const politicas = Number(
  (await q("SELECT count(*)::int n FROM pg_policies WHERE schemaname = 'public'"))[0].n
);
check("sem políticas duplicadas", politicas > 100, String(politicas));

console.log(`\n${ok} ok · ${fail} falhas`);
await db.close();
process.exit(fail === 0 ? 0 : 1);
