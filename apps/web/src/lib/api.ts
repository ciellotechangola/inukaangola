import { createClientBrowser } from "./supabase-browser";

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
  AGUARDA_PAGAMENTO: "Aguarda pagamento",
  COMPROVATIVO_ENVIADO: "Comprovativo enviado",
  EM_VALIDACAO: "Em validação",
  PAGO_CONFIRMADO: "Pago confirmado",
  PAGAMENTO_REJEITADO: "Pagamento rejeitado",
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

export interface DadosPagamento {
  express: string;
  iban: string;
  titular: string;
  instrucoes: string;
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
  } = {}
): Promise<PlaceOrderResult> {
  const supabase = createClientBrowser();
  // `p_tipo_conta` só viaja no checkout de revenda. O PostgREST **não ignora**
  // argumentos desconhecidos: numa base que ainda não tenha a 0050 responde
  // PGRST202 (função não encontrada) e o checkout de cliente parava. Sem este
  // campo, o cliente usa a assinatura de 11 argumentos da 0048 e funciona nas
  // duas situações.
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
  });
  rpcError(error);
  return data as PlaceOrderResult;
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
  observacao?: string
): Promise<{ delivery_fee: number; total: number }> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("definir_taxa_encomenda", {
    p_order_id: orderId,
    p_taxa: taxa,
    p_observacao: observacao ?? null,
  });
  rpcError(error);
  return data as { delivery_fee: number; total: number };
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
       tracking_code, reference`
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
      "id, order_id, file_name, file_type, file_size, status, rejection_reason, submitted_at, reviewed_at, validated_amount"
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
  ficheiro: File
): Promise<Comprovativo> {
  const corpo = new FormData();
  corpo.append("order_id", orderId);
  corpo.append("ficheiro", ficheiro);
  corpo.append("sha256", await sha256(ficheiro));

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
