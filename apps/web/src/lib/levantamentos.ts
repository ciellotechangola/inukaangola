/**
 * Levantamento de comissões.
 *
 * O dinheiro nunca é calculado aqui: `levantamento_resumo()` devolve o saldo já
 * derivado (ganho − pago − reservado) e `solicitar_levantamento()` é a única
 * porta que reserva. Este ficheiro só descreve as formas, normaliza as
 * respostas das RPC e valida os dados de recebimento antes de os enviar — para
 * o colaborador ver o erro à frente do campo e não depois de submeter.
 */

export const ESTADOS_LEVANTAMENTO = [
  "pendente",
  "aprovado",
  "em_processamento",
  "pago",
  "rejeitado",
] as const;

export type EstadoLevantamento = (typeof ESTADOS_LEVANTAMENTO)[number];

export const ROTULO_ESTADO: Record<EstadoLevantamento, string> = {
  pendente: "Pendente",
  aprovado: "Aprovado",
  em_processamento: "Em processamento",
  pago: "Pago",
  rejeitado: "Rejeitado",
};

/** Selo por estado — dourado para o que está em curso, verde só quando pago. */
export const COR_ESTADO: Record<EstadoLevantamento, string> = {
  pendente: "border-[#4A3F1F] bg-[#241E0E] text-[#D4A017]",
  aprovado: "border-[#4A3F1F] bg-[#241E0E] text-[#FFD76A]",
  em_processamento: "border-[#2A3F4A] bg-[#0E1E24] text-[#7DD3FC]",
  pago: "border-[#1F4D2E] bg-[#0E2417] text-[#22C55E]",
  rejeitado: "border-[#4A2020] bg-[#2A1010] text-[#F87171]",
};

/** Estados que ainda reservam saldo. Um pedido fechado já não conta. */
export const ESTADOS_ABERTOS: EstadoLevantamento[] = ["pendente", "aprovado", "em_processamento"];

export type MetodoRecebimento = "xpress" | "transferencia" | "empresa";

export const ROTULO_METODO: Record<MetodoRecebimento, string> = {
  xpress: "XPRESS",
  transferencia: "Transferência bancária",
  empresa: "Despesa da empresa",
};

/** O que `levantamento_resumo()` devolve, já em números. */
export interface ResumoLevantamento {
  seller_id: string;
  /**
   * Vendas válidas — concluídas e não anuladas, pagas ou não. É o que conta
   * para desbloquear o levantamento: quem já passou das 5 não recomeça.
   */
  vendas_validas: number;
  /**
   * Vendas concluídas **e pagas** — as únicas cujo dinheiro já entrou.
   * **Uma venda = um produto vendido**, não um registo de venda: quem leva um
   * perfume e um creme na mesma operação conta duas.
   */
  vendas_pagas: number;
  /** Vendas válidas cujo cliente ainda não pagou. */
  vendas_pendentes: number;
  /** Quantas operações (registos de venda) deram origem a essas vendas. */
  vendas_registadas: number;
  vendas_minimas: number;
  vendas_faltam: number;
  /** Valor de venda que ainda está na mão do cliente (não é comissão). */
  valor_pendente: number;
  /**
   * Vendas registadas que a gestão ainda não validou (0042). Não contam como
   * venda nem como comissão — são a razão pela qual o total ainda não é maior.
   */
  vendas_por_validar: number;
  valor_por_validar: number;
  vendas_rejeitadas: number;
  valor_rejeitado: number;
  habilitado: boolean;
  /** Elegível **e** com dinheiro confirmado por levantar. */
  pode_levantar: boolean;
  situacao: SituacaoLevantamento;
  /** Há comissões de vendas por liquidar. */
  tem_pendentes: boolean;
  /** Todas as comissões geradas: confirmadas + por confirmar. */
  total_ganho: number;
  /** Comissões confirmadas ainda na conta: ganho − pago. */
  saldo_contabilistico: number;
  /** Comissões de vendas confirmadas e pagas. */
  comissoes_ganhas: number;
  /** Comissões de vendas ainda por confirmar/pagar — não levantáveis. */
  comissoes_pendentes: number;
  total_pago: number;
  /**
   * Fatia do `total_pago` que foi aplicada em despesas/investimento da empresa
   * em vez de sair para a mão do colaborador. Já está incluída em `total_pago`.
   */
  pago_em_despesas: number;
  /** Pedidos em curso, presos até à decisão da gestão. */
  reservado: number;
  disponivel: number;
  taxa: number;
  /** Ciclo corrente: começa ao dia 8 depois do corte (0043). */
  ciclo_inicio: string | null;
  ciclo_fim: string | null;
  vendas_ciclo: number;
  valor_ciclo: number;
  comissao_ciclo: number;
  ciclo_renovado: boolean;
}

