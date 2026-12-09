/**
 * Validação da venda pela gestão (0042).
 *
 * O que se prova aqui é a regra de negócio, não o cosmética: uma venda por
 * validar não pode contar como venda nem como comissão, só a gestão muda o
 * estado, o pagamento só se confirma depois de validar, rejeitar devolve o
 * stock, e cada alteração fica com autor e hora.
 *
 *   node validacao_vendas.test.mjs ..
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

async function exec(sql) {
  await db.exec(sql);
}

async function q(sql) {
  const r = await db.query(sql);
  return r.rows;
}

async function um(sql) {
  return (await q(sql))[0];
}

async function asUser(userId, fn) {
  await exec("SET ROLE authenticated;");
  await q(`SELECT set_config('request.jwt.claim.sub', '${userId}', false);`);
  try {
    return await fn();
  } finally {
    await exec("RESET ROLE;");
    await q("SELECT set_config('request.jwt.claim.sub', '', false);");
  }
}

/** Chama uma RPC e devolve `{ ok }` ou `{ erro, codigo }`. */
async function rpc(userId, sql, params = []) {
  return asUser(userId, async () => {
    try {
      const { rows } = await db.query(sql, params);
      return { ok: rows[0]?.r ?? rows[0] };
    } catch (e) {
      return { erro: e.message, codigo: e.code };
    }
  });
}

const validar = (uid, id, decisao = "validada", motivo = null) =>
  rpc(
    uid,
    `SELECT public.validar_venda('${id}', '${decisao}', $1) AS r`,
    [motivo]
  );

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
for (const rel of [
  "tests/00_stub_supabase.sql",
  ...fs
    .readdirSync(dir)
    .filter((f) => f.endsWith(".sql"))
    .sort()
    .map((f) => "migrations/" + f),
]) {
  const sql = fs
    .readFileSync(path.join(root, rel), "utf8")
    .replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "");
  await db.exec(sql);
}

const MANAGER = "aaaaaaaa-0000-0000-0000-000000000001";
const SELLER = "aaaaaaaa-0000-0000-0000-000000000002";
const OUTRO = "aaaaaaaa-0000-0000-0000-000000000003";
const PROD = "bbbbbbbb-0000-0000-0000-000000000001";

const PROV = (await um(`SELECT id FROM public.provincias WHERE codigo = 'LDA'`)).id;

await exec(`
  INSERT INTO auth.users (id) VALUES ('${MANAGER}'), ('${SELLER}'), ('${OUTRO}');

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${MANAGER}', 'manager', 'Gestão Luanda', '+244923000001', '${PROV}'),
    ('${SELLER}',  'seller',  'Ana Vendedora', '+244923000002', '${PROV}'),
    ('${OUTRO}',   'seller',  'Bruno Vendedor', '+244923000003', '${PROV}')
  ON CONFLICT (id) DO UPDATE
    SET role = EXCLUDED.role, full_name = EXCLUDED.full_name,
        phone = EXCLUDED.phone, provincia_id = EXCLUDED.provincia_id;

  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${SELLER}', 'LDA-001', 0.10),
    ('${OUTRO}',  'LDA-002', 0.10)
  ON CONFLICT (id) DO UPDATE SET commission_rate = 0.10;

  INSERT INTO public.products (id, sku, name, official_price)
  VALUES ('${PROD}', 'SKU-1', 'Perfume', 10000);

  INSERT INTO public.inventory (product_id, provincia_id, quantity)
  VALUES ('${PROD}', '${PROV}', 100);
`);

