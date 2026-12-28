import { createClientBrowser } from "./supabase-browser";
import { simulacaoAtivaNoBrowser } from "./simulacao";
import { gravarEncomendaSimulada, referenciaSimulada } from "./simulacao-store";

export type OrderStatus =
  | "pending"
  | "confirmed"
  | "preparing"
  | "picked_up"
  | "shipped"
  | "in_transit"
  | "arrived"
  | "ready_pickup"
  | "in_delivery"
  | "delivered"
  | "completed"
  | "cancelled";

/** Um passo do percurso, com a hora em que aconteceu. */
export interface HistoricoEncomenda {
  id: string;
  status: OrderStatus;
  previous_status: OrderStatus | null;
  notes: string | null;
  detalhe?: Record<string, unknown> | null;
  publico?: boolean;
  /** Responsável pela mudança (preenchido pelo histórico da base). */
  changed_by?: string | null;
  created_at: string;
}

/** Endereço estruturado — tudo obrigatório na entrega ao domicílio. */
export interface DadosEntrega {
  provinciaId: string;
  municipio: string;
  bairro: string;
  rua: string;
  pontoReferencia: string;
}

export type PaymentStatus = "pending" | "partial" | "paid" | "refunded";

/** 0049: o dinheiro e a logística são duas linhas de estado independentes. */
export type FinancialStatus =
  | "AGUARDA_PAGAMENTO"
  | "COMPROVATIVO_ENVIADO"
  | "EM_VALIDACAO"
  | "PAGO_CONFIRMADO"
  | "PAGAMENTO_REJEITADO"
  | "PAGAMENTO_DISPENSADO"
  | "PAGAMENTO_COMBINADO";

export type PaymentPolicy = "pagamento_antecipado" | "pagamento_combinado";

export const ROTULO_FINANCEIRO: Record<FinancialStatus, string> = {
  AGUARDA_PAGAMENTO: "Aguardando pagamento",
  COMPROVATIVO_ENVIADO: "Comprovativo submetido",
  EM_VALIDACAO: "Em validação",
  PAGO_CONFIRMADO: "Pagamento confirmado",
  PAGAMENTO_REJEITADO: "Pagamento recusado",
  PAGAMENTO_DISPENSADO: "Pagamento combinado autorizado",
  PAGAMENTO_COMBINADO: "Pagamento combinado",
};

export const CLASSE_FINANCEIRO: Record<FinancialStatus, string> = {
  AGUARDA_PAGAMENTO: "bg-yellow-950/60 text-yellow-200",
  COMPROVATIVO_ENVIADO: "bg-blue-950/60 text-blue-200",
  EM_VALIDACAO: "bg-indigo-950/60 text-indigo-200",
  PAGO_CONFIRMADO: "bg-green-950/60 text-green-200",
  PAGAMENTO_REJEITADO: "bg-red-950/60 text-red-200",
  PAGAMENTO_DISPENSADO: "bg-cyan-950/60 text-cyan-200",
  PAGAMENTO_COMBINADO: "bg-cyan-950/60 text-cyan-200",
};

/** Método de pagamento dinâmico (0055) — gerido pelo Gestor Máximo. */
export interface MetodoPagamento {
  id: string;
  nome: string;
  tipo: "banco" | "express";
  banco: string | null;
  titular: string | null;
  iban: string | null;
  credencial: string | null;
  imagem_url: string | null;
  instrucoes: string | null;
  ordem: number;
  is_active?: boolean;
}

export interface DadosPagamento {
  express: string;
  iban: string;
  titular: string;
  instrucoes: string;
  /** 0055: lista de métodos activos. Ausente em bases por migrar. */
  metodos?: MetodoPagamento[];
  /** 0055: mensagem institucional apresentada após a escolha do método. */
  mensagem?: string;
}

export interface Comprovativo {
  id: string;
  order_id: string;
  file_name: string;
  file_type: string;
  file_size: number;
  status: "enviado" | "em_validacao" | "aprovado" | "rejeitado" | "substituido";
  rejection_reason: string | null;
  submitted_at: string;
  reviewed_at: string | null;
  validated_amount: number | null;
  url?: string;
  metodo_pagamento_id?: string | null;
  metodo_pagamento_nome?: string | null;
}

export interface EstadoFinanceiro {
  id: string;
  financial_status: FinancialStatus;
  payment_policy: PaymentPolicy;
  payment_mode: "TRANSFERENCIA_BANCARIA_EXPRESS" | "PAGAMENTO_COM_REPRESENTANTE";
  payment_exception_source: "territorio" | "autorizacao_individual" | "historico" | null;
  payment_authorization_id: string | null;
  payment_authorized_by: string | null;
  payment_authorized_at: string | null;
  assigned_representative_id: string | null;
  payment_validated_amount: number | null;
  payment_validated_by: string | null;
  payment_validated_at: string | null;
  payment_rejection_reason: string | null;
  total_confirmacao_pendente: boolean;
  total_confirmado_em: string | null;
  total_amount: number;
  delivery_fee: number;
  delivery_fee_pendente: boolean;
  /** 0055: descrição do que a taxa cobra (definida pelo gestor). */
  taxa_descricao?: string | null;
  payment_method_id?: string | null;
  tracking_code: string | null;
  reference: string;
  /** Estado logístico, quando a consulta o traz junto. */
  status?: OrderStatus;
}

/**
 * Estado que a gestão pode dar a uma venda no momento em que a regista.
 * O colaborador não tem esta escolha: a venda dele nasce pendente de validação.
 */
export type EstadoNoRegisto = "pago" | "nao_pago";