/**
 * Em que ponto do caminho está o colaborador. A base devolve a situação; a
 * interface só escolhe as palavras — assim o mesmo estado diz o mesmo em todas
 * as telas.
 */
export type SituacaoLevantamento =
  | "elegivel"
  | "faltam_vendas"
  | "pagamentos_pendentes"
  | "sem_saldo";

const ZERO_RESUMO: ResumoLevantamento = {
  seller_id: "",
  vendas_validas: 0,
  vendas_pagas: 0,
  vendas_pendentes: 0,
  vendas_registadas: 0,
  vendas_minimas: 5,
  vendas_faltam: 5,
  valor_pendente: 0,
  vendas_por_validar: 0,
  valor_por_validar: 0,
  vendas_rejeitadas: 0,
  valor_rejeitado: 0,
  habilitado: false,
  pode_levantar: false,
  situacao: "faltam_vendas",
  tem_pendentes: false,
  total_ganho: 0,
  saldo_contabilistico: 0,
  comissoes_ganhas: 0,
  comissoes_pendentes: 0,
  total_pago: 0,
  pago_em_despesas: 0,
  reservado: 0,
  disponivel: 0,
  taxa: 0.1,
  ciclo_inicio: null,
  ciclo_fim: null,
  vendas_ciclo: 0,
  valor_ciclo: 0,
  comissao_ciclo: 0,
  ciclo_renovado: false,
};

function num(valor: unknown, omissao = 0): number {
  const n = Number(valor);
  return Number.isFinite(n) ? n : omissao;
}

function situacaoValida(bruto: unknown): SituacaoLevantamento | null {
  return bruto === "elegivel" ||
    bruto === "faltam_vendas" ||
    bruto === "pagamentos_pendentes" ||
    bruto === "sem_saldo"
    ? bruto
    : null;
}

/** Normaliza a resposta de `levantamento_resumo()`. */
export function normalizarResumo(bruto: unknown): ResumoLevantamento {
  if (!bruto || typeof bruto !== "object") return { ...ZERO_RESUMO };
  const r = bruto as Record<string, unknown>;
  const minimas = num(r.vendas_minimas, 5);
  const pagas = num(r.vendas_pagas);
  const validas = num(r.vendas_validas, pagas);
  const disponivel = num(r.disponivel);
  const habilitado = r.habilitado === true;

  // Uma base anterior à 0038 não devolve `situacao`: deriva-se do que existe,
  // para a tela não ficar sem mensagem.
  const situacao =
    situacaoValida(r.situacao) ??
    (!habilitado
      ? "faltam_vendas"
      : disponivel > 0
        ? "elegivel"
        : num(r.comissoes_pendentes) > 0
          ? "pagamentos_pendentes"
          : "sem_saldo");

  return {
    seller_id: String(r.seller_id ?? ""),
    vendas_validas: validas,
    vendas_pagas: pagas,
    vendas_pendentes: num(r.vendas_pendentes, Math.max(validas - pagas, 0)),
    // Uma base antiga (0015 antes desta regra) não devolve o campo: nesse caso
    // uma venda é uma operação, e não vale a pena inventar outra leitura.
    vendas_registadas: num(r.vendas_registadas, pagas),
    vendas_minimas: minimas,
    vendas_faltam: Math.max(num(r.vendas_faltam, minimas - validas), 0),
    valor_pendente: num(r.valor_pendente),
    vendas_por_validar: num(r.vendas_por_validar),
    valor_por_validar: num(r.valor_por_validar),
    vendas_rejeitadas: num(r.vendas_rejeitadas),
    valor_rejeitado: num(r.valor_rejeitado),
    habilitado,
    pode_levantar: r.pode_levantar === true || (habilitado && disponivel > 0),
    situacao,
    tem_pendentes: r.tem_pendentes === true || num(r.comissoes_pendentes) > 0,
    total_ganho: num(r.total_ganho, num(r.comissoes_ganhas) + num(r.comissoes_pendentes)),
    saldo_contabilistico: num(
      r.saldo_contabilistico,
      Math.max(num(r.comissoes_ganhas) - num(r.total_pago), 0)
    ),
    comissoes_ganhas: num(r.comissoes_ganhas),
    comissoes_pendentes: num(r.comissoes_pendentes),
    total_pago: num(r.total_pago),
    // Uma base sem a 0021 não devolve o campo: zero é a leitura certa.
    pago_em_despesas: num(r.pago_em_despesas),
    reservado: num(r.reservado),
    disponivel,
    taxa: num(r.taxa, 0.1),
    ciclo_inicio: (r.ciclo_inicio as string | null) ?? null,
    ciclo_fim: (r.ciclo_fim as string | null) ?? null,
    vendas_ciclo: num(r.vendas_ciclo),
    valor_ciclo: num(r.valor_ciclo),
    comissao_ciclo: num(r.comissao_ciclo),
    ciclo_renovado: r.ciclo_renovado === true,
  };
}

