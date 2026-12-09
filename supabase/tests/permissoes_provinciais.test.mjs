/**
 * Isolamento provincial e controlo nacional (0047).
 *
 * Os sete cenários pedidos, provados na base (RLS + RPC + gatilhos), não só
 * na interface:
 *   1. Uíge não vê Luanda;
 *   2. Luanda não vê o Uíge;
 *   3. Benguela fica isolado;
 *   4. uma província gere várias lojas;
 *   5. produtos e vendas caem na província e loja certas;
 *   6. o Gestor Máximo vê e administra tudo;
 *   7. só o Gestor Máximo cria/revoga gestores provinciais.
 *
 *   node permissoes_provinciais.test.mjs ..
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

async function contar(userId, tabela, where = "true") {
  return asUser(userId, async () =>
    Number((await um(`SELECT count(*)::int AS n FROM public.${tabela} WHERE ${where}`)).n)
  );
}

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
for (const rel of [
  "tests/00_stub_supabase.sql",
  ...fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort().map((f) => "migrations/" + f),
]) {
  const sql = fs.readFileSync(path.join(root, rel), "utf8")
    .replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "");
  await db.exec(sql);
}

const OWNER  = "33333333-0000-0000-0000-000000000001";
const UIG_M  = "33333333-0000-0000-0000-000000000002";
const LDA_M  = "33333333-0000-0000-0000-000000000003";
const BGL_M  = "33333333-0000-0000-0000-000000000004";
const UIG_S  = "33333333-0000-0000-0000-000000000005";
const LDA_S  = "33333333-0000-0000-0000-000000000006";
const BGL_S  = "33333333-0000-0000-0000-000000000007";
const NOVO   = "33333333-0000-0000-0000-000000000008";

const UIG = (await um(`SELECT id FROM public.provincias WHERE codigo = 'UIG'`)).id;
const LDA = (await um(`SELECT id FROM public.provincias WHERE codigo = 'LDA'`)).id;
const BGL = (await um(`SELECT id FROM public.provincias WHERE codigo = 'BGL'`)).id;

await exec(`
  INSERT INTO auth.users (id) VALUES
    ('${OWNER}'), ('${UIG_M}'), ('${LDA_M}'), ('${BGL_M}'),
    ('${UIG_S}'), ('${LDA_S}'), ('${BGL_S}'), ('${NOVO}');

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, loja_id) VALUES
    ('${OWNER}', 'manager', 'Gestor Máximo', '+244930800698', '${LDA}', NULL),
    ('${UIG_M}', 'manager', 'Apoio Uíge', '+244927000001', '${UIG}', NULL),
    ('${LDA_M}', 'manager', 'Apoio Luanda', '+244923000001', '${LDA}', NULL),
    ('${BGL_M}', 'manager', 'Apoio Benguela', '+244924000001', '${BGL}', NULL),
    ('${UIG_S}', 'seller', 'Ana Uíge', '+244927000011', '${UIG}', NULL),
    ('${LDA_S}', 'seller', 'Bruno Luanda', '+244923000011', '${LDA}', NULL),
    ('${BGL_S}', 'seller', 'Carla Benguela', '+244924000011', '${BGL}', NULL),
    ('${NOVO}',  'manager', 'Novo Gestor', '+244925000001', '${BGL}', NULL)
  ON CONFLICT (id) DO UPDATE SET
    role = EXCLUDED.role, full_name = EXCLUDED.full_name,
    phone = EXCLUDED.phone, provincia_id = EXCLUDED.provincia_id,
    loja_id = EXCLUDED.loja_id, is_active = true;

  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${UIG_S}', 'UIG-011', 0.10),
    ('${LDA_S}', 'LDA-011', 0.10),
    ('${BGL_S}', 'BGL-011', 0.10)
  ON CONFLICT (id) DO UPDATE SET code = EXCLUDED.code;

  INSERT INTO public.lojas (codigo, nome, provincia_id, manager_id, is_active) VALUES
    ('UIG-02', 'Loja Uíge 2', '${UIG}', '${UIG_M}', true),
    ('LDA-02', 'Loja Luanda 2', '${LDA}', '${LDA_M}', true)
  ON CONFLICT DO NOTHING;

  UPDATE public.lojas SET manager_id = '${UIG_M}' WHERE codigo = 'UIG-01';
  UPDATE public.lojas SET manager_id = '${LDA_M}' WHERE codigo = 'LDA-01';
  UPDATE public.lojas SET manager_id = '${BGL_M}' WHERE codigo = 'BGL-01';

  UPDATE public.profiles SET loja_id = (SELECT id FROM public.lojas WHERE codigo = 'UIG-01') WHERE id = '${UIG_M}';
  UPDATE public.profiles SET loja_id = (SELECT id FROM public.lojas WHERE codigo = 'LDA-01') WHERE id = '${LDA_M}';
  UPDATE public.profiles SET loja_id = (SELECT id FROM public.lojas WHERE codigo = 'BGL-01') WHERE id = '${BGL_M}';
  UPDATE public.profiles SET loja_id = (SELECT id FROM public.lojas WHERE codigo = 'UIG-01') WHERE id = '${UIG_S}';
  UPDATE public.profiles SET loja_id = (SELECT id FROM public.lojas WHERE codigo = 'LDA-01') WHERE id = '${LDA_S}';
  UPDATE public.profiles SET loja_id = (SELECT id FROM public.lojas WHERE codigo = 'BGL-01') WHERE id = '${BGL_S}';

  INSERT INTO public.products (id, sku, name, official_price, provincia_id) VALUES
    ('44444444-0000-0000-0000-000000000001', 'UIG-P1', 'Perfume Uíge', 10000, '${UIG}'),
    ('44444444-0000-0000-0000-000000000002', 'LDA-P1', 'Perfume Luanda', 10000, '${LDA}'),
    ('44444444-0000-0000-0000-000000000003', 'BGL-P1', 'Perfume Benguela', 10000, '${BGL}'),
    ('44444444-0000-0000-0000-000000000004', 'LEG-P1', 'Catálogo antigo', 10000, NULL);

  INSERT INTO public.inventory (product_id, provincia_id, loja_id, quantity) VALUES
    ('44444444-0000-0000-0000-000000000001', '${UIG}', (SELECT id FROM public.lojas WHERE codigo = 'UIG-01'), 100),
    ('44444444-0000-0000-0000-000000000002', '${LDA}', (SELECT id FROM public.lojas WHERE codigo = 'LDA-01'), 100),
    ('44444444-0000-0000-0000-000000000003', '${BGL}', (SELECT id FROM public.lojas WHERE codigo = 'BGL-01'), 100);
`);

// No Supabase o papel `authenticated` já tem estes privilégios por omissão.
// Aqui damo-los para o teste medir as políticas RLS e não a falta de GRANT.
await exec(`
  GRANT SELECT, INSERT, UPDATE ON public.products TO authenticated;
  GRANT SELECT, UPDATE ON public.sales TO authenticated;
  GRANT SELECT ON public.profiles, public.inventory, public.inventory_movements,
                  public.lojas, public.gestor_permissoes TO authenticated;
`);

async function vender(userId, productId) {
  const payload = JSON.stringify([{ product_id: productId, quantity: 1 }]).replace(/'/g, "''");
  return asUser(userId, async () => {
    const { rows } = await db.query(
      `SELECT public.register_sale('${payload}'::jsonb, NULL, 'cash', 'pending') AS r`
    );
    return rows[0].r;
  });
}

const vendaUig = await vender(UIG_S, "44444444-0000-0000-0000-000000000001");
const vendaLda = await vender(LDA_S, "44444444-0000-0000-0000-000000000002");

/* ====================================================== 0. identidade */
console.log("\n--- 0. o número oficial define o Gestor Máximo ---");
check("0. o dono é nacional", (await rpc(OWNER, `SELECT public.is_national() AS r`)).ok === true);
check("0. o gestor do Uíge não é nacional", (await rpc(UIG_M, `SELECT public.is_national() AS r`)).ok === false);
check("0. o gestor de Luanda não é nacional", (await rpc(LDA_M, `SELECT public.is_national() AS r`)).ok === false);
check("0. o dono está associado a Luanda", (await rpc(OWNER, `SELECT public.my_province()::text AS r`)).ok === LDA);

