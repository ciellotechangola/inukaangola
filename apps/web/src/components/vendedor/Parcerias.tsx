"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Building2, Loader2, Send } from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import {
  COR_ESTADO,
  ROTULO_ESTADO,
  dataCurta,
  formatarTaxa,
  registarSolicitacao,
  type EstadoSolicitacao,
} from "@/lib/produtividade";

const ENTRADA =
  "w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none";
const ROTULO = "mb-1 block text-[10px] uppercase tracking-wider text-[#8A8A8A]";

export interface Parceria {
  id: string;
  referencia: string;
  empresa_nome: string;
  descricao: string;
  estado: EstadoSolicitacao;
  valor_proposta: number;
  valor_pago: number;
  comissao_taxa: number;
  comissao_valor: number;
  comissao_estado: "sem_comissao" | "pendente" | "paga" | "anulada";
  motivo_rejeicao: string | null;
  created_at: string;
  pago_em: string | null;
}

/**
 * Parcerias empresariais do colaborador.
 *
 * O colaborador REGISTA; quem aprova e quem confirma o pagamento é a gestão.
 * A comissão é 15% do que a empresa pagar — por isso o cartão mostra sempre os
 * dois números (proposta e pago) e nunca só a promessa.
 */
export default function Parcerias({
  total,
  porReceber,
  linhas,
}: {
  total: number;
  porReceber: number;
  linhas: Parceria[];
}) {
  const router = useRouter();
  const [aberto, setAberto] = useState(false);
  const [aGravar, setAGravar] = useState(false);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");

  const [empresa, setEmpresa] = useState("");
  const [nif, setNif] = useState("");
  const [contacto, setContacto] = useState("");
  const [telefone, setTelefone] = useState("");
  const [email, setEmail] = useState("");
  const [descricao, setDescricao] = useState("");
  const [valor, setValor] = useState("");
  const [notas, setNotas] = useState("");

  function limpar() {
    setEmpresa("");
    setNif("");
    setContacto("");
    setTelefone("");
    setEmail("");
    setDescricao("");
    setValor("");
    setNotas("");
  }

  async function submeter() {
    setErro("");
    setAviso("");

    const v = Number(valor.replace(",", "."));
    if (!empresa.trim()) return setErro("Indique o nome da empresa.");
    if (!descricao.trim()) return setErro("Descreva o fornecimento ou o contrato.");
    if (!Number.isFinite(v) || v <= 0) return setErro("Indique o valor da proposta.");

    setAGravar(true);
    try {
      const r = await registarSolicitacao({
        empresa,
        descricao,
        valor: v,
        nif,
        contacto,
        telefone,
        email,
        notas,
      });
      setAviso(`Solicitação ${r.referencia} registada. Aguarda aprovação da gestão.`);
      limpar();
      setAberto(false);
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível registar.");
    } finally {
      setAGravar(false);
    }
  }

  return (
    <div className="space-y-6">
      <div className="grid gap-4 sm:grid-cols-2">
        <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
          <p className="text-[10px] uppercase tracking-wide text-[#525252]">Comissões de parceria</p>
          <p className="mt-1 text-2xl font-light text-[#D4A017]">{formatCurrency(total)}</p>
          <p className="mt-1 text-[11px] text-[#6F6F6F]">
            {porReceber > 0
              ? `${formatCurrency(porReceber)} por transferir`
              : "Tudo transferido"}
          </p>
        </div>

        <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
          <p className="text-[10px] uppercase tracking-wide text-[#525252]">Como funciona</p>
          <p className="mt-1 text-[13px] leading-relaxed text-[#A3A3A3]">
            Registe o contacto com a empresa. A gestão aprova e, quando o pagamento entrar,
            recebe <strong className="text-[#D4A017]">15 % do valor pago</strong>. Sobre a
            proposta, não se paga comissão nenhuma.
          </p>
        </div>
      </div>

      {(erro || aviso) && (
        <p
          className={`rounded-lg border p-3 text-xs ${
            erro
              ? "border-[#4A2020] bg-[#2A1010] text-[#F87171]"
              : "border-[#1F3D2B] bg-[#0F1F16] text-[#6EE7A0]"
          }`}
        >
          {erro || aviso}
        </p>
      )}

      <div className="flex items-center justify-between gap-3">
        <h2 className="text-sm font-medium text-[#F5F5F5]">As minhas solicitações</h2>
        <button
          onClick={() => {
            setAberto((a) => !a);
            setErro("");
            setAviso("");
          }}
          className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-2 text-xs font-medium text-[#111111] transition hover:bg-[#FFD76A]"
        >
          <Building2 className="h-3.5 w-3.5" />
          {aberto ? "Fechar" : "Nova solicitação"}
        </button>
      </div>

      {aberto && (
        <section className="rounded-xl border border-[#D4A017]/30 bg-gradient-to-br from-[#1A1A1A] to-[#121212] p-5">
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="block sm:col-span-2">
              <span className={ROTULO}>Empresa *</span>
              <input
                value={empresa}
                onChange={(e) => setEmpresa(e.target.value)}
                placeholder="Nome da empresa"
                className={ENTRADA}
              />
            </label>

            <label className="block">
              <span className={ROTULO}>NIF</span>
              <input value={nif} onChange={(e) => setNif(e.target.value)} className={ENTRADA} />
            </label>

            <label className="block">
              <span className={ROTULO}>Pessoa de contacto</span>
              <input
                value={contacto}
                onChange={(e) => setContacto(e.target.value)}
                className={ENTRADA}
              />
            </label>

            <label className="block">
              <span className={ROTULO}>Telefone</span>
              <input
                value={telefone}
                onChange={(e) => setTelefone(e.target.value)}
                placeholder="+244…"
                className={ENTRADA}
              />
            </label>

            <label className="block">
              <span className={ROTULO}>Email</span>
              <input
                type="email"
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                className={ENTRADA}
              />
            </label>

            <label className="block sm:col-span-2">
              <span className={ROTULO}>O que vai ser fornecido *</span>
              <textarea
                value={descricao}
                onChange={(e) => setDescricao(e.target.value)}
                rows={3}
                placeholder="Produtos, quantidades, prazo de entrega…"
                className={ENTRADA}
              />
            </label>

            <label className="block">
              <span className={ROTULO}>Valor da proposta (AOA) *</span>
              <input
                type="number"
                min={1}
                value={valor}
                onChange={(e) => setValor(e.target.value)}
                className={ENTRADA}
              />
            </label>

            <label className="block">
              <span className={ROTULO}>Notas</span>
              <input
                value={notas}
                onChange={(e) => setNotas(e.target.value)}
                className={ENTRADA}
              />
            </label>
          </div>

          <div className="mt-4 flex items-center justify-between gap-3">
            <p className="text-[11px] text-[#6F6F6F]">
              A comissão de {formatarTaxa(0.15)} só é calculada sobre o valor que a empresa pagar.
            </p>
            <button
              onClick={submeter}
              disabled={aGravar}
              className="inline-flex items-center gap-2 rounded-lg bg-[#D4A017] px-4 py-2 text-sm font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
            >
              {aGravar ? (
                <Loader2 className="h-4 w-4 animate-spin" />
              ) : (
                <Send className="h-4 w-4" />
              )}
              Registar
            </button>
          </div>
        </section>
      )}

      {linhas.length === 0 ? (
        <p className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-6 text-sm text-[#525252]">
          Ainda não registou nenhuma parceria empresarial.
        </p>
      ) : (
        <ul className="space-y-3">
          {linhas.map((l) => (
            <li key={l.id} className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="text-sm text-[#F5F5F5]">{l.empresa_nome}</span>
                    <span
                      className={`rounded border px-1.5 py-0.5 text-[10px] ${COR_ESTADO[l.estado]}`}
                    >
                      {ROTULO_ESTADO[l.estado]}
                    </span>
                    <span className="font-mono text-[10px] text-[#525252]">{l.referencia}</span>
                  </div>
                  <p className="mt-1 text-[11px] text-[#8A8A8A]">{l.descricao}</p>
                  <p className="mt-1 text-[11px] text-[#525252]">{dataCurta(l.created_at)}</p>
                  {l.motivo_rejeicao && (
                    <p className="mt-1 text-[11px] text-[#F87171]">{l.motivo_rejeicao}</p>
                  )}
                </div>

                <div className="text-right">
                  <p className="text-[10px] uppercase tracking-wide text-[#525252]">Proposta</p>
                  <p className="text-sm text-[#F5F5F5]">{formatCurrency(l.valor_proposta)}</p>
                  {l.valor_pago > 0 && (
                    <p className="mt-1 text-[11px] text-[#6EE7A0]">
                      pago: {formatCurrency(l.valor_pago)}
                    </p>
                  )}
                  {l.comissao_valor > 0 && (
                    <p className="text-[11px] text-[#D4A017]">
                      comissão: {formatCurrency(l.comissao_valor)}
                      {l.comissao_estado === "paga" ? " (transferida)" : " (por transferir)"}
                    </p>
                  )}
                </div>
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
