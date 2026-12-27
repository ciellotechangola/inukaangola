/**
 * ESTATÍSTICAS E VISITAS DO SITE (0059) — contabilização real, anti-duplicado,
 * privacidade e permissões.
 *
 * O que este teste prova (PostgreSQL real, PGlite):
 *   1. uma visita válida é registada; recarregar (mesma sessão, mesmo caminho,
 *      < 5 s) não duplica; outro caminho ou outra sessão contam;
 *   2. caminho inválido é recusado e ecrã desconhecido cai em `site`;
 *   3. os indicadores vêm das linhas reais: visualizações, visitantes únicos,
 *      sessões, novos, recorrentes e online (últimos 5 minutos);
 *   4. o dia estatístico é o de Luanda (UTC+1): 00:30 de Luanda conta no dia
 *      certo, embora em UTC ainda seja o dia anterior;
 *   5. Natal e Ano Novo contam separados do site normal;
 *   6. as tabelas estão fechadas a `anon` e `authenticated` e as funções só
 *      podem ser chamadas pela `service_role`;
 *   7. a exportação devolve linhas anonimizadas (UUID truncado);
 *   8. a retenção apaga só o que é mais antigo do que os dias pedidos.
 *
 * Uso: node estatisticas_visitas.test.mjs ..
 */
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import path from "node:path";

const root = process.argv[2] ?? "..";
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

const j = (v) => JSON.stringify(v).replace(/'/g, "''");

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
for (const rel of [
  "tests/00_stub_supabase.sql",
  ...fs.readdirSync(dir).filter((f) => f.endsWith(".sql")).sort().map((f) => "migrations/" + f),
]) {
  await db.exec(fs.readFileSync(path.join(root, rel), "utf8").replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, ""));
}

const V1 = "11111111-1111-4111-8111-111111111111";
const V2 = "22222222-2222-4222-8222-222222222222";
const V3 = "33333333-3333-4333-8333-333333333333";
const S1 = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const S2 = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const S3 = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";

async function registar(params) {
  const r = await um(
    `SELECT public.registar_visita_site($1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8, $9, $10, $11) AS r`,
    [
      params.visitante ?? V1,
      params.sessao ?? S1,
      params.caminho ?? "/",
      params.ecra ?? "site",
      params.ref ?? null,
      params.origem ?? "Direto",
      params.dispositivo ?? "Computador",
      params.navegador ?? "Chrome",
      params.pais ?? null,
      params.regiao ?? null,
      params.cidade ?? null,
    ]
  );
  return r.r;
}

/* ------------------------------------------------- 1. registo e anti-duplicado */
let r = await registar({ caminho: "/" });
check("1. primeira visita registada", r.registada === true, JSON.stringify(r));

r = await registar({ caminho: "/" });
check("2. recarregar a mesma página (< 5 s) não duplica", r.registada === false && r.motivo === "duplicada", JSON.stringify(r));
check("3. só existe 1 linha após o recarregamento", Number((await um(`SELECT count(*) AS n FROM public.site_visits`)).n) === 1);

r = await registar({ caminho: "/catalogo" });
check("4. outro caminho na mesma sessão conta", r.registada === true);

r = await registar({ caminho: "/", sessao: S2, visitante: V2 });
check("5. outra sessão no mesmo caminho conta", r.registada === true);

r = await registar({ caminho: "sem-barra" });
check("6. caminho inválido é recusado", r.registada === false && r.motivo === "invalido", JSON.stringify(r));

r = await registar({ caminho: "/promocoes", sessao: S3, visitante: V3, ecra: "desconhecido" });
const ecraGravado = (await um(`SELECT ecra FROM public.site_visits WHERE sessao_id = '${S3}'`)).ecra;
check("7. ecrã desconhecido cai em «site»", r.registada === true && ecraGravado === "site", ecraGravado);

