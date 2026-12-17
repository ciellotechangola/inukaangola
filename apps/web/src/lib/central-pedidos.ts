/**
 * A CENTRAL DE PEDIDOS DA GESTÃO — os tipos que os dois lados partilham.
 *
 * O gerente recebe quatro coisas diferentes, que sempre viveram em quatro
 * ecrãs diferentes: encomendas de produtos, conversas à espera de resposta,
 * candidaturas de revendedores e candidaturas de colaboradores. Aqui estão as
 * quatro à mesma mesa, com um formato comum — o que muda é a origem, não a
 * maneira de as tratar.
 *
 * Este ficheiro é **só** tipos e rótulos: pode ser importado pelo browser sem
 * arrastar o cliente de servidor. Quem vai buscar os dados é
 * `central-pedidos-server.ts`.
 */

export type TipoCentral = "produtos" | "mensagens" | "revendedores" | "colaboradores";

export interface LinhaProduto {
  nome: string;
  quantidade: number;
  preco: number;
}

/** Um passo do percurso de um pedido: quem, quando, o que mudou. */
export interface EventoHistorico {
  em: string;
  estado: string;
  por: string | null;
  nota: string | null;
}

export interface PedidoProduto {
  /** `site` = encomenda de cliente final; `grosso` = pedido de revendedor. */
  origem: "site" | "grosso";
  id: string;
  referencia: string;
  estado: string;
  valor: number;
  unidades: number | null;
  criadoEm: string;
  cliente: string;
  telefone: string | null;
  provincia: string | null;
  mensagem: string | null;
  resposta: string | null;
  itens: LinhaProduto[];
  historico: EventoHistorico[];
  /** 0050: `revendedor` nas encomendas feitas com preço de grosso. */
  tipoConta: "cliente" | "revendedor";
  /** 0048: código INK-ANO-NNNNNN. */
  rastreio: string | null;
  /** 0049: estado financeiro, independente do estado logístico. */
  financeiro: string | null;
  /** 0049: `pagamento_antecipado` | `pagamento_combinado`. */
  politicaPagamento: string | null;
  /** 0048: `pickup` (delegação de Luanda) ou `delivery` (domicílio). */
  modalidade: "pickup" | "delivery" | null;
  /** 0048: taxa de entrega ainda por definir — bloqueia a expedição. */
  taxaPorDefinir: boolean;
  /** 0049: o cliente ainda tem de confirmar o novo total. */
  totalPorConfirmar: boolean;
}

export interface PedidoMensagem {
  id: string;
  titulo: string;
  de: string;
  papel: string | null;
  ultima: string;
  quando: string;
  naoLidas: number;
}

export interface SolicitacaoRevendedor {
  id: string;
  tipo: "pessoa" | "empresa";
  nome: string;
  telefone: string;
  email: string | null;
  nif: string | null;
  provincia: string | null;
  mensagem: string | null;
  estado: string;
  resposta: string | null;
  criadoEm: string;
  tratadoEm: string | null;
  tratadoPor: string | null;
}

export interface SolicitacaoColaborador {
  id: string;
  nome: string;
  telefone: string;
  provincia: string | null;
  mensagem: string | null;
  origem: string | null;
  estado: string;
  criadoEm: string;
  tratadoEm: string | null;
  tratadoPor: string | null;
}

export interface Central {
  produtos: PedidoProduto[];
  mensagens: PedidoMensagem[];
  revendedores: SolicitacaoRevendedor[];
  colaboradores: SolicitacaoColaborador[];
  /** Contagens da base (0051). Nunca o `length` da lista. */
  totais: TotaisCentral;
  /** Quem está a ver o quê — para o zero deixar de ser ambíguo. */
  ambito: AmbitoCentral | null;
  /** Quantas linhas cada lista traz. O resto está na base e conta nos totais. */
  limite: number;
  /** Categorias cuja leitura falhou (≠ categoria vazia). */
  falhas: TipoCentral[];
  /** O que não se conseguiu ler (migração em falta, tabela ausente…). */
  avisos: string[];
}

export interface ContagemCategoria {
  total: number;
  pendentes: number;
}

export interface TotaisCentral {
  produtos: ContagemCategoria & { site: number; grosso: number };
  mensagens: ContagemCategoria;
  revendedores: ContagemCategoria;
  colaboradores: ContagemCategoria;
  /** `true` quando os números vêm da base; `false` quando são estimados. */
  exatos: boolean;
}

