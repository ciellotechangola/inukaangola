"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import FotoProduto from "@/components/produto/FotoProduto";
import Link from "next/link";
import { Trash2, ArrowRight, Truck, Store, Info, MapPin } from "lucide-react";
import { useCart } from "@/components/cart-context";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  estadoFinanceiroEncomenda,
  placeOrder,
  type DadosEntrega,
  type EstadoFinanceiro,
} from "@/lib/api";
import CartaoPagamentoEncomenda from "@/components/pagamentos/CartaoPagamentoEncomenda";
import AbasFinalizar, { type AbaFinalizar } from "@/components/pagamentos/AbasFinalizar";
import CredenciaisPagamento from "@/components/pagamentos/CredenciaisPagamento";
import PesquisaFinalizacao, {
  type ResultadoPesquisaCompra,
} from "@/components/pagamentos/PesquisaFinalizacao";
import { formatCurrency } from "@/lib/utils";
import type { Provincia } from "@/lib/provincias";
import SeletorLojaLevantamento from "@/components/encomendas/SeletorLojaLevantamento";
import { MENSAGEM_SEM_LOJA_LEVANTAMENTO } from "@/lib/api";

export default function CartPage() {
  const router = useRouter();
  const { items, total, setQuantity, remove, clear, add, ready } = useCart();
  const [aba, setAba] = useState<AbaFinalizar>("entrega");
  const [contaUserId, setContaUserId] = useState<string | null>(null);
  const [referencia, setReferencia] = useState<string | null>(null);

  // Obrigatório escolher: retirada na loja ou entrega ao cliente (0052).
  const [deliveryMethod, setDeliveryMethod] = useState<"pickup" | "delivery" | null>(null);
  const [provincias, setProvincias] = useState<Provincia[]>([]);
  const [destino, setDestino] = useState<DadosEntrega>({
    provinciaId: "",
    municipio: "",
    bairro: "",
    rua: "",
    pontoReferencia: "",
  });
  const [phone, setPhone] = useState("");
  const [notes, setNotes] = useState("");
  const [error, setError] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [success, setSuccess] = useState<{
    orderId: string;
    reference: string;
    tracking: string;
    total: number;
    taxa: number;
    pendente: boolean;
    estado: EstadoFinanceiro | null;
    clienteNome: string;
    lojaNome?: string | null;
  } | null>(null);

  // 0056: a taxa de entrega é SEMPRE definida manualmente pela gestão — nunca
  // é calculada no browser. O total mostrado é só o dos produtos.
  const [pickupProvincia, setPickupProvincia] = useState("");
  const [pickupLojaId, setPickupLojaId] = useState("");
  const [pickupDisponivel, setPickupDisponivel] = useState(false);
  const [pickupLegado, setPickupLegado] = useState(false);

  useEffect(() => {
    let vivo = true;
    const supabase = createClientBrowser();
    // As 21 províncias são públicas; a lista vem da base, não de código.
    void supabase
      .from("provincias")
      .select("id, nome, codigo, slug, delegacao_nome, is_default, is_active")
      .eq("is_active", true)
      .order("nome", { ascending: true })
      .then(({ data }) => {
        if (vivo) setProvincias((data ?? []) as Provincia[]);
      });
    return () => {
      vivo = false;
    };
  }, []);

  // A província do perfil é a sugestão natural do destino: quem se registou no
  // Uíge não devia ter de a escolher outra vez — e, se não a escolhesse, o
  // formulário dizia «Indique uma província de entrega válida» mesmo com
  // «Província: Uíge» escrito por baixo. Só preenche se o cliente ainda não
  // tiver escolhido outra, e o telefone do perfil evita escrevê-lo à mão.
  useEffect(() => {
    let vivo = true;
    void (async () => {
      const supabase = createClientBrowser();
      const {
        data: { user },
      } = await supabase.auth.getUser();
      if (!user) return;
      if (vivo) setContaUserId(user.id);
      const { data: perfil } = await supabase
        .from("profiles")
        .select("provincia_id, phone, referencia")
        .eq("id", user.id)
        .maybeSingle();
      if (!vivo || !perfil) return;
      const p = perfil as {
        provincia_id?: string | null;
        phone?: string | null;
        referencia?: string | null;
      };
      if (p.referencia) setReferencia(p.referencia);
      if (p.provincia_id) {
        setDestino((d) => (d.provinciaId ? d : { ...d, provinciaId: p.provincia_id as string }));
        setPickupProvincia((actual) => actual || (p.provincia_id as string));
      }
      if (p.phone) setPhone((actual) => (actual ? actual : (p.phone as string)));
    })();
    return () => {
      vivo = false;
    };
  }, []);

  // A taxa de entrega nunca é automática (0056): fica sempre por definir até
  // a gestão indicar o valor e a descrição. Nada de valores inventados.
  const taxaPorDefinir = deliveryMethod === "delivery";
  const totalComEntrega = total;
  const noCarrinho = Object.fromEntries(items.map((i) => [i.product_id, i.quantity]));
  function adicionarDaPesquisa(p: ResultadoPesquisaCompra, quantidade = 1) {
    add(
      { product_id: p.product_id, name: p.nome, price: p.preco, image: p.imagem },
      quantidade
    );
  }

  // A política real é decidida pela base no momento da encomenda. Aqui só
  // antecipamos a regra territorial para avisar o cliente antes de confirmar.
  const codigoDestino = provincias.find((p) => p.id === destino.provinciaId)?.codigo ?? "";
  const pagamentoCombinado =
    deliveryMethod === "pickup" ||
    (deliveryMethod === "delivery" && (codigoDestino === "LDA" || codigoDestino === "UIG"));

  async function handleCheckout() {
    setError("");

    if (!deliveryMethod) {
      setError("Escolha o método de recebimento: retirada na loja ou entrega ao cliente.");
      return;
    }

    const supabase = createClientBrowser();
    const { data } = await supabase.auth.getUser();
    if (!data.user) {
      router.push("/login?redirect=/carrinho");
      return;
    }

    if (deliveryMethod === "pickup" && !pickupLegado && !pickupLojaId) {
      setError(MENSAGEM_SEM_LOJA_LEVANTAMENTO);
      return;
    }

    if (deliveryMethod === "delivery") {
      const campos: [keyof DadosEntrega, string][] = [
        ["provinciaId", "a província de entrega"],
        ["municipio", "o município de entrega"],
        ["bairro", "o bairro de entrega"],
        ["rua", "a rua de entrega"],
        ["pontoReferencia", "o ponto de referência de entrega"],
      ];
      const falta = campos.find(([campo]) => !String(destino[campo] ?? "").trim());
      if (falta) {
        setError(`Indique ${falta[1]}.`);
        return;
      }
    }

    setSubmitting(true);
    try {
      const result = await placeOrder(
        items.map((i) => ({ product_id: i.product_id, quantity: i.quantity })),
        {
          deliveryMethod,
          contactPhone: phone || undefined,
          notes: notes || undefined,
          entrega: deliveryMethod === "delivery" ? destino : undefined,
          pickupStoreId: deliveryMethod === "pickup" ? pickupLojaId : undefined,
        }
      );
      const [estado, perfil] = await Promise.all([
        estadoFinanceiroEncomenda(result.order_id).catch(() => null),
        supabase.from("profiles").select("full_name").eq("id", data.user.id).maybeSingle(),
      ]);
      setSuccess({
        orderId: result.order_id,
        reference: result.reference,
        tracking: result.tracking_code ?? result.reference,
        total: Number(result.total),
        taxa: Number(result.delivery_fee ?? 0),
        pendente: result.delivery_fee_pendente === true,
        estado,
        clienteNome:
          (perfil.data as { full_name?: string } | null)?.full_name ?? "Cliente INUKA",
        lojaNome: result.pickup_store_nome ?? null,
      });
      clear();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Não foi possível concluir a encomenda.");
    } finally {
      setSubmitting(false);
    }
  }

  async function actualizarEstadoFinanceiro() {
    if (!success) return;
    const estado = await estadoFinanceiroEncomenda(success.orderId).catch(() => null);
    if (estado) setSuccess((anterior) => (anterior ? { ...anterior, estado } : anterior));
  }

  if (success) {
    return (
      <main className="mx-auto max-w-2xl px-4 py-10 text-center sm:py-16">
        <div className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-5 sm:p-10">
          <h1 className="mb-3 text-2xl font-light text-[#D4A017]">Encomenda registada</h1>
          <p className="mb-2 text-[#A3A3A3]">Código de rastreio</p>
          <p className="mb-1 text-3xl font-medium tracking-wider text-[#F5F5F5]">
            {success.tracking}
          </p>
          <p className="mb-5 text-[11px] text-[#6F6F6F]">Referência interna: {success.reference}</p>
          <p className={success.pendente ? "mb-2 text-[#A3A3A3]" : "mb-2 text-[#A3A3A3]"}>
            Total: {formatCurrency(success.total)}
          </p>
          {success.pendente ? (
            <p className="mb-8 rounded-lg border border-[#D4A017]/30 bg-[#D4A017]/5 px-4 py-3 text-xs leading-relaxed text-[#D4A017]">
              A taxa de entrega está <strong>por definir</strong> e ainda não está incluída neste
              total. A equipa informa-o do valor antes de expedir a encomenda.
            </p>
          ) : success.taxa > 0 ? (
            <p className="mb-8 text-xs text-[#6F6F6F]">
              Inclui {formatCurrency(success.taxa)} de entrega ao domicílio.
            </p>
          ) : success.lojaNome ? (
            <p className="mb-8 text-xs text-[#6F6F6F]">
              Retirada na loja: {success.lojaNome}. Sem taxa de transporte.
            </p>
          ) : (
            <p className="mb-8 text-xs text-[#6F6F6F]">Sem taxa de transporte.</p>
          )}

          {success.estado ? (
            <div className="mb-6 text-left">
              <CartaoPagamentoEncomenda
                estado={success.estado}
                clienteNome={success.clienteNome}
                aoActualizar={actualizarEstadoFinanceiro}
              />
            </div>
          ) : (
            <p className="mb-6 rounded-lg border border-[#D4A017]/30 bg-[#D4A017]/5 px-4 py-3 text-xs leading-relaxed text-[#D4A017]">
              A política de pagamento desta encomenda será confirmada na área «As minhas
              encomendas». Um representante INUKA entrará em contacto consigo.
            </p>
          )}

          <div className="flex flex-col gap-3 sm:flex-row sm:justify-center">
            <Link
              href="/cliente/encomendas"
              className="rounded-lg bg-[#D4A017] px-6 py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A]"
            >
              Acompanhar encomenda
            </Link>
            <Link
              href="/catalogo"
              className="rounded-lg border border-[#404040] px-6 py-3 font-medium text-[#F5F5F5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
            >
              Continuar a comprar
            </Link>
          </div>
        </div>
      </main>
    );
  }

  if (!ready) {
    return (
      <main className="mx-auto max-w-3xl px-4 py-16">
        <p className="text-[#A3A3A3]">A carregar carrinho...</p>
      </main>
    );
  }

  if (items.length === 0) {
    return (
      <main className="mx-auto max-w-2xl px-4 py-16 text-center">
        <h1 className="mb-3 text-2xl font-light text-[#F5F5F5]">O carrinho está vazio</h1>
        <p className="mb-8 text-[#A3A3A3]">Explore o catálogo e adicione produtos.</p>
        <Link
          href="/catalogo"
          className="inline-flex rounded-lg bg-[#D4A017] px-6 py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A]"
        >
          Ver catálogo
        </Link>
      </main>
    );
  }

  return (
    <main className="mx-auto max-w-5xl px-4 py-8 sm:py-10">
      <div className="mb-6 flex items-end justify-between gap-3 sm:mb-8">
        <div>
          <h1 className="text-2xl font-light text-[#F5F5F5] sm:text-3xl">Carrinho</h1>
          <p className="mt-1 text-xs text-[#7A7A7A] sm:text-sm">
            {items.length === 1 ? "1 artigo" : `${items.length} artigos`} ·{" "}
            {items.reduce((n, i) => n + i.quantity, 0)} unidades
          </p>
        </div>
        <button
          onClick={() => {
            if (window.confirm("Esvaziar o carrinho?")) clear();
          }}
          className="shrink-0 text-xs text-[#8A8A8A] underline-offset-4 transition hover:text-[#DC2626] hover:underline"
        >
          Esvaziar
        </button>
      </div>

      <div className="grid gap-6 lg:grid-cols-[1fr_380px] lg:gap-8">
        <div className="space-y-3">
          {items.map((item) => (
            // No telemóvel a linha do desktop (imagem · nome · quantidade ·
            // total · remover) não cabe em 360 px e empurrava o botão de
            // remover para fora do ecrã. Passou a duas linhas: em cima a
            // imagem e o nome, em baixo a quantidade e o total.
            <div
              key={item.product_id}
              className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-3 sm:p-4"
            >
              <div className="flex items-start gap-3 sm:gap-4">
                <Link
                  href={`/produto/${item.product_id}`}
                  className="h-20 w-20 shrink-0 sm:h-24 sm:w-24"
                >
                  <FotoProduto
                    src={item.image}
                    alt={item.name}
                    raio="md"
                    respiro="normal"
                    className="h-full w-full"
                    vazio={
                      <span className="text-xs tracking-[0.3em] text-[#D4A017]/35">INUKA</span>
                    }
                  />
                </Link>

                <div className="min-w-0 flex-1">
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <Link
                        href={`/produto/${item.product_id}`}
                        className="line-clamp-2 text-sm font-medium leading-snug text-[#F5F5F5] transition hover:text-[#D4A017] sm:text-base"
                      >
                        {item.name}
                      </Link>
                      <p className="mt-1 text-sm text-[#D4A017]">{formatCurrency(item.price)}</p>
                      {item.quantity > 1 && (
                        <p className="text-[11px] text-[#6F6F6F]">
                          {item.quantity} × {formatCurrency(item.price)}
                        </p>
                      )}
                    </div>

                    <button
                      onClick={() => remove(item.product_id)}
                      className="-mr-1 -mt-1 inline-flex shrink-0 items-center gap-1 rounded-lg p-2 text-[#8A8A8A] transition hover:bg-red-950/40 hover:text-[#DC2626]"
                      aria-label={`Remover ${item.name} do carrinho`}
                    >
                      <Trash2 className="h-4 w-4" />
                      <span className="hidden text-xs sm:inline">Remover</span>
                    </button>
                  </div>

                  <div className="mt-2 flex items-center justify-between gap-3">
                    <div className="flex items-center rounded-lg border border-[#404040]">
                      <button
                        onClick={() => setQuantity(item.product_id, item.quantity - 1)}
                        className="flex h-9 w-9 items-center justify-center text-[#A3A3A3] transition hover:text-[#D4A017]"
                        aria-label="Diminuir quantidade"
                      >
                        −
                      </button>
                      <span className="min-w-8 text-center text-sm text-[#F5F5F5]">
                        {item.quantity}
                      </span>
                      <button
                        onClick={() => setQuantity(item.product_id, item.quantity + 1)}
                        className="flex h-9 w-9 items-center justify-center text-[#A3A3A3] transition hover:text-[#D4A017]"
                        aria-label="Aumentar quantidade"
                      >
                        +
                      </button>
                    </div>

                    <p className="text-sm font-medium text-[#F5F5F5] sm:text-base">
                      {formatCurrency(item.price * item.quantity)}
                    </p>
                  </div>
                </div>
              </div>
            </div>
          ))}
        </div>

        <div className="h-fit rounded-xl border border-[#262626] bg-[#1A1A1A] p-4 sm:p-6 lg:sticky lg:top-24">
          <h2 className="mb-4 text-lg font-medium text-[#F5F5F5]">Finalizar</h2>

          {error && (
            <div className="mb-4 rounded-lg bg-red-950/50 p-3 text-sm text-red-200">{error}</div>
          )}

          <AbasFinalizar aba={aba} onChange={setAba} />

          {aba === "pagamento" && (
            <CredenciaisPagamento
              conta="cliente"
              userId={contaUserId}
              referencia={referencia}
              compacto
            />
          )}

          {aba === "pesquisa" && (
            <PesquisaFinalizacao
              modo="cliente"
              noCarrinho={noCarrinho}
              onAdicionar={adicionarDaPesquisa}
              catalogoHref="/catalogo"
            />
          )}

          {aba === "entrega" && (
            <div>
          <div className="mb-4 space-y-2">
            <p className="text-[11px] uppercase tracking-wider text-[#8A8A8A]">
              Método de recebimento <span className="text-[#D4A017]">*</span>
            </p>
            <label
              className={`flex cursor-pointer items-center gap-2.5 rounded-lg border p-2.5 text-sm transition ${
                deliveryMethod === "pickup"
                  ? "border-[#D4A017]/60 bg-[#D4A017]/5 text-[#F5F5F5]"
                  : "border-[#333] text-[#A3A3A3] hover:border-[#4A4A4A]"
              }`}
            >
              <input
                type="radio"
                checked={deliveryMethod === "pickup"}
                onChange={() => setDeliveryMethod("pickup")}
                className="accent-[#D4A017]"
              />
              <Store className="h-4 w-4 shrink-0 text-[#D4A017]" />
              <span className="flex-1">Retirada na loja</span>
              <span className="shrink-0 text-[11px] font-medium text-[#6F6F6F]">sem taxa</span>
            </label>

            <label
              className={`flex cursor-pointer items-center gap-2.5 rounded-lg border p-2.5 text-sm transition ${
                deliveryMethod === "delivery"
                  ? "border-[#D4A017]/60 bg-[#D4A017]/5 text-[#F5F5F5]"
                  : "border-[#333] text-[#A3A3A3] hover:border-[#4A4A4A]"
              }`}
            >
              <input
                type="radio"
                checked={deliveryMethod === "delivery"}
                onChange={() => setDeliveryMethod("delivery")}
                className="accent-[#D4A017]"
              />
              <Truck className="h-4 w-4 shrink-0 text-[#D4A017]" />
              <span className="flex-1">Entrega ao cliente</span>
              <span className="shrink-0 text-[11px] font-medium text-[#D4A017]">
                taxa por definir
              </span>
            </label>
          </div>

          {deliveryMethod === "pickup" && (
            <SeletorLojaLevantamento
              provincias={provincias}
              provinciaId={pickupProvincia}
              onProvincia={(id) => {
                setPickupProvincia(id);
                setPickupLojaId("");
              }}
              itens={items.map((i) => ({ product_id: i.product_id, quantity: i.quantity }))}
              lojaId={pickupLojaId}
              onLoja={setPickupLojaId}
              onDisponivel={setPickupDisponivel}
              onModoLegado={setPickupLegado}
            />
          )}

          {deliveryMethod === "delivery" && (
            <>
              <div className="mb-3 flex items-start gap-2 rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-2.5 text-[11px] leading-relaxed text-[#8A8A8A]">
                <Info className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
                <span>
                  Entrega disponível nas 21 províncias. Província, município, bairro, rua e
                  ponto de referência são obrigatórios. A taxa de entrega é definida
                  manualmente pela equipa INUKA, com descrição do que é cobrado, e só entra no
                  total depois de o cliente a confirmar.
                </span>
              </div>

              <div className="mb-3 space-y-2">
                <label className="block text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                  Província de entrega
                  <div className="relative mt-1">
                    <MapPin className="pointer-events-none absolute left-2.5 top-2.5 h-3.5 w-3.5 text-[#D4A017]" />
                    <select
                      value={destino.provinciaId}
                      onChange={(e) => setDestino({ ...destino, provinciaId: e.target.value })}
                      className="w-full appearance-none rounded-lg border border-[#404040] bg-[#111111] py-2 pl-8 pr-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                    >
                      <option value="">Seleccione a província</option>
                      {provincias.map((p) => (
                        <option key={p.id} value={p.id}>
                          {p.nome}
                        </option>
                      ))}
                    </select>
                  </div>
                </label>
                {(
                  [
                    ["municipio", "Município"],
                    ["bairro", "Bairro"],
                    ["rua", "Rua"],
                    ["pontoReferencia", "Ponto de referência"],
                  ] as const
                ).map(([campo, rotulo]) => (
                  <label key={campo} className="block text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                    {rotulo}
                    <input
                      value={destino[campo]}
                      onChange={(e) => setDestino({ ...destino, [campo]: e.target.value })}
                      className="mt-1 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm normal-case tracking-normal text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none"
                    />
                  </label>
                ))}
              </div>
            </>
          )}

          <input
            value={phone}
            onChange={(e) => setPhone(e.target.value)}
            placeholder="Telefone de contacto"
            inputMode="tel"
            className="mb-3 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none"
          />

          <textarea
            value={notes}
            onChange={(e) => setNotes(e.target.value)}
            placeholder="Observações (opcional)"
            rows={2}
            className="mb-4 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none"
          />
            </div>
          )}

          <div className="mb-4 space-y-1.5 border-t border-[#262626] pt-4 text-sm">
            <div className="flex items-center justify-between text-[#A3A3A3]">
              <span>Subtotal</span>
              <span className="text-[#E5E5E5]">{formatCurrency(total)}</span>
            </div>
            <div className="flex items-center justify-between text-[#A3A3A3]">
              <span>Entrega</span>
              {deliveryMethod === "pickup" ? (
                <span className="text-[#6F6F6F]">sem taxa</span>
              ) : (
                <span className="text-[11px] font-medium uppercase tracking-wide text-[#D4A017]">
                  Taxa de entrega por definir
                </span>
              )}
            </div>
            <div className="mt-2 flex items-center justify-between border-t border-[#262626] pt-2.5">
              <span className="text-[#F5F5F5]">Total {taxaPorDefinir ? "dos produtos" : ""}</span>
              <span className="text-lg font-medium text-[#D4A017]">
                {formatCurrency(totalComEntrega)}
              </span>
            </div>
            {taxaPorDefinir && (
              <p className="pt-1 text-[11px] leading-relaxed text-[#D4A017]">
                A taxa de entrega é definida pela equipa INUKA depois da encomenda. Será
                informado do valor, da descrição e do novo total antes de pagar.
              </p>
            )}
          </div>

          {!deliveryMethod && (
            <p className="mb-3 rounded-lg border border-[#3A3118] bg-[#201A0C]/50 px-3 py-2 text-[11px] text-[#B9A15A]">
              Escolha o método de recebimento para continuar: retirada na loja ou entrega ao cliente.
            </p>
          )}

          {deliveryMethod === "pickup" && !pickupLegado && !pickupLojaId && (
            <p className="mb-3 rounded-lg border border-[#4A3F1F] bg-[#241E0E] px-3 py-2 text-[11px] leading-relaxed text-[#D4A017]">
              {MENSAGEM_SEM_LOJA_LEVANTAMENTO}
            </p>
          )}

          <button
            onClick={handleCheckout}
            disabled={
              submitting ||
              !deliveryMethod ||
              (deliveryMethod === "pickup" &&
                !pickupLegado &&
                (!pickupDisponivel || !pickupLojaId))
            }
            className="inline-flex w-full items-center justify-center gap-2 rounded-lg bg-[#D4A017] py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-60"
          >
            {submitting ? "A processar..." : "Confirmar encomenda"}
            {!submitting && <ArrowRight className="h-4 w-4" />}
          </button>

          <p className="mt-3 text-xs leading-relaxed text-[#8A8A8A]">
            {!deliveryMethod
              ? "Escolha o método de recebimento na aba Entrega. As coordenadas bancárias e Express estão na aba Pagamento."
              : pagamentoCombinado
                ? "Pagamento combinado com um representante INUKA. Consulte a aba Pagamento para as coordenadas existentes; nenhuma cobrança é feita nesta etapa."
                : "Consulte a aba Pagamento para as coordenadas Express ou IBAN já configuradas pela INUKA. Salvo autorização comercial individual da gestão, o pagamento é antecipado."}
          </p>
        </div>
      </div>
    </main>
  );
}
