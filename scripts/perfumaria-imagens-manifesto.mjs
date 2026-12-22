/**
 * MANIFESTO DAS FOTOGRAFIAS — PERFUMARIA CLASSIC 30 ml (INUKA-2026-082 a INUKA-2026-141).
 *
 * Gera `supabase/dados/perfumes-classic-imagens.json`: a lista oficial das 60
 * referências da missão fotográfica, com o estado de cada uma.
 *
 * O manifesto é a única fonte de verdade do carregador
 * (`scripts/fotos-perfumaria.mjs`): só entra uma fotografia quando o estado do
 * produto é `CARREGADA` (escrito pelo próprio carregador) ou quando o ficheiro
 * `imagens/perfumes-classic/<SKU>.jpg` existe e foi aprovado na verificação
 * manual (estado `FOTO_APROVADA`).
 *
 * Estados:
 *   PENDENTE_IMAGEM_REAL  nenhuma fotografia real e verificável foi encontrada
 *   FOTO_APROVADA         fotografia real aprovada, ficheiro pronto na pasta
 *   CARREGADA             fotografia carregada no Storage e associada ao produto
 *   REJEITADA             havia candidata, mas não passou na verificação
 *
 * Uso: node scripts/perfumaria-imagens-manifesto.mjs
 *      (reescreve o manifesto a partir da base; preserva estados CARREGADA)
 */
import fs from "node:fs";
import path from "node:path";

