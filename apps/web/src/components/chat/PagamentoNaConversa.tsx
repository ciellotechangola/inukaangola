"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { ArrowRight, Check, Copy, CreditCard, FileText } from "lucide-react";
import {
  CLASSE_FINANCEIRO,
  ROTULO_FINANCEIRO,
  dadosPagamento,
  type DadosPagamento,
} from "@/lib/api";
import { formatCurrency } from "@/lib/utils";
import type { ConversaPagamento } from "@/lib/chat";

interface Props {
  pagamento: ConversaPagamento;
  papel: string | null;
}

function Copiar({ valor, rotulo }: { valor: string; rotulo: string }) {
  const [feito, setFeito] = useState(false);

  async function copiar(e: React.MouseEvent) {
    e.preventDefault();
    e.stopPropagation();
    const limpo = valor.replace(/\s/g, "");
    let ok = false;
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(limpo);
        ok = true;
      }
    } catch {
      /* tenta o método clássico */
    }
    if (!ok) {
      try {
        const area = document.createElement("textarea");
        area.value = limpo;
        area.setAttribute("readonly", "");
        area.style.position = "fixed";
        area.style.opacity = "0";
        document.body.appendChild(area);
        area.select();
        area.setSelectionRange(0, limpo.length);
        ok = document.execCommand("copy");
        document.body.removeChild(area);
      } catch {
        ok = false;
      }
    }
    if (ok) {
      setFeito(true);
      setTimeout(() => setFeito(false), 1800);
    }
  }

  return (
    <button
      type="button"
      onClick={copiar}
      aria-label={`Copiar ${rotulo}`}
      className={`inline-flex min-h-9 shrink-0 items-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-[10.5px] font-medium transition ${
        feito
          ? "border-[#2F6B45] bg-[#0F2A18] text-[#86EFAC]"
          : "border-[#3A3A3A] text-[#C9C9C9] hover:border-[#D4A017] hover:text-[#D4A017]"
      }`}
    >
      <span aria-live="polite" className="inline-flex items-center gap-1.5">
        {feito ? <Check className="h-3 w-3" /> : <Copy className="h-3 w-3" />}
        {feito ? "Copiado" : "Copiar"}
      </span>
    </button>
  );
}

/**
 * Cartão de pagamento que fica **dentro da conversa gestor↔cliente** (pedido
 * do utilizador). O nome do cliente vem do perfil, não do texto da mensagem,
 * e o cartão é clicável: leva ao painel certo de cada lado.
 */
export default function PagamentoNaConversa({ pagamento, papel }: Props) {
  const [dados, setDados] = useState<DadosPagamento | null>(null);
  const gerente = papel === "manager";
  const destino = gerente
    ? `/gerente/encomendas?tipo=${pagamento.tipoConta}`
    : pagamento.tipoConta === "revendedor"
      ? "/revenda/encomendas"
      : "/cliente/encomendas";

  useEffect(() => {
    if (pagamento.paymentPolicy !== "pagamento_antecipado") return;
    void Promise.resolve().then(() => dadosPagamento().then(setDados).catch(() => {}));
  }, [pagamento.paymentPolicy]);

  return (
    <Link
      href={destino}
      className="mx-auto mb-5 block w-full max-w-xl rounded-2xl border border-[#2A2A2A] bg-[#141414] p-4 transition hover:border-[#D4A017]/60 sm:p-5"
      title="Abrir detalhe do pagamento"
    >
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h3 className="flex items-center gap-2 text-[14px] font-medium text-[#F5F5F5]">
            <CreditCard className="h-4 w-4 text-[#D4A017]" />
            Pagamento da encomenda
          </h3>
          <p className="mt-1 truncate text-[11px] text-[#8A8A8A]">
            Cliente: <span className="text-[#D4A017]">{pagamento.clienteNome}</span>
            {pagamento.clienteTelefone ? ` · ${pagamento.clienteTelefone}` : ""}
            {" · "}
            {pagamento.trackingCode ?? pagamento.reference}
          </p>
        </div>
        <span
          className={`shrink-0 rounded-full px-2.5 py-1 text-[9.5px] font-semibold ${
            CLASSE_FINANCEIRO[pagamento.financialStatus]
          }`}
        >
          {ROTULO_FINANCEIRO[pagamento.financialStatus]}
        </span>
      </div>

      <p className="mt-4 text-[26px] font-light leading-none text-[#F5F5F5]">
        {formatCurrency(pagamento.totalAmount)}
      </p>
      <p className="mt-1.5 text-[11px] text-[#7A7A7A]">
        {pagamento.deliveryFeePendente
          ? "Taxa de entrega por definir — não incluída neste valor"
          : pagamento.deliveryFee > 0
            ? `Inclui ${formatCurrency(pagamento.deliveryFee)} de entrega`
            : "Sem taxa de transporte"}
      </p>

      {pagamento.paymentPolicy === "pagamento_antecipado" && dados ? (
        <div className="mt-4 space-y-2.5 border-t border-[#262626] pt-4">
          <div className="rounded-xl border border-[#2A2A2A] bg-[#111111] p-2.5">
            <div className="flex items-center justify-between gap-2">
              <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">Express</p>
              <Copiar valor={dados.express} rotulo="Express" />
            </div>
            <p className="mt-1.5 break-all text-[15px] font-medium text-[#F5F5F5]">
              {dados.express}
            </p>
          </div>
          <div className="rounded-xl border border-[#2A2A2A] bg-[#111111] p-2.5">
            <div className="flex items-center justify-between gap-2">
              <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">IBAN</p>
              <Copiar valor={dados.iban} rotulo="IBAN" />
            </div>
            <p className="mt-1.5 break-all font-mono text-[13px] leading-relaxed tracking-wide text-[#F5F5F5]">
              {dados.iban}
            </p>
          </div>
          <p className="break-words text-[11px] leading-relaxed text-[#A3A3A3]">
            Titular: {dados.titular}
          </p>
          <p className="flex items-center gap-1.5 text-[11px] text-[#8A8A8A]">
            <FileText className="h-3.5 w-3.5 shrink-0" />
            {["COMPROVATIVO_ENVIADO", "EM_VALIDACAO"].includes(pagamento.financialStatus)
              ? "Comprovativo recebido — aguarda verificação manual"
              : "Carregue o comprovativo e confirme o pagamento"}
          </p>
        </div>
      ) : (
        <p className="mt-4 border-t border-[#262626] pt-3 text-[11.5px] leading-relaxed text-[#A3A3A3]">
          {pagamento.financialStatus === "PAGAMENTO_DISPENSADO"
            ? "Pagamento combinado autorizado individualmente pela gestão INUKA."
            : "Pagamento combinado com representante INUKA — não é marcado como pago antes da confirmação."}
        </p>
      )}

      <p className="mt-4 inline-flex items-center gap-1.5 text-[11px] font-medium text-[#D4A017]">
        {gerente ? "Abrir validação de pagamentos" : "Abrir pagamento na encomenda"}
        <ArrowRight className="h-3.5 w-3.5" />
      </p>
    </Link>
  );
}
