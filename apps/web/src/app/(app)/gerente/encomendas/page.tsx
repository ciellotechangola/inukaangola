"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import Link from "next/link";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  definirTaxaEncomenda,
  updateOrderStatus,
  type HistoricoEncomenda,
  type OrderStatus,
} from "@/lib/api";
import { formatCurrency } from "@/lib/utils";
import {
  PASSOS,
  indicePasso,
  modalidadeDe,
  normalizarEstado,
  opcoesEstadoEncomenda,
  rotuloEstadoEncomenda,
} from "@/lib/estados-encomenda";
import ValidacaoPagamentos from "@/components/pagamentos/ValidacaoPagamentos";
import AutorizacaoPagamento from "@/components/pagamentos/AutorizacaoPagamento";

interface OrderRow {
  id: string;
  reference: string;
  tracking_code: string | null;
  status: OrderStatus;
  total_amount: number;
  delivery_method: string;
  provincia_id: string | null;
  delivery_provincia_id: string | null;
  delivery_municipio: string | null;
  delivery_bairro: string | null;
  delivery_rua: string | null;
  delivery_ponto_referencia: string | null;
  delivery_fee: number;
  delivery_fee_pendente: boolean;
  financial_status: string | null;
  payment_policy: string | null;
  total_confirmacao_pendente: boolean | null;
  receipt_confirmed_at: string | null;
  completed_at: string | null;
  taxa_observacao: string | null;
  taxa_descricao: string | null;
  taxa_confirmada_por: string | null;
  pickup_store_id: string | null;
  shipping_carrier: string | null;
  shipping_reference: string | null;
  internal_notes: string | null;
  created_at: string;
  customer_id: string;
  /** 0050: cliente final ou revendedor. Linhas antigas são sempre cliente. */
  tipo_conta?: "cliente" | "revendedor";
  /** 0060: kit de revenda, quando a encomenda é de um kit. */
  kit_id?: string | null;
  kit_nome?: string | null;
  contact_phone: string | null;
  seller: { full_name: string } | null;
  customer: { full_name: string; phone: string | null } | null;
}

// Fluxo único (0052). Só estes estados existem; `ready_pickup` é exclusivo
// da retirada na loja e `in_delivery` da entrega ao cliente.
const STATUSES: { value: string; label: string }[] = [
  { value: "pending", label: rotuloEstadoEncomenda("pending") },
  { value: "confirmed", label: rotuloEstadoEncomenda("confirmed") },
  { value: "preparing", label: rotuloEstadoEncomenda("preparing") },
  { value: "ready_pickup", label: rotuloEstadoEncomenda("ready_pickup") },
  { value: "in_delivery", label: rotuloEstadoEncomenda("in_delivery") },
  { value: "delivered", label: rotuloEstadoEncomenda("delivered") },
  { value: "completed", label: rotuloEstadoEncomenda("completed") },
  { value: "cancelled", label: rotuloEstadoEncomenda("cancelled") },
];

const ROTULO = rotuloEstadoEncomenda;

function nomeDe(perfis: Map<string, string>, id: string | null | undefined): string {
  return id ? perfis.get(id) ?? id.slice(0, 8) : "Sistema";
}

