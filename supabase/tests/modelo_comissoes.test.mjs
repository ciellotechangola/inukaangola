/**
 * Modelo oficial de comissões (0044).
 *
 * O que aqui se prova — e que não pode falhar em silêncio:
 *   1. o ciclo passa ao dia 5 só a partir do corte; antes disso nada muda;
 *   2. a comissão é MARGINAL: cada unidade paga a taxa do escalão em que cai;
 *   3. só vendas PAGAS contam para o escalão; validadas por receber não;
 *   4. a ordem é a do pagamento, não a da escrita da venda;
 *   5. uma comissão paga nunca é reescrita;
 *   6. prémios a partir de 20 unidades;
 *   7. parcerias: 15% do valor efectivamente pago, e só depois de aprovadas;
 *   8. revenda: mínimo de 10 unidades.
 *
 *   node modelo_comissoes.test.mjs ..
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
async function um(sql, params = []) { return (await q(sql, params))[0]; }
async function asUser(userId, fn) {
  await exec("SET ROLE authenticated;");
  await q(`SELECT set_config('request.jwt.claim.sub', '${userId}', false);`);
  try { return await fn(); }
  finally {
    await exec("RESET ROLE;");
    await q("SELECT set_config('request.jwt.claim.sub', '', false);");
  }
}
async function rpc(userId, sql, params = []) {
  return asUser(userId, async () => {
    try { return { ok: (await q(sql, params))[0]?.r }; }
    catch (e) { return { erro: e.message, codigo: e.code }; }
  });
}
const num = (v) => Number(v) || 0;

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
for (const rel of [
  "tests/00_stub_supabase.sql",
  ...fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort().map((f) => "migrations/" + f),
]) {
  const sql = fs.readFileSync(path.join(root, rel), "utf8")
    .replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "");
  await db.exec(sql);
}

const MANAGER = "aaaaaaaa-0000-0000-0000-000000000001";
const OWNER   = "11111111-2222-3333-4444-555555555555";
const SELLER  = "aaaaaaaa-0000-0000-0000-000000000002";
const OUTRO   = "aaaaaaaa-0000-0000-0000-000000000003";
const PROD    = "bbbbbbbb-0000-0000-0000-000000000001";
const PROV = (await um(`SELECT id FROM public.provincias WHERE codigo = 'LDA'`)).id;
const OUTRA_PROV = (await um(`SELECT id FROM public.provincias WHERE codigo <> 'LDA' LIMIT 1`)).id;

await exec(`
  INSERT INTO auth.users (id) VALUES ('${MANAGER}'), ('${OWNER}'), ('${SELLER}'), ('${OUTRO}');
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${MANAGER}', 'manager', 'Gestão Luanda', '+244923000001', '${PROV}'),
    ('${OWNER}',   'manager', 'Gestor Máximo', '+244930800698', '${PROV}'),
    ('${SELLER}',  'seller',  'Ana Vendedora', '+244923000002', '${PROV}'),
    ('${OUTRO}',   'seller',  'Bruno Vendedor', '+244923000003', '${OUTRA_PROV}')
  ON CONFLICT (id) DO UPDATE SET role = EXCLUDED.role, full_name = EXCLUDED.full_name,
                                 phone = EXCLUDED.phone, provincia_id = EXCLUDED.provincia_id;
  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${SELLER}', 'LDA-001', 0.10), ('${OUTRO}', 'LDA-002', 0.10);
  INSERT INTO public.products (id, sku, name, official_price, provincia_id)
    VALUES ('${PROD}', 'SKU-44', 'Perfume', 10000, '${PROV}');
  INSERT INTO public.inventory (product_id, provincia_id, quantity)
    VALUES ('${PROD}', '${PROV}', 1000);
`);

/* --------------------------------------- 0. a renovação de 1 de Janeiro */
console.log("\n--- 0. o novo ano comercial começa a 1 de Janeiro de 2027 ---");
const cfg = await um(`SELECT value FROM public.platform_settings WHERE key = 'ciclo_mensal'`);
check("0. o dia novo é 1", num(cfg.value.dia_inicio) === 1, JSON.stringify(cfg.value));
check("0. o dia antigo fica guardado", num(cfg.value.dia_inicio_antes) === 8);
check("0. o corte do dia é 2027-01-01", cfg.value.corte_dia_inicio === "2027-01-01", String(cfg.value.corte_dia_inicio));
check("0. 4 de Janeiro já é dia 1", (await um(`SELECT public.ciclo_inicio('2027-01-04'::date)::text AS r`)).r === "2027-01-01");
check("0. 1 de Janeiro abre o ciclo", (await um(`SELECT public.ciclo_inicio('2027-01-01'::date)::text AS r`)).r === "2027-01-01");