export interface CartLine {
  product_id: string;
  quantity: number;
  /**
   * Preço unitário praticado. Só a gestão o envia e só a gestão o pode
   * desviar do catálogo (`register_sale` recusa com 42501 quem não for
   * gestor). As encomendas e reservas ignoram o campo.
   */
  unit_price?: number;
}

export interface PlaceOrderResult {
  order_id: string;
  reference: string;
  /** Código público INK-ANO-NNNNNN (0048). Ausente em bases por migrar. */
  tracking_code?: string;
  total: number;
  /** Taxa já incluída em `total`. Zero quando ainda está pendente. */
  delivery_fee?: number;
  /** `true` = taxa não confirmada; nesse caso NÃO entra no total. */
  delivery_fee_pendente?: boolean;
  modalidade?: "pickup" | "delivery";
  /** Cliente final ou revendedor (0050). Ausente em bases por migrar. */
  tipo_conta?: "cliente" | "revendedor";
  /** Preenchido pela migração 0049. Ausente em bases por migrar. */
  financial_status?: FinancialStatus;
  payment_policy?: PaymentPolicy;
  /** 0056: loja escolhida para retirada e respetiva província. */
  pickup_store_id?: string | null;
  pickup_store_nome?: string | null;
  pickup_provincia_id?: string | null;
  /** 0060: kit de revenda, quando a encomenda é de um kit. */
  kit_id?: string | null;
  kit_nome?: string | null;
  kit_slug?: string | null;
  duplicated: boolean;
}

export interface SaleResult {
  sale_id: string;
  reference: string;
  total: number;
  duplicated: boolean;
  /** Estado em que a venda ficou: `pendente_validacao` para o colaborador. */
  estado?: string;
}

export interface SellerStats {
  period_from: string;
  period_to: string;
  total_sales_value: number;
  sales_count: number;
  units_sold: number;
  customers_count: number;
  top_products: { name: string; units: number; value: number }[];
}

export interface DashboardStats {
  period_from: string;
  period_to: string;
  sales_total_value: number;
  sales_count: number;
  orders_count: number;
  orders_by_status: Record<string, number>;
  customers_count: number;
  sellers_count: number;
  active_reservations: number;
  pending_discounts: number;
  low_stock_products: { name: string; quantity: number; low_stock_threshold: number }[];
  sales_by_seller: { seller: string; sales: number; value: number }[];
  top_products: { name: string; units: number; value: number }[];
}

function rpcError(error: { message: string; code?: string } | null): never | void {
  if (!error) return;

  // PGRST202 = a função não existe no PostgREST. Na prática é sempre a mesma
  // coisa: falta aplicar uma migração. Sem esta tradução, o utilizador via
  // "Could not find the function public.register_sale_by_phone(...)" e não
  // tinha como saber que a correcção era colar um ficheiro SQL.
  if (error.code === "PGRST202" || /Could not find the function/i.test(error.message)) {
    throw new Error(
      "Esta operação precisa de uma actualização da base de dados que ainda não foi aplicada. " +
        "Cole os ficheiros supabase/PATCH_*.sql que faltarem (por ordem, ver supabase/README.md) no SQL Editor do Supabase."
    );
  }

  throw new Error(error.message);
}

/** Cria uma encomenda. O preço e o stock são validados no servidor. */
export async function placeOrder(
  items: CartLine[],
  options: {
    deliveryMethod?: "pickup" | "delivery";
    deliveryAddress?: string;
    contactPhone?: string;
    notes?: string;
    clientRef?: string;
    /** Obrigatório quando `deliveryMethod === "delivery"` (0048). */
    entrega?: DadosEntrega;
    /** `revendedor` usa preços de revenda e mínimo de unidades (0050). */
    tipoConta?: "cliente" | "revendedor";
    /** 0056: loja validada onde o cliente levanta (obrigatório na retirada). */
    pickupStoreId?: string;
    /**
     * 0060: kit de revenda INUKA Business Partners 2027. O servidor valida a
     * composição, aplica o preço fixo do kit e reserva as referências.
     */
    kitId?: string;
  } = {}
): Promise<PlaceOrderResult> {
  // Simulação de perfil: a encomenda é fictícia. Calcula-se o total com os
  // preços reais (só leitura) para o ecrã de sucesso mostrar valores
  // coerentes, guarda-se no dispositivo e nunca se chama `place_order` — o
  // stock, as vendas e as comissões reais ficam intactos.
  if (simulacaoAtivaNoBrowser()) {
    return placeOrderSimulado(items, options);
  }

  const supabase = createClientBrowser();
  // `p_tipo_conta` só viaja no checkout de revenda. O PostgREST **não ignora**
  // argumentos desconhecidos: numa base que ainda não tenha a 0050 responde
  // PGRST202 (função não encontrada) e o checkout de cliente parava. Sem este
  // campo, o cliente usa a assinatura de 11 argumentos da 0048 e funciona nas
  // duas situações.
  // `p_pickup_store_id` (0056) segue a mesma regra: só é enviado quando há
  // loja escolhida, para o checkout continuar a funcionar em bases antigas.
  // `p_kit_id` (0060) só viaja em encomendas de kit — as encomendas normais
  // continuam a usar a assinatura sem o argumento.
  const { data, error } = await supabase.rpc("place_order", {
    p_items: items,
    p_delivery_method: options.deliveryMethod ?? "pickup",
    p_delivery_address: options.deliveryAddress ?? null,
    p_contact_phone: options.contactPhone ?? null,
    p_notes: options.notes ?? null,
    p_client_ref: options.clientRef ?? crypto.randomUUID(),
    p_delivery_provincia_id: options.entrega?.provinciaId ?? null,
    p_delivery_municipio: options.entrega?.municipio ?? null,
    p_delivery_bairro: options.entrega?.bairro ?? null,
    p_delivery_rua: options.entrega?.rua ?? null,
    p_delivery_ponto_referencia: options.entrega?.pontoReferencia ?? null,
    ...(options.tipoConta ? { p_tipo_conta: options.tipoConta } : {}),
    ...(options.pickupStoreId ? { p_pickup_store_id: options.pickupStoreId } : {}),
    ...(options.kitId ? { p_kit_id: options.kitId } : {}),
  });
  rpcError(error);
  return data as PlaceOrderResult;
}