/* ------------------------------------- 2. ecrãs festivos contam em separado */
await exec(`DELETE FROM public.site_visits`);
await registar({ caminho: "/", sessao: S1, visitante: V1, ecra: "natal" });
await registar({ caminho: "/catalogo", sessao: S2, visitante: V2, ecra: "natal" });
await registar({ caminho: "/", sessao: S3, visitante: V3, ecra: "ano_novo" });
await registar({ caminho: "/", sessao: "dddddddd-dddd-4ddd-8ddd-dddddddddddd", visitante: "44444444-4444-4444-8444-444444444444", ecra: "site" });

const agora = (await um(`SELECT now() AS n`)).n;
const inicioHoje = (await um(`SELECT (date_trunc('day', (now() AT TIME ZONE 'UTC') + interval '1 hour') - interval '1 hour') AS i`)).i;
const fim = new Date(new Date(agora).getTime() + 60_000).toISOString();

let stats = (await um(`SELECT public.estatisticas_visitas($1::timestamptz, $2::timestamptz) AS r`, [inicioHoje, fim])).r;

check("8. visualizações totais = 4", Number(stats.totais.visualizacoes) === 4, JSON.stringify(stats.totais));
check("9. visitantes únicos = 4", Number(stats.totais.visitantes) === 4);
check("10. sessões = 4", Number(stats.totais.sessoes) === 4);
check("11. novos visitantes = 4", Number(stats.totais.novos) === 4);
check("12. recorrentes = 0", Number(stats.totais.recorrentes) === 0);
check("13. visitantes online = 4", Number(stats.totais.online) === 4);

const ecras = Object.fromEntries(stats.por_ecra.map((e) => [e.chave, Number(e.visualizacoes)]));
check("14. Natal conta 2 visualizações", ecras.natal === 2, JSON.stringify(ecras));
check("15. Ano Novo conta 1 visualização", ecras.ano_novo === 1);
check("16. site normal conta 1 visualização", ecras.site === 1);

check("17. por dia tem pelo menos 1 dia com 4 visualizações", stats.por_dia.some((d) => Number(d.visualizacoes) === 4), JSON.stringify(stats.por_dia));
const paginas = stats.por_pagina;
const totalPct = paginas.reduce((s, p) => s + Number(p.percentagem), 0);
check("18. percentagem das páginas soma ~100%", Math.abs(totalPct - 100) < 0.2, String(totalPct));
check("19. páginas agrupadas por caminho + ecrã (Natal e Ano Novo separados)", paginas.length === 4 && paginas.every((p) => Number(p.visualizacoes) === 1 && Number(p.percentagem) === 25) && paginas.some((p) => p.caminho === "/" && p.ecra === "natal") && paginas.some((p) => p.caminho === "/catalogo" && p.ecra === "natal"), JSON.stringify(paginas));
check("20. recentes vêm anonimizados (8 caracteres, sem UUID completo)", stats.recentes.length === 4 && stats.recentes.every((x) => x.visitante.length === 8), JSON.stringify(stats.recentes[0]));
check("21. recentes trazem o ecrã de cada visita", stats.recentes.some((x) => x.ecra === "natal") && stats.recentes.some((x) => x.ecra === "ano_novo"));

/* ------------------------------------------- 3. novos vs recorrentes e online */
// Um visitante antigo (há 10 dias) que volta hoje.
await exec(`DELETE FROM public.site_visits`);
await q(
  `INSERT INTO public.site_visits (visitante_id, sessao_id, caminho, ecra, origem, dispositivo, navegador, pais, regiao, cidade, criado_em)
   VALUES ($1::uuid, $2::uuid, '/', 'site', 'Google', 'Telemóvel', 'Chrome', 'Angola', 'LUA', 'Luanda', now() - interval '10 days')`,
  [V1, S1]
);
await registar({ caminho: "/catalogo", visitante: V1, sessao: S2, origem: "Google", dispositivo: "Telemóvel", navegador: "Chrome", pais: "Angola", regiao: "LUA", cidade: "Luanda" });
await registar({ caminho: "/", visitante: V2, sessao: S3, origem: "Facebook", dispositivo: "Computador", navegador: "Firefox", pais: "Angola", regiao: "BGO", cidade: "Benguela" });