/** «Elegível para levantamento.» — a frase certa para a situação. */
export function mensagemSituacao(resumo: ResumoLevantamento): string {
  switch (resumo.situacao) {
    case "elegivel":
      return "Elegível para levantamento.";
    case "faltam_vendas":
      return `Ainda faltam ${resumo.vendas_faltam} venda${
        resumo.vendas_faltam === 1 ? "" : "s"
      } para desbloquear.`;
    case "pagamentos_pendentes":
      return "Existem pagamentos de clientes pendentes — só o valor já confirmado pode ser levantado.";
    default:
      return "Elegível, mas ainda sem saldo confirmado para levantar.";
  }
}

/** 0 → 0 %, 3 de 5 → 60 %, 7 de 5 → 100 %. */
export function progressoVendas(resumo: ResumoLevantamento): number {
  if (resumo.vendas_minimas <= 0) return 100;
  return Math.min(Math.round((resumo.vendas_validas / resumo.vendas_minimas) * 100), 100);
}

export type EstadoComissao = "cancelada" | "pendente" | "paga" | "disponivel";

export const ROTULO_COMISSAO: Record<EstadoComissao, string> = {
  cancelada: "Cancelada",
  pendente: "Por pagar",
  paga: "Paga",
  disponivel: "Disponível",
};

export const COR_COMISSAO: Record<EstadoComissao, string> = {
  cancelada: "text-[#F87171]",
  pendente: "text-[#8A8A8A]",
  paga: "text-[#22C55E]",
  disponivel: "text-[#D4A017]",
};

/**
 * Uma linha de `minhas_comissoes()`: a comissão de **um produto** vendido.
 * A mesma referência pode aparecer várias vezes — é uma linha por produto.
 */
export interface ComissaoLinha {
  sale_id: string;
  referencia: string;
  criada_em: string;
  /** Nome do produto no momento da venda (instantâneo, não o nome actual). */
  produto: string;
  /** Unidades compradas dessa linha — cada unidade é uma venda. */
  quantidade: number;
  /** Valor da linha (preço × quantidade). */
  total: number;
  taxa: number;
  comissao: number;
  estado: EstadoComissao;
  provincia: string | null;
  metodo: string | null;
}

function estadoComissao(bruto: unknown): EstadoComissao {
  return bruto === "cancelada" || bruto === "paga" || bruto === "disponivel"
    ? bruto
    : "pendente";
}

export function normalizarComissoes(bruto: unknown): ComissaoLinha[] {
  if (!Array.isArray(bruto)) return [];
  return bruto.map((r) => {
    const c = r as Record<string, unknown>;
    return {
      sale_id: String(c.sale_id ?? ""),
      referencia: String(c.referencia ?? "—"),
      criada_em: String(c.criada_em ?? ""),
      produto: String(c.produto ?? "Produto"),
      quantidade: Math.max(num(c.quantidade, 1), 1),
      total: num(c.total),
      taxa: num(c.taxa),
      comissao: num(c.comissao),
      estado: estadoComissao(c.estado),
      provincia: (c.provincia as string | null) ?? null,
      metodo: (c.metodo as string | null) ?? null,
    };
  });
}

/** Soma das comissões de uma lista de linhas — o total que o colaborador vê. */
export function totalComissoes(linhas: ComissaoLinha[]): number {
  return linhas.reduce((soma, l) => soma + l.comissao, 0);
}

/** Agrupa por referência de venda para mostrar «1 operação · 2 produtos». */
export function agruparPorVenda(
  linhas: ComissaoLinha[]
): { referencia: string; linhas: ComissaoLinha[] }[] {
  const mapa = new Map<string, ComissaoLinha[]>();
  for (const l of linhas) {
    const chave = l.referencia || l.sale_id;
    const actual = mapa.get(chave);
    if (actual) actual.push(l);
    else mapa.set(chave, [l]);
  }
  return [...mapa.entries()].map(([referencia, lista]) => ({ referencia, linhas: lista }));
}

