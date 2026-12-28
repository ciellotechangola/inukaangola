/**
 * KITS DE REVENDA INUKA BUSINESS PARTNERS 2027 (0060 + 0063 — NOVE NÍVEIS).
 *
 * Sobre PostgreSQL real (PGlite), com as migrações todas aplicadas:
 *  1. os nove kits oficiais, pela ordem certa (1 SMALL … 9 PREMIUM ONLINE);
 *  2. composição exacta de cada kit;
 *  3. preços, lucros e margens oficiais (Kz);
 *  4. selecção aleatória de referências reais dentro da categoria certa;
 *  5. sem repetir referência enquanto houver alternativas com stock;
 *  6. stock respeitado (nunca acima do disponível);
 *  7. stock insuficiente: diz o que falta e não deixa confirmar;
 *  8. encomenda do kit: preço fixo, composição validada, reserva de stock;
 *  9. referências e quantidades ligadas à encomenda (kit_id, kit_categoria);
 * 10. lucros calculados e iguais aos oficiais;
 * 11. revendedor nunca vê custos internos; gestão vê tudo;
 * 12. catálogo individual continua a funcionar;
 * 13. cancelar liberta a reserva; duplicado não cria segunda encomenda.
 *
 *   node kits_revenda.test.mjs ..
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
const LOJA_LDA = (await um(`SELECT id FROM public.lojas WHERE codigo='LDA-01'`)).id;

const REV = "66660000-0000-0000-0000-000000000001";
const REV_U = "66660000-0000-0000-0000-000000000002";
const CLI = "66660000-0000-0000-0000-000000000003";
const GER = "66660000-0000-0000-0000-000000000004";

const CAT = {
  clf: "66660000-0000-0000-0000-000000000201",
  clm: "66660000-0000-0000-0000-000000000202",
  exf: "66660000-0000-0000-0000-000000000203",
  sig: "66660000-0000-0000-0000-000000000204",
  cab: "66660000-0000-0000-0000-000000000205",
  pele: "66660000-0000-0000-0000-000000000206",
  perf: "66660000-0000-0000-0000-000000000207",
  mod: "66660000-0000-0000-0000-000000000208",
};

const P = {
  creme1: "66660000-0000-0000-0000-000000000301",
  creme2: "66660000-0000-0000-0000-000000000302",
  creme3: "66660000-0000-0000-0000-000000000303",
  cremeMaos: "66660000-0000-0000-0000-000000000304",
  classic1: "66660000-0000-0000-0000-000000000305",
  classic2: "66660000-0000-0000-0000-000000000306",
  classic3: "66660000-0000-0000-0000-000000000307",
  classicOff: "66660000-0000-0000-0000-000000000308",
  classicSemStock: "66660000-0000-0000-0000-000000000309",
  excl1: "66660000-0000-0000-0000-000000000310",
  excl2: "66660000-0000-0000-0000-000000000311",
  sig1: "66660000-0000-0000-0000-000000000312",
  sig2: "66660000-0000-0000-0000-000000000313",
  oc1: "66660000-0000-0000-0000-000000000314",
  oc2: "66660000-0000-0000-0000-000000000315",
  serum: "66660000-0000-0000-0000-000000000316",
  oe1: "66660000-0000-0000-0000-000000000317",
  oe2: "66660000-0000-0000-0000-000000000318",
  mini: "66660000-0000-0000-0000-000000000319",
};

await exec(`
  INSERT INTO auth.users (id) VALUES ('${REV}'),('${REV_U}'),('${CLI}'),('${GER}')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin) VALUES
    ('${REV}','reseller','Revendedora Kits','+244931222001','${LDA}',false),
    ('${REV_U}','reseller','Revendedor Kits Uíge','+244931222002','${LDA}',false),
    ('${CLI}','customer','Cliente Kits','+244921222003','${LDA}',false),
    ('${GER}','manager','Gestor Kits INUKA','+244930800698','${LDA}',true)
  ON CONFLICT (id) DO UPDATE SET
    role=EXCLUDED.role, full_name=EXCLUDED.full_name, phone=EXCLUDED.phone,
    provincia_id=EXCLUDED.provincia_id, is_national_admin=EXCLUDED.is_national_admin,
    is_active=true;

  INSERT INTO public.revendedores
    (user_id, tipo, nome, telefone, provincia_id, minimo_unidades, status)
  VALUES
    ('${REV}','pessoa','Revendedora Kits','+244931222001','${LDA}',10,'activo'),
    ('${REV_U}','pessoa','Revendedor Kits Uíge','+244931222002','${LDA}',10,'activo')
  ON CONFLICT (user_id) DO UPDATE SET status='activo', minimo_unidades=10, provincia_id='${LDA}';

  INSERT INTO public.categories (id, name, slug) VALUES
    ('${CAT.clf}','Classic Feminino','classic-feminino'),
    ('${CAT.clm}','Classic Masculino','classic-masculino'),
    ('${CAT.exf}','Exclusive Feminino','exclusive-feminino'),
    ('${CAT.sig}','Signature Feminino','signature-feminino'),
    ('${CAT.cab}','Cabelo','cabelo'),
    ('${CAT.pele}','Cuidado da Pele','cuidado-da-pele'),
    ('${CAT.perf}','Perfumaria Feminina','perfumaria-feminina'),
    ('${CAT.mod}','Modern Me','modern-me')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.products (id, sku, name, category_id, description, official_price, is_active, provincia_id) VALUES
    ('${P.creme1}','KIT-CREME-1','Creme LADY DELUXE','${CAT.pele}','Creme hidratante',13000,true,NULL),
    ('${P.creme2}','KIT-CREME-2','Creme PARADISE FOR HER','${CAT.perf}','Creme perfumado',15000,true,NULL),
    ('${P.creme3}','KIT-CREME-3','Creme VISION FOR HIM','${CAT.perf}','Creme perfumado',13000,true,NULL),
    ('${P.cremeMaos}','KIT-CREME-MAOS','Creme para Mãos e Cutículas','${CAT.pele}','Não é creme do kit',5000,true,NULL),
    ('${P.classic1}','KIT-CLASSIC-1','Perfume Classic Blue - 30ml','${CAT.clf}','Classic',20000,true,NULL),
    ('${P.classic2}','KIT-CLASSIC-2','Perfume Classic Fearless - 30ml','${CAT.clf}','Classic',22000,true,NULL),
    ('${P.classic3}','KIT-CLASSIC-3','Perfume Classic 1 Million - 30ml','${CAT.clm}','Classic',21000,true,NULL),
    ('${P.classicOff}','KIT-CLASSIC-OFF','Perfume Classic Inactivo - 30ml','${CAT.clf}','Inactivo',20000,false,NULL),
    ('${P.classicSemStock}','KIT-CLASSIC-SEM','Perfume Classic Sem Stock - 30ml','${CAT.clf}','Sem stock',20000,true,NULL),
    ('${P.excl1}','KIT-EXCL-1','Perfume Exclusive for HER - 50ml','${CAT.exf}','Exclusive',45000,true,NULL),
    ('${P.excl2}','KIT-EXCL-2','Perfume Exclusive Ke Nako - 50ml','${CAT.exf}','Exclusive',45000,true,NULL),
    ('${P.sig1}','KIT-SIG-1','Perfume Signature Feminino - 50ml','${CAT.sig}','Signature',60000,true,NULL),
    ('${P.sig2}','KIT-SIG-2','Perfume Signature Masculino - 50ml','${CAT.sig}','Signature',60000,true,NULL),
    ('${P.oc1}','KIT-OC-1','Mohlolo Infusão de Café Óleo para Crescimento Capilar - 50ml','${CAT.cab}','Óleo capilar',12000,true,NULL),
    ('${P.oc2}','KIT-OC-2','Óleo Capilar de Aloé - 50ml','${CAT.cab}','Óleo capilar',10000,true,NULL),
    ('${P.serum}','KIT-SERUM','Sérum Capilar Mohlolo - 50ml','${CAT.cab}','Sérum, não é óleo',15000,true,NULL),
    ('${P.oe1}','KIT-OE-1','Óleo Natural Reparador da Pele - 125ml','${CAT.pele}','Óleo reparador',11000,true,NULL),
    ('${P.oe2}','KIT-OE-2','Óleo de Estrias Puro - 100ml','${CAT.pele}','Óleo de estrias',11000,true,NULL),
    ('${P.mini}','KIT-MINI-1','Miniaturas','${CAT.mod}','Miniaturas',5000,true,NULL)
  ON CONFLICT (id) DO UPDATE SET is_active=EXCLUDED.is_active, name=EXCLUDED.name, category_id=EXCLUDED.category_id;

  INSERT INTO public.product_images (product_id, storage_path, url, sort_order, is_primary) VALUES
    ('${P.creme1}','kits/creme1.jpg','https://exemplo.test/kits/creme1.jpg',0,true),
    ('${P.classic1}','kits/classic1.jpg','https://exemplo.test/kits/classic1.jpg',0,true),
    ('${P.excl1}','kits/excl1.jpg','https://exemplo.test/kits/excl1.jpg',0,true),
    ('${P.sig1}','kits/sig1.jpg','https://exemplo.test/kits/sig1.jpg',0,true),
    ('${P.oc1}','kits/oc1.jpg','https://exemplo.test/kits/oc1.jpg',0,true),
    ('${P.oe1}','kits/oe1.jpg','https://exemplo.test/kits/oe1.jpg',0,true),
    ('${P.mini}','kits/mini.jpg','https://exemplo.test/kits/mini.jpg',0,true);

  INSERT INTO public.precos_revenda (product_id, preco) VALUES
    ('${P.creme1}',8500),('${P.creme2}',9000),('${P.creme3}',8500),
    ('${P.cremeMaos}',3000),
    ('${P.classic1}',12000),('${P.classic2}',13000),('${P.classic3}',12500),
    ('${P.classicOff}',12000),('${P.classicSemStock}',12000),
    ('${P.excl1}',25000),('${P.excl2}',25000),
    ('${P.oc1}',9000),('${P.oc2}',7500),('${P.serum}',11000),
    ('${P.oe1}',8000),('${P.oe2}',8000),
    ('${P.mini}',3500)
  ON CONFLICT (product_id) DO UPDATE SET preco=EXCLUDED.preco;

  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id) VALUES
    ('${P.creme1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.creme2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.creme3}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.cremeMaos}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classic1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classic2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classic3}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classicOff}',100,0,'${LDA}','${LOJA_LDA}'),
    ('${P.excl1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.excl2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.sig1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.sig2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.oc1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.oc2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.serum}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.oe1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.oe2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.mini}',30,0,'${LDA}','${LOJA_LDA}');

  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT, INSERT, UPDATE ON public.orders, public.order_items TO authenticated;
  GRANT SELECT ON public.profiles, public.revendedores, public.precos_revenda,
                 public.revenda_kits, public.revenda_kit_componentes,
                 public.order_status_history, public.notifications, public.audit_logs TO authenticated;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated;
`);

const KITS = [
  { slug: "small-partner", ordem: 1, nome: "SMALL PARTNER", total: 5, custo: 28656, rev: 45828, venda: 63000, lucroI: 17172, lucroR: 17172,
    comp: { creme: 1, classic: 2, miniaturas: 2 } },
  { slug: "starter-partner", ordem: 2, nome: "STARTER PARTNER", total: 7, custo: 53956, rev: 79978, venda: 106000, lucroI: 26022, lucroR: 26022,
    comp: { creme: 1, classic: 3, exclusive: 1, miniaturas: 2 } },
  { slug: "growth-partner", ordem: 3, nome: "GROWTH PARTNER", total: 9, custo: 65836, rev: 99918, venda: 134000, lucroI: 34082, lucroR: 34082,
    comp: { creme: 2, classic: 3, exclusive: 1, oleo_capilar: 1, miniaturas: 2 } },
  { slug: "medium-partner", ordem: 4, nome: "MEDIUM PARTNER", total: 12, custo: 79369, rev: 120686, venda: 162000, lucroI: 41317, lucroR: 41314,
    comp: { creme: 2, classic: 4, exclusive: 1, oleo_capilar: 1, miniaturas: 4 } },
  { slug: "large-partner", ordem: 5, nome: "LARGE PARTNER", total: 20, custo: 139082, rev: 210044, venda: 281000, lucroI: 70962, lucroR: 70956,
    comp: { creme: 4, classic: 6, exclusive: 2, oleo_capilar: 1, oleo_estrias: 1, miniaturas: 6 } },
  { slug: "junior-online-partner", ordem: 6, nome: "JUNIOR ONLINE PARTNER", total: 26, custo: 193263, rev: 292632, venda: 392000, lucroI: 99369, lucroR: 99368,
    comp: { creme: 4, classic: 8, exclusive: 2, signature: 1, oleo_capilar: 2, oleo_estrias: 1, miniaturas: 8 } },
  { slug: "senior-online-partner", ordem: 7, nome: "SENIOR ONLINE PARTNER", total: 41, custo: 323094, rev: 484048, venda: 645000, lucroI: 160954, lucroR: 160952,
    comp: { creme: 6, classic: 12, exclusive: 4, signature: 2, oleo_capilar: 3, oleo_estrias: 2, miniaturas: 12 } },
  { slug: "elite-online-partner", ordem: 8, nome: "ELITE ONLINE PARTNER", total: 50, custo: 412004, rev: 618502, venda: 825000, lucroI: 206498, lucroR: 206498,
    comp: { creme: 8, classic: 15, exclusive: 5, signature: 3, oleo_capilar: 4, oleo_estrias: 2, miniaturas: 13 } },
  { slug: "premium-online-partner", ordem: 9, nome: "PREMIUM ONLINE PARTNER", total: 60, custo: 510272, rev: 766636, venda: 1023000, lucroI: 256364, lucroR: 256364,
    comp: { creme: 10, classic: 18, exclusive: 6, signature: 4, oleo_capilar: 5, oleo_estrias: 3, miniaturas: 14 } },
];
const NOVOS = ["starter-partner", "growth-partner", "elite-online-partner", "premium-online-partner"];

const kitId = (slug) => um(`SELECT id FROM public.revenda_kits WHERE slug='${slug}'`).then((r) => r.id);
const reservado = async (pid) => num((await um(
  `SELECT COALESCE(SUM(reserved_quantity),0)::int n FROM public.inventory WHERE product_id='${pid}'`)).n);
const stockTotal = async (pid) => num((await um(
  `SELECT COALESCE(SUM(quantity),0)::int n FROM public.inventory WHERE product_id='${pid}'`)).n);
const nEncomendas = async () => num((await um(`SELECT count(*)::int n FROM public.orders`)).n);

const criarKit = (user, items, kid, extra = {}) => rpc(user, `SELECT public.place_order(
  '${j(items)}'::jsonb, '${extra.modo ?? "pickup"}', NULL, '+244931222001', NULL,
  '${extra.ref ?? crypto.randomUUID()}', NULL, NULL, NULL, NULL, NULL,
  '${extra.tipo ?? "revendedor"}', '${LOJA_LDA}', '${kid}') AS r`);
const criarNormal = (user, items, extra = {}) => rpc(user, `SELECT public.place_order(
  '${j(items)}'::jsonb, 'pickup', NULL, '+244931222001', NULL,
  '${extra.ref ?? crypto.randomUUID()}', NULL, NULL, NULL, NULL, NULL,
  '${extra.tipo ?? "revendedor"}', '${LOJA_LDA}') AS r`);

/* =================================================== 1. OS NOVE KITS */
console.log("\n--- 1. catálogo de kits: nove, pela ordem oficial ---");
const cat = await rpc(REV, `SELECT public.revenda_kits_catalogo() AS r`);
check("1. revendedor lê o catálogo de kits", Array.isArray(cat.ok), cat.erro);
check("1. são exactamente nove", cat.ok?.length === 9, String(cat.ok?.length));
KITS.forEach((k, i) => {
  const c = cat.ok?.[i] ?? {};
  check(`1. #${i + 1} ${k.nome} (ordem ${k.ordem})`, c.slug === k.slug && c.ordem === k.ordem && c.nome === k.nome, JSON.stringify({ slug: c.slug, ordem: c.ordem }));
  check(`1. ${k.slug}: ${k.total} unidades`, c.total_unidades === k.total, String(c.total_unidades));
  check(`1. ${k.slug}: preço revendedor ${k.rev} Kz`, num(c.preco_revendedor) === k.rev, String(c.preco_revendedor));
  check(`1. ${k.slug}: venda final ${k.venda} Kz`, num(c.venda_final) === k.venda, String(c.venda_final));
  check(`1. ${k.slug}: lucro do revendedor ${k.lucroR} Kz`, num(c.lucro_revendedor) === k.lucroR, String(c.lucro_revendedor));
  check(`1. ${k.slug}: lucro = venda - investimento`, num(c.venda_final) - num(c.preco_revendedor) === num(c.lucro_revendedor));
  check(`1. ${k.slug}: stock suficiente para o kit`, c.stock_ok === true, String(c.stock_ok));
});
const catTxt = JSON.stringify(cat.ok ?? []);
check("1. revendedor NÃO vê custo INUKA", !/custo_inukha|lucro_inukha|margem_inukha/.test(catTxt));
check("1. cliente não lê o catálogo de kits", /reservado a revendedores/i.test((await rpc(CLI, `SELECT public.revenda_kits_catalogo() AS r`)).erro ?? ""));
const semSessao = await asUser("00000000-0000-0000-0000-000000000000", async () => {
  try { return { ok: (await q(`SELECT public.revenda_kits_catalogo() AS r`))[0]?.r }; }
  catch (e) { return { erro: e.message }; }
});
check("1. sem sessão não lê o catálogo de kits", /reservado a revendedores|É necessário/i.test(semSessao.erro ?? ""), semSessao.erro);

