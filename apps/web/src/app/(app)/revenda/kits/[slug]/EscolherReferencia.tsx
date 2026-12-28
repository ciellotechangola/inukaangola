"use client";

import { useEffect, useMemo, useState } from "react";
import { AlertTriangle, Check, Package, RefreshCw, RotateCcw, X } from "lucide-react";
import FotoProduto from "@/components/produto/FotoProduto";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  normalizarReferenciasKit,
  type CategoriaKit,
  type ItemKitSelecionado,
  type ReferenciaKit,
} from "@/lib/kits-revenda";

export interface LinhaEmEscolha {
  linhaId: string;
  product_id: string;
  nome: string;
  quantidade: number;
  categoria_kit: CategoriaKit;
  original: ItemKitSelecionado;
}

interface Props {
  kitId: string;
  kitNome: string;
  linha: LinhaEmEscolha;
  /** Quantas unidades de cada produto já estão noutras linhas da mesma categoria. */
  ocupados: Record<string, number>;
  onEscolher: (ref: ReferenciaKit) => void;
  onFechar: () => void;
}

/**
 * Janela para substituir uma referência do kit por outra da mesma categoria.
 *
 * Só lista produtos reais, activos e com stock disponível — a mesma regra que
 * o servidor aplica na encomenda. A composição, as quantidades e o preço fixo
 * do kit não mudam: só a referência escolhida.
 */
