"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { BadgeCheck, Loader2, RotateCcw } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { mensagemDeErro } from "@/lib/erros";

/**
 * Confirmar ou reabrir o pagamento de uma venda, a partir do histórico.
 *
 * Só é montado para quem é gestor: `confirmar_pagamento_venda()` recusa com
 * 42501 quem não for, e a política `sales_update_manager` fecha a tabela ao
 * resto. Esconder o botão não é a regra — é só não mostrar uma porta que a base
 * vai fechar.
 *
 * Depois de gravar, `router.refresh()` volta a pedir a página ao servidor: é
 * assim que os três totais do topo (por confirmar, confirmado, volume) sobem e
 * descem sem um segundo pedido à mão.
 */
export default function AcoesVenda({
  id,
  referencia,
  paga,
  anulada,
}: {
  id: string;
  referencia: string;
  paga: boolean;
  anulada: boolean;
}) {
  const router = useRouter();
  const [ocupada, setOcupada] = useState(false);
  const [erro, setErro] = useState("");

  if (anulada) return null;

  async function confirmar() {
    setErro("");
    setOcupada(true);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc("confirmar_pagamento_venda", { p_venda: id });
    setOcupada(false);

    if (error) {
      setErro(mensagemDeErro(error, "supabase/migrations/0034_situacao_da_venda.sql"));
      return;
    }
    router.refresh();
  }

  async function reabrir() {
    if (
      !window.confirm(
        `Reabrir o pagamento de ${referencia}? O valor volta a «pendente» e a comissão deixa de estar confirmada.`
      )
    ) {
      return;
    }

    setErro("");
    setOcupada(true);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc("reabrir_pagamento_venda", {
      p_venda: id,
      p_motivo: "Reaberto no histórico de vendas",
    });
    setOcupada(false);

    if (error) {
      setErro(mensagemDeErro(error, "supabase/migrations/0034_situacao_da_venda.sql"));
      return;
    }
    router.refresh();
  }

  return (
    <div className="mt-3 border-t border-[#232323] pt-3">
      <div className="flex flex-wrap items-center gap-2">
        {paga ? (
          <button
            type="button"
            onClick={reabrir}
            disabled={ocupada}
            className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#F87171]/60 hover:text-[#F87171] disabled:opacity-40"
          >
            {ocupada ? <Loader2 className="h-3 w-3 animate-spin" /> : <RotateCcw className="h-3 w-3" />}
            Reabrir pagamento
          </button>
        ) : (
          <button
            type="button"
            onClick={confirmar}
            disabled={ocupada}
            className="flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[11px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
          >
            {ocupada ? <Loader2 className="h-3 w-3 animate-spin" /> : <BadgeCheck className="h-3 w-3" />}
            {ocupada ? "A confirmar…" : "Marcar como pago"}
          </button>
        )}

        <span className="text-[10px] text-[#4A4A4A]">
          {paga
            ? "Devolve a venda a «pendente». Se a comissão já foi paga, a base recusa."
            : "Confirma que o cliente pagou. A comissão passa a confirmada."}
        </span>
      </div>

      {erro && (
        <p className="mt-2 rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-2 text-[11px] text-[#F87171]">
          {erro}
        </p>
      )}
    </div>
  );
}
