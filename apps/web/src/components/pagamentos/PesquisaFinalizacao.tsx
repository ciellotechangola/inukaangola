"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { Plus, Search, X } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { pesquisarCatalogo, sugestoesDePesquisa } from "@/lib/pesquisa-catalogo";
import { formatCurrency } from "@/lib/utils";
import type { ProdutoGrosso } from "@/lib/revenda";

export interface ResultadoPesquisaCompra {
  product_id: string;
  nome: string;
  sku: string | null;
  categoria: string | null;
  imagem: string | null;
  preco: number;
}

interface Props {
  modo: "cliente" | "revendedor";
  /** Catálogo de grosso já carregado no checkout do revendedor. */
  produtosGrosso?: ProdutoGrosso[];
  /** Quantidades já presentes na encomenda, por product_id. */
  noCarrinho: Record<string, number>;
  onAdicionar: (produto: ResultadoPesquisaCompra, quantidade?: number) => void;
  /** No modo kit a composição é fechada: não se somam produtos avulsos. */
  kitModo?: boolean;
  catalogoHref: string;
}

/**
 * Aba «Pesquisa» no finalizar da compra (cliente e revendedor).
 *
 * Usa exatamente o mesmo motor de pesquisa do catálogo
 * (`pesquisarCatalogo`: sem acentos, por relevância e com várias palavras) e
 * o mesmo universo real de produtos — preço de loja para cliente, preço de
 * grosso para revendedor. Nada de nomes ou imagens inventados.
 */
