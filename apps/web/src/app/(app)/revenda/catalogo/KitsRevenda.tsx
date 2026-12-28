"use client";

import Link from "next/link";
import { ArrowRight, Check, Crown, Package, TrendingUp } from "lucide-react";
import FotoProduto from "@/components/produto/FotoProduto";
import { formatCurrency } from "@/lib/utils";
import type { KitRevenda } from "@/lib/kits-revenda";

/**
 * PRIMEIRA SECÇÃO DO CATÁLOGO DO REVENDEDOR — KITS INUKA BUSINESS PARTNERS 2027.
 *
 * Vem antes de todos os produtos individuais, pela ordem oficial (SMALL →
 * MEDIUM → LARGE → JUNIOR ONLINE → SENIOR ONLINE). Mostra apenas o que o
 * revendedor precisa de decidir: composição, unidades, quanto investe, quanto
 * pode faturar e o lucro potencial. Os custos internos da INUKA nunca chegam
 * a este ecrã — a RPC `revenda_kits_catalogo` não os devolve.
 */
export default function KitsRevenda({ kits }: { kits: KitRevenda[] }) {
  if (kits.length === 0) return null;

  return (
    <section aria-labelledby="kits-revenda-titulo" className="mb-10">
      <div className="mb-5 flex flex-wrap items-end justify-between gap-3">
        <div>
          <p className="text-[10px] font-semibold uppercase tracking-[0.22em] text-[#D4A017]">
            INUKA Business Partners 2027
          </p>
          <h2
            id="kits-revenda-titulo"
            className="mt-1 text-2xl font-light text-[#F5F5F5] sm:text-3xl"
          >
            KITS DE REVENDA INUKA 2027
          </h2>
          <p className="mt-1 max-w-2xl text-sm leading-relaxed text-[#A3A3A3]">
            Comece pelo seu nível: escolha o kit, escolha as referências reais dentro de cada
            categoria e veja exactamente quanto investe e quanto pode ganhar.
          </p>
        </div>
      </div>

      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        {kits.map((kit) => (
          <article
            key={kit.id}
            className="flex min-w-0 flex-col overflow-hidden rounded-2xl border border-[#D4A017]/35 bg-gradient-to-b from-[#1A1710] via-[#161513] to-[#131313] shadow-[0_18px_40px_-24px_rgba(212,160,23,0.55)]"
          >
            {/* Faixa de topo: ordem, nível e unidades */}
            <div className="flex items-center justify-between gap-2 border-b border-[#D4A017]/20 bg-[#D4A017]/[0.07] px-4 py-2.5">
              <span className="inline-flex items-center gap-1.5 text-[10px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
                <Crown className="h-3.5 w-3.5" />
                {kit.nivel}
              </span>
              <span className="rounded-full border border-[#D4A017]/40 bg-[#111111]/60 px-2.5 py-0.5 text-[11px] font-semibold text-[#FFD76A]">
                {kit.total_unidades} {kit.total_unidades === 1 ? "unidade" : "unidades"}
              </span>
            </div>

            <div className="flex flex-1 flex-col p-4 sm:p-5">
              <h3 className="text-lg font-bold leading-tight tracking-wide text-[#F5F5F5] sm:text-xl">
                {kit.nome}
              </h3>

              {/* Montra: fotografias reais das categorias do kit */}
              <div className="mt-3 flex items-center gap-2">
                {kit.imagens.slice(0, 3).map((url, i) => (
                  <FotoProduto
                    key={`${kit.id}-img-${i}`}
                    src={url}
                    alt={`${kit.nome} — produto ${i + 1}`}
                    raio="md"
                    respiro="curto"
                    className="h-16 w-16 shrink-0 sm:h-[72px] sm:w-[72px]"
                    vazio={<Package className="h-4 w-4 text-[#B8B8B8]" />}
                  />
                ))}
                {kit.imagens.length === 0 && (
                  <div className="grid h-16 w-16 place-items-center rounded-xl border border-dashed border-[#3A3320] bg-[#111] text-[#D4A017]/60">
                    <Package className="h-5 w-5" />
                  </div>
                )}
                {kit.imagens.length > 3 && (
                  <span className="text-[11px] text-[#8A8A8A]">+{kit.imagens.length - 3}</span>
                )}
              </div>

              {/* Composição resumida */}
              <ul className="mt-4 space-y-1.5">
                {kit.componentes.map((c) => (
                  <li
                    key={c.categoria}
                    className="flex items-center justify-between gap-2 text-[13px] text-[#D6D6D6]"
                  >
                    <span className="flex min-w-0 items-center gap-1.5">
                      <Check className="h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
                      <span className="truncate">{c.rotulo_plural}</span>
                    </span>
                    <span className="shrink-0 font-semibold text-[#F5F5F5]">
                      {c.quantidade}×
                    </span>
                  </li>
                ))}
              </ul>

              {/* Valores oficiais */}
              <div className="mt-4 rounded-xl border border-[#2E2A1C] bg-[#101010]/80 p-3.5">
                <p className="text-[10px] font-semibold uppercase tracking-[0.16em] text-[#9C8A5E]">
                  Investimento do revendedor
                </p>
                <p className="mt-1 text-2xl font-bold leading-none text-[#E8C766]">
                  {formatCurrency(kit.preco_revendedor)}
                </p>

                <div className="mt-3 grid grid-cols-2 gap-2 border-t border-[#242424] pt-3">
                  <div className="min-w-0">
                    <p className="text-[10px] uppercase tracking-[0.12em] text-[#8A8A8A]">
                      Venda final potencial
                    </p>
                    <p className="mt-0.5 text-sm font-semibold text-[#F5F5F5]">
                      {formatCurrency(kit.venda_final)}
                    </p>
                  </div>
                  <div className="min-w-0">
                    <p className="flex items-center gap-1 text-[10px] uppercase tracking-[0.12em] text-[#8A8A8A]">
                      <TrendingUp className="h-3 w-3 text-[#4ADE80]" />
                      Lucro potencial
                    </p>
                    <p className="mt-0.5 text-sm font-semibold text-[#4ADE80]">
                      {formatCurrency(kit.lucro_revendedor)}
                    </p>
                  </div>
                  <div className="col-span-2 flex items-center justify-between gap-2 border-t border-[#242424] pt-2.5">
                    <span className="text-[10px] uppercase tracking-[0.12em] text-[#8A8A8A]">
                      ROI potencial
                    </span>
                    <span className="text-sm font-bold text-[#E8C766]">
                      {kit.margem_revendedor_pct.toLocaleString("pt-PT", {
                        minimumFractionDigits: 1,
                        maximumFractionDigits: 1,
                      })}
                      %
                    </span>
                  </div>
                </div>
                <p className="mt-2 text-[11px] leading-relaxed text-[#6F6F6F]">
                  ROI = lucro potencial ÷ investimento. Retorno potencial de{" "}
                  {kit.margem_revendedor_pct.toLocaleString("pt-PT", {
                    minimumFractionDigits: 1,
                    maximumFractionDigits: 1,
                  })}
                  % sobre o investimento.
                </p>
              </div>

              {!kit.stock_ok && (
                <p className="mt-3 rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-2 text-[11px] leading-relaxed text-[#F87171]">
                  De momento o stock não chega para montar este kit. Abra para ver o que falta.
                </p>
              )}

              <Link
                href={`/revenda/kits/${kit.slug}`}
                className="mt-4 inline-flex w-full items-center justify-center gap-2 rounded-xl bg-[#D4A017] px-4 py-3 text-sm font-bold uppercase tracking-wide text-[#111111] transition hover:bg-[#FFD76A]"
              >
                Seleccionar kit
                <ArrowRight className="h-4 w-4" />
              </Link>
            </div>
          </article>
        ))}
      </div>

      <div className="mt-6 flex items-center gap-3">
        <span className="h-px flex-1 bg-[#2A2A2A]" />
        <span className="text-[10px] font-semibold uppercase tracking-[0.22em] text-[#6F6F6F]">
          Produtos individuais
        </span>
        <span className="h-px flex-1 bg-[#2A2A2A]" />
      </div>
    </section>
  );
}
