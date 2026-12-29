"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import {
  AlertTriangle,
  ArrowLeft,
  ArrowRight,
  Check,
  ChevronRight,
  Package,
  RefreshCw,
  ShieldCheck,
  TrendingUp,
} from "lucide-react";
import FotoProduto from "@/components/produto/FotoProduto";
import { createClientBrowser } from "@/lib/supabase-browser";
import { formatCurrency } from "@/lib/utils";
import {
  NOTA_LUCRO_POTENCIAL,
  gravarKitPendente,
  normalizarSelecaoKit,
  selecaoParaPendente,
  type ItemKitSelecionado,
  type KitRevenda,
  type ReferenciaKit,
  type SelecaoKit,
} from "@/lib/kits-revenda";
import EscolherReferencia from "./EscolherReferencia";

interface Props {
  kit: KitRevenda;
  revendedor: { id: string; nome: string; activo: boolean };
}

/** Uma referência do kit em edição, com a sua origem para poder voltar atrás. */
interface LinhaKit extends ItemKitSelecionado {
  linhaId: string;
  original: ItemKitSelecionado;
}

function linhasIniciais(itens: ItemKitSelecionado[]): LinhaKit[] {
  return itens.map((item, i) => ({
    ...item,
    linhaId: `${item.categoria_kit}-${item.product_id}-${i}`,
    original: { ...item },
  }));
}

/**
 * Ecrã de selecção do kit: mostra a composição oficial, as referências reais
 * com stock e o resumo financeiro. Clicar numa referência abre a janela para
 * escolher outra da mesma categoria (activa, com stock real) ou voltar à
 * original. O preço fixo, as quantidades e o lucro do kit não mudam com a
 * escolha. «CONFIRMAR KIT» guarda a proposta no dispositivo e abre o checkout,
 * onde a encomenda é criada e o stock reservado.
 */
