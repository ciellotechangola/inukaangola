/**
 * SIMULAÇÃO DE PERFIS — BLOQUEIO DE ESCRITAS REAIS (0061).
 *
 * Sobre PostgreSQL real (PGlite), com as migrações todas aplicadas:
 *  1. funções e gatilhos instalados em todas as tabelas de public;
 *  2. sem cabeçalho `x-inuka-simulacao`, tudo funciona como antes;
 *  3. com o cabeçalho, INSERT/UPDATE/DELETE/TRUNCATE são recusados;
 *  4. RPCs de escrita (set_product_stock, place_order) ficam bloqueadas;
 *  5. leituras continuam a funcionar;
 *  6. valores "0"/"false", cabeçalhos inválidos e outros cabeçalhos não bloqueiam;
 *  7. a barreira não depende do papel (cliente também não escreve);
 *  8. depois de sair da simulação, escrever volta a funcionar;
 *  9. reaplicar a migração é idempotente e nada real mudou.
 *
 *   node simulacao_perfis.test.mjs ..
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

const GER = "77770000-0000-0000-0000-000000000401";
const CLI = "77770000-0000-0000-0000-000000000402";
const VEN = "77770000-0000-0000-0000-000000000403";
const CAT = "77770000-0000-0000-0000-000000000201";
const P1 = "77770000-0000-0000-0000-000000000301";
const P2 = "77770000-0000-0000-0000-000000000302";

await exec(`
  INSERT INTO auth.users (id) VALUES ('${GER}'),('${CLI}'),('${VEN}')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin) VALUES
    ('${GER}','manager','Gestor Simulação','+244930800698','${LDA}',true),
    ('${CLI}','customer','Cliente Simulação','+244921000001','${LDA}',false),
    ('${VEN}','seller','Vendedor Simulação','+244921000002','${LDA}',false)
  ON CONFLICT (id) DO UPDATE SET role=EXCLUDED.role, full_name=EXCLUDED.full_name, is_active=true;

  INSERT INTO public.categories (id, name, slug) VALUES
    ('${CAT}','Categoria Simulação','categoria-simulacao')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.products (id, sku, name, category_id, description, official_price, is_active, provincia_id) VALUES
    ('${P1}','SIM-P1','Produto Simulação 1','${CAT}','Teste',10000,true,NULL),
    ('${P2}','SIM-P2','Produto Simulação 2','${CAT}','Teste',12000,true,NULL)
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id) VALUES
    ('${P1}',20,0,'${LDA}',NULL),
    ('${P2}',20,0,'${LDA}',NULL);

  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT, INSERT, UPDATE, DELETE ON public.products, public.favorites, public.profiles TO authenticated;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated;
`);

async function comCabecalho(valor, fn) {
  await q("SELECT set_config('request.headers', $1, false)", [valor]);
  try { return await fn(); }
  finally { await q("SELECT set_config('request.headers', '', false)"); }
}

async function esperaErro(fn) {
  try {
    const r = await fn();
    return { erro: null, r };
  } catch (e) {
    return { erro: e.message, codigo: e.code };
  }
}

const estadoReal = async () => ({
  encomendas: num((await um(`SELECT count(*)::int n FROM public.orders`)).n),
  reservado: num((await um(
    `SELECT COALESCE(SUM(reserved_quantity),0)::int n FROM public.inventory WHERE product_id IN ('${P1}','${P2}')`
  )).n),
  stockP1: num((await um(
    `SELECT COALESCE(SUM(quantity),0)::int n FROM public.inventory WHERE product_id='${P1}'`
  )).n),
  nomeGestor: (await um(`SELECT full_name FROM public.profiles WHERE id='${GER}'`)).full_name,
  produtos: num((await um(`SELECT count(*)::int n FROM public.products`)).n),
});

const inicial = await estadoReal();

/* ============================== 1. FUNÇÕES E GATILHOS INSTALADOS */
console.log("\n--- 1. funções e gatilhos instalados ---");
const funcoes = await q(`
  SELECT proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND proname IN (
    'em_simulacao_de_perfil','bloquear_escrita_em_simulacao','bloquear_truncate_em_simulacao'
  ) ORDER BY proname`);
