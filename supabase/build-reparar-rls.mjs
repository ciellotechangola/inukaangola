/**
 * Gera `supabase/REPARAR_RLS.sql` — só as políticas e permissões de todas as
 * migrações, por ordem cronológica.
 *
 * PORQUÊ ISTO EXISTE
 * A 0002 (`0002_rls.sql`) tem um ciclo que faz `DROP POLICY` a **todas** as
 * políticas do esquema `public` e só recria as suas. Se a 0002 voltar a ser
 * executada depois de migrações posteriores (por exemplo colando a `parte-01`
 * depois da `parte-03`/`parte-04`), as políticas da 0021, 0023, 0025, 0026,
 * 0034… desaparecem. As tabelas ficam com RLS ligado e sem política → quem
 * entra vê **zero linhas**, o que parece perda de dados mas não é: os dados
 * continuam lá, só estão escondidos.
 *
 * PORQUÊ NÃO SE REEXECUTAM AS MIGRAÇÕES INTEIRAS
 * Reexecutar tudo é seguro (não há DML de topo), mas é lento e mexe em
 * funções e gatilhos que já estão certos. Aqui extrai-se **apenas**:
 *   - ALTER TABLE … ENABLE/DISABLE ROW LEVEL SECURITY
 *   - DROP POLICY / CREATE POLICY
 * Nenhuma destas instruções altera linhas. O script não pode apagar dados.
 *
 * PORQUÊ FICAM DE FORA OS `GRANT`
 * O ciclo da 0002 só mexe em políticas — nunca em privilégios. Os `GRANT` já
 * estão correctos na base (as tabelas respondem 200, não 403). Incluí-los só
 * acrescentava risco: migrações antigas concedem `EXECUTE` a assinaturas que
 * migrações posteriores alteraram (ex.: `register_sale`), e reaplicar esse
 * `GRANT` falha e parava o script inteiro a meio.
 *
 * Uso:  node supabase/build-reparar-rls.mjs
 */
import { readFileSync, writeFileSync, readdirSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)));
const DIR = resolve(ROOT, "migrations");

/**
 * Divide o SQL em instruções, respeitando blocos `$$ … $$` e literais.
 * Sem isto, um `;` dentro de uma função partia a instrução a meio.
 */
function dividir(sql) {
  const instrucoes = [];
  let atual = "";
  let dentroDeDollar = false;
  let dentroDeAspas = false;
  let dentroDeLinha = false;

  for (let i = 0; i < sql.length; i++) {
    const c = sql[i];
    const prox = sql[i + 1];

    if (dentroDeLinha) {
      atual += c;
      if (c === "\n") dentroDeLinha = false;
      continue;
    }
    if (!dentroDeAspas && !dentroDeDollar && c === "-" && prox === "-") {
      dentroDeLinha = true;
      atual += c;
      continue;
    }
    if (!dentroDeDollar && c === "'") {
      dentroDeAspas = !dentroDeAspas;
      atual += c;
      continue;
    }
    if (!dentroDeAspas && c === "$" && prox === "$") {
      dentroDeDollar = !dentroDeDollar;
      atual += "$$";
      i++;
      continue;
    }
    if (c === ";" && !dentroDeDollar && !dentroDeAspas) {
      instrucoes.push(atual);
      atual = "";
      continue;
    }
    atual += c;
  }
  if (atual.trim()) instrucoes.push(atual);
  return instrucoes;
}

/**
 * Tira os comentários e as linhas em branco do **início** de uma instrução.
 *
 * Sem isto, uma política precedida de um comentário ficava de fora do
 * ficheiro e a reparação deixava a tabela sem política nenhuma — foi
 * exactamente o que aconteceu a `notifications` e a `audit_logs`.
 */