/* ============================================ 2. COMPOSIÇÃO EXACTA */
console.log("\n--- 2. composição exacta de cada kit ---");
KITS.forEach((k, i) => {
  const c = cat.ok?.[i] ?? {};
  const comp = Object.fromEntries((c.componentes ?? []).map((x) => [x.categoria, x.quantidade]));
  const soma = (c.componentes ?? []).reduce((s, x) => s + x.quantidade, 0);
  check(`2. ${k.slug}: composição oficial`, JSON.stringify(comp) === JSON.stringify(k.comp), JSON.stringify(comp));
  check(`2. ${k.slug}: soma das categorias = total de unidades`, soma === k.total, String(soma));
  check(`2. ${k.slug}: tem imagens reais`, Array.isArray(c.imagens) && c.imagens.length > 0, String(c.imagens?.length));
});

/* ================================== 3. TABELA DE CUSTOS SÓ PARA A GESTÃO */
console.log("\n--- 3. custos internos: só a gestão ---");
const revVe = await asUser(REV, () => q(`SELECT * FROM public.revenda_kits`));
check("3. revendedor não lê a tabela revenda_kits (RLS)", revVe.length === 0, `linhas=${revVe.length}`);
const gerVe = await asUser(GER, () => q(`SELECT * FROM public.revenda_kits`));
check("3. gestor lê os nove kits com custos", gerVe.length === 9, `linhas=${gerVe.length}`);
const gestRev = await rpc(REV, `SELECT public.gestao_kits_revenda() AS r`);
check("3. revendedor não chama a gestão dos kits", /Só a gestão/i.test(gestRev.erro ?? ""), gestRev.erro);
const gest = await rpc(GER, `SELECT public.gestao_kits_revenda() AS r`);
check("3. gestor lê a gestão dos kits", Array.isArray(gest.ok?.kits) && gest.ok.kits.length === 9, gest.erro);
KITS.forEach((k, i) => {
  const g = gest.ok?.kits?.[i] ?? {};
  check(`3. ${k.slug}: custo INUKA ${k.custo} Kz`, num(g.custo_inukha) === k.custo, String(g.custo_inukha));
  check(`3. ${k.slug}: lucro INUKA ${k.lucroI} Kz`, num(g.lucro_inukha) === k.lucroI, String(g.lucro_inukha));
  check(`3. ${k.slug}: lucro INUKA = preço revendedor - custo`, num(g.preco_revendedor) - num(g.custo_inukha) === num(g.lucro_inukha));
  check(`3. ${k.slug}: margem INUKA = lucro / preço revendedor`, Math.abs(num(g.margem_inukha_pct) - Math.round(1000 * k.lucroI / k.rev) / 10) < 0.11, String(g.margem_inukha_pct));
  check(`3. ${k.slug}: margem revendedor = lucro / investimento`, Math.abs(num(g.margem_revendedor_pct) - Math.round(1000 * k.lucroR / k.rev) / 10) < 0.11, String(g.margem_revendedor_pct));
  check(`3. ${k.slug}: montagem por categoria`, Array.isArray(g.montagem) && g.montagem.length === Object.keys(k.comp).length, String(g.montagem?.length));
  check(`3. ${k.slug}: kits montáveis é número >= 0`, typeof g.kits_montaveis === "number" && g.kits_montaveis >= 0, String(g.kits_montaveis));
});
const montSmall = (gest.ok?.kits?.[0]?.montagem ?? []).map((m) => `${m.categoria}:${m.necessario_por_kit}/${m.stock_disponivel}/${m.referencias_disponiveis}/${m.kits_possiveis}`);
check("3. montagem SMALL: 1 creme de 3 refs, 2 classic de 3 refs, 2 mini de 1 ref",
  montSmall.join("|") === "creme:1/90/3/90|classic:2/90/3/45|miniaturas:2/30/1/15", montSmall.join("|"));