check("1. três funções criadas", funcoes.length === 3, funcoes.map((f) => f.proname).join(", "));

const nTabelas = num((await um(`
  SELECT count(*)::int n FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relkind IN ('r','p')`)).n);
const nBloqueio = num((await um(`
  SELECT count(DISTINCT tgrelid)::int n FROM pg_trigger
  WHERE tgname='trg_inuka_simulacao_bloqueio' AND NOT tgisinternal`)).n);
const nTruncate = num((await um(`
  SELECT count(DISTINCT tgrelid)::int n FROM pg_trigger
  WHERE tgname='trg_inuka_simulacao_truncate' AND NOT tgisinternal`)).n);
check("1. todas as tabelas de public têm gatilho de bloqueio", nTabelas > 20 && nBloqueio === nTabelas, `${nBloqueio}/${nTabelas}`);
check("1. todas as tabelas de public têm gatilho de TRUNCATE", nTruncate === nTabelas, `${nTruncate}/${nTabelas}`);

const semCabecalho = await um(`SELECT public.em_simulacao_de_perfil() AS sim`);
check("2. sem cabeçalho: em_simulacao_de_perfil() = false", semCabecalho.sim === false, String(semCabecalho.sim));

/* ============================== 2. SEM CABECALHO: TUDO FUNCIONA */
console.log("\n--- 2. sem cabeçalho nada muda ---");
const insNormal = await esperaErro(() => q(
  `INSERT INTO public.products (id, sku, name, category_id, official_price, is_active) VALUES ($1,'SIM-TMP','Temporário',$2,500,true)`,
  ["77770000-0000-0000-0000-000000000999", CAT]
));
check("2. INSERT normal continua permitido", !insNormal.erro, insNormal.erro ?? "");
const updNormal = await esperaErro(() => q(
  `UPDATE public.products SET official_price=600 WHERE sku='SIM-TMP'`
));
check("2. UPDATE normal continua permitido", !updNormal.erro, updNormal.erro ?? "");
const delNormal = await esperaErro(() => q(`DELETE FROM public.products WHERE sku='SIM-TMP'`));
check("2. DELETE normal continua permitido", !delNormal.erro, delNormal.erro ?? "");
const rpcNormal = await rpc(GER, `SELECT public.set_product_stock('${P2}', 25, 'teste normal', NULL) AS r`);
check("2. RPC de escrita normal continua permitido (gestor)", rpcNormal.ok !== undefined, rpcNormal.erro ?? "");
await q(`UPDATE public.inventory SET quantity=20 WHERE product_id='${P2}' AND provincia_id='${LDA}'`);

/* ============================== 3. COM CABECALHO: ESCRITAS BLOQUEADAS */
console.log("\n--- 3. com cabeçalho de simulação: escritas bloqueadas ---");
const H = '{"x-inuka-simulacao":"1"}';

const simAtiva = await comCabecalho(H, () => um(`SELECT public.em_simulacao_de_perfil() AS sim`));
check("3. com cabeçalho: em_simulacao_de_perfil() = true", simAtiva.sim === true, String(simAtiva.sim));

const insBloq = await comCabecalho(H, () => esperaErro(() => q(
  `INSERT INTO public.products (id, sku, name, category_id, official_price, is_active) VALUES ('77770000-0000-0000-0000-000000000998','SIM-BLOQ','Bloqueado',$1,500,true)`,
  [CAT]
)));
check("3. INSERT é recusado", /simulação/i.test(insBloq.erro ?? "") && insBloq.codigo === "42501", `${insBloq.codigo}: ${insBloq.erro}`);

const updBloq = await comCabecalho(H, () => esperaErro(() => q(
  `UPDATE public.products SET official_price=99999 WHERE id='${P1}'`
)));
check("3. UPDATE é recusado", /simulação/i.test(updBloq.erro ?? "") && updBloq.codigo === "42501", `${updBloq.codigo}: ${updBloq.erro}`);

const delBloq = await comCabecalho(H, () => esperaErro(() => q(
  `DELETE FROM public.products WHERE id='${P1}'`
)));
check("3. DELETE é recusado", /simulação/i.test(delBloq.erro ?? "") && delBloq.codigo === "42501", `${delBloq.codigo}: ${delBloq.erro}`);