export default function PesquisaFinalizacao({
  modo,
  produtosGrosso = [],
  noCarrinho,
  onAdicionar,
  kitModo = false,
  catalogoHref,
}: Props) {
  const [termo, setTermo] = useState("");
  const [clienteProdutos, setClienteProdutos] = useState<ResultadoPesquisaCompra[]>([]);
  const [carregando, setCarregando] = useState(modo === "cliente");
  const [erro, setErro] = useState("");

  useEffect(() => {
    if (modo !== "cliente") return;
    let vivo = true;
    const supabase = createClientBrowser();
    void (async () => {
      try {
        const { data, error } = await supabase
          .from("products")
          .select(
            "id, name, sku, official_price, promotional_price, description, category:categories(name), images:product_images(url, is_primary, sort_order)"
          )
          .eq("is_active", true)
          .order("name", { ascending: true })
          .limit(400);
        if (!vivo) return;
        if (error) {
          setErro("Não foi possível carregar o catálogo para pesquisa.");
          return;
        }
        const linhas = (data ?? []) as unknown as {
          id: string;
          name: string;
          sku: string | null;
          official_price: number | string | null;
          promotional_price: number | string | null;
          description?: string | null;
          category?: { name?: string | null } | null;
          images?: { url: string | null; is_primary?: boolean; sort_order?: number }[] | null;
        }[];
        setClienteProdutos(
          linhas.map((p) => {
            const imagens = p.images ?? [];
            const capa =
              imagens.find((i) => i.is_primary && i.url) ??
              [...imagens].sort((a, b) => (a.sort_order ?? 0) - (b.sort_order ?? 0))[0];
            return {
              product_id: p.id,
              nome: p.name,
              sku: p.sku,
              categoria: p.category?.name ?? null,
              imagem: capa?.url ?? null,
              preco: Number(p.promotional_price ?? p.official_price ?? 0),
            };
          })
        );
      } catch {
        if (vivo) setErro("Não foi possível carregar o catálogo para pesquisa.");
      } finally {
        if (vivo) setCarregando(false);
      }
    })();
    return () => {
      vivo = false;
    };
  }, [modo]);

  const universo: ResultadoPesquisaCompra[] = useMemo(
    () =>
      modo === "revendedor"
        ? produtosGrosso.map((p) => ({
            product_id: p.product_id,
            nome: p.nome,
            sku: p.sku,
            categoria: p.categoria,
            imagem: p.imagem,
            preco: Number(p.preco_grosso ?? 0),
          }))
        : clienteProdutos,
    [modo, produtosGrosso, clienteProdutos]
  );

  const resultados = useMemo(
    () =>
      pesquisarCatalogo<ResultadoPesquisaCompra>(universo, termo, (p) => ({
        nome: p.nome,
        sku: p.sku,
        categoria: p.categoria,
      })),
    [universo, termo]
  );

  const sugestoes = useMemo(
    () =>
      sugestoesDePesquisa(
        [...new Set(universo.map((p) => p.categoria).filter((c): c is string => !!c))],
        universo.map((p) => p.nome),
        6
      ),
    [universo]
  );

  const visiveis = termo.trim() ? resultados.slice(0, 20) : resultados.slice(0, 8);

  if (kitModo) {
    return (
      <div className="space-y-3">
        <div className="rounded-lg border border-[#3A3118] bg-[#201A0C]/50 p-3 text-[11px] leading-relaxed text-[#B9A15A]">
          Esta encomenda é de um <strong>kit de revenda</strong>: a composição e as quantidades
          são fixas e não se acrescentam produtos avulsos. Para escolher outro kit ou outras
          referências, volte ao catálogo.
        </div>
        <Link
          href={catalogoHref}
          className="inline-flex items-center gap-1.5 text-xs text-[#D4A017] hover:text-[#FFD76A]"
        >
          Abrir catálogo →
        </Link>
      </div>
    );
  }

  return (
    <div className="space-y-3">
      <div className="relative">
        <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-[#D4A017]" />
        <input
          type="search"
          value={termo}
          onChange={(e) => setTermo(e.target.value)}
          placeholder={
            modo === "revendedor"
              ? "Pesquisar no catálogo de grosso…"
              : "Pesquisar produto, referência ou categoria…"
          }
          aria-label="Pesquisar produtos para adicionar à encomenda"
          className="w-full rounded-lg border border-[#404040] bg-[#111111] py-2.5 pl-9 pr-9 text-sm text-[#F5F5F5] placeholder:text-[#6F6F6F] focus:border-[#D4A017] focus:outline-none"
        />
        {termo && (
          <button
            type="button"
            onClick={() => setTermo("")}
            aria-label="Limpar pesquisa"
            className="absolute right-2 top-1/2 -translate-y-1/2 rounded p-1 text-[#8A8A8A] hover:text-[#D4A017]"
          >
            <X className="h-3.5 w-3.5" />
          </button>
        )}
      </div>

      {!termo.trim() && sugestoes.length > 0 && (
        <div className="flex flex-wrap gap-1.5">
          {sugestoes.map((s) => (
            <button
              key={s}
              type="button"
              onClick={() => setTermo(s)}
              className="rounded-full border border-[#333] bg-[#0F0F0F] px-2.5 py-1 text-[10px] text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017]"
            >
              {s}
            </button>
          ))}
        </div>
      )}

      <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
        {carregando
          ? "A carregar catálogo…"
          : `${termo.trim() ? resultados.length : universo.length} ${
              modo === "revendedor" ? "produtos de grosso" : "produtos"
            }`}
      </p>

      {erro && (
        <p className="rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-2 text-[11px] text-[#F87171]">
          {erro}
        </p>
      )}

      {!carregando && visiveis.length === 0 && (
        <p className="rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-3 text-[11px] text-[#8A8A8A]">
          Nenhum produto encontrado para «{termo}». Experimente outra palavra ou{" "}
          <Link href={catalogoHref} className="text-[#D4A017] hover:underline">
            abrir o catálogo
          </Link>
          .
        </p>
      )}

      <ul className="max-h-80 space-y-2 overflow-y-auto pr-1">
        {visiveis.map((p) => {
          const ja = noCarrinho[p.product_id] ?? 0;
          return (
            <li
              key={p.product_id}
              className="flex items-center gap-2.5 rounded-lg border border-[#262626] bg-[#0F0F0F] p-2"
            >
              {p.imagem ? (
                // eslint-disable-next-line @next/next/no-img-element
                <img
                  src={p.imagem}
                  alt={p.nome}
                  className="h-11 w-11 shrink-0 rounded bg-white object-contain p-0.5"
                />
              ) : (
                <span className="grid h-11 w-11 shrink-0 place-items-center rounded bg-[#1F1F1F] text-[9px] tracking-[0.2em] text-[#D4A017]/50">
                  INUKA
                </span>
              )}
              <div className="min-w-0 flex-1">
                <p className="truncate text-[12px] font-medium text-[#F5F5F5]">{p.nome}</p>
                <p className="truncate text-[10px] text-[#7A7A7A]">
                  {p.sku ?? "sem SKU"}
                  {p.categoria ? ` · ${p.categoria}` : ""}
                </p>
                <p className="mt-0.5 text-[11px] text-[#D4A017]">{formatCurrency(p.preco)}</p>
              </div>
              {ja > 0 && (
                <span className="shrink-0 rounded-full border border-[#2F6B45] bg-[#0F2A18] px-2 py-0.5 text-[10px] font-medium text-[#86EFAC]">
                  {ja}×
                </span>
              )}
              <button
                type="button"
                onClick={() => onAdicionar(p, 1)}
                aria-label={`Adicionar ${p.nome} à encomenda`}
                className="inline-flex shrink-0 items-center gap-1 rounded-lg border border-[#D4A017]/50 bg-[#D4A017]/10 px-2.5 py-1.5 text-[11px] font-medium text-[#D4A017] transition hover:bg-[#D4A017] hover:text-[#111111]"
              >
                <Plus className="h-3 w-3" />
                Adicionar
              </button>
            </li>
          );
        })}
      </ul>

      <p className="text-[10px] leading-relaxed text-[#6F6F6F]">
        Pesquisa por nome, SKU ou categoria, sem acentos. Os preços e o stock são validados pela
        base ao confirmar a encomenda.
      </p>
    </div>
  );
}
