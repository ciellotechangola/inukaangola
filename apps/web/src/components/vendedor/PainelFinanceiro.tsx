import Link from "next/link";
import {
  ArrowDownToLine,
  BadgeCheck,
  Clock3,
  Coins,
  TrendingUp,
  Trophy,
  Wallet,
} from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import {
  mensagemSituacao,
  progressoVendas,
  type ResumoLevantamento,
} from "@/lib/levantamentos";
import { formatarTaxa } from "@/lib/comissoes";

/**
 * O dinheiro do colaborador, por ordem de importância.
 *
 * A pergunta que ele faz ao abrir a área é sempre a mesma — «quanto é que eu já
 * ganhei e quanto é que posso levantar?». A resposta tem três degraus, e o
 * desenho tem de os mostrar como degraus, não como três números iguais:
 *
 *   TOTAL DE COMISSÕES      tudo o que as vendas já geraram
 *        ↓ (o que falta é de clientes que ainda não pagaram)
 *   SALDO CONTABILÍSTICO    o que está confirmado e ainda na conta
 *        ↓ (o que está pedido fica reservado)
 *   DISPONÍVEL              o que se pode levantar agora
 *
 * Por isso o total e o contabilístico são os dois cartões grandes do topo, e o
 * disponível aparece no botão — é o número que leva a uma acção.
 */
export default function PainelFinanceiro({
  resumo,
  vendasValor,
  vendasCount,
  premios,
}: {
  resumo: ResumoLevantamento;
  /** Volume vendido (não é dinheiro do colaborador — é desempenho). */
  vendasValor: number;
  vendasCount: number;
  /** Prémios recebidos, para o atalho da aba. */
  premios?: { quantidade: number; nao_vistos: number; total: number };
}) {
  const progresso = progressoVendas(resumo);
  const temPedido = resumo.reservado > 0;

  return (
    <section className="mb-6">
      {/* ---------- Os dois números que a pessoa quer ver primeiro ---------- */}
      <div className="grid gap-3 lg:grid-cols-5">
        <div className="relative overflow-hidden rounded-2xl border border-[#D4A017]/35 bg-gradient-to-br from-[#241E0E] via-[#1B1810] to-[#141414] p-5 sm:p-6 lg:col-span-3">
          <div
            aria-hidden
            className="pointer-events-none absolute -right-10 -top-10 h-40 w-40 rounded-full bg-[#D4A017]/10 blur-2xl"
          />
          <div className="relative">
            <p className="flex items-center gap-1.5 text-[10px] uppercase tracking-[0.18em] text-[#B9A15A]">
              <Coins size={12} />
              Total de comissões
            </p>
            <p className="mt-2 text-4xl font-light leading-none text-[#FFD76A] sm:text-5xl">
              {formatCurrency(resumo.total_ganho)}
            </p>
            <p className="mt-3 text-[11px] leading-relaxed text-[#A3A3A3]">
              Tudo o que as suas vendas já geraram — comissões confirmadas e por confirmar.
              <span className="text-[#6F6F6F]"> Comissão de {formatarTaxa(resumo.taxa)} por produto.</span>
            </p>

            <div className="mt-4 flex flex-wrap gap-2">
              <Selo
                icone={<TrendingUp size={11} />}
                texto={`${vendasCount} venda${vendasCount === 1 ? "" : "s"}`}
              />
              <Selo
                icone={<Wallet size={11} />}
                texto={`${formatCurrency(vendasValor)} vendidos`}
                suave
              />
              {premios && premios.quantidade > 0 && (
                <Selo
                  icone={<Trophy size={11} />}
                  texto={`${premios.quantidade} prémio${premios.quantidade === 1 ? "" : "s"}`}
                  dourado
                />
              )}
            </div>
          </div>
        </div>

        <div className="relative overflow-hidden rounded-2xl border border-[#2E2E2E] bg-[#161616] p-5 sm:p-6 lg:col-span-2">
          <div
            aria-hidden
            className="pointer-events-none absolute -bottom-12 -right-8 h-36 w-36 rounded-full bg-[#4ADE80]/5 blur-2xl"
          />
          <p className="flex items-center gap-1.5 text-[10px] uppercase tracking-[0.18em] text-[#8A8A8A]">
            <BadgeCheck size={12} />
            Saldo contabilístico
          </p>
          <p className="mt-2 text-3xl font-light leading-none text-[#F5F5F5] sm:text-4xl">
            {formatCurrency(resumo.saldo_contabilistico)}
          </p>
          <p className="mt-3 text-[11px] leading-relaxed text-[#8A8A8A]">
            Comissões confirmadas e ainda na sua conta — depois de descontar o que já recebeu.
            <span className="text-[#6F6F6F]"> Não é o mesmo que disponível para levantar.</span>
          </p>
          {resumo.total_pago > 0 && (
            <p className="mt-3 text-[10px] uppercase tracking-wide text-[#525252]">
              {formatCurrency(resumo.total_pago)} já levantado
            </p>
          )}
        </div>
      </div>

      {/* ---------- Os três números de apoio ---------- */}
      <div className="mt-3 grid gap-3 sm:grid-cols-3">
        <Mini
          rotulo="Disponível para levantar"
          valor={formatCurrency(resumo.disponivel)}
          detalhe={
            resumo.reservado > 0
              ? `${formatCurrency(resumo.reservado)} reservado`
              : "pronto a levantar"
          }
          tom="ouro"
          icone={<ArrowDownToLine size={12} />}
        />
        <Mini
          rotulo="Comissões pendentes"
          valor={formatCurrency(resumo.comissoes_pendentes)}
          detalhe={
            resumo.vendas_pendentes > 0
              ? `${resumo.vendas_pendentes} venda${resumo.vendas_pendentes === 1 ? "" : "s"} à espera do cliente`
              : "nada por confirmar"
          }
          tom="ambar"
          icone={<Clock3 size={12} />}
        />
        <Mini
          rotulo="Total já levantado"
          valor={formatCurrency(resumo.total_pago)}
          detalhe={
            resumo.pago_em_despesas > 0
              ? `${formatCurrency(resumo.pago_em_despesas)} em despesas da INUKA`
              : "dinheiro recebido"
          }
          tom="neutro"
          icone={<Wallet size={12} />}
        />
      </div>

      {/* ---------- À espera da gestão (0042) ---------- */}
      {resumo.vendas_por_validar > 0 && (
        <p className="mt-3 rounded-xl border border-[#4A3F1F] bg-[#241E0E]/60 px-4 py-3 text-[11px] leading-relaxed text-[#FFD76A]">
          Tens {resumo.vendas_por_validar} produto
          {resumo.vendas_por_validar === 1 ? "" : "s"} à espera de validação da gestão (
          {formatCurrency(resumo.valor_por_validar)}). Ainda não contam como venda nem como
          comissão.
        </p>
      )}

      {/* ---------- O botão: a única acção desta secção ---------- */}
      <div className="mt-3 rounded-2xl border border-[#D4A017]/40 bg-[#1A1A1A] p-5">
        <div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
          <div className="min-w-0">
            <p
              className={`flex items-center gap-1.5 text-sm ${
                resumo.situacao === "elegivel" ? "text-[#4ADE80]" : "text-[#FFD76A]"
              }`}
            >
              {resumo.situacao === "elegivel" ? (
                <BadgeCheck size={14} />
              ) : (
                <Clock3 size={14} />
              )}
              {mensagemSituacao(resumo)}
            </p>

            <p className="mt-1 text-[11px] text-[#8A8A8A]">
              {resumo.vendas_validas} de {resumo.vendas_minimas} vendas válidas
              {resumo.vendas_pendentes > 0
                ? ` · ${resumo.vendas_pagas} já pagas pelo cliente`
                : ""}
              {temPedido
                ? ` · ${formatCurrency(resumo.reservado)} reservado num pedido em curso`
                : ""}
            </p>

            <div className="mt-2 h-1.5 w-full max-w-xs overflow-hidden rounded-full bg-[#262626]">
              <div
                className={`h-full rounded-full transition-all duration-500 ${
                  resumo.habilitado ? "bg-[#4ADE80]" : "bg-[#D4A017]"
                }`}
                style={{ width: `${progresso}%` }}
              />
            </div>
          </div>

          <Link
            href="/vendedor/levantamentos"
            aria-disabled={!resumo.pode_levantar}
            className={`shrink-0 rounded-xl px-6 py-3 text-center text-xs font-semibold tracking-[0.12em] transition ${
              resumo.pode_levantar
                ? "bg-[#D4A017] text-[#111111] hover:bg-[#FFD76A]"
                : "border border-[#3A3A3A] bg-[#141414] text-[#8A8A8A] hover:border-[#D4A017]/50 hover:text-[#D4A017]"
            }`}
          >
            RETIRAR DINHEIRO
          </Link>
        </div>
      </div>
    </section>
  );
}