/* ============================================= 1. o Uíge não vê Luanda */
console.log("\n--- 1. gestor do Uíge não consulta Luanda ---");
check("1. não vê produtos de Luanda", await contar(UIG_M, "products", `provincia_id = '${LDA}'`) === 0);
check("1. não vê vendas de Luanda", await contar(UIG_M, "sales", `provincia_id = '${LDA}'`) === 0);
check("1. não vê pessoas de Luanda", await contar(UIG_M, "profiles", `provincia_id = '${LDA}'`) === 0);
check("1. não vê stock de Luanda", await contar(UIG_M, "inventory", `provincia_id = '${LDA}'`) === 0);
check("1. não vê a loja de Luanda", await contar(UIG_M, "lojas", `codigo = 'LDA-01'`) === 0);
check("1. vê os produtos do Uíge", await contar(UIG_M, "products", `provincia_id = '${UIG}'`) === 1);
check("1. a montra antiga continua legível", await contar(UIG_M, "products", `provincia_id IS NULL`) >= 1);

const lidaPorUig = await asUser(UIG_M, async () =>
  (await q(`SELECT id FROM public.sales WHERE id = '${vendaLda.sale_id}'`)).length
);
check("1. mudar o id na URL não revela a venda", lidaPorUig === 0, String(lidaPorUig));
const escritaUig = await asUser(UIG_M, async () => {
  const { rows } = await db.query(
    `UPDATE public.sales SET notes = 'roubada' WHERE id = '${vendaLda.sale_id}' RETURNING id`
  );
  return rows.length;
});
check("1. não altera a venda de Luanda", escritaUig === 0, String(escritaUig));
check("1. a venda continua intacta", (await um(`SELECT notes FROM public.sales WHERE id = '${vendaLda.sale_id}'`)).notes === null);

