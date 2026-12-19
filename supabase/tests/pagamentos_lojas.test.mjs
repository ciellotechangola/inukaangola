/**
 * 0055/0056 — MÉTODOS DE PAGAMENTO, TAXA DESCRITIVA, LOJAS VALIDADAS,
 * LEVANTAMENTO NACIONAL, STOCK POR LOJA E CAIXA.
 *
 * Cenários:
 *  A. Métodos de pagamento: semente exacta, CRUD só do Gestor Máximo,
 *     alteração visível de imediato no cliente, método inactivo recusado.
 *  B. Taxa de entrega SEMPRE manual, com descrição, total actualizado e
 *     bloqueio do comprovativo enquanto a taxa/total não estiverem fechados.
 *  C. Comprovativo ligado ao método escolhido e protecção contra eliminação.
 *  D. Levantamento em qualquer província: lojas validadas + activas + com
 *     stock; lojas suspensas/pendentes/sem stock escondidas e recusadas no
 *     servidor; reserva, baixa e libertação de stock na loja certa.
 *  E. Caixa por loja: movimentos, resumo, fecho com diferença e isolamento.
 *  F. Gestão de lojas: criar (nasce pendente), validar, listar por província,
 *     detalhe com stock/movimentos/caixa/saldo/histórico.
 *
 *   node pagamentos_lojas.test.mjs ..
 */
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";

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
const num = (v) => Number(v);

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

const LOJA_LDA = (await um(`SELECT id FROM public.lojas WHERE codigo='LDA-01'`)).id;
const LOJA_UIG = (await um(`SELECT id FROM public.lojas WHERE codigo='UIG-01'`)).id;
const LOJA_BGL = (await um(`SELECT id FROM public.lojas WHERE codigo='BGL-01'`)).id;

const CLI_L = "77770000-0000-0000-0000-000000000001";
const CLI_U = "77770000-0000-0000-0000-000000000002";
const CLI_B = "77770000-0000-0000-0000-000000000003";
const OWNER = "77770000-0000-0000-0000-000000000004";
const GEST_L = "77770000-0000-0000-0000-000000000005";
const GEST_U = "77770000-0000-0000-0000-000000000006";
const GEST_B = "77770000-0000-0000-0000-000000000007";
const PROD = "77770000-0000-0000-0000-000000000101";
const PROD_NAC = "77770000-0000-0000-0000-000000000102";

await exec(`
  INSERT INTO auth.users (id) VALUES
    ('${CLI_L}'),('${CLI_U}'),('${CLI_B}'),('${OWNER}'),
    ('${GEST_L}'),('${GEST_U}'),('${GEST_B}')
  ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin) VALUES
    ('${CLI_L}','customer','Cliente Luanda','+244922000001','${LDA}',false),
    ('${CLI_U}','customer','Cliente Uíge','+244922000002','${UIG}',false),
    ('${CLI_B}','customer','Cliente Benguela','+244922000003','${BGL}',false),
    ('${OWNER}','manager','Gestor Máximo INUKA','+244930800698','${LDA}',true),
    ('${GEST_L}','manager','Gestor Luanda','+244922000005','${LDA}',false),
    ('${GEST_U}','manager','Gestor Uíge','+244922000006','${UIG}',false),
    ('${GEST_B}','manager','Gestor Benguela','+244922000007','${BGL}',false)
  ON CONFLICT (id) DO UPDATE SET
    role=EXCLUDED.role, full_name=EXCLUDED.full_name, phone=EXCLUDED.phone,
    provincia_id=EXCLUDED.provincia_id, is_national_admin=EXCLUDED.is_national_admin,
    is_active=true;
  INSERT INTO public.products (id, sku, name, official_price, is_active, provincia_id)
    VALUES ('${PROD}','PLG-001','Perfume Pagamentos e Lojas',10000,true,NULL),
           ('${PROD_NAC}','PLG-002','Perfume Stock Nacional',10000,true,NULL)
    ON CONFLICT (id) DO UPDATE SET is_active=true;
`);

// Stock inicial: PROD em três lojas; PROD_NAC SÓ na Loja Luanda (para provar
// que as lojas validadas das outras províncias acedem ao stock nacional).
// 0057: só LDA-01 e UIG-01 nascem validadas; as restantes ficam em análise.
await q(`INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id)
         VALUES ('${PROD}', 20, 0, '${LDA}', '${LOJA_LDA}'),
                ('${PROD}', 20, 0, '${UIG}', '${LOJA_UIG}'),
                ('${PROD}', 20, 0, '${BGL}', '${LOJA_BGL}'),
                ('${PROD_NAC}', 5, 0, '${LDA}', '${LOJA_LDA}')`);

await exec(`
  GRANT SELECT ON public.orders, public.order_status_history, public.order_payment_proofs TO authenticated;
  GRANT SELECT ON public.notifications, public.audit_logs, public.inventory_movements TO authenticated;
`);

const metodoId = async (nome) =>
  (await um(`SELECT id FROM public.metodos_pagamento WHERE nome='${nome}'`)).id;
const stockLoja = async (lojaId, produto = PROD) => {
  const r = await um(`SELECT quantity, reserved_quantity FROM public.inventory
                      WHERE product_id='${produto}' AND loja_id='${lojaId}'`);
  return { quantity: num(r.quantity), reserved: num(r.reserved_quantity) };
};
const movsRef = async (orderId, tipo = null) => {
  const o = await um(`SELECT reference FROM public.orders WHERE id='${orderId}'`);
  return q(`SELECT type, quantity, loja_id, notes FROM public.inventory_movements
            WHERE reference='${o.reference}'${tipo ? ` AND type='${tipo}'` : ""} ORDER BY created_at, id`);
};
const criarDelivery = (user, provincia, qtd = 2) =>
  rpc(user, `SELECT public.place_order(
    p_items => '${j([{ product_id: PROD, quantity: qtd }])}'::jsonb,
    p_delivery_method => 'delivery',
    p_client_ref => '${crypto.randomUUID()}',
    p_delivery_provincia_id => '${provincia}',
    p_delivery_municipio => 'Lobito',
    p_delivery_bairro => 'Central',
    p_delivery_rua => 'Rua 1',
    p_delivery_ponto_referencia => 'Farol') AS r`);