export default function SelecaoKit({ kit, revendedor }: Props) {
  const router = useRouter();
  const [selecao, setSelecao] = useState<SelecaoKit | null>(null);
  const [linhas, setLinhas] = useState<LinhaKit[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");
  const [escolhaId, setEscolhaId] = useState<string | null>(null);

  const selecionar = useCallback(async () => {
    setErro("");
    try {
      const supabase = createClientBrowser();
      const { data, error } = await supabase.rpc("revenda_kit_selecionar", {
        p_kit_id: kit.id,
      });
      if (error) {
        if (error.code === "PGRST202" || /Could not find the function/i.test(error.message)) {
          setErro(
            "Os kits de revenda ainda não estão disponíveis nesta base. Peça à gestão para aplicar o PATCH_KITS_REVENDA_2027.sql."
          );
        } else {
          setErro(error.message);
        }
        setSelecao(null);
        setLinhas([]);
        return;
      }
      const lida = normalizarSelecaoKit(data);
      if (!lida) {
        setErro("Não foi possível ler a selecção do kit.");
        setSelecao(null);
        setLinhas([]);
        return;
      }
      setSelecao(lida);
      setLinhas(lida.ok ? linhasIniciais(lida.itens) : []);
      setEscolhaId(null);
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível seleccionar o kit.");
      setSelecao(null);
      setLinhas([]);
    }
  }, [kit.id]);

  useEffect(() => {
    let vivo = true;
    void (async () => {
      await selecionar();
      if (vivo) setCarregando(false);
    })();
    return () => {
      vivo = false;
    };
  }, [selecionar]);

  const grupos = useMemo(() => {
    return kit.componentes
      .map((c) => ({
        ...c,
        linhas: linhas.filter((l) => l.categoria_kit === c.categoria),
      }))
      .filter((g) => g.linhas.length > 0);
  }, [kit.componentes, linhas]);

  const totalSelecionado = linhas.reduce((s, i) => s + i.quantidade, 0);

  const linhaEmEscolha = escolhaId ? linhas.find((l) => l.linhaId === escolhaId) ?? null : null;

  /** Quantas unidades de cada produto já estão noutras linhas da mesma categoria. */
  const ocupados = useMemo(() => {
    const mapa: Record<string, number> = {};
    if (!linhaEmEscolha) return mapa;
    for (const l of linhas) {
      if (l.linhaId === linhaEmEscolha.linhaId) continue;
      if (l.categoria_kit !== linhaEmEscolha.categoria_kit) continue;
      mapa[l.product_id] = (mapa[l.product_id] ?? 0) + l.quantidade;
    }
    return mapa;
  }, [linhas, linhaEmEscolha]);

  /** Troca a referência da linha; se o produto já estiver noutra linha, junta as quantidades. */
  function aplicarReferencia(linhaId: string, ref: ReferenciaKit) {
    setLinhas((prev) => {
      const alvo = prev.find((l) => l.linhaId === linhaId);
      if (!alvo) return prev;

      const existente = prev.find(
        (l) =>
          l.linhaId !== alvo.linhaId &&
          l.categoria_kit === alvo.categoria_kit &&
          l.product_id === ref.product_id
      );

      if (existente) {
        return prev
          .filter((l) => l.linhaId !== alvo.linhaId)
          .map((l) =>
            l.linhaId === existente.linhaId
              ? {
                  ...l,
                  quantidade: l.quantidade + alvo.quantidade,
                  stock_disponivel: ref.stock,
                }
              : l
          );
      }

      return prev.map((l) =>
        l.linhaId === alvo.linhaId
          ? {
              ...l,
              product_id: ref.product_id,
              nome: ref.nome,
              sku: ref.sku,
              categoria: ref.categoria,
              imagem: ref.imagem,
              stock_disponivel: ref.stock,
            }
          : l
      );
    });
    setEscolhaId(null);
  }

  function confirmarKit() {
    if (!selecao?.ok || linhas.length === 0 || !revendedor.activo) return;
    const itens: ItemKitSelecionado[] = linhas.map((l) => ({
      product_id: l.product_id,
      nome: l.nome,
      sku: l.sku,
      categoria: l.categoria,
      categoria_kit: l.categoria_kit,
      categoria_rotulo: l.categoria_rotulo,
      categoria_rotulo_plural: l.categoria_rotulo_plural,
      quantidade: l.quantidade,
      stock_disponivel: l.stock_disponivel,
      imagem: l.imagem,
    }));
    gravarKitPendente(revendedor.id, selecaoParaPendente({ ...selecao, itens }));
    router.push(`/revenda/checkout?kit=${encodeURIComponent(kit.slug)}`);
  }

  const voltar = (
    <Link
      href="/revenda/catalogo"
      className="inline-flex items-center gap-1.5 text-xs text-[#6F6F6F] transition hover:text-[#D4A017]"
    >
      <ArrowLeft className="h-3.5 w-3.5" />
      Voltar ao catálogo
    </Link>
  );

  /* ------------------------------------------------------------- a carregar */
  if (carregando) {
    return (
      <div>
        {voltar}
        <div className="mt-6 rounded-2xl border border-[#262626] bg-[#161616] p-8 text-center">
          <RefreshCw className="mx-auto mb-3 h-6 w-6 animate-spin text-[#D4A017]" />
          <p className="text-sm text-[#A3A3A3]">
            A preparar as referências do kit <strong className="text-[#F5F5F5]">{kit.nome}</strong>…
          </p>
        </div>
      </div>
    );
  }

  /* ----------------------------------------------------------------- erro */
  if (erro) {
    return (
      <div>
        {voltar}
        <div className="mt-6 rounded-2xl border border-[#4A2020] bg-[#2A1010] p-6 text-center">
          <AlertTriangle className="mx-auto mb-3 h-6 w-6 text-[#F87171]" />
          <p className="text-sm text-[#FCA5A5]">{erro}</p>
          <div className="mt-4 flex flex-col justify-center gap-2 sm:flex-row">
            <button
              type="button"
              onClick={() => {
                setCarregando(true);
                void selecionar().finally(() => setCarregando(false));
              }}
              className="rounded-lg bg-[#D4A017] px-4 py-2 text-sm font-semibold text-[#111111] transition hover:bg-[#FFD76A]"
            >
              Tentar novamente
            </button>
            <Link
              href="/revenda/catalogo"
              className="rounded-lg border border-[#404040] px-4 py-2 text-sm text-[#F5F5F5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
            >
              Voltar ao catálogo
            </Link>
          </div>
        </div>
      </div>
    );
  }

  /* ------------------------------------------------ stock insuficiente */
  if (!selecao || !selecao.ok) {
    const faltas = selecao?.faltas ?? [];
    return (
      <div>
        {voltar}
        <header className="mt-3">
          <p className="text-[10px] font-semibold uppercase tracking-[0.22em] text-[#D4A017]">
            Kits de revenda INUKA 2027 · {kit.nivel}
          </p>
          <h1 className="mt-1 text-2xl font-light text-[#F5F5F5] sm:text-3xl">{kit.nome}</h1>
        </header>

        <div className="mt-6 rounded-2xl border border-[#4A2020] bg-[#2A1010] p-5 sm:p-6">
          <div className="flex items-start gap-3">
            <AlertTriangle className="mt-0.5 h-5 w-5 shrink-0 text-[#F87171]" />
            <div className="min-w-0">
              <h2 className="text-base font-semibold text-[#FCA5A5]">
                De momento não há stock suficiente para montar este kit
              </h2>
              <p className="mt-1 text-sm leading-relaxed text-[#E5B4B4]">
                Falta o seguinte, dentro da composição oficial de {kit.total_unidades} unidades:
              </p>
              <ul className="mt-3 space-y-2">
                {faltas.map((f) => (
                  <li
                    key={f.categoria}
                    className="rounded-lg border border-[#4A2020] bg-[#1A0C0C] px-3 py-2 text-sm text-[#F5F5F5]"
                  >
                    <span className="font-semibold text-[#FCA5A5]">{f.rotulo_plural}:</span>{" "}
                    precisa de {f.quantidade_pedida}, disponível {f.quantidade_disponivel} —{" "}
                    <span className="font-semibold">
                      {f.em_falta} {f.em_falta === 1 ? "unidade em falta" : "unidades em falta"}
                    </span>
                    .
                  </li>
                ))}
              </ul>
              <p className="mt-3 text-xs leading-relaxed text-[#C99A9A]">
                Não foi reservado nada e nenhum stock foi mexido. Assim que a gestão repuser os
                produtos em falta, volte a tentar ou escolha outro kit.
              </p>
            </div>
          </div>
          <div className="mt-5 flex flex-col gap-2 sm:flex-row">
            <button
              type="button"
              onClick={() => {
                setCarregando(true);
                void selecionar().finally(() => setCarregando(false));
              }}
              className="inline-flex items-center justify-center gap-2 rounded-lg bg-[#D4A017] px-4 py-2.5 text-sm font-semibold text-[#111111] transition hover:bg-[#FFD76A]"
            >
              <RefreshCw className="h-4 w-4" />
              Tentar novamente
            </button>
            <Link
              href="/revenda/catalogo"
              className="inline-flex items-center justify-center gap-2 rounded-lg border border-[#404040] px-4 py-2.5 text-sm text-[#F5F5F5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
            >
              Escolher outro kit
            </Link>
          </div>
        </div>
      </div>
    );
  }

  /* ------------------------------------------------------------ selecção ok */
  return (
    <div>
      {voltar}
      <header className="mt-3 mb-6">
        <p className="text-[10px] font-semibold uppercase tracking-[0.22em] text-[#D4A017]">
          Kits de revenda INUKA 2027 · {kit.nivel}
        </p>
        <h1 className="mt-1 text-2xl font-light text-[#F5F5F5] sm:text-3xl">{kit.nome}</h1>
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <span className="rounded-full border border-[#D4A017]/40 bg-[#D4A017]/5 px-3 py-1 text-[11px] font-semibold text-[#FFD76A]">
            {kit.total_unidades} unidades
          </span>
          <span className="rounded-full border border-[#333] px-3 py-1 text-[11px] text-[#A3A3A3]">
            Revendedor: {revendedor.nome}
          </span>
        </div>
      </header>

      {!revendedor.activo && (
        <div className="mb-5 rounded-xl border border-[#4A2020] bg-[#2A1010] p-4 text-sm text-[#F87171]">
          A sua ficha de revendedor não está activa. Não é possível confirmar kits neste momento.
        </div>
      )}

      <div className="grid gap-6 lg:grid-cols-[1fr_360px] lg:gap-8">
        <div className="min-w-0 space-y-5">
          {/* Composição oficial */}
          <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-4 sm:p-5">
            <h2 className="text-base font-medium text-[#F5F5F5]">Composição do kit</h2>
            <p className="mt-1 text-xs text-[#8A8A8A]">
              O kit é montado exactamente com estas categorias e quantidades.
            </p>
            <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-3">
              {kit.componentes.map((c) => (
                <div
                  key={c.categoria}
                  className="flex items-center justify-between gap-2 rounded-lg border border-[#2A2A2A] bg-[#141414] px-3 py-2 text-sm"
                >
                  <span className="min-w-0 truncate text-[#D6D6D6]">{c.rotulo_plural}</span>
                  <span className="shrink-0 font-semibold text-[#E8C766]">{c.quantidade}×</span>
                </div>
              ))}
            </div>
          </section>

          {/* Referências do kit — clicáveis para substituir */}
          <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-4 sm:p-5">
            <div className="min-w-0">
              <h2 className="text-base font-medium text-[#F5F5F5]">Referências do seu kit</h2>
              <p className="mt-1 max-w-xl text-xs leading-relaxed text-[#8A8A8A]">
                Toque num produto para escolher outra referência da mesma categoria — só aparecem
                referências activas com stock real. O preço do kit é fixo e não muda com a escolha.
              </p>
            </div>

            <div className="mt-4 space-y-5">
              {grupos.map((g) => (
                <div key={g.categoria}>
                  <div className="mb-2 flex items-center justify-between gap-2">
                    <h3 className="text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
                      {g.rotulo_plural}
                    </h3>
                    <span className="text-[11px] text-[#8A8A8A]">
                      {g.linhas.reduce((s, i) => s + i.quantidade, 0)} de {g.quantidade}
                    </span>
                  </div>
                  <ul className="space-y-2">
                    {g.linhas.map((item) => {
                      const substituida = item.product_id !== item.original.product_id;
                      return (
                        <li key={item.linhaId}>
                          <button
                            type="button"
                            onClick={() => setEscolhaId(item.linhaId)}
                            aria-label={`Substituir ${item.nome} por outra referência de ${g.rotulo_plural}`}
                            className="group flex w-full cursor-pointer items-center gap-3 rounded-xl border border-[#2A2A2A] bg-[#141414] p-2.5 text-left transition hover:border-[#D4A017]/70 hover:bg-[#17150D] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D4A017] sm:p-3"
                          >
                            <FotoProduto
                              src={item.imagem}
                              alt={item.nome}
                              raio="md"
                              respiro="curto"
                              className="h-16 w-16 shrink-0"
                              vazio={<Package className="h-4 w-4 text-[#B8B8B8]" />}
                            />
                            <div className="min-w-0 flex-1">
                              <p className="text-sm font-medium leading-snug text-[#F5F5F5]">
                                {item.nome}
                              </p>
                              <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
                                {item.sku ?? "sem SKU"}
                                {item.categoria ? ` · ${item.categoria}` : ""}
                              </p>
                              <p className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-0.5 text-[11px]">
                                <span className="inline-flex items-center gap-1 text-[#4ADE80]">
                                  <span className="h-1.5 w-1.5 rounded-full bg-[#4ADE80]" />
                                  {item.stock_disponivel}{" "}
                                  {item.stock_disponivel === 1 ? "disponível" : "disponíveis"}
                                </span>
                                {substituida && (
                                  <span className="rounded-full border border-[#D4A017]/50 bg-[#D4A017]/10 px-2 py-0.5 text-[9px] font-semibold uppercase tracking-wide text-[#FFD76A]">
                                    Substituída
                                  </span>
                                )}
                              </p>
                            </div>
                            <div className="flex shrink-0 flex-col items-end gap-1.5">
                              <span className="rounded-lg border border-[#D4A017]/40 bg-[#D4A017]/10 px-2.5 py-1 text-sm font-bold text-[#FFD76A]">
                                {item.quantidade}×
                              </span>
                              <span className="inline-flex items-center gap-0.5 text-[10px] font-semibold uppercase tracking-wide text-[#D4A017]/80 transition group-hover:text-[#D4A017]">
                                Trocar
                                <ChevronRight className="h-3 w-3" />
                              </span>
                            </div>
                          </button>
                        </li>
                      );
                    })}
                  </ul>
                </div>
              ))}
            </div>
          </section>
        </div>

        {/* Resumo antes de confirmar */}
        <aside className="h-fit rounded-2xl border border-[#D4A017]/35 bg-gradient-to-b from-[#1A1710] to-[#141414] p-4 sm:p-5 lg:sticky lg:top-24">
          <h2 className="text-lg font-medium text-[#F5F5F5]">Resumo do kit</h2>
          <p className="mt-0.5 text-xs text-[#8A8A8A]">
            {kit.nome} · {kit.nivel}
          </p>

          <ul className="mt-3 max-h-56 space-y-1.5 overflow-y-auto pr-1 text-[12px] text-[#C9C9C9]">
            {linhas.map((item) => (
              <li key={item.linhaId} className="flex items-start justify-between gap-2">
                <span className="min-w-0 flex-1 truncate">
                  <span className="font-semibold text-[#E8C766]">{item.quantidade}×</span>{" "}
                  {item.nome}
                </span>
                <span className="shrink-0 text-[10px] uppercase tracking-wide text-[#6F6F6F]">
                  {item.categoria_rotulo}
                </span>
              </li>
            ))}
          </ul>

          <div className="mt-3 flex items-center justify-between border-t border-[#2A2A2A] pt-3 text-sm">
            <span className="text-[#A3A3A3]">Total de unidades</span>
            <span className="font-semibold text-[#F5F5F5]">
              {totalSelecionado} / {kit.total_unidades}
            </span>
          </div>

          <div className="mt-3 space-y-2 border-t border-[#2A2A2A] pt-3">
            <div className="flex items-center justify-between gap-2">
              <span className="text-sm text-[#A3A3A3]">Investimento do revendedor</span>
              <span className="text-lg font-bold text-[#E8C766]">
                {formatCurrency(kit.preco_revendedor)}
              </span>
            </div>
            <div className="flex items-center justify-between gap-2">
              <span className="text-sm text-[#A3A3A3]">
                Retorno bruto
                <span className="block text-[10px] text-[#6F6F6F]">Venda final potencial</span>
              </span>
              <span className="text-sm font-semibold text-[#F5F5F5]">
                {formatCurrency(kit.venda_final)}
              </span>
            </div>
            <div className="flex items-center justify-between gap-2">
              <span className="inline-flex items-center gap-1.5 text-sm text-[#A3A3A3]">
                <TrendingUp className="h-3.5 w-3.5 text-[#4ADE80]" />
                <span>
                  Retorno líquido
                  <span className="block text-[10px] text-[#6F6F6F]">Lucro potencial</span>
                </span>
              </span>
              <span className="text-base font-bold text-[#4ADE80]">
                {formatCurrency(kit.lucro_revendedor)}
              </span>
            </div>
            <div className="flex items-center justify-between gap-2">
              <span className="text-sm text-[#A3A3A3]">ROI potencial</span>
              <span className="text-sm font-bold text-[#E8C766]">
                {kit.margem_revendedor_pct.toLocaleString("pt-PT", {
                  minimumFractionDigits: 1,
                  maximumFractionDigits: 1,
                })}
                %
              </span>
            </div>
          </div>

          <p className="mt-3 rounded-lg border border-[#3A3118] bg-[#201A0C]/60 px-3 py-2 text-[11px] leading-relaxed text-[#C9B37A]">
            {NOTA_LUCRO_POTENCIAL}
          </p>

          <button
            type="button"
            onClick={confirmarKit}
            disabled={!revendedor.activo || linhas.length === 0}
            className="mt-4 inline-flex w-full items-center justify-center gap-2 rounded-xl bg-[#D4A017] px-4 py-3 text-sm font-bold uppercase tracking-wide text-[#111111] transition hover:bg-[#FFD76A] disabled:cursor-not-allowed disabled:opacity-60"
          >
            Confirmar kit
            <ArrowRight className="h-4 w-4" />
          </button>

          <p className="mt-3 flex items-start gap-1.5 text-[11px] leading-relaxed text-[#8A8A8A]">
            <ShieldCheck className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
            <span>
              Ao confirmar, segue para o checkout para indicar como recebe o kit. A encomenda fica
              registada como <strong className="text-[#E5E5E5]">KIT DE REVENDA</strong> e o stock
              só é reservado nesse momento.
            </span>
          </p>

          <div className="mt-4 flex items-center justify-center gap-1.5 text-[11px] text-[#6F6F6F]">
            <Check className="h-3.5 w-3.5 text-[#4ADE80]" />
            Preço do kit fixo, independente das referências
          </div>
        </aside>
      </div>

      {linhaEmEscolha && (
        <EscolherReferencia
          kitId={kit.id}
          kitNome={kit.nome}
          linha={{
            linhaId: linhaEmEscolha.linhaId,
            product_id: linhaEmEscolha.product_id,
            nome: linhaEmEscolha.nome,
            quantidade: linhaEmEscolha.quantidade,
            categoria_kit: linhaEmEscolha.categoria_kit,
            original: linhaEmEscolha.original,
          }}
          ocupados={ocupados}
          onEscolher={(ref) => aplicarReferencia(linhaEmEscolha.linhaId, ref)}
          onFechar={() => setEscolhaId(null)}
        />
      )}
    </div>
  );
}
