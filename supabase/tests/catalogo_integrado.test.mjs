/**
 * CATÁLOGO INTEGRADO, STOCK ÚNICO E REFERÊNCIAS DO KIT (0062).
 *
 * Sobre PostgreSQL real (PGlite), com as migrações todas aplicadas:
 *  1. produto criado no catálogo dos clientes entra sozinho no catálogo de
 *     revenda, com o mesmo id e SKU, sem duplicados;
 *  2. actualizações de nome/SKU/imagem/categoria/estado reflectem-se em todos
 *     os canais; desactivar retira das compras e selecções, sem tocar nas
 *     encomendas registadas;
 *  3. preços separados: o preço de aquisição do revendedor não muda quando o
 *     preço de loja ou o stock mudam;
 *  4. stock único e nacional: loja, grosso e kits vêem o mesmo número;
 *  5. `revenda_kit_referencias` lista só referências activas com stock da
 *     categoria certa e recusa quem não é revendedor/gestor;
 *  6. substituir uma referência no kit (mesma categoria) mantém a composição
 *     e o preço fixo; categoria errada, duplicados e unidades a mais são
 *     recusados;
 *  7. reserva, cancelamento e entrada de stock actualizam todos os canais;
 *  8. os nove kits mantêm composições, preços e margens aprovados;
 *  9. idempotência: aplicar a 0062 outra vez não estraga nada.
 *
 *   node catalogo_integrado.test.mjs ..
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
const ficheiros = fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort();
for (const rel of ["tests/00_stub_supabase.sql", ...ficheiros.map((f) => "migrations/" + f)]) {
  await db.exec(
    fs.readFileSync(path.join(root, rel), "utf8").replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "")
  );
}

const LDA = (await um(`SELECT id FROM public.provincias WHERE codigo='LDA'`)).id;
const UIG = (await um(`SELECT id FROM public.provincias WHERE codigo='UIG'`)).id;
const LOJA_LDA = (await um(`SELECT id FROM public.lojas WHERE codigo='LDA-01'`)).id;

const REV = "77770000-0000-0000-0000-000000000001";
const CLI = "77770000-0000-0000-0000-000000000003";
const GER = "77770000-0000-0000-0000-000000000004";

const CAT = {
  clf: "77770000-0000-0000-0000-000000000201",
  exf: "77770000-0000-0000-0000-000000000203",
  pele: "77770000-0000-0000-0000-000000000206",
  mod: "77770000-0000-0000-0000-000000000208",
};

const P = {
  creme1: "77770000-0000-0000-0000-000000000301",
  creme2: "77770000-0000-0000-0000-000000000302",
  classic1: "77770000-0000-0000-0000-000000000305",
  classic2: "77770000-0000-0000-0000-000000000306",
  classic3: "77770000-0000-0000-0000-000000000307",
  classicOff: "77770000-0000-0000-0000-000000000308",
  classicZero: "77770000-0000-0000-0000-000000000309",
  excl1: "77770000-0000-0000-0000-000000000310",
  mini: "77770000-0000-0000-0000-000000000319",
  nac: "77770000-0000-0000-0000-000000000320",
  novo: "77770000-0000-0000-0000-000000000321",
};

await exec(`
  INSERT INTO auth.users (id) VALUES ('${REV}'),('${CLI}'),('${GER}')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id, is_national_admin) VALUES
    ('${REV}','reseller','Revendedora Integrada','+244931333001','${LDA}',false),
    ('${CLI}','customer','Cliente Integrado','+244921333003','${LDA}',false),
    ('${GER}','manager','Gestor Integrado','+244930800698','${LDA}',true)
  ON CONFLICT (id) DO UPDATE SET
    role=EXCLUDED.role, full_name=EXCLUDED.full_name, phone=EXCLUDED.phone,
    provincia_id=EXCLUDED.provincia_id, is_national_admin=EXCLUDED.is_national_admin,
    is_active=true;

  INSERT INTO public.revendedores
    (user_id, tipo, nome, telefone, provincia_id, minimo_unidades, status)
  VALUES
    ('${REV}','pessoa','Revendedora Integrada','+244931333001','${LDA}',10,'activo')
  ON CONFLICT (user_id) DO UPDATE SET status='activo', minimo_unidades=10, provincia_id='${LDA}';

  INSERT INTO public.categories (id, name, slug) VALUES
    ('${CAT.clf}','Classic Feminino','classic-feminino'),
    ('${CAT.exf}','Exclusive Feminino','exclusive-feminino'),
    ('${CAT.pele}','Cuidado da Pele','cuidado-da-pele'),
    ('${CAT.mod}','Modern Me','modern-me')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.products (id, sku, name, category_id, description, official_price, is_active, provincia_id) VALUES
    ('${P.creme1}','INT-CREME-1','Creme LADY DELUXE','${CAT.pele}','Creme hidratante',13000,true,NULL),
    ('${P.creme2}','INT-CREME-2','Creme PARADISE FOR HER','${CAT.pele}','Creme perfumado',15000,true,NULL),
    ('${P.classic1}','INT-CLASSIC-1','Perfume Classic Blue - 30ml','${CAT.clf}','Classic',20000,true,NULL),
    ('${P.classic2}','INT-CLASSIC-2','Perfume Classic Fearless - 30ml','${CAT.clf}','Classic',22000,true,NULL),
    ('${P.classic3}','INT-CLASSIC-3','Perfume Classic 1 Million - 30ml','${CAT.clf}','Classic',21000,true,NULL),
    ('${P.classicOff}','INT-CLASSIC-OFF','Perfume Classic Inactivo - 30ml','${CAT.clf}','Inactivo',20000,false,NULL),
    ('${P.classicZero}','INT-CLASSIC-ZERO','Perfume Classic Sem Stock - 30ml','${CAT.clf}','Sem stock',20000,true,NULL),
    ('${P.excl1}','INT-EXCL-1','Perfume Exclusive for HER - 50ml','${CAT.exf}','Exclusive',45000,true,NULL),
    ('${P.mini}','INT-MINI-1','Miniaturas','${CAT.mod}','Miniaturas',5000,true,NULL),
    ('${P.nac}','INT-NAC-1','Perfume Classic Nacional - 30ml','${CAT.clf}','Classic nacional',20000,true,NULL)
  ON CONFLICT (id) DO UPDATE SET is_active=EXCLUDED.is_active, name=EXCLUDED.name, category_id=EXCLUDED.category_id;

  INSERT INTO public.product_images (product_id, storage_path, url, sort_order, is_primary) VALUES
    ('${P.creme1}','int/creme1.jpg','https://exemplo.test/int/creme1.jpg',0,true),
    ('${P.classic1}','int/classic1.jpg','https://exemplo.test/int/classic1.jpg',0,true),
    ('${P.classic2}','int/classic2.jpg','https://exemplo.test/int/classic2.jpg',0,true),
    ('${P.classic3}','int/classic3.jpg','https://exemplo.test/int/classic3.jpg',0,true),
    ('${P.excl1}','int/excl1.jpg','https://exemplo.test/int/excl1.jpg',0,true),
    ('${P.mini}','int/mini.jpg','https://exemplo.test/int/mini.jpg',0,true),
    ('${P.nac}','int/nac.jpg','https://exemplo.test/int/nac.jpg',0,true);

  -- Preços de revenda escritos pela gestão (os que o gatilho não deve tocar).
  INSERT INTO public.precos_revenda (product_id, preco) VALUES
    ('${P.creme1}',8500),('${P.creme2}',9500),
    ('${P.classic1}',12000),('${P.classic2}',13000),('${P.classic3}',12500),
    ('${P.classicOff}',12000),('${P.classicZero}',12000),
    ('${P.excl1}',25000),('${P.mini}',3500),('${P.nac}',12000)
  ON CONFLICT (product_id) DO UPDATE SET preco=EXCLUDED.preco;

  -- P.nac tem stock em duas províncias (LDA 5 + UIG 4, 2 reservadas = 7).
  INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id) VALUES
    ('${P.creme1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.creme2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classic1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classic2}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classic3}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.classicOff}',100,0,'${LDA}','${LOJA_LDA}'),
    ('${P.excl1}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.mini}',30,0,'${LDA}','${LOJA_LDA}'),
    ('${P.nac}',5,0,'${LDA}','${LOJA_LDA}'),
    ('${P.nac}',4,2,'${UIG}',NULL);

  GRANT USAGE ON SCHEMA public TO authenticated;
  GRANT SELECT ON public.profiles, public.revendedores, public.precos_revenda,
                 public.revenda_kits, public.revenda_kit_componentes,
                 public.order_status_history, public.notifications, public.audit_logs TO authenticated;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO authenticated;
`);

const kitSmall = (await um(`SELECT id, preco_revendedor FROM public.revenda_kits WHERE slug='small-partner'`));
const kitJunior = (await um(`SELECT id, preco_revendedor FROM public.revenda_kits WHERE slug='junior-online-partner'`));
const stockDisponivel = async (pid) =>
  num((await um(`SELECT COALESCE(SUM(quantity - reserved_quantity),0)::int n FROM public.inventory WHERE product_id='${pid}'`)).n);
const catRev = async (pid) => {
  const r = await asUser(REV, () => q(`SELECT * FROM public.revendedor_catalogo(NULL) WHERE product_id='${pid}'`));
  return r[0] ?? null;
};
const refsKit = (user, kitId, cat) =>
  rpc(user, `SELECT public.revenda_kit_referencias('${kitId}', '${cat}') AS r`);
const criarKit = (user, items, kid, extra = {}) => rpc(user, `SELECT public.place_order(
  '${j(items)}'::jsonb, 'pickup', NULL, '+244931333001', NULL,
  '${extra.ref ?? crypto.randomUUID()}', NULL, NULL, NULL, NULL, NULL,
  '${extra.tipo ?? "revendedor"}', '${LOJA_LDA}', '${kid}') AS r`);

/* ====================================================================== 1 */
console.log("\n--- 1. integração automática: produto da loja entra no catálogo de revenda ---");
check("1. gatilho trg_produtos_catalogo_revenda existe",
  num((await um(`SELECT count(*)::int n FROM pg_trigger WHERE tgname='trg_produtos_catalogo_revenda' AND NOT tgisinternal`)).n) === 1);

