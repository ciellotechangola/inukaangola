"use client";

import { useEffect, useMemo, useState } from "react";
import { Info, MapPin, Store } from "lucide-react";
import {
  MENSAGEM_SEM_LOJA_LEVANTAMENTO,
  lojasParaLevantamento,
  type ResultadoLojasLevantamento,
} from "@/lib/api";
import type { Provincia } from "@/lib/provincias";

interface Props {
  provincias: Provincia[];
  provinciaId: string;
  onProvincia: (id: string) => void;
  itens: { product_id: string; quantity: number }[];
  lojaId: string;
  onLoja: (id: string) => void;
  /** Informa o checkout se existe loja válida na província escolhida. */
  onDisponivel?: (disponivel: boolean) => void;
  /** Base ainda sem 0056: o checkout mantém a retirada antiga (sem loja). */
  onModoLegado?: (legado: boolean) => void;
}

/**
 * Escolha da loja de retirada (0056).
 *
 * O cliente escolhe a província (a sua por omissão) e só vê lojas registadas,
 * validadas, activas e com stock para TODOS os itens do carrinho — a lista vem
 * de `lojas_para_levantamento()`, nunca do browser. Sem loja disponível mostra
 * a mensagem oficial e o checkout fica bloqueado nessa modalidade.
 */
export default function SeletorLojaLevantamento({
  provincias,
  provinciaId,
  onProvincia,
  itens,
  lojaId,
  onLoja,
  onDisponivel,
  onModoLegado,
}: Props) {
  const [resultado, setResultado] = useState<ResultadoLojasLevantamento | null>(null);
  const [carregando, setCarregando] = useState(false);
  const [erro, setErro] = useState("");

  const chaveItens = useMemo(() => JSON.stringify(itens), [itens]);

  useEffect(() => {
    let vivo = true;
    if (!provinciaId) {
      setResultado(null);
      setErro("");
      onModoLegado?.(false);
      onDisponivel?.(false);
      return;
    }
    onModoLegado?.(false);
    setCarregando(true);
    setErro("");
    const lista = JSON.parse(chaveItens) as { product_id: string; quantity: number }[];
    void lojasParaLevantamento(provinciaId, lista)
      .then((r) => {
        if (!vivo) return;
        setResultado(r);
        onDisponivel?.(!!r.disponivel);
        const ids = (r.lojas ?? []).map((l) => l.id);
        if (!lojaId || !ids.includes(lojaId)) {
          onLoja(ids[0] ?? "");
        }
      })
      .catch((e) => {
        if (!vivo) return;
        const msg = e instanceof Error ? e.message : "";
        // Compatibilidade: numa base que ainda não tenha a 0056 a função não
        // existe (PGRST202). O checkout antigo continua a funcionar; com a
        // migração aplicada esta via nunca é usada.
        if (/PGRST202|Could not find the function|lojas_para_levantamento/i.test(msg)) {
          setResultado(null);
          onModoLegado?.(true);
          onDisponivel?.(true);
          onLoja("");
          return;
        }
        setResultado(null);
        onModoLegado?.(false);
        onDisponivel?.(false);
        setErro(msg || "Não foi possível consultar as lojas.");
      })
      .finally(() => {
        if (vivo) setCarregando(false);
      });
    return () => {
      vivo = false;
    };
    // `onLoja` é estável o suficiente; a chave dos itens evita reconsultas.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [provinciaId, chaveItens]);

  const lojas = resultado?.lojas ?? [];
  const semLoja = !!resultado && !resultado.disponivel;

  return (
    <div className="mb-3 space-y-2">
      <label className="block text-[11px] uppercase tracking-wider text-[#8A8A8A]">
        Província de retirada
        <div className="relative mt-1">
          <MapPin className="pointer-events-none absolute left-2.5 top-2.5 h-3.5 w-3.5 text-[#D4A017]" />
          <select
            value={provinciaId}
            onChange={(e) => onProvincia(e.target.value)}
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

      {!provinciaId ? (
        <p className="rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-2.5 text-[11px] text-[#8A8A8A]">
          Escolha a província para consultar as lojas autorizadas para levantamento.
        </p>
      ) : carregando ? (
        <p className="text-[11px] text-[#8A8A8A]">A consultar lojas autorizadas…</p>
      ) : erro ? (
        <p className="rounded-lg bg-red-950/40 px-3 py-2 text-[11px] text-red-200">{erro}</p>
      ) : semLoja ? (
        <p className="flex items-start gap-2 rounded-lg border border-[#4A3F1F] bg-[#241E0E] p-2.5 text-[11px] leading-relaxed text-[#D4A017]">
          <Info className="mt-0.5 h-3.5 w-3.5 shrink-0" />
          {resultado?.mensagem ?? MENSAGEM_SEM_LOJA_LEVANTAMENTO}
        </p>
      ) : lojas.length > 0 ? (
        <div className="space-y-2">
          <p className="text-[11px] text-[#8A8A8A]">
            {lojas.length === 1 ? "1 loja autorizada" : `${lojas.length} lojas autorizadas`} em{" "}
            {resultado?.provincia ?? "—"} com stock nacional para este carrinho:
          </p>
          {lojas.map((l) => {
            const escolhida = lojaId === l.id;
            return (
              <label
                key={l.id}
                className={`flex cursor-pointer items-start gap-2.5 rounded-lg border p-2.5 text-sm transition ${
                  escolhida
                    ? "border-[#D4A017]/60 bg-[#D4A017]/5"
                    : "border-[#333] hover:border-[#4A4A4A]"
                }`}
              >
                <input
                  type="radio"
                  name="loja-levantamento"
                  checked={escolhida}
                  onChange={() => onLoja(l.id)}
                  className="mt-1 accent-[#D4A017]"
                />
                <Store className="mt-0.5 h-4 w-4 shrink-0 text-[#D4A017]" />
                <span className="min-w-0 flex-1">
                  <span className="block text-[12.5px] font-medium text-[#F5F5F5]">
                    {l.nome}{" "}
                    <span className="font-mono text-[10px] text-[#6F6F6F]">{l.codigo}</span>
                  </span>
                  <span className="block text-[11px] leading-relaxed text-[#8A8A8A]">
                    {[l.municipio, l.endereco].filter(Boolean).join(" · ") || l.provincia}
                    {l.telefone ? ` · ${l.telefone}` : ""}
                  </span>
                  {l.responsavel_nome && (
                    <span className="block text-[10.5px] text-[#6F6F6F]">
                      Responsável: {l.responsavel_nome}
                      {l.responsavel_contacto ? ` · ${l.responsavel_contacto}` : ""}
                    </span>
                  )}
                </span>
              </label>
            );
          })}
        </div>
      ) : null}
    </div>
  );
}
