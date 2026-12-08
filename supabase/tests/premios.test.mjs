/**
 * Testes da área do colaborador (0038): elegibilidade automática, os cinco
 * valores do dinheiro e os prémios da marca.
 *
 * Corre sobre PostgreSQL real (PGlite), com as migrações todas aplicadas. O
 * objectivo não é testar a interface — é provar as contas, que é onde um erro
 * custa dinheiro a alguém.
 *
 *   node premios.test.mjs ..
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

async function exec(sql) {
  await db.exec(sql);
}

async function q(sql) {
  const r = await db.query(sql);
  return r.rows;
}

async function um(sql) {
  const rows = await q(sql);
  return rows[0];
}

async function asUser(userId, fn) {
  await exec("SET ROLE authenticated;");
  await q(`SELECT set_config('request.jwt.claim.sub', '${userId}', false);`);
  try {
    return await fn();
  } finally {
    await exec("RESET ROLE;");
    await q("SELECT set_config('request.jwt.claim.sub', '', false);");
  }
}

/** Uma RPC chamada por um utilizador — devolve a primeira linha. */
async function como(uid, sql) {
  return asUser(uid, async () => (await db.query(sql)).rows[0]);
}

async function erroComo(uid, name, sql, trecho) {
  await exec("SET ROLE authenticated;");
  await q(`SELECT set_config('request.jwt.claim.sub', '${uid}', false);`);
  try {
    await db.query(sql);
    check(name, false, "não gerou erro");
  } catch (e) {
    const msg = e.message || "";
    check(name, trecho ? msg.includes(trecho) : true, msg.slice(0, 140));
  } finally {
    await exec("RESET ROLE;");
    await q("SELECT set_config('request.jwt.claim.sub', '', false);");
  }
}

/* ------------------------------------------------------------------ setup */
const dir = path.join(root, "migrations");
for (const rel of [
  "tests/00_stub_supabase.sql",
  ...fs
    .readdirSync(dir)
    .filter((f) => f.endsWith(".sql"))
    .sort()
    .map((f) => "migrations/" + f),
]) {
  const sql = fs
    .readFileSync(path.join(root, rel), "utf8")
    .replace(/CREATE EXTENSION IF NOT EXISTS pgcrypto;/g, "");
  await db.exec(sql);
}

const SELLER = "aaaaaaaa-0000-0000-0000-000000000002";
const MANAGER = "aaaaaaaa-0000-0000-0000-000000000001";
const OUTRO = "aaaaaaaa-0000-0000-0000-000000000003";

// As migrações já semeiam as 21 províncias: usa-se uma delas em vez de criar
// outra (o nome é único, e criar «Luanda» outra vez rebentava o teste).
const PROV = (await um(`SELECT id FROM public.provincias WHERE codigo = 'LDA'`)).id;

await exec(`
  INSERT INTO auth.users (id) VALUES
    ('${MANAGER}'), ('${SELLER}'), ('${OUTRO}');

  -- O gatilho on_auth_user_created já cria o perfil; aqui só se acerta o
  -- papel e os dados, para não duplicar a chave.
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${MANAGER}', 'manager', 'Gestão Luanda', '+244923000001', '${PROV}'),
    ('${SELLER}',  'seller',  'Ana Vendedora', '+244923000002', '${PROV}'),
    ('${OUTRO}',   'seller',  'Bruno Novo',    '+244923000003', '${PROV}')
  ON CONFLICT (id) DO UPDATE
    SET role = EXCLUDED.role,
        full_name = EXCLUDED.full_name,
        phone = EXCLUDED.phone,
        provincia_id = EXCLUDED.provincia_id;

  -- A taxa pessoal manda no cálculo da comissão (fill_commission).
  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${SELLER}', 'LDA-001', 0.10),
    ('${OUTRO}',  'LDA-002', 0.10);

  INSERT INTO public.products (id, sku, name, official_price) VALUES
    ('bbbbbbbb-0000-0000-0000-000000000001', 'SKU-1', 'Perfume', 10000);
`);