export interface AmbitoCentral {
  papel: string;
  gestor: boolean;
  nacional: boolean;
  provincia_id: string | null;
  provincia: string | null;
  rotulo: string;
}

export interface OpcaoEstado {
  valor: string;
  rotulo: string;
}

/**
 * Estados por tipo de pedido. São os da base, com o nome que a gestão usa —
 * não se inventa um estado que a tabela não conheça.
 */
export const ESTADOS_ENCOMENDA: OpcaoEstado[] = [
  { valor: "pending", rotulo: "Pendente" },
  { valor: "confirmed", rotulo: "Confirmada" },
  { valor: "preparing", rotulo: "Em preparação" },
  { valor: "ready_pickup", rotulo: "Pronta para levantamento" },
  { valor: "picked_up", rotulo: "Recolhida para envio" },
  { valor: "in_delivery", rotulo: "Em entrega" },
  { valor: "shipped", rotulo: "Expedida" },
  { valor: "in_transit", rotulo: "Em trânsito" },
  { valor: "arrived", rotulo: "Chegou ao destino" },
  { valor: "delivered", rotulo: "Entregue" },
  { valor: "completed", rotulo: "Concluída" },
  { valor: "cancelled", rotulo: "Cancelada" },
];

export const ESTADOS_GROSSO: OpcaoEstado[] = [
  { valor: "novo", rotulo: "Pendente" },
  { valor: "em_analise", rotulo: "Em análise" },
  { valor: "cotado", rotulo: "Respondido (cotado)" },
  { valor: "aprovado", rotulo: "Aprovado" },
  { valor: "enviado", rotulo: "Enviado" },
  { valor: "entregue", rotulo: "Entregue" },
  { valor: "cancelado", rotulo: "Rejeitado" },
];

export const ESTADOS_CANDIDATURA: OpcaoEstado[] = [
  { valor: "novo", rotulo: "Pendente" },
  { valor: "em_contacto", rotulo: "Em análise" },
  { valor: "aprovado", rotulo: "Aprovado" },
  { valor: "recusado", rotulo: "Rejeitado" },
];

/** A cor de cada estado, igual à que o resto da gestão usa. */
export function corEstado(estado: string): string {
  switch (estado) {
    case "novo":
    case "pending":
      return "bg-[#2A2410] text-[#FFD76A]";
    case "em_contacto":
    case "em_analise":
    case "confirmed":
      return "bg-blue-950/60 text-blue-200";
    case "cotado":
    case "preparing":
      return "bg-indigo-950/60 text-indigo-200";
    case "aprovado":
    case "ready_pickup":
      return "bg-emerald-950/60 text-emerald-200";
    case "enviado":
    case "in_delivery":
    case "picked_up":
    case "shipped":
    case "in_transit":
      return "bg-cyan-950/60 text-cyan-200";
    case "arrived":
      return "bg-blue-950/60 text-blue-200";
    case "entregue":
    case "delivered":
    case "completed":
      return "bg-green-950/60 text-green-200";
    case "cancelado":
    case "cancelled":
    case "recusado":
      return "bg-red-950/60 text-red-200";
    default:
      return "bg-[#262626] text-[#A3A3A3]";
  }
}

/** O nome do estado no ecrã, sem depender de o chamador saber a tabela. */
export function rotuloEstado(estado: string): string {
  const todas = [...ESTADOS_ENCOMENDA, ...ESTADOS_GROSSO, ...ESTADOS_CANDIDATURA];
  return todas.find((e) => e.valor === estado)?.rotulo ?? estado;
}

/**
 * Estado financeiro (0049), em português corrente. O financeiro é independente
 * do logístico: uma encomenda pode estar «Em preparação» e ainda
 * «Aguarda pagamento» — e é isso que a central tem de mostrar.
 */
const ROTULOS_FINANCEIROS: Record<string, string> = {
  AGUARDA_PAGAMENTO: "Aguarda pagamento",
  COMPROVATIVO_ENVIADO: "Comprovativo submetido",
  COMPROVATIVO_SUBMETIDO: "Comprovativo submetido",
  EM_VALIDACAO: "Em validação",
  PAGO_CONFIRMADO: "Pago",
  PAGAMENTO_COMBINADO: "Pagamento na entrega",
  PAGAMENTO_DISPENSADO: "Pagamento dispensado",
  PAGAMENTO_REJEITADO: "Comprovativo rejeitado",
  COMPROVATIVO_REJEITADO: "Comprovativo rejeitado",
  AGUARDA_CONFIRMACAO_TOTAL: "Aguarda confirmação do total",
};