const RAIZ = process.cwd();
const FICHEIRO = path.join(RAIZ, "supabase/dados/perfumes-classic-imagens.json");
const PASTA_FOTOS = "imagens/perfumes-classic";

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
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` };

async function get(caminho) {
  const r = await fetch(`${BASE}/rest/v1/${caminho}`, { headers: H });
  const t = await r.text();
  if (!r.ok) throw new Error(`${r.status} ${t.slice(0, 300)}`);
  return JSON.parse(t);
}

/**
 * Evidência recolhida na pesquisa de 2026-12-21/22.
 * `verificacoes`: o que foi consultado para AQUELA referência (além da
 * verificação geral das fontes oficiais e dos motores de imagem).
 * `rejeitados`: candidatas concretas que foram descarregadas e vistas, com o
 * motivo de rejeição. Nenhuma delas foi carregada.
 */
const EVIDENCIA = {
  "INUKA-2026-085": {
    verificacoes: [
      "Ranxo (ranxo.co.mz) — página 'Perfume Billion for Her INUKA-30ml'",
      "Tish's Glamour (tishsglamour.com) — 'Billion For Her Parfum 30ml'",
      "KoraBuy (korabuy.com) — conjunto Ignite + Billion For Her",
      "Pesquisa de imagens DuckDuckGo",
    ],
    rejeitados: [
      {
        url: "https://www.ranxo.co.mz/wp-content/uploads/2021/09/tmp-cam-7235192990974262690.jpg",
        motivo:
          "A página diz 'Billion for Her', mas a fotografia mostra a caixa 'DIAMOND FOR HER'. Fotografia de telemóvel, 9 KB, fundo de balcão.",
      },
      {
        url: "https://tishsglamour.com/wp-content/uploads/2026/10/inuka-parfum-billion-for-her.jpg",
        motivo:
          "Cartaz publicitário gerado por inteligência artificial (modelo, selo 'PARFUM 30ml ORIGINAL'), não é fotografia real do produto.",
      },
      {
        url: "https://korabuy.com/wp-content/uploads/2026/02/cropped-cropped-ChatGPT-Image-6_02_2026-07_24_11.jpg",
        motivo: "Imagem gerada por IA (nome do ficheiro: ChatGPT-Image).",
      },
    ],
  },
  "INUKA-2026-115": {
    verificacoes: [
      "Ranxo (ranxo.co.mz) — página 'Perfume-Olympea – Inuka – 30ml'",
      "Pesquisa de imagens DuckDuckGo",
    ],
    rejeitados: [
      {
        url: "https://www.ranxo.co.mz/wp-content/uploads/2023/07/INUKAAAA.jpg",
        motivo:
          "Fotografia real de um frasco Classic da gama Red, mas a caixa e o frasco só dizem 'INUKA — Always With You / Parfum': não têm o nome da fragrância. A mesma fotografia serviria para qualquer perfume Red Range — identidade não confirmável.",
      },
    ],
  },
  "INUKA-2026-136": {
    verificacoes: [
      "Ranxo (ranxo.co.mz) — página 'Perfume-Only You For Him – 30ml'",
      "Bobshop (bobshop.co.za) — anúncio de perfumes INUKA 30 ml",
      "Pesquisa de imagens DuckDuckGo",
    ],
    rejeitados: [
      {
        url: "https://www.ranxo.co.mz/wp-content/uploads/2023/07/INUKAA.jpg",
        motivo:
          "Fotografia real de frasco Classic (gama Grey), sem nome de fragrância no frasco nem na caixa — não identifica 'Only You For HIM'.",
      },
      {
        url: "https://img.bobshop.co.za/image/upload/f_auto,q_auto:eco,c_fit,w_700,h_700,d_notfound.png/user_images/053/1461053/180526144416_Perfumes%20Images%202.jpg",
        motivo:
          "Fotografia de conjunto com vários frascos INUKA genéricos (sem nomes) sobre fundo azul; não é individual.",
      },
    ],
  },
  "INUKA-2026-125": {
    verificacoes: [
      "Publicação 'INUKA BE YOU FOR HIM Classic Grey Range' (INUKA Fragrances Namibia, Facebook)",
      "Pesquisa de imagens DuckDuckGo",
    ],
    rejeitados: [
      {
        url: "https://www.facebook.com/inukafragrancesbytinanamibia/posts/297577686359663/",
        motivo:
          "Fotografia de revendedor no Facebook; a imagem não é descarregável sem sessão e a publicação não mostra o nome da fragrância na embalagem.",
      },
    ],
  },
  "INUKA-2026-087": {
    verificacoes: ["Pesquisa de imagens DuckDuckGo", "Pinterest — pin 'Inuka Perfumes'"],
    rejeitados: [
      {
        url: "https://i.pinimg.com/originals/8d/74/e9/8d74e9aa5b6dad10e83693de7ac0e7ff.jpg",
        motivo:
          "Colagem promocional de revendedor ('Black Friday Specials — All Classic Perfumes', marca LiveCollage) com frascos genéricos sem nome de fragrância.",
      },
    ],
  },
};

const produtos = await get(
  "products?select=id,sku,name,commercial_info&sku=gte.INUKA-2026-082&sku=lte.INUKA-2026-141&order=sku&limit=200"
);
if (produtos.length !== 60) {
  throw new Error(`Esperava 60 produtos (INUKA-2026-082..141), encontrei ${produtos.length}`);
}

// Preserva o que o carregador já tiver escrito (fotografias carregadas).
let anterior = {};
if (fs.existsSync(FICHEIRO)) {
  try {
    const j = JSON.parse(fs.readFileSync(FICHEIRO, "utf8"));
    for (const p of j.produtos ?? []) anterior[p.sku] = p;
  } catch {
    anterior = {};
  }
}

const MOTIVO_BASE =
  "Sem fotografia individual da fragrância (a linha Classic não publica fotos por fragrância e o frasco/caixa não traz o nome do perfume). Preenchido com a fotografia oficial do frasco Classic 30 ml da gama correspondente.";

/**
 * Fotografia oficial do frasco Classic 30 ml por gama (género + cor).
 * Fonte: Aromas with Sylvia (aromaswithsylvia.co.za), revendedora INUKA, que
 * publica as fotografias oficiais dos frascos Classic por gama.
 * São fotografias reais do produto (fundo branco puro, 1024×1024; a gama Grey
 * masculina tem 600×600), mas NÃO identificam a fragrância: o frasco e a caixa
 * Classic só trazem a marca INUKA.
 */
const FOTOS_GAMA = {
  "Feminino|Grey": {
    ficheiro: "PULSFCLPF-Pulse-for-Her_-Perfume-30ml-Original.jpg",
    url: "https://aromaswithsylvia.co.za/wp-content/uploads/2025/11/PULSFCLPF-Pulse-for-Her_-Perfume-30ml-Original.jpg",
    descricao: "frasco Classic 30 ml feminino, gama Grey (tampa quadrada transparente)",
  },
  "Feminino|Blue": {
    ficheiro: "image-10.webp",
    url: "https://aromaswithsylvia.co.za/wp-content/uploads/2025/11/image-10.webp",
    descricao: "frasco Classic 30 ml feminino, gama Blue (azul)",
  },
  "Feminino|Red": {
    ficheiro: "image-73.webp",
    url: "https://aromaswithsylvia.co.za/wp-content/uploads/2025/11/image-73.webp",
    descricao: "frasco Classic 30 ml feminino, gama Red (vermelho)",
  },
  "Feminino|Pink": {
    ficheiro: "image-71.webp",
    url: "https://aromaswithsylvia.co.za/wp-content/uploads/2025/11/image-71.webp",
    descricao: "frasco Classic 30 ml feminino, gama Pink (rosa)",
  },
  "Masculino|Grey": {
    ficheiro: "image-5-1.jpeg",
    url: "https://aromaswithsylvia.co.za/wp-content/uploads/2025/11/image-5-1.jpeg",
    descricao: "frasco Classic 30 ml masculino, gama Grey (tampa cilíndrica prateada)",
  },
  "Masculino|Blue": {
    ficheiro: "image-25.webp",
    url: "https://aromaswithsylvia.co.za/wp-content/uploads/2025/11/image-25.webp",
    descricao: "frasco Classic 30 ml masculino, gama Blue (azul)",
  },
  "Masculino|Red": {
    ficheiro: "image-35.webp",
    url: "https://aromaswithsylvia.co.za/wp-content/uploads/2025/11/image-35.webp",
    descricao: "frasco Classic 30 ml masculino, gama Red (vermelho)",
  },
};

const lista = produtos.map((p) => {
  const ci = p.commercial_info ?? {};
  const ant = anterior[p.sku];
  const ev = EVIDENCIA[p.sku];
  const gama = ci.genero && ci.gama ? FOTOS_GAMA[`${ci.genero}|${ci.gama}`] : null;
  const base = {
    sku: p.sku,
    product_id: p.id,
    nome: p.name,
    linha: ci.linha ?? "Classic",
    genero: ci.genero ?? null,
    gama: ci.gama ?? null,
    estado: "PENDENTE_IMAGEM_REAL",
    motivo: MOTIVO_BASE,
    foto_tipo: gama ? "gama" : null,
    fonte: gama?.url ?? null,
    fonte_descricao: gama?.descricao ?? null,
    verificacoes: ev?.verificacoes ?? [],
    rejeitados: ev?.rejeitados ?? [],
    foto: null,
    carregada_em: null,
    url_publica: null,
  };
  if (ant && ant.estado === "CARREGADA") {
    return { ...base, ...ant, nome: p.name, product_id: p.id, fonte: base.fonte ?? ant.fonte };
  }
  return base;
});

const manifesto = {
  missao: "Fotografias reais — Perfumes Classic 30 ml (INUKA-2026-082 a INUKA-2026-141)",
  atualizado_em: new Date().toISOString(),
  pasta_fotos: PASTA_FOTOS,
  nomenclatura: "<SKU>.jpg — ex.: INUKA-2026-141.jpg (original intacto); versão tratada em tratadas/<SKU>.jpg (1000×1000, fundo #FFFFFF)",
  regras: [
    "Só fotografia real do produto (frasco e/ou caixa original). Proibido gerar imagens por IA.",
    "Fundo branco #FFFFFF, produto centralizado, frasco inteiro visível.",
    "Sem marcas de água, sem colagens publicitárias, sem fundos coloridos.",
    "Sem fotografia individual da fragrância, usa-se a fotografia oficial do frasco Classic 30 ml da gama (género + cor) — campo foto_tipo: 'gama'. O frasco/caixa Classic não traz o nome do perfume.",
    "Quando aparecer fotografia individual com o nome da fragrância, substitui-se a da gama e passa a foto_tipo: 'fragrancia'.",
  ],
  totais: {
    produtos: lista.length,
    carregadas: lista.filter((x) => x.estado === "CARREGADA").length,
    aprovadas: lista.filter((x) => x.estado === "FOTO_APROVADA").length,
    pendentes: lista.filter((x) => x.estado === "PENDENTE_IMAGEM_REAL").length,
    rejeitadas: lista.filter((x) => x.estado === "REJEITADA").length,
  },
  produtos: lista,
};

fs.writeFileSync(FICHEIRO, JSON.stringify(manifesto, null, 2) + "\n");
console.log(`Manifesto escrito: ${path.relative(RAIZ, FICHEIRO)}`);
console.log(manifesto.totais);