check("3. kits montáveis do SMALL limitado pelas miniaturas (30/2 = 15)", gest.ok?.kits?.[0]?.kits_montaveis === 15, String(gest.ok?.kits?.[0]?.kits_montaveis));

/* ============================================ 4. REGRAS DE CATEGORIA */
console.log("\n--- 4. cada produto real cai na categoria certa ---");
const regras = [
  [P.creme1, "creme"], [P.creme2, "creme"], [P.creme3, "creme"], [P.cremeMaos, null],
  [P.classic1, "classic"], [P.classic2, "classic"], [P.classic3, "classic"], [P.classicOff, "classic"], [P.classicSemStock, "classic"],
  [P.excl1, "exclusive"], [P.excl2, "exclusive"],
  [P.sig1, "signature"], [P.sig2, "signature"],
  [P.oc1, "oleo_capilar"], [P.oc2, "oleo_capilar"], [P.serum, null],
  [P.oe1, "oleo_estrias"], [P.oe2, "oleo_estrias"],
  [P.mini, "miniaturas"],
];
for (const [pid, esperado] of regras) {
  const r = (await um(`SELECT public.revenda_kit_categoria_do_produto('${pid}') AS c`)).c;
  check(`4. ${pid.slice(-3)} → ${esperado}`, (r ?? null) === esperado, String(r));
}
const poolClassic = await q(`SELECT product_id FROM public.revenda_kit_produtos('classic')`);
const poolIds = poolClassic.map((r) => r.product_id);
check("4. pool classic só tem activos com stock", poolIds.length === 3 && !poolIds.includes(P.classicOff) && !poolIds.includes(P.classicSemStock), `n=${poolIds.length}`);
const poolCreme = (await q(`SELECT product_id FROM public.revenda_kit_produtos('creme')`)).map((r) => r.product_id);
check("4. pool creme não inclui o creme de mãos", poolCreme.length === 3 && !poolCreme.includes(P.cremeMaos), `n=${poolCreme.length}`);
const poolCab = (await q(`SELECT product_id FROM public.revenda_kit_produtos('oleo_capilar')`)).map((r) => r.product_id);
check("4. pool óleo capilar não inclui o sérum", poolCab.length === 2 && !poolCab.includes(P.serum), `n=${poolCab.length}`);
const poolEstrias = (await q(`SELECT product_id FROM public.revenda_kit_produtos('oleo_estrias')`)).map((r) => r.product_id);
check("4. pool óleo de estrias tem o reparador e o de estrias", poolEstrias.length === 2 && poolEstrias.includes(P.oe1) && poolEstrias.includes(P.oe2), `n=${poolEstrias.length}`);

