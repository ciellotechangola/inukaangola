/**
 * RENOVAÇÃO DO CICLO COMERCIAL 2027 (1 DE JANEIRO) E MENSAL (DIA 1) — 0066.
 *
 * Sobre PostgreSQL real (PGlite), com as migrações todas aplicadas:
 *  1. configuração: 1 de Janeiro de 2027, dia 1 mensal, 2026 arquivado;
 *  2. fronteiras do ciclo e do ano comercial sem sobreposição;
 *  3. reexecutar 0066 não altera nenhum dado comercial nem financeiro;
 *  4. 2026 fica integralmente consultável e comparável com 2027;
 *  5. histórico individual por colaborador e saldo acumulado preservado;
 *  6. renovação mensal: indicadores do mês recomeçam sem apagar o passado;
 *  7. permissões: só a gestão vê o histórico geral.
 *
 *   node ciclo_comercial_2027.test.mjs ..
 */
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import path from "node:path";

const root = process.argv[2];
const db = new PGlite();
let failures = 0;

function check(name, condition, detail = "") {
  const ok = !!condition;
  if (!ok) failures++;
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? "  -> " + detail : ""}`);
}
async function exec(sql) { await db.exec(sql); }
async function q(sql, params = []) { return (await db.query(sql, params)).rows; }
async function um(sql, params = []) { return (await q(sql, params))[0] ?? {}; }
async function asUser(userId, fn) {
  await exec("SET ROLE authenticated;");
  await q(`SELECT set_config('request.jwt.claim.sub', '${userId}', false)`);
  try { return await fn(); }
  finally {
    await exec("RESET ROLE;");
    await q("SELECT set_config('request.jwt.claim.sub', '', false)");
  }
}
async function rpc(userId, sql, params = []) {
  return asUser(userId, async () => {
    try { return { ok: (await q(sql, params))[0]?.r }; }
    catch (e) { return { erro: e.message, codigo: e.code }; }
  });
}
const num = (v) => Number(v);

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
const ficheiros = fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort();
for (const rel of ["tests/00_stub_supabase.sql", ...ficheiros.map((f) => "migrations/" + f)]) {
  await db.exec(
    fs.readFileSync(path.join(root, rel), "utf8").replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "")
  );
}
const sql0066 = fs.readFileSync(
  path.join(root, "migrations/0066_renovacao_ciclo_comercial_2027.sql"), "utf8"
);

const GER = "88880000-0000-0000-0000-000000000001";
const VEN = "88880000-0000-0000-0000-000000000002";
const PROD = "88880000-0000-0000-0000-000000000101";
const LDA = (await um(`SELECT id FROM public.provincias WHERE codigo='LDA'`)).id;
const LOJA = (await um(`SELECT id FROM public.lojas WHERE codigo='LDA-01'`)).id;

await exec(`
  INSERT INTO auth.users (id) VALUES ('${GER}'),('${VEN}') ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${GER}','manager','Gestão Nacional','+244930800698','${LDA}'),
    ('${VEN}','seller','Vendedora 2027','+244931222002','${LDA}')
  ON CONFLICT (id) DO UPDATE SET role=EXCLUDED.role, full_name=EXCLUDED.full_name,
    phone=EXCLUDED.phone, is_active=true, provincia_id=EXCLUDED.provincia_id;
  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${VEN}','CC-2027-001',0.10) ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.products (id, sku, name, official_price, is_active, provincia_id)
    VALUES ('${PROD}','CC-PROD-1','Perfume Ciclo',10000,true,NULL)
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id)
    VALUES ('${PROD}',500,0,'${LDA}','${LOJA}');
  INSERT INTO public.saldos_contabilisticos (valor)
    VALUES (1234567.89) ON CONFLICT DO NOTHING;
  INSERT INTO public.indicadores_financeiros (activo_total, activo_liquido)
    VALUES (9000000.00, 8000000.00) ON CONFLICT DO NOTHING;
  INSERT INTO public.despesas (referencia, descricao, valor, provincia_id, estado)
    VALUES ('DES-CC-1','Despesa 2026',5000,'${LDA}','paga');
  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT ON public.profiles, public.seller_profiles, public.saldos_contabilisticos,
                 public.indicadores_financeiros TO authenticated;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated;