/* ============================================ 2. Luanda não vê o Uíge */
console.log("\n--- 2. gestor de Luanda não consulta o Uíge ---");
check("2. não vê produtos do Uíge", await contar(LDA_M, "products", `provincia_id = '${UIG}'`) === 0);
check("2. não vê vendas do Uíge", await contar(LDA_M, "sales", `provincia_id = '${UIG}'`) === 0);
check("2. não vê pessoas do Uíge", await contar(LDA_M, "profiles", `provincia_id = '${UIG}'`) === 0);
check("2. não vê stock do Uíge", await contar(LDA_M, "inventory", `provincia_id = '${UIG}'`) === 0);
check("2. vê a sua venda", await contar(LDA_M, "sales", `provincia_id = '${LDA}'`) === 1);

/* ================================================ 3. Benguela isolado */
console.log("\n--- 3. gestor de Benguela fica na sua província ---");
check("3. não vê o Uíge", await contar(BGL_M, "profiles", `provincia_id = '${UIG}'`) === 0);
check("3. não vê Luanda", await contar(BGL_M, "sales", `provincia_id = '${LDA}'`) === 0);
check("3. vê Benguela", await contar(BGL_M, "products", `provincia_id = '${BGL}'`) === 1);
const relatorioBgl = await rpc(BGL_M, `SELECT public.province_overview() AS r`);
check("3. não abre relatório nacional", !relatorioBgl.ok, relatorioBgl.erro);