/* ===================================== 5. SELECÇÃO ALEATÓRIA CORRECTA */
console.log("\n--- 5. selecção: categorias certas, sem repetir enquanto há alternativas ---");
const smallId = await kitId("small-partner");
const mediumId = await kitId("medium-partner");
const largeId = await kitId("large-partner");
const juniorId = await kitId("junior-online-partner");
const seniorId = await kitId("senior-online-partner");

const agrupar = (itens) => {
  const g = {};
  for (const it of itens) (g[it.categoria_kit] ??= []).push(it);
  return g;
};
const validarSeleccao = (k, res) => {
  const itens = res?.itens ?? [];
  const g = agrupar(itens);
  const totalU = itens.reduce((n, it) => n + it.quantidade, 0);
  const esperado = Object.keys(k.comp).sort().join(",");
  const obtido = Object.keys(g).sort().join(",");
  return {
    totalOk: totalU === k.total,
    catsOk: esperado === obtido,
    qtdOk: Object.keys(k.comp).every((c) => g[c]?.reduce((n, it) => n + it.quantidade, 0) === k.comp[c]),
    semDuplicados: itens.length === new Set(itens.map((it) => it.product_id)).size,
    semCruzadas: itens.every((it) => it.categoria_kit === k.comp[it.categoria_kit] ? true : it.categoria_kit in k.comp),
    totalU,
  };
};

for (const k of KITS) {
  const id = await kitId(k.slug);
  const s = await rpc(REV, `SELECT public.revenda_kit_selecionar('${id}') AS r`);
  check(`5. ${k.slug}: selecção ok`, s.ok?.ok === true && s.ok?.kit_slug === k.slug, s.erro ?? JSON.stringify(s.ok?.faltas));
  const v = validarSeleccao(k, s.ok);
  check(`5. ${k.slug}: ${k.total} unidades seleccionadas`, v.totalOk, String(v.totalU));
  check(`5. ${k.slug}: só categorias do kit`, v.catsOk && v.qtdOk, JSON.stringify(agrupar(s.ok?.itens ?? [])));
  check(`5. ${k.slug}: cada referência aparece numa só linha`, v.semDuplicados);
  check(`5. ${k.slug}: preço do kit não muda com as referências`, num(s.ok?.preco_revendedor) === k.rev);
  const prodsUsados = (s.ok?.itens ?? []).map((it) => it.product_id);
  check(`5. ${k.slug}: nunca escolhe inactivo nem sem stock`, !prodsUsados.includes(P.classicOff) && !prodsUsados.includes(P.classicSemStock) && !prodsUsados.includes(P.cremeMaos) && !prodsUsados.includes(P.serum));
  check(`5. ${k.slug}: nunca acima do stock disponível`, (s.ok?.itens ?? []).every((it) => it.quantidade <= it.stock_disponivel));
}

// Sem repetir enquanto há alternativas: MEDIUM pede 4 classic a 3 referências → 2,1,1.
const med = await rpc(REV, `SELECT public.revenda_kit_selecionar('${mediumId}') AS r`);
const medClassic = (med.ok?.itens ?? []).filter((it) => it.categoria_kit === "classic");
check("5. MEDIUM: 4 classic em 3 referências distintas", medClassic.length === 3 && medClassic.every((it) => it.quantidade === 1 || it.quantidade === 2), JSON.stringify(medClassic.map((x) => x.quantidade)));
check("5. MEDIUM: só uma referência repetida (2+1+1)", medClassic.map((x) => x.quantidade).sort().join(",") === "1,1,2", medClassic.map((x) => x.quantidade).sort().join(","));
const medCreme = (med.ok?.itens ?? []).filter((it) => it.categoria_kit === "creme");
check("5. MEDIUM: 2 cremes em 2 referências distintas", medCreme.length === 2 && medCreme.every((it) => it.quantidade === 1), JSON.stringify(medCreme.map((x) => x.quantidade)));
const medMini = (med.ok?.itens ?? []).filter((it) => it.categoria_kit === "miniaturas");
check("5. MEDIUM: 4 miniaturas na única referência existente", medMini.length === 1 && medMini[0].quantidade === 4, JSON.stringify(medMini.map((x) => x.quantidade)));
const medSig = (med.ok?.itens ?? []).filter((it) => it.categoria_kit === "signature");
check("5. MEDIUM: não traz categorias fora do kit (signature/estrias)", medSig.length === 0);

// SENIOR: 41 unidades, várias repetições dentro do stock.
const sen = await rpc(REV, `SELECT public.revenda_kit_selecionar('${seniorId}') AS r`);
const senItens = sen.ok?.itens ?? [];
const senG = agrupar(senItens);
check("5. SENIOR: 41 unidades em 7 categorias", senItens.reduce((n, it) => n + it.quantidade, 0) === 41 && Object.keys(senG).length === 7);
check("5. SENIOR: 12 classic em 3 refs (4+4+4)", senG.classic?.length === 3 && senG.classic.every((it) => it.quantidade === 4), JSON.stringify(senG.classic?.map((x) => x.quantidade)));
check("5. SENIOR: 6 cremes em 3 refs (2+2+2)", senG.creme?.length === 3 && senG.creme.every((it) => it.quantidade === 2), JSON.stringify(senG.creme?.map((x) => x.quantidade)));
check("5. SENIOR: 2 signature em 2 refs (sem preço de revenda escrito, mas reais)", senG.signature?.length === 2 && senG.signature.every((it) => it.quantidade === 1), JSON.stringify(senG.signature?.map((x) => [x.nome, x.quantidade])));
check("5. SENIOR: 3 óleos capilares em 2 refs (2+1)", senG.oleo_capilar?.length === 2 && senG.oleo_capilar.map((x) => x.quantidade).sort().join(",") === "1,2", JSON.stringify(senG.oleo_capilar?.map((x) => x.quantidade)));
check("5. SENIOR: 2 óleos de estrias em 2 refs", senG.oleo_estrias?.length === 2 && senG.oleo_estrias.every((it) => it.quantidade === 1));

