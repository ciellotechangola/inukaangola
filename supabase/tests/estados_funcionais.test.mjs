/**
 * 0053 — TODOS OS ESTADOS FUNCIONAIS DO PEDIDO.
 *
 * Testa, nos dois métodos de recebimento, que o gestor consegue gravar
 * qualquer estado do fluxo (incluindo saltar passos), que o cliente vê e
 * confirma o recebimento, e que continuam proibidas as regressões, os
 * estados da outra modalidade, os estados antigos e o cancelamento depois
 * de expedido.
 *
 *   node estados_funcionais.test.mjs ..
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
const j = (v) => JSON.stringify(v).replace(/'/g, "''");
const mudar = (uid, id, estado, nota = null) =>
  rpc(uid, `SELECT public.update_order_status('${id}', '${estado}'::public.order_status, ${nota ? `'${nota}'` : "NULL"}) AS r`);
const estadoDe = async (id) => (await um(`SELECT status::text FROM public.orders WHERE id='${id}'`)).status;

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
for (const rel of [
  "tests/00_stub_supabase.sql",
  ...fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort().map((f) => "migrations/" + f),
]) {
  await db.exec(
    fs.readFileSync(path.join(root, rel), "utf8").replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "")
  );
}

const LDA = (await um(`SELECT id FROM public.provincias WHERE codigo='LDA'`)).id;
const BGL = (await um(`SELECT id FROM public.provincias WHERE codigo='BGL'`)).id;
const CLI = "99991000-0000-0000-0000-000000000001";
const CLI2 = "99991000-0000-0000-0000-000000000002";
const GEST = "99991000-0000-0000-0000-000000000003";
const OUTRO = "99991000-0000-0000-0000-000000000004";
const PROD = "99991000-0000-0000-0000-000000000101";

await exec(`
  INSERT INTO auth.users (id) VALUES ('${CLI}'),('${CLI2}'),('${GEST}'),('${OUTRO}')
    ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin) VALUES
    ('${CLI}','customer','Cliente Teste','+244921100001','${LDA}',false),
    ('${CLI2}','customer','Cliente Dois','+244921100002','${LDA}',false),
    ('${GEST}','manager','Dono Inuka','+244930800698','${LDA}',true),
    ('${OUTRO}','customer','Cliente Benguela','+244921100004','${BGL}',false)
  ON CONFLICT (id) DO UPDATE SET
    role = EXCLUDED.role, full_name = EXCLUDED.full_name, phone = EXCLUDED.phone,
    provincia_id = EXCLUDED.provincia_id, is_national_admin = EXCLUDED.is_national_admin,
    is_active = true;
  INSERT INTO public.products (id, sku, name, official_price, is_active, provincia_id)
    VALUES ('${PROD}','EST-001','Perfume Estados',10000,true,NULL)
    ON CONFLICT (id) DO UPDATE SET is_active = true;
  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id)
    VALUES ('${PROD}',50,0,'${LDA}');
  GRANT SELECT, INSERT, UPDATE ON public.orders TO authenticated;
  GRANT SELECT, INSERT ON public.order_status_history TO authenticated;
  GRANT SELECT ON public.notifications, public.audit_logs, public.inventory_movements TO authenticated;
`);

const stockLda = async () =>
  Number((await um(`SELECT quantity FROM public.inventory WHERE product_id='${PROD}' AND provincia_id='${LDA}'`)).quantity);
const movimentos = async (id) => {
  const o = await um(`SELECT tracking_code, reference FROM public.orders WHERE id='${id}'`);
  return Number((await um(`SELECT count(*)::int n FROM public.inventory_movements WHERE type = 'out' AND reference IN ('${o.tracking_code}', '${o.reference}')`)).n);
};

/* ============================================ A. RETIRADA NA LOJA (SEQUENCIAL) */
console.log("\n--- A. retirada na loja: pending → confirmed → preparing → ready_pickup → delivered → completed ---");
const ret = await rpc(CLI, `SELECT public.place_order('${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'pickup') AS r`);
check("A1. pedido de retirada criado", !!ret.ok?.order_id, ret.erro);
check("A1. começa pendente", (await estadoDe(ret.ok.order_id)) === "pending");

