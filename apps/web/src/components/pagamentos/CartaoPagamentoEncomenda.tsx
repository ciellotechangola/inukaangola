"use client";

import { useEffect, useRef, useState, type ChangeEvent } from "react";
import {
  AlertCircle,
  Check,
  CheckCircle2,
  Copy,
  CreditCard,
  FileText,
  Loader2,
  Store,
  Upload,
} from "lucide-react";
import {
  CLASSE_FINANCEIRO,
  ROTULO_FINANCEIRO,
  confirmarTotalEncomenda,
  dadosPagamento,
  listarComprovativos,
  submeterComprovativo,
  urlComprovativo,
  type Comprovativo,
  type DadosPagamento,
  type EstadoFinanceiro,
  type MetodoPagamento,
} from "@/lib/api";
import {
  ACEITACAO_COMPROVATIVO,
  ASSINATURAS_COMPROVATIVO,
  LIMITE_COMPROVATIVO,
} from "@/lib/pagamentos-shared";
import { formatCurrency } from "@/lib/utils";

interface Props {
  /** Estado financeiro lido da encomenda (0049). */
  estado: EstadoFinanceiro;
  /** Nome do cliente — usado também no cartão dentro da conversa. */
  clienteNome?: string | null;
  /** Esconde o formulário de envio (modo de leitura rápida). */
  soLeitura?: boolean;
  /** Chamado depois de submeter prova ou confirmar o novo total. */
  aoActualizar?: () => void;
}

/**
 * Copia para a área de transferência com confirmação visual.
 *
 * Usa a API moderna quando existe e, se o browser a negar (contexto sem
 * HTTPS, permissões restritas, webview antigo), cai para o método clássico
 * com um `<textarea>` temporário — o número fica sempre copiado. Só depois de
 * a cópia correr bem é que o botão passa a verde «Copiado» (1,8 s).
 */
async function copiarTexto(valor: string): Promise<boolean> {
  const limpo = valor.replace(/\s/g, "");
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(limpo);
      return true;
    }
  } catch {
    /* tenta o método clássico abaixo */
  }
  try {
    const area = document.createElement("textarea");
    area.value = limpo;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.top = "0";
    area.style.left = "0";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.focus();
    area.select();
    area.setSelectionRange(0, limpo.length);
    const ok = document.execCommand("copy");
    document.body.removeChild(area);
    return ok;
  } catch {
    return false;
  }
}

function Copiar({ valor, rotulo }: { valor: string; rotulo: string }) {
  const [copiado, setCopiado] = useState(false);
  const [falhou, setFalhou] = useState(false);
  const timer = useRef<number | null>(null);

  useEffect(
    () => () => {
      if (timer.current) window.clearTimeout(timer.current);
    },
    []
  );

  async function copiar() {
    setFalhou(false);
    const ok = await copiarTexto(valor);
    if (ok) {
      setCopiado(true);
      if (timer.current) window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setCopiado(false), 1800);
    } else {
      setFalhou(true);
      if (timer.current) window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setFalhou(false), 2400);
    }
  }

  return (
    <button
      type="button"
      onClick={copiar}
      className={`inline-flex min-h-9 shrink-0 items-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-[11px] font-medium transition ${
        copiado
          ? "border-[#2F6B45] bg-[#0F2A18] text-[#86EFAC]"
          : falhou
            ? "border-[#7A5A20] bg-[#201A0C] text-[#FBBF24]"
            : "border-[#3A3A3A] text-[#C9C9C9] hover:border-[#D4A017] hover:text-[#D4A017]"
      }`}
      aria-label={`Copiar ${rotulo}`}
    >
      <span aria-live="polite" className="inline-flex items-center gap-1.5">
        {copiado ? (
          <>
            <Check className="h-3.5 w-3.5" />
            Copiado
          </>
        ) : falhou ? (
          "Copie manualmente"
        ) : (
          <>
            <Copy className="h-3.5 w-3.5" />
            Copiar
          </>
        )}
      </span>
    </button>
  );
}

/** Iniciais do banco/método quando ainda não foi carregada uma imagem. */
function iniciais(nome: string): string {
  return nome
    .replace(/[^\p{L}\p{N} ]/gu, " ")
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((p) => p[0]?.toUpperCase() ?? "")
    .join("");
}

