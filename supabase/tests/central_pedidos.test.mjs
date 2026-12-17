/**
 * CENTRAL DE PEDIDOS — contagens reais, isolamento provincial e ciclo completo.
 *
 * O que este teste prova (base PostgreSQL real, PGlite):
 *   1. os totais vêm da base e não do tamanho da lista (61 encomendas > limite 60);
 *   2. cada gestor conta e vê apenas a sua província; o dono conta tudo;
 *   3. as mensagens por responder são contadas pela última mensagem, não pela lista;
 *   4. `sequencias_rastreio` tem política e o diagnóstico deixa de a assinalar;
 *   5. o ciclo inteiro funciona: criar → listar → abrir → mudar estado → histórico;
 *   6. responder a um pedido de grosso e decidir uma candidatura mexem nos totais;
 *   7. quem não é gestão não pode chamar o resumo.
 *
 * Uso: node central_pedidos.test.mjs ..
 */
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import path from "node:path";

const root = process.argv[2] ?? "..";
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

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
for (const rel of [
  "tests/00_stub_supabase.sql",
  ...fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort().map((f) => "migrations/" + f),
]) {
  await db.exec(fs.readFileSync(path.join(root, rel), "utf8").replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, ""));
}

const LDA = (await um(`SELECT id FROM public.provincias WHERE codigo='LDA'`)).id;
const UIG = (await um(`SELECT id FROM public.provincias WHERE codigo='UIG'`)).id;

const DONO   = "88880000-0000-0000-0000-000000000001";
const GEST_L = "88880000-0000-0000-0000-000000000002";
const GEST_U = "88880000-0000-0000-0000-000000000003";
const CLI_L  = "88880000-0000-0000-0000-000000000004";
const CLI_U  = "88880000-0000-0000-0000-000000000005";
const REV_L  = "88880000-0000-0000-0000-000000000006";
const PROD   = "88880000-0000-0000-0000-000000000101";

await exec(`
  INSERT INTO auth.users (id) VALUES
    ('${DONO}'),('${GEST_L}'),('${GEST_U}'),('${CLI_L}'),('${CLI_U}'),('${REV_L}')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id)
  VALUES
    ('${DONO}','manager','Gestor Máximo','+244930800698','${LDA}'),
    ('${GEST_L}','manager','Gestor Luanda','+244930800111','${LDA}'),
    ('${GEST_U}','manager','Gestor Uíge','+244930800112','${UIG}'),
    ('${CLI_L}','customer','Cliente Luanda','+244920000001','${LDA}'),
    ('${CLI_U}','customer','Cliente Uíge','+244920000002','${UIG}'),
    ('${REV_L}','reseller','Revendedora Luanda','+244930000003','${LDA}')
  ON CONFLICT (id) DO UPDATE SET
    role=EXCLUDED.role, full_name=EXCLUDED.full_name, phone=EXCLUDED.phone,
    provincia_id=EXCLUDED.provincia_id, is_active=true;

  INSERT INTO public.products (id, sku, name, official_price, is_active)
  VALUES ('${PROD}','CENTRAL-001','Perfume Central',10000,true)
  ON CONFLICT (id) DO UPDATE SET is_active=true;

  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id)
  VALUES ('${PROD}',5000,0,'${LDA}'),('${PROD}',5000,0,'${UIG}');

  INSERT INTO public.revendedores (user_id, tipo, nome, telefone, provincia_id, minimo_unidades, status)
  VALUES ('${REV_L}','pessoa','Revendedora Luanda','+244930000003','${LDA}',10,'activo')
  ON CONFLICT (user_id) DO UPDATE SET status='activo';

  INSERT INTO public.precos_revenda (product_id, preco)
  VALUES ('${PROD}', 6500)
  ON CONFLICT (product_id) DO UPDATE SET preco = 6500;

  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA public TO authenticated;
  GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated;
`);

/* --------------------------------------------------- 1. ENCOMENDAS REAIS */
// 2 encomendas em Luanda (cliente) e 1 no Uíge — criadas pela RPC, como no site.
const criar = (cliente, provincia, modo = "pickup") =>
  rpc(cliente, `SELECT public.place_order(
    '${j([{ product_id: PROD, quantity: 1 }])}'::jsonb, '${modo}', NULL, NULL, NULL,
    '${crypto.randomUUID()}', '${provincia}', 'Sede', 'Centro', 'Rua 1', 'Igreja',
    'cliente') AS r`);