async function placeOrderSimulado(
  items: CartLine[],
  options: {
    deliveryMethod?: "pickup" | "delivery";
    entrega?: DadosEntrega;
    tipoConta?: "cliente" | "revendedor";
    pickupStoreId?: string;
    kitId?: string;
  }
): Promise<PlaceOrderResult> {
  const supabase = createClientBrowser();
  const tipoConta = options.tipoConta === "revendedor" ? "revendedor" : "cliente";
  const ids = [...new Set(items.map((i) => i.product_id))];

  const { data: produtosRaw } = ids.length
    ? await supabase.from("products").select("id, name, sku, official_price").in("id", ids)
    : { data: [] as unknown[] };
  const produtos = new Map<string, { nome: string; sku: string | null; preco: number }>();
  for (const p of (produtosRaw ?? []) as {
    id: string;
    name?: string;
    sku?: string | null;
    official_price?: number | string | null;
  }[]) {
    produtos.set(p.id, {
      nome: p.name ?? "Produto",
      sku: p.sku ?? null,
      preco: Number(p.official_price ?? 0) || 0,
    });
  }

  // Preço de grosso real (só leitura) para o total fictício ser coerente.
  let precosGrosso: Map<string, number> | null = null;
  if (tipoConta === "revendedor" && !options.kitId) {
    try {
      const { data } = await supabase.rpc("revendedor_catalogo");
      const mapa = new Map<string, number>();
      for (const l of (data ?? []) as { product_id: string; preco_grosso?: number | string }[]) {
        mapa.set(l.product_id, Number(l.preco_grosso ?? 0) || 0);
      }
      precosGrosso = mapa;
    } catch {
      precosGrosso = null;
    }
  }

  // Kit de revenda: preço fixo do kit, como na base.
  let kit: { id: string; nome: string; slug: string; preco: number } | null = null;
  if (options.kitId) {
    const { data } = await supabase
      .from("revenda_kits")
      .select("id, nome, slug, preco_revendedor")
      .eq("id", options.kitId)
      .maybeSingle();
    const k = data as {
      id: string;
      nome: string;
      slug: string;
      preco_revendedor?: number | string | null;
    } | null;
    if (k) {
      kit = { id: k.id, nome: k.nome, slug: k.slug, preco: Number(k.preco_revendedor ?? 0) || 0 };
    }
  }

  const linhas = items.map((i) => {
    const prod = produtos.get(i.product_id);
    const preco = kit
      ? (prod?.preco ?? 0)
      : tipoConta === "revendedor"
        ? (precosGrosso?.get(i.product_id) ?? prod?.preco ?? 0)
        : (prod?.preco ?? 0);
    return {
      product_id: i.product_id,
      nome: prod?.nome ?? "Produto",
      sku: prod?.sku ?? null,
      quantity: i.quantity,
      unit_price: preco,
      total_price: preco * i.quantity,
    };
  });

  let total = linhas.reduce((soma, l) => soma + l.total_price, 0);
  let itensFinais = linhas;
  if (kit) {
    total = kit.preco;
    const precoKit = kit.preco;
    const somaPeso = linhas.reduce((soma, l) => soma + l.unit_price * l.quantity, 0) || 1;
    let acumulado = 0;
    itensFinais = linhas.map((l, idx) => {
      const parte =
        idx === linhas.length - 1
          ? precoKit - acumulado
          : Math.round((precoKit * (l.unit_price * l.quantity)) / somaPeso);
      acumulado += parte;
      return { ...l, total_price: parte };
    });
  }

  const { id, reference, tracking } = referenciaSimulada();
  const modalidade = options.deliveryMethod === "delivery" ? "delivery" : "pickup";
  gravarEncomendaSimulada({
    id,
    reference,
    tracking_code: tracking,
    created_at: new Date().toISOString(),
    total,
    delivery_fee: 0,
    delivery_method: modalidade,
    tipo_conta: tipoConta,
    status: "pending",
    financial_status: "PAGAMENTO_DISPENSADO",
    pickup_store_nome: null,
    kit_nome: kit?.nome ?? null,
    kit_slug: kit?.slug ?? null,
    delivery_municipio: options.entrega?.municipio ?? null,
    delivery_bairro: options.entrega?.bairro ?? null,
    delivery_rua: options.entrega?.rua ?? null,
    items: itensFinais,
  });

  return {
    order_id: id,
    reference,
    tracking_code: tracking,
    total,
    delivery_fee: 0,
    delivery_fee_pendente: false,
    modalidade,
    tipo_conta: tipoConta,
    financial_status: "PAGAMENTO_DISPENSADO",
    payment_policy: "pagamento_combinado",
    pickup_store_id: options.pickupStoreId ?? null,
    pickup_store_nome: null,
    pickup_provincia_id: null,
    kit_id: kit?.id ?? null,
    kit_nome: kit?.nome ?? null,
    kit_slug: kit?.slug ?? null,
    duplicated: false,
  };
}

