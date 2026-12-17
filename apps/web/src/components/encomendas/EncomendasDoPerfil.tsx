import Link from "next/link";
import { ArrowRight, Bell, MapPin, MessageSquare, Store, Truck } from "lucide-react";
import { createClientServer } from "@/lib/supabase-server";
import { formatCurrency } from "@/lib/utils";
import { etiquetaTaxa } from "@/lib/entrega";
import { conversasDosPedidos, type ConversaDePedido } from "@/lib/conversas-pedidos-server";
import MarcarPedidosVistos from "@/components/MarcarPedidosVistos";
import CopiarReferencia from "@/components/CopiarReferencia";
import CartaoPagamentoEncomenda from "@/components/pagamentos/CartaoPagamentoEncomenda";
import ConfirmarEntrega from "@/app/(app)/cliente/encomendas/ConfirmarEntrega";
import SeguirEncomendas from "@/app/(app)/cliente/encomendas/SeguirEncomendas";
import type { EstadoFinanceiro } from "@/lib/api";
import type { Profile } from "@/types";

/**
 * Área «As minhas encomendas» partilhada por cliente final e revendedor
 * (0048/0049/0050). A origem dos dados é a MESMA tabela `orders`: o perfil só
 * escolhe o título, o link de regresso e se filtra `tipo_conta`.
 *
 * Assim o cliente e o revendedor veem exactamente o mesmo percurso, o mesmo
 * cartão financeiro, o mesmo histórico público e as mesmas notificações —
 * não existe uma versão simplificada para revenda.
 */

export const STATUS_LABEL: Record<string, string> = {
  pending: "Encomenda registada",
  confirmed: "Encomenda confirmada",
  preparing: "Em preparação",
  picked_up: "Retirado da loja",
  shipped: "Embarcado",
  in_transit: "A caminho",
  arrived: "Chegada ao destino",
  ready_pickup: "Disponível para levantamento",
  delivered: "Entregue ao cliente",
  in_delivery: "A caminho",
  completed: "Entregue ao cliente",
  cancelled: "Cancelada",
};

const STATUS_STYLE: Record<string, string> = {
  pending: "bg-yellow-950/60 text-yellow-200",
  confirmed: "bg-blue-950/60 text-blue-200",
  preparing: "bg-indigo-950/60 text-indigo-200",
  picked_up: "bg-cyan-950/60 text-cyan-200",
  shipped: "bg-sky-950/60 text-sky-200",
  in_transit: "bg-purple-950/60 text-purple-200",
  arrived: "bg-emerald-950/60 text-emerald-200",
  ready_pickup: "bg-cyan-950/60 text-cyan-200",
  delivered: "bg-green-950/60 text-green-200",
  in_delivery: "bg-purple-950/60 text-purple-200",
  completed: "bg-green-950/60 text-green-200",
  cancelled: "bg-red-950/60 text-red-200",
};

/** Fluxos distintos: o levantamento não tem etapas de transporte. */
const PASSOS_ENTREGA = [
  ["confirmed", "Encomenda confirmada"],
  ["preparing", "Em preparação"],
  ["picked_up", "Retirado da loja"],
  ["shipped", "Embarcado"],
  ["in_transit", "A caminho"],
  ["arrived", "Chegada ao destino"],
  ["delivered", "Entregue"],
] as const;
const PASSOS_LEVANTAMENTO = [
  ["confirmed", "Confirmada"],
  ["preparing", "Em preparação"],
  ["ready_pickup", "Pronto para levantamento"],
  ["delivered", "Levantada"],
] as const;

/** Valores antigos continuam a significar a mesma coisa no percurso. */
function indicePasso(status: string, passos: readonly (readonly [string, string])[]): number {
  const equivalente =
    status === "in_delivery" ? "in_transit" : status === "completed" ? "delivered" : status;
  return passos.findIndex(([s]) => s === equivalente);
}

interface Passo {
  id: string;
  status: string;
  created_at: string;
  notes: string | null;
  detalhe?: Record<string, unknown> | null;
}

interface Props {
  profile: Profile;
  /** `revendedor` filtra as encomendas de revenda; omitido mostra as do cliente. */
  tipoConta?: "cliente" | "revendedor";
  voltarHref: string;
  voltarLabel: string;
  titulo: string;
  descricao: string;
  /** Prefixo do link da conversa; o id da encomenda é acrescentado aqui. */
  conversasHref: string;
  catalogoHref: string;
  catalogoLabel: string;
  vazio: string;
}