/** Uma venda de 10.000 Kz por unidade → comissão de 1.000 Kz por unidade. */
async function venda(ref, seller, { pago = true, cancelada = false, unidades = 1 } = {}) {
  const estado = cancelada ? "cancelled" : "completed";
  // Desde a 0042 o estado da venda decide o pagamento: «pago» é a única
  // situação em que o dinheiro entrou. Estas vendas são fixtures de vendas já
  // validadas — o fluxo de validação tem os seus próprios testes.
  const estadoVenda = pago ? "pago" : "validada";
  const total = 10000 * unidades;
  await exec(`
    INSERT INTO public.sales (reference, seller_id, provincia_id, total_amount,
                              payment_status, status, estado_venda)
    VALUES ('${ref}', '${seller}', '${PROV}', ${total}, '${pago ? "paid" : "pending"}',
            '${estado}', '${estadoVenda}');
    INSERT INTO public.sale_items (sale_id, product_id, quantity, unit_price, total_price)
    SELECT id, 'bbbbbbbb-0000-0000-0000-000000000001', ${unidades}, 10000, ${total}
    FROM public.sales WHERE reference = '${ref}';
  `);
}

/* ------------------------------------- 1. cinco vendas válidas já pagas */
for (let i = 1; i <= 5; i++) await venda(`VD-${i}`, SELLER, { pago: true });

let resumo = (await como(SELLER, `SELECT public.levantamento_resumo('${SELLER}') AS r`)).r;
check("1. 5 vendas válidas contam", Number(resumo.vendas_validas) === 5, String(resumo.vendas_validas));
check("1. fica elegível", resumo.habilitado === true);
check("1. situação «elegivel»", resumo.situacao === "elegivel", resumo.situacao);
check("1. disponível = 5 × 1.000", Number(resumo.disponivel) === 5000, String(resumo.disponivel));
check("1. total ganho = confirmadas", Number(resumo.total_ganho) === 5000, String(resumo.total_ganho));
check("1. saldo contabilístico = confirmadas − pago", Number(resumo.saldo_contabilistico) === 5000);
check("1. pode levantar", resumo.pode_levantar === true);

/* ------------------------ 2 e 3. mais vendas, duas por liquidar */
await venda("VD-6", SELLER, { pago: false });
await venda("VD-7", SELLER, { pago: false });

resumo = (await como(SELLER, `SELECT public.levantamento_resumo('${SELLER}') AS r`)).r;
check("2. 7 vendas válidas", Number(resumo.vendas_validas) === 7, String(resumo.vendas_validas));
check("2. 5 pagas e 2 pendentes", Number(resumo.vendas_pagas) === 5 && Number(resumo.vendas_pendentes) === 2);
check("2. continua elegível", resumo.habilitado === true);
check("2. pendentes NÃO entram no disponível", Number(resumo.disponivel) === 5000, String(resumo.disponivel));
check("2. comissões pendentes = 2.000", Number(resumo.comissoes_pendentes) === 2000, String(resumo.comissoes_pendentes));
check("2. total ganho = 7.000", Number(resumo.total_ganho) === 7000, String(resumo.total_ganho));
check("2. valor de venda pendente = 20.000", Number(resumo.valor_pendente) === 20000, String(resumo.valor_pendente));
check("2. sinaliza pagamentos pendentes", resumo.tem_pendentes === true);

/* ------------- 2b. mais de 5 vendas, todas pagas: nada fica retido ---------- */
const OUTRO2 = "aaaaaaaa-0000-0000-0000-000000000004";
await exec(`
  INSERT INTO auth.users (id) VALUES ('${OUTRO2}');
  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${OUTRO2}', 'seller', 'Carla Pontual', '+244923000004', '${PROV}')
  ON CONFLICT (id) DO UPDATE
    SET role = 'seller', full_name = 'Carla Pontual',
        phone = '+244923000004', provincia_id = '${PROV}';
  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${OUTRO2}', 'LDA-003', 0.10)
  ON CONFLICT (id) DO UPDATE SET commission_rate = 0.10;
`);
for (let i = 1; i <= 6; i++) await venda(`VD-C${i}`, OUTRO2, { pago: true });

const pontual = (await como(OUTRO2, `SELECT public.levantamento_resumo('${OUTRO2}') AS r`)).r;
check("2b. 6 vendas válidas, todas pagas", Number(pontual.vendas_validas) === 6 && Number(pontual.vendas_pendentes) === 0);
check("2b. disponível = tudo o que ganhou", Number(pontual.disponivel) === 6000, String(pontual.disponivel));
check("2b. sem pendências assinaladas", pontual.tem_pendentes === false);
check("2b. situação «elegivel»", pontual.situacao === "elegivel", pontual.situacao);

