/**
 * ABRE A CENTRAL DE PEDIDOS COM UMA SESSÃO REAL — servidor local + Supabase live.
 *
 * Constrói o cookie que o `@supabase/ssr` grava no browser a partir de uma
 * sessão obtida por password grant, pede a página como o browser pediria e
 * imprime os números que a página mostra. É o teste mais próximo do que o
 * gestor vê, sem abrir um browser.
 *
 * Uso: node scripts/ver-central-render.mjs [telefone] [password] [caminho]
 */
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";

const aqui = dirname(fileURLToPath(import.meta.url));
const env = {};
for (const linha of readFileSync(resolve(aqui, "../apps/web/.env.local"), "utf8").split(/\r?\n/)) {
  const m = linha.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
  if (m) env[m[1]] = m[2].replace(/^["']|["']$/g, "");
}

const URL_BASE = env.NEXT_PUBLIC_SUPABASE_URL;
const ANON = env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const ref = new URL(URL_BASE).hostname.split(".")[0];

const telefone = (process.argv[2] ?? "244923111333").replace(/^\+/, "");
const password = process.argv[3] ?? "Gestor2026!";
const caminho = process.argv[4] ?? "/gerente/pedidos";
const base = process.env.APP_BASE ?? "http://localhost:3105";

const r = await fetch(`${URL_BASE}/auth/v1/token?grant_type=password`, {
  method: "POST",
  headers: { apikey: ANON, "Content-Type": "application/json" },
  body: JSON.stringify({ email: `u${telefone}@inuka.ao`, password }),
});
const sessao = await r.json();
if (!sessao.access_token) {
  console.error("Login falhou:", r.status, JSON.stringify(sessao).slice(0, 200));
  process.exit(1);
}

const cookie = `sb-${ref}-auth-token=base64-${Buffer.from(JSON.stringify(sessao)).toString("base64url")}`;

const pagina = await fetch(base + caminho, { headers: { Cookie: cookie } });
const html = await pagina.text();
console.log("HTTP", pagina.status, "·", caminho, "· bytes", html.length);
if (pagina.status !== 200) {
  console.log(html.slice(0, 800));
  process.exit(1);
}

// Texto visível aproximado: tira tags e colapsa espaços.
const texto = html
  .replace(/<script[\s\S]*?<\/script>/g, " ")
  .replace(/<style[\s\S]*?<\/style>/g, " ")
  .replace(/<[^>]+>/g, "\n")
  .replace(/&nbsp;/g, " ")
  .replace(/&amp;/g, "&")
  .split("\n")
  .map((s) => s.trim())
  .filter(Boolean);

const interesse = /pedido|encomenda|adesão|solicita|pendente|total|aviso|dados|política|tabela|linha/i;
console.log("\n--- linhas com números ---");
for (let i = 0; i < texto.length; i++) {
  const l = texto[i];
  if (/^\d+$/.test(l) || (interesse.test(l) && l.length < 120)) {
    console.log(`${String(i).padStart(4)} | ${l}`);
  }
}
