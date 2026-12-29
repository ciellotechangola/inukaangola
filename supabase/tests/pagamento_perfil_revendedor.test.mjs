/**
 * PAGAMENTO, LEVANTAMENTO E ENTREGA NO PERFIL REVENDEDOR (cliente + revendedor).
 *
 * A interface reutiliza exactamente os mesmos dados e regras já existentes:
 *  1. `dados_pagamento_inuka()` devolve as coordenadas bancárias, Express,
 *     titular, instruções e métodos activos — iguais para cliente e revendedor;
 *  2. nenhuma coordenada nem método novo é criado (uma única linha por chave);
 *  3. `listar_metodos_pagamento` só mostra métodos activos ao cliente/revendedor;
 *  4. as 21 províncias de Angola estão activas, não só Luanda e Uíge;
 *  5. `lojas_para_levantamento` aceita qualquer província (sem itens no perfil);
 *  6. a entrega não aplica taxa automaticamente e o pagamento não é confirmado
 *     sem validação da gestão;
 *  7. o fluxo de confirmação/validação pelo gestor é preservado.
 *
 *   node pagamento_perfil_revendedor.test.mjs ..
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
const CAB = (await um(`SELECT id FROM public.provincias WHERE codigo='CAB'`)).id;
const CUN = (await um(`SELECT id FROM public.provincias WHERE codigo='CNN'`)).id;

const CLI = "99990000-0000-0000-0000-000000000001";
const REV = "99990000-0000-0000-0000-000000000002";
const DONO = "99990000-0000-0000-0000-000000000003";
const PROD = "99990000-0000-0000-0000-000000000101";

await exec(`
  INSERT INTO auth.users (id) VALUES ('${CLI}'),('${REV}'),('${DONO}') ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin, referencia)
  VALUES
    ('${CLI}','customer','Cliente INUKA','+244920000001','${LDA}',false,'CLI-9001'),
    ('${REV}','reseller','Revendedor INUKA','+244920000002','${CAB}',false,'REV-9002'),
    ('${DONO}','manager','Gestor Máximo','+244930800698','${LDA}',true,'GEST-0001')
  ON CONFLICT (id) DO UPDATE SET
    role=EXCLUDED.role, full_name=EXCLUDED.full_name, phone=EXCLUDED.phone,
    provincia_id=EXCLUDED.provincia_id, is_national_admin=EXCLUDED.is_national_admin,
    referencia=EXCLUDED.referencia, is_active=true;
  INSERT INTO public.revendedores (user_id, tipo, nome, telefone, provincia_id, minimo_unidades, status)
  VALUES ('${REV}','pessoa','Revendedor INUKA','+244920000002','${CAB}',5,'activo')
  ON CONFLICT (user_id) DO UPDATE SET status='activo', minimo_unidades=5, provincia_id=EXCLUDED.provincia_id;
  INSERT INTO public.products (id, sku, name, official_price, is_active, provincia_id)
    VALUES ('${PROD}','PERF-901','Perfume Perfil Revendedor',10000,true,NULL)
  ON CONFLICT (id) DO UPDATE SET is_active=true;
  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id)
    VALUES ('${PROD}',50,0,'${LDA}'),('${PROD}',50,0,'${CAB}');
  GRANT SELECT, INSERT, UPDATE ON public.orders TO authenticated;
  GRANT SELECT, INSERT ON public.order_payment_proofs, public.order_status_history TO authenticated;
`);

/* ============================================ 1. MESMAS COORDENADAS */
console.log("\n--- 1. mesmas coordenadas bancárias para cliente e revendedor ---");
const dadosCli = await rpc(CLI, `SELECT public.dados_pagamento_inuka() AS r`);
const dadosRev = await rpc(REV, `SELECT public.dados_pagamento_inuka() AS r`);
check("1. cliente lê dados de pagamento", !!dadosCli.ok, dadosCli.erro);
check("1. revendedor lê dados de pagamento", !!dadosRev.ok, dadosRev.erro);
check("1. Express, IBAN e titular iguais nas duas contas",
  dadosCli.ok?.express === dadosRev.ok?.express &&
  dadosCli.ok?.iban === dadosRev.ok?.iban &&
  dadosCli.ok?.titular === dadosRev.ok?.titular,
  JSON.stringify([dadosCli.ok?.express, dadosRev.ok?.iban]));
const metodosCli = dadosCli.ok?.metodos ?? [];
const metodosRev = dadosRev.ok?.metodos ?? [];
check("1. mesmos métodos de pagamento activos para ambos",
  metodosCli.length > 0 && JSON.stringify(metodosCli) === JSON.stringify(metodosRev),
  `cliente=${metodosCli.length} revendedor=${metodosRev.length}`);
check("1. há método bancário (IBAN) e método Express",
  metodosRev.some((m) => m.tipo === "banco" && !!m.iban) &&
  metodosRev.some((m) => m.tipo === "express" && !!m.credencial),
  JSON.stringify(metodosRev.map((m) => [m.nome, m.tipo])));
check("1. referência da conta disponível no perfil",
  (await um(`SELECT referencia FROM public.profiles WHERE id='${REV}'`)).referencia === "REV-9002");

/* ============================================ 2. SEM DADOS DUPLICADOS */
console.log("\n--- 2. nenhuma coordenação duplicada nem fictícia ---");
const chaves = await q(`SELECT key, count(*)::int n FROM public.platform_settings
                         WHERE key IN ('pagamento_express','pagamento_iban','pagamento_titular')
                         GROUP BY key`);
