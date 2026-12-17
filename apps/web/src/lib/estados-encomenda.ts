/**
 * FLUXO ÚNICO DE ESTADOS DA ENCOMENDA (0052/0053).
 *
 * O mesmo vocabulário para cliente, revendedor e gestão:
 *
 *   pending ─▶ confirmed ─▶ preparing ─┬▶ ready_pickup ─▶ delivered ─▶ completed
 *                                      └▶ in_delivery ──▶ delivered ─▶ completed
 *
 * `ready_pickup` só na retirada na loja; `in_delivery` só na entrega ao
 * cliente; `cancelled` só antes de sair. A gestão pode avançar para qualquer
 * estado à frente no fluxo da modalidade (saltando passos), mas nunca voltar
 * atrás nem usar estados da outra modalidade. A base (`update_order_status`)
 * é quem manda: este ficheiro repete a mesma regra para a interface nunca
 * oferecer um estado que a base vai recusar.
 *
 * Puro TypeScript — pode ser importado por componentes de servidor e browser.
 */

export type ModalidadeEncomenda = "pickup" | "delivery";

export const ROTULO_ESTADO: Record<string, string> = {
  pending: "Pendente",
  confirmed: "Confirmado",
  preparing: "Em preparação",
  ready_pickup: "Pronto para retirada",
  in_delivery: "Em entrega",
  delivered: "Entregue",
  completed: "Concluído",
  cancelled: "Cancelado",
  // Valores antigos: continuam legíveis no histórico e em bases por migrar.
  picked_up: "Em entrega",
  shipped: "Em entrega",
  in_transit: "Em entrega",
  arrived: "Em entrega",
};

export const COR_ESTADO: Record<string, string> = {
  pending: "bg-yellow-950/60 text-yellow-200",
  confirmed: "bg-blue-950/60 text-blue-200",
  preparing: "bg-indigo-950/60 text-indigo-200",
  ready_pickup: "bg-cyan-950/60 text-cyan-200",
  in_delivery: "bg-purple-950/60 text-purple-200",
  delivered: "bg-green-950/60 text-green-200",
  completed: "bg-emerald-950/60 text-emerald-200",
  cancelled: "bg-red-950/60 text-red-200",
  picked_up: "bg-purple-950/60 text-purple-200",
  shipped: "bg-purple-950/60 text-purple-200",
  in_transit: "bg-purple-950/60 text-purple-200",
  arrived: "bg-purple-950/60 text-purple-200",
};

export function rotuloEstadoEncomenda(estado: string): string {
  return ROTULO_ESTADO[estado] ?? estado;
}

export function corEstadoEncomenda(estado: string): string {
  return COR_ESTADO[estado] ?? "bg-[#262626] text-[#A3A3A3]";
}

/** Os oito estados funcionais do sistema de pedidos. */
export const ESTADOS_TODOS: string[] = [
  "pending",
  "confirmed",
  "preparing",
  "ready_pickup",
  "in_delivery",
  "delivered",
  "completed",
  "cancelled",
];

/** Ordem do fluxo por modalidade (sem cancelado). */
export const FLUXO: Record<ModalidadeEncomenda, string[]> = {
  pickup: ["pending", "confirmed", "preparing", "ready_pickup", "delivered", "completed"],
  delivery: ["pending", "confirmed", "preparing", "in_delivery", "delivered", "completed"],
};

/** As etapas que o cliente vê na barra de progresso, por modalidade. */
export const PASSOS: Record<ModalidadeEncomenda, { estado: string; rotulo: string }[]> = {
  pickup: [
    { estado: "confirmed", rotulo: "Confirmado" },
    { estado: "preparing", rotulo: "Em preparação" },
    { estado: "ready_pickup", rotulo: "Pronto para retirada" },
    { estado: "delivered", rotulo: "Entregue" },
    { estado: "completed", rotulo: "Concluído" },
  ],
  delivery: [
    { estado: "confirmed", rotulo: "Confirmado" },
    { estado: "preparing", rotulo: "Em preparação" },
    { estado: "in_delivery", rotulo: "Em entrega" },
    { estado: "delivered", rotulo: "Entregue" },
    { estado: "completed", rotulo: "Concluído" },
  ],
};

/** Traduz um estado antigo para o estado equivalente do fluxo único. */
export function normalizarEstado(estado: string, modalidade: ModalidadeEncomenda): string {
  if (["picked_up", "shipped", "in_transit", "arrived"].includes(estado)) {
    return modalidade === "pickup" ? "ready_pickup" : "in_delivery";
  }
  if (estado === "ready_pickup" && modalidade === "delivery") return "in_delivery";
  if (estado === "in_delivery" && modalidade === "pickup") return "ready_pickup";
  return estado;
}

export function modalidadeDe(deliveryMethod: string | null | undefined): ModalidadeEncomenda {
  return deliveryMethod === "delivery" ? "delivery" : "pickup";
}

/** Índice da etapa actual na barra de progresso (-1 = ainda «Pendente»). */
export function indicePasso(estado: string, modalidade: ModalidadeEncomenda): number {
  if (estado === "cancelled") return -1;
  const normalizado = normalizarEstado(estado, modalidade);
  return PASSOS[modalidade].findIndex((p) => p.estado === normalizado);
}