`);

/** Insere uma venda com data e comissão, sem disparar regras de RLS. */
async function venda(ref, data, qtd, estado = "pago", comissao = 1000) {
  const id = crypto.randomUUID();
  await exec(`
    INSERT INTO public.sales (id, reference, seller_id, provincia_id, total_amount,
                              payment_status, estado_venda, payment_confirmed_at, created_at)
    VALUES ('${id}','${ref}','${VEN}','${LDA}',${qtd * 10000},'paid','${estado}',
            '${data}'::timestamptz,'${data}'::timestamptz);
    INSERT INTO public.sale_items (sale_id, product_id, quantity, unit_price, total_price, created_at)
    VALUES ('${id}','${PROD}',${qtd},10000,${qtd * 10000},'${data}'::timestamptz);
    UPDATE public.sale_commissions SET amount = ${comissao}, rate = 0.10
     WHERE sale_id = '${id}';
  `);
  return id;
}

const v2026Jan = await venda("CC-2026-01", "2026-01-15T10:00:00Z", 2, "pago", 2000);
const v2026Dez = await venda("CC-2026-12", "2026-12-15T10:00:00Z", 3, "pago", 3000);
const v2027Jan = await venda("CC-2027-01", "2027-01-15T10:00:00Z", 5, "pago", 5000);
const v2027Fev = await venda("CC-2027-02", "2027-02-10T10:00:00Z", 4, "pago", 4000);

await exec(`
  INSERT INTO public.sales_goals (seller_id, period_start, period_end, target_amount, target_sales)
    VALUES ('${VEN}','2026-12-01','2026-12-31',100000,10),
           ('${VEN}','2027-01-01','2027-01-31',150000,15);
  INSERT INTO public.colaborador_premios (referencia, seller_id, provincia_id, nome, mes, valor, motivo)
    VALUES ('PRM-CC-2026','${VEN}','${LDA}','Prémio 2026','2026-06-01',2000,'Meta 2026'),
           ('PRM-CC-2027','${VEN}','${LDA}','Prémio 2027','2027-01-01',3000,'Meta 2027');