const truncBloq = await comCabecalho(H, () => esperaErro(() => q(
  `TRUNCATE public.favorites`
)));
check("3. TRUNCATE é recusado", /simulação|TRUNCATE/i.test(truncBloq.erro ?? ""), truncBloq.erro ?? "sem erro");

const defBloq = await comCabecalho(H, () => esperaErro(() => q(
  `INSERT INTO public.platform_settings (key, value) VALUES ('sim_teste_bloqueado','{}'::jsonb) ON CONFLICT (key) DO UPDATE SET value=EXCLUDED.value`
)));
check("3. platform_settings não aceita escrita", !!defBloq.erro, defBloq.erro ?? "sem erro");

const perfilBloq = await comCabecalho(H, () => esperaErro(() => q(
  `UPDATE public.profiles SET full_name='Alterado na simulação' WHERE id='${GER}'`
)));
check("3. profiles não aceita escrita", !!perfilBloq.erro, perfilBloq.erro ?? "sem erro");

/* ============================== 4. RPCs DE ESCRITA BLOQUEADAS */
console.log("\n--- 4. RPCs de escrita bloqueadas ---");
const stockBloq = await comCabecalho(H, () => rpc(GER, `SELECT public.set_product_stock('${P1}', 999, 'simulação', NULL) AS r`));
check("4. set_product_stock recusado em simulação", /simulação/i.test(stockBloq.erro ?? "") && stockBloq.codigo === "42501", `${stockBloq.codigo}: ${stockBloq.erro}`);

const orderBloq = await comCabecalho(H, () => rpc(CLI, `SELECT public.place_order(
  '${j([{ product_id: P1, quantity: 2 }])}'::jsonb, 'delivery', 'Rua da Simulação, 10', '+244921000001', NULL,
  '${crypto.randomUUID()}', '${LDA}', 'Luanda', 'Bairro Teste', 'Rua 1', 'Ponto de referência', 'cliente') AS r`));
check("4. place_order recusado em simulação", /simulação/i.test(orderBloq.erro ?? "") && orderBloq.codigo === "42501", `${orderBloq.codigo}: ${orderBloq.erro}`);

const rpcClienteBloq = await comCabecalho(H, () => rpc(CLI, `INSERT INTO public.favorites (user_id, product_id) VALUES ('${CLI}','${P1}') RETURNING id`));
check("4. escrita directa de cliente também é recusada", /simulação/i.test(rpcClienteBloq.erro ?? ""), rpcClienteBloq.erro ?? "sem erro");

/* ============================== 5. LEITURAS CONTINUAM */
console.log("\n--- 5. leituras continuam a funcionar ---");
const lerProds = await comCabecalho(H, () => asUser(CLI, () => q(`SELECT count(*)::int n FROM public.products`)));
check("5. SELECT em products funciona em simulação", num(lerProds[0]?.n) >= 2, String(lerProds[0]?.n));
const lerRpc = await comCabecalho(H, () => asUser(GER, async () => {
  try { return { linhas: (await q(`SELECT * FROM public.revendedor_catalogo(NULL)`)).length }; }
  catch (e) { return { erro: e.message }; }
}));
check("5. RPC de leitura (revendedor_catalogo) funciona em simulação", lerRpc.erro === undefined, lerRpc.erro ?? "");
const lerKit = await comCabecalho(H, () => rpc(GER, `SELECT public.revenda_kits_catalogo() AS r`));
check("5. RPC de leitura (revenda_kits_catalogo) funciona em simulação", Array.isArray(lerKit.ok), lerKit.erro ?? "");