/** Um pedido de levantamento. */
export interface Levantamento {
  id: string;
  referencia: string | null;
  valor: number;
  metodo: MetodoRecebimento;
  estado: EstadoLevantamento;
  solicitado_em: string;
  pago_em: string | null;
  motivo: string | null;
  /** «DES-2026-00001 · Balança industrial» quando o dinheiro foi para uma despesa. */
  despesa: string | null;
}

/** O mesmo pedido, mas do lado da gestão: com quem pediu e para onde vai. */
export interface LevantamentoEquipa extends Levantamento {
  dados: Record<string, string> | null;
  notas: string | null;
  seller_id: string;
  seller_nome: string;
  seller_ref: string | null;
  seller_phone: string | null;
  provincia: string | null;
  despesa_id: string | null;
  despesa_ref: string | null;
  despesa_desc: string | null;
}

function metodoRecebimento(bruto: unknown): MetodoRecebimento {
  if (bruto === "transferencia") return "transferencia";
  if (bruto === "empresa") return "empresa";
  return "xpress";
}

function estadoLevantamento(bruto: unknown): EstadoLevantamento {
  return (ESTADOS_LEVANTAMENTO as readonly string[]).includes(String(bruto))
    ? (bruto as EstadoLevantamento)
    : "pendente";
}

function objectoOuNulo(bruto: unknown): Record<string, string> | null {
  if (!bruto || typeof bruto !== "object" || Array.isArray(bruto)) return null;
  const entradas = Object.entries(bruto as Record<string, unknown>);
  if (entradas.length === 0) return null;
  return Object.fromEntries(entradas.map(([k, v]) => [k, v == null ? "" : String(v)]));
}

/** Normaliza `meus_levantamentos()`. */
export function normalizarMeusLevantamentos(bruto: unknown): Levantamento[] {
  if (!Array.isArray(bruto)) return [];
  return bruto.map((r) => {
    const l = r as Record<string, unknown>;
    return {
      id: String(l.id ?? ""),
      referencia: (l.referencia as string | null) ?? null,
      valor: num(l.valor),
      metodo: metodoRecebimento(l.metodo),
      estado: estadoLevantamento(l.estado),
      solicitado_em: String(l.solicitado_em ?? ""),
      pago_em: (l.pago_em as string | null) ?? null,
      motivo: (l.motivo as string | null) ?? null,
      despesa: (l.despesa as string | null) ?? null,
    };
  });
}

/** Normaliza `levantamentos_equipa()`, que devolve um array jsonb. */
export function normalizarLevantamentosEquipa(bruto: unknown): LevantamentoEquipa[] {
  if (!Array.isArray(bruto)) return [];
  return bruto.map((r) => {
    const l = r as Record<string, unknown>;
    return {
      id: String(l.id ?? ""),
      referencia: (l.referencia as string | null) ?? null,
      valor: num(l.valor),
      metodo: metodoRecebimento(l.metodo),
      estado: estadoLevantamento(l.estado),
      solicitado_em: String(l.solicitado_em ?? ""),
      pago_em: (l.pago_em as string | null) ?? null,
      motivo: (l.motivo as string | null) ?? null,
      dados: objectoOuNulo(l.dados),
      notas: (l.notas as string | null) ?? null,
      seller_id: String(l.seller_id ?? ""),
      seller_nome: String(l.seller_nome ?? "Colaborador"),
      seller_ref: (l.seller_ref as string | null) ?? null,
      seller_phone: (l.seller_phone as string | null) ?? null,
      provincia: (l.provincia as string | null) ?? null,
      despesa_id: (l.despesa_id as string | null) ?? null,
      despesa_ref: (l.despesa_ref as string | null) ?? null,
      despesa_desc: (l.despesa_desc as string | null) ?? null,
      // A lista da gestão não devolve o campo `despesa` (é o histórico do
      // colaborador que o traz), por isso compõe-se aqui com o que ela tem.
      despesa: l.despesa_ref
        ? `${l.despesa_ref}${l.despesa_desc ? ` · ${l.despesa_desc}` : ""}`
        : null,
    };
  });
}

/** Dados de recebimento guardados no perfil (`dados_recebimento()`). */
export interface DadosRecebimento {
  xpress: Record<string, string> | null;
  banco: Record<string, string> | null;
}

export function normalizarDadosRecebimento(bruto: unknown): DadosRecebimento {
  const r = (bruto ?? {}) as Record<string, unknown>;
  return {
    xpress: objectoOuNulo(r.xpress),
    banco: objectoOuNulo(r.banco),
  };
}