const criarPickup = (user, lojaId, qtd = 1) =>
  rpc(user, `SELECT public.place_order(
    p_items => '${j([{ product_id: PROD, quantity: qtd }])}'::jsonb,
    p_delivery_method => 'pickup',
    p_client_ref => '${crypto.randomUUID()}',
    p_pickup_store_id => '${lojaId}') AS r`);
const mudar = (uid, id, estado) =>
  rpc(uid, `SELECT public.update_order_status('${id}', '${estado}'::public.order_status) AS r`);

/* ============================================================ A. MÉTODOS */
console.log("\n--- A. métodos de pagamento dinâmicos (0055) ---");

const listaOwner = await rpc(OWNER, `SELECT public.listar_metodos_pagamento(true) AS r`);
const nomes = (listaOwner.ok ?? []).map((m) => m.nome);
const esperados = ["BAI", "ATLÂNTICO", "STANDER BANK", "BCI EMBAIXADOR", "BCI EMPRESA", "EXPRESS"];
check("A1. seis métodos semeados com os nomes exactos",
  esperados.every((n) => nomes.includes(n)) && nomes.length === 6, JSON.stringify(nomes));
const bciEmp = (listaOwner.ok ?? []).find((m) => m.nome === "BCI EMPRESA");
check("A1. BCI EMPRESA nasce inactivo e sem IBAN inventado",
  bciEmp && bciEmp.is_active === false && !bciEmp.iban, JSON.stringify(bciEmp));
const express = (listaOwner.ok ?? []).find((m) => m.nome === "EXPRESS");
check("A1. EXPRESS é do tipo express com credencial",
  express?.tipo === "express" && express?.credencial === "927 991 441", JSON.stringify(express));

const dadosCli = await rpc(CLI_B, `SELECT public.dados_pagamento_inuka() AS r`);
const metodosCli = dadosCli.ok?.metodos ?? [];
check("A2. cliente recebe só os métodos activos (5, sem BCI EMPRESA)",
  metodosCli.length === 5 && !metodosCli.some((m) => m.nome === "BCI EMPRESA"),
  JSON.stringify(metodosCli.map((m) => m.nome)));
check("A2. mensagem institucional presente",
  /A INUKA Angola é uma empresa\./.test(dadosCli.ok?.mensagem ?? "") &&
  /procedimentos de resolução e reembolso correspondentes/.test(dadosCli.ok?.mensagem ?? ""),
  dadosCli.ok?.mensagem);
check("A2. BAI com IBAN inicial do enunciado",
  metodosCli.find((m) => m.nome === "BAI")?.iban === "AO06.0040.0000.9606.2839.1010.4",
  metodosCli.find((m) => m.nome === "BAI")?.iban);

const gestorCria = await rpc(GEST_L, `SELECT public.guardar_metodo_pagamento(
  p_nome => 'MÉTODO PIRATA', p_tipo => 'express', p_titular => 'X', p_credencial => '123') AS r`);
check("A3. gestor provincial não cria métodos", gestorCria.codigo === "42501", gestorCria.erro);
const gestorListaInactivos = await rpc(GEST_L, `SELECT public.listar_metodos_pagamento(true) AS r`);
check("A3. gestor provincial não lista inactivos", gestorListaInactivos.codigo === "42501", gestorListaInactivos.erro);
const gestorApaga = await rpc(GEST_L, `SELECT public.eliminar_metodo_pagamento('${await metodoId("EXPRESS")}') AS r`);
check("A3. gestor provincial não elimina métodos", gestorApaga.codigo === "42501", gestorApaga.erro);
const clienteCria = await rpc(CLI_B, `SELECT public.guardar_metodo_pagamento(
  p_nome => 'CLIENTE', p_tipo => 'express', p_titular => 'X', p_credencial => '1') AS r`);
check("A3. cliente não cria métodos", clienteCria.codigo === "42501", clienteCria.erro);

const baiId = await metodoId("BAI");
const novoIban = "AO06.0040.9999.8888.7777.6666.5";
const editou = await rpc(OWNER, `SELECT public.guardar_metodo_pagamento(
  p_id => '${baiId}', p_nome => 'BAI', p_tipo => 'banco',
  p_banco => 'Banco Angolano de Investimentos (BAI)',
  p_titular => 'Wilson Tomás BAI', p_iban => '${novoIban}',
  p_instrucoes => 'Transfira e carregue o comprovativo.', p_ordem => 1, p_is_active => true) AS r`);
check("A4. Gestor Máximo edita IBAN do BAI", editou.ok?.iban === novoIban, editou.erro);
const dadosCli2 = await rpc(CLI_B, `SELECT public.dados_pagamento_inuka() AS r`);
check("A4. cliente vê o novo IBAN de imediato",
  dadosCli2.ok?.metodos?.find((m) => m.nome === "BAI")?.iban === novoIban,
  dadosCli2.ok?.metodos?.find((m) => m.nome === "BAI")?.iban);
check("A4. auditoria da edição registada",
  num((await um(`SELECT count(*)::int n FROM public.audit_logs WHERE action='pagamento.metodo.editado' AND entity_id='${baiId}'`)).n) >= 1);

const semIban = await rpc(OWNER, `SELECT public.guardar_metodo_pagamento(
  p_nome => 'BANCO SEM IBAN', p_tipo => 'banco', p_titular => 'Titular', p_is_active => true) AS r`);
check("A5. método bancário activo sem IBAN é recusado", semIban.codigo === "22023", semIban.erro);
const semTitular = await rpc(OWNER, `SELECT public.guardar_metodo_pagamento(
  p_nome => 'SEM TITULAR', p_tipo => 'express', p_credencial => '999', p_is_active => true) AS r`);
check("A5. método activo sem titular é recusado", semTitular.codigo === "22023", semTitular.erro);
const duplicado = await rpc(OWNER, `SELECT public.guardar_metodo_pagamento(
  p_nome => 'bai', p_tipo => 'banco', p_titular => 'T', p_iban => 'AO06.1', p_is_active => true) AS r`);
check("A5. nome duplicado (sem distinguir maiúsculas) é recusado", duplicado.codigo === "23505", duplicado.erro);

