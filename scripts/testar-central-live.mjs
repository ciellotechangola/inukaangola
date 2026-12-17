/**
 * TESTE REAL DA CENTRAL DE PEDIDOS — com sessão de gestor, contra a base live.
 *
 * Faz login com uma conta de gestão (password grant), replica exactamente as
 * consultas de `central-pedidos-server.ts` e mostra o que o RLS deixa passar.
 *
 * Uso: node scripts/testar-central-live.mjs [telefone] [password]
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
const ANON = env.NEXT_PUBLIC_SUPABASE_ANON_KEY || env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
const SERVICE = env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_SECRET_KEY;

const telefone = process.argv[2] ?? "244923111333";
const password = process.argv[3] ?? "Gestor2026!";
const email = `u${telefone.replace(/^\+/, "")}@inuka.ao`;

const login = await fetch(`${URL_BASE}/auth/v1/token?grant_type=password`, {
  method: "POST",
  headers: { apikey: ANON, "Content-Type": "application/json" },
  body: JSON.stringify({ email, password }),
});
const sessao = await login.json();
if (!sessao.access_token) {
  console.error("Login falhou:", login.status, JSON.stringify(sessao).slice(0, 300));
  process.exit(1);
}

const JWT = sessao.access_token;
const H = { apikey: ANON, Authorization: `Bearer ${JWT}` };
console.log("Sessão:", sessao.user?.email, "| uid:", sessao.user?.id);

const perfil = await (await fetch(`${URL_BASE}/rest/v1/profiles?select=id,full_name,role,provincia_id&id=eq.${sessao.user.id}`, { headers: H })).json();
console.log("Perfil:", JSON.stringify(perfil));

async function ler(nome, caminho) {
  const r = await fetch(`${URL_BASE}/rest/v1/${caminho}`, { headers: H });
  const corpo = await r.text();
  let n = null;
  try {
    const j = JSON.parse(corpo);
    n = Array.isArray(j) ? j.length : null;
  } catch {}
  console.log(`${nome.padEnd(24)} HTTP ${r.status} · ${n === null ? corpo.slice(0, 200) : `${n} linhas`}`);
  return { ok: r.ok, dados: n === null ? null : JSON.parse(corpo) };
}

await ler("orders", "orders?select=id,reference,status,total_amount&order=created_at.desc&limit=60");
await ler("orders+itens", "orders?select=id,reference,itens:order_items(quantity,unit_price,product:products(name))&order=created_at.desc&limit=60");
await ler("order_status_history", "order_status_history?select=order_id,status,created_at&order=created_at.asc&limit=200");
await ler("revendedor_pedidos", "revendedor_pedidos?select=id,numero,status&order=created_at.desc&limit=60");
await ler("revendedor_pedidos+itens", "revendedor_pedidos?select=id,numero,itens:revendedor_pedido_itens(nome_produto,quantidade)&limit=60");
await ler("revendedor_candidaturas", "revendedor_candidaturas?select=id,nome,status&order=created_at.desc&limit=60");
await ler("reseller_applications", "reseller_applications?select=id,full_name,status&order=created_at.desc&limit=60");
await ler("conversations", "conversations?select=id,type,title&limit=80");
await ler("sequencias_rastreio", "sequencias_rastreio?select=*");

// Diagnóstico oficial (0045) com a sessão do gestor.
const diag = await fetch(`${URL_BASE}/rest/v1/rpc/diagnostico_rls`, {
  method: "POST",
  headers: { ...H, "Content-Type": "application/json" },
  body: "{}",
});
console.log("\ndiagnostico_rls HTTP", diag.status, JSON.stringify(await diag.json()).slice(0, 1500));
