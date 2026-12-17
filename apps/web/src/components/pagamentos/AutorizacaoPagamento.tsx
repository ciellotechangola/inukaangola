"use client";

import { useCallback, useEffect, useState } from "react";
import { BadgeCheck, Ban, CalendarClock, History, ShieldCheck, X } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  autorizarPagamentoCliente,
  revogarAutorizacaoPagamento,
  type AutorizacaoPagamento,
} from "@/lib/api";
import { formatCurrency } from "@/lib/utils";

interface Props {
  clienteId: string;
  clienteNome: string;
  provincias: { id: string; nome: string }[];
  /** «cliente» ou «revendedor» — apenas muda o texto visível (0050). */
  rotulo?: string;
}

interface EncomendaDispensa {
  id: string;
  reference: string;
  tracking_code: string | null;
  total_amount: number;
  payment_authorization_id: string | null;
  created_at: string;
}

/**
 * Ficha comercial do cliente. Ter conta NÃO é autorização: aqui a gestão
 * concede/revoga a dispensa e vê o histórico completo e as encomendas que
 * Usaram a excepção.
 */
export default function AutorizacaoPagamento({
  clienteId,
  clienteNome,
  provincias,
  rotulo = "cliente",
}: Props) {
  const [aberto, setAberto] = useState(false);
  const [historico, setHistorico] = useState<AutorizacaoPagamento[]>([]);
  const [encomendas, setEncomendas] = useState<EncomendaDispensa[]>([]);
  const [nomes, setNomes] = useState<Map<string, string>>(new Map());
  const [validaAte, setValidaAte] = useState("");
  const [provinciaId, setProvinciaId] = useState("");
  const [observacao, setObservacao] = useState("");
  const [motivo, setMotivo] = useState("");
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const [ocupado, setOcupado] = useState(false);

  const activa = historico.find((h) => h.is_active) ?? null;

  const carregar = useCallback(async () => {
    const supabase = createClientBrowser();
    const [autRes, ordRes] = await Promise.all([
      supabase
        .from("cliente_pagamento_autorizacoes")
        .select(
          "id, customer_id, is_active, modalidade_permitida, provincia_id, valida_ate, observacao, concedida_por, concedida_em, revogada_por, revogada_em, motivo_revogacao"
        )
        .eq("customer_id", clienteId)
        .order("concedida_em", { ascending: false }),
      supabase
        .from("orders")
        .select("id, reference, tracking_code, total_amount, payment_authorization_id, created_at")
        .eq("customer_id", clienteId)
        .eq("payment_exception_source", "autorizacao_individual")
        .order("created_at", { ascending: false })
        .limit(30),
    ]);

    const linhas = (autRes.data ?? []) as AutorizacaoPagamento[];
    setHistorico(linhas);
    setEncomendas((ordRes.data ?? []) as EncomendaDispensa[]);

    const ids = [
      ...new Set(
        linhas.flatMap((h) => [h.concedida_por, h.revogada_por].filter(Boolean) as string[])
      ),
    ];
    if (ids.length) {
      const { data: perfis } = await supabase.from("profiles").select("id, full_name").in("id", ids);
      setNomes(
        new Map(
          ((perfis ?? []) as { id: string; full_name: string }[]).map((p) => [p.id, p.full_name])
        )
      );
    }
  }, [clienteId]);

  useEffect(() => {
    if (!aberto) return;
    void Promise.resolve().then(carregar);
  }, [aberto, carregar]);

  const nomeDe = (id: string | null) => (id ? nomes.get(id) ?? "gestão INUKA" : "—");

  async function autorizar() {
    setOcupado(true);
    setErro("");
    setAviso("");
    try {
      await autorizarPagamentoCliente(
        clienteId,
        validaAte ? new Date(`${validaAte}T23:59:59`).toISOString() : null,
        provinciaId || null,
        observacao
      );
      setAviso(`Autorização concedida. O ${rotulo} já pode encomendar sem pagamento antecipado.`);
      setValidaAte("");
      setProvinciaId("");
      setObservacao("");
      await carregar();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível autorizar.");
    } finally {
      setOcupado(false);
    }
  }

  async function revogar() {
    if (!window.confirm(`Revogar a autorização de ${clienteNome}?`)) return;
    if (!motivo.trim()) {
      setErro("Indique o motivo da revogação.");
      return;
    }
    setOcupado(true);
    setErro("");
    setAviso("");
    try {
      await revogarAutorizacaoPagamento(clienteId, motivo);
      setMotivo("");
      setAviso(`Autorização revogada. O ${rotulo} voltou a pagamento antecipado.`);
      await carregar();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível revogar.");
    } finally {
      setOcupado(false);
    }
  }

  return (
    <>
      <button
        onClick={() => {
          setAberto(true);
          setErro("");
          setAviso("");
        }}
        className={`inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[10.5px] font-medium transition ${
          activa
            ? "bg-[#D4A017]/15 text-[#D4A017] hover:bg-[#D4A017]/25"
            : "border border-[#3A3A3A] text-[#8A8A8A] hover:border-[#D4A017] hover:text-[#D4A017]"
        }`}
      >
        <BadgeCheck className="h-3.5 w-3.5" />
        {activa ? "Combinado autorizado" : "Autorizar pagamento"}
      </button>

      {aberto && (
        <div
          className="fixed inset-0 z-50 flex items-end justify-center bg-black/75 backdrop-blur-sm sm:items-center sm:p-6"
          onClick={() => setAberto(false)}
        >
          <div
            className="flex max-h-[92dvh] w-full max-w-2xl flex-col overflow-hidden rounded-t-3xl border border-[#2A2A2A] bg-[#141414] sm:rounded-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            <header className="flex items-start justify-between gap-3 border-b border-[#262626] px-5 py-4">
              <div>
                <h2 className="text-[16px] font-medium text-[#F5F5F5]">
                  Autorização comercial · {clienteNome}
                </h2>
                <p className="mt-1 text-[12px] leading-relaxed text-[#8A8A8A]">
                  Uma conta registada não é autorização. A dispensa só vale com esta decisão
                  explícita da gestão.
                </p>
              </div>
              <button
                onClick={() => setAberto(false)}
                aria-label="Fechar"
                className="rounded-lg p-2 text-[#8A8A8A] hover:bg-[#262626] hover:text-[#F5F5F5]"
              >
                <X className="h-4 w-4" />
              </button>
            </header>

            <div className="min-h-0 flex-1 space-y-5 overflow-y-auto px-5 py-5">
              {erro && <p className="rounded-lg bg-red-950/50 p-3 text-[12px] text-red-200">{erro}</p>}
              {aviso && (
                <p className="rounded-lg bg-green-950/50 p-3 text-[12px] text-green-200">{aviso}</p>
              )}

              <section className="rounded-xl border border-[#2A2A2A] bg-[#0F0F0F] p-4">
                <h3 className="flex items-center gap-2 text-[13px] font-medium text-[#EDEDED]">
                  <ShieldCheck className="h-4 w-4 text-[#D4A017]" />
                  Situação actual
                </h3>
                {activa ? (
                  <div className="mt-3 space-y-1.5 text-[12px] text-[#A3A3A3]">
                    <p>
                      Modalidade: <span className="text-[#E5E5E5]">pagamento combinado</span>
                    </p>
                    <p>
                      Concedida por: <span className="text-[#E5E5E5]">{nomeDe(activa.concedida_por)}</span>
                      {" · "}
                      {new Date(activa.concedida_em).toLocaleString("pt-PT")}
                    </p>
                    <p className="flex items-center gap-1.5">
                      <CalendarClock className="h-3.5 w-3.5" />
                      Validade:{" "}
                      <span className="text-[#E5E5E5]">
                        {activa.valida_ate
                          ? new Date(activa.valida_ate).toLocaleDateString("pt-PT")
                          : "sem prazo"}
                      </span>
                      {activa.provincia_id && ` · província ${provincias.find((p) => p.id === activa.provincia_id)?.nome ?? "—"}`}
                    </p>
                    {activa.observacao && <p className="text-[#8A8A8A]">{activa.observacao}</p>}
                  </div>
                ) : (
                  <p className="mt-2 text-[12px] text-[#8A8A8A]">
                    Sem autorização activa. O {rotulo} paga antecipadamente.
                  </p>
                )}
              </section>

              <section className="space-y-3 rounded-xl border border-[#2A2A2A] bg-[#0F0F0F] p-4">
                <h3 className="text-[13px] font-medium text-[#EDEDED]">Nova autorização</h3>
                <div className="grid gap-3 sm:grid-cols-2">
                  <label className="text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                    Validade (opcional)
                    <input
                      type="date"
                      value={validaAte}
                      onChange={(e) => setValidaAte(e.target.value)}
                      className="mt-1 w-full rounded-lg border border-[#3A3A3A] bg-[#161616] px-3 py-2 text-[12px] normal-case tracking-normal text-[#F5F5F5]"
                    />
                  </label>
                  <label className="text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                    Província (opcional)
                    <select
                      value={provinciaId}
                      onChange={(e) => setProvinciaId(e.target.value)}
                      className="mt-1 w-full rounded-lg border border-[#3A3A3A] bg-[#161616] px-3 py-2 text-[12px] normal-case tracking-normal text-[#F5F5F5]"
                    >
                      <option value="">Todas as províncias</option>
                      {provincias.map((p) => (
                        <option key={p.id} value={p.id}>
                          {p.nome}
                        </option>
                      ))}
                    </select>
                  </label>
                </div>
                <input
                  value={observacao}
                  onChange={(e) => setObservacao(e.target.value)}
                  placeholder="Motivo ou observação da autorização"
                  className="w-full rounded-lg border border-[#3A3A3A] bg-[#161616] px-3 py-2 text-[12px] text-[#F5F5F5] placeholder:text-[#6F6F6F]"
                />
                <button
                  onClick={autorizar}
                  disabled={ocupado}
                  className="inline-flex h-10 items-center gap-2 rounded-lg bg-[#D4A017] px-4 text-[12px] font-semibold text-[#111111] disabled:opacity-50"
                >
                  <BadgeCheck className="h-4 w-4" />
                  {activa ? "Substituir autorização" : "Autorizar pagamento combinado"}
                </button>
              </section>

              {activa && (
                <section className="space-y-2 rounded-xl border border-red-500/25 bg-red-950/10 p-4">
                  <h3 className="flex items-center gap-2 text-[13px] font-medium text-red-200">
                    <Ban className="h-4 w-4" /> Revogar
                  </h3>
                  <input
                    value={motivo}
                    onChange={(e) => setMotivo(e.target.value)}
                    placeholder="Motivo da revogação"
                    className="w-full rounded-lg border border-red-500/30 bg-[#161616] px-3 py-2 text-[12px] text-[#F5F5F5]"
                  />
                  <button
                    onClick={revogar}
                    disabled={ocupado || !motivo.trim()}
                    className="rounded-lg border border-red-500/50 px-3 py-2 text-[11px] text-red-300 hover:bg-red-950/40 disabled:opacity-50"
                  >
                    REVOGAR AUTORIZAÇÃO
                  </button>
                </section>
              )}

              <section>
                <h3 className="mb-2 flex items-center gap-2 text-[13px] font-medium text-[#EDEDED]">
                  <History className="h-4 w-4 text-[#D4A017]" /> Histórico de autorizações
                </h3>
                {historico.length === 0 ? (
                  <p className="text-[12px] text-[#8A8A8A]">Ainda sem autorizações.</p>
                ) : (
                  <div className="space-y-2">
                    {historico.map((h) => (
                      <div key={h.id} className="rounded-lg bg-[#0F0F0F] px-3 py-2 text-[11px] text-[#A3A3A3]">
                        <p className="text-[#E5E5E5]">
                          {h.is_active ? "Activa" : "Revogada/substituída"} ·{" "}
                          {new Date(h.concedida_em).toLocaleString("pt-PT")}
                        </p>
                        <p>Concedida por {nomeDe(h.concedida_por)}</p>
                        {h.revogada_em && (
                          <p>
                            Revogada por {nomeDe(h.revogada_por)} · {h.motivo_revogacao}
                          </p>
                        )}
                      </div>
                    ))}
                  </div>
                )}
              </section>

              <section>
                <h3 className="mb-2 text-[13px] font-medium text-[#EDEDED]">
                  Encomendas com dispensa de pagamento antecipado
                </h3>
                {encomendas.length === 0 ? (
                  <p className="text-[12px] text-[#8A8A8A]">Ainda não houve encomendas com dispensa.</p>
                ) : (
                  <div className="space-y-2">
                    {encomendas.map((o) => (
                      <div
                        key={o.id}
                        className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-[#0F0F0F] px-3 py-2 text-[11px] text-[#A3A3A3]"
                      >
                        <span className="text-[#E5E5E5]">
                          {o.tracking_code ?? o.reference}
                        </span>
                        <span>{formatCurrency(o.total_amount)}</span>
                        <span>{new Date(o.created_at).toLocaleDateString("pt-PT")}</span>
                      </div>
                    ))}
                  </div>
                )}
              </section>
            </div>
          </div>
        </div>
      )}
    </>
  );
}
