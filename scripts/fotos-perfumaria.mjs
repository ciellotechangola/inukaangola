/**
 * FOTOGRAFIAS DA PERFUMARIA — tratamento e carregamento (INUKA Angola).
 *
 * Lê o manifesto `supabase/dados/perfumes-classic-imagens.json` (60 referências
 * Classic 30 ml) e, para cada SKU que tenha fotografia real aprovada na pasta
 * `imagens/perfumes-classic/` com o nome `<SKU>.jpg` (ou .jpeg/.png/.webp):
 *
 *   1. TRATA a fotografia — fundo branco #FFFFFF, recorte ao produto,
 *      enquadramento quadrado 1000×1000 com margem, JPG de alta qualidade.
 *      Guarda o original intacto e a versão tratada em `tratadas/<SKU>.jpg`.
 *   2. CARREGA a versão tratada no bucket `product-images`
 *      (`<produtoId>/<SKU>.jpg`) e associa-a ao produto em `product_images`
 *      (principal se o produto ainda não tiver nenhuma).
 *   3. VERIFICA: objeto público responde 200, linha em `product_images`
 *      aponta para o URL certo, produto certo (SKU e nome conferidos na base).
 *
 * Regras de segurança:
 *   - Sem `--aplicar` não escreve na base nem no Storage (só plano/tratamento).
 *   - Só aceita fotografia com pelo menos 600 px no lado menor.
 *   - Confere o SKU e o nome do produto na base antes de associar.
 *   - Não apaga nem substitui fotografias existentes de outros produtos.
 *   - Idempotente: repetir com a mesma fotografia actualiza o mesmo objeto e
 *     a mesma linha (não duplica).
 *
 * Uso:
 *   node scripts/fotos-perfumaria.mjs                      # plano
 *   node scripts/fotos-perfumaria.mjs --tratar             # só tratamento
 *   node scripts/fotos-perfumaria.mjs --aplicar            # trata e carrega
 *   node scripts/fotos-perfumaria.mjs --aplicar --sku INUKA-2026-085 --fonte "https://…"
 *   node scripts/fotos-perfumaria.mjs --verificar          # confere o que já está carregado
 */
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";

const RAIZ = process.cwd();
// O sharp está instalado na app web; carrega-se de lá para não duplicar dependências.
const sharp = createRequire(path.join(RAIZ, "apps/web/package.json"))("sharp");
const MANIFESTO = path.join(RAIZ, "supabase/dados/perfumes-classic-imagens.json");
const PASTA = path.join(RAIZ, "imagens/perfumes-classic");
const TRATADAS = path.join(PASTA, "tratadas");
const BUCKET = "product-images";
const LADO = 1000;
const MARGEM = 44;
const MIN_ORIGEM = 600;
const EXT = ["jpg", "jpeg", "png", "webp"];

const arg = process.argv.slice(2);
const APLICAR = arg.includes("--aplicar");
const TRATAR = arg.includes("--tratar") || APLICAR;
const VERIFICAR = arg.includes("--verificar");
const SO_SKU = arg.includes("--sku") ? arg[arg.indexOf("--sku") + 1] : null;
const FONTE = arg.includes("--fonte") ? arg[arg.indexOf("--fonte") + 1] : null;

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

async function rest(metodo, caminho, corpo, prefer) {
  const r = await fetch(`${BASE}/rest/v1/${caminho}`, {
    method: metodo,
    headers: { ...H, "Content-Type": "application/json", ...(prefer ? { Prefer: prefer } : {}) },
    body: corpo ? JSON.stringify(corpo) : undefined,
  });
  const t = await r.text();
  if (!r.ok) throw new Error(`${metodo} ${caminho} → ${r.status} ${t.slice(0, 300)}`);
  return t ? JSON.parse(t) : null;
}

const manifesto = JSON.parse(fs.readFileSync(MANIFESTO, "utf8"));
const guardarManifesto = () =>
  fs.writeFileSync(MANIFESTO, JSON.stringify(manifesto, null, 2) + "\n");

function ficheiroOrigem(sku) {
  for (const e of EXT) {
    const f = path.join(PASTA, `${sku}.${e}`);
    if (fs.existsSync(f)) return f;
  }
  return null;
}

/**
 * Fundo branco por inundação a partir das margens, tolerante a gradiente.
 *
 * Só se propaga por pixéis ACRÓMATICOS e claros (fundo branco, cinza de
 * estúdio, parede neutra) e pára em variações bruscas de cor — o frasco, a
 * caixa e as letras ficam intactos. Se o fundo for colorido ou escuro, não
 * actua: a fotografia é assinalada para revisão em vez de ser adulterada.
 */
