/**
 * Ciclo comercial 2027 (1 de Janeiro) e mensal (dia 1) + percentagem por venda (0043/0066).
 *
 * Aqui provamos duas coisas que não podem falhar em silêncio:
 *   1. o corte protege o passado — nada do que já estava muda;
 *   2. no ciclo novo, sem ninguém escrever, a taxa volta a 10% e a
 *      contagem mensal recomeça;
 *   3. a percentagem editada pela gestão vale só naquela venda, fica no
 *      histórico e mexe o saldo.
 *
 *   node ciclo_mensal.test.mjs ..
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
const SELLER  = "aaaaaaaa-0000-0000-0000-000000000002";
const OUTRO   = "aaaaaaaa-0000-0000-0000-000000000003";
const PROD    = "bbbbbbbb-0000-0000-0000-000000000001";
const PROV = (await um(`SELECT id FROM public.provincias WHERE codigo = 'LDA'`)).id;
const OUTRA_PROV = (await um(`SELECT id FROM public.provincias WHERE codigo <> 'LDA' LIMIT 1`)).id;

await exec(`
  INSERT INTO auth.users (id) VALUES ('${MANAGER}'), ('${SELLER}'), ('${OUTRO}');
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${MANAGER}', 'manager', 'Gestão Luanda', '+244923000001', '${PROV}'),
    ('${SELLER}',  'seller',  'Ana Vendedora', '+244923000002', '${PROV}'),
    ('${OUTRO}',   'seller',  'Bruno Vendedor', '+244923000003', '${PROV}')
  ON CONFLICT (id) DO UPDATE SET role = EXCLUDED.role, full_name = EXCLUDED.full_name,
                                 provincia_id = EXCLUDED.provincia_id;
  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${SELLER}', 'LDA-001', 0.10), ('${OUTRO}', 'LDA-002', 0.10);
  INSERT INTO public.products (id, sku, name, official_price, provincia_id)
    VALUES ('${PROD}', 'SKU-CICLO', 'Perfume', 10000, '${PROV}');
  INSERT INTO public.inventory (product_id, provincia_id, quantity)
    VALUES ('${PROD}', '${PROV}', 1000);
`);

async function vender(sellerId = SELLER, quantidade = 1, criadaEm = null) {
  const payload = JSON.stringify([{ product_id: PROD, quantity: quantidade }]).replace(/'/g, "''");
  const id = await asUser(sellerId, async () => {
    const { rows } = await db.query(
      `SELECT public.register_sale('${payload}'::jsonb, NULL, 'cash', 'paid', NULL, NULL, $1) AS r`,
      [sellerId]
    );
    return rows[0].r.sale_id;
  });
  // A data é escrita fora da sessão do colaborador: a RLS não deixa mexer na
  // venda à mão, e este é só um ajuste do cenário do teste.
  if (criadaEm) {
    await exec(`UPDATE public.sales SET created_at = '${criadaEm}' WHERE id = '${id}'`);
  }
  return id;
}
const validar = (id) => rpc(MANAGER,
  `SELECT public.validar_venda('${id}', 'validada', NULL) AS r`);
const comissao = async (id) => um(`SELECT rate, amount, status FROM public.sale_commissions WHERE sale_id = '${id}'`);
const taxaVenda = (id, taxa, motivo = null) => rpc(MANAGER,
  `SELECT public.definir_taxa_venda('${id}', $1, $2) AS r`, [taxa, motivo]);
const resumo = async (seller = SELLER) =>
  (await rpc(seller, `SELECT public.levantamento_resumo('${seller}') AS r`)).ok;

/* ================================================ 1. o corte a 1 de Janeiro */
console.log("\n--- 1. o novo ano comercial começa a 1 de Janeiro de 2027 ---");
const cfg = await um(`SELECT value FROM public.platform_settings WHERE key = 'ciclo_mensal'`);
check("1. a configuração existe", !!cfg, JSON.stringify(cfg));
check("1. o dia é 1 (o antigo, 8, fica guardado)", num(cfg.value.dia_inicio) === 1 && num(cfg.value.dia_inicio_antes) === 8, JSON.stringify(cfg.value));
check("1. a taxa padrão é 10%", num(cfg.value.taxa_padrao) === 0.10, String(cfg.value.taxa_padrao));
check("1. o ano comercial começa a 2027-01-01 e arquiva 2026",
  cfg.value.ano_comercial_inicio === "2027-01-01" && num(cfg.value.ano_comercial_base) === 2026,
  JSON.stringify(cfg.value));