/* --------------------------- 4. venda anulada sai da conta das vendas */
await venda("VD-8", SELLER, { pago: false, cancelada: true });

resumo = (await como(SELLER, `SELECT public.levantamento_resumo('${SELLER}') AS r`)).r;
check("4. venda anulada não conta como válida", Number(resumo.vendas_validas) === 7, String(resumo.vendas_validas));
check("4. comissão anulada fora do pendente", Number(resumo.comissoes_pendentes) === 2000, String(resumo.comissoes_pendentes));

/* ------------------------------- 5. quem já levantou não recomeça do zero */
await exec(`
  INSERT INTO public.commission_payouts (seller_id, provincia_id, amount, method, paid_at)
  VALUES ('${SELLER}', '${PROV}', 1000, 'xpress', now());

  INSERT INTO public.levantamentos (seller_id, provincia_id, valor, metodo, estado)
  VALUES ('${SELLER}', '${PROV}', 500, 'xpress', 'pendente');
`);

resumo = (await como(SELLER, `SELECT public.levantamento_resumo('${SELLER}') AS r`)).r;
check("5. já levantado = 1.000", Number(resumo.total_pago) === 1000, String(resumo.total_pago));
check("5. reservado = 500", Number(resumo.reservado) === 500, String(resumo.reservado));
check("5. contabilístico = 4.000", Number(resumo.saldo_contabilistico) === 4000, String(resumo.saldo_contabilistico));
check("5. disponível = 3.500", Number(resumo.disponivel) === 3500, String(resumo.disponivel));
check("5. continua elegível depois de levantar", resumo.habilitado === true);

/* ---------------------- 6. quem só tem vendas por pagar não desbloqueia */
await venda("VD-B1", OUTRO, { pago: false });

const novo = (await como(OUTRO, `SELECT public.levantamento_resumo('${OUTRO}') AS r`)).r;
check("6. uma venda válida ainda não desbloqueia", novo.habilitado === false);
check("6. faltam 4 vendas", Number(novo.vendas_faltas ?? novo.vendas_faltam) === 4, String(novo.vendas_faltam));
check("6. situação «faltam_vendas»", novo.situacao === "faltam_vendas", novo.situacao);
check("6. disponível a zero", Number(novo.disponivel) === 0);

// A mensagem do pedido fala em «vendas válidas», não em «pagas»: era o que
// fazia alguém com 7 vendas ler «faltam 0 vendas pagas» e não entender nada.
await erroComo(
  OUTRO,
  "6. o pedido explica que faltam vendas válidas",
  `SELECT public.solicitar_levantamento(1000, 'xpress', NULL, NULL, 'receber', NULL)`,
  "vendas válidas"
);

// Com 7 vendas válidas mas 2 clientes por pagar, o tecto é o confirmado:
// 3.500 Kz. Pedir 4.000 Kz é recusado — e não por causa das vendas.
await erroComo(
  SELLER,
  "6. o pendente do cliente não vira saldo levantável",
  `SELECT public.solicitar_levantamento(4000, 'xpress', '{"titular":"Ana","telefone":"923"}', NULL, 'receber', NULL)`,
  "superior ao disponível"
);

/* ----------------------------------------- 7. prémios: gestão atribui */
const premio = (
  await como(
    MANAGER,
    `SELECT public.atribuir_premio(
       '${SELLER}', '2026-11-18', 'Prémio de Desempenho',
       15000, NULL,
       'Excelente desempenho nas vendas e dedicação à marca INUKA Angola.',
       'Parabéns! Foste um dos colaboradores que mais se destacou neste mês.'
     ) AS p`
  )
).p;

check("7. prémio criado", !!premio.id, premio.referencia);
check("7. mês normalizado ao dia 1", String(premio.mes).startsWith("2026-11-01"), premio.mes);
check("7. estado inicial «atribuido»", premio.estado === "atribuido");

const notif = await um(`
  SELECT count(*)::int AS n FROM public.notifications
  WHERE user_id = '${SELLER}' AND type = 'premio'
`);
check("7. colaborador notificado", notif.n === 1, String(notif.n));