const criado = await rpc(OWNER, `SELECT public.guardar_metodo_pagamento(
  p_nome => 'UNITEL MONEY', p_tipo => 'express', p_banco => 'Unitel Money',
  p_titular => 'INUKA Angola', p_credencial => '923 000 111',
  p_instrucoes => 'Envie por Unitel Money.', p_ordem => 7, p_is_active => true) AS r`);
check("A6. Gestor Máximo cria novo método", criado.ok?.id && criado.ok?.nome === "UNITEL MONEY", criado.erro);
const dadosCli3 = await rpc(CLI_B, `SELECT public.dados_pagamento_inuka() AS r`);
check("A6. novo método aparece de imediato no cliente",
  dadosCli3.ok?.metodos?.some((m) => m.nome === "UNITEL MONEY" && m.credencial === "923 000 111"));

const desactivado = await rpc(OWNER, `SELECT public.guardar_metodo_pagamento(
  p_id => '${criado.ok.id}', p_nome => 'UNITEL MONEY', p_tipo => 'express',
  p_banco => 'Unitel Money', p_titular => 'INUKA Angola', p_credencial => '923 000 111',
  p_ordem => 7, p_is_active => false) AS r`);
check("A7. método desactivado", desactivado.ok?.is_active === false, desactivado.erro);
const dadosCli4 = await rpc(CLI_B, `SELECT public.dados_pagamento_inuka() AS r`);
check("A7. método inactivo desaparece do cliente",
  !dadosCli4.ok?.metodos?.some((m) => m.nome === "UNITEL MONEY"));
const apagado = await rpc(OWNER, `SELECT public.eliminar_metodo_pagamento('${criado.ok.id}') AS r`);
check("A7. método nunca usado pode ser eliminado", apagado.ok?.eliminado === true, apagado.erro);

/* ==================================================== B. TAXA MANUAL */
console.log("\n--- B. taxa de entrega manual e descritiva (0055/0056) ---");

const ordB = await criarDelivery(CLI_B, BGL, 2);
check("B1. encomenda de entrega criada", !!ordB.ok?.order_id, ordB.erro);
check("B1. entrega nasce SEMPRE com taxa pendente (mesmo fora de Luanda/Uíge)",
  num(ordB.ok?.delivery_fee) === 0 && ordB.ok?.delivery_fee_pendente === true,
  JSON.stringify({ taxa: ordB.ok?.delivery_fee, pendente: ordB.ok?.delivery_fee_pendente }));
check("B1. total inicial só com produtos (2 × 10 000)", num(ordB.ok?.total) === 20000, String(ordB.ok?.total));

const provaSemTaxa = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordB.ok.order_id}', '${ordB.ok.order_id}/p0.png', 'p.png', 'image/png', 1000, NULL) AS r`);
check("B2. comprovativo bloqueado enquanto a taxa está pendente",
  provaSemTaxa.codigo === "22023" && /taxa de entrega ainda está por validar/i.test(provaSemTaxa.erro ?? ""),
  provaSemTaxa.erro);

const taxaOutroGestor = await rpc(GEST_U, `SELECT public.definir_taxa_encomenda(
  '${ordB.ok.order_id}', 2500, 'Teste', 'Transporte interprovincial') AS r`);
check("B3. gestor de outra província não define a taxa", taxaOutroGestor.codigo === "42501", taxaOutroGestor.erro);
const taxaCliente = await rpc(CLI_B, `SELECT public.definir_taxa_encomenda(
  '${ordB.ok.order_id}', 1, NULL, 'Pirata') AS r`);
check("B3. cliente não define a taxa", taxaCliente.codigo === "42501", taxaCliente.erro);
const taxaNegativa = await rpc(GEST_B, `SELECT public.definir_taxa_encomenda(
  '${ordB.ok.order_id}', -5, NULL, 'Erro') AS r`);
check("B3. taxa negativa recusada", taxaNegativa.codigo === "22023", taxaNegativa.erro);

const taxa = await rpc(GEST_B, `SELECT public.definir_taxa_encomenda(
  '${ordB.ok.order_id}', 2500, 'Cobrado pela transportadora', 'Transporte interprovincial') AS r`);
check("B4. gestor define taxa + descrição", taxa.ok?.confirmada === true && taxa.ok?.descricao === "Transporte interprovincial", taxa.erro);
check("B4. total actualizado para 22 500", num(taxa.ok?.total) === 22500, String(taxa.ok?.total));
const ordBLinha = await um(`SELECT total_amount, delivery_fee, delivery_fee_pendente, taxa_descricao,
                                   taxa_observacao, total_confirmacao_pendente, taxa_confirmada_por
                            FROM public.orders WHERE id='${ordB.ok.order_id}'`);
check("B4. base guarda descrição, valor e responsável",
  num(ordBLinha.delivery_fee) === 2500 && ordBLinha.taxa_descricao === "Transporte interprovincial" &&
  ordBLinha.taxa_observacao === "Cobrado pela transportadora" &&
  ordBLinha.delivery_fee_pendente === false && ordBLinha.total_confirmacao_pendente === true &&
  ordBLinha.taxa_confirmada_por === GEST_B, JSON.stringify(ordBLinha));
check("B4. histórico público da taxa",
  num((await um(`SELECT count(*)::int n FROM public.order_status_history
                 WHERE order_id='${ordB.ok.order_id}' AND detalhe->>'tipo'='taxa' AND publico`)).n) === 1);
const notifTaxa = await um(`SELECT body FROM public.notifications
                            WHERE user_id='${CLI_B}' AND title='Taxa de entrega definida'`);
check("B4. cliente notificado com valor, descrição e novo total",
  /2500/.test(notifTaxa.body ?? "") && /Transporte interprovincial/.test(notifTaxa.body ?? "") &&
  /22500/.test(notifTaxa.body ?? ""), notifTaxa.body);

const provaSemConfirmar = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordB.ok.order_id}', '${ordB.ok.order_id}/p1.png', 'p.png', 'image/png', 1000, NULL) AS r`);
check("B5. comprovativo bloqueado até o cliente confirmar o novo total",
  provaSemConfirmar.codigo === "22023" && /Confirme primeiro o novo total/i.test(provaSemConfirmar.erro ?? ""),
  provaSemConfirmar.erro);
