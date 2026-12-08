/**
 * Situação da venda e saldos por colaborador.
 *
 * A regra vive toda na base (`confirmar_pagamento_venda`, `saldo_colaborador`,
 * `saldos_equipa`, `vendas_gestao`). Este ficheiro só descreve as formas e
 * normaliza as respostas — porque o PostgREST devolve `numeric` como texto e
 * uma soma feita sobre `"30000.00"` daria `"30000.0030000.00"`.
 *
 * A distinção que importa e que a interface tem de mostrar sem ambiguidade:
 *
 *   VENDA (o que o colaborador vendeu)
 *     contabilistico → todas as vendas não anuladas. É desempenho e meta.
 *                      **Não é dinheiro disponível.**
 *     pendente       → vendas por confirmar. Dinheiro possível, ainda não
 *                      recebido: não se levanta.
 *     activo         → vendas confirmadas como pagas. Dinheiro recebido.
 *
 *   COMISSÃO (o que o colaborador tem a receber)
 *     por_pagar  → comissões de vendas por confirmar
 *     ganho      → comissões de vendas confirmadas
 *     pago       → o que já lhe foi entregue
 *     reservado  → levantamentos em curso
 *     disponivel → ganho − pago − reservado. **É isto que se levanta.**
 *
 * Confundir «volume vendido» com «dinheiro a receber» foi o que fez um
 * colaborador pensar que tinha 30.000 Kz disponíveis por uma venda de 30.000.
 */

export type EstadoPagamento = "pending" | "partial" | "paid" | "refunded";

/** Só estes dois interessam ao fluxo novo; os outros ficam como legado. */
export type SituacaoVenda = "pendente" | "pago";

export const ROTULO_PAGAMENTO: Record<EstadoPagamento, string> = {
  pending: "Pendente",
  partial: "Parcial",
  paid: "Pago",
  refunded: "Reembolsado",
};

/** Selo por situação: dourado = à espera, verde = dinheiro dentro. */
export const COR_PAGAMENTO: Record<EstadoPagamento, string> = {
  pending: "border-[#4A3F1F] bg-[#241E0E] text-[#D4A017]",
  partial: "border-[#2A3F4A] bg-[#0E1E24] text-[#7DD3FC]",
  paid: "border-[#1F4D2E] bg-[#0E2417] text-[#4ADE80]",
  refunded: "border-[#4A2020] bg-[#2A1010] text-[#F87171]",
};

/* ------------------------------------------------------------ estado (0042) */

/**
 * O estado da venda depois da validação pela gestão.
 *
 * `pendente_validacao` é o único que não conta para nada: nem como venda, nem
 * como comissão, nem para desbloquear o levantamento. Só a gestão o muda, e
 * só pelas RPC — esconder o botão não é a regra, é só não mostrar uma porta
 * que a base vai fechar.
 */
export type EstadoVenda =
  | "pendente_validacao"
  | "validada"
  | "pendente_pagamento"
  | "pago"
  | "rejeitada";

export const ROTULO_ESTADO_VENDA: Record<EstadoVenda, string> = {
  pendente_validacao: "Pendente de validação",
  validada: "Validada",
  pendente_pagamento: "Pendente de pagamento",
  pago: "Pago",
  rejeitada: "Rejeitada",
};

export const COR_ESTADO_VENDA: Record<EstadoVenda, string> = {
  pendente_validacao: "border-[#4A3F1F] bg-[#241E0E] text-[#D4A017]",
  validada: "border-[#2A3F4A] bg-[#0E1E24] text-[#7DD3FC]",
  pendente_pagamento: "border-[#2A3F4A] bg-[#0E1E24] text-[#7DD3FC]",
  pago: "border-[#1F4D2E] bg-[#0E2417] text-[#4ADE80]",
  rejeitada: "border-[#4A2020] bg-[#2A1010] text-[#F87171]",
};

/** O que a gestão pode fazer a seguir, dado o estado. */
export function proximoPasso(estado: EstadoVenda): "validar" | "confirmar" | "nada" {
  if (estado === "pendente_validacao") return "validar";
  if (estado === "validada" || estado === "pendente_pagamento") return "confirmar";
  return "nada";
}

export function estadoVendaDe(v: string | null | undefined): EstadoVenda {
  switch (v) {
    case "validada":
    case "pendente_pagamento":
    case "pago":
    case "rejeitada":
      return v;
    default:
      return "pendente_validacao";
  }
}

export function situacaoDe(status: string | null | undefined): SituacaoVenda {
  return status === "paid" ? "pago" : "pendente";
}

