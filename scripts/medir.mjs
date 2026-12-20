/**
 * Diagnóstico de largura com sessão: que elementos passam da viewport?
 * Uso: node scripts/medir.mjs <email> <url> <largura> [screenshot.png]
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";

const [, , email, url, largura = "390", shot] = process.argv;

const env = Object.fromEntries(
  fs
    .readFileSync(path.join(process.cwd(), "apps/web/.env.local"), "utf8")
    .split("\n")
    .filter((l) => l.includes("=") && !l.trim().startsWith("#"))
    .map((l) => {
      const i = l.indexOf("=");
      return [l.slice(0, i).trim(), l.slice(i + 1).trim().replace(/^"|"$/g, "")];
    })
);

const BASE = env.NEXT_PUBLIC_SUPABASE_URL;
const KEY = env.SUPABASE_SERVICE_ROLE_KEY;
const REF = new URL(BASE).host.split(".")[0];
const COOKIE = `sb-${REF}-auth-token`;

const link = await fetch(`${BASE}/auth/v1/admin/generate_link`, {
  method: "POST",
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, "Content-Type": "application/json" },
  body: JSON.stringify({ type: "magiclink", email }),
}).then((r) => r.json());
const v = await fetch(`${BASE}/auth/v1/verify`, {
  method: "POST",
  headers: { apikey: KEY, "Content-Type": "application/json" },
  body: JSON.stringify({ type: "magiclink", token_hash: link.hashed_token }),
}).then((r) => r.json());
const valor = "base64-" + Buffer.from(JSON.stringify(v)).toString("base64url");

const port = 9400 + Math.floor(Math.random() * 400);
const perfil = path.join(os.tmpdir(), `inuka-chrome-${port}`);
const proc = spawn(
  "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
  [
    "--headless=new",
    `--remote-debugging-port=${port}`,
    `--user-data-dir=${perfil}`,
    "--no-first-run",
    "--hide-scrollbars",
    "--disable-gpu",
    `--window-size=${largura},900`,
    "about:blank",
  ],
  { stdio: "ignore" }
);

let alvo;
for (let i = 0; i < 80; i++) {
  try {
    const lista = await fetch(`http://127.0.0.1:${port}/json/list`).then((r) => r.json());
    alvo = lista.find((t) => t.type === "page");
    if (alvo) break;
  } catch {}
  await new Promise((r) => setTimeout(r, 200));
}
if (!alvo) {
  console.error("Chrome não abriu");
  proc.kill();
  process.exit(1);
}

const ws = new WebSocket(alvo.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener("open", r, { once: true }));

let seq = 0;
const erros = [];
function cdp(method, params = {}) {
  const id = ++seq;
  ws.send(JSON.stringify({ id, method, params }));
  return new Promise((resolve, reject) => {
    const on = (ev) => {
      const m = JSON.parse(ev.data);
      if (m.id !== id) return;
      ws.removeEventListener("message", on);
      m.error ? reject(new Error(m.error.message)) : resolve(m.result);
    };
    ws.addEventListener("message", on);
    setTimeout(() => reject(new Error(method + " timeout")), 40000);
  });
}
ws.addEventListener("message", (ev) => {
  const m = JSON.parse(ev.data);
  if (m.method === "Runtime.exceptionThrown") {
    erros.push(`exception: ${m.params?.exceptionDetails?.text ?? "?"}`.slice(0, 200));
  }
  if (m.method === "Runtime.consoleAPICalled" && m.params?.type === "error") {
    erros.push(`console.error: ${(m.params.args ?? []).map((a) => a.value ?? a.description ?? "").join(" ")}`.slice(0, 200));
  }
  if (m.method === "Log.entryAdded" && m.params?.entry?.level === "error") {
    erros.push(`log: ${m.params.entry.text}`.slice(0, 200));
  }
});

await cdp("Network.enable");
await cdp("Page.enable");
await cdp("Runtime.enable");
await cdp("Log.enable");
await cdp("Emulation.setDeviceMetricsOverride", {
  width: Number(largura),
  height: 900,
  deviceScaleFactor: 1,
  mobile: Number(largura) < 500,
});
await cdp("Network.clearBrowserCookies");
const origem = new URL(url);
await cdp("Network.setCookie", {
  name: COOKIE,
  value: valor,
  domain: origem.hostname,
  path: "/",
  secure: origem.protocol === "https:",
});
await cdp("Page.navigate", { url });
// Espera que a página deixe de estar no ecrã de carregamento (sessão + dados).
for (let i = 0; i < 40; i++) {
  await new Promise((r) => setTimeout(r, 500));
  const pronto = await cdp("Runtime.evaluate", {
    returnByValue: true,
    expression: `(() => document.querySelectorAll('article, main h1, main form').length > 0 && document.body.innerText.length > 400 && !/A CARREGAR/i.test(document.body.innerText))()`,
  });
  if (pronto.result?.value) break;
}
await new Promise((r) => setTimeout(r, 1500));

const { result } = await cdp("Runtime.evaluate", {
  returnByValue: true,
  expression: `(() => {
    const vw = document.documentElement.clientWidth;
    const largos = [];
    document.querySelectorAll('body *').forEach((el) => {
      const r = el.getBoundingClientRect();
      if (r.width === 0 || r.height === 0) return;
      const st = getComputedStyle(el);
      if (st.position === 'fixed' || st.visibility === 'hidden') return;
      if (r.right > vw + 1 || r.left < -1) {
        let p = el.parentElement, dentro = false;
        while (p && p !== document.body) {
          const ps = getComputedStyle(p);
          if (['auto','scroll','hidden','clip'].includes(ps.overflowX)) { dentro = true; break; }
          p = p.parentElement;
        }
        if (dentro) return;
        largos.push({ tag: el.tagName, cls: (el.className || '').toString().slice(0, 100), left: Math.round(r.left), right: Math.round(r.right), w: Math.round(r.width), txt: (el.textContent || '').trim().slice(0, 40) });
      }
    });
    return { vw, scroll: document.documentElement.scrollWidth, body: document.body.scrollWidth, n: largos.length, largos: largos.slice(0, 14), titulo: document.title };
  })()`,
});

console.log(JSON.stringify({ ...result.value, erros }, null, 1));
if (shot) {
  const s = await cdp("Page.captureScreenshot", { format: "png", captureBeyondViewport: false });
  fs.writeFileSync(shot, Buffer.from(s.data, "base64"));
  console.log("screenshot:", shot);
}
ws.close();
proc.kill();
setTimeout(() => process.exit(0), 300);
