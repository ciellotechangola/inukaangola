/**
 * Preço editável na venda (0040 + 0041).
 *
 * O que se prova aqui é a parte que custa dinheiro: o preço escrito tem de
 * chegar ao total, à comissão e ao saldo de quem vendeu — e não pode mexer no
 * preço oficial do catálogo. A 0041 abriu o campo a quem regista a venda, por
 * isso o colaborador também o usa.
 *
 *   node preco_negociado.test.mjs ..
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
  return (await q(sql))[0];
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

/** Regista uma venda como `uid`; devolve a resposta ou o erro. */
async function vender(uid, itens, sellerId = null) {
  return asUser(uid, async () => {
    try {
      const payload = JSON.stringify(itens).replace(/'/g, "''");
      const { rows } = await db.query(
        `SELECT public.register_sale('${payload}'::jsonb, NULL, 'cash', 'paid', NULL, NULL, $1) AS r`,
        [sellerId]
      );
      return { ok: rows[0].r };
    } catch (e) {
      return { erro: e.message, codigo: e.code };
    }
  });
}

/**
 * Valida e confirma o pagamento de uma venda, como a gestão faz desde a 0042.
 * Sem isto a venda fica pendente de validação e não gera comissão nenhuma.
 *
 * Desde a 0046 a venda registada pela própria gestão já nasce validada: nesse
 * caso só falta confirmar o pagamento, e validar outra vez é recusado.
 */
async function aprovar(saleId) {
  return asUser(MANAGER, async () => {
    try {
      await db.query(`SELECT public.validar_venda($1, 'validada', NULL)`, [saleId]);
    } catch (e) {
      if (!/já está validada/i.test(e.message)) throw e;
    }
    await db.query(`SELECT public.confirmar_pagamento_venda($1)`, [saleId]);
  });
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
const PROD = "bbbbbbbb-0000-0000-0000-000000000001";

const PROV = (await um(`SELECT id FROM public.provincias WHERE codigo = 'LDA'`)).id;

await exec(`
  INSERT INTO auth.users (id) VALUES ('${MANAGER}'), ('${SELLER}');

  INSERT INTO public.profiles (id, role, full_name, phone, provincia_id) VALUES
    ('${MANAGER}', 'manager', 'Gestão Luanda', '+244923000001', '${PROV}'),
    ('${SELLER}',  'seller',  'Ana Vendedora', '+244923000002', '${PROV}')
  ON CONFLICT (id) DO UPDATE
    SET role = EXCLUDED.role, full_name = EXCLUDED.full_name,
        phone = EXCLUDED.phone, provincia_id = EXCLUDED.provincia_id;

  INSERT INTO public.seller_profiles (id, code, commission_rate) VALUES
    ('${SELLER}', 'LDA-001', 0.10)
  ON CONFLICT (id) DO UPDATE SET commission_rate = 0.10;

  INSERT INTO public.products (id, sku, name, official_price)
  VALUES ('${PROD}', 'SKU-1', 'Perfume', 10000);
`);

/* ------------------------- 1. sem preço na linha: catálogo, como sempre */
const normal = await vender(SELLER, [{ product_id: PROD, quantity: 1 }]);
check("1. o colaborador regista ao preço de catálogo", normal.ok?.total == 10000, JSON.stringify(normal));
check("1. nasce por validar", normal.ok?.estado === "pendente_validacao", String(normal.ok?.estado));
await aprovar(normal.ok.sale_id);
const linhaNormal = await um(`
  SELECT unit_price, product_snapshot->>'preco_tabela' AS tabela,
         product_snapshot->>'preco_negociado' AS negociado
  FROM public.sale_items WHERE sale_id = '${normal.ok.sale_id}'
`);
check("1. a linha fica com 10 000", Number(linhaNormal.unit_price) === 10000);
check("1. não é marcado como negociado", linhaNormal.negociado === "false");
const comissaoNormal = await um(`
  SELECT base_amount, amount FROM public.sale_commissions WHERE sale_id = '${normal.ok.sale_id}'
`);
check("1. a comissão é 10 % de 10 000", Number(comissaoNormal.amount) === 1000, String(comissaoNormal.amount));

/* ---------------------- 2. o colaborador escreve o preço que praticou */
const negociadaColab = await vender(SELLER, [{ product_id: PROD, quantity: 1, unit_price: 15000 }]);
check("2. o colaborador também negocia", negociadaColab.ok?.total == 15000, JSON.stringify(negociadaColab));
await aprovar(negociadaColab.ok.sale_id);
const linhaColab = await um(`
  SELECT unit_price, product_snapshot->>'preco_tabela' AS tabela,
         product_snapshot->>'preco_negociado' AS negociado
  FROM public.sale_items WHERE sale_id = '${negociadaColab.ok.sale_id}'
`);
check("2. a linha fica com o preço escrito", Number(linhaColab.unit_price) === 15000);
check("2. o catálogo não mexeu", Number(linhaColab.tabela) === 10000, String(linhaColab.tabela));
check("2. fica marcado como negociado", linhaColab.negociado === "true");

// O preço oficial do produto é o mesmo de antes das duas vendas.
const produto = await um(`SELECT official_price FROM public.products WHERE id = '${PROD}'`);
check("2. o preço oficial do catálogo não mudou", Number(produto.official_price) === 10000);

/* ----------------------------- 3. a gestão negoceia e tudo acompanha */
const negociada = await vender(
  MANAGER,
  [{ product_id: PROD, quantity: 2, unit_price: 15000 }],
  SELLER
);
check("3. a gestão regista ao preço combinado", negociada.ok?.total == 30000, JSON.stringify(negociada));
await aprovar(negociada.ok.sale_id);

const linhaNeg = await um(`
  SELECT unit_price, total_price,
         product_snapshot->>'preco_tabela' AS tabela,
         product_snapshot->>'preco_negociado' AS negociado
  FROM public.sale_items WHERE sale_id = '${negociada.ok.sale_id}'
`);
check("3. a linha fica com 15 000 × 2", Number(linhaNeg.unit_price) === 15000 && Number(linhaNeg.total_price) === 30000);
check("3. guarda o preço de tabela", Number(linhaNeg.tabela) === 10000, String(linhaNeg.tabela));
check("3. fica marcado como negociado", linhaNeg.negociado === "true", JSON.stringify(linhaNeg.negociado));

const comissaoNeg = await um(`
  SELECT base_amount, amount, status FROM public.sale_commissions WHERE sale_id = '${negociada.ok.sale_id}'
`);
check("3. a comissão sai do preço praticado", Number(comissaoNeg.amount) === 3000, String(comissaoNeg.amount));
check("3. sobre a base certa", Number(comissaoNeg.base_amount) === 30000, String(comissaoNeg.base_amount));

// O collaborator sees it: 1 000 + 1 500 + 3 000 = 5 500 Kz de comissão confirmada.
const resumo = await asUser(SELLER, async () => {
  const { rows } = await db.query(`SELECT public.levantamento_resumo('${SELLER}') AS r`);
  return rows[0].r;
});
check(
  "3. o saldo do colaborador reflecte o negociado",
  Number(resumo.total_ganho) === 5500,
  String(resumo.total_ganho)
);
check("3. e o disponível acompanha", Number(resumo.disponivel) === 5500, String(resumo.disponivel));

/* ----------------------------- 4. preço igual ao catálogo não é alteração */
const igual = await vender(SELLER, [{ product_id: PROD, quantity: 1, unit_price: 10000 }]);
check("4. preço igual ao catálogo passa sem guarda", igual.ok?.total == 10000, JSON.stringify(igual));
const linhaIgual = await um(`
  SELECT product_snapshot->>'preco_negociado' AS negociado
  FROM public.sale_items WHERE sale_id = '${igual.ok.sale_id}'
`);
check("4. e não conta como negociado", linhaIgual.negociado === "false");

/* ------------------------------------------- 5. valores que não são preço */
const texto = await vender(MANAGER, [{ product_id: PROD, quantity: 1, unit_price: "caro" }], SELLER);
check("5. texto não é preço", !texto.ok);
check("5. a base explica o erro", String(texto.erro ?? "").includes("Preço inválido"), texto.erro);

const zero = await vender(MANAGER, [{ product_id: PROD, quantity: 1, unit_price: 0 }], SELLER);
check("5. zero não é preço", !zero.ok);
check("5. a base diz que tem de ser maior", String(zero.erro ?? "").includes("maior que zero"), zero.erro);

// Vírgula decimal — quem escreve à mão usa vírgula, e recusar isso era
// um erro de quem programa, não de quem vende.
const virgula = await vender(MANAGER, [{ product_id: PROD, quantity: 1, unit_price: "12,50" }], SELLER);
check("5. vírgula decimal é aceite", virgula.ok?.total == 12.5, JSON.stringify(virgula));

/* ------------------------------------------------------------- resultado */
console.log(
  failures === 0
    ? "\nTodos os testes do preço negociado passaram."
    : `\n${failures} teste(s) falharam.`
);
process.exit(failures === 0 ? 0 : 1);