function semCabecalho(instrucao) {
  let s = instrucao;
  for (;;) {
    const antes = s;
    s = s.replace(/^\s+/, "");
    s = s.replace(/^--[^\n]*\n?/, "");
    s = s.replace(/^\/\*[\s\S]*?\*\//, "");
    if (s === antes) break;
  }
  return s;
}

/** Só o que governa visibilidade por linha. Mais nada entra no ficheiro. */
const PADRAO = /^(ALTER\s+TABLE[^;]*\b(ENABLE|DISABLE)\s+ROW\s+LEVEL\s+SECURITY|DROP\s+POLICY|CREATE\s+POLICY)/i;

/**
 * A 0002 cria políticas sem `DROP POLICY` prévio — confiava no ciclo que
 * apagava tudo. Como aqui não se apaga nada em bloco, cada `CREATE POLICY` tem
 * de ser precedido do seu próprio `DROP … IF EXISTS`, senão reaplicar o
 * ficheiro falha com «policy already exists».
 */
function comDrop(instrucao) {
  const m = semCabecalho(instrucao).match(
    /^CREATE\s+POLICY\s+("?[^\s"]+"?)\s+ON\s+((?:[a-z_][a-z0-9_]*\.)?"?[a-z_][a-z0-9_]*"?)/i
  );
  if (!m) return [instrucao];
  return [`DROP POLICY IF EXISTS ${m[1]} ON ${m[2]}`, instrucao];
}

const ficheiros = readdirSync(DIR)
  .filter((f) => f.endsWith(".sql"))
  .sort();

const blocos = [];
let total = 0;
let criadas = 0;
let esperadas = 0;

for (const f of ficheiros) {
  const sql = readFileSync(resolve(DIR, f), "utf8");
  const todas = dividir(sql);
  const instrucoes = todas
    .filter((s) => PADRAO.test(semCabecalho(s)))
    .flatMap(comDrop);

  // Contagem de controlo: cada `CREATE POLICY` do ficheiro tem de aparecer no
  // resultado. Sem esta verificação, uma política precedida de comentário
  // (ou de um bloco /* */) ficava de fora em silêncio e a tabela ficava
  // escondida depois de «reparada».
  esperadas += todas.filter((s) => /^CREATE\s+POLICY/i.test(semCabecalho(s))).length;
  criadas += instrucoes.filter((s) => /^CREATE\s+POLICY/i.test(semCabecalho(s))).length;

  if (instrucoes.length === 0) continue;
  total += instrucoes.length;
  blocos.push(
    [
      "",
      "-- ===========================================================================",
      `-- ${f}  (${instrucoes.length} instruções de visibilidade)`,
      "-- ===========================================================================",
      "",
      ...instrucoes.map((s) => `${s.trim().replace(/;\s*$/, "")};`),
    ].join("\n")
  );
}

if (criadas !== esperadas) {
  throw new Error(
    `Faltam políticas no ficheiro gerado: ${criadas} extraídas de ${esperadas} ` +
      `encontradas nas migrações. Não se grava um ficheiro de reparação incompleto.`
  );
}

const cabecalho = `-- =============================================================================
--  INUKA ANGOLA — REPARAÇÃO DAS POLÍTICAS (RLS)
-- =============================================================================
--  SINTOMA QUE ISTO CORRIGE
--  Listas a zero (pedidos de revendedor, lojas, preços de grosso, candidaturas,
--  saldos, eventos de venda) apesar de os dados existirem na base.
--  Causa: a 0002 apagou todas as políticas do esquema \`public\` e só recriou
--  as suas; as das migrações seguintes ficaram a faltar. Com RLS ligado e sem
--  política, a tabela devolve zero linhas a toda a gente.
--
--  O QUE ESTE FICHEIRO FAZ
--  Reaplica, por ordem cronológica, APENAS:
--    · ALTER TABLE … ENABLE/DISABLE ROW LEVEL SECURITY
--    · DROP POLICY / CREATE POLICY
--  Nenhuma destas instruções apaga nem altera linhas. Os dados não são tocados.
--  (Os GRANT ficam de fora de propósito: a 0002 nunca os afecta, e os das
--   migrações antigas apontam para assinaturas que já mudaram.)
--
--  COMO USAR
--  1. Supabase → SQL Editor → New query
--  2. Colar este ficheiro e clicar em RUN
--  3. Confirmar:  SELECT count(*) FROM public.revendedor_pedidos;
--     (com a sessão de um gestor, tem de devolver as linhas reais)
--  4. Opcional, para ver se ficou tudo bem:
--     SELECT public.diagnostico_rls() -> 'sem_politica';   -- tem de ser []
--
--  É idempotente: pode voltar a executar.
--  No fim o ficheiro cria também a função de diagnóstico (0045), que é só de
--  leitura e serve para a gestão confirmar, dentro da aplicação, que nenhuma
--  tabela ficou escondida.
--
--  Gerado por supabase/build-reparar-rls.mjs — não editar à mão.
--  Fonte: supabase/migrations/*.sql
-- =============================================================================
`;

const saida = cabecalho + blocos.join("\n") + "\n";

// O diagnóstico (0045) vem no mesmo ficheiro de propósito: quem está a
// corrigir o problema também quer a ferramenta que o deteta, e assim é um
// único paste no SQL Editor. Continua a ser só de leitura.
const DIAG = "0045_diagnostico_de_visibilidade.sql";
const diag = readFileSync(resolve(DIR, DIAG), "utf8").trimEnd();

const saidaFinal =
  saida +
  [
    "",
    "-- ===========================================================================",
    "-- 0045 — DIAGNÓSTICO DE VISIBILIDADE (função de leitura, para a gestão)",
    "-- ===========================================================================",
    "",
    diag,
    "",
  ].join("\n");

writeFileSync(resolve(ROOT, "REPARAR_RLS.sql"), saidaFinal, "utf8");

console.log(
  `REPARAR_RLS.sql gerado: ${blocos.length} migrações, ${total} instruções, ` +
    `${saidaFinal.split("\n").length} linhas, ${(Buffer.byteLength(saidaFinal) / 1024).toFixed(0)} KB`
);