/* ---------------------------------- 8. colaborador consulta o prémio */
const meus = (await como(SELLER, `SELECT public.meus_premios() AS p`)).p;
check("8. o colaborador vê 1 prémio", meus.premios.length === 1, String(meus.premios.length));
check(
  "8. traz nome, valor, motivo e mensagem",
  meus.premios[0].nome === "Prémio de Desempenho" &&
    Number(meus.premios[0].valor) === 15000 &&
    meus.premios[0].motivo.includes("Excelente desempenho") &&
    meus.premios[0].mensagem.includes("Parabéns")
);
check("8. traz quem atribuiu", meus.premios[0].atribuido_por === "Gestão Luanda", meus.premios[0].atribuido_por);
check("8. conta como novo", meus.nao_vistos === 1, String(meus.nao_vistos));

await como(SELLER, `SELECT public.marcar_premios_vistos()`);
const depois = (await como(SELLER, `SELECT public.meus_premios() AS p`)).p;
check("8. depois de abrir deixa de ser novo", depois.nao_vistos === 0, String(depois.nao_vistos));

/* ---------------------------------------- 9. estado do prémio avança */
const mudado = (await como(MANAGER, `SELECT public.mudar_estado_premio('${premio.id}', 'disponivel') AS p`)).p;
check("9. passa a disponível", mudado.estado === "disponivel");
const notif2 = await um(`
  SELECT count(*)::int AS n FROM public.notifications
  WHERE user_id = '${SELLER}' AND type = 'premio'
`);
check("9. aviso de prémio disponível", notif2.n === 2, String(notif2.n));

/* ------------------------------- 10. regras: duplicados e permissões */
await erroComo(
  MANAGER,
  "10. prémio repetido no mesmo mês é recusado",
  `SELECT public.atribuir_premio('${SELLER}', '2026-11-02', 'Prémio de Desempenho',
     5000, NULL, 'Repetido', NULL)`,
  "Já existe um prémio"
);

await erroComo(
  MANAGER,
  "10. prémio sem valor nem benefício é recusado",
  `SELECT public.atribuir_premio('${SELLER}', '2026-10-01', 'Sem conteúdo',
     0, NULL, 'Nada', NULL)`,
  "valor ou descreva o benefício"
);

const premioPago = (
  await como(
    MANAGER,
    `SELECT public.atribuir_premio('${SELLER}', '2026-09-01', 'Bónus de Arranque',
       5000, NULL, 'Primeiro mês completo', NULL, 'pago') AS p`
  )
).p;
await erroComo(
  MANAGER,
  "10. prémio pago não se apaga",
  `SELECT public.eliminar_premio('${premioPago.id}')`,
  "não se apaga"
);

await erroComo(
  SELLER,
  "10. colaborador não vê a gestão de prémios",
  `SELECT public.premios_gestao()`,
  "Apenas a gestão"
);

const outroVendedor = (await como(OUTRO, `SELECT public.meus_premios() AS p`)).p;
check("10. cada colaborador só vê os seus prémios", outroVendedor.premios.length === 0, String(outroVendedor.premios.length));

const leituraAlheia = await asUser(OUTRO, async () => {
  const r = await db.query(`SELECT count(*)::int AS n FROM public.colaborador_premios`);
  return r.rows[0].n;
});
check("10. RLS esconde prémios de outra pessoa", Number(leituraAlheia) === 0, String(leituraAlheia));

/* ------------------------------------ 11. gestão: lista e âmbito certo */
const gestao = (await como(MANAGER, `SELECT public.premios_gestao() AS p`)).p;
check("11. a gestão vê os 2 prémios", gestao.linhas.length === 2, String(gestao.linhas.length));
check("11. total atribuído = 20.000", Number(gestao.totais.valor) === 20000, String(gestao.totais.valor));
check(
  "11. um entregue/pago e um por entregar",
  Number(gestao.totais.entregues) === 1 && Number(gestao.totais.por_entregar) === 1,
  JSON.stringify(gestao.totais)
);

const daPessoa = (await como(MANAGER, `SELECT public.premios_gestao('${SELLER}') AS p`)).p;
check("11. filtro por colaborador", daPessoa.linhas.length === 2, String(daPessoa.linhas.length));