/** Formulário XPRESS. `conta` ou `telefone` chegam — a base aceita qualquer um. */
export interface DadosXpress {
  titular: string;
  telefone: string;
  conta: string;
}

/** Formulário bancário. Titular, banco e conta são obrigatórios na base. */
export interface DadosBanco {
  titular: string;
  banco: string;
  conta: string;
  iban: string;
  agencia: string;
}

export const XPRESS_VAZIO: DadosXpress = { titular: "", telefone: "", conta: "" };
export const BANCO_VAZIO: DadosBanco = { titular: "", banco: "", conta: "", iban: "", agencia: "" };

export function xpressDe(dados: Record<string, string> | null): DadosXpress {
  if (!dados) return { ...XPRESS_VAZIO };
  return {
    titular: dados.titular ?? "",
    telefone: dados.telefone ?? "",
    conta: dados.conta ?? "",
  };
}

export function bancoDe(dados: Record<string, string> | null): DadosBanco {
  if (!dados) return { ...BANCO_VAZIO };
  return {
    titular: dados.titular ?? "",
    banco: dados.banco ?? "",
    conta: dados.conta ?? "",
    iban: dados.iban ?? "",
    agencia: dados.agencia ?? "",
  };
}

/** Devolve a mensagem de erro, ou `null` se estiver tudo bem. */
export function validarXpress(d: DadosXpress): string | null {
  if (!d.titular.trim()) return "Indique o nome do titular da conta XPRESS.";
  if (!d.telefone.trim() && !d.conta.trim()) {
    return "Indique o número XPRESS ou o telefone associado à conta.";
  }
  return null;
}

export function validarBanco(d: DadosBanco): string | null {
  if (!d.titular.trim()) return "Indique o nome do titular da conta bancária.";
  if (!d.banco.trim()) return "Indique o banco.";
  if (!d.conta.trim()) return "Indique o número de conta (ou o IBAN).";
  const iban = d.iban.replace(/\s+/g, "").toUpperCase();
  if (iban && !/^AO\d{23}$/.test(iban) && iban.length < 15) {
    return "O IBAN não parece válido. Confirme os 25 caracteres (AO + 23 dígitos).";
  }
  return null;
}

/** Tira os campos vazios para não guardar lixo no perfil. */
export function limparDados(d: object): Record<string, string> {
  return Object.fromEntries(
    Object.entries(d as Record<string, unknown>)
      .map(([k, v]) => [k, String(v ?? "").trim()] as const)
      .filter(([, v]) => v !== "")
  );
}

/**
 * Uma linha legível com o destino do dinheiro — é o que a gestão lê antes de
 * aprovar. Nunca esconde campos: se o colaborador escreveu, aparece.
 */
export function resumoDestino(
  metodo: MetodoRecebimento,
  dados: Record<string, string> | null
): string {
  // Uma despesa da empresa não tem coordenadas: o dinheiro não vai para
  // ninguém, fica na empresa. Não é um erro de preenchimento.
  if (metodo === "empresa") return "Aplicado em despesa/investimento da empresa";
  if (!dados) return "Sem dados de recebimento";
  const campos =
    metodo === "xpress"
      ? (["titular", "telefone", "conta"] as const)
      : (["titular", "banco", "conta", "iban", "agencia"] as const);
  const partes = campos
    .map((campo) => {
      const valor = dados[campo];
      if (!valor) return null;
      const etiqueta = campo.charAt(0).toUpperCase() + campo.slice(1);
      return `${etiqueta}: ${valor}`;
    })
    .filter(Boolean);
  return partes.length > 0 ? partes.join(" · ") : "Sem dados de recebimento";
}

/** O próximo passo que a gestão pode dar a partir do estado actual. */
export function accoesDisponiveis(estado: EstadoLevantamento): EstadoLevantamento[] {
  switch (estado) {
    case "pendente":
      return ["aprovado", "rejeitado"];
    case "aprovado":
      return ["em_processamento", "rejeitado"];
    case "em_processamento":
      return ["pago", "rejeitado"];
    default:
      return [];
  }
}

/** «Aprovar», «Marcar como pago»… — o texto do botão. */
export const ROTULO_ACCAO: Record<EstadoLevantamento, string> = {
  pendente: "Voltar a pendente",
  aprovado: "Aprovar",
  em_processamento: "Em processamento",
  pago: "Marcar como pago",
  rejeitado: "Rejeitar",
};