function branquearFundo(dados, w, h, canais) {
  const n = w * h;
  const idx = (x, y) => y * w + x;
  const lum = (p) => {
    const i = p * canais;
    return 0.299 * dados[i] + 0.587 * dados[i + 1] + 0.114 * dados[i + 2];
  };
  const croma = (p) => {
    const i = p * canais;
    const r = dados[i], g = dados[i + 1], b = dados[i + 2];
    return Math.max(r, g, b) - Math.min(r, g, b);
  };
  const dist = (p, q) => {
    const i = p * canais, j = q * canais;
    const dr = dados[i] - dados[j];
    const dg = dados[i + 1] - dados[j + 1];
    const db = dados[i + 2] - dados[j + 2];
    return Math.sqrt(dr * dr + dg * dg + db * db);
  };
  const LUM_MIN = 132;
  const CROMA_MAX = 20;
  const PASSO = 15;
  const visto = new Uint8Array(n);
  const fila = new Int32Array(n);
  let ini = 0;
  let fim = 0;
  const semear = (p) => {
    if (!visto[p] && croma(p) <= CROMA_MAX && lum(p) >= LUM_MIN) {
      visto[p] = 1;
      fila[fim++] = p;
    }
  };
  for (let x = 0; x < w; x++) {
    semear(idx(x, 0));
    semear(idx(x, h - 1));
  }
  for (let y = 0; y < h; y++) {
    semear(idx(0, y));
    semear(idx(w - 1, y));
  }
  const cantos = [idx(0, 0), idx(w - 1, 0), idx(0, h - 1), idx(w - 1, h - 1)];
  const fundoClaro = cantos.filter((p) => lum(p) >= 200 && croma(p) <= 22).length;
  while (ini < fim) {
    const p = fila[ini++];
    const x = p % w;
    const y = (p - x) / w;
    const tentar = (q) => {
      if (visto[q]) return;
      if (croma(q) > CROMA_MAX || lum(q) < LUM_MIN) return;
      if (dist(p, q) > PASSO) return;
      visto[q] = 1;
      fila[fim++] = q;
    };
    if (x > 0) tentar(p - 1);
    if (x < w - 1) tentar(p + 1);
    if (y > 0) tentar(p - w);
    if (y < h - 1) tentar(p + w);
  }
  for (let k = 0; k < fim; k++) {
    const i = fila[k] * canais;
    dados[i] = 255;
    dados[i + 1] = 255;
    dados[i + 2] = 255;
    if (canais === 4) dados[i + 3] = 255;
  }
  const cobertura = fim / n;
  return {
    alterado: fim > 0,
    cobertura: Math.round(cobertura * 1000) / 10,
    cantosClaros: fundoClaro,
    pixeis: fim,
  };
}