check("2. uma única linha por chave bancária", chaves.length === 3 && chaves.every((c) => c.n === 1));
const metodosActivos = await q(`SELECT id, nome, tipo, iban, credencial FROM public.metodos_pagamento WHERE is_active`);
check("2. métodos activos com coordenadas reais (sem IBAN vazio no banco)",
  metodosActivos.length === metodosCli.length &&
  metodosActivos.every((m) => m.tipo === "express" ? !!m.credencial : !!m.iban));
const listaRev = await rpc(REV, `SELECT public.listar_metodos_pagamento(false) AS r`);
check("2. revendedor vê exactamente os métodos activos",
  (listaRev.ok ?? []).length === metodosActivos.length, String(listaRev.erro ?? listaRev.ok?.length));
const listaInactivos = await rpc(REV, `SELECT public.listar_metodos_pagamento(true) AS r`);
check("2. revendedor não vê métodos inactivos nem os gere", !!listaInactivos.erro, listaInactivos.erro ?? "");

/* ============================================ 3. TODAS AS PROVÍNCIAS */
console.log("\n--- 3. todas as 21 províncias de Angola ---");
const provs = await q(`SELECT id, nome, codigo FROM public.provincias WHERE is_active ORDER BY nome`);
check("3. 21 províncias activas", provs.length === 21, String(provs.length));
const codigos = provs.map((p) => p.codigo);
check("3. não limitado a Luanda/Uíge: Cabinda, Cunene, Benguela, Huambo, Namibe…",
  ["LDA", "UIG", "CAB", "CNN", "BGL", "HUA", "NAM", "MOX", "ZAI"].every((c) => codigos.includes(c)),
  codigos.join(","));

for (const [nome, pid] of [["Luanda", LDA], ["Cabinda", CAB], ["Cunene", CUN], ["Uíge", UIG]]) {
  const lojas = await rpc(REV, `SELECT public.lojas_para_levantamento('${pid}'::uuid, '[]'::jsonb) AS r`);
  check(`3. levantamento consultável em ${nome} (sem exigir carrinho)`, !!lojas.ok, lojas.erro);
}

/* ================================== 4. NÃO APLICA TAXA / NÃO CONFIRMA PAGAMENTO */
console.log("\n--- 4. entrega sem taxa automática e pagamento não confirmado ---");
const pedido = await rpc(REV, `SELECT public.place_order(
  '${j([{ product_id: PROD, quantity: 5 }])}'::jsonb, 'delivery', NULL, NULL, NULL,
  '${crypto.randomUUID()}', '${CAB}', 'Cabinda', 'Centro', 'Rua 1', 'Perto do porto',
  'revendedor') AS r`);
check("4. encomenda de revendedor criada", !!pedido.ok?.order_id, pedido.erro);
const ordem = await um(`SELECT * FROM public.orders WHERE id='${pedido.ok?.order_id}'`);
check("4. encomenda associada à conta do revendedor",
  ordem.customer_id === REV && ordem.tipo_conta === "revendedor",
  `${ordem.customer_id}/${ordem.tipo_conta}`);
check("4. nenhuma taxa de entrega aplicada automaticamente",
  Number(ordem.delivery_fee) === 0 && ordem.delivery_fee_pendente === true,
  `${ordem.delivery_fee}/${ordem.delivery_fee_pendente}`);
check("4. pagamento fica por validar (Continuar não é pagamento confirmado)",
  ordem.financial_status === "AGUARDA_PAGAMENTO",
  String(ordem.financial_status));
check("4. província de entrega é a escolhida (Cabinda)", ordem.provincia_id === CAB);
check("4. nenhum comprovativo é criado sem acção do revendedor",
  Number((await um(`SELECT count(*)::int n FROM public.order_payment_proofs WHERE order_id='${ordem.id}'`)).n) === 0);

/* ================================== 5. VALIDAÇÃO PELO GESTOR PRESERVADA */
console.log("\n--- 5. gestão continua a validar taxa e pagamento ---");
const definir = await rpc(DONO, `SELECT public.definir_taxa_encomenda('${ordem.id}', 2500, NULL, 'Entrega Cabinda') AS r`);
check("5. gestor define a taxa manualmente", definir.erro == null, definir.erro);
const conf = await rpc(REV, `SELECT public.confirmar_total_encomenda('${ordem.id}') AS r`);
check("5. revendedor confirma o novo total", conf.erro == null, conf.erro);
const depois = await um(`SELECT total_amount, delivery_fee, delivery_fee_pendente, financial_status
                          FROM public.orders WHERE id='${ordem.id}'`);
check("5. taxa validada pelo gestor entra no total da encomenda",
  Number(depois.delivery_fee) === 2500 && depois.delivery_fee_pendente === false &&
  Number(depois.total_amount) + Number(depois.delivery_fee) === 37500, JSON.stringify(depois));
check("5. pagamento continua por validar mesmo após fechar o total",
  depois.financial_status !== "PAGO_CONFIRMADO", String(depois.financial_status));

console.log(
  failures === 0
    ? "\nTODOS OS CENÁRIOS DE PAGAMENTO E ENTREGA DO PERFIL PASSARAM"
    : `\n${failures} CENÁRIO(S) FALHARAM`
);
process.exit(failures === 0 ? 0 : 1);