// A partir daqui o teste vive «depois» do corte: repõe o cenário histórico do
// dia 5 com as datas no passado para que as vendas de hoje já usem escalões.
await exec(`UPDATE public.platform_settings
            SET value = value || '{"dia_inicio":5,"corte_dia_inicio":"2026-01-05","renovar_a_partir":"2026-01-05"}'::jsonb
            WHERE key = 'ciclo_mensal'`);
const CICLO = (await um(`SELECT public.ciclo_inicio(CURRENT_DATE)::text AS r`)).r;
check("0. o ciclo corrente passou a começar ao dia 5", CICLO.endsWith("-05"), CICLO);

/* ------------------------------------------------------ 1. a tabela base */
console.log("\n--- 1. a tabela do Uíge ---");
const esc = await um(`SELECT public.escaloes_comissao(NULL) AS r`);
check("1. tem três escalões", esc.r.length === 3, JSON.stringify(esc.r));
check("1. 1 a 10 paga 10%", num(esc.r[0].taxa) === 0.10 && esc.r[0].min === 1 && esc.r[0].max === 10);
check("1. 11 a 18 paga 15%", num(esc.r[1].taxa) === 0.15 && esc.r[1].min === 11 && esc.r[1].max === 18);
check("1. 19 ou mais paga 18%", num(esc.r[2].taxa) === 0.18 && esc.r[2].min === 19 && esc.r[2].max === null);
check("1. a unidade 1 paga 10%", num(await um(`SELECT public.taxa_escalao(NULL, 1) AS r`).then((x) => x.r)) === 0.10);
check("1. a unidade 11 paga 15%", num((await um(`SELECT public.taxa_escalao(NULL, 11) AS r`)).r) === 0.15);
check("1. a unidade 19 paga 18%", num((await um(`SELECT public.taxa_escalao(NULL, 19) AS r`)).r) === 0.18);
check("1. a unidade 500 continua a 18%", num((await um(`SELECT public.taxa_escalao(NULL, 500) AS r`)).r) === 0.18);

/* ---------------------------------------------- 2. a conta marginal pura */
console.log("\n--- 2. uma venda que atravessa a fronteira ---");
const m = await um(`SELECT public.comissao_marginal(NULL, 0, '[{"qtd":12,"preco":10000}]'::jsonb) AS r`);
check("2. 12 unidades valem 13.000", num(m.r.amount) === 13000, JSON.stringify(m.r));
check("2. dez a 10% e duas a 15%", m.r.detalhe.length === 2 && num(m.r.detalhe[0].taxa) === 0.10 && num(m.r.detalhe[1].taxa) === 0.15, JSON.stringify(m.r.detalhe));
check("2. o detalhe soma o total", num(m.r.detalhe[0].valor) + num(m.r.detalhe[1].valor) === 13000);
const m2 = await um(`SELECT public.comissao_marginal(NULL, 8, '[{"qtd":5,"preco":10000}]'::jsonb) AS r`);
check("2. a começar na 8, 2 unidades a 10% e 3 a 15%", num(m2.r.detalhe[0].unidades) === 2 && num(m2.r.detalhe[1].unidades) === 3, JSON.stringify(m2.r.detalhe));
check("2. e vale 6.500", num(m2.r.amount) === 6500, String(m2.r.amount));

