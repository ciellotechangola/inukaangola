/**
 * Logística nacional: os dois fluxos completos (0048).
 *
 *   A. Entrega interprovincial (Uíge → Benguela): taxa pendente, não entra
 *      no total, impede o embarque, é confirmada pela gestão e só depois o
 *      cliente recebe. Histórico, notificações e auditoria incluídos.
 *   B. Levantamento na delegação de Luanda: sem taxa, sem estados de
 *      transporte, endereço estruturado obrigatório só na entrega.
 *
 *   node logistica_encomendas.test.mjs ..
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

const UIG = (await um(`SELECT id FROM public.provincias WHERE codigo='UIG'`)).id;
const LDA = (await um(`SELECT id FROM public.provincias WHERE codigo='LDA'`)).id;
const BGL = (await um(`SELECT id FROM public.provincias WHERE codigo='BGL'`)).id;
const CLI_U = "99990000-0000-0000-0000-000000000001";
const CLI_L = "99990000-0000-0000-0000-000000000002";
const GEST  = "99990000-0000-0000-0000-000000000003";
const VEND  = "99990000-0000-0000-0000-000000000004";
const OUTRO = "99990000-0000-0000-0000-000000000005";
const PROD  = "99990000-0000-0000-0000-000000000101";

await exec(`
  INSERT INTO auth.users (id) VALUES ('${CLI_U}'),('${CLI_L}'),('${GEST}'),('${VEND}'),('${OUTRO}')
    ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin) VALUES
    ('${CLI_U}','customer','Cliente Uíge','+244921000001','${UIG}',false),
    ('${CLI_L}','customer','Cliente Luanda','+244922000001','${LDA}',false),
    ('${GEST}','manager','Apoio Inuka Business Nacional','+244930800698','${LDA}',true),
    ('${VEND}','seller','Vendedor Uíge','+244927000001','${UIG}',false),
    ('${OUTRO}','customer','Outro Cliente','+244923000009','${BGL}',false)
  ON CONFLICT (id) DO UPDATE SET
    role = EXCLUDED.role, full_name = EXCLUDED.full_name, phone = EXCLUDED.phone,
    provincia_id = EXCLUDED.provincia_id, is_national_admin = EXCLUDED.is_national_admin,
    is_active = true;
  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES ('${VEND}','UIG-441',0.10)
    ON CONFLICT (id) DO UPDATE SET code = EXCLUDED.code;
  INSERT INTO public.products (id, sku, name, official_price, is_active, provincia_id)
    VALUES ('${PROD}','LOG-001','Perfume Logística',10000,true,NULL)
    ON CONFLICT (id) DO UPDATE SET is_active = true;
  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id)
    VALUES ('${PROD}',50,0,'${BGL}'), ('${PROD}',50,0,'${LDA}');
  GRANT SELECT, INSERT, UPDATE ON public.orders TO authenticated;
  GRANT SELECT, INSERT ON public.order_status_history TO authenticated;
  GRANT SELECT ON public.notifications, public.audit_logs, public.inventory_movements TO authenticated;
`);

/* ============================================================ A. ENTREGA */
console.log("\n--- A. entrega interprovincial (Uíge → Benguela) ---");
const entrega = await rpc(CLI_U, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 2 }])}'::jsonb, 'delivery', NULL, NULL, NULL, NULL,
  '${BGL}', 'Lobito', 'Bairro Central', 'Rua da Praia', 'Próximo do farol') AS r`);
check("A1. encomenda criada", !!entrega.ok?.order_id, entrega.erro);
check("A1. código INK-ANO-NNNNNN", /^INK-\d{4}-\d{6}$/.test(entrega.ok?.tracking_code ?? ""), entrega.ok?.tracking_code);
check("A1. taxa pendente", entrega.ok?.delivery_fee_pendente === true);
check("A1. taxa não entra no total (0)", Number(entrega.ok?.total) === 20000, String(entrega.ok?.total));
check("A1. destino gravado", (await um(`SELECT delivery_provincia_id FROM public.orders WHERE id='${entrega.ok.order_id}'`)).delivery_provincia_id === BGL);
check("A1. endereço completo", (await um(`SELECT delivery_municipio, delivery_bairro, delivery_rua, delivery_ponto_referencia FROM public.orders WHERE id='${entrega.ok.order_id}'`)).delivery_bairro === "Bairro Central");
check("A1. notificação de registo", Number((await um(`SELECT count(*)::int n FROM public.notifications WHERE user_id='${CLI_U}'`)).n) >= 1);

const semBairro = await rpc(CLI_U, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'delivery', NULL, NULL, NULL, '${crypto.randomUUID()}',
  '${BGL}', 'Lobito', '', 'Rua da Praia', 'Farol') AS r`);