const e1 = await criar(CLI_L, LDA);
const e2 = await criar(CLI_L, LDA);
const e3 = await criar(CLI_U, UIG);
check("1. três encomendas criadas", !!e1.ok?.order_id && !!e2.ok?.order_id && !!e3.ok?.order_id,
  [e1.erro, e2.erro, e3.erro].filter(Boolean).join(" | "));

// Um pedido de grosso (revendedor) em Luanda.
const grosso = await rpc(REV_L, `SELECT public.registar_pedido_revendedor(
  '${j([{ product_id: PROD, quantidade: 10 }])}'::jsonb, 'Quero revender em Luanda') AS r`);
check("1. pedido de grosso criado", !!grosso.ok?.id, grosso.erro);

// Candidaturas: uma em Luanda, uma no Uíge, e uma de colaborador.
await exec(`
  INSERT INTO public.revendedor_candidaturas (id, tipo, nome, telefone, provincia_id, status, mensagem)
  VALUES
    ('88880000-0000-0000-0000-000000000201','pessoa','Candidata Luanda','+244940000001','${LDA}','novo','Quero revender'),
    ('88880000-0000-0000-0000-000000000202','empresa','Candidato Uíge','+244940000002','${UIG}','novo','Quero revender');

  INSERT INTO public.reseller_applications (id, full_name, phone, message, source, status, provincia_id)
  VALUES ('88880000-0000-0000-0000-000000000301','Candidato Colaborador','+244950000001','Quero trabalhar','site','novo','${LDA}');
`);

/* ------------------------------------------------------- 2. RESUMO REAL */
console.log("\n--- 2. contagens da base, por âmbito ---");

const rL = await rpc(GEST_L, `SELECT public.central_resumo() AS r`);
const rU = await rpc(GEST_U, `SELECT public.central_resumo() AS r`);
const rD = await rpc(DONO,   `SELECT public.central_resumo() AS r`);

check("2. gestor de Luanda obtém resumo", !!rL.ok?.produtos, rL.erro);
check("2. Luanda: 2 encomendas do site + 1 de grosso",
  Number(rL.ok?.produtos?.site) === 2 && Number(rL.ok?.produtos?.grosso) === 1,
  JSON.stringify(rL.ok?.produtos));
check("2. Luanda: total de produtos = 3", Number(rL.ok?.produtos?.total) === 3, String(rL.ok?.produtos?.total));
check("2. Luanda: 1 adesão de revendedor", Number(rL.ok?.revendedores?.total) === 1, String(rL.ok?.revendedores?.total));
check("2. Luanda: 1 candidatura de colaborador", Number(rL.ok?.colaboradores?.total) === 1);

check("2. Uíge: 1 encomenda, 0 de grosso",
  Number(rU.ok?.produtos?.site) === 1 && Number(rU.ok?.produtos?.grosso) === 0,
  JSON.stringify(rU.ok?.produtos));
check("2. Uíge: 1 adesão (a dele), não as duas", Number(rU.ok?.revendedores?.total) === 1);
check("2. Uíge: âmbito identificado", rU.ok?.ambito?.rotulo?.includes("Uíge"), JSON.stringify(rU.ok?.ambito));

check("2. dono: 3 encomendas + 1 de grosso", Number(rD.ok?.produtos?.total) === 4,
  JSON.stringify(rD.ok?.produtos));
check("2. dono: 2 adesões", Number(rD.ok?.revendedores?.total) === 2);
check("2. dono: âmbito nacional", rD.ok?.ambito?.nacional === true, JSON.stringify(rD.ok?.ambito));

// O RLS decide o mesmo que o resumo: os números não podem divergir das linhas.
const linhasL = await asUser(GEST_L, async () =>
  Number((await q("SELECT count(*)::int n FROM public.orders"))[0].n));
check("2. as linhas visíveis batem com o resumo", linhasL === Number(rL.ok?.produtos?.site),
  `${linhasL} vs ${rL.ok?.produtos?.site}`);