for (const [estado, rotulo] of [
  ["confirmed", "Confirmado"],
  ["preparing", "Em preparação"],
  ["ready_pickup", "Pronto para retirada"],
  ["delivered", "Entregue"],
  ["completed", "Concluído"],
]) {
  const r = await mudar(GEST, ret.ok.order_id, estado, `Passo ${estado}`);
  check(`A2. gestor grava ${estado}`, r.ok?.changed === true && r.ok?.rotulo === rotulo, r.erro ?? JSON.stringify(r.ok));
  check(`A2. base tem ${estado}`, (await estadoDe(ret.ok.order_id)) === estado);
}
const linhaRet = await um(`SELECT status::text, delivered_at, completed_at FROM public.orders WHERE id='${ret.ok.order_id}'`);
check("A3. delivered_at e completed_at gravados", !!linhaRet.delivered_at && !!linhaRet.completed_at, JSON.stringify(linhaRet));
const histRet = await q(`SELECT status::text, previous_status::text, changed_by, created_at FROM public.order_status_history WHERE order_id='${ret.ok.order_id}' ORDER BY created_at, id`);
const estadosHist = [...new Set(histRet.map((h) => h.status))];
check("A3. histórico guarda os 6 estados (sem duplicados)", estadosHist.length === 6 && histRet.length === 6, `linhas=${histRet.length} estados=${JSON.stringify(estadosHist)}`);
check("A3. histórico tem responsável e data", histRet.filter((h) => h.changed_by === GEST).length === 5 && histRet.every((h) => !!h.created_at), JSON.stringify(histRet.map((h) => h.changed_by)));
check("A3. não há estados antigos no histórico", histRet.every((h) => !["picked_up", "shipped", "in_transit", "arrived"].includes(h.status)));
const fechado = await mudar(GEST, ret.ok.order_id, "delivered");
check("A4. encomenda concluída não regride", fechado.codigo === "22023", fechado.erro);
const clienteMuda = await mudar(CLI, ret.ok.order_id, "cancelled");
check("A4. cliente não altera encomenda fechada", clienteMuda.codigo === "42501" || clienteMuda.codigo === "22023", clienteMuda.erro);

/* ============================================ B. ENTREGA AO CLIENTE (SEQUENCIAL) */
console.log("\n--- B. entrega ao cliente: pending → confirmed → preparing → in_delivery → delivered → completed ---");
const ent = await rpc(CLI, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 2 }])}'::jsonb, 'delivery', NULL, NULL, NULL, NULL,
  '${LDA}', 'Luanda', 'Maianga', 'Rua Direita', 'Perto do mercado') AS r`);
check("B1. pedido de entrega criado", !!ent.ok?.order_id, ent.erro);

const semTaxa = await mudar(GEST, ent.ok.order_id, "in_delivery");
check("B2. sem taxa confirmada não sai para entrega", semTaxa.codigo === "22023" && /taxa/i.test(semTaxa.erro ?? ""), semTaxa.erro);
await rpc(GEST, `SELECT public.definir_taxa_encomenda('${ent.ok.order_id}', 1500, 'Zona urbana') AS r`);
const semTotal = await mudar(GEST, ent.ok.order_id, "in_delivery");
check("B2. taxa nova exige confirmação do cliente", semTotal.codigo === "22023" && /confirmar/i.test(semTotal.erro ?? ""), semTotal.erro);
const confirmou = await rpc(CLI, `SELECT public.confirmar_total_encomenda('${ent.ok.order_id}') AS r`);
check("B2. cliente confirma novo total", confirmou.ok?.alterado === true, confirmou.erro);

for (const [estado, rotulo] of [
  ["confirmed", "Confirmado"],
  ["preparing", "Em preparação"],
  ["in_delivery", "Em entrega"],
  ["delivered", "Entregue"],
  ["completed", "Concluído"],
]) {
  const r = await mudar(GEST, ent.ok.order_id, estado);
  check(`B3. gestor grava ${estado}`, r.ok?.changed === true && r.ok?.rotulo === rotulo, r.erro ?? JSON.stringify(r.ok));
}
const histEnt = await q(`SELECT status::text FROM public.order_status_history WHERE order_id='${ent.ok.order_id}' ORDER BY created_at, id`);
const estadosEnt = [...new Set(histEnt.map((h) => h.status))];
check("B4. histórico da entrega com os 6 estados do fluxo", estadosEnt.length === 6 && estadosEnt.every((x) => ["pending", "confirmed", "preparing", "in_delivery", "delivered", "completed"].includes(x)), JSON.stringify(estadosEnt));
const histTransicoes = await um(`SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${ent.ok.order_id}' AND status::text <> previous_status::text`);
check("B4. uma linha por transição (sem duplicados)", Number(histTransicoes.n) === 5, JSON.stringify(histTransicoes));
const notifCli = await asUser(CLI, async () =>
  Number((await um(`SELECT count(*)::int n FROM public.notifications WHERE user_id='${CLI}' AND title ILIKE '%concluída%'`)).n)
);
check("B4. cliente foi notificado da conclusão", notifCli >= 1, `n=${notifCli}`);