async function totalSimulado(itens: CartLine[]): Promise<number> {
  try {
    const supabase = createClientBrowser();
    const ids = [...new Set(itens.map((i) => i.product_id))];
    if (!ids.length) return 0;
    const { data } = await supabase.from("products").select("id, official_price").in("id", ids);
    const precos = new Map<string, number>();
    for (const p of (data ?? []) as { id: string; official_price?: number | string | null }[]) {
      precos.set(p.id, Number(p.official_price ?? 0) || 0);
    }
    return itens.reduce((soma, i) => soma + (precos.get(i.product_id) ?? 0) * (Number(i.quantity) || 0), 0);
  } catch {
    return 0;
  }
}

export interface ResultadoMudancaEstado {
  changed?: boolean;
  /** 0054: a nota (resposta ao solicitante) ficou gravada no histórico. */
  nota_guardada?: boolean;
  status?: string;
  rotulo?: string;
  salto?: boolean;
  [chave: string]: unknown;
}

export async function updateOrderStatus(
  orderId: string,
  status: OrderStatus,
  notes?: string,
  transporte: {
    carrier?: string | null;
    shippingReference?: string | null;
    internalNotes?: string | null;
  } = {}
): Promise<ResultadoMudancaEstado> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("update_order_status", {
    p_order_id: orderId,
    p_status: status,
    p_notes: notes ?? null,
    p_carrier: transporte.carrier ?? null,
    p_shipping_reference: transporte.shippingReference ?? null,
    p_internal_notes: transporte.internalNotes ?? null,
  });
  rpcError(error);
  return (data ?? {}) as ResultadoMudancaEstado;
}

/**
 * «Confirmo que recebi o pedido» (0052).
 *
 * Opcional e só quando a encomenda está CONCLUÍDO. Não muda o estado: grava
 * a data, o autor e uma entrada no histórico como comprovativo de recebimento.
 */
export async function confirmarRecebimentoEncomenda(orderId: string): Promise<{
  confirmado: boolean;
  ja_confirmado?: boolean;
  receipt_confirmed_at: string;
}> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("confirmar_recebimento_encomenda", {
    p_order_id: orderId,
  });
  rpcError(error);
  return data as { confirmado: boolean; ja_confirmado?: boolean; receipt_confirmed_at: string };
}

/**
 * Confirmar a taxa de transporte. O total da encomenda só passa a incluir a
 * taxa depois deste passo — e a base recusa expedir sem ele.
 */
export async function definirTaxaEncomenda(
  orderId: string,
  taxa: number,
  observacao?: string,
  descricao?: string
): Promise<{
  delivery_fee: number;
  descricao?: string | null;
  total: number;
  confirmacao_total_pendente?: boolean;
}> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("definir_taxa_encomenda", {
    p_order_id: orderId,
    p_taxa: taxa,
    p_observacao: observacao ?? null,
    p_descricao: descricao ?? null,
  });
  rpcError(error);
  return data as { delivery_fee: number; descricao?: string | null; total: number };
}

export async function createReservation(
  items: CartLine[],
  notes?: string
): Promise<{ reservation_id: string; expires_at: string }> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("create_reservation", {
    p_items: items,
    p_expires_at: null,
    p_notes: notes ?? null,
  });
  rpcError(error);
  return data as { reservation_id: string; expires_at: string };
}

export async function cancelReservation(reservationId: string): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("cancel_reservation", { p_reservation_id: reservationId });
  rpcError(error);
}

export async function registerSale(
  items: CartLine[],
  options: {
    customerId?: string | null;
    paymentMethod?: string;
    paymentStatus?: PaymentStatus;
    notes?: string;
    clientRef?: string;
    /**
     * A quem fica a venda. Omitido = fica com quem regista (o caso do
     * colaborador). Só a gestão pode indicar outra pessoa — a base de dados
     * recusa o resto com 42501.
     */
    sellerId?: string | null;
    /**
     * Estado da venda no registo: `pago` (valor recebido e confirmado) ou
     * `nao_pago` (valor por receber). **Só a gestão** — a base recusa com 42501
     * quem não for gestor, e o colaborador nunca o envia. Omitido, a venda de
     * um gestor nasce validada e não paga; a de um colaborador nasce pendente
     * de validação.
     */
    estado?: EstadoNoRegisto;
  } = {}
): Promise<SaleResult> {
  if (simulacaoAtivaNoBrowser()) {
    const total = await totalSimulado(items);
    return {
      sale_id: crypto.randomUUID(),
      reference: referenciaSimulada().reference.replace("SIM-", "SIM-VND-"),
      total,
      duplicated: false,
      estado: options.estado === "pago" ? "pago" : "pendente_validacao",
    };
  }
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("register_sale", {
    p_items: items,
    p_customer_id: options.customerId ?? null,
    p_payment_method: options.paymentMethod ?? null,
    p_payment_status: options.paymentStatus ?? "pending",
    p_notes: options.notes ?? null,
    p_client_ref: options.clientRef ?? crypto.randomUUID(),
    p_seller_id: options.sellerId ?? null,
    p_estado: options.estado ?? null,
  });
  rpcError(error);
  return data as SaleResult;
}

/**
 * Regista uma venda pelo telefone do cliente — o telefone é o cadastro.
 *
 * Serve os dois casos, e é a base de dados que decide qual é:
 *
 *  - **o número já tem conta** — o cliente entra na carteira do colaborador e a
 *    venda fica com o `customer_id` dele (`conquistado`);
 *  - **ainda não tem conta** — a venda fica com o telefone e nasce uma reserva
 *    com o nome, à espera do registo (`reservado`).
 *
 * Antes isto era um erro no primeiro caso («Este telefone já tem conta»), o que
 * obrigava a interface a associar o cliente primeiro e a registar a venda
 * depois. Duas chamadas para uma coisa só, e o telemóvel nem tinha esse passo.
 */