// Aleatoriedade: em 15 selecções do SMALL, as duplas de classic variam.
const combos = new Set();
for (let i = 0; i < 15; i++) {
  const s = await rpc(REV, `SELECT public.revenda_kit_selecionar('${smallId}') AS r`);
  const ids = (s.ok?.itens ?? []).filter((it) => it.categoria_kit === "classic").map((it) => it.product_id).sort().join("+");
  combos.add(ids);
}
check("5. SMALL: referências escolhidas ao acaso (não é sempre a mesma dupla)", combos.size >= 2, `combinações=${combos.size}`);

const selCli = await rpc(CLI, `SELECT public.revenda_kit_selecionar('${smallId}') AS r`);
check("5. cliente não selecciona kits", /reservada a revendedores/i.test(selCli.erro ?? ""), selCli.erro);
const selInact = await rpc(REV, `SELECT public.revenda_kit_selecionar('66660000-0000-0000-0000-00000000ffff') AS r`);
check("5. kit inexistente é recusado", /inexistente ou indisponível/i.test(selInact.erro ?? ""), selInact.erro);

/* ================================= 6. STOCK INSUFICIENTE E RESPEITO AO STOCK */
console.log("\n--- 6. stock: insuficiente diz o que falta; nunca acima do disponível ---");
const stockMiniAntes = await stockTotal(P.mini);
await exec(`UPDATE public.inventory SET quantity = 0 WHERE product_id='${P.mini}'`);
const semMini = await rpc(REV, `SELECT public.revenda_kit_selecionar('${smallId}') AS r`);
check("6. sem miniaturas: não deixa seleccionar", semMini.ok?.ok === false, JSON.stringify(semMini.ok?.ok));
const faltaMini = (semMini.ok?.faltas ?? [])[0] ?? {};
check("6. diz a categoria em falta", faltaMini.categoria === "miniaturas" && faltaMini.rotulo_plural === "Miniaturas", JSON.stringify(faltaMini));
check("6. diz quantas faltam (2 pedidas, 0 disponíveis)", faltaMini.quantidade_pedida === 2 && faltaMini.quantidade_disponivel === 0 && faltaMini.em_falta === 2, JSON.stringify(faltaMini));
check("6. sem stock suficiente não devolve itens", (semMini.ok?.itens ?? []).length === 0);
const catSemMini = await rpc(REV, `SELECT public.revenda_kits_catalogo() AS r`);
check("6. catálogo marca os kits sem stock quando falta uma categoria obrigatória",
  catSemMini.ok?.[0]?.stock_ok === false && catSemMini.ok?.every((k) => k.stock_ok === false),
  JSON.stringify(catSemMini.ok?.map((k) => [k.slug, k.stock_ok])));

await exec(`UPDATE public.inventory SET quantity = 1 WHERE product_id='${P.mini}'`);
const umMini = await rpc(REV, `SELECT public.revenda_kit_selecionar('${smallId}') AS r`);
const faltaParcial = (umMini.ok?.faltas ?? [])[0] ?? {};
check("6. com 1 miniatura: falta 1 de 2", umMini.ok?.ok === false && faltaParcial.quantidade_disponivel === 1 && faltaParcial.em_falta === 1, JSON.stringify(faltaParcial));
await exec(`UPDATE public.inventory SET quantity = ${stockMiniAntes} WHERE product_id='${P.mini}'`);

// Referência com stock 1 não pode ser escolhida duas vezes se houver outra via.
await exec(`UPDATE public.inventory SET quantity = 1 WHERE product_id IN ('${P.classic2}','${P.classic3}')`);
const medStock = await rpc(REV, `SELECT public.revenda_kit_selecionar('${mediumId}') AS r`);
const medStockClassic = (medStock.ok?.itens ?? []).filter((it) => it.categoria_kit === "classic");
const qtdPorProduto = Object.fromEntries(medStockClassic.map((it) => [it.product_id, it.quantidade]));
check("6. classic com stock 1 não repete: 2+1+1",
  medStock.ok?.ok === true && qtdPorProduto[P.classic1] === 2 && qtdPorProduto[P.classic2] === 1 && qtdPorProduto[P.classic3] === 1,
  JSON.stringify(qtdPorProduto));
await exec(`UPDATE public.inventory SET quantity = 30 WHERE product_id IN ('${P.classic2}','${P.classic3}')`);

// Stock total menor do que o kit: MEDIUM precisa de 4 classic; com 3 no total não há.
await exec(`UPDATE public.inventory SET quantity = 0 WHERE product_id='${P.classic3}'`);
await exec(`UPDATE public.inventory SET quantity = 1 WHERE product_id IN ('${P.classic1}','${P.classic2}')`);
const medSemClassic = await rpc(REV, `SELECT public.revenda_kit_selecionar('${mediumId}') AS r`);
const faltaClassic = (medSemClassic.ok?.faltas ?? []).find((f) => f.categoria === "classic") ?? {};
check("6. MEDIUM sem stock de classic: faltam 2 (pede 4, há 2)", medSemClassic.ok?.ok === false && faltaClassic.em_falta === 2 && faltaClassic.quantidade_disponivel === 2, JSON.stringify(faltaClassic));
await exec(`UPDATE public.inventory SET quantity = 30 WHERE product_id IN ('${P.classic1}','${P.classic2}','${P.classic3}')`);

/* ============================== 7. ENCOMENDA DO KIT: PREÇO FIXO E RESERVA */
console.log("\n--- 7. encomenda do kit: preço fixo, composição validada, reserva ---");
const selSmall = await rpc(REV, `SELECT public.revenda_kit_selecionar('${smallId}') AS r`);
const itensSmall = (selSmall.ok?.itens ?? []).map((it) => ({ product_id: it.product_id, quantity: it.quantidade }));
const resSmallAntes = {};
for (const it of itensSmall) resSmallAntes[it.product_id] = await reservado(it.product_id);
const stockSmallAntes = {};
for (const it of itensSmall) stockSmallAntes[it.product_id] = await stockTotal(it.product_id);

const oKit = await criarKit(REV, itensSmall, smallId);
check("7. encomenda do kit criada (5 unidades < mínimo 10, mas é kit)", !!oKit.ok?.order_id, oKit.erro ?? JSON.stringify(oKit.ok));
const OK = await um(`SELECT * FROM public.orders WHERE id='${oKit.ok?.order_id}'`);
check("7. total = preço fixo do kit (45.828 Kz)", num(OK.total_amount) === 45828, String(OK.total_amount));
check("7. identificada como KIT DE REVENDA", OK.kit_id === smallId && OK.kit_nome === "SMALL PARTNER" && OK.kit_slug === "small-partner", `${OK.kit_id}/${OK.kit_nome}`);
check("7. tipo_conta = revendedor", OK.tipo_conta === "revendedor", String(OK.tipo_conta));
check("7. resposta da RPC traz o kit", oKit.ok?.kit_id === smallId && oKit.ok?.kit_nome === "SMALL PARTNER" && num(oKit.ok?.total) === 45828);

const oItens = await q(`SELECT oi.*, p.name FROM public.order_items oi JOIN public.products p ON p.id=oi.product_id WHERE oi.order_id='${OK.id}' ORDER BY oi.kit_categoria, p.name`);
const somaTotal = oItens.reduce((s, r) => s + num(r.total_price), 0);
const somaQtd = oItens.reduce((s, r) => s + r.quantity, 0);
check("7. linhas da encomenda = referências seleccionadas", oItens.length === itensSmall.length, `${oItens.length}/${itensSmall.length}`);
check("7. soma das quantidades = 5", somaQtd === 5, String(somaQtd));
check("7. soma dos totais das linhas = 45.828 Kz (arredondamento fecha)", Math.abs(somaTotal - 45828) < 0.005, String(somaTotal));
check("7. todas as linhas têm categoria do kit", oItens.every((r) => !!r.kit_categoria), JSON.stringify(oItens.map((r) => r.kit_categoria)));
const porCat = {};
for (const r of oItens) porCat[r.kit_categoria] = (porCat[r.kit_categoria] ?? 0) + r.quantity;
check("7. 1 creme, 2 classic, 2 miniaturas na encomenda",
  JSON.stringify(Object.keys(porCat).sort().map((c) => [c, porCat[c]])) === JSON.stringify([["classic", 2], ["creme", 1], ["miniaturas", 2]]),
  JSON.stringify(porCat));