export default function ManagerOrdersPage() {
  const [orders, setOrders] = useState<OrderRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [filter, setFilter] = useState<string>("all");
  const [tipoFiltro, setTipoFiltro] = useState<"all" | "cliente" | "revendedor">("all");
  const [aberto, setAberto] = useState<string | null>(null);
  const [perfis, setPerfis] = useState<Map<string, string>>(new Map());
  const [provincias, setProvincias] = useState<Map<string, string>>(new Map());
  const [historico, setHistorico] = useState<HistoricoEncomenda[]>([]);
  const [taxa, setTaxa] = useState("");
  const [obsTaxa, setObsTaxa] = useState("");
  const [descTaxa, setDescTaxa] = useState("");
  const [lojas, setLojas] = useState<Map<string, { nome: string; codigo: string; provincia_id: string | null }>>(new Map());
  const [transportadora, setTransportadora] = useState("");
  const [embarque, setEmbarque] = useState("");
  const [notaInterna, setNotaInterna] = useState("");
  const [aTrabalhar, setATrabalhar] = useState(false);
  const [erroEstado, setErroEstado] = useState<{ id: string; msg: string } | null>(null);
  const abertoRef = useRef<string | null>(null);

  const load = useCallback(async () => {
    const supabase = createClientBrowser();
    const { data, error: err } = await supabase
      .from("orders")
      .select(
        `id, reference, tracking_code, status, total_amount, delivery_method,
         delivery_provincia_id, delivery_municipio, delivery_bairro, delivery_rua,
         delivery_ponto_referencia, delivery_fee, delivery_fee_pendente,
         financial_status, payment_policy, total_confirmacao_pendente,
         receipt_confirmed_at, completed_at,
         taxa_observacao, taxa_descricao, taxa_confirmada_por, pickup_store_id,
         shipping_carrier, shipping_reference,
         internal_notes, created_at, customer_id, tipo_conta, contact_phone,
         kit_id, kit_nome,
         seller:profiles!orders_seller_id_fkey(full_name)`
      )
      .order("created_at", { ascending: false })
      .limit(100);

    if (err) {
      setError(
        /tipo_conta|tracking_code|receipt_confirmed|completed_at|financial_status|payment_policy/i.test(err.message)
          ? "Aplique as migrações 0048–0056 (`supabase/setup/parte-05.sql`) no SQL Editor do Supabase."
          : err.message
      );
      setLoading(false);
      return;
    }

    const linhas = (data ?? []) as unknown as Omit<OrderRow, "customer">[];
    const ids = [...new Set(linhas.map((o) => o.customer_id).filter(Boolean))];
    const [clientesRes, perfisRes, provRes, lojasRes] = await Promise.all([
      ids.length
        ? supabase.from("profiles").select("id, full_name, phone").in("id", ids)
        : Promise.resolve({ data: [] }),
      supabase.from("profiles").select("id, full_name").limit(500),
      supabase.from("provincias").select("id, nome").order("nome", { ascending: true }),
      supabase.from("lojas").select("id, nome, codigo, provincia_id").order("nome"),
    ]);

    const clientes = new Map<string, { full_name: string; phone: string | null }>();
    for (const p of (clientesRes.data ?? []) as { id: string; full_name: string; phone: string | null }[]) {
      clientes.set(p.id, { full_name: p.full_name, phone: p.phone });
    }
    const nomes = new Map<string, string>();
    for (const p of (perfisRes.data ?? []) as { id: string; full_name: string }[]) nomes.set(p.id, p.full_name);
    const provs = new Map<string, string>();
    for (const p of (provRes.data ?? []) as { id: string; nome: string }[]) provs.set(p.id, p.nome);

    const mapaLojas = new Map<string, { nome: string; codigo: string; provincia_id: string | null }>();
    for (const l of (lojasRes.data ?? []) as {
      id: string;
      nome: string;
      codigo: string;
      provincia_id: string | null;
    }[]) {
      mapaLojas.set(l.id, { nome: l.nome, codigo: l.codigo, provincia_id: l.provincia_id });
    }
    setPerfis(nomes);
    setProvincias(provs);
    setLojas(mapaLojas);
    setError("");
    setOrders(linhas.map((o) => ({ ...o, customer: clientes.get(o.customer_id) ?? null })) as OrderRow[]);
    setLoading(false);
  }, []);

  useEffect(() => {
    // Microtask: carregar altera estado e o React não aceita setState
    // síncrono no corpo do efeito.
    void Promise.resolve().then(load);
  }, [load]);

  useEffect(() => {
    abertoRef.current = aberto;
  }, [aberto]);

  // Tempo real: qualquer mudança de estado (outro gestor, loja, cliente a
  // cancelar, confirmação de recebimento) aparece sem recarregar a página.
  useEffect(() => {
    const supabase = createClientBrowser();
    let timer: ReturnType<typeof setTimeout> | null = null;
    const canal = supabase
      .channel("gestao-encomendas-tempo-real")
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "orders" },
        () => {
          if (timer) clearTimeout(timer);
          timer = setTimeout(() => {
            void load();
            const id = abertoRef.current;
            if (id) {
              void supabase
                .from("order_status_history")
                .select("id, status, previous_status, notes, detalhe, publico, created_at, changed_by")
                .eq("order_id", id)
                .order("created_at", { ascending: true })
                .then(({ data }) => setHistorico((data ?? []) as HistoricoEncomenda[]));
            }
          }, 300);
        }
      )
      .subscribe();
    return () => {
      if (timer) clearTimeout(timer);
      void supabase.removeChannel(canal);
    };
  }, [load]);

  useEffect(() => {
    // O cartão de pagamento dentro da conversa leva o tipo da conta aqui
    // (`?tipo=revendedor`), para a gestão abrir a lista já filtrada.
    void Promise.resolve().then(() => {
      const tipo = new URLSearchParams(window.location.search).get("tipo");
      if (tipo === "cliente" || tipo === "revendedor") setTipoFiltro(tipo);
    });
  }, []);

  const carregarHistorico = useCallback(async (orderId: string) => {
    const supabase = createClientBrowser();
    const { data } = await supabase
      .from("order_status_history")
      .select("id, status, previous_status, notes, detalhe, publico, created_at, changed_by")
      .eq("order_id", orderId)
      .order("created_at", { ascending: true });
    setHistorico((data ?? []) as HistoricoEncomenda[]);
  }, []);

  const abrirEncomenda = useCallback(async (order: OrderRow) => {
    setAberto(order.id);
    setTaxa(order.delivery_fee > 0 ? String(Number(order.delivery_fee)) : "");
    setObsTaxa(order.taxa_observacao ?? "");
    setDescTaxa(order.taxa_descricao ?? "");
    setTransportadora(order.shipping_carrier ?? "");
    setEmbarque(order.shipping_reference ?? "");
    setNotaInterna(order.internal_notes ?? "");
    await carregarHistorico(order.id);
  }, [carregarHistorico]);

  async function changeStatus(order: OrderRow, status: OrderStatus) {
    if (aTrabalhar || status === order.status) return;
    setError("");
    setNotice("");
    setErroEstado(null);
    setATrabalhar(true);
    // Actualização optimista: o selo, a barra de passos e o filtro mudam no
    // instante em que o gestor escolhe o estado; a base confirma (ou reverte).
    setOrders((prev) => prev.map((o) => (o.id === order.id ? { ...o, status } : o)));
    try {
      await updateOrderStatus(order.id, status, undefined, {
        carrier: transportadora || null,
        shippingReference: embarque || null,
        internalNotes: notaInterna || null,
      });
      setNotice(
        `Estado de ${order.tracking_code ?? order.reference} actualizado para «${ROTULO(status)}».`
      );
      await load();
      await carregarHistorico(order.id);
    } catch (e) {
      const msg = e instanceof Error ? e.message : "Não foi possível actualizar o estado.";
      setOrders((prev) => prev.map((o) => (o.id === order.id ? { ...o, status: order.status } : o)));
      setErroEstado({ id: order.id, msg });
    } finally {
      setATrabalhar(false);
    }
  }

  async function confirmarTaxa(order: OrderRow) {
    const valor = Number(taxa.replace(",", "."));
    if (!Number.isFinite(valor) || valor < 0) {
      setError("Indique uma taxa válida (zero ou superior).");
      return;
    }
    setError("");
    setNotice("");
    setATrabalhar(true);
    try {
      const r = await definirTaxaEncomenda(
        order.id,
        valor,
        obsTaxa || undefined,
        descTaxa || undefined
      );
      setNotice(
        `Taxa de ${formatCurrency(Number(r.delivery_fee))}${
          r.descricao ? ` (${r.descricao})` : ""
        } confirmada. Total: ${formatCurrency(Number(r.total))}. O cliente foi notificado.`
      );
      await load();
      await carregarHistorico(order.id);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Não foi possível confirmar a taxa.");
    } finally {
      setATrabalhar(false);
    }
  }

  const doTipo =
    tipoFiltro === "all" ? orders : orders.filter((o) => (o.tipo_conta ?? "cliente") === tipoFiltro);
  const visible =
    filter === "all"
      ? doTipo
      : doTipo.filter(
          (o) => normalizarEstado(o.status, modalidadeDe(o.delivery_method)) === filter
        );
  const pendentes = doTipo.filter((o) => o.delivery_fee_pendente).length;
  const clientes = orders.filter((o) => (o.tipo_conta ?? "cliente") === "cliente").length;
  const revendedores = orders.filter((o) => o.tipo_conta === "revendedor").length;

  return (
    <main className="mx-auto max-w-6xl px-4 py-10">
      <Link href="/gerente" className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
        ← Painel de gestão
      </Link>
      <div className="mb-6">
        <h1 className="text-3xl font-light text-[#F5F5F5]">Encomendas</h1>
        <p className="mt-2 text-sm text-[#8A8A8A]">
          {doTipo.length} encomenda{doTipo.length === 1 ? "" : "s"} · {pendentes} com taxa por confirmar
          {" · "}
          {revendedores} de revendedores
        </p>
      </div>

      <ValidacaoPagamentos />

      {error && <div className="mb-4 rounded-lg bg-red-950/50 p-3 text-sm text-red-200">{error}</div>}
      {notice && <div className="mb-4 rounded-lg bg-green-950/50 p-3 text-sm text-green-200">{notice}</div>}

      <div className="mb-3 flex flex-wrap gap-2">
        {(
          [
            ["all", `Todas (${orders.length})`],
            ["cliente", `Clientes (${clientes})`],
            ["revendedor", `Revendedores (${revendedores})`],
          ] as const
        ).map(([valor, rotulo]) => (
          <button
            key={valor}
            onClick={() => setTipoFiltro(valor)}
            className={`rounded-full px-4 py-1.5 text-xs font-medium ${
              tipoFiltro === valor
                ? "border border-[#D4A017] bg-[#D4A017]/10 text-[#D4A017]"
                : "border border-[#404040] text-[#A3A3A3]"
            }`}
          >
            {rotulo}
          </button>
        ))}
      </div>

      <div className="mb-6 flex flex-wrap gap-2">
        <button
          onClick={() => setFilter("all")}
          className={`rounded-full px-4 py-1.5 text-sm ${filter === "all" ? "border border-[#D4A017] bg-[#D4A017]/10 text-[#D4A017]" : "border border-[#404040] text-[#A3A3A3]"}`}
        >
          Todos os estados ({doTipo.length})
        </button>
        {STATUSES.map((s) => (
          <button
            key={s.value}
            onClick={() => setFilter(s.value)}
            className={`rounded-full px-4 py-1.5 text-sm ${filter === s.value ? "border border-[#D4A017] bg-[#D4A017]/10 text-[#D4A017]" : "border border-[#404040] text-[#A3A3A3]"}`}
          >
            {s.label}
          </button>
        ))}
      </div>

      {loading ? (
        <p className="text-[#A3A3A3]">A carregar...</p>
      ) : visible.length === 0 ? (
        <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-10 text-center">
          <p className="text-[#A3A3A3]">Sem encomendas neste filtro.</p>
        </div>
      ) : (
        <div className="space-y-3">
          {visible.map((order) => {
            const modalidade = modalidadeDe(order.delivery_method);
            const passos = PASSOS[modalidade];
            const actual = indicePasso(order.status, modalidade);
            const estadoActual = normalizarEstado(order.status, modalidade);
            const estados = opcoesEstadoEncomenda({
              status: order.status,
              delivery_method: order.delivery_method,
              financial_status: order.financial_status,
              payment_policy: order.payment_policy,
              delivery_fee_pendente: order.delivery_fee_pendente,
              total_confirmacao_pendente: order.total_confirmacao_pendente,
            });
            const fechada = estadoActual === "completed" || estadoActual === "cancelled";
            return (
              <div key={order.id} className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
                <div className="flex flex-wrap items-start justify-between gap-4">
                  <button
                    onClick={() => (aberto === order.id ? setAberto(null) : void abrirEncomenda(order))}
                    className="min-w-0 text-left"
                  >
                    <p className="font-medium tracking-wider text-[#D4A017]">
                      {order.tracking_code ?? order.reference}
                    </p>
                    <p className="mt-1 flex flex-wrap items-center gap-2 text-xs text-[#8A8A8A]">
                      <span>
                        {order.customer?.full_name ??
                          (order.tipo_conta === "revendedor" ? "Revendedor" : "Cliente")}
                        {order.customer?.phone ? ` · ${order.customer.phone}` : ""} ·{" "}
                        {new Date(order.created_at).toLocaleString("pt-PT")}
                      </span>
                      <span
                        className={`rounded-full px-2 py-0.5 text-[9.5px] font-semibold uppercase tracking-wide ${
                          order.tipo_conta === "revendedor"
                            ? "border border-[#D4A017]/40 bg-[#D4A017]/10 text-[#D4A017]"
                            : "bg-[#262626] text-[#A3A3A3]"
                        }`}
                      >
                        {order.tipo_conta === "revendedor" ? "Revendedor" : "Cliente"}
                      </span>
                      {order.kit_nome && (
                        <span className="rounded-full border border-[#D4A017]/60 bg-[#D4A017]/15 px-2 py-0.5 text-[9.5px] font-semibold uppercase tracking-wide text-[#FFD76A]">
                          Kit · {order.kit_nome}
                        </span>
                      )}
                    </p>
                    <p className="mt-0.5 text-xs text-[#6F6F6F]">
                      {modalidade === "delivery"
                        ? `Entrega ao cliente · ${provincias.get(order.delivery_provincia_id ?? "") ?? "—"}`
                        : order.pickup_store_id
                          ? `Retirada na loja · ${
                              lojas.get(order.pickup_store_id)?.nome ?? "loja validada"
                            } (${
                              provincias.get(
                                lojas.get(order.pickup_store_id)?.provincia_id ??
                                  order.provincia_id ??
                                  ""
                              ) ?? "—"
                            })`
                          : "Retirada na loja"}
                      {order.seller?.full_name ? ` · ${order.seller.full_name}` : " · sem colaborador"}
                    </p>
                  </button>

                  <div className="flex flex-wrap items-center gap-3">
                    <div className="text-right">
                      <p className="text-sm text-[#F5F5F5]">{formatCurrency(Number(order.total_amount))}</p>
                      <p className={`text-[11px] ${order.delivery_fee_pendente ? "text-[#D4A017]" : "text-[#6F6F6F]"}`}>
                        {order.delivery_method === "pickup"
                          ? "sem taxa"
                          : order.delivery_fee_pendente
                            ? "taxa por definir"
                            : `entrega ${formatCurrency(Number(order.delivery_fee))}`}
                      </p>
                    </div>
                    <span className="rounded-full bg-[#262626] px-3 py-1 text-xs text-[#C9C9C9]">
                      {ROTULO(order.status)}
                    </span>
                  </div>
                </div>

                {order.status !== "cancelled" && (
                  <div className="mt-4 flex flex-wrap gap-1.5">
                    {passos.map((p, i) => (
                      <span
                        key={p.estado}
                        className={`rounded-full px-2.5 py-1 text-[10px] ${
                          i <= actual ? "bg-[#D4A017]/15 text-[#D4A017]" : "bg-[#202020] text-[#575757]"
                        }`}
                      >
                        {p.rotulo}
                      </span>
                    ))}
                  </div>
                )}

                {aberto === order.id && (
                  <div className="mt-5 space-y-5 border-t border-[#262626] pt-5">
                    {order.delivery_method === "delivery" && (
                      <section className="rounded-lg border border-[#3A3118] bg-[#201A0C]/50 p-4">
                        <h3 className="mb-3 text-xs uppercase tracking-wider text-[#B9A15A]">
                          Taxa de transporte
                        </h3>
                        <p className="mb-3 text-[11px] leading-relaxed text-[#8A8A8A]">
                          {order.delivery_fee_pendente
                            ? "Por definir — não entra no total da encomenda. Indique o valor e a descrição do que é cobrado; o cliente é informado e confirma o novo total antes de pagar."
                            : `Confirmada por ${nomeDe(perfis, order.taxa_confirmada_por)}. ${
                                order.taxa_descricao ? `Cobrança: ${order.taxa_descricao}. ` : ""
                              }${order.taxa_observacao ?? ""}`}
                        </p>
                        <div className="flex flex-wrap items-end gap-3">
                          <label className="text-[11px] text-[#8A8A8A]">
                            Taxa (Kz)
                            <input
                              type="number"
                              min="0"
                              step="1"
                              value={taxa}
                              onChange={(e) => setTaxa(e.target.value)}
                              className="ml-2 w-28 rounded-lg border border-[#404040] bg-[#111111] px-3 py-1.5 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                            />
                          </label>
                          <label className="min-w-56 flex-1 text-[11px] text-[#8A8A8A]">
                            Descrição do que é cobrado
                            <input
                              list="descricoes-taxa"
                              value={descTaxa}
                              onChange={(e) => setDescTaxa(e.target.value)}
                              placeholder="Ex.: Entrega ao domicílio"
                              className="mt-1 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-1.5 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                            />
                            <datalist id="descricoes-taxa">
                              <option value="Entrega ao domicílio" />
                              <option value="Transporte interprovincial" />
                              <option value="Serviço de transportadora" />
                              <option value="Taxa de deslocação" />
                              <option value="Outros encargos autorizados" />
                            </datalist>
                          </label>
                          <label className="min-w-48 flex-1 text-[11px] text-[#8A8A8A]">
                            Observação para o cliente
                            <input
                              value={obsTaxa}
                              onChange={(e) => setObsTaxa(e.target.value)}
                              placeholder="Ex.: portes confirmados com a transportadora"
                              className="mt-1 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-1.5 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                            />
                          </label>
                          <button
                            onClick={() => void confirmarTaxa(order)}
                            disabled={aTrabalhar}
                            className="rounded-lg bg-[#D4A017] px-4 py-2 text-xs font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                          >
                            Confirmar taxa
                          </button>
                        </div>
                      </section>
                    )}

                    <div className="grid gap-3 sm:grid-cols-3">
                      <label className="text-[11px] text-[#8A8A8A]">
                        Transportadora / responsável
                        <input
                          value={transportadora}
                          onChange={(e) => setTransportadora(e.target.value)}
                          className="mt-1 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                        />
                      </label>
                      <label className="text-[11px] text-[#8A8A8A]">
                        Referência de embarque
                        <input
                          value={embarque}
                          onChange={(e) => setEmbarque(e.target.value)}
                          className="mt-1 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                        />
                      </label>
                      <label className="text-[11px] text-[#8A8A8A]">
                        Observação interna (só equipa)
                        <input
                          value={notaInterna}
                          onChange={(e) => setNotaInterna(e.target.value)}
                          className="mt-1 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                        />
                      </label>
                    </div>

                    <div>
                      <p className="mb-2 text-[11px] uppercase tracking-wider text-[#6F6F6F]">
                        Estado do pedido
                      </p>
                      <p className="mb-3 text-xs text-[#A3A3A3]">
                        Estado actual:{" "}
                        <span className="text-[#D4A017]">{ROTULO(estadoActual)}</span>
                        {order.receipt_confirmed_at && (
                          <span className="text-[#6F6F6F]">
                            {" "}· recebimento confirmado pelo cliente em{" "}
                            {new Date(order.receipt_confirmed_at).toLocaleString("pt-PT")}
                          </span>
                        )}
                      </p>
                      {estados.bloqueio && (
                        <p className="mb-3 rounded-lg border border-[#3A3118] bg-[#201A0C]/50 px-3 py-2 text-[11px] text-[#B9A15A]">
                          {estados.bloqueio}
                        </p>
                      )}
                      {fechada ? (
                        <p className="text-[11px] text-[#6F6F6F]">
                          {estadoActual === "cancelled"
                            ? "Encomenda cancelada — não há mais alterações de estado."
                            : "Encomenda concluída — não há mais alterações de estado."}
                        </p>
                      ) : (
                        <div className="flex flex-wrap items-end gap-3">
                          <label className="text-[11px] text-[#8A8A8A]">
                            Mudar estado (aplica de imediato)
                            <select
                              value={estadoActual}
                              onChange={(e) => {
                                const valor = e.target.value;
                                if (valor && valor !== estadoActual) {
                                  void changeStatus(order, valor as OrderStatus);
                                }
                              }}
                              disabled={aTrabalhar}
                              className="mt-1 block min-w-60 rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none disabled:opacity-50"
                            >
                              {estados.opcoes.map((op) => (
                                <option
                                  key={op.valor}
                                  value={op.valor}
                                  disabled={!op.permitido && !op.actual}
                                >
                                  {op.rotulo}
                                  {op.actual ? " (actual)" : !op.permitido ? " — não permitido" : ""}
                                </option>
                              ))}
                            </select>
                          </label>
                          {aTrabalhar && (
                            <span className="pb-2 text-[11px] text-[#B9A15A]">A actualizar…</span>
                          )}
                        </div>
                      )}
                      {erroEstado?.id === order.id && (
                        <p className="mt-2 rounded-lg border border-[#5A2626] bg-[#2A1010]/60 px-3 py-2 text-[11px] text-[#F87171]">
                          {erroEstado.msg}
                        </p>
                      )}
                      <p className="mt-2 text-[11px] text-[#525252]">
                        Fluxo da {modalidade === "delivery" ? "entrega ao cliente" : "retirada na loja"}:{" "}
                        {estados.opcoes.map((o) => o.rotulo).join(" → ")}. Pode avançar para
                        qualquer estado à frente (saltando passos); voltar atrás não é permitido.
                        O cliente e o revendedor vêem a alteração em tempo real.
                      </p>
                    </div>

                    <div>
                      <p className="mb-2 text-[11px] uppercase tracking-wider text-[#6F6F6F]">
                        Histórico ({historico.length})
                      </p>
                      <ol className="space-y-2 border-l border-[#262626] pl-4">
                        {historico.map((h) => {
                          const detalhe = (h.detalhe ?? {}) as Record<string, string>;
                          const autor = h.changed_by ? nomeDe(perfis, String(h.changed_by)) : "Sistema";
                          return (
                            <li key={h.id} className="text-xs text-[#A3A3A3]">
                              <span className="text-[#F5F5F5]">{ROTULO(h.status)}</span>
                              {" · "}
                              {new Date(h.created_at).toLocaleString("pt-PT")}
                              {" · "}
                              <span className="text-[#6F6F6F]">{autor}</span>
                              {h.notes && <p className="text-[#6F6F6F]">{h.notes}</p>}
                              {String(detalhe.salto) === "true" ? (
                                <p className="text-[#6F6F6F]">Avanço directo — saltou passos intermédios.</p>
                              ) : null}
                              {Boolean(detalhe.normalizacao) && (
                                <p className="text-[#6F6F6F]">
                                  Estado antigo «{String(detalhe.estado_anterior ?? "")}» normalizado para o fluxo único.
                                </p>
                              )}
                              {Boolean(detalhe.recebimento || detalhe.tipo === "recebimento") && (
                                <p className="text-[#6F6F6F]">Confirmado pelo destinatário.</p>
                              )}
                              {Boolean(detalhe.transportadora || detalhe.referencia_embarque) && (
                                <p className="text-[#6F6F6F]">
                                  {[detalhe.transportadora, detalhe.referencia_embarque]
                                    .filter(Boolean)
                                    .join(" · ")}
                                </p>
                              )}
                            </li>
                          );
                        })}
                      </ol>
                    </div>

                    {order.delivery_method === "delivery" && (
                      <p className="text-[11px] text-[#6F6F6F]">
                        Destino: {provincias.get(order.delivery_provincia_id ?? "") ?? "—"} ·{" "}
                        {[
                          order.delivery_municipio,
                          order.delivery_bairro,
                          order.delivery_rua,
                          order.delivery_ponto_referencia,
                        ]
                          .filter(Boolean)
                          .join(" · ")}
                      </p>
                    )}

                    {order.kit_nome && (
                      <div className="rounded-lg border border-[#D4A017]/30 bg-[#171308] p-3 text-[11px] leading-relaxed text-[#C9B37A]">
                        <span className="font-semibold uppercase tracking-wider text-[#D4A017]">
                          Kit de revenda:
                        </span>{" "}
                        {order.kit_nome}. As referências escolhidas e as quantidades estão nas
                        linhas da encomenda — detalhe completo em{" "}
                        <Link href="/gerente/kits" className="text-[#FFD76A] underline">
                          Gestão de kits
                        </Link>
                        .
                      </div>
                    )}

                    {order.tipo_conta === "revendedor" && order.customer && (
                      <div className="rounded-lg border border-[#3A3118] bg-[#201A0C]/40 p-4">
                        <p className="mb-2 text-[11px] uppercase tracking-wider text-[#B9A15A]">
                          Autorização comercial da conta de revendedor
                        </p>
                        <AutorizacaoPagamento
                          clienteId={order.customer_id}
                          clienteNome={order.customer.full_name}
                          provincias={Array.from(provincias, ([id, nome]) => ({ id, nome }))}
                          rotulo="revendedor"
                        />
                      </div>
                    )}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </main>
  );
}
