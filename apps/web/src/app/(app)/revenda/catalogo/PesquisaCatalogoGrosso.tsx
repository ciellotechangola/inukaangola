"use client";

import { useMemo, useState } from "react";
import Link from "next/link";
import { ArrowRight, Package, Plus, Search, X } from "lucide-react";
import FotoProduto from "@/components/produto/FotoProduto";
import { formatCurrency } from "@/lib/utils";
import { pesquisarCatalogo, sugestoesDePesquisa } from "@/lib/pesquisa-catalogo";
import type { ProdutoGrosso } from "@/lib/revenda";
import type { KitRevenda } from "@/lib/kits-revenda";

/**
 * Aba «Pesquisa» do catálogo de grosso: pesquisa **kits e produtos** no mesmo
 * campo, com a mesma relevância sem acentos do catálogo público
 * (`pesquisarCatalogo`). Nenhum produto nem kit inventado: tudo vem dos dados
 * reais já carregados no catálogo do revendedor.
 */
export default function PesquisaCatalogoGrosso({
  kits,
  produtos,
  carrinho,
  onAdicionar,
}: {
  kits: KitRevenda[];
  produtos: ProdutoGrosso[];
  carrinho: Record<string, number>;
  onAdicionar: (p: ProdutoGrosso) => void;
}) {
  const [termo, setTermo] = useState("");

  const kitsEncontrados = useMemo(
    () =>
      pesquisarCatalogo<KitRevenda>(kits, termo, (k) => ({
        nome: `${k.nome} ${k.nivel}`,
        categoria: (k.componentes ?? []).map((c) => c.rotulo_plural || c.rotulo).join(" "),
      })),
    [kits, termo]
  );

  const produtosEncontrados = useMemo(
    () =>
      pesquisarCatalogo<ProdutoGrosso>(produtos, termo, (p) => ({
        nome: p.nome,
        sku: p.sku,
        categoria: p.categoria,
      })),
    [produtos, termo]
  );

  const sugestoes = useMemo(
    () =>
      sugestoesDePesquisa(
        [
          ...new Set([
            ...kits.map((k) => k.nivel),
            ...produtos.map((p) => p.categoria).filter((c): c is string => !!c),
          ]),
        ],
        [...kits.map((k) => k.nome), ...produtos.map((p) => p.nome)],
        8
      ),
    [kits, produtos]
  );

  const termoLimpo = termo.trim();
  const kitsVisiveis = termoLimpo ? kitsEncontrados.slice(0, 9) : kitsEncontrados.slice(0, 3);
  const produtosVisiveis = termoLimpo
    ? produtosEncontrados.slice(0, 24)
    : produtosEncontrados.slice(0, 8);

  return (
    <section className="space-y-6">
      <div>
        <p className="text-[10px] font-semibold uppercase tracking-[0.2em] text-[#D4A017]">
          Catálogo de grosso · pesquisa
        </p>
        <h2 className="mt-1 text-xl font-light text-[#F5F5F5] sm:text-2xl">
          Pesquisar kits e produtos
        </h2>
        <p className="mt-1 text-xs text-[#8A8A8A]">
          Escreva o nome, o nível do kit, a referência (SKU) ou a categoria. Resultados reais do
          catálogo INUKA, sem acentos e por relevância.
        </p>
      </div>

      <div className="relative">
        <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#D4A017]" />
        <input
          type="search"
          value={termo}
          onChange={(e) => setTermo(e.target.value)}
          placeholder="Pesquisar kits ou produtos, SKU, categoria…"
          aria-label="Pesquisar kits e produtos no catálogo de grosso"
          className="w-full rounded-xl border border-[#3A3A3A] bg-[#111111] py-3 pl-10 pr-10 text-sm text-[#F5F5F5] placeholder:text-[#6F6F6F] focus:border-[#D4A017] focus:outline-none"
        />
        {termo && (
          <button
            type="button"
            onClick={() => setTermo("")}
            aria-label="Limpar pesquisa"
            className="absolute right-2.5 top-1/2 -translate-y-1/2 rounded p-1.5 text-[#8A8A8A] hover:text-[#D4A017]"
          >
            <X className="h-4 w-4" />
          </button>
        )}
      </div>

      {!termoLimpo && sugestoes.length > 0 && (
        <div className="flex flex-wrap items-center gap-1.5">
          <span className="mr-1 text-[10px] uppercase tracking-wider text-[#6F6F6F]">
            Sugestões:
          </span>
          {sugestoes.map((s) => (
            <button
              key={s}
              type="button"
              onClick={() => setTermo(s)}
              className="rounded-full border border-[#333] bg-[#141414] px-2.5 py-1 text-[11px] text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017]"
            >
              {s}
            </button>
          ))}
        </div>
      )}

      <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
        {kitsEncontrados.length} {kitsEncontrados.length === 1 ? "kit" : "kits"} ·{" "}
        {produtosEncontrados.length}{" "}
        {produtosEncontrados.length === 1 ? "produto" : "produtos"}
      </p>

      {kitsEncontrados.length === 0 && produtosEncontrados.length === 0 && (
        <div className="rounded-xl border border-dashed border-[#2A2A2A] bg-[#111] px-6 py-10 text-center">
          <Package className="mx-auto mb-3 h-6 w-6 text-[#3F3F3F]" />
          <p className="text-sm text-[#A3A3A3]">
            Nenhum kit nem produto encontrado para «{termoLimpo}».
          </p>
          <button
            type="button"
            onClick={() => setTermo("")}
            className="mt-3 text-xs text-[#D4A017] hover:underline"
          >
            Limpar pesquisa
          </button>
        </div>
      )}

      {/* ----------------------------------------------------------- KITS */}
      {kitsVisiveis.length > 0 && (
        <div>
          <h3 className="mb-3 flex items-center gap-2 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
            Kits INUKA Business Partners 2027
            <span className="rounded-full border border-[#D4A017]/30 px-2 py-0.5 text-[10px] text-[#FFD76A]">
              {kitsEncontrados.length}
            </span>
          </h3>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {kitsVisiveis.map((k) => (
              <div
                key={k.slug}
                className="flex flex-col rounded-xl border border-[#D4A017]/30 bg-gradient-to-b from-[#19150C] to-[#121212] p-3.5"
              >
                <div className="flex items-center justify-between gap-2">
                  <span className="text-[10px] font-semibold uppercase tracking-[0.14em] text-[#D4A017]">
                    {k.nivel}
                  </span>
                  <span className="rounded-full border border-[#D4A017]/40 px-2 py-0.5 text-[10px] font-medium text-[#FFD76A]">
                    {k.total_unidades} unidades
                  </span>
                </div>
                <h4 className="mt-1.5 text-[15px] font-bold text-[#F5F5F5]">{k.nome}</h4>
                {k.imagens && k.imagens.length > 0 && (
                  <div className="mt-2.5 flex gap-1.5">
                    {k.imagens.slice(0, 3).map((src, i) => (
                      // eslint-disable-next-line @next/next/no-img-element
                      <img
                        key={`${k.slug}-${i}`}
                        src={src}
                        alt={`${k.nome} — referência ${i + 1}`}
                        className="h-12 w-12 rounded-lg bg-white object-contain p-0.5"
                      />
                    ))}
                  </div>
                )}
                <ul className="mt-2.5 space-y-1 text-[11px] text-[#A3A3A3]">
                  {(k.componentes ?? []).map((c) => (
                    <li key={c.categoria} className="flex items-center justify-between gap-2">
                      <span>{c.rotulo_plural || c.rotulo}</span>
                      <span className="font-medium text-[#E5E5E5]">{c.quantidade}×</span>
                    </li>
                  ))}
                </ul>
                <div className="mt-3 border-t border-[#2A2418] pt-2.5">
                  <p className="text-[9.5px] uppercase tracking-wider text-[#8A8A8A]">
                    Investimento do revendedor
                  </p>
                  <p className="text-base font-bold text-[#FFD76A]">
                    {formatCurrency(k.preco_revendedor)}
                  </p>
                  <div className="mt-2.5 grid grid-cols-2 gap-2 border-t border-[#242424] pt-2.5">
                    <div className="min-w-0">
                      <p className="text-[9.5px] uppercase tracking-wider text-[#8A8A8A]">
                        Retorno bruto
                      </p>
                      <p className="mt-0.5 truncate text-[12px] font-semibold text-[#F5F5F5]">
                        {formatCurrency(k.venda_final)}
                      </p>
                    </div>
                    <div className="min-w-0">
                      <p className="text-[9.5px] uppercase tracking-wider text-[#8A8A8A]">
                        Retorno líquido
                      </p>
                      <p className="mt-0.5 truncate text-[12px] font-semibold text-[#4ADE80]">
                        {formatCurrency(k.lucro_revendedor)}
                      </p>
                    </div>
                  </div>
                </div>
                <Link
                  href={`/revenda/kits/${k.slug}`}
                  className="mt-3 inline-flex w-full items-center justify-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-2 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A]"
                >
                  Seleccionar kit
                  <ArrowRight className="h-3.5 w-3.5" />
                </Link>
              </div>
            ))}
          </div>
          {termoLimpo && kitsEncontrados.length > kitsVisiveis.length && (
            <p className="mt-2 text-[11px] text-[#6F6F6F]">
              A mostrar {kitsVisiveis.length} de {kitsEncontrados.length} kits. Refine a pesquisa.
            </p>
          )}
        </div>
      )}

      {/* ------------------------------------------------------ PRODUTOS */}
      {produtosVisiveis.length > 0 && (
        <div>
          <h3 className="mb-3 flex items-center gap-2 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
            Produtos individuais
            <span className="rounded-full border border-[#333] px-2 py-0.5 text-[10px] text-[#A3A3A3]">
              {produtosEncontrados.length}
            </span>
          </h3>
          <ul className="space-y-2">
            {produtosVisiveis.map((p) => {
              const ja = carrinho[p.product_id] ?? 0;
              const stock = p.stock ?? 0;
              return (
                <li
                  key={p.product_id}
                  className="flex items-center gap-3 rounded-xl border border-[#262626] bg-[#141414] p-2.5"
                >
                  <FotoProduto
                    src={p.imagem}
                    alt={p.nome}
                    raio="md"
                    respiro="curto"
                    className="h-14 w-14 shrink-0"
                    vazio={
                      <span className="text-[10px] tracking-[0.25em] text-[#D4A017]/35">INUKA</span>
                    }
                  />
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-[13px] font-medium text-[#F5F5F5]">{p.nome}</p>
                    <p className="truncate text-[10.5px] text-[#7A7A7A]">
                      {p.sku ?? "sem SKU"}
                      {p.categoria ? ` · ${p.categoria}` : ""}
                    </p>
                    <p className="mt-0.5 flex flex-wrap items-center gap-x-3 text-[11px]">
                      <span className="text-[#D4A017]">
                        Grosso {formatCurrency(p.preco_grosso)}
                      </span>
                      <span className="text-[#7A7A7A]">
                        Mínimo venda {formatCurrency(p.preco_loja)}
                      </span>
                      <span
                        className={stock > 0 ? "text-[#4ADE80]" : "text-[#F87171]"}
                      >
                        {stock > 0 ? `${stock} disponíveis` : "Esgotado"}
                      </span>
                    </p>
                  </div>
                  {ja > 0 && (
                    <span className="shrink-0 rounded-full border border-[#2F6B45] bg-[#0F2A18] px-2 py-0.5 text-[10px] font-medium text-[#86EFAC]">
                      {ja}×
                    </span>
                  )}
                  <button
                    type="button"
                    onClick={() => onAdicionar(p)}
                    disabled={stock <= 0}
                    aria-label={`Adicionar ${p.nome} ao pedido`}
                    className="inline-flex shrink-0 items-center gap-1 rounded-lg border border-[#D4A017]/50 bg-[#D4A017]/10 px-3 py-2 text-[11px] font-medium text-[#D4A017] transition hover:bg-[#D4A017] hover:text-[#111111] disabled:cursor-not-allowed disabled:opacity-40"
                  >
                    <Plus className="h-3 w-3" />
                    Adicionar
                  </button>
                </li>
              );
            })}
          </ul>
          {termoLimpo && produtosEncontrados.length > produtosVisiveis.length && (
            <p className="mt-2 text-[11px] text-[#6F6F6F]">
              A mostrar {produtosVisiveis.length} de {produtosEncontrados.length} produtos. Refine
              a pesquisa.
            </p>
          )}
        </div>
      )}
    </section>
  );
}
