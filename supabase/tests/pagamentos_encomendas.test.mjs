/**
 * Pagamentos, excepções provinciais e validação manual (0049).
 *
 * Dez cenários obrigatórios, sobre PostgreSQL real (PGlite):
 *  1. Luanda sem pagamento antecipado.
 *  2. Uíge sem pagamento antecipado.
 *  3. Outra província com pagamento obrigatório.
 *  4. Outra província com autorização individual.
 *  5. Comprovativo submetido e validado.
 *  6. Comprovativo rejeitado e reenviado.
 *  7. Cliente sem autorização a tentar contornar o pagamento.
 *  8. Alteração da taxa depois da encomenda.
 *  9. Isolamento entre clientes e entre províncias.
 * 10. Só gestores da província validam pagamentos.
 *
 *   node pagamentos_encomendas.test.mjs ..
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
const financeiro = async (id) =>
  (await um(`SELECT financial_status, payment_policy, payment_status FROM public.orders WHERE id='${id}'`));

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

const CLI_L = "88880000-0000-0000-0000-000000000001";
const CLI_U = "88880000-0000-0000-0000-000000000002";
const CLI_B = "88880000-0000-0000-0000-000000000003";
const CLI_X = "88880000-0000-0000-0000-000000000004";
const DONO  = "88880000-0000-0000-0000-000000000005";
const GEST_U = "88880000-0000-0000-0000-000000000006";
const VEND = "88880000-0000-0000-0000-000000000007";
const PROD = "88880000-0000-0000-0000-000000000101";

await exec(`
  INSERT INTO auth.users (id) VALUES ('${CLI_L}'),('${CLI_U}'),('${CLI_B}'),('${CLI_X}'),
    ('${DONO}'),('${GEST_U}'),('${VEND}') ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin)
  VALUES
    ('${CLI_L}','customer','Cliente Luanda','+244921111001','${LDA}',false),
    ('${CLI_U}','customer','Cliente Uíge','+244921111002','${UIG}',false),
    ('${CLI_B}','customer','Cliente Benguela','+244921111003','${BGL}',false),
    ('${CLI_X}','customer','Outro Cliente','+244921111004','${BGL}',false),
    ('${DONO}','manager','Gestor Máximo INUKA','+244930800698','${LDA}',true),
    ('${GEST_U}','manager','Gestor Uíge','+244930800699','${UIG}',false),
    ('${VEND}','seller','Representante Luanda','+244927111007','${LDA}',false)
  ON CONFLICT (id) DO UPDATE SET
    role=EXCLUDED.role, full_name=EXCLUDED.full_name, phone=EXCLUDED.phone,
    provincia_id=EXCLUDED.provincia_id, is_national_admin=EXCLUDED.is_national_admin,
    is_active=true;
  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES ('${VEND}','LDA-777',0.10)
    ON CONFLICT (id) DO UPDATE SET code=EXCLUDED.code;
  INSERT INTO public.products (id, sku, name, official_price, is_active, provincia_id)
    VALUES ('${PROD}','PAG-001','Perfume Pagamentos',10000,true,NULL)
    ON CONFLICT (id) DO UPDATE SET is_active=true;
  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id)
    VALUES ('${PROD}',50,0,'${LDA}'),('${PROD}',50,0,'${UIG}'),('${PROD}',50,0,'${BGL}');
  GRANT SELECT, INSERT, UPDATE ON public.orders TO authenticated;
  GRANT SELECT, INSERT ON public.order_payment_proofs, public.order_status_history TO authenticated;
  GRANT SELECT ON public.notifications, public.audit_logs, public.cliente_pagamento_autorizacoes TO authenticated;
`);

const criar = (user, provincia, modo = "delivery") =>
  rpc(user, `SELECT public.place_order(
    '${j([{ product_id: PROD, quantity: 2 }])}'::jsonb, '${modo}', NULL, NULL, NULL,
    '${crypto.randomUUID()}', '${provincia}', 'Lobito', 'Central', 'Rua 1', 'Farol') AS r`);

// 0055/0056: a taxa é sempre definida manualmente e o cliente confirma o total
// antes de poder submeter comprovativo.
const validarTaxa = async (user, orderId, taxa = 0, desc = 'Entrega a combinar') => {
  await rpc(DONO, `SELECT public.definir_taxa_encomenda('${orderId}', ${taxa}, NULL, '${desc}') AS r`);
  return rpc(user, `SELECT public.confirmar_total_encomenda('${orderId}') AS r`);
};

/* ============================================ 1. LUANDA SEM ANTECIPAÇÃO */
console.log("\n--- 1. Luanda: pagamento combinado automático ---");
const ordL = await criar(CLI_L, LDA);
check("1. encomenda criada", !!ordL.ok?.order_id, ordL.erro);
let f = await financeiro(ordL.ok.order_id);
check("1. financeiro = PAGAMENTO_COMBINADO", f.financial_status === "PAGAMENTO_COMBINADO", JSON.stringify(f));
check("1. origem territorial", (await um(`SELECT payment_exception_source, payment_mode FROM public.orders WHERE id='${ordL.ok.order_id}'`)).payment_exception_source === "territorio");
check("1. não marcada como paga", f.payment_status === "pending");
const provaEmL = await rpc(CLI_L, `SELECT public.submeter_comprovativo('${ordL.ok.order_id}', 'x/p.png', 'p.png', 'image/png', 100) AS r`);
check("1. não exige comprovativo", provaEmL.codigo === "22023", provaEmL.erro);
const assocRep = await rpc(DONO, `SELECT public.associar_representante_encomenda('${ordL.ok.order_id}', '${VEND}') AS r`);
check("1. gestor associa representante", assocRep.ok?.representante === VEND, assocRep.erro);
check("1. cliente notificado do representante", Number((await um(`SELECT count(*)::int n FROM public.notifications WHERE user_id='${CLI_L}' AND title='Representante INUKA associado'`)).n) === 1);