check("7. cada linha tem preço positivo", oItens.every((r) => num(r.total_price) > 0 && num(r.unit_price) > 0));

const histKit = await um(`SELECT notes, detalhe FROM public.order_status_history WHERE order_id='${OK.id}' ORDER BY created_at LIMIT 1`);
check("7. histórico: preco_base = kit_revenda", histKit.detalhe?.preco_base === "kit_revenda", JSON.stringify(histKit.detalhe));
check("7. histórico: kit_id, kit_nome e kit_slug", histKit.detalhe?.kit_id === smallId && histKit.detalhe?.kit_nome === "SMALL PARTNER" && histKit.detalhe?.kit_slug === "small-partner");
check("7. histórico: nota de kit", /kit de revenda/i.test(histKit.notes ?? ""), histKit.notes);

for (const it of itensSmall) {
  check(`7. stock reservado +${it.quantity} (sem baixar quantity)`, (await reservado(it.product_id)) === resSmallAntes[it.product_id] + it.quantity && (await stockTotal(it.product_id)) === stockSmallAntes[it.product_id]);
}
const movsKit = await q(`SELECT * FROM public.inventory_movements WHERE reference='${OK.reference}' AND type='reservation'`);
check("7. movimentos de reserva ligados à referência da encomenda", movsKit.length >= 1 && movsKit.reduce((s, m) => s + m.quantity, 0) === 5, `n=${movsKit.length}`);

/* ============================== 8. COMPOSIÇÃO ERRADA É RECUSADA */
console.log("\n--- 8. composição errada, produto fora do kit ou repetido: recusado ---");
const nAntes = await nEncomendas();
const resAntes = await reservado(P.creme1);
const tentar = async (nome, items, kid = smallId) => {
  const r = await criarKit(REV, items, kid);
  check(`8. ${nome}`, !!r.erro && (await nEncomendas()) === nAntes, r.erro ?? "SEM ERRO");
  return r;
};
await tentar("unidades a menos", [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 2 },
  { product_id: P.mini, quantity: 1 },
]);
await tentar("unidades a mais", [
  { product_id: P.creme1, quantity: 2 },
  { product_id: P.classic1, quantity: 2 },
  { product_id: P.classic2, quantity: 2 },
  { product_id: P.mini, quantity: 2 },
]);
const rCat = await tentar("5 unidades mas categoria errada (3 classic, 1 mini)", [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.classic2, quantity: 1 },
  { product_id: P.classic3, quantity: 1 },
  { product_id: P.mini, quantity: 1 },
]);
check("8. erro diz qual a categoria errada", /Perfume[s]? Classic/i.test(rCat.erro ?? ""), rCat.erro);
const rFora = await tentar("produto de categoria que o kit não tem (exclusive no SMALL)", [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.classic2, quantity: 1 },
  { product_id: P.excl1, quantity: 1 },
  { product_id: P.mini, quantity: 1 },
]);
check("8. erro diz que o produto não pertence ao kit", /não pertence à composição/i.test(rFora.erro ?? ""), rFora.erro);
const rRep = await tentar("produto repetido em linhas diferentes", [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
]);
check("8. erro de produto repetido", /repetidos/i.test(rRep.erro ?? ""), rRep.erro);
const rCremeMaos = await tentar("creme de mãos (não é creme do kit) não entra", [
  { product_id: P.cremeMaos, quantity: 1 },
  { product_id: P.classic1, quantity: 2 },
  { product_id: P.mini, quantity: 2 },
]);
check("8. creme de mãos recusado como creme", /não pertence à composição/i.test(rCremeMaos.erro ?? ""), rCremeMaos.erro);
check("8. nenhuma tentativa falhada reservou stock", (await reservado(P.creme1)) === resAntes);

// Stock insuficiente no momento de confirmar: não deixa reservar acima do stock.
await exec(`UPDATE public.inventory SET quantity = reserved_quantity WHERE product_id='${P.mini}'`);
const rSemStock = await criarKit(REV, itensSmall, smallId);
check("8. stock insuficiente na confirmação: encomenda recusada", /Stock insuficiente/i.test(rSemStock.erro ?? ""), rSemStock.erro);
check("8. encomenda falhada não fica na tabela", (await nEncomendas()) === nAntes);
await exec(`UPDATE public.inventory SET quantity = 30 WHERE product_id='${P.mini}'`);

// Cliente não pode encomendar kit; revendedor inactivo também não.
const rCli = await criarKit(CLI, itensSmall, smallId, { tipo: "cliente" });
check("8. cliente não encomenda kit", /Só revendedores podem encomendar kits/i.test(rCli.erro ?? ""), rCli.erro);
const rCli2 = await rpc(CLI, `SELECT public.place_order('${j(itensSmall)}'::jsonb, 'pickup', NULL, NULL, NULL, '${crypto.randomUUID()}', NULL, NULL, NULL, NULL, NULL, 'revendedor', '${LOJA_LDA}', '${smallId}') AS r`);
check("8. cliente não se faz passar por revendedor para pedir kit", !!rCli2.erro, rCli2.erro);
await exec(`UPDATE public.revendedores SET status='suspenso' WHERE user_id='${REV_U}'`);
const rSusp = await criarKit(REV_U, itensSmall, smallId);
check("8. revendedor suspenso não encomenda kit", /não está activa/i.test(rSusp.erro ?? ""), rSusp.erro);
await exec(`UPDATE public.revendedores SET status='activo' WHERE user_id='${REV_U}'`);