const ini = (d) => um(`SELECT public.ciclo_inicio('${d}'::date)::text AS r`).then((x) => x.r);
check("1. 7 de Dezembro pertence ao ciclo de 8 de Novembro", (await ini("2026-12-07")) === "2026-11-08", await ini("2026-12-07"));
check("1. 8 de Dezembro abre o último ciclo do dia 8", (await ini("2026-12-08")) === "2026-12-08", await ini("2026-12-08"));
check("1. 4 de Janeiro já pertence ao ciclo de 1 de Janeiro", (await ini("2027-01-04")) === "2027-01-01", await ini("2027-01-04"));
check("1. 1 de Janeiro abre o primeiro ciclo de 2027", (await ini("2027-01-01")) === "2027-01-01", await ini("2027-01-01"));
check("1. e o ciclo de Janeiro vai até 31 de Janeiro", (await um(`SELECT public.ciclo_fim('2027-01-01'::date)::text AS r`)).r === "2027-01-31");
check("1. o último ciclo de 2026 fecha a 31 de Dezembro", (await um(`SELECT public.ciclo_fim('2026-12-08'::date)::text AS r`)).r === "2026-12-31");

const corte = await um(`SELECT value->>'renovar_a_partir' AS r FROM public.platform_settings WHERE key='ciclo_mensal'`);
check("1. o corte é 2027-01-01", corte.r === "2027-01-01", corte.r);
check("1. hoje ainda não renovou", (await um(`SELECT public.ciclo_renovacao_ativa()::text AS r`)).r === "false");

/* ================================== 2. nada muda antes do corte (o pedido) */
console.log("\n--- 2. a instalação não altera nada no passado ---");
// Taxa pessoal de 25% definida «antes»: continua a valer no ciclo corrente.
await exec(`UPDATE public.seller_profiles SET commission_rate = 0.25 WHERE id = '${SELLER}'`);
const antiga = await vender(SELLER, 1, "2026-12-08T10:00:00Z");
await validar(antiga);
check("2. a venda antiga usa a taxa pessoal de 25%", num((await comissao(antiga)).rate) === 0.25, JSON.stringify(await comissao(antiga)));
check("2. a comissão antiga é 2.500", num((await comissao(antiga)).amount) === 2500);
check("2. a taxa da RPC continua a ser a pessoal", num((await rpc(SELLER, `SELECT public.taxa_comissao_efetiva('${SELLER}') AS r`)).ok) === 0.25);
check("2. a janela dos painéis ainda é o mês do calendário", (await um(`SELECT public.periodo_inicio()::date::text AS r`)).r === "2026-12-01", (await um(`SELECT public.periodo_inicio()::date::text AS r`)).r);

/* ============================= 3. o corte chega: toda a gente volta a 10% */
console.log("\n--- 3. no ciclo novo, sem ninguém escrever, todos voltam a 10% ---");
// Simula a chegada do dia 8 movendo só a data de corte — nenhuma taxa é alterada.
await exec(`UPDATE public.platform_settings
            SET value = jsonb_set(value, '{renovar_a_partir}', '"2026-12-08"')
            WHERE key = 'ciclo_mensal'`);
check("3. a renovação está ativa", (await um(`SELECT public.ciclo_renovacao_ativa()::text AS r`)).r === "true");
check("3. a janela passa a começar ao dia 8", (await um(`SELECT public.periodo_inicio()::date::text AS r`)).r === "2026-12-08", (await um(`SELECT public.periodo_inicio()::date::text AS r`)).r);
check("3. a taxa do colaborador volta a 10%", num((await rpc(SELLER, `SELECT public.taxa_comissao_efetiva('${SELLER}') AS r`)).ok) === 0.10);
check("3. a comissão antiga NÃO foi alterada", num((await comissao(antiga)).rate) === 0.25, JSON.stringify(await comissao(antiga)));
check("3. nem a taxa pessoal antiga foi apagada", num((await um(`SELECT commission_rate FROM seller_profiles WHERE id='${SELLER}'`)).commission_rate) === 0.25);