/* ============================================== 2. UÍGE SEM ANTECIPAÇÃO */
console.log("\n--- 2. Uíge: excepção territorial ---");
const ordU = await criar(CLI_U, UIG);
check("2. encomenda criada", !!ordU.ok?.order_id, ordU.erro);
f = await financeiro(ordU.ok.order_id);
check("2. PAGAMENTO_COMBINADO", f.financial_status === "PAGAMENTO_COMBINADO", JSON.stringify(f));
check("2. sem comprovativo", Number((await um(`SELECT count(*)::int n FROM public.order_payment_proofs WHERE order_id='${ordU.ok.order_id}'`)).n) === 0);
const prepararU = await rpc(GEST_U, `SELECT public.update_order_status('${ordU.ok.order_id}', 'confirmed'::public.order_status) AS r`);
check("2. avança sem pagamento antecipado", prepararU.ok?.changed === true, prepararU.erro);

/* ======================================= 3. OUTRA PROVÍNCIA: ANTECIPADO */
console.log("\n--- 3. Benguela: pagamento obrigatório ---");
const ordB = await criar(CLI_B, BGL);
check("3. encomenda criada", !!ordB.ok?.order_id, ordB.erro);
f = await financeiro(ordB.ok.order_id);
check("3. AGUARDA_PAGAMENTO", f.financial_status === "AGUARDA_PAGAMENTO", JSON.stringify(f));
check("3. política antecipada", f.payment_policy === "pagamento_antecipado");
await rpc(DONO, `SELECT public.update_order_status('${ordB.ok.order_id}', 'confirmed'::public.order_status) AS r`);
const bloqueio = await rpc(DONO, `SELECT public.update_order_status('${ordB.ok.order_id}', 'preparing'::public.order_status) AS r`);
check("3. não prepara sem pagamento", /Confirme o pagamento/.test(bloqueio.erro ?? ""), bloqueio.erro);

/* ==================================== 4. AUTORIZAÇÃO INDIVIDUAL VÁLIDA */
console.log("\n--- 4. Benguela com autorização individual ---");
const autorizacao = await rpc(DONO, `SELECT public.autorizar_pagamento_combinado(
  '${CLI_B}', '2027-12-31T23:59:59Z'::timestamptz, NULL, 'Cliente de confiança') AS r`);
check("4. autorização concedida", !!autorizacao.ok?.id, autorizacao.erro);
const ordAut = await criar(CLI_B, BGL);
f = await financeiro(ordAut.ok.order_id);
check("4. PAGAMENTO_DISPENSADO", f.financial_status === "PAGAMENTO_DISPENSADO", JSON.stringify(f));
check("4. origem = autorização individual",
  (await um(`SELECT payment_exception_source, payment_authorized_by FROM public.orders WHERE id='${ordAut.ok.order_id}'`)).payment_exception_source === "autorizacao_individual");
