/**
 * Checkout, pagamento e rastreio no perfil REVENDEDOR (0050).
 *
 * Doze cenários obrigatórios, sobre PostgreSQL real (PGlite):
 *  1. revendedor em Luanda;
 *  2. revendedor no Uíge;
 *  3. revendedor noutra província;
 *  4. revendedor com autorização individual à CONTA;
 *  5. comprovativo submetido pelo revendedor;
 *  6. validação manual pela gestão;
 *  7. rejeição e reenvio de comprovativo;
 *  8. rastreio numa entrega nacional com taxa confirmada;
 *  9. levantamento em Luanda com fluxo próprio;
 * 10. encomendas/cotações antigas intactas;
 * 11. preço de grosso, mínimo e separação de condições;
 * 12. segurança e isolamento entre contas.
 *
 *   node checkout_revendedor.test.mjs ..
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
const j = (v) => JSON.stringify(v).replace(/'/g, "''");
const fin = async (id) =>
  um(`SELECT financial_status, payment_policy, payment_status, payment_rejection_reason,
             payment_exception_source, payment_authorized_by
        FROM public.orders WHERE id='${id}'`);
const linha = async (id) =>
  um(`SELECT o.*, (SELECT ui.unit_price FROM public.order_items ui
                    WHERE ui.order_id=o.id LIMIT 1) AS unit_price
        FROM public.orders o WHERE o.id='${id}'`);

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
const UIG = (await um(`SELECT id FROM public.provincias WHERE codigo='UIG'`)).id;
const BGL = (await um(`SELECT id FROM public.provincias WHERE codigo='BGL'`)).id;

const REV_L = "99990000-0000-0000-0000-000000000001";
const REV_U = "99990000-0000-0000-0000-000000000002";
const REV_B = "99990000-0000-0000-0000-000000000003";
const REV_X = "99990000-0000-0000-0000-000000000004";
const CLI_B = "99990000-0000-0000-0000-000000000005";
const DONO  = "99990000-0000-0000-0000-000000000006";
const GEST_U = "99990000-0000-0000-0000-000000000007";
const PROD = "99990000-0000-0000-0000-000000000101";
const PROD_SEM_PRECO = "99990000-0000-0000-0000-000000000102";

await exec(`
  INSERT INTO auth.users (id) VALUES
    ('${REV_L}'),('${REV_U}'),('${REV_B}'),('${REV_X}'),('${CLI_B}'),('${DONO}'),('${GEST_U}')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin)
  VALUES
    ('${REV_L}','reseller','Revendedora Luanda','+244931111001','${LDA}',false),
    ('${REV_U}','reseller','Revendedor Uíge','+244931111002','${UIG}',false),
    ('${REV_B}','reseller','Revendedora Benguela','+244931111003','${BGL}',false),
    ('${REV_X}','reseller','Outra Revendedora','+244931111004','${BGL}',false),
    ('${CLI_B}','customer','Cliente Benguela','+244921111005','${BGL}',false),
    ('${DONO}','manager','Gestor Máximo INUKA','+244930800698','${LDA}',true),
    ('${GEST_U}','manager','Gestor Uíge','+244930800699','${UIG}',false)
  ON CONFLICT (id) DO UPDATE SET
    role=EXCLUDED.role, full_name=EXCLUDED.full_name, phone=EXCLUDED.phone,
    provincia_id=EXCLUDED.provincia_id, is_national_admin=EXCLUDED.is_national_admin,
    is_active=true;

  INSERT INTO public.revendedores
    (user_id, tipo, nome, telefone, provincia_id, minimo_unidades, status)
  VALUES
    ('${REV_L}','pessoa','Revendedora Luanda','+244931111001','${LDA}',10,'activo'),
    ('${REV_U}','empresa','Revendedor Uíge','+244931111002','${UIG}',10,'activo'),
    ('${REV_B}','pessoa','Revendedora Benguela','+244931111003','${BGL}',10,'activo'),
    ('${REV_X}','pessoa','Outra Revendedora','+244931111004','${BGL}',10,'activo')
  ON CONFLICT (user_id) DO UPDATE SET
    status='activo', minimo_unidades=10, provincia_id=EXCLUDED.provincia_id;

  INSERT INTO public.products (id, sku, name, official_price, is_active, provincia_id)
  VALUES
    ('${PROD}','REV-001','Perfume Revenda',10000,true,NULL),
    ('${PROD_SEM_PRECO}','REV-002','Creme Sem Tabela',8000,true,NULL)
  ON CONFLICT (id) DO UPDATE SET is_active=true;

  INSERT INTO public.precos_revenda (product_id, preco)
  VALUES ('${PROD}',6500)
  ON CONFLICT (product_id) DO UPDATE SET preco=6500;

  -- 0062: o produto novo entra sozinho no catálogo de revenda com preço
  -- automático. Para testar «produto sem preço de revenda», retira-se a
  -- linha como se a gestão o tivesse tirado do grosso.
  DELETE FROM public.precos_revenda WHERE product_id='${PROD_SEM_PRECO}';

  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id)
  VALUES
    ('${PROD}',1000,0,'${LDA}'),('${PROD}',1000,0,'${UIG}'),('${PROD}',1000,0,'${BGL}'),
    ('${PROD_SEM_PRECO}',1000,0,'${LDA}'),('${PROD_SEM_PRECO}',1000,0,'${BGL}');

  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT, INSERT, UPDATE ON public.orders, public.order_items TO authenticated;
  GRANT SELECT ON public.profiles, public.revendedores, public.precos_revenda,
                 public.revendedor_pedidos, public.revendedor_pedido_itens TO authenticated;
  GRANT SELECT, INSERT ON public.order_payment_proofs, public.order_status_history TO authenticated;
  GRANT SELECT ON public.notifications, public.audit_logs,
                 public.cliente_pagamento_autorizacoes TO authenticated;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated;
`);

const criarRev = (user, provincia, modo = "delivery", qtd = 10, tipo = "revendedor") =>
  rpc(user, `SELECT public.place_order(
    '${j([{ product_id: PROD, quantity: qtd }])}'::jsonb, '${modo}', NULL, NULL, NULL,
    '${crypto.randomUUID()}', '${provincia}', 'Lobito', 'Central', 'Rua 1', 'Farol',
    '${tipo}') AS r`);

/* ============================================= 1. REVENDEDOR EM LUANDA */
console.log("\n--- 1. Revendedora em Luanda ---");
const o1 = await criarRev(REV_L, LDA);
check("1. encomenda criada", !!o1.ok?.order_id, o1.erro);
let O = await linha(o1.ok?.order_id);
check("1. tipo_conta = revendedor", O.tipo_conta === "revendedor", String(O.tipo_conta));
check("1. preço de revenda congelado", Number(O.unit_price) === 6500, String(O.unit_price));
check("1. código de rastreio próprio", /^INK-\d{4}-\d{6}$/.test(O.tracking_code ?? ""), O.tracking_code);
check("1. política de Luanda aplicada", (await fin(O.id)).financial_status === "PAGAMENTO_COMBINADO");
check("1. total = 10 × preço de grosso", Number(O.total_amount) === 65000, String(O.total_amount));
check("1. histórico identifica a revenda", Number((await um(
  `SELECT count(*)::int n FROM public.order_status_history
    WHERE order_id='${O.id}' AND detalhe->>'tipo_conta'='revendedor'`)).n) === 1);