function Selo({
  icone,
  texto,
  suave,
  dourado,
}: {
  icone: React.ReactNode;
  texto: string;
  suave?: boolean;
  dourado?: boolean;
}) {
  const cor = dourado
    ? "border-[#D4A017]/40 bg-[#D4A017]/10 text-[#FFD76A]"
    : suave
      ? "border-[#2E2E2E] bg-[#141414] text-[#8A8A8A]"
      : "border-[#3A3220] bg-[#1F1A0B] text-[#D4A017]";
  return (
    <span
      className={`inline-flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-[10px] ${cor}`}
    >
      {icone}
      {texto}
    </span>
  );
}

function Mini({
  rotulo,
  valor,
  detalhe,
  tom,
  icone,
}: {
  rotulo: string;
  valor: string;
  detalhe: string;
  tom: "ouro" | "ambar" | "neutro";
  icone: React.ReactNode;
}) {
  const estilos = {
    ouro: {
      caixa: "border-[#D4A017]/40 bg-[#1F1A0B]",
      rotulo: "text-[#B9A15A]",
      valor: "text-[#FFD76A]",
      detalhe: "text-[#8A7A3F]",
    },
    ambar: {
      caixa: "border-[#4A3F1F] bg-[#1B1810]",
      rotulo: "text-[#8A7A3F]",
      valor: "text-[#D4A017]",
      detalhe: "text-[#6F6231]",
    },
    neutro: {
      caixa: "border-[#262626] bg-[#1A1A1A]",
      rotulo: "text-[#6F6F6F]",
      valor: "text-[#E5E5E5]",
      detalhe: "text-[#525252]",
    },
  }[tom];

  return (
    <div className={`rounded-xl border p-4 transition hover:border-[#D4A017]/30 ${estilos.caixa}`}>
      <p className={`flex items-center gap-1.5 text-[10px] uppercase tracking-wide ${estilos.rotulo}`}>
        {icone}
        {rotulo}
      </p>
      <p className={`mt-1.5 text-xl font-medium ${estilos.valor}`}>{valor}</p>
      <p className={`mt-1 text-[11px] leading-snug ${estilos.detalhe}`}>{detalhe}</p>
    </div>
  );
}