check("4. responsável gravado",
  (await um(`SELECT payment_authorized_by FROM public.orders WHERE id='${ordAut.ok.order_id}'`)).payment_authorized_by === DONO);
check("4. histórico da autorização", Number((await um(`SELECT count(*)::int n FROM public.audit_logs WHERE action='pagamento.autorizacao.concedida'`)).n) >= 1);
const confirmarAut = await rpc(DONO, `SELECT public.update_order_status('${ordAut.ok.order_id}', 'confirmed'::public.order_status) AS r`);
const prepararAut = await rpc(DONO, `SELECT public.update_order_status('${ordAut.ok.order_id}', 'preparing'::public.order_status) AS r`);
check("4. dispensa permite avanço", confirmarAut.ok?.changed && prepararAut.ok?.changed, prepararAut.erro);
check("4. não inventa pagamento", (await financeiro(ordAut.ok.order_id)).payment_status === "pending");

/* ================================= 5. COMPROVATIVO SUBMETIDO E VALIDADO */
console.log("\n--- 5. validação manual com valor recebido ---");
const taxaB = await validarTaxa(CLI_B, ordB.ok.order_id);
check("5. taxa definida e total confirmado", taxaB.ok?.alterado === true, taxaB.erro);
const prova1 = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordB.ok.order_id}', '${ordB.ok.order_id}/p1.png', 'comprovativo.png', 'image/png', 4096,
  'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb') AS r`);
check("5. prova registada", !!prova1.ok?.id, prova1.erro);
check("5. COMPROVATIVO_ENVIADO", (await financeiro(ordB.ok.order_id)).financial_status === "COMPROVATIVO_ENVIADO");
check("5. cliente notificado da recepção", Number((await um(`SELECT count(*)::int n FROM public.notifications WHERE user_id='${CLI_B}' AND title='Comprovativo recebido'`)).n) === 1);
check("5. gestores notificados", Number((await um(`SELECT count(*)::int n FROM public.notifications WHERE title='Comprovativo para validar'`)).n) >= 1);
await rpc(DONO, `SELECT public.iniciar_validacao_pagamento('${ordB.ok.order_id}') AS r`);
check("5. EM_VALIDACAO", (await financeiro(ordB.ok.order_id)).financial_status === "EM_VALIDACAO");
const pago = await rpc(DONO, `SELECT public.confirmar_pagamento_encomenda('${ordB.ok.order_id}', 20000, 'Transferência confirmada no banco') AS r`);
check("5. PAGO_CONFIRMADO", pago.ok?.financeiro === "PAGO_CONFIRMADO", pago.erro);
check("5. valor e responsável gravados", Number((await um(`SELECT payment_validated_amount, payment_validated_by FROM public.orders WHERE id='${ordB.ok.order_id}'`)).payment_validated_amount) === 20000);
check("5. payment_status = paid", (await financeiro(ordB.ok.order_id)).payment_status === "paid");
check("5. auditoria da confirmação", Number((await um(`SELECT count(*)::int n FROM public.audit_logs WHERE action='pagamento.confirmado' AND entity_id='${ordB.ok.order_id}'`)).n) === 1);
const prepararPago = await rpc(DONO, `SELECT public.update_order_status('${ordB.ok.order_id}', 'preparing'::public.order_status) AS r`);
check("5. pagamento autoriza preparação", prepararPago.ok?.changed === true, prepararPago.erro);
const duplicado = await rpc(DONO, `SELECT public.confirmar_pagamento_encomenda('${ordB.ok.order_id}', 20000, NULL) AS r`);
check("5. impede dupla confirmação", /não está por validar/.test(duplicado.erro ?? ""), duplicado.erro);

/* ============================= 6. REJEIÇÃO E REENVIO DE COMPROVATIVO */
console.log("\n--- 6. rejeição e novo comprovativo ---");
// A autorização do cenário 4 é revogada: daqui para a frente Benguela volta
// a exigir comprovativo, e o histórico da dispensa fica guardado.
const revogacao = await rpc(DONO, `SELECT public.revogar_autorizacao_pagamento('${CLI_B}', 'Autorização usada apenas no teste') AS r`);
check("6. autorização revogada", revogacao.ok?.alterado === true, revogacao.erro);
check("6. histórico inclui a revogação", Number((await um(`SELECT count(*)::int n FROM public.cliente_pagamento_autorizacoes WHERE customer_id='${CLI_B}' AND is_active=false`)).n) >= 1);
const ordR = await criar(CLI_B, BGL);
check("6. volta a pagamento antecipado", (await financeiro(ordR.ok.order_id)).financial_status === "AGUARDA_PAGAMENTO");
const taxaR = await validarTaxa(CLI_B, ordR.ok.order_id);
check("6. taxa definida e total confirmado", taxaR.ok?.alterado === true, taxaR.erro);
const provaR1 = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordR.ok.order_id}', '${ordR.ok.order_id}/r1.png', 'ruim.png', 'image/png', 2048, NULL) AS r`);
const rejeitar = await rpc(DONO, `SELECT public.rejeitar_pagamento_encomenda('${ordR.ok.order_id}', 'Valor ilegível no comprovativo') AS r`);
check("6. motivo obrigatório na rejeição", rejeitar.ok?.financeiro === "PAGAMENTO_REJEITADO", rejeitar.erro);
check("6. cliente notificado da rejeição", Number((await um(`SELECT count(*)::int n FROM public.notifications WHERE user_id='${CLI_B}' AND title='Comprovativo rejeitado'`)).n) === 1);
await rpc(DONO, `SELECT public.solicitar_novo_comprovativo('${ordR.ok.order_id}', 'Envie imagem legível') AS r`);
check("6. volta a AGUARDA_PAGAMENTO", (await financeiro(ordR.ok.order_id)).financial_status === "AGUARDA_PAGAMENTO");
const provaR2 = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordR.ok.order_id}', '${ordR.ok.order_id}/r2.png', 'certo.png', 'image/png', 3072, NULL) AS r`);
check("6. novo comprovativo aceite", !!provaR2.ok?.id, provaR2.erro);
check("6. antigo marcado como substituído",
  (await um(`SELECT status FROM public.order_payment_proofs WHERE id='${provaR1.ok.id}'`)).status === "substituido");
