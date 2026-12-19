"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import {
  AlertCircle,
  Check,
  Eye,
  FileText,
  Loader2,
  RotateCcw,
  Search,
  UserPlus,
  X,
} from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  CLASSE_FINANCEIRO,
  ROTULO_FINANCEIRO,
  associarRepresentanteEncomenda,
  confirmarPagamentoEncomenda,
  iniciarValidacaoPagamento,
  rejeitarPagamentoEncomenda,
  solicitarNovoComprovativo,
  urlComprovativo,
  type Comprovativo,
  type EstadoFinanceiro,
} from "@/lib/api";
import { formatCurrency } from "@/lib/utils";

interface Linha extends EstadoFinanceiro {
  created_at: string;
  delivery_method?: string | null;
  delivery_municipio: string | null;
  delivery_provincia_id: string | null;
  provincia_id: string | null;
  contact_phone: string | null;
  customer_id: string;
}

interface Cliente {
  id: string;
  full_name: string;
  phone: string | null;
}

type Filtro = "validar" | "em_validacao" | "combinado" | "resolvido";

/**
 * Secção «Validação de Pagamentos» do painel de gestão.
 *
 * Nunca marca um pagamento como pago só porque há uma imagem: o botão de
 * confirmação exige valor recebido e grava sempre o gestor responsável.
 */