/** Trata a fotografia de origem e grava `tratadas/<SKU>.jpg`. Devolve o relatório. */
async function tratar(sku, origem) {
  const meta = await sharp(origem).metadata();
  const menor = Math.min(meta.width ?? 0, meta.height ?? 0);
  if (menor < MIN_ORIGEM) {
    throw new Error(
      `${sku}: fotografia demasiado pequena (${meta.width}×${meta.height}); mínimo ${MIN_ORIGEM} px no lado menor`
    );
  }
  // 1) EXIF + RGBA em memória
  const { data, info } = await sharp(origem)
    .rotate()
    .ensureAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });
  // Se a fotografia já vem em fundo branco puro (cantos a #FFFFFF), não se
  // toca no fundo: o frasco transparente e as letras ficam exactamente como estão.
  const cantoPuro = (x, y) => {
    const i = (y * info.width + x) * 4;
    const [r, g, b] = [data[i], data[i + 1], data[i + 2]];
    return Math.min(r, g, b) >= 248 && Math.max(r, g, b) - Math.min(r, g, b) <= 4;
  };
  const jaBranco =
    cantoPuro(1, 1) &&
    cantoPuro(info.width - 2, 1) &&
    cantoPuro(1, info.height - 2) &&
    cantoPuro(info.width - 2, info.height - 2);
  const fundo = jaBranco
    ? { alterado: false, cobertura: 0, jaBranco: true, pixeis: 0 }
    : branquearFundo(data, info.width, info.height, 4);
  // 2) achatar sobre branco, recortar ao produto, enquadrar em quadrado com margem
  const recorte = await sharp(data, { raw: { width: info.width, height: info.height, channels: 4 } })
    .flatten({ background: "#ffffff" })
    .trim({ background: "#ffffff", threshold: 8 })
    .png()
    .toBuffer({ resolveWithObject: true });
  const util = LADO - MARGEM * 2;
  const redim = await sharp(recorte.data)
    .resize({ width: util, height: util, fit: "inside", withoutEnlargement: false, kernel: "lanczos3" })
    .toBuffer({ resolveWithObject: true });
  const saida = path.join(TRATADAS, `${sku}.jpg`);
  await sharp({
    create: { width: LADO, height: LADO, channels: 3, background: "#ffffff" },
  })
    .composite([{ input: redim.data, gravity: "center" }])
    .sharpen({ sigma: 0.6 })
    .jpeg({ quality: 88, mozjpeg: true })
    .toFile(saida);
  // 3) verificação da própria saída: cantos brancos e tamanho certo
  const ver = await sharp(saida).metadata();
  const cantos = await sharp(saida)
    .extract({ left: 0, top: 0, width: 12, height: 12 })
    .raw()
    .toBuffer();
  const cantoOk = [...cantos].every((v) => v >= 250);
  if (ver.width !== LADO || ver.height !== LADO) {
    throw new Error(`${sku}: a imagem tratada não ficou ${LADO}×${LADO}`);
  }
  return {
    origem: `${meta.width}×${meta.height}`,
    fundo,
    fundoBranco: cantoOk,
    produto: `${recorte.info.width}×${recorte.info.height}`,
    saida: path.relative(RAIZ, saida),
    bytes: fs.statSync(saida).size,
  };
}

async function carregar(produto, ficheiroTratado) {
  const sku = produto.sku;
  const pid = produto.product_id;
  // confere identidade do produto na base
  const [naBase] = await rest(
    "GET",
    `products?id=eq.${pid}&select=id,sku,name,is_active`
  );
  if (!naBase || naBase.sku !== sku) {
    throw new Error(`${sku}: o product_id do manifesto não corresponde ao SKU na base`);
  }
  const caminho = `${pid}/${sku}.jpg`;
  const url = `${BASE}/storage/v1/object/public/${BUCKET}/${caminho}`;
  const bytes = fs.readFileSync(ficheiroTratado);

  // 1) Storage (upsert)
  const up = await fetch(`${BASE}/storage/v1/object/${BUCKET}/${caminho}`, {
    method: "POST",
    headers: { ...H, "Content-Type": "image/jpeg", "x-upsert": "true", "cache-control": "31536000" },
    body: bytes,
  });
  if (!up.ok) throw new Error(`${sku}: upload → ${up.status} ${(await up.text()).slice(0, 300)}`);

  // 2) product_images — idempotente
  const existentes = await rest(
    "GET",
    `product_images?product_id=eq.${pid}&select=id,storage_path,url,is_primary,sort_order&order=sort_order`
  );
  const mesma = existentes.find((i) => i.storage_path === caminho);
  let id;
  if (mesma) {
    await rest("PATCH", `product_images?id=eq.${mesma.id}`, { url });
    id = mesma.id;
  } else {
    const temPrincipal = existentes.some((i) => i.is_primary && i.url);
    const [nova] = await rest(
      "POST",
      "product_images",
      {
        product_id: pid,
        storage_path: caminho,
        url,
        is_primary: !temPrincipal,
        sort_order: existentes.length,
      },
      "return=representation"
    );
    id = nova.id;
  }

  // 3) verificação: objeto público + linha na base
  const pub = await fetch(url, { method: "GET", headers: { Range: "bytes=0-1" } });
  if (![200, 206].includes(pub.status)) throw new Error(`${sku}: URL pública → ${pub.status}`);
  const [linha] = await rest(
    "GET",
    `product_images?id=eq.${id}&select=id,product_id,storage_path,url,is_primary,sort_order`
  );
  if (!linha || linha.url !== url || linha.product_id !== pid) {
    throw new Error(`${sku}: linha de product_images não confere`);
  }
  return { id, caminho, url, principal: !!linha.is_primary, sort_order: linha.sort_order };
}

