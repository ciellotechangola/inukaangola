/**
 * CADASTRO DA PERFUMARIA INUKA 2026 V4 — Classic, Exclusive e Signature.
 *
 * Fonte única: `supabase/dados/perfumaria-2026.json`, lido das páginas 2
 * (Exclusive), 3 (Signature) e 6 (Classic) do INUKA Product Catalogue 2026 V4.
 *
 * Regras (todas verificáveis no relatório `docs/PERFUMARIA_2026_V4.md`):
 *  - Idempotente: correr duas vezes não cria nada novo nem duplica nada.
 *  - Produtos que já existem (14 legados com dados incompletos) são
 *    COMPLETADOS no mesmo id: nome oficial, categoria, volume, descrição e
 *    `commercial_info`. Nunca se lhes toca no preço, imagens ou stock.
 *  - Produtos novos entram com SKU interno sequencial (`INUKA-2026-NNN`),
 *    preço de cliente da linha (20.000 / 25.000 / 50.000 Kz — o mesmo que os
 *    produtos da mesma linha já cadastrados), preço de revenda da tabela
 *    2026 quando existe, e stock inicial de 500 un. no Armazém-Sede (LDA-01),
 *    igual à carga do catálogo 2026.
 *  - Sem imagem: o catálogo oficial não tem fotografia individual por
 *    fragrância e não se inventam imagens.
 *  - Nenhuma encomenda, venda ou stock existente é alterado.
 *
 * Uso:
 *   node scripts/cadastrar-perfumaria.mjs            # plano (não escreve)
 *   node scripts/cadastrar-perfumaria.mjs --aplicar  # aplica
 */
import fs from "node:fs";
import path from "node:path";

const APLICAR = process.argv.includes("--aplicar");
const RAIZ = process.cwd();
const DADOS = JSON.parse(fs.readFileSync(path.join(RAIZ, "supabase/dados/perfumaria-2026.json"), "utf8"));

const env = Object.fromEntries(
  fs
    .readFileSync(path.join(RAIZ, "apps/web/.env.local"), "utf8")
    .split(/\r?\n/)
    .filter((l) => l.includes("=") && !l.trim().startsWith("#"))
    .map((l) => {
      const i = l.indexOf("=");
      return [l.slice(0, i).trim(), l.slice(i + 1).trim()];
    })
);
const BASE = env.NEXT_PUBLIC_SUPABASE_URL;
const KEY = env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_SECRET_KEY;

async function api(metodo, caminho, corpo, prefer) {
  const r = await fetch(`${BASE}/rest/v1/${caminho}`, {
    method: metodo,
    headers: {
      apikey: KEY,
      Authorization: `Bearer ${KEY}`,
      "Content-Type": "application/json",
      Prefer: prefer ?? (corpo ? "return=representation" : "return=minimal"),
    },
    body: corpo ? JSON.stringify(corpo) : undefined,
  });
  const texto = await r.text();
  if (!r.ok) throw new Error(`${metodo} ${caminho} → ${r.status} ${texto.slice(0, 400)}`);
  return texto ? JSON.parse(texto) : null;
}

