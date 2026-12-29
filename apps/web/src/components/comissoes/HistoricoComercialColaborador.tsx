import { formatCurrency } from "@/lib/utils";

interface Totais {
  ano: number;
  vendas_count: number;
  vendas_valor: number | string;
  unidades: number;
  comissao_valor: number | string;
  comissao_paga: number | string;
  premios: number;
  premios_valor: number | string;
}

export interface HistoricoColaboradorDados {
  ano: number;
  ano_anterior: number;
  ciclo: {
    dia_inicio: number;
    renovacao_mensal_dia: number;
    ano_comercial: number;
    renovada: boolean;
  };
  totais: Totais;
  totais_ano_anterior: Totais;
  financeiro_preservado: {
    comissao_acumulada: number | string;
    levantamentos_acumulados: number | string;
    reiniciado: boolean;
  };
}

const n = (v: unknown) => Number(v ?? 0);

/**
 * Cartão de leitura do histórico comercial individual (0066).
 *
 * Mostra o ano comercial corrente, a comparação com o ano anterior arquivado e
 * a comissão acumulada — que nunca é reiniciada na renovação mensal ou anual.
 */
export default function HistoricoComercialColaborador({
  dados,
}: {
  dados: HistoricoColaboradorDados;
}) {
  const { totais, totais_ano_anterior: ant, financeiro_preservado: fin } = dados;

  return (
    <section className="rounded-xl border border-[#2E2A1C] bg-[#141414] p-4 sm:p-5">
      <div className="mb-3 flex flex-wrap items-baseline justify-between gap-2">
        <div>
          <p className="text-[10px] font-semibold uppercase tracking-[0.18em] text-[#D4A017]">
            Histórico comercial · {dados.ano}
          </p>
          <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
            Ano comercial {dados.ciclo.ano_comercial} · indicadores renovados ao dia{" "}
            {dados.ciclo.renovacao_mensal_dia} de cada mês
          </p>
        </div>
        <span className="rounded-full border border-[#2F6B45] bg-[#0F2A18] px-2.5 py-0.5 text-[10px] text-[#86EFAC]">
          Saldos preservados
        </span>
      </div>

      <div className="grid gap-2.5 sm:grid-cols-3">
        <div className="rounded-lg border border-[#2A2A2A] bg-[#191919] p-3">
          <p className="text-[10px] uppercase tracking-wider text-[#8A8A8A]">
            Vendas de {dados.ano}
          </p>
          <p className="mt-1 text-base font-semibold text-[#F5F5F5]">
            {formatCurrency(n(totais.vendas_valor))}
          </p>
          <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
            {ant.ano}: {formatCurrency(n(ant.vendas_valor))} · {n(totais.vendas_count)} vendas
          </p>
        </div>
        <div className="rounded-lg border border-[#2A2A2A] bg-[#191919] p-3">
          <p className="text-[10px] uppercase tracking-wider text-[#8A8A8A]">
            Comissões de {dados.ano}
          </p>
          <p className="mt-1 text-base font-semibold text-[#F5F5F5]">
            {formatCurrency(n(totais.comissao_valor))}
          </p>
          <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
            {ant.ano}: {formatCurrency(n(ant.comissao_valor))} · {n(totais.premios)} prémios
          </p>
        </div>
        <div className="rounded-lg border border-[#2F6B45]/60 bg-[#0F2A18]/60 p-3">
          <p className="text-[10px] uppercase tracking-wider text-[#86EFAC]">
            Comissão acumulada (não reiniciada)
          </p>
          <p className="mt-1 text-base font-semibold text-[#F5F5F5]">
            {formatCurrency(n(fin.comissao_acumulada))}
          </p>
          <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
            Levantamentos: {formatCurrency(n(fin.levantamentos_acumulados))}
          </p>
        </div>
      </div>
    </section>
  );
}