/* ============================================ C. SALTAR PASSOS (AVANÇO DIRECTO) */
console.log("\n--- C. avanço directo (saltar passos) e stock uma só vez ---");
const antes = await stockLda();
const salto = await rpc(CLI, `SELECT public.place_order('${j([{ product_id: PROD, quantity: 3 }])}'::jsonb, 'pickup') AS r`);
const r1 = await mudar(GEST, salto.ok.order_id, "preparing");
check("C1. pending → preparing permitido", r1.ok?.changed === true && r1.ok?.salto === true, r1.erro ?? JSON.stringify(r1.ok));
check("C1. base gravou preparing", (await estadoDe(salto.ok.order_id)) === "preparing");
const r2 = await mudar(GEST, salto.ok.order_id, "completed");
check("C2. preparing → completed permitido (salto sobre Entregue)", r2.ok?.changed === true && r2.ok?.salto === true, r2.erro ?? JSON.stringify(r2.ok));
const linhaSalto = await um(`SELECT status::text, delivered_at, completed_at, payment_status::text FROM public.orders WHERE id='${salto.ok.order_id}'`);
check("C2. entregue/concluído registados", linhaSalto.status === "completed" && !!linhaSalto.delivered_at && !!linhaSalto.completed_at, JSON.stringify(linhaSalto));
const depois = await stockLda();
check("C3. stock descontado uma só vez (3 un.)", antes - depois === 3, `antes=${antes} depois=${depois}`);
check("C3. um só movimento de saída", (await movimentos(salto.ok.order_id)) === 1, String(await movimentos(salto.ok.order_id)));