stats = (await um(`SELECT public.estatisticas_visitas($1::timestamptz, $2::timestamptz) AS r`, [inicioHoje, fim])).r;
check("22. hoje: 2 visualizações, 2 visitantes, 2 sessões", Number(stats.totais.visualizacoes) === 2 && Number(stats.totais.visitantes) === 2 && Number(stats.totais.sessoes) === 2, JSON.stringify(stats.totais));
check("23. hoje: 1 novo (V2) e 1 recorrente (V1)", Number(stats.totais.novos) === 1 && Number(stats.totais.recorrentes) === 1, JSON.stringify(stats.totais));
check("24. online = 2 (a visita antiga não conta)", Number(stats.totais.online) === 2);

const disp = Object.fromEntries(stats.por_dispositivo.map((e) => [e.chave, Number(e.visualizacoes)]));
check("25. dispositivos separados (Telemóvel 1, Computador 1)", disp["Telemóvel"] === 1 && disp["Computador"] === 1, JSON.stringify(disp));
const orig = Object.fromEntries(stats.por_origem.map((e) => [e.chave, Number(e.visualizacoes)]));
check("26. origens separadas (Google 1, Facebook 1)", orig.Google === 1 && orig.Facebook === 1, JSON.stringify(orig));
const loc = stats.por_localizacao.map((e) => e.chave);
check("27. localizações aproximadas presentes", loc.includes("Luanda, LUA, Angola") && loc.includes("Benguela, BGO, Angola"), JSON.stringify(loc));
const paises = Object.fromEntries(stats.por_pais.map((e) => [e.chave, Number(e.visualizacoes)]));
check("28. países presentes (Angola 2)", paises.Angola === 2, JSON.stringify(paises));

// Período antigo: só a visita de há 10 dias.
const inicioAntigo = new Date(Date.now() - 11 * 86400_000).toISOString();
const fimAntigo = new Date(Date.now() - 9 * 86400_000).toISOString();
const statsAntigas = (await um(`SELECT public.estatisticas_visitas($1::timestamptz, $2::timestamptz) AS r`, [inicioAntigo, fimAntigo])).r;
check("29. período antigo: 1 visualização, 1 novo", Number(statsAntigas.totais.visualizacoes) === 1 && Number(statsAntigas.totais.novos) === 1 && Number(statsAntigas.totais.recorrentes) === 0, JSON.stringify(statsAntigas.totais));

/* --------------------------------------- 4. dia estatístico = dia de Luanda */
await exec(`DELETE FROM public.site_visits`);
// 2026-12-27 00:30 em Luanda = 2026-12-26 23:30 UTC.
await q(
  `INSERT INTO public.site_visits (visitante_id, sessao_id, caminho, criado_em)
   VALUES ($1::uuid, $2::uuid, '/', '2026-12-26 23:30:00+00'::timestamptz)`,
  [V1, S1]
);
const sLua = (await um(
  `SELECT public.estatisticas_visitas('2026-12-26 23:00:00+00'::timestamptz, '2026-12-27 23:00:00+00'::timestamptz) AS r`
)).r;
const diaLua = sLua.por_dia.find((d) => Number(d.visualizacoes) > 0)?.dia;
check("30. 23:30 UTC de dia 26 conta como dia 27 em Luanda", diaLua === "2026-12-27", JSON.stringify(sLua.por_dia));

/* ------------------------------------------- 5. exportação e retenção */
await exec(`DELETE FROM public.site_visits`);
await registar({ caminho: "/", visitante: V1, sessao: S1, origem: "Direto" });
await registar({ caminho: "/catalogo", visitante: V2, sessao: S2, origem: "Google" });
await q(
  `INSERT INTO public.site_visits (visitante_id, sessao_id, caminho, criado_em)
   VALUES ($1::uuid, $2::uuid, '/antigo', now() - interval '400 days')`,
  [V3, S3]
);