/* ============================== 6. VALORES QUE NAO BLOQUEIAM */
console.log("\n--- 6. valores e cabeçalhos que não bloqueiam ---");
const zero = await comCabecalho('{"x-inuka-simulacao":"0"}', () => esperaErro(() => q(
  `INSERT INTO public.products (id, sku, name, category_id, official_price, is_active) VALUES ('77770000-0000-0000-0000-000000000997','SIM-ZERO','Zero',$1,500,true)`,
  [CAT]
)));
check("6. x-inuka-simulacao=0 não bloqueia", !zero.erro, zero.erro ?? "");
const falseV = await comCabecalho('{"x-inuka-simulacao":"false"}', () => um(`SELECT public.em_simulacao_de_perfil() AS sim`));
check("6. x-inuka-simulacao=false → false", falseV.sim === false, String(falseV.sim));
const outro = await comCabecalho('{"x-outro":"1","authorization":"Bearer x"}', () => esperaErro(() => q(
  `DELETE FROM public.products WHERE sku='SIM-ZERO'`
)));
check("6. outros cabeçalhos não bloqueiam", !outro.erro, outro.erro ?? "");
const invalido = await comCabecalho('isto-nao-e-json', () => um(`SELECT public.em_simulacao_de_perfil() AS sim`));
check("6. cabeçalho inválido → false (sem erro)", invalido.sim === false, String(invalido.sim));
const misto = await comCabecalho('{"x-inuka-simulacao":"1","x-outro":"abc"}', () => um(`SELECT public.em_simulacao_de_perfil() AS sim`));
check("6. cabeçalho de simulação entre outros → true", misto.sim === true, String(misto.sim));

/* ============================== 7. DEPOIS DA SIMULACAO */
console.log("\n--- 7. sair da simulação devolve a escrita ---");
const depois = await rpc(GER, `SELECT public.set_product_stock('${P2}', 25, 'depois da simulação', NULL) AS r`);
check("7. RPC de escrita volta a funcionar depois", depois.ok !== undefined, depois.erro ?? "");
const insDepois = await esperaErro(() => q(
  `INSERT INTO public.products (id, sku, name, category_id, official_price, is_active) VALUES ('77770000-0000-0000-0000-000000000996','SIM-DEPOIS','Depois',$1,500,true)`,
  [CAT]
));
check("7. INSERT volta a funcionar depois", !insDepois.erro, insDepois.erro ?? "");
await q(`DELETE FROM public.products WHERE sku='SIM-DEPOIS'`);
await q(`UPDATE public.inventory SET quantity=20 WHERE product_id='${P2}'`);

/* ============================== 8. NADA REAL MUDOU */
console.log("\n--- 8. dados reais intactos e idempotência ---");
const final = await estadoReal();
check("8. nenhuma encomenda real criada", final.encomendas === inicial.encomendas, `${inicial.encomendas} → ${final.encomendas}`);
check("8. stock reservado não mudou", final.reservado === inicial.reservado, `${inicial.reservado} → ${final.reservado}`);
check("8. stock do produto não mudou", final.stockP1 === inicial.stockP1, `${inicial.stockP1} → ${final.stockP1}`);
check("8. nome do gestor não mudou", final.nomeGestor === inicial.nomeGestor, `${final.nomeGestor}`);
check("8. produtos não aumentaram", final.produtos === inicial.produtos, `${inicial.produtos} → ${final.produtos}`);

// Reaplicar a migração (idempotência)
await db.exec(fs.readFileSync(path.join(dir, "0061_simulacao_perfis_bloqueio_escritas.sql"), "utf8"));
const nBloqueio2 = num((await um(`
  SELECT count(DISTINCT tgrelid)::int n FROM pg_trigger
  WHERE tgname='trg_inuka_simulacao_bloqueio' AND NOT tgisinternal`)).n);
check("8. reaplicar 0061 não duplica gatilhos", nBloqueio2 === nTabelas, `${nBloqueio2}/${nTabelas}`);
const aindaBloqueia = await comCabecalho(H, () => esperaErro(() => q(
  `INSERT INTO public.products (id, sku, name, category_id, official_price, is_active) VALUES ('77770000-0000-0000-0000-000000000995','SIM-X','X',$1,500,true)`,
  [CAT]
)));
check("8. depois de reaplicar, continua a bloquear", /simulação/i.test(aindaBloqueia.erro ?? ""), aindaBloqueia.erro ?? "sem erro");

console.log(`\n${failures === 0 ? "TODOS OS CENÁRIOS DA SIMULAÇÃO PASSARAM" : `${failures} FALHA(S)`}`);
process.exit(failures === 0 ? 0 : 1);