export default async function EncomendasDoPerfil({
  profile,
  tipoConta,
  voltarHref,
  voltarLabel,
  titulo,
  descricao,
  conversasHref,
  catalogoHref,
  catalogoLabel,
  vazio,
}: Props) {
  const supabase = await createClientServer();
  let query = supabase
    .from("orders")
    .select("*, items:order_items(*, product:products(name, sku))")
    .eq("customer_id", profile.id)
    .order("created_at", { ascending: false });
  if (tipoConta) query = query.eq("tipo_conta", tipoConta);
  const { data: orders, error } = await query;

  const ids = (orders ?? []).map((o: { id: string }) => o.id);

  const [historico, provincias, notificacoes] = await Promise.all([
    ids.length
      ? supabase
          .from("order_status_history")
          .select("id, order_id, status, notes, detalhe, publico, created_at")
          .in("order_id", ids)
          .eq("publico", true)
          .order("created_at", { ascending: true })
      : Promise.resolve({ data: [] as (Passo & { order_id: string })[] }),
    supabase.from("provincias").select("id, nome").order("nome", { ascending: true }),
    supabase
      .from("notifications")
      .select("id, title, body, created_at, is_read")
      .eq("user_id", profile.id)
      .in("type", ["encomenda", "pagamento"])
      .order("created_at", { ascending: false })
      .limit(10),
  ]);

  const porEncomenda = new Map<string, Passo[]>();
  for (const linha of (historico.data ?? []) as (Passo & { order_id: string })[]) {
    const lista = porEncomenda.get(linha.order_id) ?? [];
    lista.push(linha);
    porEncomenda.set(linha.order_id, lista);
  }
  const nomeProvincia = new Map<string, string>(
    ((provincias.data ?? []) as { id: string; nome: string }[]).map((p) => [p.id, p.nome])
  );

  const conversas: Map<string, ConversaDePedido> = await conversasDosPedidos(
    supabase,
    profile.id,
    "encomenda"
  ).catch(() => new Map<string, ConversaDePedido>());

  return (
    <>
      <main className="mx-auto max-w-4xl px-4 py-10">
        <Link href={voltarHref} className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
          ← {voltarLabel}
        </Link>
        <h1 className="mb-2 text-3xl font-light text-[#F5F5F5]">{titulo}</h1>
        <p className="mb-8 text-sm text-[#7A7A7A]">{descricao}</p>

        <SeguirEncomendas clienteId={profile.id} />

        {error && (
          <div className="mb-6 rounded-xl border border-[#7A5A20] bg-[#201A0C] p-4 text-sm text-[#FFD76A]">
            {/tipo_conta/.test(error.message)
              ? "Esta base ainda não tem a migração 0050. Aplique-a no SQL Editor do Supabase para ver as encomendas de revenda."
              : error.message}
          </div>
        )}

        {(notificacoes.data ?? []).length > 0 && (
          <section className="mb-8 rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
            <h2 className="mb-3 flex items-center gap-2 text-xs uppercase tracking-wider text-[#B9A15A]">
              <Bell className="h-3.5 w-3.5 text-[#D4A017]" /> Notificações das encomendas
            </h2>
            <ul className="space-y-2">
              {(notificacoes.data ?? []).map((n) => (
                <li key={n.id} className="flex flex-wrap items-baseline justify-between gap-2 text-xs">
                  <span className={n.is_read ? "text-[#8A8A8A]" : "text-[#F5F5F5]"}>
                    <strong className="font-medium">{n.title}</strong> — {n.body}
                  </span>
                  <span className="text-[#525252]">
                    {new Date(n.created_at).toLocaleString("pt-PT")}
                  </span>
                </li>
              ))}
            </ul>
          </section>
        )}

        {!error && (!orders || orders.length === 0) ? (
          <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-10 text-center">
            <p className="text-[#A3A3A3]">{vazio}</p>
            <Link
              href={catalogoHref}
              className="mt-6 inline-flex rounded-lg bg-[#D4A017] px-6 py-2.5 font-medium text-[#111111]"
            >
              {catalogoLabel}
            </Link>
          </div>
        ) : (
          <div className="space-y-5">
            {(orders ?? []).map((order) => {
              const hist = porEncomenda.get(order.id) ?? [];
              const passos =
                order.delivery_method === "delivery" ? PASSOS_ENTREGA : PASSOS_LEVANTAMENTO;
              const actual = indicePasso(order.status, passos);
              const emCurso = !["delivered", "completed", "cancelled"].includes(order.status);
              const conversa = conversas.get(order.id);
              const pendente = order.delivery_fee_pendente === true;
              const estadoFinanceiro = {
                id: order.id,
                financial_status: order.financial_status ?? "AGUARDA_PAGAMENTO",
                payment_policy: order.payment_policy ?? "pagamento_antecipado",
                payment_mode: order.payment_mode ?? "TRANSFERENCIA_BANCARIA_EXPRESS",
                payment_exception_source: order.payment_exception_source ?? null,
                payment_authorization_id: order.payment_authorization_id ?? null,
                payment_authorized_by: order.payment_authorized_by ?? null,
                payment_authorized_at: order.payment_authorized_at ?? null,
                assigned_representative_id: order.assigned_representative_id ?? null,
                payment_validated_amount: order.payment_validated_amount ?? null,
                payment_validated_by: order.payment_validated_by ?? null,
                payment_validated_at: order.payment_validated_at ?? null,
                payment_rejection_reason: order.payment_rejection_reason ?? null,
                total_confirmacao_pendente: order.total_confirmacao_pendente === true,
                total_confirmado_em: order.total_confirmado_em ?? null,
                total_amount: Number(order.total_amount ?? 0),
                delivery_fee: Number(order.delivery_fee ?? 0),
                delivery_fee_pendente: pendente,
                tracking_code: order.tracking_code ?? null,
                reference: order.reference,
                status: order.status,
              } as EstadoFinanceiro;
              const destino = [
                order.delivery_municipio,
                order.delivery_bairro,
                order.delivery_rua,
                order.delivery_ponto_referencia,
              ]
                .filter(Boolean)
                .join(" · ");
              const taxaTexto = pendente
                ? "Por definir (não incluída no total)"
                : order.delivery_method === "pickup"
                  ? "Gratuito"
                  : etiquetaTaxa(Number(order.delivery_fee ?? 0));

              return (
                <article key={order.id} className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
                  <div className="mb-4 flex flex-wrap items-start justify-between gap-3">
                    <div>
                      <p className="text-[10px] uppercase tracking-widest text-[#8A8A8A]">
                        Código de rastreio
                      </p>
                      <div className="mt-1 flex flex-wrap items-center gap-2">
                        <p className="text-xl font-medium tracking-wider text-[#D4A017]">
                          {order.tracking_code ?? order.reference}
                        </p>
                        {order.tracking_code && <CopiarReferencia valor={order.tracking_code} />}
                        {order.tipo_conta === "revendedor" && (
                          <span className="rounded-full border border-[#D4A017]/40 bg-[#D4A017]/10 px-2 py-0.5 text-[10px] font-semibold text-[#D4A017]">
                            REVENDEDOR
                          </span>
                        )}
                      </div>
                      <p className="mt-1 text-[11px] text-[#525252]">
                        Ref. interna {order.reference} ·{" "}
                        {new Date(order.created_at).toLocaleString("pt-PT")}
                      </p>
                    </div>
                    <span
                      className={`rounded-full px-3 py-1 text-xs ${
                        STATUS_STYLE[order.status] ?? "bg-[#262626] text-[#A3A3A3]"
                      }`}
                    >
                      {STATUS_LABEL[order.status] ?? order.status}
                    </span>
                  </div>

                  {order.status !== "cancelled" && (
                    <ol className="mb-5 flex flex-wrap gap-x-2 gap-y-3 border-y border-[#262626] py-4">
                      {passos.map(([estado, rotulo], i) => {
                        const concluido = i <= actual;
                        const cor =
                          i === actual
                            ? "border-[#D4A017] text-[#D4A017]"
                            : concluido
                              ? "border-[#D4A017]/40 text-[#C9C9C9]"
                              : "border-[#333] text-[#5C5C5C]";
                        return (
                          <li key={estado} className="flex items-center gap-2">
                            <span
                              className={`inline-flex h-5 w-5 items-center justify-center rounded-full border text-[10px] ${cor}`}
                            >
                              {concluido ? "✓" : i + 1}
                            </span>
                            <span className={`text-[11px] ${cor}`}>{rotulo}</span>
                            {i < passos.length - 1 && (
                              <span className="ml-1 hidden h-px w-5 bg-[#333] sm:block" />
                            )}
                          </li>
                        );
                      })}
                    </ol>
                  )}

                  <div className="mb-4 grid gap-2 text-xs text-[#A3A3A3] sm:grid-cols-2">
                    <p className="flex items-start gap-2">
                      {order.delivery_method === "delivery" ? (
                        <Truck className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
                      ) : (
                        <Store className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
                      )}
                      <span>
                        {order.delivery_method === "delivery"
                          ? "Entrega ao domicílio"
                          : "Levantamento na delegação de Luanda"}
                        <br />
                        {order.delivery_method === "delivery" ? (
                          <span className="text-[#6F6F6F]">
                            {nomeProvincia.get(order.delivery_provincia_id) ??
                              (order.provincia_id ? nomeProvincia.get(order.provincia_id) : "—")}
                            {destino ? ` · ${destino}` : ""}
                          </span>
                        ) : (
                          <span className="text-[#6F6F6F]">Sem taxa de transporte</span>
                        )}
                      </span>
                    </p>
                    <p className="flex items-start gap-2">
                      <MapPin className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
                      <span>
                        Taxa de entrega
                        <br />
                        <span className={pendente ? "text-[#D4A017]" : "text-[#6F6F6F]"}>
                          {taxaTexto}
                        </span>
                        {!pendente && order.shipping_carrier && (
                          <span className="block text-[#6F6F6F]">{order.shipping_carrier}</span>
                        )}
                      </span>
                    </p>
                  </div>

                  <ul className="mb-4 space-y-1 text-sm text-[#A3A3A3]">
                    {order.items?.map(
                      (item: {
                        id: string;
                        quantity: number;
                        unit_price: number;
                        product?: { name: string };
                      }) => (
                        <li key={item.id} className="flex justify-between">
                          <span>
                            {item.quantity} × {item.product?.name ?? "Produto"}
                          </span>
                          <span>{formatCurrency(Number(item.unit_price) * item.quantity)}</span>
                        </li>
                      )
                    )}
                  </ul>

                  {hist.length > 0 && (
                    <details open={emCurso} className="mb-4">
                      <summary className="cursor-pointer text-xs uppercase tracking-wider text-[#6F6F6F] hover:text-[#D4A017]">
                        Histórico cronológico ({hist.length})
                      </summary>
                      <ol className="mt-3 space-y-2 border-l border-[#262626] pl-4">
                        {hist.map((passo) => {
                          const detalhe = (passo.detalhe ?? {}) as Record<string, unknown>;
                          return (
                            <li key={passo.id} className="relative text-xs">
                              <span
                                className={`absolute -left-[21px] top-1.5 h-1.5 w-1.5 rounded-full ${
                                  passo.status === order.status ? "bg-[#D4A017]" : "bg-[#404040]"
                                }`}
                              />
                              <span className="text-[#F5F5F5]">
                                {STATUS_LABEL[passo.status] ?? passo.status}
                              </span>
                              <span className="text-[#525252]">
                                {" · "}
                                {new Date(passo.created_at).toLocaleString("pt-PT")}
                              </span>
                              {passo.notes && <p className="text-[#6F6F6F]">{passo.notes}</p>}
                              {Boolean(detalhe.transportadora || detalhe.referencia_embarque) && (
                                <p className="text-[#6F6F6F]">
                                  {[
                                    detalhe.transportadora
                                      ? `Transportadora: ${detalhe.transportadora}`
                                      : "",
                                    detalhe.referencia_embarque
                                      ? `Embarque: ${detalhe.referencia_embarque}`
                                      : "",
                                  ]
                                    .filter(Boolean)
                                    .join(" · ")}
                                </p>
                              )}
                            </li>
                          );
                        })}
                      </ol>
                    </details>
                  )}

                  <div className="flex items-center justify-between border-t border-[#262626] pt-3">
                    <span className="text-sm text-[#A3A3A3]">
                      Total {pendente ? "dos produtos" : ""}
                    </span>
                    <span className="font-medium text-[#D4A017]">
                      {formatCurrency(Number(order.total_amount))}
                    </span>
                  </div>

                  <div className="mt-4">
                    <CartaoPagamentoEncomenda
                      estado={estadoFinanceiro}
                      clienteNome={profile.full_name}
                    />
                  </div>

                  {["arrived", "ready_pickup", "in_delivery"].includes(order.status) && (
                    <ConfirmarEntrega orderId={order.id} modalidade={order.delivery_method} />
                  )}

                  <div className="mt-3 flex flex-wrap items-center justify-between gap-3 border-t border-[#262626] pt-3">
                    <Link
                      href={`${conversasHref}?encomenda=${order.id}`}
                      className="inline-flex items-center gap-1.5 text-[12.5px] font-medium text-[#D4A017] transition hover:underline"
                    >
                      <MessageSquare className="h-3.5 w-3.5" />
                      Abrir conversa
                      <ArrowRight className="h-3.5 w-3.5" />
                    </Link>
                    {conversa && conversa.naoLidas > 0 && (
                      <span className="rounded-full bg-[#D4A017] px-2 py-0.5 text-[10px] font-semibold text-[#111111]">
                        {conversa.naoLidas} nova{conversa.naoLidas === 1 ? "" : "s"}
                      </span>
                    )}
                  </div>
                </article>
              );
            })}
          </div>
        )}
      </main>
      <MarcarPedidosVistos />
    </>
  );
}
