"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { BadgeCheck, Loader2, RotateCcw, X } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { mensagemDeErro } from "@/lib/erros";
import type { EstadoVenda } from "@/lib/vendas";

/**
 * As acções da gestão sobre uma venda, a partir do histórico.
 *
 * Só é montado para quem é gestor: `validar_venda`,
 * `confirmar_pagamento_venda` e `reabrir_pagamento_venda` recusam com 42501
 * quem não for, e a política `sales_update_manager` fecha a tabela ao resto.
 * Esconder o botão não é a regra — é só não mostrar uma porta que a base vai
 * fechar.
 *
 * Validar e confirmar são actos diferentes: o primeiro aceita o registo (e a
 * venda passa a contar), o segundo declara que os valores entraram.
 *
 * Depois de gravar, `router.refresh()` volta a pedir a página ao servidor: é
 * assim que os totais do topo sobem e descem sem um segundo pedido à mão.
 */
export default function AcoesVenda({
  id,
  referencia,
  estado,
  anulada,
}: {
  id: string;
  referencia: string;
  estado: EstadoVenda;
  anulada: boolean;
}) {
  const router = useRouter();
  const [ocupada, setOcupada] = useState(false);
  const [erro, setErro] = useState("");
  const [aRejeitar, setARejeitar] = useState(false);
  const [motivo, setMotivo] = useState("");

  if (anulada) return null;

  async function correr(
    nome: string,
    args: Record<string, unknown>,
    ficheiro: string
  ) {
    setErro("");
    setOcupada(true);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc(nome, args);
    setOcupada(false);

    if (error) {
      setErro(mensagemDeErro(error, ficheiro));
      return false;
    }
    router.refresh();
    return true;
  }

  const validar = () =>
    correr("validar_venda", { p_venda: id, p_decisao: "validada", p_motivo: null },
      "supabase/migrations/0042_validacao_das_vendas.sql");

  const rejeitar = async () => {
    if (!motivo.trim()) {
      setErro("Escreva o motivo da rejeição.");
      return;
    }
    const ok = await correr(
      "validar_venda",
      { p_venda: id, p_decisao: "rejeitada", p_motivo: motivo.trim() },
      "supabase/migrations/0042_validacao_das_vendas.sql"
    );
    if (ok) {
      setARejeitar(false);
      setMotivo("");
    }
  };

  const confirmar = () =>
    correr("confirmar_pagamento_venda", { p_venda: id },
      "supabase/migrations/0042_validacao_das_vendas.sql");

  const reabrir = () => {
    if (
      !window.confirm(
        `Reabrir o pagamento de ${referencia}? O valor volta a «pendente de pagamento» e a comissão deixa de estar confirmada.`
      )
    ) {
      return;
    }
    void correr(
      "reabrir_pagamento_venda",
      { p_venda: id, p_motivo: "Reaberto no histórico de vendas" },
      "supabase/migrations/0042_validacao_das_vendas.sql"
    );
  };

  return (
    <div className="mt-3 border-t border-[#232323] pt-3">
      <div className="flex flex-wrap items-center gap-2">
        {estado === "pendente_validacao" && (
          <>
            <button
              type="button"
              onClick={validar}
              disabled={ocupada}
              className="flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[11px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
            >
              {ocupada ? <Loader2 className="h-3 w-3 animate-spin" /> : <BadgeCheck className="h-3 w-3" />}
              {ocupada ? "A validar…" : "Validar"}
            </button>
            <button
              type="button"
              onClick={() => setARejeitar((v) => !v)}
              disabled={ocupada}
              className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#F87171]/60 hover:text-[#F87171] disabled:opacity-40"
            >
              <X className="h-3 w-3" />
              Rejeitar
            </button>
          </>
        )}

        {(estado === "validada" || estado === "pendente_pagamento") && (
          <button
            type="button"
            onClick={confirmar}
            disabled={ocupada}
            className="flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[11px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
          >
            {ocupada ? <Loader2 className="h-3 w-3 animate-spin" /> : <BadgeCheck className="h-3 w-3" />}
            {ocupada ? "A confirmar…" : "Confirmar pagamento"}
          </button>
        )}

        {estado === "pago" && (
          <button
            type="button"
            onClick={reabrir}
            disabled={ocupada}
            className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#F87171]/60 hover:text-[#F87171] disabled:opacity-40"
          >
            {ocupada ? <Loader2 className="h-3 w-3 animate-spin" /> : <RotateCcw className="h-3 w-3" />}
            Reabrir pagamento
          </button>
        )}

        <span className="text-[10px] text-[#4A4A4A]">
          {estado === "pendente_validacao"
            ? "Validar aceita o registo e a venda passa a contar. Rejeitar devolve o stock."
            : estado === "pago"
              ? "Devolve a venda a «pendente de pagamento». Se a comissão já foi paga, a base recusa."
              : "Confirma que os valores entraram. A comissão passa a confirmada."}
        </span>
      </div>

      {aRejeitar && estado === "pendente_validacao" && (
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <input
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
            placeholder="Motivo da rejeição (obrigatório, fica no histórico)"
            className="min-w-0 flex-1 rounded-lg border border-[#262626] bg-[#141414] px-3 py-1.5 text-[11px] text-[#E5E5E5] placeholder:text-[#525252] focus:border-[#F87171]/60 focus:outline-none"
          />
          <button
            type="button"
            onClick={rejeitar}
            disabled={ocupada}
            className="rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-1.5 text-[11px] text-[#F87171] transition hover:bg-[#3A1616] disabled:opacity-50"
          >
            Confirmar rejeição
          </button>
        </div>
      )}

      {erro && (
        <p className="mt-2 rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-2 text-[11px] text-[#F87171]">
          {erro}
        </p>
      )}
    </div>
  );
}
