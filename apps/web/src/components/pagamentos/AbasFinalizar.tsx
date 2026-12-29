"use client";

import { CreditCard, Search, Truck } from "lucide-react";

export type AbaFinalizar = "entrega" | "pagamento" | "pesquisa";

const ABAS = [
  { id: "entrega", rotulo: "Entrega", Icon: Truck },
  { id: "pagamento", rotulo: "Pagamento", Icon: CreditCard },
  { id: "pesquisa", rotulo: "Pesquisa", Icon: Search },
] as const;

/** Abas do painel «Finalizar» — mesma experiência para cliente e revendedor. */
export default function AbasFinalizar({
  aba,
  onChange,
}: {
  aba: AbaFinalizar;
  onChange: (aba: AbaFinalizar) => void;
}) {
  return (
    <div
      role="tablist"
      aria-label="Opções de finalização"
      className="mb-4 grid grid-cols-3 gap-1 rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-1"
    >
      {ABAS.map(({ id, rotulo, Icon }) => {
        const activo = aba === id;
        return (
          <button
            key={id}
            type="button"
            role="tab"
            aria-selected={activo}
            onClick={() => onChange(id)}
            className={`inline-flex items-center justify-center gap-1.5 rounded-md px-2 py-2 text-[11px] font-medium transition sm:text-xs ${
              activo
                ? "bg-[#D4A017] text-[#111111]"
                : "text-[#A3A3A3] hover:bg-[#1C1C1C] hover:text-[#F5F5F5]"
            }`}
          >
            <Icon className="h-3.5 w-3.5 shrink-0" />
            <span>{rotulo}</span>
          </button>
        );
      })}
    </div>
  );
}