const confirmouTotal = await rpc(CLI_B, `SELECT public.confirmar_total_encomenda('${ordB.ok.order_id}') AS r`);
check("B5. cliente confirma o novo total", confirmouTotal.ok?.alterado === true, confirmouTotal.erro);

// Encomenda de retirada nunca tem taxa.
const ordRet = await criarPickup(CLI_U, LOJA_UIG, 1);
check("B6. retirada criada sem taxa", ordRet.ok?.order_id && num(ordRet.ok?.delivery_fee) === 0 && ordRet.ok?.delivery_fee_pendente === false, ordRet.erro);
const taxaRetirada = await rpc(GEST_U, `SELECT public.definir_taxa_encomenda(
  '${ordRet.ok.order_id}', 500, NULL, 'Não aplicável') AS r`);
check("B6. taxa recusada em retirada na loja", taxaRetirada.codigo === "22023", taxaRetirada.erro);
await rpc(CLI_U, `SELECT public.update_order_status('${ordRet.ok.order_id}', 'cancelled'::public.order_status) AS r`);

/* ============================================ C. COMPROVATIVO + MÉTODO */
console.log("\n--- C. comprovativo ligado ao método escolhido ---");

const metodoInactivo = await metodoId("BCI EMPRESA");
const provaInactivo = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordB.ok.order_id}', '${ordB.ok.order_id}/pi.png', 'pi.png', 'image/png', 1000, NULL, '${metodoInactivo}') AS r`);
check("C1. método inactivo recusado no comprovativo", provaInactivo.codigo === "22023", provaInactivo.erro);
const provaFantasma = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordB.ok.order_id}', '${ordB.ok.order_id}/pf.png', 'pf.png', 'image/png', 1000, NULL, '${crypto.randomUUID()}') AS r`);
check("C1. método inexistente recusado", provaFantasma.codigo === "22023", provaFantasma.erro);

const prova = await rpc(CLI_B, `SELECT public.submeter_comprovativo(
  '${ordB.ok.order_id}', '${ordB.ok.order_id}/p2.png', 'comprovativo.png', 'image/png', 4096,
  'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc', '${baiId}') AS r`);
check("C2. comprovativo aceite com o método BAI",
  !!prova.ok?.id && prova.ok?.metodo_pagamento_nome === "BAI", prova.erro);
const provaRow = await um(`SELECT metodo_pagamento_id, metodo_pagamento_nome, status
                           FROM public.order_payment_proofs WHERE id='${prova.ok.id}'`);
check("C2. comprovativo guarda o método",
  provaRow.metodo_pagamento_id === baiId && provaRow.metodo_pagamento_nome === "BAI", JSON.stringify(provaRow));
const ordProva = await um(`SELECT financial_status::text, payment_method_id FROM public.orders WHERE id='${ordB.ok.order_id}'`);
check("C2. encomenda fica COMPROVATIVO_ENVIADO com o método",
  ordProva.financial_status === "COMPROVATIVO_ENVIADO" && ordProva.payment_method_id === baiId, JSON.stringify(ordProva));
const notifProva = await um(`SELECT body FROM public.notifications
                             WHERE user_id='${CLI_B}' AND title='Comprovativo recebido' ORDER BY created_at DESC LIMIT 1`);
check("C2. notificação menciona o método", /BAI/.test(notifProva.body ?? ""), notifProva.body);

const apagarUsado = await rpc(OWNER, `SELECT public.eliminar_metodo_pagamento('${baiId}') AS r`);
check("C3. método usado em comprovativo não pode ser eliminado",
  apagarUsado.codigo === "23503" && /Desactive-o em vez de eliminar/i.test(apagarUsado.erro ?? ""), apagarUsado.erro);

/* ==================================== D. LEVANTAMENTO POR PROVÍNCIA */
console.log("\n--- D. levantamento nacional com lojas validadas + stock ---");

const dispLda = await rpc(CLI_L, `SELECT public.lojas_para_levantamento(
  '${LDA}', '${j([{ product_id: PROD, quantity: 2 }])}'::jsonb) AS r`);
check("D1. Luanda tem loja validada com stock",
  dispLda.ok?.disponivel === true && dispLda.ok?.lojas?.some((l) => l.id === LOJA_LDA) && !dispLda.ok?.mensagem,
  JSON.stringify(dispLda.ok ?? dispLda.erro));

const dispUigDefault = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  NULL, '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb) AS r`);
check("D1. sem província indicada usa a do cliente (Uíge)",
  dispUigDefault.ok?.provincia_id === UIG && dispUigDefault.ok?.lojas?.some((l) => l.id === LOJA_UIG),
  JSON.stringify(dispUigDefault.ok ?? dispUigDefault.erro));

const dispOutraProv = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  '${LDA}', '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb) AS r`);
check("D1. cliente pode escolher outra província para levantar",
  dispOutraProv.ok?.provincia_id === LDA && dispOutraProv.ok?.disponivel === true,
  JSON.stringify(dispOutraProv.ok ?? dispOutraProv.erro));

// Loja nova: nasce pendente e não aparece.
const nova = await rpc(GEST_U, `SELECT public.guardar_loja(
  p_codigo => 'UIG-02', p_nome => 'Loja Uíge Centro', p_provincia_id => '${UIG}',
  p_telefone => '923111222', p_endereco => 'Rua do Comércio', p_municipio => 'Uíge',
  p_responsavel_nome => 'Ana Silva', p_responsavel_contacto => '923333444') AS r`);
check("D2. loja nova criada", !!nova.ok?.id && nova.ok?.codigo === "UIG-02", nova.erro);
check("D2. loja nova nasce PENDENTE de validação", nova.ok?.estado_validacao === "pendente", JSON.stringify(nova.ok));
check("D2. campos de gestão guardados",
  nova.ok?.municipio === "Uíge" && nova.ok?.responsavel_nome === "Ana Silva" &&
  nova.ok?.responsavel_contacto === "923333444", JSON.stringify(nova.ok));
const novaId = nova.ok.id;