export async function registerSaleByPhone(
  items: CartLine[],
  phone: string,
  options: {
    customerName?: string;
    paymentMethod?: string;
    paymentStatus?: PaymentStatus;
    notes?: string;
    clientRef?: string;
    /** Só a gestão: a venda (e a carteira do cliente) fica com este colaborador. */
    sellerId?: string | null;
    /** Só a gestão: `pago` ou `nao_pago`. Ver `registerSale`. */
    estado?: EstadoNoRegisto;
  } = {}
): Promise<
  SaleResult & {
    customer_phone: string;
    customer_id: string | null;
    customer_name: string | null;
    /** O número já tinha conta: o cliente ficou na carteira de quem vendeu. */
    conquistado: boolean;
    /** O número não tinha conta: ficou reservado para quem vendeu. */
    reservado: boolean;
  }
> {
  if (simulacaoAtivaNoBrowser()) {
    const total = await totalSimulado(items);
    return {
      sale_id: crypto.randomUUID(),
      reference: referenciaSimulada().reference.replace("SIM-", "SIM-VND-"),
      total,
      duplicated: false,
      estado: options.estado === "pago" ? "pago" : "pendente_validacao",
      customer_phone: phone,
      customer_id: null,
      customer_name: options.customerName ?? "Cliente (simulação)",
      conquistado: false,
      reservado: true,
    };
  }
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("register_sale_by_phone", {
    p_items: items,
    p_customer_phone: phone,
    p_payment_method: options.paymentMethod ?? null,
    p_payment_status: options.paymentStatus ?? "pending",
    p_notes: options.notes ?? null,
    p_client_ref: options.clientRef ?? crypto.randomUUID(),
    p_customer_name: options.customerName?.trim() || null,
    p_seller_id: options.sellerId ?? null,
    p_estado: options.estado ?? null,
  });
  rpcError(error);

  return data as SaleResult & {
    customer_phone: string;
    customer_id: string | null;
    customer_name: string | null;
    conquistado: boolean;
    reservado: boolean;
  };
}

export interface CompraDoCliente {
  id: string;
  reference: string;
  created_at: string;
  total: number | string;
  payment_status: string;
  payment_method: string | null;
  seller_name: string | null;
  seller_phone: string | null;
  provincia: string | null;
  items: {
    name: string;
    sku: string | null;
    quantity: number;
    unit_price: number | string;
    total_price: number | string;
  }[];
}

/** As compras do próprio cliente, com quem vendeu e o que levou. */
export async function getMinhasCompras(): Promise<CompraDoCliente[]> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("minhas_compras");
  rpcError(error);
  return (data ?? []) as CompraDoCliente[];
}

export async function getSellerStats(from?: string, to?: string): Promise<SellerStats> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("seller_stats", {
    p_from: from ?? null,
    p_to: to ?? null,
  });
  rpcError(error);
  return data as SellerStats;
}

export async function getDashboardStats(from?: string, to?: string): Promise<DashboardStats> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("dashboard_stats", {
    p_from: from ?? null,
    p_to: to ?? null,
  });
  rpcError(error);
  return data as DashboardStats;
}

export async function linkCustomerByPhone(phone: string) {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("link_customer_by_phone", { p_phone: phone });
  rpcError(error);

  const res = data as {
    found: boolean;
    linked?: boolean;
    reason?: string;
    message?: string;
    customer_id?: string;
    phone?: string;
  };

  // Depois de vincular, fecha a reserva que exista para este número e entrega
  // as compras registadas antes do registo. Sem reserva, não faz nada.
  if (res.found && res.linked !== false && res.customer_id) {
    const { error: erroLigacao } = await supabase.rpc("ligar_reserva_ao_cliente", {
      p_customer_id: res.customer_id,
    });
    if (erroLigacao) console.warn("[INUKA] ligar_reserva_ao_cliente:", erroLigacao.message);
  }

  return res;
}

export interface RespostaNovoCliente {
  ok: boolean;
  /** O telefone já tinha conta: foi só vinculado. */
  existente: boolean;
  /** O telefone não tinha conta: ficou reservado à espera do registo. */
  reservado: boolean;
  id: string;
  nome: string;
  telefone: string;
  provincia?: string | null;
}

/**
 * O colaborador acrescenta alguém à carteira.
 *
 * Já não cria contas: se o telefone tiver conta, vincula; se não tiver, deixa
 * uma reserva que o registo do próprio cliente fecha. Ver
 * `POST /api/vendedor/clientes`.
 */
export async function criarClienteNaCarteira(entrada: {
  full_name: string;
  phone: string;
  neighborhood?: string;
  notes?: string;
}): Promise<RespostaNovoCliente> {
  // Simulação: não cria reservas reais nem mexe na carteira de ninguém.
  if (simulacaoAtivaNoBrowser()) {
    return {
      ok: true,
      existente: false,
      reservado: true,
      id: crypto.randomUUID(),
      nome: entrada.full_name,
      telefone: entrada.phone,
      provincia: null,
    };
  }

  const res = await fetch("/api/vendedor/clientes", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(entrada),
  });

  const corpo = (await res.json().catch(() => ({}))) as RespostaNovoCliente & { error?: string };
  if (!res.ok) throw new Error(corpo.error ?? "Não foi possível acrescentar o cliente.");
  return corpo;
}

export async function requestDiscount(
  productId: string,
  requestedPrice: number,  justification?: string
) {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("request_discount", {
    p_product_id: productId,
    p_requested_price: requestedPrice,
    p_justification: justification ?? null,
  });
  rpcError(error);
  return data as { discount_request_id: string; status: string };
}

export async function decideDiscount(
  requestId: string,
  approve: boolean,
  finalPrice?: number
) {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("decide_discount", {
    p_request_id: requestId,
    p_approve: approve,
    p_final_price: finalPrice ?? null,
  });
  rpcError(error);
  return data as { discount_request_id: string; status: string };
}

