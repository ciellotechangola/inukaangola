/**
 * Gera supabase/SETUP_COMPLETO.sql a partir das migrações.
 *
 * O ficheiro único é o que se cola no SQL Editor do Supabase. As migrações
 * em supabase/migrations/ continuam a ser a fonte de verdade — este script
 * só as concatena, para não haver duas cópias a divergir.
 *
 *   node supabase/build-setup.mjs
 */
import { readFileSync, writeFileSync, mkdirSync, readdirSync, rmSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = HERE; // supabase/

const PARTES = [
  { ficheiro: "migrations/0001_schema.sql", titulo: "ESQUEMA" },
  { ficheiro: "migrations/0002_rls.sql", titulo: "ROW LEVEL SECURITY" },
  { ficheiro: "migrations/0003_rpc.sql", titulo: "LÓGICA DE NEGÓCIO + REALTIME" },
  { ficheiro: "migrations/0004_designer.sql", titulo: "DESIGNER (ESTÚDIO DE DESIGN)" },
  { ficheiro: "migrations/0005_provincias.sql", titulo: "GESTÃO MULTIPROVINCIAL" },
  { ficheiro: "migrations/0006_colaboradores.sql", titulo: "IDENTIDADE E GESTÃO DE COLABORADORES" },
  { ficheiro: "migrations/0007_conteudos.sql", titulo: "CONTEÚDOS PUBLICADOS E FORMAÇÃO" },
  { ficheiro: "migrations/0008_taxas_pedidos.sql", titulo: "TAXA DE COMISSÃO, PEDIDOS E REVENDEDORES" },
  { ficheiro: "migrations/0009_reservas_clientes.sql", titulo: "RESERVA DE CLIENTES E COMPRAS DO CLIENTE" },
  { ficheiro: "migrations/0010_taxa_entrega.sql", titulo: "TAXA DE ENTREGA" },
  { ficheiro: "migrations/0011_chat_equipa.sql", titulo: "CHAT: CLIENTE FALA COM A GESTÃO, GRUPOS SÓ DA EQUIPA" },
  { ficheiro: "migrations/0012_stock_publico.sql", titulo: "DISPONIBILIDADE VISÍVEL A QUEM NÃO TEM CONTA" },
  { ficheiro: "migrations/0013_perfis_loja.sql", titulo: "PERFIS: VENDEDOR DE LOJA, ELIMINAÇÃO DE PRODUTOS E FEED" },
  { ficheiro: "migrations/0014_eliminar_forcado.sql", titulo: "ELIMINAR PRODUTO COM O HISTÓRICO (MODO FORÇADO)" },
  { ficheiro: "migrations/0015_promocoes_levantamentos.sql", titulo: "PROMOÇÕES POR PROVÍNCIA, COMISSÕES E LEVANTAMENTOS" },
  { ficheiro: "migrations/0016_eliminar_colaborador.sql", titulo: "ELIMINAR COLABORADOR E AS SUAS VENDAS" },
  { ficheiro: "migrations/0017_cliente_da_venda_na_carteira.sql", titulo: "O CLIENTE DA VENDA ENTRA SOZINHO NA CARTEIRA" },
  { ficheiro: "migrations/0018_tarefas_e_gestor.sql", titulo: "TAREFAS, GESTOR RESPONSÁVEL E CORRECÇÃO DE VENDAS" },
  { ficheiro: "migrations/0019_feed_clientes.sql", titulo: "FEED CLIENTES: COMUNICADOS SÓ PARA A EQUIPA" },
  { ficheiro: "migrations/0020_venda_do_gestor.sql", titulo: "A GESTÃO REGISTA VENDAS, COM OU SEM COLABORADOR" },
  { ficheiro: "migrations/0021_despesas_e_investimento.sql", titulo: "DESPESAS E INVESTIMENTO: A COMISSÃO PAGA A EMPRESA" },
  { ficheiro: "migrations/0022_activo_provincia.sql", titulo: "ACTIVO DA PROVÍNCIA: O QUE SOBRA DEPOIS DAS DESPESAS" },
  { ficheiro: "migrations/0023_saldo_contabilistico.sql", titulo: "SALDO CONTABILÍSTICO (META DO GESTOR) E VISÃO DA EMPRESA" },
  { ficheiro: "migrations/0024_painel_financeiro.sql", titulo: "PAINEL FINANCEIRO: OS OITO INDICADORES NAS MÃOS DO GESTOR" },
  { ficheiro: "migrations/0025_lojas.sql", titulo: "LOJAS: CÓDIGO, NOME, PROVÍNCIA E GERENTE EM CADA FLUXO" },
  { ficheiro: "migrations/0026_revendedores.sql", titulo: "REVENDEDOR: PREÇO DE GROSSO, PEDIDOS E CANDIDATURAS" },
  { ficheiro: "migrations/0027_candidaturas_detalhe.sql", titulo: "CANDIDATURA A REVENDEDOR: DETALHE, RESPOSTA E ANTI-DUPLICADO" },
  { ficheiro: "migrations/0028_vinte_e_uma_provincias.sql", titulo: "21 PROVÍNCIAS: ICOLO E BENGO, CUANDO E MOXICO LESTE" },
  { ficheiro: "migrations/0029_rede_revendedores.sql", titulo: "REDE DE VENDEDORES: VISÃO DA GESTÃO E FICHA PROFISSIONAL" },
  { ficheiro: "migrations/0030_revendedores_grupos_e_feed.sql", titulo: "REVENDEDORES: GRUPOS, MENSAGENS E O MESMO FEED INUKA" },
  { ficheiro: "migrations/0031_catalogo_grosso_proprio.sql", titulo: "CATÁLOGO DE GROSSO PRÓPRIO E MÍNIMO DE PRODUTOS POR PEDIDO" },
  { ficheiro: "migrations/0032_precos_grosso_por_reducao.sql", titulo: "PREÇO DE GROSSO POR REDUÇÃO ABSOLUTA E TABELA DE LUCRO" },
  { ficheiro: "migrations/0033_preco_revenda_oficial.sql", titulo: "PREÇO DE REVENDA OFICIAL (TABELA 2026)" },
  { ficheiro: "migrations/0034_situacao_da_venda.sql", titulo: "SITUAÇÃO DA VENDA: PENDENTE → PAGO, HISTÓRICO E SALDOS" },
  { ficheiro: "migrations/0035_catalogo_grosso_por_unidades.sql", titulo: "GROSSO POR UNIDADES E CATÁLOGO PELO ÚLTIMO SUBMETIDO" },
  { ficheiro: "migrations/0036_conversas_de_pedidos.sql", titulo: "CONVERSAS DE PEDIDO, CONTADORES E ESTADO DE LEITURA" },
  { ficheiro: "migrations/0037_apoio_inuka_business.sql", titulo: "APOIO INUKA BUSINESS — O NOME DA GESTÃO POR PROVÍNCIA" },
  { ficheiro: "migrations/0038_area_do_colaborador_e_premios.sql", titulo: "ÁREA DO COLABORADOR: DINHEIRO À FRENTE, ELEGIBILIDADE E PRÉMIOS" },
  { ficheiro: "migrations/0039_premios_no_feed.sql", titulo: "PRÉMIOS NO FEED: FEED INUKA E FEED CLIENTES" },
  { ficheiro: "migrations/0040_preco_negociado_na_venda.sql", titulo: "PREÇO NEGOCIADO NA VENDA (SÓ A GESTÃO)" },
  { ficheiro: "migrations/0041_preco_editavel_por_quem_vende.sql", titulo: "PREÇO EDITÁVEL POR QUEM VENDE" },
  { ficheiro: "migrations/0042_validacao_das_vendas.sql", titulo: "VALIDAÇÃO DA VENDA PELA GESTÃO" },
  { ficheiro: "migrations/0043_ciclo_mensal_e_taxa_por_venda.sql", titulo: "CICLO MENSAL DO DIA 8 E PERCENTAGEM POR VENDA" },
  { ficheiro: "migrations/0044_modelo_de_comissoes_por_escaloes.sql", titulo: "MODELO DE COMISSÕES: ESCALÕES, PARCERIAS E REVENDA" },
  { ficheiro: "migrations/0045_diagnostico_de_visibilidade.sql", titulo: "DIAGNÓSTICO DE VISIBILIDADE (RLS)" },
  { ficheiro: "migrations/0046_estado_da_venda_por_perfil.sql", titulo: "ESTADO DA VENDA: O COLABORADOR POR VALIDAR, A GESTÃO DECIDE" },
  { ficheiro: "migrations/0047_controlo_nacional_e_isolamento_provincial.sql", titulo: "CONTROLO NACIONAL DO PROPRIETÁRIO E ISOLAMENTO PROVINCIAL" },
  { ficheiro: "migrations/0048_logistica_nacional_de_encomendas.sql", titulo: "LOGÍSTICA NACIONAL: RASTREIO, TAXAS E DOIS FLUXOS DE ENTREGA" },
  { ficheiro: "migrations/0049_pagamentos_e_excecoes_provinciais.sql", titulo: "PAGAMENTOS, EXCEPÇÕES PROVINCIAIS E VALIDAÇÃO MANUAL" },
  { ficheiro: "migrations/0050_checkout_revendedor.sql", titulo: "CHECKOUT, PAGAMENTO E RASTREIO TAMBÉM PARA REVENDEDORES" },
  { ficheiro: "migrations/0051_central_de_pedidos_rls_e_contagens.sql", titulo: "CENTRAL DE PEDIDOS: POLÍTICAS EM FALTA E CONTAGENS REAIS" },
  { ficheiro: "migrations/0052_fluxo_unico_de_pedidos.sql", titulo: "FLUXO ÚNICO DE ESTADOS DA ENCOMENDA E CONFIRMAÇÃO DE RECEBIMENTO" },
  { ficheiro: "migrations/0053_estados_funcionais_do_pedido.sql", titulo: "TODOS OS ESTADOS FUNCIONAIS DO PEDIDO (AVANÇO PERMITIDO)" },
  { ficheiro: "migrations/0054_resposta_ao_solicitante.sql", titulo: "RESPOSTA AO SOLICITANTE SEM MUDAR DE ESTADO E TEMPO REAL DO GROSSO" },
  { ficheiro: "migrations/0055_metodos_pagamento_e_taxa_descritiva.sql", titulo: "MÉTODOS DE PAGAMENTO DINÂMICOS E TAXA DE ENTREGA DESCRITIVA" },
  { ficheiro: "migrations/0056_lojas_validacao_stock_caixa_levantamento.sql", titulo: "LOJAS VALIDADAS, STOCK POR LOJA, CAIXA/SALDO E LEVANTAMENTO NACIONAL" },
  { ficheiro: "migrations/0057_lojas_stock_nacional.sql", titulo: "LOJAS: STOCK NACIONAL PARTILHADO E ESTADO ACTUAL DE VALIDAÇÃO" },
  { ficheiro: "migrations/0058_storage_politicas.sql", titulo: "POLÍTICAS DE STORAGE REPOSTAS (FOTOGRAFIAS, AVATARES, ANEXOS)" },
  { ficheiro: "migrations/0059_estatisticas_visitas.sql", titulo: "ESTATÍSTICAS E VISITAS DO SITE (ANALYTICS INTERNO ANÓNIMO)" },
  { ficheiro: "migrations/0060_kits_revenda_inuka_2027.sql", titulo: "KITS DE REVENDA INUKA BUSINESS PARTNERS 2027" },
  { ficheiro: "migrations/0061_simulacao_perfis_bloqueio_escritas.sql", titulo: "SIMULAÇÃO DE PERFIS: BLOQUEIO DE ESCRITAS REAIS" },
  { ficheiro: "migrations/0062_catalogo_integrado_referencias_kit.sql", titulo: "CATÁLOGO INTEGRADO: PRODUTOS, STOCK NACIONAL E REFERÊNCIAS DOS KITS" },
  { ficheiro: "migrations/0063_kits_revenda_nove_niveis.sql", titulo: "KITS DE REVENDA INUKA 2027: ESCADA DE NOVE NÍVEIS" },
  { ficheiro: "migrations/0064_minimo_revenda_cinco_unidades.sql", titulo: "MÍNIMO DO PEDIDO DE REVENDA: 5 UNIDADES" },
  { ficheiro: "migrations/0065_preco_revenda_miniaturas_3500.sql", titulo: "AQUISIÇÃO REVENDEDOR: MINIATURAS 3 500 KZ" },
  { ficheiro: "migrations/0066_renovacao_ciclo_comercial_2027.sql", titulo: "RENOVAÇÃO DO CICLO COMERCIAL 2027 (1 DE JANEIRO) E MENSAL (DIA 1)" },
];

const cabecalho = `-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS COMPLETA (SUPABASE)
-- =============================================================================
--  COMO USAR
--  A) CONEXÃO DIRECTA (recomendado para base nova ou reconstrução)
--     psql "$DATABASE_URL" -f SETUP_COMPLETO.sql
--
--  B) SQL EDITOR DO SUPABASE
--     Este ficheiro tem ~1,2 MB e o editor recusa acima de ~1 MB
--     («Query is too large»). Nesse caso use os ficheiros de
--     supabase/setup/parte-01.sql … parte-0N.sql, POR ORDEM.
--     Cada parte é um conjunto inteiro de migrações: pode correr uma de
--     cada vez, sem deixar SQL a meio.
--
--  É idempotente: pode voltar a executar sem apagar dados.
--
--  DEPOIS DE EXECUTAR, crie o primeiro gestor:
--     SELECT public.promote_to_manager('+244 9xx xxx xxx');
--  (o utilizador tem de já estar registado na app)
--
--  CONTEÚDO
${PARTES.map((p, i) => `--    PARTE ${i + 1}  ${p.titulo}`).join("\n")}
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
--  A fonte são os ficheiros em supabase/migrations/.
-- =============================================================================
`;

const blocos = PARTES.map((p, i) => {
  const sql = readFileSync(resolve(ROOT, p.ficheiro), "utf8").trimEnd();
  return [
    "",
    "",
    "-- ###########################################################################",
    `-- ##  PARTE ${i + 1} de ${PARTES.length} — ${p.titulo}`,
    "-- ###########################################################################",
    "",
    sql,
  ].join("\n");
});

const saida = cabecalho + blocos.join("\n") + "\n";
writeFileSync(resolve(ROOT, "SETUP_COMPLETO.sql"), saida, "utf8");

console.log(
  `SETUP_COMPLETO.sql gerado: ${PARTES.length} partes, ${saida.split("\n").length} linhas`
);

/* ---------------------------------------------------------------------------
 * PARTES PARA O SQL EDITOR
 * ---------------------------------------------------------------------------
 * O SQL Editor do Supabase recusa queries muito grandes («Query is too
 * large»). 1,2 MB não passa. Aqui o mesmo SQL é cortado em blocos por
 * fronteiras de migração — nunca a meio de uma função — para que cada
 * ficheiro possa ser colado e corrido sozinho.
 *
 * 350 KB é folgado: fica bem abaixo do limite e continua a caber num
 * copiar-colar confortável.
 * ------------------------------------------------------------------------- */
const LIMITE_PARTE = 350 * 1024;
const PASTA = resolve(ROOT, "setup");

const tamanhos = PARTES.map((p) => Buffer.byteLength(readFileSync(resolve(ROOT, p.ficheiro), "utf8")));

const grupos = [];
let actual = [];
let bytes = 0;

PARTES.forEach((p, i) => {
  // +2 KB de margem para o cabeçalho que cada parte leva.
  if (actual.length > 0 && bytes + tamanhos[i] > LIMITE_PARTE) {
    grupos.push(actual);
    actual = [];
    bytes = 0;
  }
  actual.push(i);
  bytes += tamanhos[i];
});
if (actual.length > 0) grupos.push(actual);

mkdirSync(PASTA, { recursive: true });

// Limpa partes de uma geração anterior (o número de partes pode diminuir).
for (const f of readdirSync(PASTA)) {
  if (/^parte-\d+\.sql$/.test(f)) rmSync(resolve(PASTA, f));
}

grupos.forEach((indices, g) => {
  const numero = String(g + 1).padStart(2, "0");
  const total = grupos.length;
  const primeira = PARTES[indices[0]];
  const ultima = PARTES[indices[indices.length - 1]];

  const cab = `-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS · PARTE ${numero} DE ${String(total).padStart(2, "0")}
-- =============================================================================
--  COMO USAR
--  1. Supabase -> SQL Editor -> New query
--  2. Cole TODO este ficheiro
--  3. RUN
--  4. Só depois de terminar sem erros, avance para a parte seguinte.
--
--  APLICAR POR ORDEM. Este ficheiro cobre:
--     ${primeira.titulo}
--     … até …
--     ${ultima.titulo}
--
--  É idempotente: repetir uma parte não estraga nada.
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
-- =============================================================================
`;

  const corpo = indices
    .map((i) => {
      const p = PARTES[i];
      const sql = readFileSync(resolve(ROOT, p.ficheiro), "utf8").trimEnd();
      return [
        "",
        "",
        "-- ###########################################################################",
        `-- ##  ${p.titulo}`,
        "-- ###########################################################################",
        "",
        sql,
      ].join("\n");
    })
    .join("\n");

  const ficheiro = resolve(PASTA, `parte-${numero}.sql`);
  writeFileSync(ficheiro, cab + corpo + "\n", "utf8");

  const kb = Math.round(Buffer.byteLength(cab + corpo) / 1024);
  console.log(`  setup/parte-${numero}.sql — ${kb} KB (${indices.length} migrações)`);
});