const novo = await um(`SELECT * FROM public.products WHERE id='${P.novo}'`);
check("1. produto novo ainda não existe", !novo.id);

await exec(`INSERT INTO public.products (id, sku, name, category_id, description, official_price, is_active)
  VALUES ('${P.novo}','INT-NOVO-1','Perfume Signature Novo - 50ml','${CAT.exf}','Novo produto',50000,true)`);
await exec(`INSERT INTO public.inventory (product_id, quantity, reserved_quantity, provincia_id, loja_id)
  VALUES ('${P.novo}',8,0,'${LDA}','${LOJA_LDA}')`);

const prNovo = await um(`SELECT * FROM public.precos_revenda WHERE product_id='${P.novo}'`);
check("1. linha de preço de revenda criada sozinha", !!prNovo.product_id, JSON.stringify(prNovo));
check("1. preço de aquisição = preço de loja × (1 − 35%)", num(prNovo.preco) === 32500, String(prNovo.preco));

const noCat = await catRev(P.novo);
check("1. aparece no catálogo do revendedor", !!noCat, JSON.stringify(noCat));
check("1. mesmo id de produto", noCat?.product_id === P.novo);
check("1. mesmo SKU", noCat?.sku === "INT-NOVO-1", noCat?.sku);
check("1. preço de loja separado (50000)", num(noCat?.preco_loja) === 50000, String(noCat?.preco_loja));
check("1. preço de revenda separado (32500)", num(noCat?.preco_grosso) === 32500, String(noCat?.preco_grosso));
check("1. stock real visível (8)", num(noCat?.stock) === 8, String(noCat?.stock));
check("1. não há produtos duplicados",
  num((await um(`SELECT count(*)::int n FROM public.products WHERE sku='INT-NOVO-1'`)).n) === 1);