export default function ValidacaoPagamentos() {
  const [linhas, setLinhas] = useState<Linha[]>([]);
  const [clientes, setClientes] = useState<Map<string, Cliente>>(new Map());
  const [representantes, setRepresentantes] = useState<{ id: string; full_name: string }[]>([]);
  const [provincias, setProvincias] = useState<Map<string, string>>(new Map());
  const [provas, setProvas] = useState<Map<string, Comprovativo[]>>(new Map());
  const [filtro, setFiltro] = useState<Filtro>("validar");
  const [procura, setProcura] = useState("");
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const [aberto, setAberto] = useState<string | null>(null);
  const [valor, setValor] = useState("");
  const [nota, setNota] = useState("");
  const [motivo, setMotivo] = useState("");
  const [representante, setRepresentante] = useState("");
  const [previa, setPrevia] = useState<{ url: string; tipo: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);

  const carregar = useCallback(async () => {
    const supabase = createClientBrowser();
    const { data, error: err } = await supabase
      .from("orders")
      .select(
        `id, reference, tracking_code, financial_status, payment_policy, payment_mode,
         payment_exception_source, payment_authorization_id, payment_authorized_by,
         payment_authorized_at, assigned_representative_id, payment_validated_amount,
         payment_validated_by, payment_validated_at, payment_rejection_reason,
         total_confirmacao_pendente, total_confirmado_em, total_amount, delivery_fee,
         delivery_fee_pendente, taxa_descricao, payment_method_id, delivery_method,
         created_at, customer_id, contact_phone, provincia_id,
         delivery_provincia_id, delivery_municipio`
      )
      .order("created_at", { ascending: false })
      .limit(200);
    if (err) {
      setErro(err.message);
      setCarregando(false);
      return;
    }

    const linhas = (data ?? []) as Linha[];
    const idsCliente = [...new Set(linhas.map((o) => o.customer_id))];
    const idsOrdem = linhas.map((o) => o.id);
    const [clientesRes, repsRes, provRes, provasRes] = await Promise.all([
      idsCliente.length
        ? supabase.from("profiles").select("id, full_name, phone").in("id", idsCliente)
        : Promise.resolve({ data: [] as Cliente[] }),
      supabase
        .from("profiles")
        .select("id, full_name")
        .in("role", ["seller", "store_seller", "manager"])
        .order("full_name")
        .limit(300),
      supabase.from("provincias").select("id, nome").order("nome"),
      idsOrdem.length
        ? supabase
            .from("order_payment_proofs")
            .select(
              "id, order_id, file_name, file_type, file_size, status, rejection_reason, submitted_at, reviewed_at, validated_amount, metodo_pagamento_id, metodo_pagamento_nome"
            )
            .in("order_id", idsOrdem)
            .order("submitted_at", { ascending: false })
        : Promise.resolve({ data: [] as Comprovativo[] }),
    ]);

    setClientes(
      new Map(((clientesRes.data ?? []) as Cliente[]).map((c) => [c.id, c]))
    );
    setRepresentantes((repsRes.data ?? []) as { id: string; full_name: string }[]);
    setProvincias(
      new Map(((provRes.data ?? []) as { id: string; nome: string }[]).map((p) => [p.id, p.nome]))
    );
    const porOrdem = new Map<string, Comprovativo[]>();
    for (const p of (provasRes.data ?? []) as Comprovativo[]) {
      porOrdem.set(p.order_id, [...(porOrdem.get(p.order_id) ?? []), p]);
    }
    setProvas(porOrdem);
    setLinhas(linhas);
    setErro("");
    setCarregando(false);
  }, []);

  useEffect(() => {
    void Promise.resolve().then(carregar);
  }, [carregar]);

  const visiveis = useMemo(() => {
    const q = procura.trim().toLowerCase();
    return linhas.filter((o) => {
      const doFiltro =
        filtro === "validar"
          ? o.financial_status === "COMPROVATIVO_ENVIADO"
          : filtro === "em_validacao"
            ? o.financial_status === "EM_VALIDACAO"
            : filtro === "combinado"
              ? o.payment_policy === "pagamento_combinado"
              : ["PAGO_CONFIRMADO", "PAGAMENTO_REJEITADO"].includes(o.financial_status);
      if (!doFiltro) return false;
      if (!q) return true;
      const cliente = clientes.get(o.customer_id);
      return [o.reference, o.tracking_code ?? "", cliente?.full_name ?? "", cliente?.phone ?? ""]
        .join(" ")
        .toLowerCase()
        .includes(q);
    });
  }, [linhas, filtro, procura, clientes]);

  function abrir(order: Linha) {
    setAberto(aberto === order.id ? null : order.id);
    setValor(order.total_amount ? String(Number(order.total_amount)) : "");
    setNota("");
    setMotivo("");
    setRepresentante(order.assigned_representative_id ?? "");
    setPrevia(null);
    setErro("");
    setAviso("");
  }

  async function agir(order: Linha, acao: () => Promise<void>, mensagem: string) {
    setOcupado(true);
    setErro("");
    setAviso("");
    try {
      if (order.financial_status === "COMPROVATIVO_ENVIADO") {
        await iniciarValidacaoPagamento(order.id).catch(() => {});
      }
      await acao();
      setAviso(mensagem);
      await carregar();
      setAberto(null);
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível concluir a operação.");
    } finally {
      setOcupado(false);
    }
  }

  async function ver(prova: Comprovativo) {
    try {
      setPrevia({ url: await urlComprovativo(prova.id), tipo: prova.file_type });
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível abrir o comprovativo.");
    }
  }

  const nomeCliente = (o: Linha) => clientes.get(o.customer_id)?.full_name ?? "Cliente";
  const telefone = (o: Linha) => clientes.get(o.customer_id)?.phone ?? o.contact_phone ?? "—";
  const provincia = (o: Linha) =>
    provincias.get(o.delivery_provincia_id ?? o.provincia_id ?? "") ?? "—";

  return (
    <section className="mb-10 rounded-2xl border border-[#2A2A2A] bg-[#111111] p-4 sm:p-6">
      <div className="mb-4 flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 className="text-xl font-light text-[#F5F5F5]">Validação de Pagamentos</h2>
          <p className="mt-1 text-[12px] text-[#8A8A8A]">
            Finanças e logística são independentes. A confirmação só acontece depois de verificar a
            entrada do dinheiro.
          </p>
        </div>
        <div className="flex min-w-0 items-center gap-2 rounded-lg border border-[#333] bg-[#0F0F0F] px-3 py-2">
          <Search className="h-3.5 w-3.5 shrink-0 text-[#6F6F6F]" />
          <input
            value={procura}
            onChange={(e) => setProcura(e.target.value)}
            placeholder="Encomenda ou cliente"
            className="min-w-0 bg-transparent text-[12px] text-[#F5F5F5] placeholder:text-[#6F6F6F] focus:outline-none"
          />
        </div>
      </div>

      <div className="mb-4 flex flex-wrap gap-2">
        {(
          [
            ["validar", "Por validar"],
            ["em_validacao", "Em validação"],
            ["combinado", "Pagamento combinado"],
            ["resolvido", "Resolvidos"],
          ] as const
        ).map(([valor, rotulo]) => (
          <button
            key={valor}
            onClick={() => setFiltro(valor)}
            className={`rounded-full px-3 py-1.5 text-[11px] ${
              filtro === valor
                ? "bg-[#D4A017] font-semibold text-[#111111]"
                : "border border-[#333] text-[#A3A3A3] hover:text-[#F5F5F5]"
            }`}
          >
            {rotulo}
          </button>
        ))}
      </div>

      {erro && <p className="mb-3 rounded-lg bg-red-950/50 p-3 text-[12px] text-red-200">{erro}</p>}
      {aviso && (
        <p className="mb-3 rounded-lg bg-green-950/50 p-3 text-[12px] text-green-200">{aviso}</p>
      )}

      {carregando ? (
        <p className="py-6 text-center text-[12px] text-[#8A8A8A]">A carregar pagamentos…</p>
      ) : visiveis.length === 0 ? (
        <p className="py-6 text-center text-[12px] text-[#8A8A8A]">
          Sem encomendas neste filtro.
        </p>
      ) : (
        <div className="space-y-3">
          {visiveis.map((o) => {
            const ultima = (provas.get(o.id) ?? []).find((p) => p.status !== "substituido") ?? null;
            const produtos = Math.max(o.total_amount - (o.delivery_fee_pendente ? 0 : o.delivery_fee), 0);
            return (
              <article key={o.id} className="rounded-xl border border-[#262626] bg-[#161616] p-4">
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div className="min-w-0">
                    <p className="text-[14px] font-medium text-[#F5F5F5]">
                      {o.tracking_code ?? o.reference}
                    </p>
                    <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
                      {nomeCliente(o)} · {telefone(o)} · {provincia(o)}
                      {o.delivery_municipio ? ` / ${o.delivery_municipio}` : ""} ·{" "}
                      {o.delivery_method === "pickup" ? "Retirada na loja" : "Entrega"}
                    </p>
                  </div>
                  <span
                    className={`shrink-0 rounded-full px-2.5 py-1 text-[10px] font-semibold ${
                      CLASSE_FINANCEIRO[o.financial_status]
                    }`}
                  >
                    {ROTULO_FINANCEIRO[o.financial_status]}
                  </span>
                </div>

                <div className="mt-3 grid gap-2 text-[12px] sm:grid-cols-2 lg:grid-cols-4">
                  <p className="text-[#A3A3A3]">
                    Produtos <span className="block text-[#E5E5E5]">{formatCurrency(produtos)}</span>
                  </p>
                  <p className="text-[#A3A3A3]">
                    Taxa{" "}
                    <span className="block text-[#E5E5E5]">
                      {o.delivery_fee_pendente ? "por definir" : formatCurrency(o.delivery_fee)}
                    </span>
                    {!o.delivery_fee_pendente && o.taxa_descricao && (
                      <span className="block text-[10.5px] text-[#7A7A7A]">{o.taxa_descricao}</span>
                    )}
                  </p>
                  <p className="text-[#A3A3A3]">
                    Total <span className="block text-[#D4A017]">{formatCurrency(o.total_amount)}</span>
                  </p>
                  <p className="text-[#A3A3A3]">
                    Método{" "}
                    <span className="block text-[#E5E5E5]">
                      {o.payment_mode === "PAGAMENTO_COM_REPRESENTANTE"
                        ? "Com representante"
                        : ultima?.metodo_pagamento_nome ?? "Express / IBAN"}
                    </span>
                  </p>
                </div>

                {ultima && (
                  <p className="mt-2 flex items-center gap-2 text-[11px] text-[#8A8A8A]">
                    <FileText className="h-3.5 w-3.5" />
                    {ultima.file_name}
                    {ultima.metodo_pagamento_nome ? ` · ${ultima.metodo_pagamento_nome}` : ""} ·{" "}
                    {new Date(ultima.submitted_at).toLocaleString("pt-PT")}
                  </p>
                )}
                {o.payment_rejection_reason && (
                  <p className="mt-2 flex items-start gap-2 text-[11px] text-red-300">
                    <AlertCircle className="mt-0.5 h-3.5 w-3.5 shrink-0" />
                    {o.payment_rejection_reason}
                  </p>
                )}
                {o.total_confirmacao_pendente && (
                  <p className="mt-2 text-[11px] text-[#D4A017]">
                    Total alterado — o cliente ainda não confirmou o novo valor.
                  </p>
                )}

                <button
                  onClick={() => abrir(o)}
                  className="mt-3 inline-flex items-center gap-1.5 text-[12px] font-medium text-[#D4A017] hover:underline"
                >
                  {aberto === o.id ? <X className="h-3.5 w-3.5" /> : <Eye className="h-3.5 w-3.5" />}
                  {aberto === o.id ? "Fechar acções" : "Ver detalhes e validar"}
                </button>

                {aberto === o.id && (
                  <div className="mt-4 space-y-3 border-t border-[#262626] pt-4">
                    {ultima && (
                      <button
                        onClick={() => ver(ultima)}
                        className="inline-flex items-center gap-2 rounded-lg border border-[#3A3A3A] px-3 py-2 text-[11px] text-[#E5E5E5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
                      >
                        <Eye className="h-3.5 w-3.5" /> VER COMPROVATIVO
                      </button>
                    )}

                    {o.payment_policy === "pagamento_antecipado" ? (
                      <>
                        <label className="block text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                          Valor efectivamente recebido
                          <input
                            type="number"
                            step="0.01"
                            min="0"
                            value={valor}
                            onChange={(e) => setValor(e.target.value)}
                            className="mt-1 w-full rounded-lg border border-[#3A3A3A] bg-[#0F0F0F] px-3 py-2 text-[13px] normal-case tracking-normal text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                          />
                        </label>
                        <input
                          value={nota}
                          onChange={(e) => setNota(e.target.value)}
                          placeholder="Nota interna da validação (opcional)"
                          className="w-full rounded-lg border border-[#3A3A3A] bg-[#0F0F0F] px-3 py-2 text-[12px] text-[#F5F5F5] placeholder:text-[#6F6F6F] focus:border-[#D4A017] focus:outline-none"
                        />
                        <div className="flex flex-wrap gap-2">
                          <button
                            disabled={ocupado || !valor}
                            onClick={() =>
                              agir(
                                o,
                                () =>
                                  confirmarPagamentoEncomenda(
                                    o.id,
                                    Number(valor.replace(",", ".")),
                                    nota
                                  ),
                                "Pagamento confirmado. A preparação logística já pode avançar."
                              )
                            }
                            className="inline-flex items-center gap-1.5 rounded-lg bg-[#22C55E] px-3 py-2 text-[11px] font-semibold text-[#08130C] disabled:opacity-50"
                          >
                            {ocupado ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Check className="h-3.5 w-3.5" />}
                            CONFIRMAR PAGAMENTO
                          </button>
                        </div>
                        <input
                          value={motivo}
                          onChange={(e) => setMotivo(e.target.value)}
                          placeholder="Motivo da rejeição ou do novo comprovativo"
                          className="w-full rounded-lg border border-[#3A3A3A] bg-[#0F0F0F] px-3 py-2 text-[12px] text-[#F5F5F5] placeholder:text-[#6F6F6F] focus:border-red-500/60 focus:outline-none"
                        />
                        <div className="flex flex-wrap gap-2">
                          <button
                            disabled={ocupado || !motivo.trim()}
                            onClick={() =>
                              agir(
                                o,
                                () => rejeitarPagamentoEncomenda(o.id, motivo),
                                "Comprovativo rejeitado e cliente notificado."
                              )
                            }
                            className="rounded-lg border border-red-500/50 px-3 py-2 text-[11px] text-red-300 hover:bg-red-950/40 disabled:opacity-50"
                          >
                            REJEITAR COMPROVATIVO
                          </button>
                          <button
                            disabled={ocupado || !motivo.trim()}
                            onClick={() =>
                              agir(
                                o,
                                () => solicitarNovoComprovativo(o.id, motivo),
                                "Pedido enviado ao cliente."
                              )
                            }
                            className="inline-flex items-center gap-1.5 rounded-lg border border-[#3A3A3A] px-3 py-2 text-[11px] text-[#C9C9C9] hover:border-[#D4A017] hover:text-[#D4A017] disabled:opacity-50"
                          >
                            <RotateCcw className="h-3.5 w-3.5" /> SOLICITAR NOVO
                          </button>
                        </div>
                      </>
                    ) : (
                      <div className="flex flex-wrap items-end gap-2">
                        <label className="min-w-[220px] flex-1 text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                          Representante responsável
                          <select
                            value={representante}
                            onChange={(e) => setRepresentante(e.target.value)}
                            className="mt-1 w-full rounded-lg border border-[#3A3A3A] bg-[#0F0F0F] px-3 py-2 text-[12px] normal-case tracking-normal text-[#F5F5F5]"
                          >
                            <option value="">Escolher representante</option>
                            {representantes.map((r) => (
                              <option key={r.id} value={r.id}>
                                {r.full_name}
                              </option>
                            ))}
                          </select>
                        </label>
                        <button
                          disabled={ocupado || !representante}
                          onClick={() =>
                            agir(
                              o,
                              () => associarRepresentanteEncomenda(o.id, representante),
                              "Representante associado e cliente notificado."
                            )
                          }
                          className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-2 text-[11px] font-semibold text-[#111111] disabled:opacity-50"
                        >
                          <UserPlus className="h-3.5 w-3.5" /> ASSOCIAR
                        </button>
                      </div>
                    )}
                  </div>
                )}

                {previa && (
                  <div className="mt-4 rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-3">
                    {previa.tipo === "application/pdf" ? (
                      <iframe src={previa.url} title="Comprovativo" className="h-80 w-full rounded" />
                    ) : (
                      // eslint-disable-next-line @next/next/no-img-element
                      <img src={previa.url} alt="Comprovativo" className="max-h-[32rem] w-full rounded object-contain" />
                    )}
                    <a
                      href={previa.url}
                      target="_blank"
                      rel="noreferrer"
                      className="mt-2 inline-block text-[11px] text-[#D4A017] hover:underline"
                    >
                      Abrir em novo separador
                    </a>
                  </div>
                )}
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}