export function rotuloFinanceiro(estado: string | null): string | null {
  if (!estado) return null;
  return ROTULOS_FINANCEIROS[estado] ?? estado;
}

/**
 * As transições que `update_order_status()` aceita, iguais às da 0048.
 * A Central mostrava todos os estados em qualquer momento e o gerente batia
 * sempre na mesma parede: «Transição de estado inválida: pending → preparing».
 * A lista de opções passa a ser só a das transições possíveis a partir do
 * estado actual — o estado actual já está no selo do cartão.
 */
const TRANSICOES_ENCOMENDA: Record<"pickup" | "delivery", Record<string, string[]>> = {
  pickup: {
    pending: ["confirmed", "cancelled"],
    confirmed: ["preparing", "cancelled"],
    preparing: ["ready_pickup", "cancelled"],
    ready_pickup: ["delivered", "cancelled"],
  },
  delivery: {
    pending: ["confirmed", "cancelled"],
    confirmed: ["preparing", "cancelled"],
    preparing: ["picked_up", "in_delivery", "cancelled"],
    picked_up: ["shipped", "cancelled"],
    in_delivery: ["in_transit", "delivered"],
    shipped: ["in_transit"],
    in_transit: ["arrived"],
    arrived: ["delivered"],
  },
};

const ESTADOS_DE_EXPEDICAO = ["shipped", "in_transit", "arrived", "delivered"];

/**
 * Próximos estados possíveis para um pedido, já com as travas da 0049
 * (pagamento rejeitado, pagamento antecipado por confirmar, total pendente)
 * e da 0048 (taxa de entrega por definir). `bloqueio` explica por que motivo
 * só resta (ou nem isso) cancelar.
 */
export function proximosEstados(p: PedidoProduto): {
  opcoes: OpcaoEstado[];
  bloqueio: string | null;
} {
  if (p.origem === "grosso") {
    // O grosso não tem máquina de estados: responder ao pedido aceita qualquer
    // um dos estados da tabela, e o actual fica seleccionado por defeito.
    return { opcoes: ESTADOS_GROSSO, bloqueio: null };
  }

  const modalidade = p.modalidade ?? "pickup";
  const brutos = TRANSICOES_ENCOMENDA[modalidade][p.estado] ?? [];
  let opcoes: OpcaoEstado[] = brutos.map((valor) => ({
    valor,
    rotulo: rotuloEstado(valor),
  }));
  if (opcoes.length === 0) {
    return { opcoes: [], bloqueio: "Encomenda fechada — não há próximo estado." };
  }

  const podeCancelar = () => opcoes.filter((o) => o.valor === "cancelled");
  let bloqueio: string | null = null;

  if (opcoes.some((o) => o.valor !== "cancelled")) {
    if (p.financeiro === "PAGAMENTO_REJEITADO") {
      bloqueio =
        "Pagamento rejeitado: o cliente tem de enviar um novo comprovativo antes de a encomenda avançar.";
      opcoes = podeCancelar();
    } else if (
      p.politicaPagamento === "pagamento_antecipado" &&
      p.financeiro !== "PAGO_CONFIRMADO"
    ) {
      bloqueio =
        "Pagamento antecipado por confirmar. Valide o pagamento em «Validação de pagamentos» antes de preparar a encomenda.";
      opcoes = podeCancelar();
    } else if (p.totalPorConfirmar) {
      bloqueio = "O cliente ainda tem de confirmar o novo total da encomenda.";
      opcoes = podeCancelar();
    } else if (modalidade === "delivery" && p.taxaPorDefinir) {
      const filtradas = opcoes.filter((o) => !ESTADOS_DE_EXPEDICAO.includes(o.valor));
      if (filtradas.length < opcoes.length) {
        bloqueio =
          "Taxa de entrega por definir: defina a taxa antes de expedir a encomenda.";
      }
      opcoes = filtradas;
    }
  }

  return { opcoes, bloqueio };
}

/** Está à espera de alguém? É isto que conta no badge de cada categoria. */
export function estaPendente(tipo: TipoCentral, estado: string): boolean {
  if (tipo === "mensagens") return true;
  if (tipo === "produtos") return estado === "pending" || estado === "novo" || estado === "em_analise";
  return estado === "novo";
}