/* =============================================== 2. REVENDEDOR NO UÍGE */
console.log("\n--- 2. Revendedor no Uíge ---");
const o2 = await criarRev(REV_U, UIG);
check("2. encomenda criada", !!o2.ok?.order_id, o2.erro);
O = await linha(o2.ok?.order_id);
check("2. excepção do Uíge", (await fin(O.id)).financial_status === "PAGAMENTO_COMBINADO");
check("2. rastreio independente", O.tracking_code !== o1.ok.tracking_code, O.tracking_code);
check("2. não marcada como paga", (await fin(O.id)).payment_status === "pending");
const avancoU = await rpc(GEST_U, `SELECT public.update_order_status(
  '${O.id}', 'confirmed'::public.order_status) AS r`);
check("2. gestor provincial avança sem pagamento", avancoU.ok?.changed === true, avancoU.erro);

/* ======================================== 3. REVENDEDOR OUTRA PROVÍNCIA */
console.log("\n--- 3. Revendedora em Benguela ---");
const o3 = await criarRev(REV_B, BGL);
check("3. encomenda criada", !!o3.ok?.order_id, o3.erro);
O = await linha(o3.ok?.order_id);
let f = await fin(O.id);
check("3. pagamento antecipado", f.financial_status === "AGUARDA_PAGAMENTO", JSON.stringify(f));
check("3. política antecipada", f.payment_policy === "pagamento_antecipado");
await rpc(DONO, `SELECT public.update_order_status('${O.id}', 'confirmed'::public.order_status) AS r`);
const bloqueio = await rpc(DONO, `SELECT public.update_order_status(
  '${O.id}', 'preparing'::public.order_status) AS r`);