const dispPendente = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  '${UIG}', '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb) AS r`);
check("D2. loja pendente não aparece nas opções de levantamento",
  !dispPendente.ok?.lojas?.some((l) => l.id === novaId), JSON.stringify(dispPendente.ok?.lojas?.map((l) => l.codigo)));

const pickupPendente = await criarPickup(CLI_U, novaId, 1);
check("D2. servidor recusa levantamento em loja pendente com a mensagem oficial",
  pickupPendente.codigo === "22023" &&
  /De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização\. Seleccione outra modalidade de entrega\./.test(pickupPendente.erro ?? ""),
  pickupPendente.erro);

const outroGestorValida = await rpc(GEST_B, `SELECT public.decidir_validacao_loja('${novaId}', 'validada') AS r`);
check("D3. gestor de outra província não valida a loja", outroGestorValida.codigo === "42501", outroGestorValida.erro);
const suspenderSemMotivo = await rpc(GEST_U, `SELECT public.decidir_validacao_loja('${novaId}', 'suspensa') AS r`);
check("D3. suspender/rejeitar exige motivo", suspenderSemMotivo.codigo === "22023", suspenderSemMotivo.erro);
const emAnalise = await rpc(GEST_U, `SELECT public.decidir_validacao_loja('${novaId}', 'em_analise') AS r`);
check("D3. loja passa a Em análise", emAnalise.ok?.estado_validacao === "em_analise", emAnalise.erro);
const validada = await rpc(GEST_U, `SELECT public.decidir_validacao_loja('${novaId}', 'validada') AS r`);
check("D3. gestor da província valida a loja", validada.ok?.estado_validacao === "validada", validada.erro);
const novaRow = await um(`SELECT estado_validacao::text, validada_por, validada_em FROM public.lojas WHERE id='${novaId}'`);
check("D3. validação fica registada com responsável e data",
  novaRow.estado_validacao === "validada" && novaRow.validada_por === GEST_U && !!novaRow.validada_em, JSON.stringify(novaRow));

// 0057: a loja validada acede a TODO o stock (stock nacional). Mesmo sem
// inventário local, a nova loja aparece e reserva onde o stock existe.
const dispSemStockLoja = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  '${UIG}', '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb) AS r`);
check("D4. loja validada sem stock local aparece (stock nacional)",
  dispSemStockLoja.ok?.lojas?.some((l) => l.id === novaId) &&
  dispSemStockLoja.ok?.lojas?.some((l) => l.id === LOJA_UIG) &&
  dispSemStockLoja.ok?.disponivel === true,
  JSON.stringify(dispSemStockLoja.ok?.lojas?.map((l) => l.codigo)));

const antesUigD4 = await stockLoja(LOJA_UIG);
const pickupSemStock = await criarPickup(CLI_U, novaId, 1);
check("D4. levantamento em loja sem stock local é aceite e reserva no stock nacional",
  !!pickupSemStock.ok?.order_id && pickupSemStock.ok?.pickup_store_id === novaId,
  pickupSemStock.erro);
const movD4 = await movsRef(pickupSemStock.ok?.order_id ?? "", "reservation");
check("D4. reserva sai da mesma província com stock (Loja Uíge), não da loja sem inventário",
  movD4.length === 1 && movD4[0].loja_id === LOJA_UIG && num(movD4[0].quantity) === 1,
  JSON.stringify(movD4));
check("D4. stock da Loja Uíge reservado em 1 un.",
  (await stockLoja(LOJA_UIG)).reserved - antesUigD4.reserved === 1,
  JSON.stringify({ antes: antesUigD4, depois: await stockLoja(LOJA_UIG) }));
const cancD4 = await mudar(CLI_U, pickupSemStock.ok.order_id, "cancelled");
check("D4. cancelar liberta a reserva na loja que a tinha",
  cancD4.ok?.changed === true && (await stockLoja(LOJA_UIG)).reserved === antesUigD4.reserved,
  cancD4.erro);

await q(`INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id)
         VALUES ('${PROD}', 3, 0, '${UIG}', '${novaId}')`);
const dispComStock = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  '${UIG}', '${j([{ product_id: PROD, quantity: 2 }])}'::jsonb) AS r`);
check("D5. loja validada com stock suficiente aparece (com campos públicos)",
  dispComStock.ok?.lojas?.some((l) => l.id === novaId && l.municipio === "Uíge" && l.responsavel_nome === "Ana Silva") &&
  dispComStock.ok?.lojas?.some((l) => l.id === LOJA_UIG),
  JSON.stringify(dispComStock.ok?.lojas?.find((l) => l.id === novaId)));

// Suspender a nova loja: desaparece das opções; a principal continua a servir.
await rpc(GEST_U, `SELECT public.decidir_validacao_loja('${novaId}', 'suspensa', 'Auditoria interna') AS r`);
const dispComSuspensa = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  '${UIG}', '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb) AS r`);
check("D6. loja suspensa desaparece das opções de levantamento",
  !dispComSuspensa.ok?.lojas?.some((l) => l.id === novaId) &&
  dispComSuspensa.ok?.lojas?.some((l) => l.id === LOJA_UIG),
  JSON.stringify(dispComSuspensa.ok?.lojas?.map((l) => l.codigo)));
const pickupSuspensa = await criarPickup(CLI_U, novaId, 1);
check("D6. servidor recusa levantamento em loja suspensa",
  pickupSuspensa.codigo === "22023" && /De momento, não existe uma loja autorizada/.test(pickupSuspensa.erro ?? ""),
  pickupSuspensa.erro);
await rpc(GEST_U, `SELECT public.decidir_validacao_loja('${novaId}', 'validada') AS r`);

// Província sem loja validada (Benguela está em análise): mensagem oficial.
const dispSemNenhuma = await rpc(CLI_B, `SELECT public.lojas_para_levantamento(
  '${BGL}', '${j([{ product_id: PROD, quantity: 4 }])}'::jsonb) AS r`);
check("D6. província sem loja validada devolve a mensagem oficial",
  dispSemNenhuma.ok?.disponivel === false && (dispSemNenhuma.ok?.lojas ?? []).length === 0 &&
  dispSemNenhuma.ok?.mensagem === "De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.",
  JSON.stringify(dispSemNenhuma.ok));