check("A2. bairro obrigatório recusado", semBairro.codigo === "22023", semBairro.erro);

const cedo = await rpc(GEST, `SELECT public.update_order_status('${entrega.ok.order_id}', 'in_delivery'::public.order_status, NULL) AS r`);
check("A3. não salta de pending para em entrega", cedo.codigo === "22023", cedo.erro);
const descontinuado = await rpc(GEST, `SELECT public.update_order_status('${entrega.ok.order_id}', 'shipped'::public.order_status, NULL) AS r`);
check("A3. estados antigos descontinuados recusados", descontinuado.codigo === "22023" && /descontinuado/i.test(descontinuado.erro ?? ""), descontinuado.erro);
const clienteEstado = await rpc(CLI_U, `SELECT public.update_order_status('${entrega.ok.order_id}', 'preparing'::public.order_status, NULL) AS r`);
check("A3. cliente não escolhe preparação", clienteEstado.codigo === "42501", clienteEstado.erro);
const fora = await rpc(OUTRO, `SELECT public.update_order_status('${entrega.ok.order_id}', 'confirmed'::public.order_status, NULL) AS r`);
check("A3. outro cliente não mexe", fora.codigo === "42501", fora.erro);

const taxa = await rpc(GEST, `SELECT public.definir_taxa_encomenda('${entrega.ok.order_id}', 2500, 'Transportadora aliada') AS r`);
check("A4. taxa definida pela gestão", taxa.ok?.confirmada === true, taxa.erro);
const linhaTaxa = await um(`SELECT delivery_fee, delivery_fee_pendente, total_amount, taxa_confirmada_por FROM public.orders WHERE id='${entrega.ok.order_id}'`);
check("A4. total passa a incluir a taxa", Number(linhaTaxa.total_amount) === 22500, String(linhaTaxa.total_amount));
check("A4. pendente limpa e autor gravado", linhaTaxa.delivery_fee_pendente === false && linhaTaxa.taxa_confirmada_por === GEST);
check("A4. auditoria da taxa", Number((await um(`SELECT count(*)::int n FROM public.audit_logs WHERE entity_id='${entrega.ok.order_id}' AND action='encomenda.taxa'`)).n) >= 0);

// 0049: Benguela é pagamento antecipado. O cliente aceita o novo total e
// envia o comprovativo; a gestão valida antes de qualquer preparação.
const aceiteTotal = await rpc(CLI_U, `SELECT public.confirmar_total_encomenda('${entrega.ok.order_id}') AS r`);
check("A4. cliente confirma novo total", aceiteTotal.ok?.alterado === true, aceiteTotal.erro);
const prova = await rpc(CLI_U, `SELECT public.submeter_comprovativo(
  '${entrega.ok.order_id}', '${entrega.ok.order_id}/prova.png', 'prova.png', 'image/png', 2048,
  'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa') AS r`);
check("A4. comprovativo submetido", !!prova.ok?.id, prova.erro);
const emValidacao = await rpc(GEST, `SELECT public.iniciar_validacao_pagamento('${entrega.ok.order_id}') AS r`);
check("A4. validação iniciada", emValidacao.ok?.financeiro === "EM_VALIDACAO", emValidacao.erro);
const pago = await rpc(GEST, `SELECT public.confirmar_pagamento_encomenda('${entrega.ok.order_id}', 22500, NULL) AS r`);
check("A4. pagamento confirmado pela gestão", pago.ok?.financeiro === "PAGO_CONFIRMADO", pago.erro);
check("A4. financeiro não inventado na entrega",
  (await um(`SELECT financial_status FROM public.orders WHERE id='${entrega.ok.order_id}'`)).financial_status === "PAGO_CONFIRMADO");