const ESTADOS_CANCELAVEIS = ["pending", "confirmed", "preparing", "ready_pickup"];
const ESTADOS_COM_TAXA_OBRIGATORIA = ["in_delivery", "delivered", "completed"];

export interface EncomendaParaTransicao {
  status: string;
  delivery_method?: string | null;
  financial_status?: string | null;
  payment_policy?: string | null;
  delivery_fee_pendente?: boolean | null;
  total_confirmacao_pendente?: boolean | null;
}

export interface ProximosEstados {
  opcoes: { valor: string; rotulo: string }[];
  bloqueio: string | null;
}

/**
 * Estados para onde a encomenda pode ir agora: qualquer estado à frente no
 * fluxo da modalidade (saltos permitidos) e «Cancelado» enquanto não saiu.
 * Aplica as travas da 0048 (taxa por definir) e da 0049 (pagamento rejeitado,
 * antecipado por confirmar, total pendente). `bloqueio` explica o motivo.
 */
export function proximosEstadosEncomenda(o: EncomendaParaTransicao): ProximosEstados {
  const modalidade = modalidadeDe(o.delivery_method);
  const estado = normalizarEstado(o.status, modalidade);

  if (estado === "completed" || estado === "cancelled") {
    return { opcoes: [], bloqueio: "Encomenda fechada — não há próximo estado." };
  }

  const fluxo = FLUXO[modalidade];
  const rank = fluxo.indexOf(estado);
  if (rank < 0) {
    return { opcoes: [], bloqueio: "Estado desconhecido — não há próximo estado." };
  }

  let opcoes = fluxo.slice(rank + 1).map((valor) => ({
    valor,
    rotulo: rotuloEstadoEncomenda(valor),
  }));
  if (ESTADOS_CANCELAVEIS.includes(estado)) {
    opcoes.push({ valor: "cancelled", rotulo: rotuloEstadoEncomenda("cancelled") });
  }

  if (opcoes.length === 0) {
    return { opcoes: [], bloqueio: "Encomenda fechada — não há próximo estado." };
  }

  const soCancelar = () => opcoes.filter((x) => x.valor === "cancelled");
  let bloqueio: string | null = null;

  if (opcoes.some((x) => x.valor !== "cancelled")) {
    if (o.financial_status === "PAGAMENTO_REJEITADO") {
      bloqueio =
        "Pagamento rejeitado: o cliente tem de enviar um novo comprovativo antes de a encomenda avançar.";
      opcoes = soCancelar();
    } else if (
      o.payment_policy === "pagamento_antecipado" &&
      o.financial_status !== "PAGO_CONFIRMADO"
    ) {
      bloqueio =
        "Pagamento antecipado por confirmar. Valide o pagamento em «Validação de pagamentos» antes de preparar a encomenda.";
      opcoes = soCancelar();
    } else if (o.total_confirmacao_pendente) {
      bloqueio = "O cliente ainda tem de confirmar o novo total da encomenda.";
      opcoes = soCancelar();
    } else if (modalidade === "delivery" && o.delivery_fee_pendente) {
      const filtradas = opcoes.filter((x) => !ESTADOS_COM_TAXA_OBRIGATORIA.includes(x.valor));
      if (filtradas.length < opcoes.length) {
        bloqueio = "Taxa de entrega por definir: defina a taxa antes de expedir a encomenda.";
      }
      opcoes = filtradas;
    }
  }

  return { opcoes, bloqueio };
}

export interface OpcaoEstadoEncomenda {
  valor: string;
  rotulo: string;
  /** Pode ser escolhido agora (estado à frente e sem trava). */
  permitido: boolean;
  /** É o estado actual da encomenda. */
  actual: boolean;
}

/**
 * Lista completa de estados para o dropdown do painel de gestão: os estados
 * do fluxo da modalidade (mais «Cancelado»). O actual fica marcado e os que
 * não são permitidos (passados, já fechados ou bloqueados) vêm `permitido:
 * false` para a interface os mostrar desactivados — nunca escondidos.
 */
export function opcoesEstadoEncomenda(o: EncomendaParaTransicao): {
  opcoes: OpcaoEstadoEncomenda[];
  bloqueio: string | null;
} {
  const modalidade = modalidadeDe(o.delivery_method);
  const estado = normalizarEstado(o.status, modalidade);
  const { opcoes: permitidos, bloqueio } = proximosEstadosEncomenda(o);
  const permitidoSet = new Set(permitidos.map((p) => p.valor));
  const valores = [...FLUXO[modalidade], "cancelled"];
  return {
    opcoes: valores.map((valor) => ({
      valor,
      rotulo: rotuloEstadoEncomenda(valor),
      permitido: permitidoSet.has(valor),
      actual: valor === estado,
    })),
    bloqueio,
  };
}

/** «Confirmo que recebi» — opcional, disponível a partir de ENTREGUE. */
export function podeConfirmarRecebimento(
  estado: string,
  confirmadoEm?: string | null
): boolean {
  if (confirmadoEm) return false;
  return estado === "delivered" || estado === "completed";
}