const pickupEmAnalise = await criarPickup(CLI_B, LOJA_BGL, 1);
check("D6. servidor recusa levantamento em loja em análise",
  pickupEmAnalise.codigo === "22023" && /De momento, não existe uma loja autorizada/.test(pickupEmAnalise.erro ?? ""),
  pickupEmAnalise.erro);

// Mesmo com lojas validadas, sem stock nacional suficiente não há levantamento.
const dispSemStockNac = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  '${UIG}', '${j([{ product_id: PROD, quantity: 9999 }])}'::jsonb) AS r`);
check("D6. stock nacional insuficiente esconde as lojas e devolve a mensagem oficial",
  dispSemStockNac.ok?.disponivel === false && (dispSemStockNac.ok?.lojas ?? []).length === 0 &&
  dispSemStockNac.ok?.mensagem === "De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.",
  JSON.stringify(dispSemStockNac.ok));

// Reserva na loja certa.
const antesNova = await stockLoja(novaId);
const pedido = await criarPickup(CLI_U, novaId, 2);
check("D7. pedido de levantamento criado na loja validada", !!pedido.ok?.order_id, pedido.erro);
check("D7. encomenda aponta para a loja e província escolhidas",
  pedido.ok?.pickup_store_id === novaId && pedido.ok?.pickup_provincia_id === UIG &&
  pedido.ok?.pickup_store_nome === "Loja Uíge Centro", JSON.stringify(pedido.ok));
const ordPedido = await um(`SELECT pickup_store_id, provincia_id, delivery_fee, delivery_fee_pendente
                            FROM public.orders WHERE id='${pedido.ok.order_id}'`);
check("D7. base regista pickup_store_id e província da loja",
  ordPedido.pickup_store_id === novaId && ordPedido.provincia_id === UIG &&
  num(ordPedido.delivery_fee) === 0 && ordPedido.delivery_fee_pendente === false, JSON.stringify(ordPedido));
const depoisNova = await stockLoja(novaId);
check("D7. stock reservado na loja escolhida (2 un.)",
  depoisNova.reserved - antesNova.reserved === 2 && depoisNova.quantity === antesNova.quantity,
  JSON.stringify({ antes: antesNova, depois: depoisNova }));
const movReserva = await movsRef(pedido.ok.order_id, "reservation");
check("D7. movimento de reserva registado na loja",
  movReserva.length === 1 && movReserva[0].loja_id === novaId && num(movReserva[0].quantity) === 2,
  JSON.stringify(movReserva));

// Com stock nacional, uma segunda reserva de 2 ainda caberia; o limite é o
// total real disponível em todas as lojas.
const reservaDupla = await criarPickup(CLI_U, novaId, 9999);
check("D8. reserva acima do stock nacional disponível é recusada",
  reservaDupla.codigo === "22023" && /Stock insuficiente/.test(reservaDupla.erro ?? ""), reservaDupla.erro);

// Fluxo até Entregue e baixa de stock.
await mudar(GEST_U, pedido.ok.order_id, "confirmed");
await mudar(GEST_U, pedido.ok.order_id, "preparing");
await mudar(GEST_U, pedido.ok.order_id, "ready_pickup");
const entregue = await mudar(GEST_U, pedido.ok.order_id, "delivered");
check("D9. gestor marca Entregue (levantada)", entregue.ok?.changed === true, entregue.erro);
const aposEntrega = await stockLoja(novaId);
check("D9. stock sai da loja certa (quantidade 3 → 1, reserva 2 → 0)",
  aposEntrega.quantity === 1 && aposEntrega.reserved === 0, JSON.stringify(aposEntrega));
const movOut = await movsRef(pedido.ok.order_id, "out");
check("D9. movimento de saída registado na loja",
  movOut.length === 1 && movOut[0].loja_id === novaId && num(movOut[0].quantity) === 2,
  JSON.stringify(movOut));
await mudar(GEST_U, pedido.ok.order_id, "completed");

const cancela = await criarPickup(CLI_U, novaId, 1);
check("D10. novo pedido reserva a última unidade", cancela.ok?.order_id, cancela.erro);
check("D10. reserva visível (1/1)", (await stockLoja(novaId)).reserved === 1, JSON.stringify(await stockLoja(novaId)));
const c = await mudar(CLI_U, cancela.ok.order_id, "cancelled");
check("D10. cliente cancela antes da entrega", c.ok?.changed === true, c.erro);
const aposCancelar = await stockLoja(novaId);
check("D10. reserva libertada (reserved 0, quantity 1)",
  aposCancelar.reserved === 0 && aposCancelar.quantity === 1, JSON.stringify(aposCancelar));
const movRelease = await movsRef(cancela.ok.order_id, "release");
check("D10. movimento de libertação registado",
  movRelease.length === 1 && movRelease[0].loja_id === novaId, JSON.stringify(movRelease));

/* ============================================= D11. STOCK NACIONAL */
console.log("\n--- D11. loja validada acede a todo o stock (outra província) ---");

// PROD_NAC só existe na Loja Luanda (5 un.). Uíge não tem inventário local.
const nacUig = await rpc(CLI_U, `SELECT public.lojas_para_levantamento(
  '${UIG}', '${j([{ product_id: PROD_NAC, quantity: 2 }])}'::jsonb) AS r`);
check("D11. Uíge vê a loja validada mesmo sem inventário local do produto",
  nacUig.ok?.disponivel === true && nacUig.ok?.lojas?.some((l) => l.id === LOJA_UIG),
  JSON.stringify(nacUig.ok ?? nacUig.erro));

const antesLdaNac = await stockLoja(LOJA_LDA, PROD_NAC);
const pedNac = await rpc(CLI_U, `SELECT public.place_order(
  p_items => '${j([{ product_id: PROD_NAC, quantity: 2 }])}'::jsonb,
  p_delivery_method => 'pickup',
  p_client_ref => '${crypto.randomUUID()}',
  p_pickup_store_id => '${LOJA_UIG}') AS r`);
check("D11. levantamento em Uíge reserva no stock da Loja Luanda",
  !!pedNac.ok?.order_id && pedNac.ok?.pickup_store_id === LOJA_UIG, pedNac.erro);
const movNac = await movsRef(pedNac.ok?.order_id ?? "", "reservation");
check("D11. movimento de reserva fica na loja que detém o stock (LDA-01)",
  movNac.length === 1 && movNac[0].loja_id === LOJA_LDA && num(movNac[0].quantity) === 2,
  JSON.stringify(movNac));
const depLdaNac = await stockLoja(LOJA_LDA, PROD_NAC);
check("D11. reserva de 2 un. na Loja Luanda",
  depLdaNac.reserved - antesLdaNac.reserved === 2 && depLdaNac.quantity === antesLdaNac.quantity,
  JSON.stringify({ antes: antesLdaNac, depois: depLdaNac }));

await mudar(GEST_U, pedNac.ok.order_id, "confirmed");
await mudar(GEST_U, pedNac.ok.order_id, "preparing");
await mudar(GEST_U, pedNac.ok.order_id, "ready_pickup");
const entNac = await mudar(GEST_U, pedNac.ok.order_id, "delivered");
check("D11. gestor de Uíge marca Entregue", entNac.ok?.changed === true, entNac.erro);
const posLdaNac = await stockLoja(LOJA_LDA, PROD_NAC);
check("D11. baixa de stock é feita na Loja Luanda (5 → 3, reserva 2 → 0)",
  posLdaNac.quantity === 3 && posLdaNac.reserved === 0, JSON.stringify(posLdaNac));
const outNac = await movsRef(pedNac.ok.order_id, "out");
check("D11. movimento de saída registado na Loja Luanda",
  outNac.length === 1 && outNac[0].loja_id === LOJA_LDA && num(outNac[0].quantity) === 2,
  JSON.stringify(outNac));

// Entrega noutra província (Benguela) sem stock local: também usa o nacional.
const entBgl = await rpc(CLI_B, `SELECT public.place_order(
  p_items => '${j([{ product_id: PROD_NAC, quantity: 1 }])}'::jsonb,
  p_delivery_method => 'delivery',
  p_client_ref => '${crypto.randomUUID()}',
  p_delivery_provincia_id => '${BGL}',
  p_delivery_municipio => 'Lobito',
  p_delivery_bairro => 'Central',
  p_delivery_rua => 'Rua 1',
  p_delivery_ponto_referencia => 'Farol') AS r`);
check("D11. entrega em Benguela sem stock local é aceite (stock nacional)",
  !!entBgl.ok?.order_id, entBgl.erro);
const movEntBgl = await movsRef(entBgl.ok?.order_id ?? "", "reservation");
check("D11. reserva da entrega fica na Loja Luanda",
  movEntBgl.length === 1 && movEntBgl[0].loja_id === LOJA_LDA && num(movEntBgl[0].quantity) === 1,
  JSON.stringify(movEntBgl));
const cancBgl = await mudar(CLI_B, entBgl.ok.order_id, "cancelled");
const posLdaNac2 = await stockLoja(LOJA_LDA, PROD_NAC);
check("D11. cancelar liberta a reserva na Loja Luanda (3 un. intactas)",
  cancBgl.ok?.changed === true && posLdaNac2.quantity === 3 && posLdaNac2.reserved === 0,
  JSON.stringify({ erro: cancBgl.erro, stock: posLdaNac2 }));

/* ============================================= E. CAIXA POR LOJA */
console.log("\n--- E. caixa e saldo por loja ---");

const caixaCliente = await rpc(CLI_B, `SELECT public.registar_movimento_caixa('${LOJA_BGL}', 'entrada', 1000, 'X') AS r`);
check("E1. cliente não opera caixa", caixaCliente.codigo === "42501", caixaCliente.erro);
const caixaOutroGestor = await rpc(GEST_U, `SELECT public.registar_movimento_caixa('${LOJA_BGL}', 'entrada', 1000, 'X') AS r`);
check("E1. gestor de outra província não opera caixa", caixaOutroGestor.codigo === "42501", caixaOutroGestor.erro);
const caixaTipo = await rpc(GEST_B, `SELECT public.registar_movimento_caixa('${LOJA_BGL}', 'roubo', 1000, 'X') AS r`);
check("E1. tipo inválido recusado", caixaTipo.codigo === "22023", caixaTipo.erro);
const caixaValor = await rpc(GEST_B, `SELECT public.registar_movimento_caixa('${LOJA_BGL}', 'entrada', 0, 'X') AS r`);
check("E1. valor zero recusado", caixaValor.codigo === "22023", caixaValor.erro);

await rpc(GEST_B, `SELECT public.registar_movimento_caixa('${LOJA_BGL}', 'abertura', 5000, 'Fundo de caixa') AS r`);
await rpc(GEST_B, `SELECT public.registar_movimento_caixa('${LOJA_BGL}', 'entrada', 2000, 'Venda a dinheiro') AS r`);
await rpc(GEST_B, `SELECT public.registar_movimento_caixa('${LOJA_BGL}', 'saida', 500, 'Compra de material') AS r`);
const resumo = await rpc(GEST_B, `SELECT public.resumo_caixa_loja('${LOJA_BGL}') AS r`);
check("E2. resumo: saldo inicial, entradas, saídas e esperado",
  num(resumo.ok?.saldo_inicial) === 5000 && num(resumo.ok?.entradas) === 2000 &&
  num(resumo.ok?.saidas) === 500 && num(resumo.ok?.saldo_esperado) === 6500,
  JSON.stringify(resumo.ok ?? resumo.erro));
check("E2. três movimentos listados", (resumo.ok?.movimentos ?? []).length === 3);

const fecho = await rpc(GEST_B, `SELECT public.fechar_caixa_loja('${LOJA_BGL}', 6400, 'Faltou 100 Kz') AS r`);
check("E3. fecho de caixa registado com diferença",
  !!fecho.ok?.id && num(fecho.ok?.saldo_esperado) === 6500 && num(fecho.ok?.saldo_contado) === 6400 &&
  num(fecho.ok?.diferenca) === -100, JSON.stringify(fecho.ok ?? fecho.erro));
const resumo2 = await rpc(GEST_B, `SELECT public.resumo_caixa_loja('${LOJA_BGL}') AS r`);
check("E3. após fecho, o caixa reabre com o valor contado",
  num(resumo2.ok?.saldo_inicial) === 6400 && num(resumo2.ok?.entradas) === 0 &&
  num(resumo2.ok?.saidas) === 0 && num(resumo2.ok?.saldo_esperado) === 6400 &&
  (resumo2.ok?.fechos ?? []).length === 1, JSON.stringify(resumo2.ok ?? resumo2.erro));
check("E3. auditoria do fecho", num((await um(`SELECT count(*)::int n FROM public.audit_logs WHERE action='loja.caixa.fecho'`)).n) === 1);
const resumoOutro = await rpc(GEST_U, `SELECT public.resumo_caixa_loja('${LOJA_BGL}') AS r`);
check("E4. gestor de outra província não vê o caixa", resumoOutro.codigo === "42501", resumoOutro.erro);

/* ============================================ F. GESTÃO DE LOJAS */
console.log("\n--- F. gestão de lojas: lista, detalhe e isolamento ---");

const detBgl = await rpc(GEST_B, `SELECT public.loja_detalhe('${LOJA_BGL}') AS r`);
check("F1. detalhe da loja devolve loja, stock, stock nacional, movimentos, caixa, saldo e histórico",
  detBgl.ok?.loja?.codigo === "BGL-01" && detBgl.ok?.loja?.estado_validacao === "em_analise" &&
  Array.isArray(detBgl.ok?.stock) && detBgl.ok?.stock.length === 1 &&
  Array.isArray(detBgl.ok?.stock_nacional) && detBgl.ok?.stock_nacional.length >= 2 &&
  detBgl.ok?.stock_nacional?.some((p) => p.product_id === PROD_NAC && num(p.disponivel) >= 1) &&
  Array.isArray(detBgl.ok?.movimentos) && Array.isArray(detBgl.ok?.caixa?.movimentos) &&
  typeof detBgl.ok?.saldo?.receitas !== "undefined" && Array.isArray(detBgl.ok?.historico),
  JSON.stringify({ loja: detBgl.ok?.loja?.codigo, estado: detBgl.ok?.loja?.estado_validacao, stock: detBgl.ok?.stock?.length, nac: detBgl.ok?.stock_nacional?.length }));
const detCliente = await rpc(CLI_B, `SELECT public.loja_detalhe('${LOJA_BGL}') AS r`);
check("F1. cliente não consulta o detalhe da loja", detCliente.codigo === "42501", detCliente.erro);
const detOutro = await rpc(GEST_U, `SELECT public.loja_detalhe('${LOJA_BGL}') AS r`);
check("F1. gestor de outra província não consulta a loja", detOutro.codigo === "42501", detOutro.erro);
const detOwner = await rpc(OWNER, `SELECT public.loja_detalhe('${LOJA_BGL}') AS r`);
check("F1. Gestor Máximo consulta qualquer loja", detOwner.ok?.loja?.codigo === "BGL-01", detOwner.erro);

const listaGestB = await rpc(GEST_B, `SELECT public.lojas_gestao() AS r`);
check("F2. gestor de Benguela só vê lojas de Benguela",
  (listaGestB.ok ?? []).length >= 1 && (listaGestB.ok ?? []).every((l) => l.provincia_id === BGL),
  JSON.stringify((listaGestB.ok ?? []).map((l) => l.codigo)));
const listaGestOwner = await rpc(OWNER, `SELECT public.lojas_gestao() AS r`);
check("F2. Gestor Máximo vê as lojas de todas as províncias",
  (listaGestOwner.ok ?? []).length >= 21, String((listaGestOwner.ok ?? []).length));
const listaGestUig = await rpc(GEST_U, `SELECT public.lojas_gestao('${LDA}') AS r`);
check("F2. gestor provincial não consegue pedir outra província",
  (listaGestUig.ok ?? []).every((l) => l.provincia_id === UIG),
  JSON.stringify((listaGestUig.ok ?? []).map((l) => l.provincia_id)));
const listaGestCliente = await rpc(CLI_B, `SELECT public.lojas_gestao() AS r`);
check("F2. cliente não lista lojas para gestão", listaGestCliente.codigo === "42501", listaGestCliente.erro);

const lojaOutraProv = await rpc(GEST_U, `SELECT public.guardar_loja(
  p_codigo => 'BGL-99', p_nome => 'Pirata', p_provincia_id => '${BGL}') AS r`);
check("F3. gestor não cria loja noutra província", lojaOutraProv.codigo === "42501", lojaOutraProv.erro);
const codigoDuplicado = await rpc(GEST_U, `SELECT public.guardar_loja(
  p_codigo => 'uig-01', p_nome => 'Duplicada', p_provincia_id => '${UIG}') AS r`);
check("F3. código duplicado recusado", codigoDuplicado.codigo === "23505", codigoDuplicado.erro);
const codigoMau = await rpc(GEST_U, `SELECT public.guardar_loja(
  p_codigo => '!!', p_nome => 'Má', p_provincia_id => '${UIG}') AS r`);
check("F3. código inválido recusado", codigoMau.codigo === "22023", codigoMau.erro);
const clienteLoja = await rpc(CLI_U, `SELECT public.guardar_loja(
  p_codigo => 'UIG-77', p_nome => 'Cliente', p_provincia_id => '${UIG}') AS r`);
check("F3. cliente não cria lojas", clienteLoja.codigo === "42501", clienteLoja.erro);

const editarLoja = await rpc(GEST_U, `SELECT public.guardar_loja(
  p_codigo => 'UIG-02', p_nome => 'Loja Uíge Centro (renovada)', p_provincia_id => '${UIG}',
  p_id => '${novaId}', p_municipio => 'Uíge', p_responsavel_nome => 'Ana Silva',
  p_responsavel_contacto => '923333444', p_is_active => true) AS r`);
check("F4. editar loja mantém o estado de validação",
  editarLoja.ok?.nome === "Loja Uíge Centro (renovada)" && editarLoja.ok?.estado_validacao === "validada", editarLoja.erro);

console.log(failures === 0 ? "\nTUDO PASSOU" : `\n${failures} FALHAS`);
await db.close();
process.exit(failures === 0 ? 0 : 1);