check("3. não prepara sem pagamento", /Confirme o pagamento/.test(bloqueio.erro ?? ""), bloqueio.erro);

/* ============================ 4. AUTORIZAÇÃO INDIVIDUAL À CONTA (0050) */
console.log("\n--- 4. autorização comercial da conta de revendedor ---");
const aut = await rpc(DONO, `SELECT public.autorizar_pagamento_combinado(
  '${REV_B}', '2027-12-31T23:59:59Z'::timestamptz, NULL, 'Revendedora de confiança') AS r`);
check("4. autorização concedida à conta", !!aut.ok?.id, aut.erro);
const o4 = await criarRev(REV_B, BGL);
check("4. encomenda criada", !!o4.ok?.order_id, o4.erro);
f = await fin(o4.ok?.order_id);
check("4. PAGAMENTO_DISPENSADO", f.financial_status === "PAGAMENTO_DISPENSADO", JSON.stringify(f));
check("4. origem = autorização individual", f.payment_exception_source === "autorizacao_individual");
check("4. responsável gravado", f.payment_authorized_by === DONO);
check("4. não simula pagamento", f.payment_status === "pending");
check("4. auditoria identifica o papel", Number((await um(
  `SELECT count(*)::int n FROM public.audit_logs
    WHERE action='pagamento.autorizacao.concedida'
      AND new_data->>'papel'='reseller'`)).n) >= 1);
const revogar = await rpc(DONO, `SELECT public.revogar_autorizacao_pagamento(
  '${REV_B}', 'Fim do teste de autorização') AS r`);
check("4. autorização revogada", revogar.ok?.alterado === true, revogar.erro);

/* ============================== 5. COMPROVATIVO DO REVENDEDOR */
console.log("\n--- 5. comprovativo submetido pela revendedora ---");
const o5 = await criarRev(REV_B, BGL);
check("5. volta a pagamento antecipado", (await fin(o5.ok?.order_id)).financial_status === "AGUARDA_PAGAMENTO");
// 0055/0056: taxa manual + confirmação do total antes do comprovativo.
await rpc(DONO, `SELECT public.definir_taxa_encomenda('${o5.ok.order_id}', 0, NULL, 'Entrega a combinar') AS r`);
const totalO5 = await rpc(REV_B, `SELECT public.confirmar_total_encomenda('${o5.ok.order_id}') AS r`);
check("5. total confirmado pela revendedora", totalO5.ok?.alterado === true, totalO5.erro);
const prova = await rpc(REV_B, `SELECT public.submeter_comprovativo(
  '${o5.ok.order_id}', '${o5.ok.order_id}/p1.png', 'comprovativo.png', 'image/png', 4096,
  'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa') AS r`);
check("5. prova registada", !!prova.ok?.id, prova.erro);
check("5. ligada à conta do revendedor",
  (await um(`SELECT customer_id FROM public.order_payment_proofs WHERE id='${prova.ok?.id}'`)).customer_id === REV_B);
check("5. COMPROVATIVO_ENVIADO", (await fin(o5.ok.order_id)).financial_status === "COMPROVATIVO_ENVIADO");
check("5. revendedora notificada", Number((await um(
  `SELECT count(*)::int n FROM public.notifications
    WHERE user_id='${REV_B}' AND title='Comprovativo recebido'`)).n) === 1);
check("5. gestão notificada", Number((await um(
  `SELECT count(*)::int n FROM public.notifications WHERE title='Comprovativo para validar'`)).n) >= 1);