const linhasU = await asUser(GEST_U, async () =>
  Number((await q("SELECT count(*)::int n FROM public.orders"))[0].n));
check("2. Uíge só vê a sua encomenda", linhasU === 1, String(linhasU));

/* ------------------------------- 3. CONTADOR NÃO É O TAMANHO DA LISTA */
console.log("\n--- 3. 61 encomendas: o total não pode parar no limite da lista ---");

await exec(`
  INSERT INTO public.orders (reference, customer_id, status, total_amount, delivery_method, provincia_id)
  SELECT 'TST-' || g, '${CLI_L}', 'pending', 1000, 'pickup', '${LDA}'
    FROM generate_series(1, 61) g;
`);

const rL2 = await rpc(GEST_L, `SELECT public.central_resumo() AS r`);
check("3. total conta as 63 encomendas do site", Number(rL2.ok?.produtos?.site) === 63,
  String(rL2.ok?.produtos?.site));
check("3. total geral = 64 (com o grosso)", Number(rL2.ok?.produtos?.total) === 64,
  String(rL2.ok?.produtos?.total));
check("3. pendentes também vêm da base", Number(rL2.ok?.produtos?.pendentes) === 64,
  String(rL2.ok?.produtos?.pendentes));

/* --------------------------------------------- 4. MENSAGENS POR RESPONDER */
console.log("\n--- 4. conversa à espera de resposta ---");

const CONV = "88880000-0000-0000-0000-000000000401";
await exec(`
  INSERT INTO public.conversations (id, type, title, created_by)
  VALUES ('${CONV}','direct','Cliente Luanda','${CLI_L}')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.conversation_members (conversation_id, user_id)
  VALUES ('${CONV}','${CLI_L}'),('${CONV}','${GEST_L}')
  ON CONFLICT DO NOTHING;

  INSERT INTO public.messages (conversation_id, sender_id, content)
  VALUES ('${CONV}','${CLI_L}','Boa tarde, a minha encomenda já saiu?');
`);

const rMsg = await rpc(GEST_L, `SELECT public.central_resumo() AS r`);
check("4. conta a conversa por responder", Number(rMsg.ok?.mensagens?.pendentes) === 1,
  String(rMsg.ok?.mensagens?.pendentes));

// Responder tira a conversa da fila.
await exec(`
  INSERT INTO public.messages (conversation_id, sender_id, content)
  VALUES ('${CONV}','${GEST_L}','Boa tarde, segue ainda hoje.');
`);
const rMsg2 = await rpc(GEST_L, `SELECT public.central_resumo() AS r`);
check("4. respondida deixa de contar", Number(rMsg2.ok?.mensagens?.pendentes) === 0,
  String(rMsg2.ok?.mensagens?.pendentes));

/* ------------------------------------------- 5. RASTREIO SEM POLÍTICA? NÃO */
console.log("\n--- 5. sequencias_rastreio e diagnóstico ---");

const pol = await um(`
  SELECT count(*)::int n FROM pg_policies
   WHERE schemaname='public' AND tablename='sequencias_rastreio'`);
check("5. sequencias_rastreio tem política", Number(pol.n) >= 1, String(pol.n));

const linhasSeq = await asUser(GEST_L, async () =>
  Number((await q("SELECT count(*)::int n FROM public.sequencias_rastreio"))[0].n));
check("5. gestor provincial não lê o contador interno", linhasSeq === 0, String(linhasSeq));

const linhasSeqDono = await asUser(DONO, async () =>
  Number((await q("SELECT count(*)::int n FROM public.sequencias_rastreio"))[0].n));
check("5. o dono lê o contador", linhasSeqDono >= 1, String(linhasSeqDono));

const diag = await rpc(GEST_L, `SELECT public.diagnostico_rls() AS r`);
check("5. diagnóstico responde à gestão", !!diag.ok?.tabelas_com_rls, diag.erro);
check("5. nenhuma tabela escondida", Number(diag.ok?.ocultas) === 0, JSON.stringify(diag.ok?.sem_politica));

const diagCliente = await rpc(CLI_L, `SELECT public.diagnostico_rls() AS r`);
check("5. cliente não vê o diagnóstico", /Apenas a gestão/.test(diagCliente.erro ?? ""), diagCliente.erro);