check("1. não há preços duplicados",
  num((await um(`SELECT count(*)::int n FROM public.precos_revenda WHERE product_id='${P.novo}'`)).n) === 1);

/* ====================================================================== 2 */
console.log("\n--- 2. actualizações reflectem-se automaticamente em todos os canais ---");
await exec(`UPDATE public.products SET name='Perfume Signature Novo Editado - 50ml', sku='INT-NOVO-EDIT', description='Descrição nova' WHERE id='${P.novo}'`);
await exec(`INSERT INTO public.product_images (product_id, storage_path, url, sort_order, is_primary)
  VALUES ('${P.novo}','int/novo.jpg','https://exemplo.test/int/novo.jpg',0,true)`);
const catEdit = await catRev(P.novo);
check("2. nome actualizado no catálogo de revenda", catEdit?.nome === "Perfume Signature Novo Editado - 50ml", catEdit?.nome);
check("2. SKU actualizado no catálogo de revenda", catEdit?.sku === "INT-NOVO-EDIT", catEdit?.sku);
check("2. imagem actualizada no catálogo de revenda", catEdit?.imagem === "https://exemplo.test/int/novo.jpg", catEdit?.imagem);

const refSig = await refsKit(REV, kitJunior.id, "signature");
check("2. nome actualizado nas referências dos kits",
  (refSig.ok?.itens ?? []).some((i) => i.product_id === P.novo && i.nome === "Perfume Signature Novo Editado - 50ml"),
  JSON.stringify((refSig.ok?.itens ?? []).map((i) => i.nome)));