/** Sem acentos, sem maiúsculas, sem pontuação, espaços colapsados. */
function norm(t) {
  return String(t ?? "")
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

/** JSON com chaves ordenadas — o jsonb devolve as chaves noutra ordem. */
function estavel(v) {
  if (Array.isArray(v)) return `[${v.map(estavel).join(",")}]`;
  if (v && typeof v === "object") {
    return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${estavel(v[k])}`).join(",")}}`;
  }
  return JSON.stringify(v ?? null);
}

const GENERO_TXT = { Feminino: "feminina", Masculino: "masculina", "Gender Neutral": "gender neutral" };

function nomeProduto(ref) {
  // Mesma grafia dos produtos já cadastrados: «- 30ml», «- 50ml».
  return `Perfume ${ref.linha} ${ref.nome_oficial} - ${ref.volume.replace(" ml", "ml")}`;
}

function descricao(ref) {
  const g = GENERO_TXT[ref.genero];
  const prefixo = ref.novo ? "Novidade 2026. " : "";
  if (ref.linha === "Classic") {
    return `${prefixo}Perfume Classic INUKA ${ref.nome_oficial}, fragrância ${g} da gama ${ref.gama}, em frasco de 30 ml. Referência oficial da linha Classic do catálogo INUKA 2026 V4 (página 6).`;
  }
  if (ref.linha === "Exclusive") {
    return `${prefixo}Perfume Exclusive INUKA ${ref.nome_oficial}, fragrância ${g} da linha Exclusive, em frasco de 30 ml. Referência oficial do catálogo INUKA 2026 V4 (página 2).`;
  }
  return `${prefixo}Perfume Signature INUKA ${ref.nome_oficial}, fragrância ${g} da linha Signature, em frasco de 50 ml (Extrait de Parfum). Referência oficial do catálogo INUKA 2026 V4 (página 3).`;
}

function comercial(ref) {
  const ci = {
    linha: ref.linha,
    genero: ref.genero,
    volume: ref.volume,
    pagina_catalogo: ref.pagina_catalogo,
    catalogo: "INUKA 2026 V4",
    origem: "INUKA Product Catalogue 2026 V4",
  };
  if (ref.gama) ci.gama = ref.gama;
  if (ref.novo) ci.novo = true;
  return ci;
}

const slugCategoria = (ref) =>
  `${ref.linha}-${ref.genero}`
    .toLowerCase()
    .replace(/\s+/g, "-")
    .replace(/[^a-z-]/g, "");

// ------------------------------------------------------------------ leitura
const categorias = await api("GET", "categories?select=*&order=sort_order");
const produtos = await api("GET", "products?select=id,sku,name,category_id,description,commercial_info,is_new,official_price&order=created_at.asc&limit=2000");
const inventario = await api("GET", "inventory?select=product_id,quantity&limit=2000");
const precos = await api("GET", "precos_revenda?select=product_id,preco&limit=2000");
const lojas = await api("GET", "lojas?select=id,codigo,provincia_id&codigo=eq.LDA-01");
const lojaLda = lojas[0];
if (!lojaLda) throw new Error("Loja LDA-01 não encontrada");

const catPorSlug = new Map(categorias.map((c) => [c.slug, c]));
const prodPorId = new Map(produtos.map((p) => [p.id, p]));
const prodPorNome = new Map(produtos.map((p) => [norm(p.name), p]));
const temInventario = new Set(inventario.map((i) => i.product_id));
const temPreco = new Map(precos.map((p) => [p.product_id, p.preco]));

// Próximo SKU interno sequencial (INUKA-2026-NNN).
let maiorSku = 0;
for (const p of produtos) {
  const m = /^INUKA-2026-(\d+)$/.exec(p.sku ?? "");
  if (m) maiorSku = Math.max(maiorSku, Number(m[1]));
}
let proximoSku = maiorSku + 1;

// ------------------------------------------------------------------ plano
const plano = { categoriasNovas: [], categoriasActualizadas: [], criar: [], completar: [], semAlteracao: [], saltar: [] };

for (const c of DADOS.categorias) {
  const existente = catPorSlug.get(c.slug);
  if (!existente) plano.categoriasNovas.push(c);
  else if (existente.name !== c.nome || existente.description !== c.descricao || existente.sort_order !== c.sort_order || !existente.is_active) {
    plano.categoriasActualizadas.push({ ...c, id: existente.id });
  }
}

// Reordenar as categorias antigas para depois das novas (9..19), mantendo a ordem relativa.
const novasSlugs = new Set(DADOS.categorias.map((c) => c.slug));
const antigas = categorias.filter((c) => !novasSlugs.has(c.slug)).sort((a, b) => a.sort_order - b.sort_order);
antigas.forEach((c, i) => {
  const novoSort = DADOS.categorias.length + 1 + i;
  if (c.sort_order !== novoSort) plano.categoriasActualizadas.push({ id: c.id, sort_order: novoSort, _soOrdem: true });
});

// Categoria "Exclusive" (só tem o conjunto de viagem) passa a chamar-se
// "Exclusive Conjuntos" para não se confundir com os perfumes Exclusive.
const catExclusive = catPorSlug.get("exclusive");
if (catExclusive && catExclusive.name === "Exclusive") {
  plano.categoriasActualizadas.push({ id: catExclusive.id, nome: "Exclusive Conjuntos", descricao: "Conjuntos e acessórios da linha Exclusive", _soNome: true });
}
// Categoria "Signature" vazia: desactivar (os perfumes passam a Signature Feminino/Masculino).
const catSignature = catPorSlug.get("signature");
if (catSignature && catSignature.is_active) {
  plano.categoriasActualizadas.push({ id: catSignature.id, _desactivar: true });
}

for (const ref of DADOS.referencias) {
  const nome = nomeProduto(ref);
  const slug = slugCategoria(ref);
  const cat = catPorSlug.get(slug);

  // 1) legado por id
  let actual = ref.id_existente ? prodPorId.get(ref.id_existente) : null;
  // 2) já criado numa execução anterior (idempotência)
  if (!actual) actual = prodPorNome.get(norm(nome));

  if (actual) {
    const precisa =
      actual.name !== nome ||
      actual.description !== descricao(ref) ||
      estavel(actual.commercial_info ?? {}) !== estavel(comercial(ref)) ||
      (ref.novo && !actual.is_new) ||
      (cat && actual.category_id !== cat.id) ||
      !actual.category_id;
    (precisa ? plano.completar : plano.semAlteracao).push({ ref, id: actual.id, nome, motivo: !actual.category_id ? "sem categoria" : null });
    continue;
  }

  // Nome parecido já existente: não se cria outro (o legado já está mapeado
  // por id; se algum dia aparecer um nome oficial repetido, fica visível).
  const parecido = produtos.find((p) => norm(p.name) === norm(nome) && p.id !== actual?.id);
  if (parecido) {
    plano.saltar.push({ ref, id: parecido.id, nome, motivo: "já existe produto com o mesmo nome" });
    continue;
  }

  const sku = `INUKA-2026-${String(proximoSku).padStart(3, "0")}`;
  proximoSku += 1;
  plano.criar.push({ ref, nome, sku, slug });
}

// ------------------------------------------------------------------ relatório do plano
console.log(`\n=== ${APLICAR ? "A APLICAR" : "PLANO (dry-run)"} — perfumaria 2026 V4 ===`);
console.log(`Referências oficiais: ${DADOS.referencias.length}`);
console.log(`Categorias novas: ${plano.categoriasNovas.length} | actualizadas: ${plano.categoriasActualizadas.length}`);
console.log(`Completar existentes: ${plano.completar.length} | já correctos: ${plano.semAlteracao.length}`);
console.log(`Criar novos: ${plano.criar.length}`);
for (const c of plano.categoriasNovas) console.log(`  + categoria ${c.slug} (${c.sort_order})`);
for (const c of plano.categoriasActualizadas) console.log(`  ~ categoria ${c.id.slice(0, 8)} ${c.nome ?? c.slug ?? ""}${c._desactivar ? " (desactivar)" : ""}${c._soOrdem ? ` (ordem ${c.sort_order})` : ""}`);
for (const p of plano.completar) console.log(`  ~ ${p.id.slice(0, 8)} → ${p.nome}`);
for (const p of plano.criar) console.log(`  + ${p.sku} ${p.nome}  [${p.slug}] ${p.ref.preco_cliente} Kz`);

if (!APLICAR) {
  console.log("\nNada foi escrito. Corra com --aplicar para gravar.");
  process.exit(0);
}

// ------------------------------------------------------------------ aplicar categorias
const catIdPorSlug = new Map(categorias.map((c) => [c.slug, c.id]));

for (const c of plano.categoriasNovas) {
  const [novo] = await api("POST", "categories", {
    name: c.nome, slug: c.slug, description: c.descricao, sort_order: c.sort_order, is_active: true,
  });
  catIdPorSlug.set(c.slug, novo.id);
  console.log(`categoria criada ${c.slug}`);
}
for (const c of plano.categoriasActualizadas) {
  const corpo = {};
  if (c._desactivar) corpo.is_active = false;
  else if (c._soOrdem) corpo.sort_order = c.sort_order;
  else if (c._soNome) { corpo.name = c.nome; corpo.description = c.descricao; }
  else { corpo.name = c.nome; corpo.description = c.descricao; corpo.sort_order = c.sort_order; corpo.is_active = true; }
  await api("PATCH", `categories?id=eq.${c.id}`, corpo);
  console.log(`categoria actualizada ${c.id.slice(0, 8)} ${c.nome ?? ""}`);
}
for (const c of DADOS.categorias) {
  if (!catIdPorSlug.has(c.slug)) {
    const [row] = await api("GET", `categories?select=id&slug=eq.${c.slug}`);
    catIdPorSlug.set(c.slug, row.id);
  }
}

// ------------------------------------------------------------------ completar legados
for (const item of plano.completar) {
  const { ref, id } = item;
  const corpo = {
    name: item.nome,
    description: descricao(ref),
    commercial_info: comercial(ref),
    category_id: catIdPorSlug.get(slugCategoria(ref)),
  };
  if (ref.novo) corpo.is_new = true;
  await api("PATCH", `products?id=eq.${id}`, corpo);
  console.log(`completado ${id.slice(0, 8)} → ${item.nome}`);
}

// ------------------------------------------------------------------ criar novos
let criados = 0;
for (const item of plano.criar) {
  const { ref } = item;
  const [novo] = await api("POST", "products", {
    sku: item.sku,
    name: item.nome,
    description: descricao(ref),
    commercial_info: comercial(ref),
    category_id: catIdPorSlug.get(slugCategoria(ref)),
    official_price: ref.preco_cliente,
    promotional_price: null,
    is_active: true,
    is_featured: false,
    is_bestseller: false,
    is_new: Boolean(ref.novo),
  });
  criados += 1;

  if (!temInventario.has(novo.id)) {
    await api("POST", "inventory", {
      product_id: novo.id,
      quantity: 500,
      reserved_quantity: 0,
      low_stock_threshold: 5,
      warehouse_location: "Armazém-Sede",
      provincia_id: lojaLda.provincia_id,
      loja_id: lojaLda.id,
    });
    await api("POST", "inventory_movements", {
      product_id: novo.id,
      type: "adjustment",
      quantity: 500,
      previous_quantity: 0,
      new_quantity: 500,
      reference: "CATALOGO-2026-PERFUMARIA",
      notes: `Carga inicial da perfumaria 2026 V4 — ${ref.linha} ${ref.genero} (Armazém-Sede)`,
      provincia_id: lojaLda.provincia_id,
      loja_id: lojaLda.id,
    });
  }
  if (ref.preco_revenda && !temPreco.has(novo.id)) {
    await api("POST", "precos_revenda", {
      product_id: novo.id,
      preco: ref.preco_revenda,
      nota: "Tabela 2026 — preço de revenda",
    });
  }
  console.log(`criado ${item.sku} ${item.nome}`);
}
console.log(`\nFeito. Criados: ${criados}. Completados: ${plano.completar.length}. Categorias novas: ${plano.categoriasNovas.length}.`);
