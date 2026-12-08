import { CheckCircle2, Gift, TrendingUp } from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import {
  formatarTaxa,
  rotuloEscalao,
  type Escalao,
  type Produtividade,
} from "@/lib/produtividade";

/**
 * O escalão do colaborador no ciclo.
 *
 * Mostra a tabela toda, e não só a taxa actual, por uma razão prática: a
 * pergunta que ele faz é «quanto falta para subir?». Uma percentagem isolada
 * não responde a isso.
 *
 * O aviso do fim não é decoração. A comissão só conta com pagamento
 * confirmado; sem esta frase, quem tem 15 unidades validadas e 8 pagas não
 * entende porque a barra diz 8.
 */
export default function ProdutividadeCiclo({ dados }: { dados: Produtividade }) {
  const { escaloes, unidades_pagas, escalao_atual, proximo_escalao } = dados;
  const proxima = proximo_escalao ?? escalao_atual;

  const inicio = dados.ciclo_inicio
    ? new Date(dados.ciclo_inicio).toLocaleDateString("pt-PT", { day: "2-digit", month: "long" })
    : "";
  const fim = dados.ciclo_fim
    ? new Date(dados.ciclo_fim).toLocaleDateString("pt-PT", { day: "2-digit", month: "long" })
    : "";

  return (
    <section className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
      <div className="mb-4 flex flex-wrap items-start justify-between gap-3">
        <div className="flex items-start gap-3">
          <span className="mt-0.5 rounded-lg bg-[#D4A017]/10 p-2 text-[#D4A017]">
            <TrendingUp className="h-4 w-4" />
          </span>
          <div>
            <h2 className="text-sm font-medium text-[#F5F5F5]">Produtividade do ciclo</h2>
            <p className="mt-0.5 text-[11px] text-[#6F6F6F]">
              {inicio && fim ? `${inicio} → ${fim}` : "Ciclo actual"}
              {dados.posicao && dados.equipa
                ? ` · ${dados.posicao}.º de ${dados.equipa} na província`
                : ""}
            </p>
          </div>
        </div>

        <div className="text-right">
          <p className="text-2xl font-light text-[#D4A017]">{unidades_pagas}</p>
          <p className="text-[10px] uppercase tracking-wide text-[#6F6F6F]">
            unidades confirmadas
          </p>
        </div>
      </div>

      <div className="space-y-1.5">
        {escaloes.map((e) => {
          const activo = escalaoAtual(e, escalao_atual);
          const alcancado = unidades_pagas >= e.min && !activo;

          return (
            <div
              key={`${e.min}-${e.max ?? "fim"}`}
              className={`flex items-center justify-between gap-3 rounded-lg border px-3 py-2 text-sm ${
                activo
                  ? "border-[#D4A017]/50 bg-[#D4A017]/10"
                  : alcancado
                    ? "border-[#1F3D2B] bg-[#0F1F16]/60"
                    : "border-[#262626] bg-[#141414]"
              }`}
            >
              <div className="flex items-center gap-2">
                {alcancado && <CheckCircle2 className="h-3.5 w-3.5 text-[#6EE7A0]" />}
                <span className={activo ? "text-[#F5F5F5]" : "text-[#A3A3A3]"}>
                  {rotuloEscalao(e)} unidades
                </span>
              </div>
              <span
                className={`text-sm font-medium ${
                  activo ? "text-[#FFD76A]" : alcancado ? "text-[#6EE7A0]" : "text-[#6F6F6F]"
                }`}
              >
                {formatarTaxa(e.taxa)}
              </span>
            </div>
          );
        })}
      </div>

      <div className="mt-4">
        <div className="mb-1.5 flex items-baseline justify-between text-[11px]">
          <span className="text-[#8A8A8A]">
            {proximo_escalao
              ? `Faltam ${dados.falta_proximo} unidade${dados.falta_proximo === 1 ? "" : "s"} para ${formatarTaxa(proximo_escalao.taxa)}`
              : "Está no escalão mais alto"}
          </span>
          <span className="text-[#6F6F6F]">{dados.progresso_pct}%</span>
        </div>
        <div className="h-1.5 overflow-hidden rounded-full bg-[#262626]">
          <div
            className="h-full rounded-full bg-[#D4A017] transition-all"
            style={{ width: `${Math.min(Math.max(dados.progresso_pct, 0), 100)}%` }}
          />
        </div>
      </div>

      <div className="mt-4 grid gap-3 sm:grid-cols-2">
        <div className="rounded-lg border border-[#262626] bg-[#141414] px-3 py-2.5">
          <p className="text-[10px] uppercase tracking-wide text-[#525252]">Comissão do ciclo</p>
          <p className="mt-0.5 text-sm font-medium text-[#F5F5F5]">
            {formatCurrency(dados.comissao_ciclo)}
          </p>
          <p className="mt-0.5 text-[10px] text-[#525252]">
            A próxima unidade paga {formatarTaxa(proxima ? proxima.taxa : 0)}
          </p>
        </div>

        <div
          className={`rounded-lg border px-3 py-2.5 ${
            dados.premio_elegivel
              ? "border-[#1F3D2B] bg-[#0F1F16]"
              : "border-[#262626] bg-[#141414]"
          }`}
        >
          <p className="flex items-center gap-1.5 text-[10px] uppercase tracking-wide text-[#525252]">
            <Gift className="h-3 w-3" />
            Prémio de produtividade
          </p>
          <p
            className={`mt-0.5 text-sm font-medium ${
              dados.premio_elegivel ? "text-[#6EE7A0]" : "text-[#A3A3A3]"
            }`}
          >
            {dados.premio_elegivel
              ? "Desbloqueado"
              : `Faltam ${dados.premio_falta} unidades`}
          </p>
          <p className="mt-0.5 text-[10px] text-[#525252]">
            A partir de {dados.premio_unidades} unidades confirmadas
          </p>
        </div>
      </div>

      {dados.unidades_espera > 0 && (
        <p className="mt-3 rounded-lg border border-[#333] bg-[#161616] px-3 py-2 text-[11px] leading-relaxed text-[#8A8A8A]">
          Tem mais <strong className="text-[#A3A3A3]">{dados.unidades_espera}</strong>{" "}
          unidade{dados.unidades_espera === 1 ? "" : "s"} em vendas validadas à espera do
          pagamento ({formatCurrency(dados.valor_espera)}). Só entram no escalão quando o
          pagamento for confirmado.
        </p>
      )}
    </section>
  );
}

function escalaoAtual(e: Escalao, actual: Escalao | null): boolean {
  if (!actual) return false;
  return e.min === actual.min && e.max === actual.max;
}
