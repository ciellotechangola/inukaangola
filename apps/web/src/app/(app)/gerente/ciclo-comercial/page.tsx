import Link from "next/link";
import { redirect } from "next/navigation";
import { createClientServer } from "@/lib/supabase-server";
import { getProfile } from "@/lib/auth";
import { formatCurrency } from "@/lib/utils";

export const dynamic = "force-dynamic";

interface Totais {
  ano: number;
  vendas_valor: number | string;
  vendas_count: number;
  unidades: number;
  comissao_valor: number | string;
  comissao_paga: number | string;
  premios: number;
  premios_valor: number | string;
  metas?: number;
}

interface Mes {
  mes: string;
  vendas_valor: number | string;
  vendas_count: number;
  unidades: number;
  comissao_valor: number | string;
  comissao_paga: number | string;
  premios: number;
  premios_valor: number | string;
  metas: number;
  meta_valor: number | string;
}

interface Historico {
  ano: number;
  ano_anterior: number;
  ano_inicio: string;
  ano_fim: string;
  ciclo: {
    inicio: string;
    fim: string;
    dia_inicio: number;
    renovacao_mensal_dia: number;
    ano_comercial: number;
    ano_comercial_inicio: string;
    renovada: boolean;
  };
  mensal: Mes[];
  totais: Totais;
  totais_ano_anterior: Totais;
  comparacao: {
    vendas_valor_delta: number | string;
    vendas_valor_pct: number | string | null;
    vendas_count_delta: number;
    unidades_delta: number;
    unidades_pct: number | string | null;
    comissao_valor_delta: number | string;
    comissao_valor_pct: number | string | null;
  };
  financeiro_preservado: {
    saldo_contabilistico: number | string;
    activo_total: number | string;
    activo_liquido: number | string;
    stock_unidades: number;
    despesas_acumuladas: number | string;
    levantamentos_acumulados: number | string;
    encomendas_acumuladas: number;
    reiniciado: boolean;
  };
}

const n = (v: unknown) => Number(v ?? 0);
const pct = (v: unknown) =>
  v === null || v === undefined ? "—" : `${n(v) >= 0 ? "+" : ""}${n(v).toLocaleString("pt-PT", { maximumFractionDigits: 1 })}%`;