/* ================================ 6. VALIDAÇÃO MANUAL PELA GESTÃO */
console.log("\n--- 6. validação manual ---");
await rpc(DONO, `SELECT public.iniciar_validacao_pagamento('${o5.ok.order_id}') AS r`);
check("6. EM_VALIDACAO", (await fin(o5.ok.order_id)).financial_status === "EM_VALIDACAO");
const pago = await rpc(DONO, `SELECT public.confirmar_pagamento_encomenda(
  '${o5.ok.order_id}', 65000, 'Transferência Express confirmada') AS r`);
check("6. PAGO_CONFIRMADO", pago.ok?.financeiro === "PAGO_CONFIRMADO", pago.erro);
check("6. payment_status = paid", (await fin(o5.ok.order_id)).payment_status === "paid");
const confirmar6 = await rpc(DONO, `SELECT public.update_order_status(
  '${o5.ok.order_id}', 'confirmed'::public.order_status) AS r`);
const prep = await rpc(DONO, `SELECT public.update_order_status(
  '${o5.ok.order_id}', 'preparing'::public.order_status) AS r`);
check("6. pagamento autoriza preparação", confirmar6.ok?.changed && prep.ok?.changed === true, prep.erro);

/* ========================== 7. REJEIÇÃO E REENVIO DE COMPROVATIVO */
console.log("\n--- 7. rejeição e novo comprovativo ---");
const o7 = await criarRev(REV_X, BGL);
await rpc(DONO, `SELECT public.definir_taxa_encomenda('${o7.ok.order_id}', 0, NULL, 'Entrega a combinar') AS r`);
await rpc(REV_X, `SELECT public.confirmar_total_encomenda('${o7.ok.order_id}') AS r`);
const p7a = await rpc(REV_X, `SELECT public.submeter_comprovativo(
  '${o7.ok.order_id}', '${o7.ok.order_id}/r1.png', 'ruim.png', 'image/png', 2048, NULL) AS r`);
const rejeitar = await rpc(DONO, `SELECT public.rejeitar_pagamento_encomenda(
  '${o7.ok.order_id}', 'Valor ilegível no comprovativo') AS r`);
check("7. comprovativo rejeitado", rejeitar.ok?.financeiro === "PAGAMENTO_REJEITADO", rejeitar.erro);
check("7. motivo gravado", (await fin(o7.ok.order_id)).payment_rejection_reason === "Valor ilegível no comprovativo");
await rpc(DONO, `SELECT public.solicitar_novo_comprovativo(
  '${o7.ok.order_id}', 'Envie imagem legível') AS r`);
check("7. volta a AGUARDA_PAGAMENTO", (await fin(o7.ok.order_id)).financial_status === "AGUARDA_PAGAMENTO");
const p7b = await rpc(REV_X, `SELECT public.submeter_comprovativo(
  '${o7.ok.order_id}', '${o7.ok.order_id}/r2.png', 'certo.png', 'image/png', 3072, NULL) AS r`);
check("7. novo comprovativo aceite", !!p7b.ok?.id, p7b.erro);
check("7. antigo substituído",
  (await um(`SELECT status FROM public.order_payment_proofs WHERE id='${p7a.ok?.id}'`)).status === "substituido");
check("7. histórico preservado", Number((await um(
  `SELECT count(*)::int n FROM public.order_payment_proofs WHERE order_id='${o7.ok.order_id}'`)).n) === 2);

/* ============================ 8. RASTREIO NACIONAL COM TAXA */
console.log("\n--- 8. entrega nacional com taxa confirmada ---");
const aut8 = await rpc(DONO, `SELECT public.autorizar_pagamento_combinado(
  '${REV_U}', NULL, NULL, 'Revendedor autorizado para teste de logística') AS r`);