export default function EscolherReferencia({
  kitId,
  kitNome,
  linha,
  ocupados,
  onEscolher,
  onFechar,
}: Props) {
  const [refs, setRefs] = useState<ReferenciaKit[] | null>(null);
  const [rotuloPlural, setRotuloPlural] = useState("");
  const [erro, setErro] = useState("");

  useEffect(() => {
    let vivo = true;
    void (async () => {
      try {
        const supabase = createClientBrowser();
        const { data, error } = await supabase.rpc("revenda_kit_referencias", {
          p_kit_id: kitId,
          p_categoria: linha.categoria_kit,
        });
        if (!vivo) return;
        if (error) {
          if (error.code === "PGRST202" || /Could not find the function/i.test(error.message)) {
            setErro(
              "A escolha de referências ainda não está activa nesta base. Peça à gestão para aplicar o PATCH_CATALOGO_INTEGRADO.sql."
            );
          } else {
            setErro(error.message);
          }
          setRefs([]);
          return;
        }
        const lido = normalizarReferenciasKit(data);
        setRefs(lido?.itens ?? []);
        setRotuloPlural(lido?.rotulo_plural || linha.categoria_kit);
      } catch (e) {
        if (!vivo) return;
        setErro(e instanceof Error ? e.message : "Não foi possível carregar as referências.");
        setRefs([]);
      }
    })();
    return () => {
      vivo = false;
    };
  }, [kitId, linha.categoria_kit]);

  // Fechar com Escape e bloquear o scroll do fundo enquanto a janela está aberta.
  useEffect(() => {
    function tecla(e: KeyboardEvent) {
      if (e.key === "Escape") onFechar();
    }
    document.addEventListener("keydown", tecla);
    const anterior = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    return () => {
      document.removeEventListener("keydown", tecla);
      document.body.style.overflow = anterior;
    };
  }, [onFechar]);

  const original = linha.original;

  /** Quantas unidades desta referência ainda podem ser escolhidas nesta linha. */
  function capacidade(ref: ReferenciaKit): number {
    return Math.max(0, ref.stock - (ocupados[ref.product_id] ?? 0));
  }

  const refOriginal = useMemo(
    () => (refs ?? []).find((r) => r.product_id === original.product_id) ?? null,
    [refs, original.product_id]
  );
  const substituida = linha.product_id !== original.product_id;
  const podeVoltar = !!refOriginal && capacidade(refOriginal) >= linha.quantidade;

  return (
    <div
      className="fixed inset-0 z-[90] flex items-end justify-center bg-black/75 p-0 backdrop-blur-sm sm:items-center sm:p-4"
      role="presentation"
      onClick={(e) => {
        if (e.target === e.currentTarget) onFechar();
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="escolher-referencia-titulo"
        className="flex max-h-[88vh] w-full max-w-lg flex-col overflow-hidden rounded-t-2xl border border-[#D4A017]/35 bg-[#141414] shadow-[0_24px_60px_-20px_rgba(0,0,0,0.9)] sm:rounded-2xl"
      >
        <div className="flex items-start justify-between gap-3 border-b border-[#262626] px-4 py-3.5 sm:px-5">
          <div className="min-w-0">
            <p className="text-[10px] font-semibold uppercase tracking-[0.2em] text-[#D4A017]">
              {kitNome} · {linha.quantidade}×
            </p>
            <h2
              id="escolher-referencia-titulo"
              className="mt-0.5 text-base font-semibold text-[#F5F5F5]"
            >
              Escolher {rotuloPlural || linha.categoria_kit}
            </h2>
            <p className="mt-0.5 text-xs text-[#8A8A8A]">
              Só aparecem referências activas com stock disponível na mesma categoria.
            </p>
          </div>
          <button
            type="button"
            onClick={onFechar}
            aria-label="Fechar"
            className="grid h-8 w-8 shrink-0 place-items-center rounded-lg border border-[#2E2E2E] text-[#A3A3A3] transition hover:border-[#D4A017]/60 hover:text-[#D4A017]"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        {substituida && (
          <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[#2A2A2A] bg-[#17150D] px-4 py-2.5 sm:px-5">
            <p className="min-w-0 text-xs text-[#C9B37A]">
              Referência original: <strong className="text-[#FFD76A]">{original.nome}</strong>
            </p>
            <button
              type="button"
              disabled={!podeVoltar}
              onClick={() => refOriginal && onEscolher(refOriginal)}
              className="inline-flex items-center gap-1.5 rounded-lg border border-[#D4A017]/50 px-2.5 py-1 text-[11px] font-medium text-[#D4A017] transition hover:bg-[#D4A017] hover:text-[#111111] disabled:cursor-not-allowed disabled:opacity-40 disabled:hover:bg-transparent disabled:hover:text-[#D4A017]"
            >
              <RotateCcw className="h-3 w-3" />
              {podeVoltar ? "Voltar à original" : "Original sem stock"}
            </button>
          </div>
        )}

        <div className="min-h-0 flex-1 overflow-y-auto px-3 py-3 sm:px-4">
          {refs === null && (
            <div className="flex items-center justify-center gap-2 py-10 text-sm text-[#A3A3A3]">
              <RefreshCw className="h-4 w-4 animate-spin text-[#D4A017]" />
              A carregar referências…
            </div>
          )}

          {erro && (
            <div className="flex items-start gap-2 rounded-xl border border-[#4A2020] bg-[#2A1010] p-3 text-xs text-[#FCA5A5]">
              <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
              <span>{erro}</span>
            </div>
          )}

          {refs !== null && !erro && refs.length === 0 && (
            <p className="rounded-xl border border-[#2A2A2A] bg-[#1A1A1A] p-5 text-center text-sm text-[#8A8A8A]">
              Não há referências desta categoria com stock neste momento.
            </p>
          )}

          {refs !== null && refs.length > 0 && (
            <ul className="space-y-2">
              {refs.map((ref) => {
                const cap = capacidade(ref);
                const suficiente = cap >= linha.quantidade;
                const actual = ref.product_id === linha.product_id;
                const eOriginal = ref.product_id === original.product_id;
                return (
                  <li key={ref.product_id}>
                    <button
                      type="button"
                      disabled={!suficiente || actual}
                      onClick={() => onEscolher(ref)}
                      className={`flex w-full items-center gap-3 rounded-xl border p-2.5 text-left transition sm:p-3 ${
                        actual
                          ? "cursor-default border-[#D4A017] bg-[#1A1710]"
                          : suficiente
                            ? "cursor-pointer border-[#2A2A2A] bg-[#1A1A1A] hover:border-[#D4A017]/70 hover:bg-[#17150D]"
                            : "cursor-not-allowed border-[#222] bg-[#151515] opacity-55"
                      }`}
                    >
                      <FotoProduto
                        src={ref.imagem}
                        alt={ref.nome}
                        raio="md"
                        respiro="curto"
                        className="h-14 w-14 shrink-0"
                        vazio={<Package className="h-4 w-4 text-[#B8B8B8]" />}
                      />
                      <div className="min-w-0 flex-1">
                        <p className="text-sm font-medium leading-snug text-[#F5F5F5]">
                          {ref.nome}
                        </p>
                        <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
                          {ref.sku ?? "sem SKU"}
                          {ref.categoria ? ` · ${ref.categoria}` : ""}
                        </p>
                        <p
                          className={`mt-1 inline-flex items-center gap-1 text-[11px] font-medium ${
                            suficiente ? "text-[#4ADE80]" : "text-[#F87171]"
                          }`}
                        >
                          {suficiente
                            ? `${cap} ${cap === 1 ? "unidade disponível" : "unidades disponíveis"}`
                            : cap <= 0
                              ? "Sem stock suficiente"
                              : `Só ${cap} ${cap === 1 ? "unidade" : "unidades"} — precisa de ${linha.quantidade}`}
                        </p>
                      </div>
                      <div className="flex shrink-0 flex-col items-end gap-1">
                        {actual ? (
                          <span className="inline-flex items-center gap-1 rounded-full bg-[#D4A017] px-2 py-0.5 text-[10px] font-bold uppercase text-[#111111]">
                            <Check className="h-3 w-3" />
                            Actual
                          </span>
                        ) : (
                          suficiente && (
                            <span className="text-[11px] font-semibold text-[#D4A017]">
                              Escolher
                            </span>
                          )
                        )}
                        {eOriginal && !actual && (
                          <span className="text-[9px] uppercase tracking-wide text-[#6F6F6F]">
                            Original
                          </span>
                        )}
                      </div>
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </div>

        <p className="border-t border-[#262626] px-4 py-2.5 text-center text-[11px] text-[#6F6F6F] sm:px-5">
          O preço fixo do kit e o lucro potencial não mudam com a referência escolhida.
        </p>
      </div>
    </div>
  );
}