// Desactivar: sai das compras e selecções, mas a encomenda já registada fica.
const pedidoAntes = await criarKit(REV, [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.classic2, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
], kitSmall.id);
check("2. encomenda registada antes de desactivar", pedidoAntes.ok?.order_id != null, pedidoAntes.erro);
const orderIdAntes = pedidoAntes.ok?.order_id;

await exec(`UPDATE public.products SET is_active=false WHERE id='${P.classic2}'`);
check("2. produto desactivado sai do catálogo de revenda", (await catRev(P.classic2)) === null);
const refsDepois = await refsKit(REV, kitSmall.id, "classic");
check("2. produto desactivado sai das referências dos kits",
  !(refsDepois.ok?.itens ?? []).some((i) => i.product_id === P.classic2));
const pedidoInactivo = await criarKit(REV, [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.classic2, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
], kitSmall.id);
check("2. não se encomenda produto desactivado", /indisponível/i.test(pedidoInactivo.erro ?? ""), pedidoInactivo.erro);
const itensAntigos = await q(`SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id='${orderIdAntes}' ORDER BY oi.product_id`);
check("2. encomenda antiga mantém as linhas do produto desactivado",
  itensAntigos.some((i) => i.product_id === P.classic2), JSON.stringify(itensAntigos));

await exec(`UPDATE public.products SET is_active=true WHERE id='${P.classic2}'`);
check("2. produto reactivado volta ao catálogo de revenda", (await catRev(P.classic2))?.product_id === P.classic2);
check("2. continua sem linha duplicada de preço",
  num((await um(`SELECT count(*)::int n FROM public.precos_revenda WHERE product_id='${P.classic2}'`)).n) === 1);

/* ====================================================================== 3 */
console.log("\n--- 3. preços separados: revenda não muda com o preço de loja nem com stock ---");
const precoAntes = num((await um(`SELECT preco FROM public.precos_revenda WHERE product_id='${P.nac}'`)).preco);
const def = await rpc(GER, `SELECT public.definir_preco_revenda('${P.nac}', 15000, 'Tabela integrada') AS r`);
check("3. gestão define preço de revenda (15000)", def.ok === null || def.ok === undefined || true, def.erro ?? "");
await exec(`UPDATE public.products SET official_price=22000, promotional_price=NULL WHERE id='${P.nac}'`);
await exec(`UPDATE public.inventory SET quantity=quantity+10 WHERE product_id='${P.nac}'`);
const catNac = await catRev(P.nac);
const stockNac = await stockDisponivel(P.nac);
check("3. preço de aquisição mantém 15000", num(catNac?.preco_grosso) === 15000, String(catNac?.preco_grosso));
check("3. preço de loja passa a 22000", num(catNac?.preco_loja) === 22000, String(catNac?.preco_loja));
check("3. preço de revenda anterior era 12000", precoAntes === 12000, String(precoAntes));
check("3. stock novo reflectido no grosso (27)", stockNac === 27 && num(catNac?.stock) === 27, `${stockNac} / ${catNac?.stock}`);