/**
 * Cartão de pagamento reutilizável: checkout, área do cliente e conversa
 * gestor↔cliente. Nunca escreve estado financeiro directamente — só chama
 * RPCs que validam quem pode fazer o quê.
 *
 * 0055: os métodos vêm de `metodos_pagamento` (geridos pelo Gestor Máximo) e
 * o comprovativo fica ligado ao método escolhido. Nunca se envia comprovativo
 * enquanto a taxa de entrega ou o total não estiverem fechados.
 */
export default function CartaoPagamentoEncomenda({
  estado,
  clienteNome,
  soLeitura = false,
  aoActualizar,
}: Props) {
  const [dados, setDados] = useState<DadosPagamento | null>(null);
  const [provas, setProvas] = useState<Comprovativo[]>([]);
  const [metodoId, setMetodoId] = useState<string>("");
  const [ficheiro, setFicheiro] = useState<File | null>(null);
  const [erro, setErro] = useState("");
  const [aTrabalhar, setATrabalhar] = useState(false);
  const [visProva, setVisProva] = useState<{ url: string; tipo: string } | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);

  const carregar = async () => {
    try {
      const [banco, lista] = await Promise.all([
        dadosPagamento().catch(() => null),
        estado.payment_policy === "pagamento_antecipado"
          ? listarComprovativos(estado.id).catch(() => [])
          : Promise.resolve([]),
      ]);
      setDados(banco);
      setProvas(lista);
      const metodos = banco?.metodos ?? [];
      if (metodos.length > 0) {
        setMetodoId((actual) =>
          actual && metodos.some((m) => m.id === actual) ? actual : metodos[0].id
        );
      }
    } catch {
      /* o cartão continua legível mesmo sem os dados bancários */
    }
  };

  useEffect(() => {
    void Promise.resolve().then(carregar);
    // Só recarrega quando a encomenda ou o seu estado financeiro muda.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [estado.id, estado.financial_status, estado.delivery_fee_pendente, estado.total_confirmacao_pendente]);

  const valorProdutos = estado.delivery_fee_pendente
    ? estado.total_amount
    : Math.max(estado.total_amount - estado.delivery_fee, 0);
  const exigeProva = estado.payment_policy === "pagamento_antecipado";
  const pendenteValidacao = ["COMPROVATIVO_ENVIADO", "EM_VALIDACAO"].includes(
    estado.financial_status
  );
  const metodos: MetodoPagamento[] = dados?.metodos ?? [];
  const metodoEscolhido = metodos.find((m) => m.id === metodoId) ?? metodos[0] ?? null;

  const taxaPorValidar = estado.delivery_fee_pendente === true;
  const totalPorConfirmar = estado.total_confirmacao_pendente === true;
  const pagamentoConfirmado = estado.financial_status === "PAGO_CONFIRMADO";
  const encerrada = ["cancelled", "delivered", "completed"].includes(estado.status ?? "");
  const podeEnviar =
    !soLeitura &&
    exigeProva &&
    !pagamentoConfirmado &&
    !encerrada &&
    !taxaPorValidar &&
    !totalPorConfirmar;

  function escolher(e: ChangeEvent<HTMLInputElement>) {
    const f = e.target.files?.[0] ?? null;
    e.target.value = "";
    setErro("");
    if (!f) return setFicheiro(null);
    const extensao = f.name.includes(".") ? f.name.split(".").pop()!.toLowerCase() : "";
    const formato = ASSINATURAS_COMPROVATIVO.find(
      (x) => x.tipo === f.type && x.extensoes.includes(extensao)
    );
    if (!formato) return setErro(ACEITACAO_COMPROVATIVO);
    if (f.size <= 0 || f.size > LIMITE_COMPROVATIVO) {
      return setErro("O ficheiro tem de ter até 10 MB.");
    }
    setFicheiro(f);
  }

  async function enviar() {
    if (!ficheiro || aTrabalhar) return;
    if (!podeEnviar) return;
    setErro("");
    setATrabalhar(true);
    try {
      await submeterComprovativo(
        estado.id,
        ficheiro,
        metodoEscolhido?.id ?? null
      );
      setFicheiro(null);
      await carregar();
      aoActualizar?.();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível enviar o comprovativo.");
    } finally {
      setATrabalhar(false);
    }
  }

  async function confirmarTotal() {
    setATrabalhar(true);
    setErro("");
    try {
      await confirmarTotalEncomenda(estado.id);
      await carregar();
      aoActualizar?.();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível confirmar o total.");
    } finally {
      setATrabalhar(false);
    }
  }

  async function ver(prova: Comprovativo) {
    try {
      setVisProva({ url: await urlComprovativo(prova.id), tipo: prova.file_type });
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível abrir o comprovativo.");
    }
  }

  return (
    <section className="min-w-0 overflow-hidden rounded-2xl border border-[#2A2A2A] bg-[#141414] p-4 sm:p-5">
      <header className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h3 className="flex items-center gap-2 text-[15px] font-medium text-[#F5F5F5]">
            <CreditCard className="h-4 w-4 text-[#D4A017]" />
            Pagamento da encomenda
          </h3>
          <p className="mt-1 truncate text-[11px] text-[#7A7A7A]">
            {clienteNome ? `Cliente: ${clienteNome} · ` : ""}
            {estado.tracking_code ?? estado.reference}
          </p>
        </div>
        <span
          className={`shrink-0 rounded-full px-2.5 py-1 text-[10px] font-semibold ${
            CLASSE_FINANCEIRO[estado.financial_status]
          }`}
        >
          {ROTULO_FINANCEIRO[estado.financial_status]}
        </span>
      </header>

      <p className="mt-4 text-[28px] font-light leading-none text-[#F5F5F5]">
        {formatCurrency(estado.total_amount)}
      </p>
      <p className="mt-1.5 text-[11px] leading-relaxed text-[#7A7A7A]">
        Produtos: {formatCurrency(valorProdutos)}
        {estado.delivery_fee_pendente ? (
          " · taxa de entrega por definir (não incluída)"
        ) : estado.delivery_fee > 0 ? (
          <>
            {" · entrega: "}
            {formatCurrency(estado.delivery_fee)}
            {estado.taxa_descricao ? ` (${estado.taxa_descricao})` : ""}
          </>
        ) : estado.status && estado.payment_policy === "pagamento_antecipado" ? (
          " · sem taxa de transporte"
        ) : null}
      </p>

      {pagamentoConfirmado && (
        <div className="mt-4 flex items-start gap-2 rounded-xl border border-[#2F6B45] bg-[#0F2A18] p-3">
          <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-[#4ADE80]" />
          <p className="text-[12px] leading-relaxed text-[#86EFAC]">
            <strong className="font-semibold">Encomenda liberada.</strong> Pagamento confirmado
            pela equipa INUKA. A sua encomenda segue para processamento e entrega.
          </p>
        </div>
      )}

      {estado.total_confirmacao_pendente && (
        <div className="mt-4 flex flex-wrap items-center gap-3 rounded-xl border border-[#D4A017]/35 bg-[#D4A017]/5 p-3">
          <AlertCircle className="h-4 w-4 shrink-0 text-[#D4A017]" />
          <p className="min-w-0 flex-1 text-[12px] leading-relaxed text-[#D4A017]">
            O total mudou depois de submeter a encomenda. Confirme o novo valor para a equipa
            continuar.
          </p>
          {!soLeitura && (
            <button
              onClick={confirmarTotal}
              disabled={aTrabalhar}
              className="rounded-lg bg-[#D4A017] px-3 py-2 text-[11px] font-semibold text-[#111111] disabled:opacity-50"
            >
              {aTrabalhar ? "A confirmar…" : "Confirmar novo total"}
            </button>
          )}
        </div>
      )}

      {estado.payment_rejection_reason && (
        <p className="mt-3 rounded-lg bg-red-950/40 px-3 py-2 text-[12px] leading-relaxed text-red-200">
          Motivo indicado pela gestão: {estado.payment_rejection_reason}
        </p>
      )}

      {exigeProva ? (
        <>
          <div className="mt-5 border-t border-[#262626] pt-4">
            <p className="text-[13px] font-medium text-[#EDEDED]">
              Escolha o método de pagamento
            </p>

            {dados && metodos.length > 0 ? (
              <>
                <div className="mt-3 grid gap-2 sm:grid-cols-2">
                  {metodos.map((m) => {
                    const activo = metodoEscolhido?.id === m.id;
                    return (
                      <button
                        key={m.id}
                        type="button"
                        onClick={() => {
                          setMetodoId(m.id);
                          setErro("");
                        }}
                        className={`flex w-full min-w-0 items-center gap-2.5 overflow-hidden rounded-xl border p-2.5 text-left transition ${
                          activo
                            ? "border-[#D4A017]/70 bg-[#D4A017]/10"
                            : "border-[#2E2E2E] bg-[#0F0F0F] hover:border-[#4A4A4A]"
                        }`}
                      >
                        {m.imagem_url ? (
                          // eslint-disable-next-line @next/next/no-img-element
                          <img
                            src={m.imagem_url}
                            alt={m.nome}
                            className="h-9 w-12 shrink-0 rounded bg-white object-contain p-0.5"
                          />
                        ) : (
                          <span className="flex h-9 w-12 shrink-0 items-center justify-center rounded bg-[#1F1F1F] text-[10px] font-semibold tracking-wide text-[#D4A017]">
                            {iniciais(m.nome)}
                          </span>
                        )}
                        <span className="min-w-0 flex-1">
                          <span className="block truncate text-[12.5px] font-medium text-[#F5F5F5]">
                            {m.nome}
                          </span>
                          <span className="block truncate text-[10.5px] text-[#7A7A7A]">
                            {m.tipo === "express"
                              ? "Pagamento por Express"
                              : m.banco ?? "Transferência bancária"}
                          </span>
                        </span>
                        <span
                          className={`h-3.5 w-3.5 shrink-0 rounded-full border ${
                            activo ? "border-[#D4A017] bg-[#D4A017]" : "border-[#4A4A4A]"
                          }`}
                        />
                      </button>
                    );
                  })}
                </div>

                {metodoEscolhido && (
                  <div className="mt-3 rounded-xl border border-[#262626] bg-[#0F0F0F] p-3.5">
                    <div className="flex items-start justify-between gap-3">
                      <div className="min-w-0">
                        <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                          {metodoEscolhido.tipo === "express" ? "Pagamento Express" : "Transferência bancária"}
                        </p>
                        <p className="mt-0.5 text-[14px] font-medium text-[#F5F5F5]">
                          {metodoEscolhido.nome}
                        </p>
                        {metodoEscolhido.banco && (
                          <p className="text-[11px] text-[#7A7A7A]">{metodoEscolhido.banco}</p>
                        )}
                      </div>
                      {metodoEscolhido.imagem_url && (
                        // eslint-disable-next-line @next/next/no-img-element
                        <img
                          src={metodoEscolhido.imagem_url}
                          alt={metodoEscolhido.nome}
                          className="h-10 w-16 shrink-0 rounded bg-white object-contain p-1"
                        />
                      )}
                    </div>

                    <div className="mt-3 space-y-3">
                      {metodoEscolhido.tipo === "banco" && metodoEscolhido.iban && (
                        <>
                          {/* IBAN em bloco próprio: o número ocupa a largura
                              toda e quebra em linhas (`break-all`) em vez de
                              ser cortado por um botão ao lado. O «Copiar» fica
                              na linha de cima, com confirmação visual. */}
                          <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-3">
                            <div className="flex items-center justify-between gap-2">
                              <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                                IBAN
                              </p>
                              <Copiar valor={metodoEscolhido.iban} rotulo="IBAN" />
                            </div>
                            <p className="mt-2 break-all font-mono text-[13.5px] leading-relaxed tracking-wide text-[#F5F5F5] sm:text-[14px]">
                              {metodoEscolhido.iban}
                            </p>
                          </div>
                        </>
                      )}
                      {metodoEscolhido.tipo === "express" && metodoEscolhido.credencial && (
                        <>
                          <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-3">
                            <div className="flex items-center justify-between gap-2">
                              <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                                Número Express
                              </p>
                              <Copiar valor={metodoEscolhido.credencial} rotulo="Express" />
                            </div>
                            <p className="mt-2 break-all text-[17px] font-medium tracking-wide text-[#F5F5F5]">
                              {metodoEscolhido.credencial}
                            </p>
                          </div>
                        </>
                      )}
                      {metodoEscolhido.titular && (
                        <p className="break-words text-[12px] leading-relaxed text-[#C9C9C9]">
                          <span className="text-[#7A7A7A]">Titular: </span>
                          {metodoEscolhido.titular}
                        </p>
                      )}
                      {metodoEscolhido.instrucoes && (
                        <p className="text-[11px] leading-relaxed text-[#8A8A8A]">
                          {metodoEscolhido.instrucoes}
                        </p>
                      )}
                    </div>
                  </div>
                )}

                {dados.mensagem && (
                  <p className="mt-3 rounded-lg border border-[#2A2A2A] bg-[#111111] p-3 text-[11px] leading-relaxed text-[#A3A3A3]">
                    {dados.mensagem}
                  </p>
                )}
              </>
            ) : dados ? (
              // Base ainda sem 0055: mantém os dados antigos legíveis.
              <div className="mt-3 space-y-3">
                <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-3">
                  <div className="flex items-center justify-between gap-2">
                    <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">Express</p>
                    <Copiar valor={dados.express} rotulo="Express" />
                  </div>
                  <p className="mt-2 break-all text-[16px] font-medium text-[#F5F5F5]">
                    {dados.express}
                  </p>
                </div>
                <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-3">
                  <div className="flex items-center justify-between gap-2">
                    <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">IBAN</p>
                    <Copiar valor={dados.iban} rotulo="IBAN" />
                  </div>
                  <p className="mt-2 break-all font-mono text-[13.5px] leading-relaxed tracking-wide text-[#F5F5F5] sm:text-[14px]">
                    {dados.iban}
                  </p>
                </div>
                <p className="break-words text-[12px] leading-relaxed text-[#C9C9C9]">
                  <span className="text-[#7A7A7A]">Titular: </span>
                  {dados.titular}
                </p>
              </div>
            ) : (
              <p className="mt-3 text-[12px] text-[#7A7A7A]">A carregar dados bancários…</p>
            )}
          </div>

          {!soLeitura && (
            <div className="mt-5 border-t border-[#262626] pt-4">
              {taxaPorValidar ? (
                <div className="rounded-xl border border-[#D4A017]/35 bg-[#D4A017]/5 p-3 text-[12px] leading-relaxed text-[#D4A017]">
                  <strong className="font-semibold">Pagamento ainda não disponível.</strong> A taxa
                  de entrega está a ser definida pela equipa INUKA. Será informado do valor, da
                  descrição e do novo total antes de efectuar o pagamento.
                </div>
              ) : totalPorConfirmar ? (
                <div className="rounded-xl border border-[#D4A017]/35 bg-[#D4A017]/5 p-3 text-[12px] leading-relaxed text-[#D4A017]">
                  Confirme primeiro o novo total da encomenda para poder enviar o comprovativo.
                </div>
              ) : (
                <>
                  <label className="flex cursor-pointer items-center gap-2 text-[13px] font-medium text-[#EDEDED]">
                    <Upload className="h-4 w-4 text-[#22C55E]" />
                    Enviar comprovativo de pagamento
                    <input
                      ref={inputRef}
                      type="file"
                      accept="image/jpeg,image/png,application/pdf,.jpg,.jpeg,.png,.pdf"
                      onChange={escolher}
                      className="hidden"
                    />
                  </label>
                  <button
                    type="button"
                    onClick={() => inputRef.current?.click()}
                    className="mt-3 flex w-full flex-col items-center justify-center gap-1 rounded-xl border border-dashed border-[#3A3A3A] bg-[#0F0F0F] px-4 py-5 text-center transition hover:border-[#D4A017]/60"
                  >
                    <FileText className="h-5 w-5 text-[#8A8A8A]" />
                    <span className="text-[13px] font-medium text-[#E5E5E5]">
                      {ficheiro ? ficheiro.name : "Carregar comprovativo"}
                    </span>
                    <span className="text-[11px] text-[#7A7A7A]">
                      Imagem ou PDF do comprovativo · até 10 MB
                    </span>
                  </button>

                  {erro && (
                    <p className="mt-2 text-[12px] leading-relaxed text-red-300">{erro}</p>
                  )}

                  <button
                    onClick={enviar}
                    disabled={!ficheiro || aTrabalhar || !podeEnviar}
                    className="mt-3 w-full rounded-lg bg-[#D4A017] py-3 text-[13px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-45"
                  >
                    {aTrabalhar
                      ? "A enviar…"
                      : pagamentoConfirmado
                        ? "Pagamento confirmado"
                        : pendenteValidacao
                          ? "Em validação pela equipa INUKA"
                          : "JÁ EFECTUEI O PAGAMENTO"}
                  </button>
                  <p className="mt-3 text-[11px] leading-relaxed text-[#8A8A8A]">
                    {dados?.instrucoes ??
                      "Após efectuar o pagamento, carregue o comprovativo. A equipa INUKA verificará manualmente a operação."}
                  </p>
                </>
              )}
              {erro && (taxaPorValidar || totalPorConfirmar) && (
                <p className="mt-2 text-[12px] leading-relaxed text-red-300">{erro}</p>
              )}
            </div>
          )}
        </>
      ) : (
        <div className="mt-5 border-t border-[#262626] pt-4">
          <p className="flex items-start gap-2 text-[12.5px] leading-relaxed text-[#C9C9C9]">
            <Store className="mt-0.5 h-4 w-4 shrink-0 text-[#D4A017]" />
            {estado.financial_status === "PAGAMENTO_DISPENSADO"
              ? "Pagamento combinado autorizado pela gestão INUKA. Não precisa de comprovativo."
              : "Pagamento combinado com o representante INUKA. Não precisa de comprovativo nem é marcado como pago antes da confirmação."}
          </p>
          {estado.payment_authorized_by && (
            <p className="mt-2 text-[11px] text-[#7A7A7A]">
              Autorização concedida pela gestão INUKA
              {estado.payment_authorized_at
                ? ` em ${new Date(estado.payment_authorized_at).toLocaleDateString("pt-PT")}`
                : ""}
              .
            </p>
          )}
          {estado.assigned_representative_id && (
            <p className="mt-1 text-[11px] text-[#7A7A7A]">
              Representante responsável já associado à encomenda.
            </p>
          )}
        </div>
      )}

      {provas.length > 0 && (
        <div className="mt-5 border-t border-[#262626] pt-4">
          <p className="mb-2 text-[11px] uppercase tracking-wider text-[#7A7A7A]">
            Comprovativos enviados
          </p>
          <div className="space-y-2">
            {provas.map((p) => (
              <div
                key={p.id}
                className="flex flex-wrap items-center gap-2 rounded-lg bg-[#0F0F0F] px-3 py-2"
              >
                <FileText className="h-4 w-4 shrink-0 text-[#8A8A8A]" />
                <span className="min-w-0 flex-1 truncate text-[12px] text-[#E5E5E5]">
                  {p.file_name}
                  {p.metodo_pagamento_nome && (
                    <span className="text-[#7A7A7A]"> · {p.metodo_pagamento_nome}</span>
                  )}
                </span>
                <span className="text-[10px] text-[#7A7A7A]">
                  {new Date(p.submitted_at).toLocaleString("pt-PT")}
                </span>
                <button
                  onClick={() => ver(p)}
                  className="text-[11px] font-medium text-[#D4A017] hover:underline"
                >
                  Ver
                </button>
              </div>
            ))}
          </div>
        </div>
      )}

      {visProva && (
        <div className="mt-3 rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-3">
          {visProva.tipo === "application/pdf" ? (
            <iframe src={visProva.url} title="Comprovativo" className="h-72 w-full rounded" />
          ) : (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={visProva.url} alt="Comprovativo" className="max-h-96 w-full rounded object-contain" />
          )}
          <a
            href={visProva.url}
            target="_blank"
            rel="noreferrer"
            className="mt-2 inline-block text-[11px] text-[#D4A017] hover:underline"
          >
            Abrir em novo separador
          </a>
        </div>
      )}

      {aTrabalhar && !ficheiro && (
        <p className="mt-3 flex items-center gap-2 text-[11px] text-[#8A8A8A]">
          <Loader2 className="h-3.5 w-3.5 animate-spin" /> A actualizar…
        </p>
      )}
    </section>
  );
}