/** Regista uma venda; devolve a resposta ou o erro. */
async function vender(uid, itens, sellerId = null, status = "paid") {
  return asUser(uid, async () => {
    try {
      const payload = JSON.stringify(itens).replace(/'/g, "''");
      const { rows } = await db.query(
        `SELECT public.register_sale('${payload}'::jsonb, NULL, 'cash', '${status}',
                                    NULL, NULL, $1) AS r`,
        [sellerId]
      );
      return { ok: rows[0].r };
    } catch (e) {
      return { erro: e.message, codigo: e.code };
    }
  });
}

/** Regista uma venda a indicar o estado (0046) — só a gestão o pode fazer. */
async function venderComEstado(uid, itens, sellerId, estado) {
  return asUser(uid, async () => {
    try {
      const payload = JSON.stringify(itens).replace(/'/g, "''");
      const { rows } = await db.query(
        `SELECT public.register_sale('${payload}'::jsonb, NULL, 'cash', 'pending',
                                    NULL, NULL, $1, $2) AS r`,
        [sellerId, estado]
      );
      return { ok: rows[0].r };
    } catch (e) {
      return { erro: e.message, codigo: e.code };
    }
  });
}

const stock = async () =>
  Number((await um(`SELECT quantity FROM public.inventory
                    WHERE product_id = '${PROD}' AND provincia_id = '${PROV}'`)).quantity);

const comissao = async (id) =>
  um(`SELECT amount, status, base_amount FROM public.sale_commissions WHERE sale_id = '${id}'`);

const resumo = async (uid, seller = SELLER) =>
  (await rpc(uid, `SELECT public.levantamento_resumo('${seller}') AS r`)).ok;

/* ================================================================== 1. nasce por validar */
console.log("\n--- 1. a venda nasce pendente de validação ---");
const v1 = await vender(SELLER, [{ product_id: PROD, quantity: 2 }]);
check("1. a venda é registada", v1.ok?.sale_id, JSON.stringify(v1));
check("1. e responde que está por validar", v1.ok?.estado === "pendente_validacao", String(v1.ok?.estado));

const linha1 = await um(`SELECT estado_venda, payment_status FROM public.sales WHERE id = '${v1.ok.sale_id}'`);
check("1. fica pendente de validação", linha1.estado_venda === "pendente_validacao", linha1.estado_venda);
check(
  "1. mesmo pedida como paga, não fica paga",
  linha1.payment_status === "pending",
  linha1.payment_status
);
check("1. não existe comissão", (await comissao(v1.ok.sale_id)) === undefined);
check("1. o stock já saiu", (await stock()) === 98, String(await stock()));

const r1 = await resumo(SELLER);
check("1. não conta como venda válida", Number(r1.vendas_validas) === 0, String(r1.vendas_validas));
check("1. aparece como por validar", Number(r1.vendas_por_validar) === 2, String(r1.vendas_por_validar));
check("1. o valor por validar é o da venda", Number(r1.valor_por_validar) === 20000, String(r1.valor_por_validar));
check("1. não há dinheiro nenhum", Number(r1.total_ganho) === 0 && Number(r1.disponivel) === 0);
check("1. não desbloqueia o levantamento", r1.habilitado === false && r1.situacao === "faltam_vendas");

const stats1 = (await rpc(SELLER, `SELECT public.seller_stats() AS r`)).ok;
check(
  "1. os indicadores do vendedor não a contam",
  Number(stats1.total_sales_value) === 0 && Number(stats1.sales_count) === 0,
  JSON.stringify(stats1)
);

/* ============================================ 2. o colaborador não confirma nada */
console.log("\n--- 2. o colaborador não valida nem paga ---");
const tVal = await validar(SELLER, v1.ok.sale_id, "validada");
check("2. o colaborador não valida", !tVal.ok, tVal.erro);
check("2. a base recusa com 42501", tVal.codigo === "42501", String(tVal.codigo));

const tPag = await rpc(SELLER, `SELECT public.confirmar_pagamento_venda('${v1.ok.sale_id}') AS r`);
check("2. o colaborador não confirma o pagamento", !tPag.ok, tPag.erro);
check("2. a base recusa com 42501", tPag.codigo === "42501", String(tPag.codigo));

const tReab = await rpc(SELLER, `SELECT public.reabrir_pagamento_venda('${v1.ok.sale_id}', NULL) AS r`);
check("2. nem reabre", !tReab.ok, tReab.erro);

// No Supabase o papel `authenticated` tem privilégios de leitura e escrita nas
// tabelas de `public` por omissão; a RLS é o que fecha as portas. Aqui dá-se o
// mesmo para os testes medirem a regra (o gatilho) e não a falta de privilégio.
await exec("GRANT SELECT, INSERT, UPDATE ON public.sales TO authenticated;");

const tDirecto = await rpc(
  SELLER,
  `UPDATE public.sales SET estado_venda = 'pago' WHERE id = '${v1.ok.sale_id}' RETURNING id AS r`
);
check("2. nem escreve o estado à mão", !tDirecto.ok, tDirecto.erro);

const tAnular = await rpc(
  SELLER,
  `UPDATE public.sales SET status = 'cancelled' WHERE id = '${v1.ok.sale_id}' RETURNING id AS r`
);
check("2. nem anula a própria venda", !tAnular.ok, tAnular.erro);

// A política `sales_insert_seller` deixa o colaborador inserir a sua própria
// venda na tabela. Se o gatilho não fechasse a porta do INSERT, bastava isto
// para criar uma venda já paga sem passar por ninguém.
const tForjada = await rpc(
  SELLER,
  `INSERT INTO public.sales (reference, seller_id, total_amount, payment_status, estado_venda)
   VALUES ('VND-FORJADA-1', '${SELLER}', 10000, 'paid', 'pago')
   RETURNING estado_venda AS r`
);
check("2. inserir a venda à mão não dá erro", !!tForjada.ok, tForjada.erro);
check(
  "2. mas nasce por validar na mesma",
  tForjada.ok === "pendente_validacao",
  String(tForjada.ok)
);

const forjada = await um(
  `SELECT estado_venda, payment_status, payment_confirmed_by
   FROM public.sales WHERE reference = 'VND-FORJADA-1'`
);
check("2. e não fica paga", forjada.payment_status === "pending", forjada.payment_status);
check("2. nem tem quem confirmou", forjada.payment_confirmed_by === null);

// A linha forjada sai do cenário: é só a prova da guarda.
await exec(`DELETE FROM public.sales WHERE reference = 'VND-FORJADA-1'`);
await exec("REVOKE SELECT, INSERT, UPDATE ON public.sales FROM authenticated;");

/* ================================================== 3. pagar sem validar não dá */
console.log("\n--- 3. sem validação não há pagamento ---");
const tSemValidar = await rpc(MANAGER, `SELECT public.confirmar_pagamento_venda('${v1.ok.sale_id}') AS r`);
check("3. a gestão também não paga sem validar", !tSemValidar.ok, tSemValidar.erro);
check(
  "3. e a mensagem diz o que falta",
  String(tSemValidar.erro ?? "").includes("Valide a venda"),
  tSemValidar.erro
);

/* ============================================================ 4. a gestão valida */
console.log("\n--- 4. a gestão valida ---");
const val1 = await validar(MANAGER, v1.ok.sale_id, "validada");
check("4. valida", val1.ok?.estado === "validada", JSON.stringify(val1));

const linha4 = await um(
  `SELECT estado_venda, payment_status, validada_por, validada_em
   FROM public.sales WHERE id = '${v1.ok.sale_id}'`
);
check("4. fica validada", linha4.estado_venda === "validada", linha4.estado_venda);
check("4. ainda não paga", linha4.payment_status === "pending", linha4.payment_status);
check("4. sabe-se quem validou", linha4.validada_por === MANAGER, String(linha4.validada_por));
check("4. e quando", !!linha4.validada_em, String(linha4.validada_em));

const com4 = await comissao(v1.ok.sale_id);
check("4. a comissão nasce agora", Number(com4?.amount) === 2000, JSON.stringify(com4));
check("4. sobre o total da venda", Number(com4?.base_amount) === 20000, String(com4?.base_amount));

const r4 = await resumo(SELLER);
check("4. já conta como venda válida", Number(r4.vendas_validas) === 2, String(r4.vendas_validas));
check("4. e saiu da fila", Number(r4.vendas_por_validar) === 0, String(r4.vendas_por_validar));
check("4. a comissão está por liquidar", Number(r4.comissoes_pendentes) === 2000, String(r4.comissoes_pendentes));
check("4. mas ainda não é dinheiro disponível", Number(r4.disponivel) === 0, String(r4.disponivel));

/* ================================================= 5. confirma-se o pagamento */
console.log("\n--- 5. a gestão confirma o pagamento ---");
const pag1 = await rpc(MANAGER, `SELECT public.confirmar_pagamento_venda('${v1.ok.sale_id}') AS r`);
check("5. confirma", pag1.ok?.estado === "pago", JSON.stringify(pag1));

const linha5 = await um(
  `SELECT estado_venda, payment_status, payment_confirmed_by FROM public.sales WHERE id = '${v1.ok.sale_id}'`
);
check("5. fica paga", linha5.estado_venda === "pago" && linha5.payment_status === "paid");
check("5. com o autor da confirmação", linha5.payment_confirmed_by === MANAGER);

const r5 = await resumo(SELLER);
check("5. a comissão passa a ganho", Number(r5.comissoes_ganhas) === 2000, String(r5.comissoes_ganhas));
check("5. e fica disponível", Number(r5.disponivel) === 2000, String(r5.disponivel));
check("5. o total ganho acompanha", Number(r5.total_ganho) === 2000, String(r5.total_ganho));

const pagDuplo = await rpc(MANAGER, `SELECT public.confirmar_pagamento_venda('${v1.ok.sale_id}') AS r`);
check("5. confirmar duas vezes é recusado", !pagDuplo.ok, pagDuplo.erro);

/* ================================================================ 6. rejeitar */
console.log("\n--- 6. rejeitar devolve o stock ---");
const v2 = await vender(SELLER, [{ product_id: PROD, quantity: 3 }]);
const stockAntes = await stock();
check("6. o stock saiu no registo", stockAntes === 95, String(stockAntes));

const semMotivo = await validar(MANAGER, v2.ok.sale_id, "rejeitada", null);
check("6. rejeitar sem motivo é recusado", !semMotivo.ok, semMotivo.erro);

const rej = await validar(MANAGER, v2.ok.sale_id, "rejeitada", "Cliente não apareceu");
check("6. rejeita", rej.ok?.estado === "rejeitada", JSON.stringify(rej));

const linha6 = await um(
  `SELECT estado_venda, motivo_rejeicao, rejeitada_por, payment_status
   FROM public.sales WHERE id = '${v2.ok.sale_id}'`
);
check("6. fica rejeitada", linha6.estado_venda === "rejeitada", linha6.estado_venda);
check("6. o motivo fica guardado", linha6.motivo_rejeicao === "Cliente não apareceu", linha6.motivo_rejeicao);
check("6. com quem rejeitou", linha6.rejeitada_por === MANAGER);
check("6. e nunca é paga", linha6.payment_status === "pending");

check("6. o stock voltou", (await stock()) === 98, String(await stock()));
const movRetorno = await um(
  `SELECT type, quantity FROM public.inventory_movements
   WHERE reference = (SELECT reference FROM public.sales WHERE id = '${v2.ok.sale_id}')
     AND type = 'return'`
);
check("6. com um movimento de devolução", Number(movRetorno?.quantity) === 3, JSON.stringify(movRetorno));

const com6 = await comissao(v2.ok.sale_id);
check("6. a comissão não conta", !com6 || com6.status === "cancelled", JSON.stringify(com6));

const r6 = await resumo(SELLER);
check("6. a venda rejeitada não conta", Number(r6.vendas_validas) === 2, String(r6.vendas_validas));
check("6. e aparece como rejeitada", Number(r6.vendas_rejeitadas) === 3, String(r6.vendas_rejeitadas));
check("6. o disponível não mudou", Number(r6.disponivel) === 2000, String(r6.disponivel));

const rejDupla = await validar(MANAGER, v2.ok.sale_id, "rejeitada", "outro motivo");
check("6. rejeitar duas vezes é recusado", !rejDupla.ok, rejDupla.erro);
check("6. e o stock não é devolvido duas vezes", (await stock()) === 98, String(await stock()));

/* ==================================================== 7. reabrir a validação */
console.log("\n--- 7. reabrir a validação ---");
const v3 = await vender(SELLER, [{ product_id: PROD, quantity: 1 }]);
await validar(MANAGER, v3.ok.sale_id, "validada");
check("7. validada tem comissão", Number((await comissao(v3.ok.sale_id))?.amount) === 1000);

const reab = await rpc(MANAGER, `SELECT public.reabrir_validacao('${v3.ok.sale_id}', 'engano') AS r`);
check("7. volta a ficar pendente", reab.ok?.estado === "pendente_validacao", JSON.stringify(reab));
check("7. a comissão deixa de contar", (await comissao(v3.ok.sale_id))?.status === "cancelled");

const r7 = await resumo(SELLER);
check("7. e a venda sai da conta", Number(r7.vendas_validas) === 2, String(r7.vendas_validas));
check("7. voltando à fila", Number(r7.vendas_por_validar) === 1, String(r7.vendas_por_validar));

const reval = await validar(MANAGER, v3.ok.sale_id, "validada");
check("7. validada de novo", reval.ok?.estado === "validada", JSON.stringify(reval));
check("7. a comissão volta a valer", Number((await comissao(v3.ok.sale_id))?.amount) === 1000);

/* ==================================================== 8. reabrir o pagamento */
console.log("\n--- 8. reabrir o pagamento ---");
await rpc(MANAGER, `SELECT public.confirmar_pagamento_venda('${v3.ok.sale_id}') AS r`);
const reabPag = await rpc(
  MANAGER,
  `SELECT public.reabrir_pagamento_venda('${v3.ok.sale_id}', 'valor errado') AS r`
);
check("8. volta a pendente de pagamento", reabPag.ok?.estado === "pendente_pagamento", JSON.stringify(reabPag));

const linha8 = await um(`SELECT estado_venda, payment_status FROM public.sales WHERE id = '${v3.ok.sale_id}'`);
check("8. não está paga", linha8.payment_status === "pending", linha8.payment_status);

const r8 = await resumo(SELLER);
check("8. continua a contar como venda", Number(r8.vendas_validas) === 3, String(r8.vendas_validas));
check("8. mas a comissão voltou a por liquidar", Number(r8.comissoes_pendentes) === 1000, String(r8.comissoes_pendentes));
check("8. o disponível desceu", Number(r8.disponivel) === 2000, String(r8.disponivel));

const rePag = await rpc(MANAGER, `SELECT public.confirmar_pagamento_venda('${v3.ok.sale_id}') AS r`);
check("8. e pode voltar a ser paga", rePag.ok?.estado === "pago", JSON.stringify(rePag));

/* ============================================================ 9. o histórico */
console.log("\n--- 9. histórico com autor e hora ---");
const hist = (await rpc(MANAGER, `SELECT public.historico_venda('${v3.ok.sale_id}') AS r`)).ok;
const tipos = (hist?.eventos ?? []).map((e) => e.tipo);
check("9. tem o registo", tipos[0] === "registo", JSON.stringify(tipos));
check("9. tem as validações e os pagamentos", tipos.includes("validacao") && tipos.includes("pagamento_confirmado"), JSON.stringify(tipos));
check("9. tem a reabertura", tipos.includes("validacao_reaberta") && tipos.includes("pagamento_pendente"), JSON.stringify(tipos));
check(
  "9. cada evento tem autor e data",
  (hist?.eventos ?? []).every((e) => e.em && (e.por || e.tipo === "registo")),
  JSON.stringify(hist?.eventos?.slice(0, 2))
);
check(
  "9. o autor vem com nome",
  (hist?.eventos ?? []).some((e) => e.por_nome === "Gestão Luanda"),
  JSON.stringify(hist?.eventos?.map((e) => e.por_nome))
);
check(
  "9. o motivo da reabertura fica no rasto",
  (hist?.eventos ?? []).some((e) => e.detalhe === "engano" || e.detalhe === "valor errado"),
  JSON.stringify(hist?.eventos?.map((e) => e.detalhe))
);

const histSeller = (await rpc(SELLER, `SELECT public.historico_venda('${v3.ok.sale_id}') AS r`)).ok;
check("9. o colaborador vê o histórico da sua venda", !!histSeller?.eventos?.length);

const histOutro = await rpc(OUTRO, `SELECT public.historico_venda('${v3.ok.sale_id}') AS r`);
check("9. outro colaborador não vê", !histOutro.ok, histOutro.erro);

/* ============================ 10. a gestão não passa pela fila (0046) */
console.log("\n--- 10. a venda da gestão nasce validada, não pendente ---");
const vGest = await vender(MANAGER, [{ product_id: PROD, quantity: 1 }], SELLER);
check("10. venda registada pela gestão", vGest.ok?.sale_id, JSON.stringify(vGest));
check(
  "10. não fica pendente de validação",
  vGest.ok?.estado === "validada",
  String(vGest.ok?.estado)
);

const linhaGest = await um(
  `SELECT estado_venda, payment_status, validada_por, validada_em
   FROM public.sales WHERE id = '${vGest.ok.sale_id}'`
);
check("10. fica validada", linhaGest.estado_venda === "validada", linhaGest.estado_venda);
check("10. mas não paga", linhaGest.payment_status === "pending", linhaGest.payment_status);
check("10. sabe-se quem a validou", linhaGest.validada_por === MANAGER, String(linhaGest.validada_por));
check("10. e quando", !!linhaGest.validada_em, String(linhaGest.validada_em));
check(
  "10. a comissão já conta",
  Number((await comissao(vGest.ok.sale_id))?.amount) === 1000,
  JSON.stringify(await comissao(vGest.ok.sale_id))
);

const vGestPaga = await venderComEstado(MANAGER, [{ product_id: PROD, quantity: 1 }], SELLER, "pago");
check("10. a gestão pode registar já paga", vGestPaga.ok?.estado === "pago", JSON.stringify(vGestPaga));

const linhaGestPaga = await um(
  `SELECT estado_venda, payment_status, payment_confirmed_by, validada_por
   FROM public.sales WHERE id = '${vGestPaga.ok.sale_id}'`
);
check("10. fica paga", linhaGestPaga.estado_venda === "pago" && linhaGestPaga.payment_status === "paid");
check("10. com quem confirmou o pagamento", linhaGestPaga.payment_confirmed_by === MANAGER);
check("10. e quem a validou", linhaGestPaga.validada_por === MANAGER);

const estadoInvalido = await venderComEstado(MANAGER, [{ product_id: PROD, quantity: 1 }], SELLER, "talvez");
check("10. um estado inventado é recusado", !estadoInvalido.ok, estadoInvalido.erro);
check("10. com 22023", estadoInvalido.codigo === "22023", String(estadoInvalido.codigo));

const SellerTenta = await venderComEstado(SELLER, [{ product_id: PROD, quantity: 1 }], null, "pago");
check("10. o colaborador não escolhe o estado", !SellerTenta.ok, SellerTenta.erro);
check("10. a base recusa com 42501", SellerTenta.codigo === "42501", String(SellerTenta.codigo));

const vLoja = await rpc(
  MANAGER,
  `SELECT public.registar_venda_loja('[{"product_id":"${PROD}","quantity":1}]'::jsonb,
     'dinheiro', NULL, NULL, NULL, '${PROV}', 'paid') AS r`
);
check("10. venda ao balcão", vLoja.ok?.sale_id, JSON.stringify(vLoja));
check(
  "10. a da gestão também não fica por validar",
  vLoja.ok?.estado === "validada",
  String(vLoja.ok?.estado)
);
const linhaLoja = await um(`SELECT estado_venda, payment_status FROM public.sales WHERE id = '${vLoja.ok.sale_id}'`);
check("10. e não fica paga só por ser ao balcão", linhaLoja.payment_status === "pending", linhaLoja.payment_status);

const vLojaSeller = await rpc(
  SELLER,
  `SELECT public.registar_venda_loja('[{"product_id":"${PROD}","quantity":1}]'::jsonb,
     'dinheiro', NULL, NULL, NULL, '${PROV}', 'paid') AS r`
);
check("10. o colaborador não vende ao balcão", !vLojaSeller.ok, vLojaSeller.erro);

/* ================================================= 11. a fila da gestão */
console.log("\n--- 11. a fila da gestão ---");
const vFila = await vender(SELLER, [{ product_id: PROD, quantity: 1 }]);
check("11. a venda do colaborador fica na fila", vFila.ok?.estado === "pendente_validacao", String(vFila.ok?.estado));

const fila = (await rpc(MANAGER, `SELECT public.vendas_gestao('por_validar') AS r`)).ok;
check("11. a fila tem só a do colaborador", Number(fila?.totais?.por_validar) === 1, JSON.stringify(fila?.totais));
check(
  "11. as linhas vêm com o estado",
  (fila?.linhas ?? []).every((l) => l.estado_venda === "pendente_validacao"),
  JSON.stringify(fila?.linhas?.map((l) => l.estado_venda))
);
check(
  "11. e com quem vendeu",
  (fila?.linhas ?? []).every((l) => !!l.seller_nome),
  JSON.stringify(fila?.linhas?.map((l) => l.seller_nome))
);

const filaSeller = await rpc(SELLER, `SELECT public.vendas_gestao('por_validar') AS r`);
check("11. o colaborador não abre a fila", !filaSeller.ok, filaSeller.erro);

/* ============================================ 12. as vendas antigas continuam */
console.log("\n--- 12. as vendas anteriores à 0042 ---");
const antigas = await um(
  `SELECT count(*)::int AS n FROM public.sales
   WHERE estado_venda = 'pendente_validacao' AND created_at < now() - interval '1 minute'`
);
check("12. nenhuma venda antiga ficou por validar", Number(antigas.n) === 0, String(antigas.n));

/* ------------------------------------------------------------- resultado */
console.log(
  failures === 0
    ? "\nTodos os testes da validação de vendas passaram."
    : `\n${failures} teste(s) falharam.`
);
process.exit(failures === 0 ? 0 : 1);