check("8. autorização de logística", !!aut8.ok?.id, aut8.erro);
const o8 = await criarRev(REV_U, BGL);
check("8. encomenda criada", !!o8.ok?.order_id, o8.erro);
const id8 = o8.ok.order_id;
check("8. seguimento independente", (await um(`SELECT tracking_code FROM public.orders WHERE id='${id8}'`)).tracking_code !== o5.ok.tracking_code);
for (const status of ["confirmed", "preparing"]) {
  const r = await rpc(DONO, `SELECT public.update_order_status(
    '${id8}', '${status}'::public.order_status) AS r`);
  check(`8. transição inicial ${status}`, r.ok?.changed === true, r.erro);
}
const taxa = await rpc(DONO, `SELECT public.definir_taxa_encomenda('${id8}', 1500, 'Portes confirmados') AS r`);
check("8. taxa definida", Number(taxa.ok?.delivery_fee) === 1500, taxa.erro);
check("8. total actualizado", Number(taxa.ok?.total) === 66500, String(taxa.ok?.total));
check("8. confirmação pendente", (await um(`SELECT total_confirmacao_pendente FROM public.orders WHERE id='${id8}'`)).total_confirmacao_pendente === true);
const semConfirmar = await rpc(DONO, `SELECT public.update_order_status(
  '${id8}', 'in_delivery'::public.order_status) AS r`);
check("8. não expede sem confirmar total", /confirmar o novo total/i.test(semConfirmar.erro ?? ""), semConfirmar.erro);
await rpc(REV_U, `SELECT public.confirmar_total_encomenda('${id8}') AS r`);
for (const status of ["in_delivery", "delivered", "completed"]) {
  const r = await rpc(DONO, `SELECT public.update_order_status(
    '${id8}', '${status}'::public.order_status) AS r`);
  check(`8. transição ${status}`, r.ok?.changed === true, r.erro);
}
check("8. histórico público completo", Number((await um(
  `SELECT count(*)::int n FROM public.order_status_history
    WHERE order_id='${id8}' AND publico=true`)).n) >= 5);

/* ============================== 9. LEVANTAMENTO EM LUANDA */
console.log("\n--- 9. levantamento em Luanda ---");
const o9 = await criarRev(REV_L, LDA, "pickup");
check("9. encomenda criada", !!o9.ok?.order_id, o9.erro);
const id9 = o9.ok.order_id;
check("9. sem taxa", Number((await um(`SELECT delivery_fee FROM public.orders WHERE id='${id9}'`)).delivery_fee) === 0);
for (const status of ["confirmed", "preparing", "ready_pickup"]) {
  const r = await rpc(DONO, `SELECT public.update_order_status(
    '${id9}', '${status}'::public.order_status) AS r`);
  check(`9. transição ${status}`, r.ok?.changed === true, r.erro);
}
const transporteInvalido = await rpc(DONO, `SELECT public.update_order_status(
  '${id9}', 'shipped'::public.order_status) AS r`);
check("9. levantamento não entra em transporte", !!transporteInvalido.erro, transporteInvalido.erro);
const clienteMarca = await rpc(REV_L, `SELECT public.update_order_status(
  '${id9}', 'delivered'::public.order_status) AS r`);
check("9. revendedor não altera o estado", clienteMarca.codigo === "42501", clienteMarca.erro);
for (const status of ["delivered", "completed"]) {
  const r = await rpc(DONO, `SELECT public.update_order_status(
    '${id9}', '${status}'::public.order_status) AS r`);
  check(`9. gestão avança para ${status}`, r.ok?.changed === true, r.erro);
}
const levantou = await rpc(REV_L, `SELECT public.confirmar_recebimento_encomenda('${id9}') AS r`);
check("9. revendedor confirma que recebeu", levantou.ok?.confirmado === true, levantou.erro);

/* ======================= 10. ENCOMENDAS E COTAÇÕES ANTIGAS */
console.log("\n--- 10. histórico preservado ---");
const o10 = await criarRev(CLI_B, BGL, "delivery", 2, "cliente");
check("10. encomenda de cliente criada", !!o10.ok?.order_id, o10.erro);
const c10 = await linha(o10.ok?.order_id);
check("10. cliente continua cliente", c10.tipo_conta === "cliente", String(c10.tipo_conta));
check("10. cliente paga preço de loja", Number(c10.unit_price) === 10000, String(c10.unit_price));
const antes = Number((await um(`SELECT count(*)::int n FROM public.orders`)).n);
const cotacao = await rpc(REV_L, `SELECT public.registar_pedido_revendedor(
  '${j([{ product_id: PROD, quantidade: 10 }])}'::jsonb, NULL) AS r`);
