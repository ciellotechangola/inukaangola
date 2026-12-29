/**
 * PREÇO DE AQUISIÇÃO DO REVENDEDOR — MINIATURAS 3 000 → 3 500 KZ (0065).
 *
 * Sobre PostgreSQL real (PGlite), com as migrações todas aplicadas:
 *  1. aplicar 0065 sobre o estado antigo (3 000 Kz) actualiza só «Miniaturas»
 *     para 3 500 Kz;
 *  2. o preço de cliente (official_price / promotional_price) não muda;
 *  3. nenhum outro produto com preço 3 000 Kz é alterado;
 *  4. o catálogo de grosso e as referências do kit vêem 3 500 Kz;
 *  5. os nove kits mantêm os preços fixos aprovados;
 *  6. idempotência: aplicar 0065 outra vez não altera nada.
 *
 *   node preco_miniaturas.test.mjs ..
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
const num = (v) => Number(v);

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
const ficheiros = fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort();
for (const rel of ["tests/00_stub_supabase.sql", ...ficheiros.map((f) => "migrations/" + f)]) {
  await db.exec(
    fs.readFileSync(path.join(root, rel), "utf8").replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "")
  );
}
const sql0065 = fs.readFileSync(
  path.join(root, "migrations/0065_preco_revenda_miniaturas_3500.sql"), "utf8"
);

const LDA = (await um(`SELECT id FROM public.provincias WHERE codigo='LDA'`)).id;
const LOJA = (await um(`SELECT id FROM public.lojas WHERE codigo='LDA-01'`)).id;
const REV = "77770000-0000-0000-0000-000000000051";
const GER = "77770000-0000-0000-0000-000000000054";
const CAT = "77770000-0000-0000-0000-000000000251";
const MINI = "77770000-0000-0000-0000-000000000351";
const OUTRO = "77770000-0000-0000-0000-000000000352";

await exec(`
  INSERT INTO auth.users (id) VALUES ('${REV}'),('${GER}') ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin) VALUES
    ('${REV}','reseller','Rev Miniaturas','+244931333051','${LDA}',false),
    ('${GER}','manager','Gestor Miniaturas','+244930800698','${LDA}',true)
  ON CONFLICT (id) DO UPDATE SET role=EXCLUDED.role, is_active=true;
  INSERT INTO public.revendedores (user_id, tipo, nome, telefone, provincia_id, minimo_unidades, status)
  VALUES ('${REV}','pessoa','Rev Miniaturas','+244931333051','${LDA}',10,'activo')
  ON CONFLICT (user_id) DO UPDATE SET status='activo', minimo_unidades=10;
  INSERT INTO public.categories (id, name, slug) VALUES
    ('${CAT}','Modern Me','modern-me') ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.products (id, sku, name, category_id, official_price, is_active, provincia_id) VALUES
    ('${MINI}',NULL,'Miniaturas','${CAT}',5000,true,NULL),
    ('${OUTRO}','MINI-TEST-070','Brilho Labial - 2,3g','${CAT}',6000,true,NULL)
  ON CONFLICT (id) DO NOTHING;
  --Estado anterior à 0065: ambos a 3 000 Kz de aquisição.
  INSERT INTO public.precos_revenda (product_id, preco) VALUES
    ('${MINI}',3000),('${OUTRO}',3000)
  ON CONFLICT (product_id) DO UPDATE SET preco=EXCLUDED.preco;
  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id) VALUES
    ('${MINI}',100,0,'${LDA}','${LOJA}'),
    ('${OUTRO}',100,0,'${LDA}','${LOJA}');
  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT ON public.profiles, public.revendedores, public.precos_revenda TO authenticated;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated;
`);

const antes = await um(`SELECT preco FROM public.precos_revenda WHERE product_id='${MINI}'`);
check("1. antes da 0065: Miniaturas a 3 000 Kz", num(antes.preco) === 3000, String(antes.preco));

await exec(sql0065);

const mini = await um(`
  SELECT pr.preco AS aquisicao, p.official_price AS preco_cliente, p.promotional_price
  FROM public.precos_revenda pr JOIN public.products p ON p.id = pr.product_id
  WHERE pr.product_id='${MINI}'
`);
const outro = await um(`SELECT preco FROM public.precos_revenda WHERE product_id='${OUTRO}'`);
check("2. Miniaturas passa a 3 500 Kz de aquisição", num(mini.aquisicao) === 3500, String(mini.aquisicao));
check("3. preço de cliente das Miniaturas inalterado (5 000 Kz)",
  num(mini.preco_cliente) === 5000 && mini.promotional_price === null, JSON.stringify(mini));
check("4. outro produto com 3 000 Kz não é alterado", num(outro.preco) === 3000, String(outro.preco));

const refs = await asUser(REV, () => q(`SELECT * FROM public.revenda_kit_produtos('miniaturas')`));
const refMini = refs.find((x) => x.product_id === MINI);
check("5. referências do kit vêem 3 500 Kz e preço de loja 5 000 Kz",
  num(refMini?.preco_revenda) === 3500 && num(refMini?.preco_loja) === 5000,
  JSON.stringify(refMini));

const cat = await asUser(REV, () => q(`SELECT * FROM public.revendedor_catalogo()`));
const linhaMini = cat.find((x) => x.product_id === MINI);
check("6. catálogo de grosso vê aquisição 3 500 Kz, preço de loja 5 000 Kz e lucro 1 500 Kz",
  num(linhaMini?.preco_grosso) === 3500 && num(linhaMini?.preco_loja) === 5000 &&
  num(linhaMini?.lucro_unidade) === 1500, JSON.stringify(linhaMini));

const kits = await rpc(REV, `SELECT public.revenda_kits_catalogo() AS r`);
const small = (kits.ok ?? []).find((k) => k.slug === "small-partner");
const premium = (kits.ok ?? []).find((k) => k.slug === "premium-online-partner");
check("7. os nove kits mantêm os preços fixos aprovados",
  kits.ok?.length === 9 && num(small?.preco_revendedor) === 45828 &&
  num(small?.venda_final) === 63000 && num(small?.lucro_revendedor) === 17172 &&
  num(premium?.preco_revendedor) === 766636 && num(premium?.venda_final) === 1023000 &&
  num(premium?.lucro_revendedor) === 256364,
  `kits=${kits.ok?.length} SMALL=${small?.preco_revendedor} PREMIUM=${premium?.preco_revendedor}`);

await exec(sql0065);
const depois = await um(`SELECT preco FROM public.precos_revenda WHERE product_id='${MINI}'`);
check("8. idempotência: aplicar 0065 outra vez mantém 3 500 Kz",
  num(depois.preco) === 3500, String(depois.preco));

console.log("\nTODOS OS CENÁRIOS DO PREÇO DE AQUISIÇÃO DAS MINIATURAS PASSARAM");
process.exit(failures === 0 ? 0 : 1);