const nova = await vender(SELLER, 1, "2027-01-10T10:00:00Z");
await validar(nova);
check("3. a venda do ciclo novo usa 10%", num((await comissao(nova)).rate) === 0.10, JSON.stringify(await comissao(nova)));
check("3. e a comissão é 1.000", num((await comissao(nova)).amount) === 1000);
check("3. a venda antiga continua com 25%", num((await comissao(antiga)).rate) === 0.25);

/* ================================= 4. a taxa de um ciclo, só naquele ciclo */
console.log("\n--- 4. a taxa definida para um ciclo não passa para o seguinte ---");
await asUser(MANAGER, async () => {
  await q(`SELECT public.definir_taxa_colaborador('${SELLER}', 0.15)`);
});
check("4. a taxa do ciclo corrente é 15%", num((await rpc(SELLER, `SELECT public.taxa_comissao_efetiva('${SELLER}') AS r`)).ok) === 0.15);
check("4. a taxa pessoal antiga não foi mexida", num((await um(`SELECT commission_rate FROM seller_profiles WHERE id='${SELLER}'`)).commission_rate) === 0.25);
check("4. a linha do ciclo existe", !!(await um(`SELECT 1 FROM public.comissao_ciclos WHERE seller_id='${SELLER}' AND ciclo_inicio='2026-12-08'`)));
const dla = await um(`SELECT public.taxa_comissao_efetiva_em('${SELLER}', '2027-02-10'::timestamptz) AS r`);
check("4. no ciclo seguinte volta a 10% sem apagar nada", num(dla.r) === 0.10, String(dla.r));
const dAntes = await um(`SELECT public.taxa_comissao_efetiva_em('${SELLER}', '2026-11-10'::timestamptz) AS r`);
check("4. antes do corte, a pessoal antiga continua", num(dAntes.r) === 0.25, String(dAntes.r));

/* ============================ 5. a percentagem de UMA venda, só a gestão */
console.log("\n--- 5. editar a percentagem de uma venda ---");
const v1 = await vender(SELLER, 2, "2026-12-09T10:00:00Z");
await validar(v1);
check("5. nasce com a taxa do ciclo (15%)", num((await comissao(v1)).rate) === 0.15);

const comoVendedor = await rpc(SELLER,
  `SELECT public.definir_taxa_venda('${v1}', 0.30, 'quero mais') AS r`);
check("5. o colaborador não altera a percentagem", !comoVendedor.ok, comoVendedor.erro);
check("5. a base recusa com 42501", comoVendedor.codigo === "42501", String(comoVendedor.codigo));

const editado = await taxaVenda(v1, 0.30, "Venda feita com desconto acordado");
check("5. a gestão altera", editado.ok?.taxa === 0.30, JSON.stringify(editado));
check("5. a resposta diz que é manual", editado.ok?.manual === true);
check("5. a comissão recalculada é 6.000", num((await comissao(v1)).amount) === 6000, JSON.stringify(await comissao(v1)));
check("5. a taxa da venda é 30%", num((await comissao(v1)).rate) === 0.30);
const saldo1 = await resumo();
// A taxa de ciclo de 15% (passo 4) manda em TODAS as vendas do ciclo — é isso
// que a torna uma regra do mês e não um retoque de uma venda. A antiga desce
// de 2.500 para 1.500, a nova fica em 1.000 e a editada em 6.000.
check("5. o saldo acompanha (1.500 + 1.000 + 6.000)", num(saldo1.total_ganho) === 8500, String(saldo1.total_ganho));

const outra = await vender(SELLER, 1, "2026-12-09T11:00:00Z");
await validar(outra);
check("5. a outra venda do mesmo colaborador fica a 15% do ciclo", num((await comissao(outra)).rate) === 0.15, JSON.stringify(await comissao(outra)));
check("5. e o outro colaborador fica na taxa padrão", num((await rpc(OUTRO, `SELECT public.taxa_comissao_efetiva('${OUTRO}') AS r`)).ok) === 0.10);