export async function setProductStock(
  productId: string,
  quantity: number,
  reason?: string,
  provinciaId?: string | null
) {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("set_product_stock", {
    p_product_id: productId,
    p_quantity: quantity,
    p_reason: reason ?? null,
    // `null` = armazém-sede; sem valor o servidor usa a província de quem chama.
    p_provincia_id: provinciaId ?? null,
  });
  rpcError(error);
}

export async function getOrCreateConversation(otherUserId: string): Promise<string> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("get_or_create_direct_conversation", {
    p_other_user: otherUserId,
  });
  rpcError(error);
  return data as string;
}

export async function markConversationRead(conversationId: string) {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("mark_conversation_read", {
    p_conversation_id: conversationId,
  });
  rpcError(error);
}

export async function pushSyncQueue(operations: unknown[]) {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("sync_push", { p_operations: operations });
  rpcError(error);
  return data as { count: number; results: unknown[] };
}

// ---------------------------------------------------------------------------
// Favoritos
// ---------------------------------------------------------------------------
export async function toggleFavorite(userId: string, productId: string): Promise<boolean> {
  const supabase = createClientBrowser();
  const { data: existing } = await supabase
    .from("favorites")
    .select("id")
    .eq("user_id", userId)
    .eq("product_id", productId)
    .maybeSingle();

  if (existing) {
    const { error } = await supabase.from("favorites").delete().eq("id", existing.id);
    rpcError(error);
    return false;
  }

  const { error } = await supabase.from("favorites").insert({ user_id: userId, product_id: productId });
  rpcError(error);
  return true;
}

export async function listFavorites(userId: string) {
  const supabase = createClientBrowser();
  const { data, error } = await supabase
    .from("favorites")
    .select("product_id, created_at, product:products(*, images:product_images(*))")
    .eq("user_id", userId)
    .order("created_at", { ascending: false });
  rpcError(error);
  return data ?? [];
}

// ---------------------------------------------------------------------------
// Pagamentos de encomendas (0049)
// ---------------------------------------------------------------------------

/** Dados bancários: vêm de `platform_settings`, nunca do código. */
export async function dadosPagamento(): Promise<DadosPagamento> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("dados_pagamento_inuka");
  rpcError(error);
  return data as DadosPagamento;
}

export async function estadoFinanceiroEncomenda(orderId: string): Promise<EstadoFinanceiro | null> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase
    .from("orders")
    .select(
      `id, financial_status, payment_policy, payment_mode, payment_exception_source,
       payment_authorization_id, payment_authorized_by, payment_authorized_at,
       assigned_representative_id, payment_validated_amount, payment_validated_by,
       payment_validated_at, payment_rejection_reason, total_confirmacao_pendente,
       total_confirmado_em, total_amount, delivery_fee, delivery_fee_pendente,
       taxa_descricao, payment_method_id, tracking_code, reference`
    )
    .eq("id", orderId)
    .maybeSingle();
  rpcError(error);
  return (data as EstadoFinanceiro | null) ?? null;
}

export async function listarComprovativos(orderId: string): Promise<Comprovativo[]> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase
    .from("order_payment_proofs")
    .select(
      "id, order_id, file_name, file_type, file_size, status, rejection_reason, submitted_at, reviewed_at, validated_amount, metodo_pagamento_id, metodo_pagamento_nome"
    )
    .eq("order_id", orderId)
    .order("submitted_at", { ascending: false });
  rpcError(error);
  return (data ?? []) as Comprovativo[];
}

export async function urlComprovativo(proofId: string): Promise<string> {
  const r = await fetch(`/api/comprovativos/${proofId}`, { cache: "no-store" });
  if (!r.ok) {
    const corpo = (await r.json().catch(() => ({}))) as { error?: string };
    throw new Error(corpo.error ?? "Não foi possível abrir o comprovativo.");
  }
  const corpo = (await r.json()) as { url?: string };
  if (!corpo.url) throw new Error("O comprovativo já não está disponível.");
  return corpo.url;
}

async function sha256(ficheiro: File): Promise<string> {
  if (!globalThis.crypto?.subtle) return "";
  const bytes = await ficheiro.arrayBuffer();
  const resumo = await globalThis.crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(resumo))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/**
 * Envia o comprovativo para a rota, que valida assinatura/MIME/tamanho no
 * servidor antes de o guardar no bucket privado. A base regista a submissão.
 */
export async function submeterComprovativo(
  orderId: string,
  ficheiro: File,
  metodoPagamentoId?: string | null
): Promise<Comprovativo> {
  // Simulação: nenhum ficheiro sobe para o bucket nem é registado na base.
  if (simulacaoAtivaNoBrowser()) {
    return {
      id: crypto.randomUUID(),
      order_id: orderId,
      file_name: ficheiro.name || "comprovativo-simulacao.pdf",
      file_type: ficheiro.type || "application/pdf",
      file_size: ficheiro.size || 0,
      status: "em_validacao",
      rejection_reason: null,
      submitted_at: new Date().toISOString(),
      reviewed_at: null,
      validated_amount: null,
      metodo_pagamento_id: metodoPagamentoId ?? null,
      metodo_pagamento_nome: null,
    };
  }
  const corpo = new FormData();
  corpo.append("order_id", orderId);
  corpo.append("ficheiro", ficheiro);
  corpo.append("sha256", await sha256(ficheiro));
  if (metodoPagamentoId) corpo.append("metodo_pagamento_id", metodoPagamentoId);

  const r = await fetch("/api/comprovativos", { method: "POST", body: corpo });
  if (!r.ok) {
    const dados = (await r.json().catch(() => ({}))) as { error?: string };
    throw new Error(dados.error ?? "Não foi possível enviar o comprovativo.");
  }
  const dados = (await r.json()) as { comprovativo?: Comprovativo };
  if (!dados.comprovativo) throw new Error("O comprovativo não foi registado.");
  return dados.comprovativo;
}