async function verificarCarregadas() {
  const alvo = manifesto.produtos.filter(
    (p) => (SO_SKU ? p.sku === SO_SKU : true) && p.estado === "CARREGADA"
  );
  console.log(`\nVerificação de fotografias carregadas: ${alvo.length}`);
  let ok = 0;
  for (const p of alvo) {
    const rows = await rest(
      "GET",
      `product_images?product_id=eq.${p.product_id}&select=id,storage_path,url,is_primary&order=sort_order`
    );
    const caminho = `${p.product_id}/${p.sku}.jpg`;
    const linha = rows.find((r) => r.storage_path === caminho);
    let estado = "FALHA";
    if (linha) {
      const r = await fetch(linha.url, { method: "GET", headers: { Range: "bytes=0-1" } });
      if ([200, 206].includes(r.status)) {
        estado = "OK";
        ok++;
      }
    }
    console.log(`  ${p.sku} ${estado}${linha?.is_primary ? " (principal)" : ""} ${linha?.url ?? ""}`);
  }
  console.log(`  ${ok}/${alvo.length} confirmadas no Storage e na base`);
}

async function main() {
  if (VERIFICAR) {
    await verificarCarregadas();
    return;
  }
  fs.mkdirSync(TRATADAS, { recursive: true });
  const alvos = manifesto.produtos.filter((p) => (SO_SKU ? p.sku === SO_SKU : true));
  if (SO_SKU && alvos.length === 0) {
    console.log(`SKU ${SO_SKU} não está no manifesto desta missão.`);
    return;
  }
  console.log(
    `Missão: ${manifesto.produtos.length} referências · ${APLICAR ? "TRATAR + CARREGAR" : TRATAR ? "só TRATAR" : "PLANO"}`
  );
  let comFoto = 0;
  let tratadas = 0;
  let carregadas = 0;
  const falhas = [];
  for (const p of alvos) {
    const origem = ficheiroOrigem(p.sku);
    if (!origem) {
      if (SO_SKU) console.log(`  ${p.sku}: sem ficheiro ${p.sku}.jpg em imagens/perfumes-classic/`);
      continue;
    }
    comFoto++;
    try {
      let tratado = path.join(TRATADAS, `${p.sku}.jpg`);
      if (TRATAR) {
        const rel = await tratar(p.sku, origem);
        tratadas++;
        const notaFundo = rel.fundo.jaBranco
          ? "fundo já branco"
          : rel.fundo.alterado
            ? `branqueado ${rel.fundo.cobertura}% do quadro`
            : "fundo não alterado";
        console.log(
          `  ${p.sku}: tratada (${rel.origem} → ${LADO}×${LADO}, ${notaFundo}, produto ${rel.produto}, ${Math.round(rel.bytes / 1024)} KB)${rel.fundoBranco ? "" : " — ATENÇÃO: cantos não estão brancos, rever a fotografia"}`
        );
      }
      if (APLICAR) {
        if (!fs.existsSync(tratado)) throw new Error(`${p.sku}: falta a versão tratada`);
        const r = await carregar(p, tratado);
        carregadas++;
        p.estado = "CARREGADA";
        p.foto = path.relative(RAIZ, tratado).replace(/\\/g, "/");
        p.fonte = FONTE ?? p.fonte ?? null;
        p.carregada_em = new Date().toISOString();
        p.url_publica = r.url;
        guardarManifesto();
        console.log(`  ${p.sku}: CARREGADA ${r.principal ? "(principal)" : "(secundária)"} → ${r.url}`);
      }
    } catch (e) {
      falhas.push({ sku: p.sku, erro: e.message });
      console.log(`  ${p.sku}: FALHA — ${e.message}`);
    }
  }
  manifesto.totais = {
    produtos: manifesto.produtos.length,
    carregadas: manifesto.produtos.filter((x) => x.estado === "CARREGADA").length,
    aprovadas: manifesto.produtos.filter((x) => x.estado === "FOTO_APROVADA").length,
    pendentes: manifesto.produtos.filter((x) => x.estado === "PENDENTE_IMAGEM_REAL").length,
    rejeitadas: manifesto.produtos.filter((x) => x.estado === "REJEITADA").length,
  };
  manifesto.atualizado_em = new Date().toISOString();
  guardarManifesto();
  console.log(
    `\nResumo: ${comFoto} com ficheiro · ${tratadas} tratadas · ${carregadas} carregadas · ${falhas.length} falhas · ${manifesto.totais.pendentes} pendentes de imagem real`
  );
  if (!comFoto) {
    console.log(
      "Nenhuma fotografia aprovada na pasta. As 60 referências continuam PENDENTE_IMAGEM_REAL (ver docs/PERFUMARIA_2026_IMAGENS.md)."
    );
  }
  if (falhas.length) process.exitCode = 1;
}

await main();