check("6. histórico preservado", Number((await um(`SELECT count(*)::int n FROM public.order_payment_proofs WHERE order_id='${ordR.ok.order_id}'`)).n) === 2);

/* ================================ 7. TENTATIVA DE CONTORNAR PAGAMENTO */
console.log("\n--- 7. tentativa de contorno sem autorização ---");
const ordC = await criar(CLI_X, BGL);
const directo = await asUser(CLI_X, async () => {
  try {
    const r = await q(`UPDATE public.orders SET financial_status='PAGO_CONFIRMADO' WHERE id='${ordC.ok.order_id}'`);
    return Number(r.affectedRows ?? r.rowCount ?? 0);
  } catch { return -1; }
});
check("7. cliente não altera estado financeiro directamente", directo <= 0, `linhas=${directo}`);
const autoValida = await rpc(CLI_X, `SELECT public.confirmar_pagamento_encomenda('${ordC.ok.order_id}', 20000, NULL) AS r`);
check("7. cliente não se auto-valida", autoValida.codigo === "42501", autoValida.erro);
const provaErrada = await rpc(CLI_X, `SELECT public.submeter_comprovativo(
  '${ordC.ok.order_id}', 'outro/${ordC.ok.order_id}/p.png', 'p.png', 'image/png', 100, NULL) AS r`);
check("7. caminho do comprovativo validado", provaErrada.codigo === "22023", provaErrada.erro);
const tipoErrado = await rpc(CLI_X, `SELECT public.submeter_comprovativo(
  '${ordC.ok.order_id}', '${ordC.ok.order_id}/p.exe', 'p.exe', 'application/octet-stream', 100, NULL) AS r`);
check("7. tipo de ficheiro validado na base", tipoErrado.codigo === "22023", tipoErrado.erro);