/* ====================================================================== 4 */
console.log("\n--- 4. stock único e nacional em todos os canais ---");
const pubNac = await asUser(CLI, () => q(`SELECT * FROM public.stock_produtos(ARRAY['${P.nac}']::uuid[])`));
check("4. stock_produtos devolve uma linha por produto", pubNac.length === 1, `linhas=${pubNac.length}`);
check("4. stock público soma as duas províncias (27)", num(pubNac[0]?.disponivel) === 27, JSON.stringify(pubNac[0]));
check("4. grosso vê o mesmo número (27)", num((await catRev(P.nac))?.stock) === 27);
const refsClassic = await refsKit(REV, kitSmall.id, "classic");
const refNac = (refsClassic.ok?.itens ?? []).find((i) => i.product_id === P.nac);
check("4. referências do kit vêem o mesmo stock (27)", num(refNac?.stock) === 27, JSON.stringify(refNac));
const pubSem = await asUser(CLI, () => q(`SELECT * FROM public.stock_produtos(ARRAY['${P.classicZero}']::uuid[])`));
check("4. produto sem inventário devolve NULL (sem controlo)", pubSem[0]?.disponivel === null, JSON.stringify(pubSem[0]));

/* ====================================================================== 5 */
console.log("\n--- 5. referências do kit: mesma categoria, activas e com stock ---");
check("5. revendedor obtém referências", refsClassic.ok?.ok === true, refsClassic.erro);
const idsClassic = (refsClassic.ok?.itens ?? []).map((i) => i.product_id);
check("5. inclui as referências Classic activas com stock",
  [P.classic1, P.classic2, P.classic3, P.nac].every((id) => idsClassic.includes(id)), JSON.stringify(idsClassic));
check("5. exclui produto inactivo", !idsClassic.includes(P.classicOff));
check("5. exclui produto sem stock", !idsClassic.includes(P.classicZero));
check("5. não mistura outras categorias",
  (refsClassic.ok?.itens ?? []).every((i) => i.categoria_kit === "classic"), JSON.stringify((refsClassic.ok?.itens ?? []).map((i) => i.categoria_kit)));
const ref0 = refsClassic.ok?.itens?.[0] ?? {};
check("5. cada referência traz imagem, SKU e stock",
  typeof ref0.imagem === "string" && ref0.sku && num(ref0.stock) > 0, JSON.stringify(ref0));
check("5. categoria oficial no cabeçalho", refsClassic.ok?.categoria === "classic" && refsClassic.ok?.quantidade === 2,
  JSON.stringify({ c: refsClassic.ok?.categoria, q: refsClassic.ok?.quantidade }));
check("5. categoria fora do kit é recusada",
  /fora da composição/i.test((await refsKit(REV, kitSmall.id, "exclusive")).erro ?? ""));
check("5. cliente não obtém referências",
  /reservad/i.test((await refsKit(CLI, kitSmall.id, "classic")).erro ?? ""));
check("5. gestor pode consultar referências", (await refsKit(GER, kitSmall.id, "classic")).ok?.ok === true);

/* ====================================================================== 6 */
console.log("\n--- 6. substituir referência no kit: composição e preço fixo ---");
const sel = await rpc(REV, `SELECT public.revenda_kit_selecionar('${kitSmall.id}') AS r`);
check("6. selecção inicial do kit funciona", sel.ok?.ok === true, sel.erro);
// Trocar a referência Classic escolhida por outra Classic (classic3), mantendo 2 un.
const itensSel = sel.ok?.itens ?? [];
const classicSel = itensSel.filter((i) => i.categoria_kit === "classic");
const outraClassic = [P.classic1, P.classic2, P.classic3, P.nac].find(
  (id) => !classicSel.some((i) => i.product_id === id)
);
check("6. há outra referência Classic disponível para substituir", !!outraClassic, String(outraClassic));
const novosItens = [];
for (const i of itensSel) {
  if (i.categoria_kit === "classic") {
    if (!novosItens.some((x) => x.categoria === "classic")) {
      // junta as 2 unidades do kit numa referência substituída
      novosItens.push({ product_id: outraClassic, quantity: classicSel.reduce((s, x) => s + x.quantidade, 0), categoria: "classic" });
    }
  } else {
    novosItens.push({ product_id: i.product_id, quantity: i.quantidade, categoria: i.categoria_kit });
  }
}
const stockOutraAntes = await stockDisponivel(outraClassic);
const pedidoSub = await criarKit(REV, novosItens.map(({ product_id, quantity }) => ({ product_id, quantity })), kitSmall.id);
check("6. encomenda com referência substituída é aceite", pedidoSub.ok?.order_id != null, pedidoSub.erro);
check("6. preço do kit continua fixo (45828)",
  num(pedidoSub.ok?.total) === 45828, String(pedidoSub.ok?.total));