/* ------------------------------------------------------ 3. vendas reais */
console.log("\n--- 3. vendas reais e a ordem do pagamento ---");
async function vender(sellerId = SELLER, quantidade = 1, preco = null) {
  const item = preco === null
    ? { product_id: PROD, quantity: quantidade }
    : { product_id: PROD, quantity: quantidade, unit_price: String(preco) };
  const payload = JSON.stringify([item]).replace(/'/g, "''");
  return asUser(sellerId, async () => {
    const { rows } = await db.query(
      `SELECT public.register_sale('${payload}'::jsonb, NULL, 'cash', 'paid', NULL, NULL, $1) AS r`,
      [sellerId]
    );
    return rows[0].r.sale_id;
  });
}
const validar = (id) => rpc(MANAGER, `SELECT public.validar_venda('${id}', 'validada', NULL) AS r`);
const pagar = (id) => rpc(MANAGER, `SELECT public.confirmar_pagamento_venda('${id}') AS r`);
const com = async (id) => um(`SELECT rate, amount, status, unidades, escalao, detalhe FROM public.sale_commissions WHERE sale_id = '${id}'`);

const a = await vender(SELLER, 10);
await validar(a);
const antesDePagar = (await rpc(SELLER, `SELECT public.minha_produtividade('${SELLER}') AS r`)).ok;
check("3. uma venda validada por receber ainda não conta para o escalão", num(antesDePagar.unidades_pagas) === 0, String(antesDePagar.unidades_pagas));
check("3. mas já tem uma comissão provisória de 10.000", num((await com(a)).amount) === 10000, JSON.stringify(await com(a)));
await pagar(a);
const prod1 = (await rpc(SELLER, `SELECT public.minha_produtividade('${SELLER}') AS r`)).ok;
check("3. ao pagar, as 10 unidades passam a contar", num(prod1.unidades_pagas) === 10, JSON.stringify(prod1.unidades_pagas));
check("3. a venda vale 10.000 (tudo a 10%)", num((await com(a)).amount) === 10000);
check("3. o escalão é «10.0%»", (await com(a)).escalao === "10.0%", String((await com(a)).escalao));

const b = await vender(SELLER, 5);
await validar(b);
check("3. a venda seguinte já cai no escalão dos 15%", num((await com(b)).amount) === 7500, JSON.stringify(await com(b)));
await pagar(b);
check("3. e o ciclo tem 15 unidades", num((await rpc(SELLER, `SELECT public.minha_produtividade('${SELLER}') AS r`)).ok.unidades_pagas) === 15);

// Uma venda escrita DEPOIS mas paga ANTES passa à frente na ordem.
const c = await vender(SELLER, 5);
await validar(c);
// A terceira arranca na 16.ª unidade: 3 a 15% e as duas que faltam já a 18%.
check("3. a terceira, por receber, é provisória e atravessa o escalão", (await com(c)).status === "pending" && num((await com(c)).amount) === 8100, JSON.stringify(await com(c)));

/* --------------------------------------------------- 4. o prémio aos 20 */
console.log("\n--- 4. prémios a partir de 20 unidades ---");
const p15 = (await rpc(SELLER, `SELECT public.minha_produtividade('${SELLER}') AS r`)).ok;
check("4. faltam 5 para o prémio", num(p15.premio_falta) === 5, String(p15.premio_falta));
check("4. ainda não é elegível", p15.premio_elegivel === false);
check("4. o limiar é 20", num(p15.premio_unidades) === 20);
await pagar(c);
const p20 = (await rpc(SELLER, `SELECT public.minha_produtividade('${SELLER}') AS r`)).ok;
check("4. com 20 unidades fica elegível", p20.premio_elegivel === true, JSON.stringify(p20.unidades_pagas));
check("4. já não falta nada", num(p20.premio_falta) === 0);
check("4. a comissão do ciclo é 10.000 + 7.500 + 8.100", num(p20.comissao_ciclo) === 25600, String(p20.comissao_ciclo));

/* ------------------------------------- 5. a comissão paga não se reescreve */
console.log("\n--- 5. o que está pago não se toca ---");
const antes = num((await com(a)).amount);
await rpc(MANAGER, `SELECT public.pagar_comissoes('${SELLER}', NULL, 'teste') AS r`);
check("5. a comissão da venda A foi paga", (await com(a)).status === "paid");
const d = await vender(SELLER, 1);
await validar(d);
await pagar(d);
check("5. uma venda nova não reescreve a comissão paga", num((await com(a)).amount) === antes, `${antes} -> ${num((await com(a)).amount)}`);
check("5. a nova unidade cai no escalão dos 18% (21ª)", num((await com(d)).amount) === 1800, JSON.stringify(await com(d)));

/* ------------------------------------------------ 6. editar os escalões */
console.log("\n--- 6. a gestão edita a tabela ---");
const comoVendedor = await rpc(SELLER, `SELECT public.definir_escaloes('${PROV}', '[{"min":1,"max":5,"taxa":0.12},{"min":6,"max":null,"taxa":0.2}]'::jsonb) AS r`);
check("6. o colaborador não edita", !comoVendedor.ok && comoVendedor.codigo === "42501", String(comoVendedor.codigo));

const comBuraco = await rpc(MANAGER, `SELECT public.definir_escaloes('${PROV}', '[{"min":1,"max":5,"taxa":0.12},{"min":7,"max":null,"taxa":0.2}]'::jsonb) AS r`);
check("6. recusa escalões com buraco", !comBuraco.ok, comBuraco.erro);
const semFim = await rpc(MANAGER, `SELECT public.definir_escaloes('${PROV}', '[{"min":1,"max":5,"taxa":0.12},{"min":6,"max":9,"taxa":0.2}]'::jsonb) AS r`);
check("6. recusa uma tabela sem escalão aberto", !semFim.ok, semFim.erro);
const taxaMá = await rpc(MANAGER, `SELECT public.definir_escaloes('${PROV}', '[{"min":1,"max":null,"taxa":1.5}]'::jsonb) AS r`);
check("6. recusa taxa acima de 100%", !taxaMá.ok, taxaMá.erro);

const nova = await rpc(MANAGER, `SELECT public.definir_escaloes('${PROV}', '[{"min":1,"max":5,"taxa":0.12},{"min":6,"max":null,"taxa":0.2}]'::jsonb) AS r`);
check("6. a gestão grava a tabela da província", nova.ok?.length === 2, JSON.stringify(nova.ok));
check("6. a província passa a ter tabela própria", (await um(`SELECT public.escaloes_comissao('${PROV}') AS r`)).r.length === 2);
check("6. a outra província continua no padrão", (await um(`SELECT public.escaloes_comissao('${OUTRA_PROV}') AS r`)).r.length === 3);
check("6. a unidade 3 passou a 12%", num((await um(`SELECT public.taxa_escalao('${PROV}', 3) AS r`)).r) === 0.12);
check("6. o registo de auditoria existe", !!(await um(`SELECT 1 FROM public.audit_logs WHERE action = 'definir_escaloes_comissao'`)));

// Volta à tabela oficial para o resto do teste.
await rpc(MANAGER, `SELECT public.definir_escaloes('${PROV}', '[{"min":1,"max":10,"taxa":0.10},{"min":11,"max":18,"taxa":0.15},{"min":19,"max":null,"taxa":0.18}]'::jsonb) AS r`);

/* --------------------------------------------------------- 7. parcerias */
console.log("\n--- 7. parcerias empresariais ---");
const pedido = await rpc(SELLER, `SELECT public.registar_solicitacao_empresarial(
  'Cuca Brewery', 'Fornecimento de 200 kits de higiene', 500000,
  '5001234567', 'Sr. Silva', '+244923111999', 'compras@cuca.ao', 'Entrega em 30 dias') AS r`);
check("7. o colaborador regista", !!pedido.ok?.id, JSON.stringify(pedido));
check("7. a referência é EMP-", String(pedido.ok.referencia).startsWith("EMP-"), pedido.ok?.referencia);
const solId = pedido.ok.id;
check("7. nasce sem comissão", num((await um(`SELECT comissao_valor FROM public.solicitacoes_empresariais WHERE id = '${solId}'`)).comissao_valor) === 0);

const pagarAntes = await rpc(MANAGER, `SELECT public.confirmar_pagamento_solicitacao('${solId}', 500000) AS r`);
check("7. não se recebe uma solicitação por aprovar", !pagarAntes.ok, pagarAntes.erro);

const comoVendedorAprova = await rpc(SELLER, `SELECT public.decidir_solicitacao_empresarial('${solId}', 'aprovada', NULL) AS r`);
check("7. o colaborador não aprova", !comoVendedorAprova.ok, comoVendedorAprova.erro);

const aprova = await rpc(MANAGER, `SELECT public.decidir_solicitacao_empresarial('${solId}', 'aprovada', NULL) AS r`);
check("7. a gestão aprova", aprova.ok?.estado === "aprovada", JSON.stringify(aprova));

// A empresa paga menos do que a proposta: a comissão acompanha o que entrou.
const recebe = await rpc(MANAGER, `SELECT public.confirmar_pagamento_solicitacao('${solId}', 400000) AS r`);
check("7. recebe 400.000 de uma proposta de 500.000", num(recebe.ok.valor_pago) === 400000, JSON.stringify(recebe.ok));
check("7. a comissão é 15% do PAGO (60.000)", num(recebe.ok.comissao) === 60000, String(recebe.ok.comissao));
check("7. fica pendente de pagamento à pessoa", (await um(`SELECT comissao_estado FROM public.solicitacoes_empresariais WHERE id = '${solId}'`)).comissao_estado === "pendente");

const saldo = (await rpc(SELLER, `SELECT public.levantamento_resumo('${SELLER}') AS r`)).ok;
check("7. o saldo inclui a comissão da parceria", num(saldo.comissoes_parcerias) === 60000, String(saldo.comissoes_parcerias));

const minhas = (await rpc(SELLER, `SELECT public.minhas_parcerias() AS r`)).ok;
check("7. o colaborador vê a parceria", num(minhas.total) === 60000 && minhas.linhas.length === 1, JSON.stringify(minhas.total));
check("7. e o que está por receber", num(minhas.por_receber) === 60000);

const fila = (await rpc(MANAGER, `SELECT public.solicitacoes_gestao(NULL) AS r`)).ok;
check("7. a gestão vê a fila", num(fila.totais.pagas) === 1 && num(fila.totais.comissao) === 60000, JSON.stringify(fila.totais));

/* --------------------------------------- 8. o pagamento junta as origens */
console.log("\n--- 8. um pagamento, duas origens ---");
const antesPagar = num((await um(`SELECT COALESCE(SUM(amount),0) AS s FROM public.sale_commissions WHERE seller_id = '${SELLER}' AND status = 'pending'`)).s);
const pg = await rpc(MANAGER, `SELECT public.pagar_comissoes('${SELLER}', 'transferencia', 'mês de dezembro') AS r`);
check("8. o pagamento inclui as parcerias", num(pg.ok.parcerias) === 60000, JSON.stringify(pg.ok));
check("8. e as comissões de venda", num(pg.ok.vendas) === antesPagar, `${pg.ok.vendas} vs ${antesPagar}`);
check("8. o total é a soma das duas", num(pg.ok.amount) === antesPagar + 60000);
check("8. a parceria fica paga", (await um(`SELECT comissao_estado FROM public.solicitacoes_empresariais WHERE id = '${solId}'`)).comissao_estado === "paga");
check("8. e aponta para o recibo", !!(await um(`SELECT payout_id FROM public.solicitacoes_empresariais WHERE id = '${solId}'`)).payout_id);

/* ------------------------------------------------------- 9. revenda 10 */
console.log("\n--- 9. a revenda passa a 10 unidades ---");
check("9. a configuração diz 10", num((await um(`SELECT value FROM public.platform_settings WHERE key = 'revenda_minimo_unidades'`)).value.value) === 10);
check("9. o mínimo antigo também foi alinhado", num((await um(`SELECT value FROM public.platform_settings WHERE key = 'revenda_minimo'`)).value.value) === 10);
const def = await um(`SELECT column_default FROM information_schema.columns
                      WHERE table_schema='public' AND table_name='revendedores' AND column_name='minimo_unidades'`);
check("9. a coluna nasce a 10", String(def.column_default).includes("10"), String(def.column_default));
check("9. nenhum revendedor ficou abaixo de 10", num((await um(`SELECT COUNT(*) AS n FROM public.revendedores WHERE minimo_unidades < 10`)).n) === 0);

/* ------------------------------------------ 10. protecção financeira */
console.log("\n--- 10. nada se paga sobre o que não entrou ---");
const porValidar = await vender(SELLER, 3);
check("10. uma venda por validar não cria comissão", !(await com(porValidar)));
const rejeitada = await vender(SELLER, 3);
await rpc(MANAGER, `SELECT public.validar_venda('${rejeitada}', 'rejeitada', 'cliente desistiu') AS r`);
check("10. uma venda rejeitada não paga comissão", num((await com(rejeitada)).amount) === 0 && (await com(rejeitada)).status === "cancelled", JSON.stringify(await com(rejeitada)));

const naoAprovada = await rpc(SELLER, `SELECT public.registar_solicitacao_empresarial('Empresa X', 'Teste', 100000) AS r`);
await rpc(MANAGER, `SELECT public.decidir_solicitacao_empresarial('${naoAprovada.ok.id}', 'rejeitada', 'sem margem') AS r`);
check("10. uma parceria rejeitada não gera comissão",
  num((await um(`SELECT comissao_valor FROM public.solicitacoes_empresariais WHERE id = '${naoAprovada.ok.id}'`)).comissao_valor) === 0);

const semSaldo = await rpc(MANAGER, `SELECT public.pagar_comissoes('${SELLER}', NULL, NULL) AS r`);
check("10. sem comissões pendentes, o pagamento é recusado", !semSaldo.ok, semSaldo.erro);

/* ------------------------------------------------------- 11. o ranking */
console.log("\n--- 11. o ranking da gestão ---");
const rankResp = await rpc(MANAGER, `SELECT public.produtividade_gestao(NULL) AS r`);
if (rankResp.erro) console.log("ERRO RANK:", rankResp.erro);
const rank = rankResp.ok;
// Um gestor provincial vê só a sua província; o Bruno está noutra.
check("11. a gestão vê o ranking da sua província", Array.isArray(rank.ranking) && rank.ranking.length === 1, String(rank.ranking?.length));
check("11. a Ana está em primeiro", rank.ranking[0].nome === "Ana Vendedora", rank.ranking[0]?.nome);
check("11. com as unidades confirmadas", num(rank.ranking[0].unidades) === 21, String(rank.ranking[0].unidades));
check("11. e elegível para o prémio", rank.ranking[0].elegivel === true);
const rankNacional = await rpc(OWNER, `SELECT public.produtividade_gestao(NULL) AS r`);
check("11. o Gestor Máximo vê o ranking nacional", Array.isArray(rankNacional.ok?.ranking) && rankNacional.ok.ranking.length >= 2, String(rankNacional.ok?.ranking?.length));
const comoVendedorRank = await rpc(SELLER, `SELECT public.produtividade_gestao(NULL) AS r`);
check("11. o colaborador não vê o ranking", !comoVendedorRank.ok, comoVendedorRank.erro);

/* ================================================================ resumo */
console.log(`\n================ RESUMO ================`);
console.log(`Total: ${failures === 0 ? "tudo passou" : `${failures} falha(s)`}`);
await db.close();
process.exit(failures ? 1 : 0);