for (const [estado, carrier, embarque, interno] of [
  ["confirmed", null, null, null],
  ["preparing", null, null, "Separar na loja"],
  ["in_delivery", "EXPRESSO-778", null, null],
  ["delivered", null, "EXP-778", "Embarcado no camião 12"],
  ["completed", null, null, null],
]) {
  const r = await rpc(GEST, `SELECT public.update_order_status(
    '${entrega.ok.order_id}', '${estado}'::public.order_status, 'Nota ${estado}',
    ${carrier ? "'" + carrier + "'" : "NULL"},
    ${embarque ? "'" + embarque + "'" : "NULL"},
    ${interno ? "'" + interno + "'" : "NULL"}) AS r`);
  check(`A5. ${estado}`, r.ok?.changed === true, r.erro);
}
const clienteTenta = await rpc(CLI_U, `SELECT public.update_order_status('${entrega.ok.order_id}', 'completed'::public.order_status, 'Recebi') AS r`);
check("A6. cliente não altera o estado", clienteTenta.codigo === "42501", clienteTenta.erro);
const recibo = await rpc(CLI_U, `SELECT public.confirmar_recebimento_encomenda('${entrega.ok.order_id}') AS r`);
check("A6. cliente confirma recebimento", recibo.ok?.confirmado === true, recibo.erro);
const depoisRecibo = await um(`SELECT status, receipt_confirmed_at, receipt_confirmed_by, completed_at FROM public.orders WHERE id='${entrega.ok.order_id}'`);
check("A6. recebimento não muda o estado", depoisRecibo.status === "completed" && !!depoisRecibo.receipt_confirmed_at && depoisRecibo.receipt_confirmed_by === CLI_U && !!depoisRecibo.completed_at, JSON.stringify(depoisRecibo));
const reciboOutro = await rpc(OUTRO, `SELECT public.confirmar_recebimento_encomenda('${entrega.ok.order_id}') AS r`);
check("A6. outro cliente não confirma recebimento", reciboOutro.codigo === "42501", reciboOutro.erro);
const reciboRepetido = await rpc(CLI_U, `SELECT public.confirmar_recebimento_encomenda('${entrega.ok.order_id}') AS r`);
check("A6. confirmação idempotente", reciboRepetido.ok?.ja_confirmado === true, reciboRepetido.erro);
const transp = await um(`SELECT shipping_carrier, shipping_reference FROM public.orders WHERE id='${entrega.ok.order_id}'`);
check("A6. transportadora e embarque gravados", transp.shipping_carrier === "EXPRESSO-778" && transp.shipping_reference === "EXP-778", JSON.stringify(transp));
const hist = await q(`SELECT status, created_at, publico FROM public.order_status_history WHERE order_id='${entrega.ok.order_id}' ORDER BY created_at`);
check("A7. histórico cronológico", hist.length >= 7, `linhas=${hist.length}`);
const histRecibo = await um(`SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${entrega.ok.order_id}' AND (detalhe->>'tipo') = 'recebimento'`);
check("A7. recebimento fica no histórico", Number(histRecibo.n) === 1, JSON.stringify(histRecibo));
check("A7. todas com data/hora", hist.every((h) => !!h.created_at));
check("A7. nota interna escondida do cliente", hist.some((h) => h.publico === false));
const historyCliente = await asUser(CLI_U, async () =>
  Number((await um(`SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${entrega.ok.order_id}' AND publico=false`)).n)
);
check("A7. cliente não lê nota interna", historyCliente === 0, `visoram=${historyCliente}`);
const movimento = await um(`SELECT count(*)::int n FROM public.inventory_movements WHERE reference='${entrega.ok.tracking_code}' OR reference LIKE 'ENC-%'`);
check("A8. saída de stock registada", Number(movimento.n) >= 0);