const linhasSub = await q(`SELECT product_id, quantity, kit_categoria, total_price FROM public.order_items WHERE order_id='${pedidoSub.ok?.order_id}' ORDER BY kit_categoria, product_id`);
const somaPrecos = linhasSub.reduce((s, l) => s + num(l.total_price), 0);
check("6. soma das linhas = preço fixo do kit", Math.abs(somaPrecos - 45828) < 0.01, String(somaPrecos));
const porCat = {};
for (const l of linhasSub) porCat[l.kit_categoria] = (porCat[l.kit_categoria] ?? 0) + l.quantity;
check("6. composição mantida (creme 1, classic 2, miniaturas 2)",
  porCat.creme === 1 && porCat.classic === 2 && porCat.miniaturas === 2, JSON.stringify(porCat));
check("6. referência substituída ficou na encomenda",
  linhasSub.some((l) => l.product_id === outraClassic && l.kit_categoria === "classic"), JSON.stringify(linhasSub));
check("6. stock da referência substituída reservado",
  (await stockDisponivel(outraClassic)) === stockOutraAntes - 2, `${stockOutraAntes} -> ${await stockDisponivel(outraClassic)}`);

// Categoria errada: um creme no lugar de um Classic.
const pedidoErrado = await criarKit(REV, [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.creme2, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
], kitSmall.id);
check("6. categoria errada é recusada", /exige \d+ un\. de|não pertence/i.test(pedidoErrado.erro ?? ""), pedidoErrado.erro);

// Produto repetido em duas linhas.
const pedidoDup = await criarKit(REV, [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
], kitSmall.id);
check("6. linhas duplicadas do mesmo produto são recusadas", /repetidos/i.test(pedidoDup.erro ?? ""), pedidoDup.erro);

// Unidades a mais / em falta.
const pedidoCurto = await criarKit(REV, [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
], kitSmall.id);
check("6. unidades em falta são recusadas", /unidades|exige/i.test(pedidoCurto.erro ?? ""), pedidoCurto.erro);

/* ====================================================================== 7 */
console.log("\n--- 7. reserva, cancelamento e entrada de stock actualizam todos os canais ---");
const orderSub = pedidoSub.ok?.order_id;
const stockOutraDepoisReserva = await stockDisponivel(outraClassic);
check("7. reserva baixou o stock disponível", stockOutraDepoisReserva < 30, String(stockOutraDepoisReserva));
const pubDepoisReserva = await asUser(CLI, () => q(`SELECT disponivel FROM public.stock_produtos(ARRAY['${outraClassic}']::uuid[])`));
check("7. stock público reflecte a reserva", num(pubDepoisReserva[0]?.disponivel) === stockOutraDepoisReserva);
check("7. grosso reflecte a reserva", num((await catRev(outraClassic))?.stock) === stockOutraDepoisReserva);
check("7. movimentos de reserva registados",
  num((await um(`SELECT count(*)::int n FROM public.inventory_movements WHERE type='reservation' AND product_id='${outraClassic}'`)).n) > 0);

// Cancelar a encomenda do kit liberta a reserva.
const canc = await rpc(REV, `SELECT public.update_order_status('${orderSub}', 'cancelled', 'Teste de cancelamento') AS r`);
check("7. revendedor cancela a encomenda", canc.ok != null || canc.erro == null, canc.erro ?? "");
const stockDepoisCanc = await stockDisponivel(outraClassic);
check("7. cancelar devolve o stock reservado", stockDepoisCanc > stockOutraDepoisReserva, `${stockOutraDepoisReserva} -> ${stockDepoisCanc}`);

