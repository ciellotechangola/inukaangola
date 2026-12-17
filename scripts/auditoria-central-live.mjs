/**
 * AUDITORIA DA CENTRAL DE PEDIDOS — contra a base real (PostgREST + service_role).
 *
 * Só lê. Não escreve, não apaga, não cria. Serve para responder à única
 * pergunta que interessa quando a central mostra zero: «os dados existem e
 * estão escondidos, ou não existem?».
 *
 * Uso:  node scripts/auditoria-central-live.mjs
 * Lê apps/web/.env.local (URL + service role).
 */
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";

const aqui = dirname(fileURLToPath(import.meta.url));
const envPath = resolve(aqui, "../apps/web/.env.local");

const env = {};
for (const linha of readFileSync(envPath, "utf8").split(/\r?\n/)) {
  const m = linha.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
  if (m) env[m[1]] = m[2].replace(/^["']|["']$/g, "");
}

const URL_BASE = env.NEXT_PUBLIC_SUPABASE_URL;
const CHAVE = env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_SECRET_KEY;

if (!URL_BASE || !CHAVE) {
  console.error("Falta NEXT_PUBLIC_SUPABASE_URL ou SUPABASE_SERVICE_ROLE_KEY em apps/web/.env.local");
  process.exit(1);
}

const cabecalhos = {
  apikey: CHAVE,
  Authorization: `Bearer ${CHAVE}`,
  Prefer: "count=exact",
};

async function contar(tabela, filtro = "") {
  const url = `${URL_BASE}/rest/v1/${tabela}?select=*${filtro}&limit=1`;
  const r = await fetch(url, { headers: { ...cabecalhos, Range: "0-0" } });
  if (!r.ok) return { tabela, erro: `${r.status} ${(await r.text()).slice(0, 160)}` };
  const faixa = r.headers.get("content-range") ?? "";
  const total = Number(faixa.split("/")[1]);
  return { tabela, total: Number.isFinite(total) ? total : null };
}

const TABELAS = [
  "orders",
  "order_items",
  "order_status_history",
  "sequencias_rastreio",
  "revendedor_pedidos",
  "revendedor_pedido_itens",
  "revendedor_candidaturas",
  "reseller_applications",
  "revendedores",
  "precos_revenda",
  "conversations",
  "conversation_members",
  "messages",
  "notifications",
  "audit_logs",
  "profiles",
];

console.log("Base:", URL_BASE);
console.log("");
console.log("tabela".padEnd(26), "linhas");
console.log("-".repeat(40));
for (const t of TABELAS) {
  const r = await contar(t);
  console.log(t.padEnd(26), r.erro ? `ERRO ${r.erro}` : String(r.total));
}

console.log("\n--- Encomendas por estado ---");
const estados = ["pending", "confirmed", "preparing", "ready_pickup", "in_delivery", "completed", "cancelled"];
for (const e of estados) {
  const r = await contar("orders", `&status=eq.${e}`);
  console.log(e.padEnd(16), r.erro ?? r.total);
}

console.log("\n--- Encomendas por tipo_conta ---");
for (const t of ["cliente", "revendedor"]) {
  const r = await contar("orders", `&tipo_conta=eq.${t}`);
  console.log(t.padEnd(16), r.erro ?? r.total);
}

console.log("\n--- Pedidos de grosso por estado ---");
for (const e of ["novo", "em_analise", "cotado", "aprovado", "enviado", "entregue", "cancelado"]) {
  const r = await contar("revendedor_pedidos", `&status=eq.${e}`);
  console.log(e.padEnd(16), r.erro ?? r.total);
}

console.log("\n--- Candidaturas ---");
for (const [tabela, coluna] of [
  ["revendedor_candidaturas", "status"],
  ["reseller_applications", "status"],
]) {
  for (const e of ["novo", "em_contacto", "aprovado", "recusado", "pendente", "em_analise"]) {
    const r = await contar(tabela, `&${coluna}=eq.${e}`);
    if (!r.erro && r.total) console.log(`${tabela}.${e}`.padEnd(38), r.total);
  }
}

console.log("\n--- Últimas 15 encomendas (campos da central) ---");
const r = await fetch(
  `${URL_BASE}/rest/v1/orders?select=id,reference,tracking_code,status,total_amount,created_at,customer_id,tipo_conta,provincia_id&order=created_at.desc&limit=15`,
  { headers: cabecalhos }
);
if (r.ok) {
  for (const o of await r.json()) {
    console.log(
      [o.created_at?.slice(0, 19), o.reference, o.tracking_code ?? "-", o.status, o.tipo_conta ?? "-", o.total_amount]
        .join("  ")
    );
  }
} else {
  console.log("ERRO", r.status, (await r.text()).slice(0, 300));
}

console.log("\n--- Últimos 15 pedidos de grosso ---");
const g = await fetch(
  `${URL_BASE}/rest/v1/revendedor_pedidos?select=id,numero,status,total_unidades,valor_estimado,created_at,provincia_id&order=created_at.desc&limit=15`,
  { headers: cabecalhos }
);
if (g.ok) {
  for (const p of await g.json()) {
    console.log([p.created_at?.slice(0, 19), p.numero, p.status, p.total_unidades, p.valor_estimado].join("  "));
  }
} else {
  console.log("ERRO", g.status, (await g.text()).slice(0, 300));
}