check("10. cotação antiga continua disponível", !!cotacao.ok?.numero, cotacao.erro);
check("10. cotação NÃO cria segunda encomenda",
  Number((await um(`SELECT count(*)::int n FROM public.orders`)).n) === antes);
check("10. cotação guardada na sua tabela",
  Number((await um(`SELECT count(*)::int n FROM public.revendedor_pedidos`)).n) >= 1);

/* ==================== 11. PREÇO, MÍNIMO E CONDIÇÕES SEPARADAS */
console.log("\n--- 11. preço de grosso e regras comerciais ---");
check("11. revendedor nunca vê preço de cliente", Number((await linha(o1.ok.order_id)).unit_price) < Number(c10.unit_price));
const falsoCliente = await criarRev(REV_L, LDA, "delivery", 10, "cliente");
check("11. revendedor não pode pedir preço de cliente", /revenda/i.test(falsoCliente.erro ?? ""), falsoCliente.erro);
const falsoRev = await criarRev(CLI_B, BGL, "delivery", 10, "revendedor");
check("11. cliente não pode pedir preço de revenda", /permissão|revenda/i.test(falsoRev.erro ?? ""), falsoRev.erro);
const abaixo = await criarRev(REV_L, LDA, "delivery", 1);
check("11. mínimo de 10 unidades exigido", /pelo menos 10 unidades/.test(abaixo.erro ?? ""), abaixo.erro);
const semTabela = await rpc(REV_L, `SELECT public.place_order(
  '${j([{ product_id: PROD_SEM_PRECO, quantity: 10 }])}'::jsonb, 'delivery', NULL, NULL, NULL,
  '${crypto.randomUUID()}', '${LDA}', 'Lobito', 'Central', 'Rua 1', 'Farol', 'revendedor') AS r`);
check("11. produto sem preço de revenda é recusado", /não tem preço de revenda/.test(semTabela.erro ?? ""), semTabela.erro);
const tabela = await rpc(REV_L, `SELECT preco_grosso AS r
  FROM public.revendedor_catalogo() WHERE product_id='${PROD}' LIMIT 1`);
check("11. tabela de revenda permanece inalterada", Number(tabela.ok) === 6500, String(tabela.ok));

/* ============================== 12. SEGURANÇA E ISOLAMENTO */
console.log("\n--- 12. segurança e isolamento ---");
const outroVer = await asUser(REV_X, async () => {
  try {
    return Number((await q(`SELECT count(*)::int n FROM public.orders WHERE id='${o1.ok.order_id}'`))[0].n);
  } catch { return -1; }
});
check("12. outra revendedora não vê a encomenda", outroVer === 0, `linhas=${outroVer}`);
const directo = await asUser(REV_B, async () => {
  try {
    return Number((await q(`UPDATE public.orders
      SET financial_status='PAGO_CONFIRMADO' WHERE id='${o7.ok.order_id}'`)).affectedRows ?? 0);
  } catch { return -1; }
});
check("12. revendedor não altera estado financeiro directamente", directo <= 0, `linhas=${directo}`);
const auto = await rpc(REV_X, `SELECT public.confirmar_pagamento_encomenda(
  '${o7.ok.order_id}', 65000, NULL) AS r`);
check("12. revendedor não se auto-valida", auto.codigo === "42501", auto.erro);
const gestorErrado = await rpc(GEST_U, `SELECT public.autorizar_pagamento_combinado(
  '${REV_X}', NULL, NULL, 'Teste isolamento') AS r`);
check("12. gestor de outra província não autoriza", /outra província|permissão/i.test(gestorErrado.erro ?? ""), gestorErrado.erro);
const clienteComoRev = await rpc(CLI_B, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 10 }])}'::jsonb, 'delivery', NULL, NULL, NULL,
  '${crypto.randomUUID()}', '${BGL}', 'Lobito', 'Central', 'Rua 1', 'Farol', 'revendedor') AS r`);
check("12. cliente não assume papel de revendedor", !!clienteComoRev.erro, clienteComoRev.erro);

console.log(
  `\n${failures === 0 ? "TODOS OS 12 CENÁRIOS PASSARAM" : `${failures} VERIFICAÇÃO(ÕES) FALHARAM`}`
);
if (failures) process.exit(1);