/* ============================ 8. TAXA ALTERADA DEPOIS DA ENCOMENDA */
console.log("\n--- 8. alteração da taxa exige confirmação do cliente ---");
const taxa = await rpc(DONO, `SELECT public.definir_taxa_encomenda('${ordB.ok.order_id}', 1500, 'Transportadora parceira') AS r`);
check("8. taxa definida", taxa.ok?.confirmada === true, taxa.erro);
check("8. total actualizado", Number((await um(`SELECT total_amount FROM public.orders WHERE id='${ordB.ok.order_id}'`)).total_amount) === 21500);
check("8. confirmação pendente", (await um(`SELECT total_confirmacao_pendente FROM public.orders WHERE id='${ordB.ok.order_id}'`)).total_confirmacao_pendente === true);
const bloqueioTotal = await rpc(DONO, `SELECT public.update_order_status('${ordB.ok.order_id}', 'in_delivery'::public.order_status, NULL) AS r`);
check("8. avanço bloqueado até aceitar total", /confirmar o novo total/.test(bloqueioTotal.erro ?? ""), bloqueioTotal.erro);
const aceite = await rpc(CLI_B, `SELECT public.confirmar_total_encomenda('${ordB.ok.order_id}') AS r`);
check("8. cliente confirma novo total", aceite.ok?.alterado === true, aceite.erro);
check("8. bandeira limpa", (await um(`SELECT total_confirmacao_pendente FROM public.orders WHERE id='${ordB.ok.order_id}'`)).total_confirmacao_pendente === false);
const retoma = await rpc(DONO, `SELECT public.update_order_status('${ordB.ok.order_id}', 'in_delivery'::public.order_status, NULL) AS r`);
check("8. logística retoma após aceitação", retoma.ok?.changed === true, retoma.erro);

/* ========================================== 9. ISOLAMENTO DE DADOS */
console.log("\n--- 9. isolamento entre clientes e províncias ---");
const vistoPorX = await asUser(CLI_X, async () =>
  Number((await um(`SELECT count(*)::int n FROM public.orders WHERE id='${ordB.ok.order_id}'`)).n)
);
check("9. outro cliente não vê a encomenda", vistoPorX === 0, `vistas=${vistoPorX}`);
const provaDeOutro = await rpc(CLI_X, `SELECT public.submeter_comprovativo(
  '${ordB.ok.order_id}', '${ordB.ok.order_id}/x.png', 'x.png', 'image/png', 100, NULL) AS r`);
check("9. outro cliente não envia comprovativo", provaDeOutro.codigo === "42501", provaDeOutro.erro);
const gestorUige = await rpc(GEST_U, `SELECT public.confirmar_pagamento_encomenda('${ordR.ok.order_id}', 20000, NULL) AS r`);
check("9. gestor de outra província não valida", gestorUige.codigo === "42501", gestorUige.erro);
const provasDeOutro = await asUser(CLI_X, async () =>
  Number((await um(`SELECT count(*)::int n FROM public.order_payment_proofs WHERE order_id='${ordB.ok.order_id}'`)).n)
);
check("9. comprovativo privado por cliente", provasDeOutro === 0, `vistas=${provasDeOutro}`);

/* ================================== 10. VALIDAÇÃO POR GESTÃO AUTORIZADA */
console.log("\n--- 10. apenas gestores da província validam ---");
const vendedorValida = await rpc(VEND, `SELECT public.confirmar_pagamento_encomenda('${ordR.ok.order_id}', 20000, NULL) AS r`);
check("10. colaborador não valida", vendedorValida.codigo === "42501", vendedorValida.erro);
const resposta = await rpc(DONO, `SELECT public.dados_pagamento_inuka() AS r`);
check("10. dados bancários configuráveis e protegidos", resposta.ok?.iban === "0055.0000.2788.5146.1014.5", resposta.erro);
const politica = await rpc(DONO, `SELECT public.definir_politica_pagamento_provincia('${BGL}', 'combinado') AS r`);
check("10. gestão altera política provincial", politica.ok?.politica === "combinado", politica.erro);
const novaOrdem = await criar(CLI_X, BGL);
check("10. nova encomenda segue a política alterada",
  (await financeiro(novaOrdem.ok.order_id)).financial_status === "PAGAMENTO_COMBINADO", novaOrdem.erro);
await rpc(DONO, `SELECT public.definir_politica_pagamento_provincia('${BGL}', 'antecipado') AS r`);

console.log(failures === 0 ? "\nTUDO PASSOU" : `\n${failures} FALHAS`);
process.exitCode = failures ? 1 : 0;