/* ========================================= 4. várias lojas por província */
console.log("\n--- 4. uma província, várias lojas ---");
const lojasUig = await contar(UIG_M, "lojas", `provincia_id = '${UIG}' AND is_active`);
check("4. o Uíge tem pelo menos duas lojas activas", lojasUig >= 2, String(lojasUig));
const primeira = (await um(`SELECT id FROM public.lojas WHERE codigo = 'UIG-01'`)).id;
const segunda = (await um(`SELECT id FROM public.lojas WHERE codigo = 'UIG-02'`)).id;
await exec(`INSERT INTO public.gestor_permissoes (gestor_id, provincia_id, lojas, criado_por)
            VALUES ('${UIG_M}', '${UIG}', ARRAY['${primeira}'::uuid,'${segunda}'::uuid]::uuid[], '${OWNER}')
            ON CONFLICT (gestor_id) DO UPDATE SET lojas = EXCLUDED.lojas`);
check("4. gere a loja 1", (await rpc(UIG_M, `SELECT public.gestor_pode_loja('${primeira}') AS r`)).ok === true);
check("4. gere a loja 2", (await rpc(UIG_M, `SELECT public.gestor_pode_loja('${segunda}') AS r`)).ok === true);
check("4. não gere a loja de Luanda", (await rpc(UIG_M, `SELECT public.gestor_pode_loja((SELECT id FROM public.lojas WHERE codigo='LDA-01')) AS r`)).ok === false);
check("4. o dono gere todas", (await rpc(OWNER, `SELECT public.gestor_pode_loja((SELECT id FROM public.lojas WHERE codigo='LDA-01')) AS r`)).ok === true);

/* ================================== 5. produtos e vendas no sítio certo */
console.log("\n--- 5. província e loja correctas nos novos registos ---");
const produtoForjado = await asUser(UIG_M, async () => {
  const { rows } = await db.query(`
    INSERT INTO public.products (sku, name, official_price, provincia_id)
    VALUES ('UIG-FORCADO', 'Forçado', 1000, '${LDA}')
    RETURNING provincia_id::text AS prov
  `);
  return rows[0].prov;
});
check("5. produto criado pelo Uíge fica no Uíge", produtoForjado === UIG, produtoForjado);
const vendaUigLinha = await um(`SELECT provincia_id::text AS prov, loja_id FROM public.sales WHERE id = '${vendaUig.sale_id}'`);
check("5. venda do Uíge fica no Uíge", vendaUigLinha.prov === UIG, vendaUigLinha.prov);
check("5. venda do Uíge fica na loja do Uíge", vendaUigLinha.loja_id === primeira, String(vendaUigLinha.loja_id));
const vendaLdaLinha = await um(`SELECT provincia_id::text AS prov, loja_id FROM public.sales WHERE id = '${vendaLda.sale_id}'`);
check("5. venda de Luanda fica em Luanda", vendaLdaLinha.prov === LDA, vendaLdaLinha.prov);
check("5. venda de Luanda fica na loja de Luanda",
  vendaLdaLinha.loja_id === (await um(`SELECT id FROM public.lojas WHERE codigo='LDA-01'`)).id);
check("5. stock e movimentos não se misturam",
  await contar(UIG_M, "inventory_movements", `provincia_id = '${LDA}'`) === 0);