export async function iniciarValidacaoPagamento(orderId: string): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("iniciar_validacao_pagamento", { p_order_id: orderId });
  rpcError(error);
}

export async function confirmarPagamentoEncomenda(
  orderId: string,
  valor: number,
  nota?: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("confirmar_pagamento_encomenda", {
    p_order_id: orderId,
    p_valor: valor,
    p_nota: nota ?? null,
  });
  rpcError(error);
}

export async function rejeitarPagamentoEncomenda(
  orderId: string,
  motivo: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("rejeitar_pagamento_encomenda", {
    p_order_id: orderId,
    p_motivo: motivo,
  });
  rpcError(error);
}

export async function solicitarNovoComprovativo(
  orderId: string,
  motivo: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("solicitar_novo_comprovativo", {
    p_order_id: orderId,
    p_motivo: motivo,
  });
  rpcError(error);
}

export async function associarRepresentanteEncomenda(
  orderId: string,
  representanteId: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("associar_representante_encomenda", {
    p_order_id: orderId,
    p_representante_id: representanteId,
  });
  rpcError(error);
}

export async function confirmarTotalEncomenda(orderId: string): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("confirmar_total_encomenda", { p_order_id: orderId });
  rpcError(error);
}

export interface AutorizacaoPagamento {
  id: string;
  customer_id: string;
  is_active: boolean;
  modalidade_permitida: string;
  provincia_id: string | null;
  valida_ate: string | null;
  observacao: string | null;
  concedida_por: string | null;
  concedida_em: string;
  revogada_por: string | null;
  revogada_em: string | null;
  motivo_revogacao: string | null;
}

export async function autorizarPagamentoCliente(
  clienteId: string,
  validaAte: string | null,
  provinciaId: string | null,
  observacao: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("autorizar_pagamento_combinado", {
    p_customer_id: clienteId,
    p_valida_ate: validaAte,
    p_provincia_id: provinciaId,
    p_observacao: observacao,
  });
  rpcError(error);
}

export async function revogarAutorizacaoPagamento(
  clienteId: string,
  motivo: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("revogar_autorizacao_pagamento", {
    p_customer_id: clienteId,
    p_motivo: motivo,
  });
  rpcError(error);
}

// ---------------------------------------------------------------------------
// Métodos de pagamento dinâmicos (0055)
// ---------------------------------------------------------------------------

export async function listarMetodosPagamento(
  incluirInactivos = false
): Promise<MetodoPagamento[]> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("listar_metodos_pagamento", {
    p_incluir_inactivos: incluirInactivos,
  });
  rpcError(error);
  return (data ?? []) as MetodoPagamento[];
}

export interface GuardarMetodoInput {
  id?: string | null;
  nome: string;
  tipo: "banco" | "express";
  banco?: string | null;
  titular?: string | null;
  iban?: string | null;
  credencial?: string | null;
  imagemUrl?: string | null;
  instrucoes?: string | null;
  ordem?: number;
  isActive?: boolean;
}

export async function guardarMetodoPagamento(
  input: GuardarMetodoInput
): Promise<MetodoPagamento> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("guardar_metodo_pagamento", {
    p_id: input.id ?? null,
    p_nome: input.nome,
    p_tipo: input.tipo,
    p_banco: input.banco ?? null,
    p_titular: input.titular ?? null,
    p_iban: input.iban ?? null,
    p_credencial: input.credencial ?? null,
    p_imagem_url: input.imagemUrl ?? null,
    p_instrucoes: input.instrucoes ?? null,
    p_ordem: input.ordem ?? 0,
    p_is_active: input.isActive ?? true,
  });
  rpcError(error);
  return data as MetodoPagamento;
}

export async function eliminarMetodoPagamento(id: string): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("eliminar_metodo_pagamento", { p_id: id });
  rpcError(error);
}

/** Sobe a imagem/logo do método para o bucket público `payment-methods`. */
export async function uploadImagemMetodo(ficheiro: File): Promise<string> {
  if (simulacaoAtivaNoBrowser()) {
    // Imagem fictícia (placeholder) — nada é enviado para o bucket.
    const svg =
      "<svg xmlns='http://www.w3.org/2000/svg' width='120' height='60'><rect width='120' height='60' fill='%23222'/><text x='60' y='35' font-size='11' text-anchor='middle' fill='%23D4A017'>SIMULAÇÃO</text></svg>";
    return `data:image/svg+xml,${svg}`;
  }
  const supabase = createClientBrowser();
  const extensao = ficheiro.name.includes(".")
    ? ficheiro.name.split(".").pop()!.toLowerCase().replace(/[^a-z0-9]/g, "")
    : "png";
  const caminho = `metodos/${crypto.randomUUID()}.${extensao || "png"}`;
  const { error } = await supabase.storage
    .from("payment-methods")
    .upload(caminho, ficheiro, { upsert: false, contentType: ficheiro.type || undefined });
  if (error) throw new Error(error.message);
  const { data } = supabase.storage.from("payment-methods").getPublicUrl(caminho);
  return data.publicUrl;
}

// ---------------------------------------------------------------------------
// Lojas: validação, levantamento, stock, caixa e saldo (0056)
// ---------------------------------------------------------------------------

export interface LojaLevantamento {
  id: string;
  codigo: string;
  nome: string;
  provincia_id: string;
  provincia: string | null;
  municipio: string | null;
  endereco: string | null;
  telefone: string | null;
  responsavel_nome: string | null;
  responsavel_contacto: string | null;
  is_default: boolean;
}