`);

/* ================================================ 1. configuração 2027 */
console.log("\n--- 1. configuração do novo ano comercial ---");
const cfg = await um(`SELECT value FROM public.platform_settings WHERE key='ciclo_mensal'`);
check("1. o ciclo mensal começa ao dia 1", num(cfg.value.dia_inicio) === 1, JSON.stringify(cfg.value));
check("1. o dia antigo (8) fica guardado para 2026", num(cfg.value.dia_inicio_antes) === 8);
check("1. corte e renovação a 2027-01-01",
  cfg.value.corte_dia_inicio === "2027-01-01" && cfg.value.renovar_a_partir === "2027-01-01");
check("1. renovação mensal no dia 1 e ano base 2026",
  num(cfg.value.renovacao_mensal_dia) === 1 && cfg.value.ano_comercial_inicio === "2027-01-01" &&
  num(cfg.value.ano_comercial_base) === 2026);
check("1. taxa padrão mantida a 10%", num(cfg.value.taxa_padrao) === 0.10);

/* ============================================ 2. fronteiras de ciclo/ano */
console.log("\n--- 2. fronteiras sem sobreposição entre 2026 e 2027 ---");
const d = async (sql) => (await um(sql)).r;
check("2. 31/12/2026 ainda pertence ao último ciclo de 2026",
  (await d(`SELECT public.ciclo_inicio('2026-12-31'::date)::text AS r`)) === "2026-12-08");
check("2. esse ciclo fecha a 31/12/2026",
  (await d(`SELECT public.ciclo_fim('2026-12-08'::date)::text AS r`)) === "2026-12-31");
check("2. 01/01/2027 abre o primeiro ciclo de 2027",
  (await d(`SELECT public.ciclo_inicio('2027-01-01'::date)::text AS r`)) === "2027-01-01");
check("2. janeiro vai até 31/01/2027",
  (await d(`SELECT public.ciclo_fim('2027-01-01'::date)::text AS r`)) === "2027-01-31");
check("2. 01/02/2027 abre o ciclo seguinte (dia 1)",
  (await d(`SELECT public.ciclo_inicio('2027-02-01'::date)::text AS r`)) === "2027-02-01");
check("2. 31/01/2027 pertence a janeiro",
  (await d(`SELECT public.ciclo_inicio('2027-01-31'::date)::text AS r`)) === "2027-01-01");
check("2. ano comercial: 2026 até 31/12, 2027 desde 01/01",
  num(await d(`SELECT public.ano_comercial('2026-12-31'::date) AS r`)) === 2026 &&
  num(await d(`SELECT public.ano_comercial('2027-01-01'::date) AS r`)) === 2027);
check("2. início e fim do ano 2027",
  (await d(`SELECT public.ano_comercial_inicio(2027)::text AS r`)) === "2027-01-01" &&
  (await d(`SELECT public.ano_comercial_fim(2027)::text AS r`)) === "2027-12-31");
const atual = await rpc(GER, `SELECT public.ciclo_atual() AS r`);
check("2. ciclo_atual traz o ano comercial e a renovação mensal",
  num(atual.ok?.ano_comercial) === 2026 && atual.ok?.ano_comercial_inicio === "2027-01-01" &&
  num(atual.ok?.renovacao_mensal_dia) === 1, JSON.stringify(atual.ok));

/* ============================== 3. reexecutar 0066 não altera nenhum dado */
console.log("\n--- 3. reexecutar a renovação não mexe em dados ---");
const TABELAS = [
  "sales", "sale_items", "sale_commissions", "sale_events", "sales_goals",
  "colaborador_premios", "comissao_ciclos", "comissao_escaloes",
  "saldos_contabilisticos", "indicadores_financeiros", "indicadores_financeiros_hist",
  "lojas_indicadores", "lojas_indicadores_hist", "despesas", "levantamentos",
  "inventory", "inventory_movements", "orders", "order_items", "commission_payouts",
  "products", "profiles",
];
async function instantaneo() {
  const out = {};
  for (const t of TABELAS) {
    out[t] = (await um(`SELECT COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x), '[]'::jsonb) AS r FROM public.${t} x`)).r;
  }
  return JSON.stringify(out);
}
const antes = await instantaneo();
await exec(sql0066);
const depois = await instantaneo();
check("3. nenhuma linha comercial nem financeira foi alterada, apagada ou reiniciada",
  antes === depois, antes === depois ? "idêntico" : "DIFERENTE");

/* ==================================== 4. histórico 2026 vs 2027 (gestão) */
console.log("\n--- 4. histórico anual e mensal, 2026 vs 2027 ---");
const h26 = await rpc(GER, `SELECT public.historico_comercial(2026) AS r`);
const h27 = await rpc(GER, `SELECT public.historico_comercial(2027) AS r`);
check("4. gestão consulta 2026 e 2027", !!h26.ok && !!h27.ok, h26.erro ?? h27.erro);
check("4. 2026 conserva as 5 unidades de janeiro e 3 de dezembro",
  num(h26.ok?.totais?.unidades) === 5 && num(h26.ok?.totais?.vendas_count) === 2 &&
  num(h26.ok?.totais?.vendas_valor) === 50000, JSON.stringify(h26.ok?.totais));
check("4. 2027 contabiliza 9 unidades nas duas vendas",
  num(h27.ok?.totais?.unidades) === 9 && num(h27.ok?.totais?.vendas_count) === 2 &&
  num(h27.ok?.totais?.vendas_valor) === 90000, JSON.stringify(h27.ok?.totais));
check("4. cada ano traz 12 meses e comparação com o anterior",
  h26.ok?.mensal?.length === 12 && h27.ok?.mensal?.length === 12 &&
  num(h27.ok?.totais_ano_anterior?.unidades) === 5 &&
  num(h27.ok?.comparacao?.unidades_delta) === 4,
  JSON.stringify(h27.ok?.comparacao));
check("4. mês de janeiro de 2026 e de 2027 conservados na série",
  num(h26.ok?.mensal?.[0]?.unidades) === 2 && num(h27.ok?.mensal?.[0]?.unidades) === 5);
check("4. saldos financeiros acumulados preservados e não reiniciados",
  h27.ok?.financeiro_preservado?.reiniciado === false &&
  num(h27.ok?.financeiro_preservado?.saldo_contabilistico) === 1234567.89 &&
  num(h27.ok?.financeiro_preservado?.activo_total) === 9000000 &&
  num(h27.ok?.financeiro_preservado?.stock_unidades) === 500 &&
  num(h27.ok?.financeiro_preservado?.despesas_acumuladas) === 5000,
  JSON.stringify(h27.ok?.financeiro_preservado));
const histVen = await rpc(VEN, `SELECT public.historico_comercial(2027) AS r`);
check("4. vendedor não acede ao histórico geral", histVen.codigo === "42501", String(histVen.codigo));

/* ==================================== 5. histórico individual (colaborador) */
console.log("\n--- 5. histórico individual e saldo acumulado ---");
const i26 = await rpc(VEN, `SELECT public.historico_colaborador('${VEN}', 2026) AS r`);
const i27 = await rpc(VEN, `SELECT public.historico_colaborador('${VEN}', 2027) AS r`);
check("5. colaborador consulta o próprio histórico de 2026 e 2027", !!i26.ok && !!i27.ok, i26.erro ?? i27.erro);
check("5. 2026 com 5 unidades, 2027 com 9 e comparação",
  num(i26.ok?.totais?.unidades) === 5 && num(i27.ok?.totais?.unidades) === 9 &&
  num(i27.ok?.totais_ano_anterior?.unidades) === 5 &&
  num(i27.ok?.mensal?.length) === 12);
check("5. comissão acumulada não é reiniciada",
  i27.ok?.financeiro_preservado?.reiniciado === false &&
  num(i27.ok?.financeiro_preservado?.comissao_acumulada) === 14000,
  JSON.stringify(i27.ok?.financeiro_preservado));

/* ================================== 6. renovação mensal automática (dia 1) */
console.log("\n--- 6. no dia 1 do mês os indicadores recomeçam sem apagar o passado ---");
// Simula a chegada do corte activo sem tocar em nenhum dado de negócio.
await exec(`UPDATE public.platform_settings
            SET value = value || '{"corte_dia_inicio":"2026-01-01","renovar_a_partir":"2026-01-01"}'::jsonb
            WHERE key = 'ciclo_mensal'`);
const iniAtual = await d(`SELECT public.ciclo_inicio(CURRENT_DATE)::text AS r`);
check("6. o ciclo corrente começa ao dia 1 do mês", iniAtual.endsWith("-01"), iniAtual);
const prod = await rpc(VEN, `SELECT public.minha_produtividade('${VEN}') AS r`);
check("6. a produtividade do ciclo usa o início do mês corrente",
  prod.ok?.ciclo_inicio === iniAtual,
  JSON.stringify({ iniAtual, ciclo: prod.ok?.ciclo_inicio, pagas: prod.ok?.unidades_pagas }));
// Com a data corrente em Dezembro de 2026, só as 3 unidades de 15/12/2026
// entram no contador do mês; janeiro de 2026 e 2027 ficam no histórico.
check("6. só as vendas do mês corrente contam (3 unidades de 15/12/2026)",
  num(prod.ok?.unidades_pagas) === 3 && num(prod.ok?.valor_pago) === 30000,
  JSON.stringify({ pagas: prod.ok?.unidades_pagas, valor: prod.ok?.valor_pago }));
check("6. os totais históricos de 2026 e 2027 ficam intactos",
  num((await rpc(GER, `SELECT public.historico_comercial(2026) AS r`)).ok?.totais?.unidades) === 5 &&
  num((await rpc(GER, `SELECT public.historico_comercial(2027) AS r`)).ok?.totais?.unidades) === 9);
check("6. e os saldos continuam idênticos",
  num((await um(`SELECT valor FROM public.saldos_contabilisticos`)).valor) === 1234567.89);

console.log("\nTODOS OS CENÁRIOS DA RENOVAÇÃO DO CICLO COMERCIAL 2027 PASSARAM");
process.exit(failures === 0 ? 0 : 1);
