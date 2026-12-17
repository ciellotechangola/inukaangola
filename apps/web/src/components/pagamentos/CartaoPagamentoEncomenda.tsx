"use client";

import { useEffect, useRef, useState, type ChangeEvent } from "react";
import {
  AlertCircle,
  Check,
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

function Copiar({ valor, rotulo }: { valor: string; rotulo: string }) {
  const [copiado, setCopiado] = useState(false);
  return (
    <button
      type="button"
      onClick={async () => {
        try {
          await navigator.clipboard.writeText(valor.replace(/\s/g, ""));
          setCopiado(true);
          setTimeout(() => setCopiado(false), 1800);
        } catch {
          /* browser sem permissão: o número continua visível para copiar à mão */
        }
      }}
      className="inline-flex shrink-0 items-center gap-1.5 rounded-lg border border-[#3A3A3A] px-2.5 py-1.5 text-[11px] text-[#C9C9C9] transition hover:border-[#D4A017] hover:text-[#D4A017]"
      aria-label={`Copiar ${rotulo}`}
    >
      {copiado ? <Check className="h-3.5 w-3.5" /> : <Copy className="h-3.5 w-3.5" />}
      {copiado ? "Copiado" : "Copiar"}
    </button>
  );
}

/**
 * Cartão de pagamento reutilizável: checkout, área do cliente e conversa
 * gestor↔cliente. Nunca escreve estado financeiro directamente — só chama
 * RPCs que validam quem pode fazer o quê.
 */
export default function CartaoPagamentoEncomenda({
  estado,
  clienteNome,
  soLeitura = false,
  aoActualizar,
}: Props) {
  const [dados, setDados] = useState<DadosPagamento | null>(null);
  const [provas, setProvas] = useState<Comprovativo[]>([]);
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
    } catch {
      /* o cartão continua legível mesmo sem os dados bancários */
    }
  };

  useEffect(() => {
    void Promise.resolve().then(carregar);
    // Só recarrega quando a encomenda ou o seu estado financeiro muda.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [estado.id, estado.financial_status]);

  const valorProdutos =
    estado.delivery_fee_pendente
      ? estado.total_amount
      : Math.max(estado.total_amount - estado.delivery_fee, 0);
  const exigeProva = estado.payment_policy === "pagamento_antecipado";
  const pendenteValidacao = ["COMPROVATIVO_ENVIADO", "EM_VALIDACAO"].includes(
    estado.financial_status
  );
  const podeEnviar =
    !soLeitura &&
    exigeProva &&
    !["PAGO_CONFIRMADO"].includes(estado.financial_status) &&
    !["cancelled", "delivered", "completed"].includes(estado.status ?? "");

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
    setErro("");
    setATrabalhar(true);
    try {
      await submeterComprovativo(estado.id, ficheiro);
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
    <section className="rounded-2xl border border-[#2A2A2A] bg-[#141414] p-4 sm:p-5">
      <header className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h3 className="flex items-center gap-2 text-[15px] font-medium text-[#F5F5F5]">
            <CreditCard className="h-4 w-4 text-[#D4A017]" />
            Pagamento da encomenda
          </h3>
          <p className="mt-1 truncate text-[11px] text-[#7A7A7A]">
            {clienteNome
              ? `Cliente: ${clienteNome} · `
              : ""}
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
      <p className="mt-1.5 text-[11px] text-[#7A7A7A]">
        Produtos: {formatCurrency(valorProdutos)}
        {estado.delivery_fee_pendente
          ? " · taxa de entrega por definir (não incluída)"
          : estado.delivery_fee > 0
            ? ` · entrega: ${formatCurrency(estado.delivery_fee)}`
            : " · sem taxa de transporte"}
      </p>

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
              Transferência bancária ou Express
            </p>
            {dados ? (
              <div className="mt-3 space-y-3">
                <div className="flex items-center justify-between gap-3">
                  <div>
                    <p className="text-[11px] uppercase tracking-wider text-[#7A7A7A]">Express</p>
                    <p className="mt-0.5 text-[15px] text-[#F5F5F5]">{dados.express}</p>
                  </div>
                  <Copiar valor={dados.express} rotulo="Express" />
                </div>
                <div className="h-px bg-[#262626]" />
                <div className="flex items-center justify-between gap-3">
                  <div className="min-w-0">
                    <p className="text-[11px] uppercase tracking-wider text-[#7A7A7A]">IBAN</p>
                    <p className="mt-0.5 break-all text-[15px] text-[#F5F5F5]">{dados.iban}</p>
                  </div>
                  <Copiar valor={dados.iban} rotulo="IBAN" />
                </div>
                <div className="h-px bg-[#262626]" />
                <p className="text-[12px] text-[#C9C9C9]">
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
                  Imagem ou PDF do comprovativo bancário · até 10 MB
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
                  : pendenteValidacao
                    ? "Em validação pela equipa INUKA"
                    : "JÁ EFECTUEI O PAGAMENTO"}
              </button>
              {dados && (
                <p className="mt-3 text-[11px] leading-relaxed text-[#8A8A8A]">
                  {dados.instrucoes}
                </p>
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