/* ============================== 9. PREÇO FIXO INDEPENDENTE DAS REFERÊNCIAS */
console.log("\n--- 9. o mesmo kit, outras referências: o preço é o mesmo ---");
const kitA = await criarKit(REV, [
  { product_id: P.creme1, quantity: 2 },
  { product_id: P.classic1, quantity: 2 }, { product_id: P.classic2, quantity: 1 }, { product_id: P.classic3, quantity: 1 },
  { product_id: P.excl1, quantity: 1 },
  { product_id: P.oc1, quantity: 1 },
  { product_id: P.mini, quantity: 4 },
], mediumId);
const kitB = await criarKit(REV, [
  { product_id: P.creme2, quantity: 1 }, { product_id: P.creme3, quantity: 1 },
  { product_id: P.classic1, quantity: 1 }, { product_id: P.classic2, quantity: 2 }, { product_id: P.classic3, quantity: 1 },
  { product_id: P.excl2, quantity: 1 },
  { product_id: P.oc2, quantity: 1 },
  { product_id: P.mini, quantity: 4 },
], mediumId);
check("9. MEDIUM com referências diferentes: criado", !!kitA.ok?.order_id && !!kitB.ok?.order_id, kitA.erro ?? kitB.erro);
for (const [rot, r] of [["A", kitA], ["B", kitB]]) {
  const tot = num((await um(`SELECT total_amount FROM public.orders WHERE id='${r.ok.order_id}'`)).total_amount);
  const soma = num((await um(`SELECT SUM(total_price) s FROM public.order_items WHERE order_id='${r.ok.order_id}'`)).s);
  check(`9. MEDIUM ${rot}: total = 120.686 Kz`, tot === 120686, String(tot));
  check(`9. MEDIUM ${rot}: linhas somam exactamente o total`, Math.abs(soma - 120686) < 0.005, String(soma));
}
const totalSeniorAntes = await reservado(P.sig1);
const selSenior = await rpc(REV, `SELECT public.revenda_kit_selecionar('${seniorId}') AS r`);
const itensSenior = (selSenior.ok?.itens ?? []).map((it) => ({ product_id: it.product_id, quantity: it.quantidade }));
const oSenior = await criarKit(REV, itensSenior, seniorId);
check("9. SENIOR criado", !!oSenior.ok?.order_id, oSenior.erro);
const senTot = num((await um(`SELECT total_amount FROM public.orders WHERE id='${oSenior.ok?.order_id}'`)).total_amount);
const senSoma = num((await um(`SELECT SUM(total_price) s FROM public.order_items WHERE order_id='${oSenior.ok?.order_id}'`)).s);
const senLinhas = num((await um(`SELECT count(*)::int n FROM public.order_items WHERE order_id='${oSenior.ok?.order_id}'`)).n);
const senQtd = num((await um(`SELECT SUM(quantity)::int n FROM public.order_items WHERE order_id='${oSenior.ok?.order_id}'`)).n);
check("9. SENIOR: 41 unidades, total = 484.048 Kz", senQtd === 41 && senTot === 484048, `${senQtd}/${senTot}`);
check("9. SENIOR: linhas somam exactamente o total", Math.abs(senSoma - 484048) < 0.005, String(senSoma));
check("9. SENIOR: inclui Signature sem preço escrito (peso pela tabela de loja)", (await reservado(P.sig1)) === totalSeniorAntes + 1 || (await reservado(P.sig2)) === 1, `linhas=${senLinhas}`);
const senItensDb = await q(`SELECT kit_categoria, SUM(quantity)::int q FROM public.order_items WHERE order_id='${oSenior.ok?.order_id}' GROUP BY kit_categoria`);
const senMap = Object.fromEntries(senItensDb.map((r) => [r.kit_categoria, r.q]));
const senComp = KITS.find((k) => k.slug === "senior-online-partner").comp;
check("9. SENIOR: composição gravada na encomenda",
  JSON.stringify(Object.keys(senMap).sort().map((c) => [c, senMap[c]])) === JSON.stringify(Object.keys(senComp).sort().map((c) => [c, senComp[c]])),
  JSON.stringify(senMap));

/* ============================== 10. DUPLICADO NÃO CRIA OUTRA ENCOMENDA */
console.log("\n--- 10. repetir o pedido (client_ref) não duplica nada ---");
const refDup = crypto.randomUUID();
const selDup = await rpc(REV, `SELECT public.revenda_kit_selecionar('${smallId}') AS r`);
const itensDup = (selDup.ok?.itens ?? []).map((it) => ({ product_id: it.product_id, quantity: it.quantidade }));
const nAntesDup = await nEncomendas();
const resAntesDup = await reservado(itensDup[0].product_id);
const d1 = await criarKit(REV, itensDup, smallId, { ref: refDup });
const d2 = await criarKit(REV, itensDup, smallId, { ref: refDup });
check("10. primeira cria", !!d1.ok?.order_id && d1.ok?.duplicated === false, d1.erro);
check("10. segunda devolve a mesma encomenda", d2.ok?.duplicated === true && d2.ok?.order_id === d1.ok?.order_id, JSON.stringify(d2.ok));
check("10. não cria segunda encomenda", (await nEncomendas()) === nAntesDup + 1, String(await nEncomendas()));
check("10. não reserva stock duas vezes", (await reservado(itensDup[0].product_id)) === resAntesDup + itensDup[0].quantity);
check("10. resposta duplicada mantém o kit", d2.ok?.kit_id === smallId && d2.ok?.kit_nome === "SMALL PARTNER");

/* ============================== 11. CANCELAR LIBERTA A RESERVA */
console.log("\n--- 11. cancelar liberta a reserva (fluxo existente) ---");
const resAntesCanc = {};
for (const it of itensSmall) resAntesCanc[it.product_id] = await reservado(it.product_id);
const canc = await rpc(GER, `SELECT public.update_order_status('${OK.id}', 'cancelled'::public.order_status) AS r`);
check("11. gestão cancela a encomenda do kit", canc.ok?.changed === true, canc.erro ?? JSON.stringify(canc.ok));
for (const it of itensSmall) {
  check(`11. reserva libertada (${it.quantity})`, (await reservado(it.product_id)) === resAntesCanc[it.product_id] - it.quantity);
}
const movRel = await q(`SELECT * FROM public.inventory_movements WHERE reference='${OK.reference}' AND type='release'`);
check("11. movimento de libertação ligado à encomenda", movRel.length >= 1 && movRel.reduce((s, m) => s + Math.abs(m.quantity), 0) === 5, `n=${movRel.length}`);
check("11. stock físico nunca foi baixado", (await stockTotal(P.mini)) === stockSmallAntes[P.mini] || (await stockTotal(P.mini)) === 30);

/* ============================== 12. GESTÃO: VENDAS, ENCOMENDAS E MONTAGEM */
console.log("\n--- 12. gestão vê vendas, referências por encomenda e stock de montagem ---");
const gest2 = await rpc(GER, `SELECT public.gestao_kits_revenda() AS r`);
const gSmall = gest2.ok?.kits?.find((k) => k.slug === "small-partner") ?? {};
const gMedium = gest2.ok?.kits?.find((k) => k.slug === "medium-partner") ?? {};
const gSenior = gest2.ok?.kits?.find((k) => k.slug === "senior-online-partner") ?? {};
check("12. SMALL: vendidos conta as encomendas não canceladas (1: o duplicado; o cancelado não conta)", gSmall.vendidos === 1, String(gSmall.vendidos));
check("12. SMALL: histórico tem as 2 encomendas (cancelada + activa) com referência e estado", (gSmall.encomendas ?? []).length === 2 && gSmall.encomendas.every((e) => e.reference && e.status) && gSmall.encomendas.some((e) => e.status === "cancelled"), JSON.stringify((gSmall.encomendas ?? []).map((e) => [e.reference, e.status])));
const encSmall = (gSmall.encomendas ?? [])[0] ?? {};
check("12. SMALL: revendedor identificado na encomenda", encSmall.revendedor === "Revendedora Kits", String(encSmall.revendedor));
check("12. SMALL: itens da encomenda com referência, quantidade e total", (encSmall.itens ?? []).length > 0 && encSmall.itens.every((it) => it.nome && it.sku && it.quantidade > 0 && num(it.total_price) > 0 && it.categoria_kit && it.categoria_rotulo), JSON.stringify((encSmall.itens ?? []).map((it) => [it.nome, it.quantidade, it.categoria_rotulo])));
check("12. SMALL: itens mostram o estado (cancelada / activa)", new Set((gSmall.encomendas ?? []).map((e) => e.status)).size >= 1);
check("12. MEDIUM: 2 encomendas vendidas", gMedium.vendidos === 2, String(gMedium.vendidos));
check("12. SENIOR: 1 encomenda vendida", gSenior.vendidos === 1, String(gSenior.vendidos));
const encSen = (gSenior.encomendas ?? [])[0] ?? {};
const encSenCats = new Set((encSen.itens ?? []).map((it) => it.categoria_kit));
check("12. SENIOR: referências das 7 categorias ligadas à encomenda", encSenCats.size === 7, [...encSenCats].join(","));
check("12. totais gerais: 9 kits e 4 vendas não canceladas", gest2.ok?.totais?.kits === 9 && gest2.ok?.totais?.vendidos === 4, JSON.stringify(gest2.ok?.totais));
check("12. valor vendido = soma dos kits não cancelados (45.828 + 120.686×2 + 484.048 = 771.248)",
  num(gest2.ok?.totais?.valor_vendido) === 45828 + 120686 * 2 + 484048, String(gest2.ok?.totais?.valor_vendido));