const linhas = await q(`SELECT * FROM public.visitas_site_exportar($1::timestamptz, $2::timestamptz, 100)`, [inicioHoje, fim]);
check("31. exportação devolve as 2 visitas de hoje", linhas.length === 2, String(linhas.length));
check("32. exportação trunca visitante e sessão (8 caracteres)", linhas.every((l) => l.visitante.length === 8 && l.sessao.length === 8));
const exportComLimite = await q(`SELECT * FROM public.visitas_site_exportar($1::timestamptz, $2::timestamptz, 1)`, [inicioAntigo, fim]);
check("33. exportação respeita o limite pedido", exportComLimite.length === 1);

const apagadas = Number((await um(`SELECT public.limpar_visitas_antigas(30) AS n`)).n);
check("34. retenção apaga a visita de 400 dias (1 linha)", apagadas === 1, String(apagadas));
check("35. as visitas recentes ficam", Number((await um(`SELECT count(*) AS n FROM public.site_visits`)).n) === 2);
const apagadas2 = Number((await um(`SELECT public.limpar_visitas_antigas(5) AS n`)).n);
check("36. mínimo de 30 dias: pedir 5 dias não apaga nada recente", apagadas2 === 0, String(apagadas2));

/* ------------------------------------------- 6. permissões e privacidade */
async function comoRole(role, fn) {
  await exec(`SET ROLE ${role};`);
  try { return await fn(); }
  catch (e) { return { erro: e.message }; }
  finally { await exec("RESET ROLE;"); }
}

const leituraAnon = await comoRole("anon", async () => {
  try { return { linhas: (await q(`SELECT * FROM public.site_visits`)).length }; }
  catch (e) { return { erro: e.message }; }
});
check("37. anon não lê site_visits (erro de permissão ou 0 linhas)", leituraAnon.erro || leituraAnon.linhas === 0, JSON.stringify(leituraAnon));

const leituraAuth = await comoRole("authenticated", async () => {
  try { return { linhas: (await q(`SELECT * FROM public.site_visits`)).length }; }
  catch (e) { return { erro: e.message }; }
});
check("38. authenticated não lê site_visits", leituraAuth.erro || leituraAuth.linhas === 0, JSON.stringify(leituraAuth));

const rpcAnon = await comoRole("anon", async () => {
  try { return (await um(`SELECT public.estatisticas_visitas(now() - interval '1 day', now()) AS r`)).r; }
  catch (e) { return { erro: e.message }; }
});
check("39. anon não executa estatisticas_visitas", rpcAnon && rpcAnon.erro, JSON.stringify(rpcAnon));

const rpcAuth = await comoRole("authenticated", async () => {
  try { return (await um(`SELECT public.registar_visita_site('${V1}'::uuid, '${S1}'::uuid, '/x') AS r`)).r; }
  catch (e) { return { erro: e.message }; }
});
check("40. authenticated não executa registar_visita_site", rpcAuth && rpcAuth.erro, JSON.stringify(rpcAuth));

const rpcService = await comoRole("service_role", async () => {
  try { return (await um(`SELECT public.estatisticas_visitas(now() - interval '1 day', now() + interval '1 minute') AS r`)).r; }
  catch (e) { return { erro: e.message }; }
});
check("41. service_role executa estatisticas_visitas", rpcService && rpcService.totais && Number(rpcService.totais.visualizacoes) === 2, JSON.stringify(rpcService).slice(0, 160));

const rlsAtiva = (await um(`SELECT relrowsecurity FROM pg_class WHERE relname = 'site_visits'`)).relrowsecurity;
const politicas = Number((await um(`SELECT count(*) AS n FROM pg_policies WHERE tablename = 'site_visits'`)).n);
check("42. RLS ligada e sem políticas abertas", rlsAtiva === true && politicas === 0, `rls=${rlsAtiva} politicas=${politicas}`);

const colunas = (await q(`SELECT column_name FROM information_schema.columns WHERE table_name = 'site_visits'`)).map((c) => c.column_name);
check("43. não existe coluna de IP", !colunas.some((c) => /ip|email|phone|telefone/i.test(c)), colunas.join(","));

console.log(`\nRESULTADO: ${failures === 0 ? "todos os testes passaram" : failures + " falha(s)"}`);
process.exit(failures ? 1 : 0);