const historico = (await rpc(MANAGER, `SELECT public.historico_venda('${v1}') AS r`)).ok;
const tipos = historico.eventos.map((e) => e.tipo);
check("5. o histórico regista a alteração", tipos.includes("taxa_alterada"), JSON.stringify(tipos));
const ev = historico.eventos.find((e) => e.tipo === "taxa_alterada");
check("5. diz de onde veio e para onde foi", ev?.de === "automática" && ev?.para === "0.3000", JSON.stringify(ev));
const motivos = await um(`SELECT taxa_manual_motivo FROM public.sales WHERE id = '${v1}'`);
check("5. fica o motivo", ev?.detalhe === "Venda feita com desconto acordado", `evento=${ev?.detalhe} venda=${motivos?.taxa_manual_motivo}`);
check("5. fica quem fez", ev?.por_nome === "Gestão Luanda", String(ev?.por_nome));

/* ================================ 6. limites da edição manual */
console.log("\n--- 6. a edição não atropela o fluxo ---");
check("6. recusa taxa acima de 100%", !(await taxaVenda(v1, 1.5)).ok);
check("6. recusa taxa negativa", !(await taxaVenda(v1, -0.1)).ok);
check("6. aceita limpar a percentagem (volta à do ciclo)", (await taxaVenda(v1, null, "volvemos atrás")).ok?.taxa === 0.15);
check("6. sem manual, a comissão volta a 15%", num((await comissao(v1)).rate) === 0.15);
check("6. o histórico guarda também a limpeza", (await rpc(MANAGER, `SELECT public.historico_venda('${v1}') AS r`)).ok.eventos.filter((e) => e.tipo === "taxa_alterada").length === 2);
check("6. esse evento diz «automática» no destino", (await rpc(MANAGER, `SELECT public.historico_venda('${v1}') AS r`)).ok.eventos.filter((e) => e.tipo === "taxa_alterada")[1].para === "automática");

const inexistente = "cccccccc-0000-0000-0000-000000000001";
check("6. recusa venda inexistente", !(await taxaVenda(inexistente, 0.2)).ok);

// Uma venda por validar aceita a taxa, que só entra em vigor quando for validada.
const porValidar = await vender(SELLER, 1, "2026-12-10T10:00:00Z");
check("6. aceita definir taxa antes de validar", (await taxaVenda(porValidar, 0.20)).ok?.taxa === 0.20);
check("6. ainda não cria comissão", !(await comissao(porValidar)));
await validar(porValidar);
check("6. ao validar, usa a 20% definida", num((await comissao(porValidar)).rate) === 0.20, JSON.stringify(await comissao(porValidar)));

// Comissão paga não se mexe.
const paga = await vender(SELLER, 1, "2026-12-11T10:00:00Z");
await validar(paga);
await rpc(MANAGER, `SELECT public.confirmar_pagamento_venda('${paga}') AS r`);
await rpc(MANAGER, `SELECT public.pagar_comissoes('${SELLER}', NULL, 'teste') AS r`);
const jaPaga = await taxaVenda(paga, 0.50);
check("6. recusa alterar uma comissão já paga", !jaPaga.ok, jaPaga.erro);
check("6. a mensagem explica porquê", String(jaPaga.erro ?? "").includes("já foi paga"), jaPaga.erro);

/* ==================================== 7. a vista e as contagens do ciclo */
console.log("\n--- 7. a vista nova e os contadores ---");
check("7. a vista vê a coluna manual", (await um(`SELECT taxa_comissao_manual FROM public.vendas_validadas LIMIT 1`)) !== undefined);
const rFim = await resumo();
check("7. o resumo traz o início do ciclo", rFim.ciclo_inicio === "2026-12-08", String(rFim.ciclo_inicio));
check("7. e o fim (31 de Dezembro, sem sobrepor 2027)", rFim.ciclo_fim === "2026-12-31", String(rFim.ciclo_fim));
check("7. as vendas do ciclo não são as acumuladas", num(rFim.vendas_ciclo) < num(rFim.vendas_validas), `${rFim.vendas_ciclo} < ${rFim.vendas_validas}`);
check("7. a gestão vê a taxa na fila", (await rpc(MANAGER, `SELECT public.vendas_gestao(NULL, '${SELLER}', 10) AS r`)).ok.linhas.some((l) => num(l.taxa) > 0));

/* ================================================================ resumo */
console.log(`\n================ RESUMO ================`);
console.log(`Total: ${failures === 0 ? "tudo passou" : `${failures} falha(s)`}`);
await db.close();
process.exit(failures ? 1 : 0);