// Stock de montagem desce com as reservas: SENIOR precisa de 6 cremes; há 90 no total.
const montSen = Object.fromEntries((gSenior.montagem ?? []).map((m) => [m.categoria, m]));
check("12. SENIOR: montagem tem stock disponível e referências por categoria", Object.keys(montSen).length === 7 && montSen.creme.stock_disponivel > 0 && montSen.creme.referencias_disponiveis === 3, JSON.stringify(montSen.creme));
check("12. SENIOR: kits possíveis por categoria = stock / necessário", montSen.creme.kits_possiveis === Math.floor(montSen.creme.stock_disponivel / 6), JSON.stringify(montSen.creme));
check("12. SENIOR: kits montáveis = mínimo das categorias", gSenior.kits_montaveis === Math.min(...Object.values(montSen).map((m) => m.kits_possiveis)), String(gSenior.kits_montaveis));

/* ============================== 13. CATÁLOGO INDIVIDUAL INTACTO */
console.log("\n--- 13. catálogo individual do revendedor continua a funcionar ---");
const linhasInd = await asUser(REV, () => q(`SELECT * FROM public.revendedor_catalogo(NULL)`));
check("13. revendedor continua a ver o catálogo individual", linhasInd.length >= 15, `n=${linhasInd.length}`);
check("13. produtos do kit continuam no catálogo individual (Miniaturas e cremes)", linhasInd.some((p) => p.nome === "Miniaturas") && linhasInd.some((p) => p.nome === "Creme LADY DELUXE"), JSON.stringify(linhasInd.slice(0, 3).map((p) => p.nome)));
const pedidoInd = await criarNormal(REV, [{ product_id: P.classic1, quantity: 10 }]);
check("13. encomenda individual de 10 unidades criada", !!pedidoInd.ok?.order_id, pedidoInd.erro);
const oInd = await um(`SELECT * FROM public.orders WHERE id='${pedidoInd.ok?.order_id}'`);
check("13. encomenda individual sem kit_id", oInd.kit_id === null && oInd.kit_nome === null, String(oInd.kit_id));
check("13. preço de revenda por unidade (12.000 × 10 = 120.000)", num(oInd.total_amount) === 120000, String(oInd.total_amount));
const linhaInd = await um(`SELECT * FROM public.order_items WHERE order_id='${oInd.id}'`);
check("13. linha individual sem kit_categoria", linhaInd.kit_categoria === null && num(linhaInd.unit_price) === 12000, `${linhaInd.kit_categoria}/${linhaInd.unit_price}`);
const indMin = await criarNormal(REV, [{ product_id: P.classic1, quantity: 3 }]);
check("13. mínimo de 10 unidades continua a valer fora dos kits", /pelo menos 10 unidades/i.test(indMin.erro ?? ""), indMin.erro);
const pedidoCli = await criarNormal(CLI, [{ product_id: P.classic1, quantity: 2 }], { tipo: "cliente" });
check("13. cliente continua a encomendar a preço de loja (20.000 × 2 = 40.000)", !!pedidoCli.ok?.order_id && num((await um(`SELECT total_amount FROM public.orders WHERE id='${pedidoCli.ok.order_id}'`)).total_amount) === 40000, pedidoCli.erro);

/* ============================== 14. NÃO HÁ ENCOMENDAS NEM MOVIMENTOS DUPLICADOS */
console.log("\n--- 14. sem duplicação de encomendas, linhas ou movimentos ---");
const dupLinhas = await q(`SELECT order_id, product_id, count(*)::int n FROM public.order_items GROUP BY 1,2 HAVING count(*) > 1`);
check("14. nenhuma encomenda tem o mesmo produto em duas linhas", dupLinhas.length === 0, JSON.stringify(dupLinhas));
const dupMov = await q(`SELECT reference, product_id, count(*)::int n FROM public.inventory_movements WHERE type='reservation' GROUP BY 1,2 HAVING count(*) > 1`);
check("14. nenhuma reserva repetida para a mesma referência", dupMov.length === 0, JSON.stringify(dupMov));
const kitsNaBase = await um(`SELECT count(*)::int n FROM public.revenda_kits`);
check("14. continuam a existir exactamente nove kits", kitsNaBase.n === 9, String(kitsNaBase.n));

/* ============================== 15. NOVOS KITS: ROI, 50/50 E ORDEM */
console.log("\n--- 15. kits novos: ordem, ROI oficial e divisão de lucro ~50/50 ---");
const ordemFinal = (cat.ok ?? []).map((k) => `${k.ordem}:${k.slug}`);
check("15. ordem final 1 SMALL → 9 PREMIUM ONLINE",
  ordemFinal.join("|") === "1:small-partner|2:starter-partner|3:growth-partner|4:medium-partner|5:large-partner|6:junior-online-partner|7:senior-online-partner|8:elite-online-partner|9:premium-online-partner",
  ordemFinal.join("|"));
const ROI_OFICIAL = {
  "small-partner": 37.5, "starter-partner": 32.5, "growth-partner": 34.1, "medium-partner": 34.2, "large-partner": 33.8,
  "junior-online-partner": 34.0, "senior-online-partner": 33.3, "elite-online-partner": 33.4, "premium-online-partner": 33.4,
};
for (const k of KITS) {
  const c = cat.ok?.find((x) => x.slug === k.slug) ?? {};
  check(`15. ${k.slug}: ROI = lucro potencial / investimento = ${ROI_OFICIAL[k.slug]}%`,
    Math.abs(num(c.margem_revendedor_pct) - ROI_OFICIAL[k.slug]) < 0.11, String(c.margem_revendedor_pct));
  check(`15. ${k.slug}: venda final - investimento = lucro potencial`, k.venda - k.rev === k.lucroR, String(k.venda - k.rev));
}
for (const slug of NOVOS) {
  const k = KITS.find((x) => x.slug === slug);
  const g = gest.ok?.kits?.find((x) => x.slug === slug) ?? {};
  check(`15. ${slug}: lucro INUKA = lucro do revendedor (divisão 50/50)`, num(g.lucro_inukha) === num(g.lucro_revendedor) && num(g.lucro_inukha) === k.lucroI, `${g.lucro_inukha}/${g.lucro_revendedor}`);
  check(`15. ${slug}: lucro INUKA + lucro revendedor = lucro bruto total`,
    Math.abs((num(g.lucro_inukha) + num(g.lucro_revendedor)) - (k.venda - k.custo)) < 0.01, String(k.venda - k.custo));
}
const gElite = gest.ok?.kits?.find((x) => x.slug === "elite-online-partner") ?? {};
check("15. ELITE ONLINE: 7 categorias na montagem", (gElite.montagem ?? []).length === 7, String(gElite.montagem?.length));
const gPremium = gest.ok?.kits?.find((x) => x.slug === "premium-online-partner") ?? {};
check("15. PREMIUM ONLINE: 7 categorias na montagem", (gPremium.montagem ?? []).length === 7, String(gPremium.montagem?.length));
check("15. catálogo do revendedor nunca expõe custos internos dos novos kits",
  !/custo_inukha|lucro_inukha|margem_inukha/.test(JSON.stringify(cat.ok?.filter((k) => NOVOS.includes(k.slug)) ?? [])));

console.log(failures === 0 ? "\nTODOS OS CENÁRIOS DOS KITS PASSARAM" : `\n${failures} VERIFICAÇÃO(ÕES) FALHARAM`);
process.exit(failures === 0 ? 0 : 1);