/* -------------------------------------------------- 6. CICLO DE UM PEDIDO */
console.log("\n--- 6. ciclo: criar → listar → abrir → mudar estado → histórico ---");

const id = e1.ok.order_id;
const antesHist = Number((await um(
  `SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${id}'`)).n);
check("6. encomenda nasce com histórico", antesHist >= 1, String(antesHist));

// O gestor de Luanda vê-a na lista que a central usa.
const vista = await asUser(GEST_L, async () =>
  (await q(`SELECT id, status, tracking_code FROM public.orders WHERE id = '${id}'`))[0]);
check("6. gestor de Luanda abre a encomenda", vista?.id === id, JSON.stringify(vista));
check("6. tem código de rastreio", /^INK-\d{4}-\d{6}$/.test(vista?.tracking_code ?? ""), vista?.tracking_code);

// E o gestor do Uíge não a vê.
const alheia = await asUser(GEST_U, async () =>
  Number((await q(`SELECT count(*)::int n FROM public.orders WHERE id = '${id}'`))[0].n));
check("6. gestor do Uíge não a vê", alheia === 0, String(alheia));

// Mudar o estado grava histórico e baixa o pendente.
const mudou = await rpc(GEST_L, `SELECT public.update_order_status(
  '${id}', 'confirmed'::public.order_status, NULL, NULL, NULL, 'Confirmada ao telefone') AS r`);
check("6. estado alterado", mudou.ok?.changed === true, mudou.erro);
const depoisHist = Number((await um(
  `SELECT count(*)::int n FROM public.order_status_history WHERE order_id='${id}'`)).n);
check("6. histórico cresceu", depoisHist > antesHist, `${antesHist} -> ${depoisHist}`);
const rL3 = await rpc(GEST_L, `SELECT public.central_resumo() AS r`);
check("6. pendentes baixaram uma unidade", Number(rL3.ok?.produtos?.pendentes) === 63,
  String(rL3.ok?.produtos?.pendentes));
/* --------------------------------- 7. GROSSO E CANDIDATURAS NO MESMO SÍTIO */
console.log("\n--- 7. responder ao grosso e decidir a candidatura ---");

const resp = await rpc(GEST_L, `SELECT public.responder_pedido_revendedor(
  '${grosso.ok.id}', 'cotado', 'Cotação enviada: 10 × 6.500 Kz') AS r`);
check("7. pedido de grosso respondido", !resp.erro, resp.erro);
const g = await um(`SELECT status, resposta FROM public.revendedor_pedidos WHERE id='${grosso.ok.id}'`);
check("7. estado guardado", g.status === "cotado", g.status);
check("7. resposta guardada", String(g.resposta ?? "").includes("Cotação"), String(g.resposta));

const rL4 = await rpc(GEST_L, `SELECT public.central_resumo() AS r`);
check("7. grosso cotado deixa de estar pendente", Number(rL4.ok?.produtos?.pendentes) === 62,
  String(rL4.ok?.produtos?.pendentes));

const dec = await rpc(GEST_L, `SELECT public.decidir_candidatura_revendedor(
  '88880000-0000-0000-0000-000000000201', 'aprovado', 'Bem-vinda à rede') AS r`);
check("7. candidatura decidida", !dec.erro, dec.erro);
const rL5 = await rpc(GEST_L, `SELECT public.central_resumo() AS r`);
check("7. adesão pendente passou a zero", Number(rL5.ok?.revendedores?.pendentes) === 0,
  String(rL5.ok?.revendedores?.pendentes));

/* ------------------------------------------------ 8. QUEM PODE PEDIR O QUE */
console.log("\n--- 8. permissões do resumo ---");

const rc = await rpc(CLI_L, `SELECT public.central_resumo() AS r`);
check("8. cliente não obtém o resumo", /Apenas a gestão/.test(rc.erro ?? ""), rc.erro);

const rr = await rpc(REV_L, `SELECT public.central_resumo() AS r`);
check("8. revendedor não obtém o resumo", /Apenas a gestão/.test(rr.erro ?? ""), rr.erro);

/* --------------------------------------------------------------- resultado */
console.log(`\n${failures === 0 ? "OK" : "FALHAS"}: ${failures}`);
if (failures > 0) process.exitCode = 1;
