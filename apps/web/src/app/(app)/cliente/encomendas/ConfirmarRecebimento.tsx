"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { PackageCheck } from "lucide-react";
import { confirmarRecebimentoEncomenda } from "@/lib/api";

/**
 * «CONFIRMO QUE RECEBI O PEDIDO» (0052).
 *
 * Só aparece quando a encomenda já está CONCLUÍDA. É opcional: não altera o
 * estado nem bloqueia a conclusão — fica registado como comprovativo de
 * recebimento (data/hora, autor e linha no histórico).
 */
export default function ConfirmarRecebimento({
  orderId,
  confirmadoEm,
}: {
  orderId: string;
  confirmadoEm?: string | null;
}) {
  const router = useRouter();
  const [aConfirmar, setAConfirmar] = useState(false);
  const [erro, setErro] = useState("");

  if (confirmadoEm) {
    return (
      <div className="mt-3 flex flex-wrap items-center gap-2 border-t border-[#262626] pt-3">
        <span className="inline-flex items-center gap-2 rounded-lg border border-green-800/60 bg-green-950/40 px-3 py-1.5 text-xs font-medium text-green-200">
          <PackageCheck className="h-3.5 w-3.5" />
          Recebimento confirmado
        </span>
        <span className="text-[11px] text-[#6F6F6F]">
          em {new Date(confirmadoEm).toLocaleString("pt-PT")}
        </span>
      </div>
    );
  }

  async function confirmar() {
    const certo = window.confirm(
      "Confirma que recebeu o pedido? Esta confirmação fica registada como comprovativo de recebimento e não pode ser anulada."
    );
    if (!certo) return;

    setErro("");
    setAConfirmar(true);
    try {
      await confirmarRecebimentoEncomenda(orderId);
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível confirmar o recebimento.");
    } finally {
      setAConfirmar(false);
    }
  }

  return (
    <div className="mt-3 border-t border-[#262626] pt-3">
      <div className="flex flex-wrap items-center gap-3">
        <button
          onClick={confirmar}
          disabled={aConfirmar}
          className="inline-flex items-center gap-2 rounded-lg bg-[#D4A017] px-4 py-2 text-xs font-semibold tracking-wide text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
        >
          <PackageCheck className="h-3.5 w-3.5" />
          {aConfirmar ? "A confirmar…" : "CONFIRMO QUE RECEBI O PEDIDO"}
        </button>
        <span className="text-[11px] text-[#6F6F6F]">
          Opcional — serve apenas como comprovativo de recebimento.
        </span>
      </div>
      {erro && <p className="mt-2 text-[11px] text-[#F87171]">{erro}</p>}
    </div>
  );
}
