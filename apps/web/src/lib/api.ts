import { createClientBrowser } from "./supabase-browser";

export type OrderStatus =
  | "pending"
  | "confirmed"
  | "preparing"
  | "ready_pickup"
  | "in_delivery"
  | "completed"
  | "cancelled";

export type PaymentStatus = "pending" | "partial" | "paid" | "refunded";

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
  total: number;
  /** Taxa de entrega já incluída em `total`. Ausente antes da migração 0010. */
  delivery_fee?: number;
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
  } = {}
): Promise<PlaceOrderResult> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("place_order", {
    p_items: items,
    p_delivery_method: options.deliveryMethod ?? "pickup",
    p_delivery_address: options.deliveryAddress ?? null,
    p_contact_phone: options.contactPhone ?? null,
    p_notes: options.notes ?? null,
    p_client_ref: options.clientRef ?? crypto.randomUUID(),
  });
  rpcError(error);
  return data as PlaceOrderResult;
}

export async function updateOrderStatus(
  orderId: string,
  status: OrderStatus,
  notes?: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("update_order_status", {
    p_order_id: orderId,
    p_status: status,
    p_notes: notes ?? null,
  });
  rpcError(error);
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