/* ===================================== 6. visão nacional do proprietário */
console.log("\n--- 6. Gestor Máximo vê e administra todas as províncias ---");
check("6. vê produtos das três províncias", await contar(OWNER, "products", `provincia_id IN ('${UIG}','${LDA}','${BGL}')`) >= 3);
check("6. vê as vendas do Uíge e de Luanda", await contar(OWNER, "sales", `provincia_id IN ('${UIG}','${LDA}')`) === 2);
check("6. vê todas as lojas", await contar(OWNER, "lojas", `is_active`) >= 21);
check("6. abre o mapa nacional", Array.isArray((await rpc(OWNER, `SELECT public.province_overview() AS r`)).ok));
check("6. edita um produto de outra província", await asUser(OWNER, async () => {
  const { rows } = await db.query(
    `UPDATE public.products SET name = 'Perfume Uíge revisto' WHERE id = '44444444-0000-0000-0000-000000000001' RETURNING id`
  );
  return rows.length === 1;
}));
check("6. um gestor provincial não edita a base antiga", await asUser(UIG_M, async () => {
  const { rows } = await db.query(
    `UPDATE public.products SET name = 'sequestrado' WHERE id = '44444444-0000-0000-0000-000000000004' RETURNING id`
  );
  return rows.length === 0;
}));

/* ============================ 7. só o dono mexe em gestores provinciais */
console.log("\n--- 7. criação/revogação exclusiva do Gestor Máximo ---");
const criarPeloUig = await rpc(UIG_M,
  `SELECT public.criar_gestor_provincial('${NOVO}', '${UIG}', ARRAY['${primeira}'::uuid]::uuid[]) AS r`);
check("7. o Uíge não cria gestor", !criarPeloUig.ok, criarPeloUig.erro);
const criarPeloDono = await rpc(OWNER,
  `SELECT public.criar_gestor_provincial('${NOVO}', '${UIG}', ARRAY['${primeira}'::uuid,'${segunda}'::uuid]::uuid[]) AS r`);
check("7. o Gestor Máximo cria gestor", !criarPeloDono.erro, criarPeloDono.erro ?? "");
check("7. província e lojas ficam associadas",
  (await um(`SELECT provincia_id::text AS prov, cardinality(lojas) AS n FROM public.gestor_permissoes WHERE gestor_id='${NOVO}'`)).prov === UIG);
const promoverDono = await rpc(OWNER,
  `SELECT public.criar_gestor_provincial('${OWNER}', '${UIG}', '{}'::uuid[]) AS r`);
check("7. nem o dono transforma o dono em provincial", !promoverDono.ok, promoverDono.erro);
const autoPromover = await asUser(LDA_M, async () => {
  try {
    await db.query(`UPDATE public.profiles SET is_national_admin = true WHERE id = '${LDA_M}'`);
    return true;
  } catch (e) { return false; }
});
check("7. um gestor não se promove a nacional", autoPromover === false);
const revogarPeloUig = await rpc(UIG_M, `SELECT public.revogar_gestor_provincial('${NOVO}') AS r`);
check("7. o Uíge não revoga gestor", !revogarPeloUig.ok, revogarPeloUig.erro);
const historicoPeloUig = await rpc(UIG_M, `SELECT public.historico_gestor_provincial('${NOVO}') AS r`);
check("7. o Uíge não consulta o histórico", !historicoPeloUig.ok, historicoPeloUig.erro);
const revogarPeloDono = await rpc(OWNER, `SELECT public.revogar_gestor_provincial('${NOVO}') AS r`);
check("7. o Gestor Máximo revoga", !revogarPeloDono.erro, revogarPeloDono.erro ?? "");
check("7. revogar não apaga a pessoa", (await um(`SELECT is_active, role FROM public.profiles WHERE id='${NOVO}'`)).role === "manager");
check("7. e bloqueia o acesso", (await um(`SELECT is_active FROM public.profiles WHERE id='${NOVO}'`)).is_active === false);
const historico = await rpc(OWNER, `SELECT public.historico_gestor_provincial('${NOVO}') AS r`);
check("7. o histórico regista a criação e a revogação", Array.isArray(historico.ok) && historico.ok.length >= 2,
  String(historico.ok?.length));

/* ============================================================== resumo */
console.log(`\n================ RESUMO ================`);
console.log(`Total: ${failures === 0 ? "tudo passou" : `${failures} falha(s)`}`);
await db.close();
process.exit(failures ? 1 : 0);