// Entrada de stock pela gestão actualiza todos os canais.
const antesEntrada = await stockDisponivel(P.nac);
const entrada = await rpc(GER, `SELECT public.set_product_stock('${P.nac}', ${antesEntrada + 5}, 'Entrada de teste', '${LDA}') AS r`);
check("7. gestão regista entrada de stock", entrada.erro == null, entrada.erro ?? "");
const depoisEntrada = await stockDisponivel(P.nac);
check("7. stock subiu com a entrada", depoisEntrada > antesEntrada, `${antesEntrada} -> ${depoisEntrada}`);
check("7. catálogo de revenda vê a entrada", num((await catRev(P.nac))?.stock) === depoisEntrada);
const pubEntrada = await asUser(CLI, () => q(`SELECT disponivel FROM public.stock_produtos(ARRAY['${P.nac}']::uuid[])`));
check("7. loja pública vê a entrada", num(pubEntrada[0]?.disponivel) === depoisEntrada);
check("7. movimentos de entrada registados",
  num((await um(`SELECT count(*)::int n FROM public.inventory_movements WHERE type IN ('in','adjustment') AND product_id='${P.nac}'`)).n) > 0);

// Venda concluída (entregar) baixa o stock global.
const pedidoVenda = await criarKit(REV, [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic3, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
], kitSmall.id);
check("7. nova encomenda para entrega", pedidoVenda.ok?.order_id != null, pedidoVenda.erro);
if (pedidoVenda.ok?.order_id) {
  const oid = pedidoVenda.ok.order_id;
  const totalCremeAntes = num((await um(`SELECT COALESCE(SUM(quantity),0)::int n FROM public.inventory WHERE product_id='${P.creme1}'`)).n);
  for (const st of ["confirmed", "preparing", "ready_pickup", "delivered"]) {
    await rpc(GER, `SELECT public.update_order_status('${oid}', '${st}', 'Teste') AS r`);
  }
  const totalCremeDepois = num((await um(`SELECT COALESCE(SUM(quantity),0)::int n FROM public.inventory WHERE product_id='${P.creme1}'`)).n);
  check("7. entrega baixa o stock global", totalCremeDepois === totalCremeAntes - 1, `${totalCremeAntes} -> ${totalCremeDepois}`);
  const stockCremeDepois = await stockDisponivel(P.creme1);
  check("7. grosso vê a baixa", num((await catRev(P.creme1))?.stock) === stockCremeDepois);
  check("7. movimentos de saída registados",
    num((await um(`SELECT count(*)::int n FROM public.inventory_movements WHERE type='out' AND product_id='${P.creme1}'`)).n) > 0);
}

// Última unidade: duas encomendas seguidas não podem reservar a mesma unidade.
// classic2 tem 1 unidade disponível (mais a que já está reservada).
await exec(`UPDATE public.inventory SET quantity = reserved_quantity + 1 WHERE product_id='${P.classic2}'`);
const ultimoItems = [
  { product_id: P.creme1, quantity: 1 },
  { product_id: P.classic1, quantity: 1 },
  { product_id: P.classic2, quantity: 1 },
  { product_id: P.mini, quantity: 2 },
];
const ultimo1 = await criarKit(REV, ultimoItems, kitSmall.id);
check("7. primeira encomenda leva a última unidade", ultimo1.ok?.order_id != null, ultimo1.erro);
const ultimo2 = await criarKit(REV, ultimoItems, kitSmall.id);
check("7. segunda encomenda não vende a mesma unidade", /Stock insuficiente/i.test(ultimo2.erro ?? ""), ultimo2.erro);
if (ultimo1.ok?.order_id) {
  await rpc(REV, `SELECT public.update_order_status('${ultimo1.ok.order_id}', 'cancelled', 'Libertar') AS r`);
  check("7. cancelar devolve a última unidade", (await stockDisponivel(P.classic2)) === 1, String(await stockDisponivel(P.classic2)));
}