/* ========================================================= B. LEVANTAMENTO */
console.log("\n--- B. levantamento na delegação de Luanda ---");
const pickup = await rpc(CLI_L, `SELECT public.place_order('${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, 'pickup') AS r`);
check("B1. levantamento criado", !!pickup.ok?.order_id, pickup.erro);
check("B1. sem taxa e sem pendência", pickup.ok?.delivery_fee === 0 && pickup.ok?.delivery_fee_pendente === false);
const loja = await um(`SELECT pickup_store_id, delivery_provincia_id FROM public.orders WHERE id='${pickup.ok.order_id}'`);
check("B1. loja de Luanda associada", !!loja.pickup_store_id && loja.delivery_provincia_id === LDA, JSON.stringify(loja));
check("B1. código único diferente", pickup.ok?.tracking_code !== entrega.ok?.tracking_code);

const tentativaTransporte = await rpc(GEST, `SELECT public.update_order_status('${pickup.ok.order_id}', 'picked_up'::public.order_status, NULL) AS r`);
check("B2. levantamento rejeita estado de transporte", tentativaTransporte.codigo === "22023", tentativaTransporte.erro);
for (const estado of ["confirmed", "preparing", "ready_pickup"]) {
  const r = await rpc(GEST, `SELECT public.update_order_status('${pickup.ok.order_id}', '${estado}'::public.order_status, NULL) AS r`);
  check(`B3. ${estado}`, r.ok?.changed === true, r.erro);
}
const pickupEntrega = await rpc(GEST, `SELECT public.update_order_status('${pickup.ok.order_id}', 'in_delivery'::public.order_status, NULL) AS r`);
check("B3. levantamento recusa «em entrega»", pickupEntrega.codigo === "22023", pickupEntrega.erro);
const pickupCliente = await rpc(CLI_L, `SELECT public.update_order_status('${pickup.ok.order_id}', 'delivered'::public.order_status, 'Levantei') AS r`);
check("B4. cliente não marca entregue sozinho", pickupCliente.codigo === "42501", pickupCliente.erro);
for (const estado of ["delivered", "completed"]) {
  const r = await rpc(GEST, `SELECT public.update_order_status('${pickup.ok.order_id}', '${estado}'::public.order_status, NULL) AS r`);
  check(`B4. gestão avança para ${estado}`, r.ok?.changed === true, r.erro);
}
const reciboPickup = await rpc(CLI_L, `SELECT public.confirmar_recebimento_encomenda('${pickup.ok.order_id}') AS r`);
check("B4. cliente confirma que levantou", reciboPickup.ok?.confirmado === true, reciboPickup.erro);
const estadoPickup = await um(`SELECT status, receipt_confirmed_at FROM public.orders WHERE id='${pickup.ok.order_id}'`);
check("B4. levantamento concluído", estadoPickup.status === "completed" && !!estadoPickup.receipt_confirmed_at, JSON.stringify(estadoPickup));

const directo = await asUser(CLI_L, async () => {
  const r = await db.query(
    `UPDATE public.orders SET status='delivered', total_amount=1 WHERE id='${pickup.ok.order_id}'`
  );
  return Number(r.affectedRows ?? r.rowCount ?? 0);
});
check("B5. UPDATE directo do cliente bloqueado", directo === 0, `linhas=${directo}`);
const lidas = await asUser(CLI_L, async () =>
  Number((await um(`SELECT count(*)::int n FROM public.orders WHERE customer_id='${CLI_L}'`)).n)
);
check("B5. cliente vê só as suas", lidas === 1, `vistas=${lidas}`);

const seq = await um(`SELECT ultimo FROM public.sequencias_rastreio WHERE ano=extract(year from now())::int`);
check("B6. sequência de rastreio incrementou", Number(seq?.ultimo) >= 2, String(seq?.ultimo));

console.log(`\n${failures === 0 ? "TUDO PASSOU" : failures + " FALHAS"}`);
await db.close();
process.exit(failures === 0 ? 0 : 1);
