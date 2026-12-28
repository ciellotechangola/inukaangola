"use client";

import { useEffect, useState } from "react";
import { FlaskConical, Trash2 } from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import {
  lerEncomendasSimuladas,
  limparEncomendasSimuladas,
  type EncomendaSimulada,
} from "@/lib/simulacao-store";

/**
 * Encomendas fictícias criadas durante a simulação de perfil.
 *
 * Vivem no localStorage do dispositivo (nunca na base) e aparecem na lista
 * «As minhas encomendas» do perfil simulado, para o gestor ver o resultado do
 * checkout sem confundir com encomendas reais.
 */
export default function EncomendasSimuladas({
  tipoConta,
}: {
  tipoConta?: "cliente" | "revendedor";
}) {
  const [lista, setLista] = useState<EncomendaSimulada[]>([]);

  useEffect(() => {
    const ler = () => {
      const todas = lerEncomendasSimuladas();
      setLista(tipoConta ? todas.filter((e) => e.tipo_conta === tipoConta) : todas);
    };
    ler();
    window.addEventListener("inuka:simulacao:encomendas", ler);
    window.addEventListener("storage", ler);
    return () => {
      window.removeEventListener("inuka:simulacao:encomendas", ler);
      window.removeEventListener("storage", ler);
    };
  }, [tipoConta]);

  if (lista.length === 0) return null;

  return (
    <section className="mb-8 rounded-xl border border-[#D4A017]/40 bg-[#17150D] p-4 sm:p-5">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h2 className="inline-flex items-center gap-2 text-xs font-semibold uppercase tracking-wider text-[#FFD76A]">
          <FlaskConical className="h-3.5 w-3.5 text-[#D4A017]" />
          Encomendas fictícias da simulação ({lista.length})
        </h2>
        <button
          type="button"
          onClick={() => {
            limparEncomendasSimuladas();
            setLista([]);
          }}
          className="inline-flex items-center gap-1 rounded-lg border border-[#4A3F1A] px-2.5 py-1 text-[11px] text-[#C9B36B] transition hover:border-[#D4A017] hover:text-[#FFD76A]"
        >
          <Trash2 className="h-3 w-3" />
          Apagar encomendas fictícias
        </button>
      </div>

      <div className="space-y-3">
        {lista.map((e) => (
          <article key={e.id} className="rounded-lg border border-[#2E2A1A] bg-[#111111] p-3 sm:p-4">
            <div className="flex flex-wrap items-start justify-between gap-2">
              <div>
                <p className="font-mono text-sm tracking-wider text-[#D4A017]">
                  {e.tracking_code}
                </p>
                <p className="mt-0.5 text-[11px] text-[#6F6F6F]">
                  Ref. interna {e.reference} ·{" "}
                  {new Date(e.created_at).toLocaleString("pt-PT")}
                </p>
              </div>
              <span className="rounded-full border border-[#D4A017]/50 bg-[#D4A017]/10 px-2.5 py-0.5 text-[10px] font-semibold uppercase text-[#FFD76A]">
                Simulação · fictícia
              </span>
            </div>

            <div className="mt-2 flex flex-wrap items-center gap-2 text-[11px] text-[#A3A3A3]">
              <span>
                {e.delivery_method === "pickup" ? "Retirada na loja" : "Entrega ao domicílio"}
              </span>
              {e.tipo_conta === "revendedor" && (
                <span className="rounded-full border border-[#D4A017]/40 px-2 py-0.5 text-[10px] text-[#D4A017]">
                  REVENDEDOR
                </span>
              )}
              {e.kit_nome && (
                <span className="rounded-full border border-[#D4A017]/60 bg-[#D4A017]/15 px-2 py-0.5 text-[10px] font-semibold text-[#FFD76A]">
                  Kit de revenda · {e.kit_nome}
                </span>
              )}
            </div>

            <ul className="mt-3 space-y-1 border-t border-[#222] pt-2 text-xs">
              {e.items.map((item, i) => (
                <li key={`${item.product_id}-${i}`} className="flex justify-between gap-3">
                  <span className="min-w-0 truncate text-[#D4D4D4]">
                    {item.quantity}× {item.nome}
                  </span>
                  <span className="shrink-0 text-[#8A8A8A]">
                    {formatCurrency(Number(item.total_price) || 0)}
                  </span>
                </li>
              ))}
            </ul>

            <p className="mt-3 flex items-baseline justify-between border-t border-[#222] pt-2 text-sm">
              <span className="text-[#8A8A8A]">Total fictício</span>
              <span className="font-medium text-[#FFD76A]">{formatCurrency(Number(e.total) || 0)}</span>
            </p>
            <p className="mt-1 text-[10px] text-[#6F6F6F]">
              Nenhum valor foi cobrado, nenhum stock foi reservado e nenhuma notificação real foi
              enviada.
            </p>
          </article>
        ))}
      </div>
    </section>
  );
}