const semNada = (await como(MANAGER, `SELECT public.premios_gestao(NULL, 'entregue') AS p`)).p;
check("11. filtro por estado", semNada.linhas.length === 0, String(semNada.linhas.length));

/* ------------------------- 12. o prémio não mexe no saldo de comissões */
const final = (await como(SELLER, `SELECT public.levantamento_resumo('${SELLER}') AS r`)).r;
check("12. prémios não entram no disponível", Number(final.disponivel) === 3500, String(final.disponivel));
check("12. prémios não entram no total de comissões", Number(final.total_ganho) === 7000, String(final.total_ganho));

/* --------------------------------- 13. o prémio vai para os dois feeds */
const feeds = await q(`
  SELECT id, kind, title, subtitle, body, provincia_id, status, allow_comments
  FROM public.content_items
  WHERE metadata->>'premio_id' = '${premio.id}'
  ORDER BY kind
`);
check("13. um prémio publica 2 conteúdos", feeds.length === 2, String(feeds.length));

const interno = feeds.find((f) => f.kind === "comunicado");
const publico = feeds.find((f) => f.kind === "premio");

check("13. um deles é comunicado (Feed Inuka)", !!interno);
check("13. o outro é do tipo premio (Feed Clientes)", !!publico);
check("13. ambos publicados", feeds.every((f) => f.status === "publicado"));
check(
  "13. o interno fica na província do colaborador",
  interno?.provincia_id === PROV,
  String(interno?.provincia_id)
);
check(
  "13. o público é nacional (sem província)",
  publico?.provincia_id === null,
  String(publico?.provincia_id)
);
check(
  "13. o interno traz o nome completo",
  String(interno?.body ?? "").includes("Ana Vendedora")
);
check(
  "13. o público traz só o primeiro nome",
  String(publico?.body ?? "").includes("Ana") &&
    !String(publico?.body ?? "").includes("Vendedora")
);
check(
  "13. o título diz o prémio e o mês",
  String(publico?.title ?? "").includes("Prémio de Desempenho") &&
    String(publico?.title ?? "").includes("novembro de 2026"),
  String(publico?.title)
);
check("13. o público não aceita comentários", publico?.allow_comments === false);

// O que um visitante sem conta vê. É o teste que importa: o feed público é
// aberto e é lá que o reconhecimento tem de aparecer. `SET ROLE` vai em
// `exec` e não na mesma consulta — o PGlite recusa dois comandos num
// prepared statement.
async function comoAnon(sql) {
  await exec("SET ROLE anon;");
  try {
    return await um(sql);
  } finally {
    await exec("RESET ROLE;");
  }
}

const anonPremios = await comoAnon(`
  SELECT count(*)::int AS n
  FROM jsonb_array_elements(public.conteudo_feed('premio', 20)) AS e
  WHERE e->>'id' = '${publico.id}'
`);
check("13. o visitante sem sessão vê o prémio", anonPremios.n === 1, String(anonPremios.n));

const anonComunicados = await comoAnon(`
  SELECT count(*)::int AS n
  FROM jsonb_array_elements(public.conteudo_feed('comunicado', 20)) AS e
  WHERE e->>'id' = '${interno.id}'
`);
check("13. o comunicado continua interno", anonComunicados.n === 0, String(anonComunicados.n));

// Apagar o prémio tira-o do feed — arquivado, não apagado, para não levar atrás
// as reacções e os comentários que já tenha.
const apagavel = (
  await como(
    MANAGER,
    `SELECT public.atribuir_premio('${OUTRO}', '2026-08-01', 'Prémio Descartável',
       3000, NULL, 'Para testar o arquivo', NULL) AS p`
  )
).p;
await como(MANAGER, `SELECT public.eliminar_premio('${apagavel.id}')`);
const arquivados = await um(`
  SELECT count(*)::int AS n FROM public.content_items
  WHERE metadata->>'premio_id' = '${apagavel.id}' AND status = 'arquivado'
`);
check("13. apagar o prémio arquiva os conteúdos", arquivados.n === 2, String(arquivados.n));

/* ------------------------------------------------------------- resultado */
console.log(
  failures === 0
    ? "\nTodos os testes da área do colaborador passaram."
    : `\n${failures} teste(s) falharam.`
);
process.exit(failures === 0 ? 0 : 1);