function num(v: unknown): number {
  if (v === null || v === undefined || v === "") return 0;
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

/* ------------------------------------------------------------------ vendas */

export interface VendaLinha {
  id: string;
  reference: string;
  total_amount: number;
  payment_status: EstadoPagamento;
  status: "completed" | "cancelled";
  estado_venda: EstadoVenda;
  created_at: string;
  payment_method: string | null;
  payment_confirmed_at: string | null;
  validada_em: string | null;
  validada_por: string | null;
  rejeitada_em: string | null;
  rejeitada_por: string | null;
  motivo_rejeicao: string | null;
  /** Percentagem da gestão só nesta venda; nula = taxa do ciclo (0043). */
  taxa_comissao_manual: number | null;
  /** Taxa aplicada e valor da comissão, já calculados na base. */
  taxa: number | null;
  comissao: number | null;
  comissao_status: string | null;
  seller_id: string;
  seller_nome: string;
  seller_telefone: string | null;
  confirmado_por: string | null;
  linhas: number;
  eventos: number;
}

export interface TotaisVendas {
  vendas: number;
  valor: number;
  por_validar: number;
  valor_por_validar: number;
  validadas: number;
  valor_validada: number;
  pendentes: number;
  valor_pendente: number;
  pagas: number;
  valor_pago: number;
  rejeitadas: number;
}

export interface VendasGestao {
  scope: "nacional" | "provincial";
  totais: TotaisVendas;
  linhas: VendaLinha[];
}

export function normalizarVendasGestao(bruto: unknown): VendasGestao {
  const r = (bruto ?? {}) as Record<string, unknown>;
  const t = (r.totais ?? {}) as Record<string, unknown>;
  const linhas = Array.isArray(r.linhas) ? (r.linhas as Record<string, unknown>[]) : [];
  return {
    scope: r.scope === "nacional" ? "nacional" : "provincial",
    totais: {
      vendas: num(t.vendas),
      valor: num(t.valor),
      por_validar: num(t.por_validar),
      valor_por_validar: num(t.valor_por_validar),
      validadas: num(t.validadas),
      valor_validada: num(t.valor_validada),
      pendentes: num(t.pendentes),
      valor_pendente: num(t.valor_pendente),
      pagas: num(t.pagas),
      valor_pago: num(t.valor_pago),
      rejeitadas: num(t.rejeitadas),
    },
    linhas: linhas.map((l) => ({
      id: String(l.id),
      reference: String(l.reference ?? ""),
      total_amount: num(l.total_amount),
      payment_status: (l.payment_status as EstadoPagamento) ?? "pending",
      status: l.status === "cancelled" ? "cancelled" : "completed",
      estado_venda: estadoVendaDe(l.estado_venda as string | null),
      created_at: String(l.created_at ?? ""),
      payment_method: (l.payment_method as string | null) ?? null,
      payment_confirmed_at: (l.payment_confirmed_at as string | null) ?? null,
      validada_em: (l.validada_em as string | null) ?? null,
      validada_por: (l.validada_por as string | null) ?? null,
      rejeitada_em: (l.rejeitada_em as string | null) ?? null,
      rejeitada_por: (l.rejeitada_por as string | null) ?? null,
      motivo_rejeicao: (l.motivo_rejeicao as string | null) ?? null,
      taxa_comissao_manual:
        l.taxa_comissao_manual === null || l.taxa_comissao_manual === undefined
          ? null
          : num(l.taxa_comissao_manual),
      taxa: l.taxa === null || l.taxa === undefined ? null : num(l.taxa),
      comissao: l.comissao === null || l.comissao === undefined ? null : num(l.comissao),
      comissao_status: (l.comissao_status as string | null) ?? null,
      seller_id: String(l.seller_id),
      seller_nome: String(l.seller_nome ?? ""),
      seller_telefone: (l.seller_telefone as string | null) ?? null,
      confirmado_por: (l.confirmado_por as string | null) ?? null,
      linhas: num(l.linhas),
      eventos: num(l.eventos),
    })),
  };
}

/* ------------------------------------------------------- saldo individual */

export interface SaldoColaborador {
  seller_id: string;
  nome: string;
  vendas: {
    contabilistico: number;
    pendente: number;
    activo: number;
    por_validar: number;
    count: number;
    count_pendente: number;
    count_activo: number;
    count_por_validar: number;
  };
  comissoes: {
    por_pagar: number;
    ganho: number;
    pago: number;
    reservado: number;
    disponivel: number;
    taxa: number;
  };
  levantamento: {
    habilitado: boolean;
    vendas_faltam: number;
    vendas_minimas: number;
  };
}

export function normalizarSaldo(bruto: unknown): SaldoColaborador | null {
  if (!bruto || typeof bruto !== "object") return null;
  const r = bruto as Record<string, unknown>;
  const v = (r.vendas ?? {}) as Record<string, unknown>;
  const c = (r.comissoes ?? {}) as Record<string, unknown>;
  const l = (r.levantamento ?? {}) as Record<string, unknown>;
  return {
    seller_id: String(r.seller_id ?? ""),
    nome: String(r.nome ?? ""),
    vendas: {
      contabilistico: num(v.contabilistico),
      pendente: num(v.pendente),
      activo: num(v.activo),
      por_validar: num(v.por_validar),
      count: num(v.count),
      count_pendente: num(v.count_pendente),
      count_activo: num(v.count_activo),
      count_por_validar: num(v.count_por_validar),
    },
    comissoes: {
      por_pagar: num(c.por_pagar),
      ganho: num(c.ganho),
      pago: num(c.pago),
      reservado: num(c.reservado),
      disponivel: num(c.disponivel),
      taxa: num(c.taxa),
    },
    levantamento: {
      habilitado: l.habilitado === true,
      vendas_faltam: num(l.vendas_faltam),
      vendas_minimas: num(l.vendas_minimas),
    },
  };
}

/* ----------------------------------------------------------- equipa toda */

export interface SaldoEquipa {
  seller_id: string;
  nome: string;
  telefone: string | null;
  provincia_id: string | null;
  provincia_nome: string | null;
  provincia_codigo: string | null;
  ativo: boolean;
  vendas: number;
  contabilistico: number;
  pendente: number;
  activo: number;
  count_pendente: number;
  count_activo: number;
  count_por_validar: number;
  valor_por_validar: number;
  comissao_ganha: number;
  comissao_por_pagar: number;
  comissao_paga: number;
  reservado: number;
  disponivel: number;
}

export interface SaldosEquipa {
  scope: "nacional" | "provincial";
  totais: {
    colaboradores: number;
    contabilistico: number;
    pendente: number;
    activo: number;
    disponivel: number;
    pago: number;
    por_confirmar: number;
    por_validar: number;
    valor_por_validar: number;
  };
  linhas: SaldoEquipa[];
}

export function normalizarSaldosEquipa(bruto: unknown): SaldosEquipa {
  const r = (bruto ?? {}) as Record<string, unknown>;
  const t = (r.totais ?? {}) as Record<string, unknown>;
  const linhas = Array.isArray(r.linhas) ? (r.linhas as Record<string, unknown>[]) : [];
  return {
    scope: r.scope === "nacional" ? "nacional" : "provincial",
    totais: {
      colaboradores: num(t.colaboradores),
      contabilistico: num(t.contabilistico),
      pendente: num(t.pendente),
      activo: num(t.activo),
      disponivel: num(t.disponivel),
      pago: num(t.pago),
      por_confirmar: num(t.por_confirmar),
      por_validar: num(t.por_validar),
      valor_por_validar: num(t.valor_por_validar),
    },
    linhas: linhas.map((l) => ({
      seller_id: String(l.seller_id),
      nome: String(l.nome ?? ""),
      telefone: (l.telefone as string | null) ?? null,
      provincia_id: (l.provincia_id as string | null) ?? null,
      provincia_nome: (l.provincia_nome as string | null) ?? null,
      provincia_codigo: (l.provincia_codigo as string | null) ?? null,
      ativo: l.ativo === true,
      vendas: num(l.vendas),
      contabilistico: num(l.contabilistico),
      pendente: num(l.pendente),
      activo: num(l.activo),
      count_pendente: num(l.count_pendente),
      count_activo: num(l.count_activo),
      count_por_validar: num(l.count_por_validar),
      valor_por_validar: num(l.valor_por_validar),
      comissao_ganha: num(l.comissao_ganha),
      comissao_por_pagar: num(l.comissao_por_pagar),
      comissao_paga: num(l.comissao_paga),
      reservado: num(l.reservado),
      disponivel: num(l.disponivel),
    })),
  };
}

/* ------------------------------------------------------------- histórico */

export interface EventoVenda {
  id: string;
  tipo:
    | "registo"
    | "validacao"
    | "rejeicao"
    | "validacao_reaberta"
    | "pagamento_pendente"
    | "pagamento_confirmado"
    | "pagamento_reaberto"
    | "correcao"
    | "anulacao"
    | "reabertura"
    | "taxa_alterada";
  de: string | null;
  para: string | null;
  detalhe: string | null;
  por_nome: string | null;
  em: string;
}

export const ROTULO_EVENTO: Record<EventoVenda["tipo"], string> = {
  registo: "Venda registada",
  validacao: "Venda validada",
  rejeicao: "Venda rejeitada",
  validacao_reaberta: "Validação reaberta",
  pagamento_pendente: "Pagamento reaberto",
  pagamento_confirmado: "Pagamento confirmado",
  pagamento_reaberto: "Pagamento reaberto",
  correcao: "Valor corrigido",
  anulacao: "Venda anulada",
  reabertura: "Venda reaberta",
  taxa_alterada: "Percentagem alterada",
};

export interface ItemVenda {
  id: string;
  quantidade: number;
  preco_unitario: number;
  total: number;
  nome: string;
  sku: string | null;
}

export function normalizarItens(bruto: unknown): ItemVenda[] {
  const linhas = Array.isArray(bruto) ? (bruto as Record<string, unknown>[]) : [];
  return linhas.map((l) => {
    const snap = (l.product_snapshot ?? {}) as Record<string, unknown>;
    return {
      id: String(l.id),
      quantidade: num(l.quantity),
      preco_unitario: num(l.unit_price),
      total: num(l.total_price),
      nome: String(snap.name ?? "Produto"),
      sku: (snap.sku as string | null) ?? null,
    };
  });
}
