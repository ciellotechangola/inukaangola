"use client";

import Link from "next/link";
import { useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import {
  ArrowRight,
  Info,
  MapPin,
  Minus,
  Plus,
  Store,
  Trash2,
  Truck,
} from "lucide-react";
import { NOTA_LUCRO_POTENCIAL, lerKitPendente, limparKitPendente, type KitPendente } from "@/lib/kits-revenda";
import FotoProduto from "@/components/produto/FotoProduto";
import CartaoPagamentoEncomenda from "@/components/pagamentos/CartaoPagamentoEncomenda";
import AbasFinalizar, { type AbaFinalizar } from "@/components/pagamentos/AbasFinalizar";
import CredenciaisPagamento from "@/components/pagamentos/CredenciaisPagamento";
import PesquisaFinalizacao, {
  type ResultadoPesquisaCompra,
} from "@/components/pagamentos/PesquisaFinalizacao";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  estadoFinanceiroEncomenda,
  placeOrder,
  type DadosEntrega,
  type EstadoFinanceiro,
} from "@/lib/api";
import type { Provincia } from "@/lib/provincias";
import SeletorLojaLevantamento from "@/components/encomendas/SeletorLojaLevantamento";
import { MENSAGEM_SEM_LOJA_LEVANTAMENTO } from "@/lib/api";
import type { ProdutoGrosso } from "@/lib/revenda";
import {
  gravarCarrinhoRevenda,
  lerCarrinhoRevenda,
  limparCarrinhoRevenda,
} from "@/lib/revenda-carrinho";
import { formatCurrency } from "@/lib/utils";
import { lerPreferenciaPagamento } from "@/lib/preferencias-pagamento";

interface RevendedorCheckout {
  id: string;
  nome: string;
  telefone: string;
  activo: boolean;
}

interface Props {
  produtos: ProdutoGrosso[];
  minimo: number;
  revendedor: RevendedorCheckout;
  clienteNome: string;
  semMigracao: boolean;
  /** `orders.tipo_conta` em falta: a 0050 ainda não foi aplicada na base. */
  sem0050?: boolean;
  /**
   * 0060: slug do kit quando o checkout foi aberto a partir de «CONFIRMAR KIT».
   * A proposta de referências está guardada no dispositivo, por revendedor.
   */
  kitSlug?: string | null;
  /** Id da conta de acesso, para ler a preferência guardada no perfil. */
  contaUserId?: string | null;
}

interface Sucesso {
  orderId: string;
  reference: string;
  tracking: string;
  total: number;
  taxa: number;
  pendente: boolean;
  estado: EstadoFinanceiro | null;
  lojaNome?: string | null;
  /** 0060: nome do kit, quando a encomenda é de um kit de revenda. */
  kitNome?: string | null;
}

/**
 * Checkout do revendedor — equivalente funcional do `/carrinho` do cliente.
 *
 * A diferença é só a origem do preço: `revendedor_catalogo()` devolve
 * `preco_grosso`, e a RPC `place_order(..., p_tipo_conta => 'revendedor')`
 * volta a lê-lo na base e congela-o em `order_items.unit_price`. O browser
 * nunca decide preço nem mínimo de unidades.
 */