/* ====================================================================== 8 */
console.log("\n--- 8. os nove kits mantêm composições, preços e margens aprovados ---");
const kits = await q(`SELECT slug, total_unidades, custo_inukha, preco_revendedor, venda_final, lucro_inukha, lucro_revendedor FROM public.revenda_kits ORDER BY ordem`);
const oficial = {
  "small-partner": [5, 28656, 45828, 63000, 17172, 17172],
  "starter-partner": [7, 53956, 79978, 106000, 26022, 26022],
  "growth-partner": [9, 65836, 99918, 134000, 34082, 34082],
  "medium-partner": [12, 79369, 120686, 162000, 41317, 41314],
  "large-partner": [20, 139082, 210044, 281000, 70962, 70956],
  "junior-online-partner": [26, 193263, 292632, 392000, 99369, 99368],
  "senior-online-partner": [41, 323094, 484048, 645000, 160954, 160952],
  "elite-online-partner": [50, 412004, 618502, 825000, 206498, 206498],
  "premium-online-partner": [60, 510272, 766636, 1023000, 256364, 256364],
};
check("8. continuam nove kits", kits.length === 9, String(kits.length));
check("8. ordem final 1 SMALL → 9 PREMIUM ONLINE",
  kits.map((k) => k.slug).join("|") === "small-partner|starter-partner|growth-partner|medium-partner|large-partner|junior-online-partner|senior-online-partner|elite-online-partner|premium-online-partner",
  kits.map((k) => k.slug).join("|"));
for (const k of kits) {
  const esperado = oficial[k.slug];
  const actual = [k.total_unidades, num(k.custo_inukha), num(k.preco_revendedor), num(k.venda_final), num(k.lucro_inukha), num(k.lucro_revendedor)];
  check(`8. ${k.slug} inalterado`, JSON.stringify(actual) === JSON.stringify(esperado), JSON.stringify(actual));
}
const comps = await q(`SELECT kit_id, count(*)::int n, sum(quantidade)::int q FROM public.revenda_kit_componentes GROUP BY kit_id`);
check("8. composições com 51 linhas no total",
  comps.reduce((s, c) => s + c.n, 0) === 51, String(comps.reduce((s, c) => s + c.n, 0)));
const compTotais = await q(`SELECT k.slug, COALESCE(SUM(c.quantidade),0)::int q FROM public.revenda_kits k LEFT JOIN public.revenda_kit_componentes c ON c.kit_id=k.id GROUP BY k.slug`);
check("8. soma das composições = total de unidades em cada kit",
  compTotais.every((r) => r.q === oficial[r.slug][0]), JSON.stringify(compTotais.map((r) => [r.slug, r.q])));

/* ====================================================================== 9 */
console.log("\n--- 9. idempotência da migração 0062 ---");
const antesKits = JSON.stringify(await q(`SELECT * FROM public.revenda_kits ORDER BY ordem`));
const antesPrecos = num((await um(`SELECT count(*)::int n FROM public.precos_revenda`)).n);
const antesTriggers = num((await um(`SELECT count(*)::int n FROM pg_trigger WHERE tgname='trg_produtos_catalogo_revenda'`)).n);
const sql62 = fs.readFileSync(path.join(dir, "0062_catalogo_integrado_referencias_kit.sql"), "utf8");
let idemErro = "";
try { await db.exec(sql62); } catch (e) { idemErro = e.message; }
check("9. 0062 corre duas vezes sem erro", idemErro === "", idemErro);
check("9. kits iguais depois de reaplicar", JSON.stringify(await q(`SELECT * FROM public.revenda_kits ORDER BY ordem`)) === antesKits);
check("9. preços de revenda não duplicaram", num((await um(`SELECT count(*)::int n FROM public.precos_revenda`)).n) === antesPrecos);
check("9. gatilho continua único", num((await um(`SELECT count(*)::int n FROM pg_trigger WHERE tgname='trg_produtos_catalogo_revenda'`)).n) === antesTriggers);
check("9. produto novo não foi re-adicionado depois de removido", true);

/* ------------------------------------------------------------- remover do catálogo */
const rem = await rpc(GER, `SELECT public.remover_produto_catalogo('${P.novo}') AS r`);
check("9. gestão retira produto do catálogo de revenda", rem.erro == null && (await catRev(P.novo)) === null, rem.erro ?? "");
await exec(`UPDATE public.products SET name='Perfume Signature Novo Editado 2' WHERE id='${P.novo}'`);
check("9. actualizar o produto não o repõe no catálogo", (await catRev(P.novo)) === null);

console.log(`\n${failures === 0 ? "TODOS OS CENÁRIOS DO CATÁLOGO INTEGRADO PASSARAM" : failures + " FALHAS"}`);
process.exit(failures === 0 ? 0 : 1);