export default async function CicloComercialPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const profile = await getProfile();
  if (!profile || profile.role !== "manager") redirect("/");

  const sp = await searchParams;
  const bruto = Array.isArray(sp.ano) ? sp.ano[0] : sp.ano;
  const ano = bruto && /^\d{4}$/.test(bruto) ? Number(bruto) : new Date().getFullYear();

  const supabase = await createClientServer();
  const { data, error } = await supabase.rpc("historico_comercial", { p_ano: ano });
  const h = data as Historico | null;

  const anos = [2026, 2027, 2028].filter((a) => a <= new Date().getFullYear() + 1);

  return (
    <main className="mx-auto max-w-6xl px-4 py-10">
      <Link href="/gerente" className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
        ← Painel de gestão
      </Link>

      <div className="mb-8 flex flex-wrap items-end justify-between gap-4">
        <div>
          <p className="text-[10px] font-semibold uppercase tracking-[0.22em] text-[#D4A017]">
            INUKA Angola · Ano comercial
          </p>
          <h1 className="mt-1 text-3xl font-light text-[#F5F5F5]">Ciclo comercial e histórico</h1>
          <p className="mt-1 text-sm text-[#A3A3A3]">
            O ano comercial de 2027 começa a 1 de Janeiro; os indicadores mensais renovam-se ao dia 1
            de cada mês. O histórico e os saldos financeiros acumulados são preservados.
          </p>
        </div>
        <div className="flex flex-wrap gap-1.5">
          {anos.map((a) => (
            <Link
              key={a}
              href={`/gerente/ciclo-comercial?ano=${a}`}
              className={`rounded-full border px-3 py-1 text-xs transition ${
                a === ano
                  ? "border-[#D4A017] text-[#D4A017]"
                  : "border-[#333] text-[#8A8A8A] hover:border-[#D4A017]/60 hover:text-[#D4A017]"
              }`}
            >
              {a}
            </Link>
          ))}
        </div>
      </div>

      {error || !h ? (
        <div className="rounded-xl border border-[#4A2020] bg-[#2A1010] p-5 text-sm text-[#F87171]">
          Não foi possível carregar o histórico comercial. Aplique o patch{" "}
          <code className="text-[#FFD76A]">supabase/PATCH_CICLO_COMERCIAL_2027.sql</code> no SQL
          Editor do Supabase. {error?.message ?? ""}
        </div>
      ) : (
        <div className="space-y-8">
          {/* Estado do ciclo */}
          <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <div className="rounded-xl border border-[#D4A017]/35 bg-[#19150C] p-4">
              <p className="text-[10px] uppercase tracking-[0.16em] text-[#9C8A5E]">
                Ano comercial activo
              </p>
              <p className="mt-1 text-2xl font-bold text-[#E8C766]">{h.ciclo.ano_comercial}</p>
              <p className="mt-1 text-[11px] text-[#8A8A8A]">
                Desde {new Date(h.ciclo.ano_comercial_inicio).toLocaleDateString("pt-PT")}
              </p>
            </div>
            <div className="rounded-xl border border-[#2E2A1C] bg-[#141414] p-4">
              <p className="text-[10px] uppercase tracking-[0.16em] text-[#8A8A8A]">
                Ciclo corrente
              </p>
              <p className="mt-1 text-sm font-semibold text-[#F5F5F5]">
                {new Date(h.ciclo.inicio).toLocaleDateString("pt-PT")} →{" "}
                {new Date(h.ciclo.fim).toLocaleDateString("pt-PT")}
              </p>
              <p className="mt-1 text-[11px] text-[#8A8A8A]">
                Renovação mensal ao dia {h.ciclo.renovacao_mensal_dia}
              </p>
            </div>
            <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-4">
              <p className="text-[10px] uppercase tracking-[0.16em] text-[#8A8A8A]">
                Ano em consulta
              </p>
              <p className="mt-1 text-2xl font-bold text-[#F5F5F5]">{h.ano}</p>
              <p className="mt-1 text-[11px] text-[#8A8A8A]">
                {new Date(h.ano_inicio).toLocaleDateString("pt-PT")} →{" "}
                {new Date(h.ano_fim).toLocaleDateString("pt-PT")}
              </p>
            </div>
            <div className="rounded-xl border border-[#2F6B45] bg-[#0F2A18] p-4">
              <p className="text-[10px] uppercase tracking-[0.16em] text-[#4ADE80]">
                Saldos financeiros
              </p>
              <p className="mt-1 text-sm font-semibold text-[#86EFAC]">
                {h.financeiro_preservado.reiniciado ? "Reiniciados" : "Preservados"}
              </p>
              <p className="mt-1 text-[11px] text-[#8A8A8A]">
                Acumulados, nunca repostos na renovação
              </p>
            </div>
          </section>

          {/* Comparação anual */}
          <section>
            <h2 className="mb-3 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
              Desempenho comercial · {h.ano} vs {h.ano_anterior}
            </h2>
            <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
              <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-4">
                <p className="text-[10px] uppercase tracking-wider text-[#8A8A8A]">Vendas</p>
                <p className="mt-1 text-xl font-bold text-[#F5F5F5]">
                  {formatCurrency(n(h.totais.vendas_valor))}
                </p>
                <p className="mt-1 text-[11px] text-[#8A8A8A]">
                  {h.ano_anterior}: {formatCurrency(n(h.totais_ano_anterior.vendas_valor))} ·{" "}
                  <span className="text-[#E8C766]">{pct(h.comparacao.vendas_valor_pct)}</span>
                </p>
              </div>
              <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-4">
                <p className="text-[10px] uppercase tracking-wider text-[#8A8A8A]">Unidades</p>
                <p className="mt-1 text-xl font-bold text-[#F5F5F5]">{n(h.totais.unidades)}</p>
                <p className="mt-1 text-[11px] text-[#8A8A8A]">
                  {h.ano_anterior}: {n(h.totais_ano_anterior.unidades)} ·{" "}
                  <span className="text-[#E8C766]">{pct(h.comparacao.unidades_pct)}</span>
                </p>
              </div>
              <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-4">
                <p className="text-[10px] uppercase tracking-wider text-[#8A8A8A]">
                  Comissões atribuídas
                </p>
                <p className="mt-1 text-xl font-bold text-[#F5F5F5]">
                  {formatCurrency(n(h.totais.comissao_valor))}
                </p>
                <p className="mt-1 text-[11px] text-[#8A8A8A]">
                  {h.ano_anterior}: {formatCurrency(n(h.totais_ano_anterior.comissao_valor))}
                </p>
              </div>
              <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-4">
                <p className="text-[10px] uppercase tracking-wider text-[#8A8A8A]">
                  Prémios / Metas
                </p>
                <p className="mt-1 text-xl font-bold text-[#F5F5F5]">
                  {n(h.totais.premios)} <span className="text-sm text-[#8A8A8A]">prémios</span>
                </p>
                <p className="mt-1 text-[11px] text-[#8A8A8A]">
                  {n(h.totais.metas ?? 0)} metas · {n(h.totais_ano_anterior.premios)} prémios em{" "}
                  {h.ano_anterior}
                </p>
              </div>
            </div>
          </section>

          {/* Série mensal */}
          <section>
            <h2 className="mb-3 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
              Indicadores mensais de {h.ano}
            </h2>
            <div className="overflow-x-auto rounded-xl border border-[#2A2A2A] bg-[#141414]">
              <table className="w-full min-w-[640px] text-left text-xs">
                <thead className="border-b border-[#2A2A2A] text-[10px] uppercase tracking-wider text-[#8A8A8A]">
                  <tr>
                    <th className="px-4 py-3">Mês</th>
                    <th className="px-4 py-3 text-right">Vendas</th>
                    <th className="px-4 py-3 text-right">Unidades</th>
                    <th className="px-4 py-3 text-right">Comissão</th>
                    <th className="px-4 py-3 text-right">Prémios</th>
                    <th className="px-4 py-3 text-right">Metas</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#242424] text-[#D6D6D6]">
                  {h.mensal.map((m) => (
                    <tr key={m.mes} className="hover:bg-[#1B1B1B]">
                      <td className="px-4 py-2.5 font-medium text-[#F5F5F5]">{m.mes}</td>
                      <td className="px-4 py-2.5 text-right">{formatCurrency(n(m.vendas_valor))}</td>
                      <td className="px-4 py-2.5 text-right">{n(m.unidades)}</td>
                      <td className="px-4 py-2.5 text-right">{formatCurrency(n(m.comissao_valor))}</td>
                      <td className="px-4 py-2.5 text-right">{n(m.premios)}</td>
                      <td className="px-4 py-2.5 text-right">{n(m.metas)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>

          {/* Preservação financeira */}
          <section>
            <h2 className="mb-3 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
              Saldos financeiros acumulados (não reiniciados)
            </h2>
            <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
              {[
                ["Saldo contabilístico", formatCurrency(n(h.financeiro_preservado.saldo_contabilistico))],
                ["Activo total", formatCurrency(n(h.financeiro_preservado.activo_total))],
                ["Activo líquido", formatCurrency(n(h.financeiro_preservado.activo_liquido))],
                ["Stock em unidades", String(h.financeiro_preservado.stock_unidades)],
                ["Despesas acumuladas", formatCurrency(n(h.financeiro_preservado.despesas_acumuladas))],
                ["Levantamentos", formatCurrency(n(h.financeiro_preservado.levantamentos_acumulados))],
                ["Encomendas", String(h.financeiro_preservado.encomendas_acumuladas)],
              ].map(([label, valor]) => (
                <div key={label} className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-3.5">
                  <p className="text-[10px] uppercase tracking-wider text-[#8A8A8A]">{label}</p>
                  <p className="mt-1 text-base font-semibold text-[#F5F5F5]">{valor}</p>
                </div>
              ))}
            </div>
          </section>
        </div>
      )}
    </main>
  );
}