export default function CheckoutRevenda({
  produtos,
  minimo,
  revendedor,
  clienteNome,
  semMigracao,
  sem0050 = false,
  kitSlug = null,
  contaUserId,
}: Props) {
  const router = useRouter();
  const [aba, setAba] = useState<AbaFinalizar>("entrega");
  const [referencia, setReferencia] = useState<string | null>(null);
  const [carrinho, setCarrinho] = useState<Record<string, number>>({});
  const [ready, setReady] = useState(false);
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
  const [phone, setPhone] = useState(revendedor.telefone ?? "");
  const [notes, setNotes] = useState("");
  const [error, setError] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [success, setSuccess] = useState<Sucesso | null>(null);
  // 0056: retirada em qualquer província, só em lojas validadas com stock.
  const [pickupProvincia, setPickupProvincia] = useState("");
  const [pickupLojaId, setPickupLojaId] = useState("");
  const [pickupDisponivel, setPickupDisponivel] = useState(false);
  const [pickupLegado, setPickupLegado] = useState(false);
  // 0060: kit escolhido no catálogo (proposta ainda sem reserva de stock).
  const [kitPendente, setKitPendente] = useState<KitPendente | null>(null);
  const [kitLido, setKitLido] = useState(false);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- ler localStorage na montagem
    setCarrinho(lerCarrinhoRevenda(revendedor.id));
    const pendente = lerKitPendente(revendedor.id);
    setKitPendente(pendente && kitSlug && pendente.kit_slug === kitSlug ? pendente : null);
    // A preferência guardada no perfil (pagamento/levantamento/entrega) é só
    // uma sugestão: não confirma pagamento nem substitui a validação do checkout.
    const pref = contaUserId ? lerPreferenciaPagamento("revendedor", contaUserId) : null;
    if (pref) {
      if (pref.modalidade) setDeliveryMethod(pref.modalidade);
      if (pref.destino?.provinciaId) setDestino(pref.destino);
      if (pref.modalidade === "pickup" && pref.provincia_id) {
        setPickupProvincia(pref.provincia_id);
        setPickupLojaId(pref.loja_id ?? "");
      }
    }
    setKitLido(true);
    setReady(true);
  }, [revendedor.id, kitSlug, contaUserId]);

  useEffect(() => {
    if (ready) gravarCarrinhoRevenda(revendedor.id, carrinho);
  }, [carrinho, ready, revendedor.id]);

  useEffect(() => {
    let vivo = true;
    const supabase = createClientBrowser();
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

  // A província do perfil é o destino sugerido — o mesmo comportamento do
  // checkout de cliente. O revendedor pode sempre trocar no selector.
  useEffect(() => {
    let vivo = true;
    void (async () => {
      const supabase = createClientBrowser();
      const {
        data: { user },
      } = await supabase.auth.getUser();
      if (!user) return;
      const { data: perfil } = await supabase
        .from("profiles")
        .select("provincia_id, referencia")
        .eq("id", user.id)
        .maybeSingle();
      if (!vivo || !perfil) return;
      const p = perfil as { provincia_id?: string | null; referencia?: string | null };
      const pid = p.provincia_id;
      if (p.referencia) setReferencia(p.referencia);
      if (pid) {
        setDestino((d) => (d.provinciaId ? d : { ...d, provinciaId: pid }));
        setPickupProvincia((actual) => actual || pid);
      }
    })();
    return () => {
      vivo = false;
    };
  }, []);

  const linhas = useMemo(
    () =>
      Object.entries(carrinho)
        .map(([id, quantidade]) => {
          const produto = produtos.find((p) => p.product_id === id);
          return produto ? { produto, quantidade } : null;
        })
        .filter((l): l is { produto: ProdutoGrosso; quantidade: number } => l !== null),
    [carrinho, produtos]
  );

  // 0060: modo kit — a encomenda leva as referências sorteadas e o preço
  // fixo do kit; o mínimo de unidades do grosso não se aplica.
  const kitModo = !!kitSlug;
  const kit = kitModo ? kitPendente : null;
  const linhasKit = kit?.itens ?? [];
  const itensEnvio = kitModo
    ? linhasKit.map((i) => ({ product_id: i.product_id, quantity: i.quantidade }))
    : linhas.map((l) => ({ product_id: l.produto.product_id, quantity: l.quantidade }));
  const unidades = kitModo
    ? linhasKit.reduce((soma, i) => soma + i.quantidade, 0)
    : linhas.reduce((soma, l) => soma + l.quantidade, 0);
  const total = kitModo
    ? (kit?.preco_revendedor ?? 0)
    : linhas.reduce((soma, l) => soma + l.produto.preco_grosso * l.quantidade, 0);
  const faltam = kitModo ? 0 : Math.max(0, minimo - unidades);
  const entregaPronta =
    revendedor.activo &&
    !!deliveryMethod &&
    (deliveryMethod !== "pickup" ||
      pickupLegado ||
      (pickupDisponivel && !!pickupLojaId));
  const podeFinalizar = kitModo
    ? !!kit && kit.itens.length > 0 && entregaPronta
    : linhas.length > 0 && faltam === 0 && entregaPronta;

  // A taxa de entrega é sempre definida manualmente pela gestão (0056).
  const taxaPorDefinir = deliveryMethod === "delivery";
  const totalComEntrega = total;
  const noCarrinho = Object.fromEntries(Object.entries(carrinho));
  function adicionarDaPesquisa(p: ResultadoPesquisaCompra, quantidade = 1) {
    if (kitModo) return;
    setCarrinho((actual) => ({
      ...actual,
      [p.product_id]: (actual[p.product_id] ?? 0) + quantidade,
    }));
  }

  const codigoDestino = provincias.find((p) => p.id === destino.provinciaId)?.codigo ?? "";
  const pagamentoCombinado =
    deliveryMethod === "pickup" ||
    (deliveryMethod === "delivery" && (codigoDestino === "LDA" || codigoDestino === "UIG"));

  function mudarQuantidade(id: string, quantidade: number) {
    setCarrinho((anterior) => {
      const copia = { ...anterior };
      const novo = Math.max(1, quantidade);
      if (novo === 1 && quantidade < 1) delete copia[id];
      else copia[id] = novo;
      return copia;
    });
  }

  async function handleCheckout() {
    setError("");
    if (!revendedor.activo) {
      setError("A sua ficha de revendedor não está activa. Fale com a gestão INUKA.");
      return;
    }
    if (kitModo) {
      if (!kit || kit.itens.length === 0) {
        setError("Nenhum kit seleccionado. Volte ao catálogo e escolha o kit.");
        return;
      }
    } else {
      if (linhas.length === 0) {
        setError("Adicione produtos ao carrinho de revenda antes de finalizar.");
        return;
      }
      if (faltam > 0) {
        setError(`As encomendas de revenda exigem ${minimo} unidades. Faltam ${faltam}.`);
        return;
      }
    }
    if (!deliveryMethod) {
      setError("Escolha o método de recebimento: retirada na loja ou entrega ao cliente.");
      return;
    }

    const supabase = createClientBrowser();
    const { data } = await supabase.auth.getUser();
    if (!data.user) {
      router.push("/login?redirect=/revenda/checkout");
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
      const result = await placeOrder(itensEnvio, {
        deliveryMethod,
        contactPhone: phone || undefined,
        notes: notes || undefined,
        entrega: deliveryMethod === "delivery" ? destino : undefined,
        tipoConta: "revendedor",
        pickupStoreId: deliveryMethod === "pickup" ? pickupLojaId : undefined,
        kitId: kitModo ? kit?.kit_id : undefined,
      });
      const estado = await estadoFinanceiroEncomenda(result.order_id).catch(() => null);
      setSuccess({
        orderId: result.order_id,
        reference: result.reference,
        tracking: result.tracking_code ?? result.reference,
        total: Number(result.total),
        taxa: Number(result.delivery_fee ?? 0),
        pendente: result.delivery_fee_pendente === true,
        estado,
        lojaNome: result.pickup_store_nome ?? null,
        kitNome: result.kit_nome ?? kit?.kit_nome ?? null,
      });
      if (kitModo) {
        limparKitPendente(revendedor.id);
        setKitPendente(null);
      } else {
        limparCarrinhoRevenda(revendedor.id);
      }
      router.refresh();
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
      <main className="mx-auto max-w-2xl px-4 py-16 text-center">
        <div className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-10">
          <p className="mb-3 text-[10px] uppercase tracking-[0.22em] text-[#D4A017]">
            {success.kitNome ? "Kit de revenda INUKA 2027 · encomenda registada" : "Revenda INUKA · encomenda registada"}
          </p>
          <h1
            className={`text-2xl font-light text-[#D4A017] ${success.kitNome ? "mb-3" : "mb-6"}`}
          >
            {success.kitNome ? "Encomenda do kit registada" : "Encomenda de revenda registada"}
          </h1>
          {success.kitNome && (
            <p className="mb-6 inline-flex rounded-full border border-[#D4A017]/40 bg-[#D4A017]/5 px-4 py-1 text-xs font-semibold uppercase tracking-wide text-[#FFD76A]">
              {success.kitNome} · kit de revenda
            </p>
          )}
          <p className="mb-2 text-[#A3A3A3]">Código de rastreio</p>
          <p className="mb-1 text-3xl font-medium tracking-wider text-[#F5F5F5]">
            {success.tracking}
          </p>
          <p className="mb-5 text-[11px] text-[#6F6F6F]">Referência interna: {success.reference}</p>
          <p className="mb-2 text-[#A3A3A3]">Total: {formatCurrency(success.total)}</p>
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
                clienteNome={clienteNome}
                conta="revendedor"
                contaUserId={contaUserId}
                aoActualizar={actualizarEstadoFinanceiro}
              />
            </div>
          ) : (
            <p className="mb-6 rounded-lg border border-[#D4A017]/30 bg-[#D4A017]/5 px-4 py-3 text-xs leading-relaxed text-[#D4A017]">
              A política de pagamento desta encomenda será confirmada em «As minhas encomendas».
            </p>
          )}

          <div className="flex flex-col gap-3 sm:flex-row sm:justify-center">
            <Link
              href="/revenda/encomendas"
              className="rounded-lg bg-[#D4A017] px-6 py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A]"
            >
              Acompanhar encomenda
            </Link>
            <Link
              href="/revenda/catalogo"
              className="rounded-lg border border-[#404040] px-6 py-3 font-medium text-[#F5F5F5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
            >
              Continuar a comprar
            </Link>
          </div>
        </div>
      </main>
    );
  }

  if (!ready || (kitModo && !kitLido)) {
    return (
      <main className="mx-auto max-w-3xl px-4 py-16">
        <p className="text-[#A3A3A3]">
          {kitModo ? "A carregar o kit de revenda..." : "A carregar carrinho de revenda..."}
        </p>
      </main>
    );
  }

  if (kitModo && !kit) {
    return (
      <main className="mx-auto max-w-2xl px-4 py-16 text-center">
        <h1 className="mb-3 text-2xl font-light text-[#F5F5F5]">Nenhum kit seleccionado</h1>
        <p className="mb-8 text-[#A3A3A3]">
          Escolha um kit de revenda no catálogo, veja as referências sorteadas e confirme o kit
          para continuar para o checkout.
        </p>
        <Link
          href="/revenda/catalogo"
          className="inline-flex rounded-lg bg-[#D4A017] px-6 py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A]"
        >
          Ver catálogo e kits
        </Link>
      </main>
    );
  }

  if (!kitModo && linhas.length === 0) {
    return (
      <main className="mx-auto max-w-2xl px-4 py-16 text-center">
        <h1 className="mb-3 text-2xl font-light text-[#F5F5F5]">
          O carrinho de revenda está vazio
        </h1>
        <p className="mb-8 text-[#A3A3A3]">
          Escolha os produtos no catálogo de grosso e finalize a compra aqui.
        </p>
        <Link
          href="/revenda/catalogo"
          className="inline-flex rounded-lg bg-[#D4A017] px-6 py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A]"
        >
          Ver catálogo de grosso
        </Link>
      </main>
    );
  }

  return (
    <>
      <div className="mb-6 flex flex-wrap items-end justify-between gap-3 sm:mb-8">
        <div>
          <Link href="/revenda/catalogo" className="text-xs text-[#6F6F6F] hover:text-[#D4A017]">
            ← Catálogo de grosso
          </Link>
          <h1 className="mt-2 text-2xl font-light text-[#F5F5F5] sm:text-3xl">
            {kitModo ? "Checkout do kit de revenda" : "Checkout de revenda"}
          </h1>
          <p className="mt-1 text-xs text-[#7A7A7A] sm:text-sm">
            {revendedor.nome} ·{" "}
            {kitModo && kit
              ? `${kit.kit_nome} · ${kit.kit_nivel}`
              : "preço de aquisição da tabela oficial 2026"}
          </p>
        </div>
        <span className="rounded-full border border-[#D4A017]/40 bg-[#D4A017]/5 px-3 py-1 text-[10px] font-semibold uppercase tracking-wide text-[#D4A017]">
          {kitModo && kit ? `Kit de revenda · ${kit.total_unidades} unidades` : `Mínimo: ${minimo} unidades`}
        </span>
      </div>

      {semMigracao && (
        <div className="mb-6 rounded-xl border border-[#D4A017]/40 bg-[#D4A017]/10 p-4 text-sm text-[#FFD76A]">
          O catálogo de grosso ainda não está disponível nesta base. Aplique as migrações 0026 e
          0033 (`supabase/setup/parte-03.sql`) antes de usar este checkout.
        </div>
      )}
      {sem0050 && (
        <div className="mb-6 rounded-xl border border-[#D4A017]/40 bg-[#D4A017]/10 p-4 text-sm text-[#FFD76A]">
          Falta aplicar a migração 0050 nesta base: cole{" "}
          <code className="rounded bg-[#111] px-1.5 py-0.5">supabase/PATCH_CHECKOUT_REVENDEDOR.sql</code>{" "}
          no SQL Editor do Supabase. Sem ela, a encomenda de revenda não é aceite.
        </div>
      )}
      {!revendedor.activo && (
        <div className="mb-6 rounded-xl border border-[#4A2020] bg-[#2A1010] p-4 text-sm text-[#F87171]">
          A sua ficha de revendedor está suspensa ou encerrada. Não é possível finalizar encomendas.
        </div>
      )}

      <div className="grid gap-6 lg:grid-cols-[1fr_380px] lg:gap-8">
        <div className="space-y-3">
          {kitModo && kit ? (
            <div className="rounded-xl border border-[#D4A017]/35 bg-[#171308] p-4 sm:p-5">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <p className="text-[10px] font-semibold uppercase tracking-[0.18em] text-[#D4A017]">
                  Kit de revenda INUKA 2027
                </p>
                <span className="rounded-full border border-[#D4A017]/40 px-2.5 py-0.5 text-[11px] font-semibold text-[#FFD76A]">
                  {kit.total_unidades} unidades
                </span>
              </div>
              <h2 className="mt-1 text-xl font-bold leading-tight text-[#F5F5F5]">
                {kit.kit_nome}
              </h2>
              <p className="text-xs text-[#8A8A8A]">{kit.kit_nivel}</p>

              <ul className="mt-4 space-y-2">
                {kit.itens.map((item) => (
                  <li
                    key={item.product_id}
                    className="flex items-center gap-3 rounded-xl border border-[#2A2A2A] bg-[#141414] p-2.5 sm:p-3"
                  >
                    <FotoProduto
                      src={item.imagem}
                      alt={item.nome}
                      raio="md"
                      respiro="curto"
                      className="h-16 w-16 shrink-0"
                      vazio={<span className="text-xs tracking-[0.3em] text-[#D4A017]/35">INUKA</span>}
                    />
                    <div className="min-w-0 flex-1">
                      <p className="text-sm font-medium leading-snug text-[#F5F5F5]">
                        {item.nome}
                      </p>
                      <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
                        {item.categoria_rotulo}
                        {item.sku ? ` · ${item.sku}` : ""}
                      </p>
                    </div>
                    <span className="shrink-0 rounded-lg border border-[#D4A017]/40 bg-[#D4A017]/10 px-2.5 py-1 text-sm font-bold text-[#FFD76A]">
                      {item.quantidade}×
                    </span>
                  </li>
                ))}
              </ul>

              <p className="mt-4 rounded-lg border border-[#D4A017]/25 bg-[#0F0F0F] p-3 text-xs leading-relaxed text-[#C9B37A]">
                Referências escolhidas por si dentro de cada categoria do kit. O preço do kit é
                fixo e não muda com as referências.
              </p>
            </div>
          ) : (
            linhas.map(({ produto, quantidade }) => (
            <div
              key={produto.product_id}
              className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-3 sm:p-4"
            >
              <div className="flex items-start gap-3 sm:gap-4">
                <FotoProduto
                  src={produto.imagem}
                  alt={produto.nome}
                  raio="md"
                  respiro="normal"
                  className="h-20 w-20 shrink-0 sm:h-24 sm:w-24"
                  vazio={
                    <span className="text-xs tracking-[0.3em] text-[#D4A017]/35">INUKA</span>
                  }
                />
                <div className="min-w-0 flex-1">
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <p className="line-clamp-2 text-sm font-medium leading-snug text-[#F5F5F5] sm:text-base">
                        {produto.nome}
                      </p>
                      <p className="mt-1 text-[11px] text-[#8A8A8A]">
                        {produto.sku ?? "sem SKU"}
                        {produto.categoria ? ` · ${produto.categoria}` : ""}
                      </p>
                      <p className="mt-2 text-sm text-[#D4A017]">
                        {formatCurrency(produto.preco_grosso)}
                        <span className="ml-1 text-[11px] text-[#6F6F6F]">/ un. (grosso)</span>
                      </p>
                      {produto.stock === 0 && (
                        <p className="mt-1 text-[11px] text-[#F87171]">Sem stock disponível</p>
                      )}
                    </div>
                    <button
                      onClick={() => {
                        const copia = { ...carrinho };
                        delete copia[produto.product_id];
                        setCarrinho(copia);
                      }}
                      className="-mr-1 -mt-1 inline-flex shrink-0 items-center gap-1 rounded-lg p-2 text-[#8A8A8A] transition hover:bg-red-950/40 hover:text-[#DC2626]"
                      aria-label={`Remover ${produto.nome} do carrinho`}
                    >
                      <Trash2 className="h-4 w-4" />
                      <span className="hidden text-xs sm:inline">Remover</span>
                    </button>
                  </div>

                  <div className="mt-2 flex items-center justify-between gap-3">
                    <div className="flex items-center rounded-lg border border-[#404040]">
                      <button
                        onClick={() => mudarQuantidade(produto.product_id, quantidade - 1)}
                        className="flex h-9 w-9 items-center justify-center text-[#A3A3A3] transition hover:text-[#D4A017]"
                        aria-label="Diminuir quantidade"
                      >
                        <Minus className="h-4 w-4" />
                      </button>
                      <span className="min-w-8 text-center text-sm text-[#F5F5F5]">
                        {quantidade}
                      </span>
                      <button
                        onClick={() => mudarQuantidade(produto.product_id, quantidade + 1)}
                        className="flex h-9 w-9 items-center justify-center text-[#A3A3A3] transition hover:text-[#D4A017]"
                        aria-label="Aumentar quantidade"
                      >
                        <Plus className="h-4 w-4" />
                      </button>
                    </div>
                    <p className="text-sm font-medium text-[#F5F5F5] sm:text-base">
                      {formatCurrency(produto.preco_grosso * quantidade)}
                    </p>
                  </div>
                </div>
              </div>
            </div>
            ))
          )}

          <div className="rounded-xl border border-[#D4A017]/30 bg-[#171308] p-4 text-xs leading-relaxed text-[#C9B37A]">
            {kitModo ? (
              <>
                <strong className="font-semibold text-[#D4A017]">Kit de revenda.</strong>{" "}
                {NOTA_LUCRO_POTENCIAL}
              </>
            ) : (
              <>
                <strong className="font-semibold text-[#D4A017]">Condição de revenda.</strong> O
                valor acima é o que paga à INUKA. O preço a que vende ao cliente é decisão sua e
                não altera esta encomenda.
              </>
            )}
          </div>
        </div>

        <div className="h-fit rounded-xl border border-[#262626] bg-[#1A1A1A] p-4 sm:p-6 lg:sticky lg:top-24">
          <h2 className="mb-4 text-lg font-medium text-[#F5F5F5]">Finalizar</h2>

          {error && (
            <div className="mb-4 rounded-lg bg-red-950/50 p-3 text-sm text-red-200">{error}</div>
          )}

          <AbasFinalizar aba={aba} onChange={setAba} />

          {aba === "pagamento" && (
            <CredenciaisPagamento
              conta="revendedor"
              userId={contaUserId ?? null}
              referencia={referencia}
              compacto
            />
          )}

          {aba === "pesquisa" && (
            <PesquisaFinalizacao
              modo="revendedor"
              produtosGrosso={produtos}
              noCarrinho={noCarrinho}
              onAdicionar={adicionarDaPesquisa}
              kitModo={kitModo}
              catalogoHref="/revenda/catalogo"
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
              itens={itensEnvio}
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
                  Entrega nas 21 províncias. Província, município, bairro, rua e ponto de referência
                  são obrigatórios. A taxa de entrega é definida manualmente pela equipa INUKA,
                  com descrição do que é cobrado, e só entra no total depois de confirmada.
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
                  <label
                    key={campo}
                    className="block text-[11px] uppercase tracking-wider text-[#8A8A8A]"
                  >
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
            placeholder="Observações para a gestão (opcional)"
            rows={2}
            className="mb-4 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none"
          />
            </div>
          )}

          {kitModo ? (
            <div className="mb-4 rounded-lg border border-[#2F6B45] bg-[#0F2A18] px-3 py-2 text-[11px] text-[#4ADE80]">
              Kit completo — {unidades} {unidades === 1 ? "unidade" : "unidades"} em{" "}
              {linhasKit.length} {linhasKit.length === 1 ? "referência" : "referências"}.
            </div>
          ) : (
            <>
              <div className="mb-3 rounded-lg border border-[#2F6B45] bg-[#0F2A18] px-3 py-2 text-[11px] text-[#4ADE80]">
                {faltam === 0
                  ? `Mínimo atingido — ${unidades} ${unidades === 1 ? "unidade" : "unidades"}.`
                  : `Faltam ${faltam} ${faltam === 1 ? "unidade" : "unidades"} para o mínimo de ${minimo}.`}
              </div>
              <div className="mb-4 h-1 overflow-hidden rounded-full bg-[#262626]">
                <div
                  className={`h-full rounded-full transition-all ${faltam === 0 ? "bg-[#4ADE80]" : "bg-[#D4A017]"}`}
                  style={{
                    width: `${Math.min(100, Math.round((unidades / Math.max(1, minimo)) * 100))}%`,
                  }}
                />
              </div>
            </>
          )}

          <div className="mb-4 space-y-1.5 border-t border-[#262626] pt-4 text-sm">
            <div className="flex items-center justify-between text-[#A3A3A3]">
              <span>{kitModo ? "Investimento do kit" : "Subtotal (preço de grosso)"}</span>
              <span className="text-[#E5E5E5]">{formatCurrency(total)}</span>
            </div>
            {kitModo && kit && (
              <>
                <div className="flex items-center justify-between text-[#A3A3A3]">
                  <span>
                    Retorno bruto
                    <span className="block text-[10px] text-[#6F6F6F]">Venda final potencial</span>
                  </span>
                  <span className="text-[#E5E5E5]">{formatCurrency(kit.venda_final)}</span>
                </div>
                <div className="flex items-center justify-between text-[#A3A3A3]">
                  <span>
                    Retorno líquido
                    <span className="block text-[10px] text-[#6F6F6F]">Lucro potencial</span>
                  </span>
                  <span className="font-semibold text-[#4ADE80]">
                    {formatCurrency(kit.lucro_revendedor)}
                  </span>
                </div>
                <div className="flex items-center justify-between text-[#A3A3A3]">
                  <span>ROI potencial</span>
                  <span className="font-semibold text-[#E8C766]">
                    {((kit.lucro_revendedor / Math.max(1, kit.preco_revendedor)) * 100).toLocaleString(
                      "pt-PT",
                      { minimumFractionDigits: 1, maximumFractionDigits: 1 }
                    )}
                    %
                  </span>
                </div>
              </>
            )}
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
              <span className="text-[#F5F5F5]">
                {kitModo ? "Investimento no kit" : `Total ${taxaPorDefinir ? "dos produtos" : ""}`}
              </span>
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
            disabled={submitting || !podeFinalizar}
            className="inline-flex w-full items-center justify-center gap-2 rounded-lg bg-[#D4A017] py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:cursor-not-allowed disabled:opacity-60"
          >
            {submitting
              ? "A processar..."
              : kitModo
                ? "Confirmar encomenda do kit"
                : "Confirmar encomenda de revenda"}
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
    </>
  );
}