const saltoEnt = await rpc(CLI, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'delivery', NULL, NULL, NULL, NULL,
  '${LDA}', 'Luanda', 'Talatona', 'Rua Nova', 'Centro') AS r`);
await rpc(GEST, `SELECT public.definir_taxa_encomenda('${saltoEnt.ok.order_id}', 1000, NULL) AS r`);
await rpc(CLI, `SELECT public.confirmar_total_encomenda('${saltoEnt.ok.order_id}') AS r`);
const r3 = await mudar(GEST, saltoEnt.ok.order_id, "delivered");
check("C4. entrega: pending → delivered permitido", r3.ok?.changed === true && r3.ok?.salto === true, r3.erro ?? JSON.stringify(r3.ok));
const r4 = await mudar(GEST, saltoEnt.ok.order_id, "completed");
check("C4. entregue → concluído permitido", r4.ok?.changed === true, r4.erro);

/* ============================================ D. REGRESSÕES E ESTADOS INCOMPATÍVEIS */
console.log("\n--- D. regressões, modalidade errada e estados antigos ---");
const reg = await rpc(CLI, `SELECT public.place_order('${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'pickup') AS r`);
await mudar(GEST, reg.ok.order_id, "preparing");
const volta = await mudar(GEST, reg.ok.order_id, "confirmed");
check("D1. preparing → confirmed recusado", volta.codigo === "22023" && /Transição de estado inválida/i.test(volta.erro ?? ""), volta.erro);
check("D1. estado não mudou", (await estadoDe(reg.ok.order_id)) === "preparing");
const entregaEmRetirada = await mudar(GEST, reg.ok.order_id, "in_delivery");
check("D2. retirada recusa «em entrega»", entregaEmRetirada.codigo === "22023" && /retirada/i.test(entregaEmRetirada.erro ?? ""), entregaEmRetirada.erro);
for (const antigo of ["picked_up", "shipped", "in_transit", "arrived"]) {
  const r = await mudar(GEST, reg.ok.order_id, antigo);
  check(`D3. estado antigo ${antigo} recusado`, r.codigo === "22023" && /descontinuado/i.test(r.erro ?? ""), r.erro);
}
const regEnt = await rpc(CLI, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'delivery', NULL, NULL, NULL, NULL,
  '${LDA}', 'Luanda', 'Cazenga', 'Rua X', 'Escola') AS r`);
await rpc(GEST, `SELECT public.definir_taxa_encomenda('${regEnt.ok.order_id}', 1000, NULL) AS r`);
await rpc(CLI, `SELECT public.confirmar_total_encomenda('${regEnt.ok.order_id}') AS r`);
await mudar(GEST, regEnt.ok.order_id, "preparing");
const retiradaEmEntrega = await mudar(GEST, regEnt.ok.order_id, "ready_pickup");
check("D4. entrega recusa «pronto para retirada»", retiradaEmEntrega.codigo === "22023" && /entrega/i.test(retiradaEmEntrega.erro ?? ""), retiradaEmEntrega.erro);
const outro = await mudar(OUTRO, regEnt.ok.order_id, "confirmed");
check("D5. outro cliente/gestão sem permissão", outro.codigo === "42501" || outro.codigo === "22023", outro.erro);
const clientePrep = await mudar(CLI, regEnt.ok.order_id, "in_delivery");
check("D5. cliente não conduz logística", clientePrep.codigo === "42501", clientePrep.erro);

/* ============================================ E. CANCELAMENTO */
console.log("\n--- E. cancelamento antes e depois de sair ---");
const canc = await rpc(CLI, `SELECT public.place_order('${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'pickup') AS r`);
const c1 = await mudar(CLI, canc.ok.order_id, "cancelled", "Desisti");
check("E1. cliente cancela cedo", c1.ok?.changed === true && (await estadoDe(canc.ok.order_id)) === "cancelled", c1.erro);
const c2 = await mudar(GEST, canc.ok.order_id, "confirmed");
check("E2. cancelada não reabre", c2.codigo === "22023", c2.erro);
const cancTarde = await rpc(CLI, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'delivery', NULL, NULL, NULL, NULL,
  '${LDA}', 'Luanda', 'Kilamba', 'Rua Y', 'Praça') AS r`);
await rpc(GEST, `SELECT public.definir_taxa_encomenda('${cancTarde.ok.order_id}', 1000, NULL) AS r`);
await rpc(CLI, `SELECT public.confirmar_total_encomenda('${cancTarde.ok.order_id}') AS r`);
await mudar(GEST, cancTarde.ok.order_id, "in_delivery");
const c3 = await mudar(GEST, cancTarde.ok.order_id, "cancelled");
check("E3. não cancela depois de sair para entrega", c3.codigo === "22023" && /saiu/i.test(c3.erro ?? ""), c3.erro);

/* ============================================ F. CONFIRMAÇÃO DE RECEBIMENTO */
console.log("\n--- F. «Confirmo que recebi» — opcional, a partir de Entregue ---");
const rec = await rpc(CLI, `SELECT public.place_order('${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'pickup') AS r`);
const antesDeEntregar = await rpc(CLI, `SELECT public.confirmar_recebimento_encomenda('${rec.ok.order_id}') AS r`);
check("F1. indisponível antes de entregue", antesDeEntregar.codigo === "22023", antesDeEntregar.erro);
await mudar(GEST, rec.ok.order_id, "ready_pickup");
await mudar(GEST, rec.ok.order_id, "delivered");
const outroConfirma = await rpc(CLI2, `SELECT public.confirmar_recebimento_encomenda('${rec.ok.order_id}') AS r`);
check("F2. outra conta não confirma", outroConfirma.codigo === "42501", outroConfirma.erro);
const confirmar = await rpc(CLI, `SELECT public.confirmar_recebimento_encomenda('${rec.ok.order_id}') AS r`);
check("F2. cliente confirma em Entregue", confirmar.ok?.confirmado === true && confirmar.ok?.ja_confirmado === false, confirmar.erro);
const linhaRec = await um(`SELECT status::text, receipt_confirmed_at, receipt_confirmed_by FROM public.orders WHERE id='${rec.ok.order_id}'`);
check("F2. data/hora e autor gravados sem mudar o estado", linhaRec.status === "delivered" && !!linhaRec.receipt_confirmed_at && linhaRec.receipt_confirmed_by === CLI, JSON.stringify(linhaRec));
const repetido = await rpc(CLI, `SELECT public.confirmar_recebimento_encomenda('${rec.ok.order_id}') AS r`);
check("F3. confirmação idempotente", repetido.ok?.ja_confirmado === true && repetido.ok?.receipt_confirmed_at === confirmar.ok?.receipt_confirmed_at, repetido.erro);
const histRec = await um(`SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${rec.ok.order_id}' AND detalhe->>'tipo'='recebimento'`);
check("F3. fica uma só linha de recebimento no histórico", Number(histRec.n) === 1, JSON.stringify(histRec));
const histRecTotal = await um(`SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${rec.ok.order_id}'`);
check("F3. histórico sem linhas duplicadas", Number(histRecTotal.n) === 4, JSON.stringify(histRecTotal));
const concluir = await mudar(GEST, rec.ok.order_id, "completed");
check("F4. conclusão não é bloqueada pela confirmação", concluir.ok?.changed === true, concluir.erro);
const recConcluido = await um(`SELECT status::text, receipt_confirmed_at FROM public.orders WHERE id='${rec.ok.order_id}'`);
check("F4. estado concluído com recebimento registado", recConcluido.status === "completed" && !!recConcluido.receipt_confirmed_at);

/* ============================================ G. RESPOSTA SEM MUDAR DE ESTADO */
console.log("\n--- G. resposta ao solicitante sem mudar de estado (0054) ---");
const resp = await rpc(CLI, `SELECT public.place_order('${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'pickup') AS r`);
const nota = await rpc(GEST, `SELECT public.update_order_status('${resp.ok.order_id}', 'pending'::public.order_status, 'A sua encomenda segue amanhã.') AS r`);
check("G1. resposta com o mesmo estado não muda o estado", nota.ok?.changed === false && nota.ok?.nota_guardada === true && (await estadoDe(resp.ok.order_id)) === "pending", JSON.stringify(nota.ok ?? nota.erro));
const histNota = await um(`SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${resp.ok.order_id}' AND detalhe->>'tipo'='resposta' AND notes='A sua encomenda segue amanhã.'`);
check("G2. resposta fica no histórico", Number(histNota.n) === 1, JSON.stringify(histNota));
const notifNota = await um(`SELECT count(*)::int n FROM public.notifications WHERE user_id='${CLI}' AND title='Resposta da gestão INUKA'`);
check("G2. cliente é notificado da resposta", Number(notifNota.n) >= 1, JSON.stringify(notifNota));
const notaCliente = await rpc(CLI, `SELECT public.update_order_status('${resp.ok.order_id}', 'pending'::public.order_status, 'nota do cliente') AS r`);
check("G3. cliente não grava notas", notaCliente.codigo === "42501", notaCliente.erro);

console.log(`\n${failures === 0 ? "TUDO PASSOU" : failures + " FALHAS"}`);
await db.close();
process.exit(failures === 0 ? 0 : 1);