export interface ResultadoLojasLevantamento {
  provincia_id: string | null;
  provincia: string | null;
  disponivel: boolean;
  lojas: LojaLevantamento[];
  mensagem: string | null;
}

export const MENSAGEM_SEM_LOJA_LEVANTAMENTO =
  "De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.";

export async function lojasParaLevantamento(
  provinciaId: string | null,
  itens: { product_id: string; quantity: number }[]
): Promise<ResultadoLojasLevantamento> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("lojas_para_levantamento", {
    p_provincia_id: provinciaId,
    p_itens: itens,
  });
  rpcError(error);
  return data as ResultadoLojasLevantamento;
}

export interface LojaPublica {
  id: string;
  codigo: string;
  nome: string;
  provincia_id: string;
  provincia: string | null;
  municipio: string | null;
  endereco: string | null;
  telefone: string | null;
  estado_validacao: string;
  is_active: boolean;
}

export async function lojaPublica(lojaId: string): Promise<LojaPublica | null> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("loja_publica", { p_loja_id: lojaId });
  if (error) return null;
  return (data as LojaPublica | null) ?? null;
}

export interface LojaGestao {
  id: string;
  codigo: string;
  nome: string;
  provincia_id: string;
  provincia: string | null;
  manager_id: string | null;
  manager: string | null;
  municipio: string | null;
  endereco: string | null;
  telefone: string | null;
  nota: string | null;
  responsavel_nome: string | null;
  responsavel_contacto: string | null;
  estado_validacao: "pendente" | "em_analise" | "validada" | "rejeitada" | "suspensa";
  motivo_rejeicao: string | null;
  validada_em: string | null;
  is_default: boolean;
  is_active: boolean;
  stock_unidades: number;
  vendas: number;
  vendas_count: number;
}

export type EstadoValidacaoLoja = LojaGestao["estado_validacao"];

export async function lojasGestao(provinciaId?: string | null): Promise<LojaGestao[]> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("lojas_gestao", {
    p_provincia_id: provinciaId ?? null,
  });
  rpcError(error);
  return (data ?? []) as LojaGestao[];
}

export async function decidirValidacaoLoja(
  lojaId: string,
  estado: EstadoValidacaoLoja,
  motivo?: string | null
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("decidir_validacao_loja", {
    p_loja_id: lojaId,
    p_estado: estado,
    p_motivo: motivo ?? null,
  });
  rpcError(error);
}

export interface MovimentoStockLoja {
  id: string;
  tipo: string;
  quantity: number;
  previous_quantity: number;
  new_quantity: number;
  reference: string | null;
  notes: string | null;
  created_at: string;
  produto: string | null;
}

export interface MovimentoCaixa {
  id: string;
  tipo: "abertura" | "entrada" | "saida";
  valor: number;
  descricao: string | null;
  created_at: string;
}

export interface FechoCaixa {
  id: string;
  fechado_em: string;
  saldo_inicial: number;
  entradas: number;
  saidas: number;
  vendas: number;
  saldo_esperado: number;
  saldo_contado: number;
  diferenca: number;
  nota: string | null;
}

export interface ResumoCaixa {
  loja_id: string;
  saldo_inicial: number;
  entradas: number;
  saidas: number;
  vendas: number;
  saldo_esperado: number;
  movimentos: MovimentoCaixa[];
  fechos: FechoCaixa[];
}

export interface LojaDetalhe {
  loja: LojaGestao & { motivo_rejeicao: string | null; validada_em: string | null };
  stock: {
    product_id: string;
    nome: string;
    sku: string | null;
    quantity: number;
    reserved_quantity: number;
    disponivel: number;
    low_stock_threshold: number;
  }[];
  /** 0057: stock nacional partilhado (todas as lojas), por produto. */
  stock_nacional?: {
    product_id: string;
    nome: string;
    sku: string | null;
    quantity: number;
    reserved_quantity: number;
    disponivel: number;
    por_loja: {
      loja_id: string | null;
      codigo: string | null;
      nome: string | null;
      quantity: number;
      reserved_quantity: number;
      disponivel: number;
    }[];
  }[];
  movimentos: MovimentoStockLoja[];
  caixa: ResumoCaixa;
  saldo: {
    receitas: number;
    despesas: number;
    investimento: number;
    pendentes: number;
    por_pagar: number;
    comissoes_pendentes: number;
    saldo: number;
  };
  historico: {
    id: number;
    campo: string;
    valor_anterior: number | null;
    valor_novo: number | null;
    nota: string | null;
    created_at: string;
  }[];
}

export async function lojaDetalhe(lojaId: string): Promise<LojaDetalhe> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("loja_detalhe", { p_loja_id: lojaId });
  rpcError(error);
  return data as LojaDetalhe;
}

export async function registarMovimentoCaixa(
  lojaId: string,
  tipo: "abertura" | "entrada" | "saida",
  valor: number,
  descricao?: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("registar_movimento_caixa", {
    p_loja_id: lojaId,
    p_tipo: tipo,
    p_valor: valor,
    p_descricao: descricao ?? null,
  });
  rpcError(error);
}

export async function resumoCaixaLoja(lojaId: string): Promise<ResumoCaixa> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("resumo_caixa_loja", { p_loja_id: lojaId });
  rpcError(error);
  return data as ResumoCaixa;
}

export async function fecharCaixaLoja(
  lojaId: string,
  valorContado: number,
  nota?: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("fechar_caixa_loja", {
    p_loja_id: lojaId,
    p_valor_contado: valorContado,
    p_nota: nota ?? null,
  });
  rpcError(error);
}
