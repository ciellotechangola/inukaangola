import Link from "next/link";
import {
  AlertTriangle,
  ArrowLeft,
  Boxes,
  Crown,
  History,
  Layers,
  TrendingUp,
  Wallet,
} from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import { rotuloEstadoEncomenda } from "@/lib/estados-encomenda";
import type { GestaoKits as DadosGestao } from "@/lib/kits-revenda";

function pct(valor: number): string {
  return `${valor.toLocaleString("pt-PT", { maximumFractionDigits: 1 })}%`;
}

function dataHora(iso: string): string {
  if (!iso) return "—";
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? "—" : d.toLocaleString("pt-PT");
}

/**
 * Painel de gestão dos cinco kits INUKA Business Partners 2027.
 *
 * Tudo o que aqui aparece (custo INUKA, margens internas, stock para
 * montagem, referências por encomenda) vem de `gestao_kits_revenda()`, que só
 * responde a gestores. O revendedor nunca vê esta informação.
 */
export default function GestaoKits({
  gestao,
  erro,
}: {
  gestao: DadosGestao;
  erro: string;
}) {
  return (
    <div className="pb-10">
      <Link href="/gerente" className="text-xs text-[#6F6F6F] hover:text-[#D4A017]">
        <span className="inline-flex items-center gap-1.5">
          <ArrowLeft className="h-3.5 w-3.5" />
          Painel de gestão
        </span>
      </Link>

      <header className="mt-2 mb-6">
        <p className="text-[10px] font-semibold uppercase tracking-[0.22em] text-[#D4A017]">
          INUKA Business Partners 2027 · gestão interna
        </p>
        <h1 className="mt-1 text-2xl font-light text-[#F5F5F5] sm:text-3xl">
          Kits de revenda
        </h1>
        <p className="mt-1 max-w-3xl text-sm leading-relaxed text-[#A3A3A3]">
          Composição, custos de aquisição, preço ao revendedor, venda final recomendada, margens,
          stock necessário para montagem e referências escolhidas em cada encomenda. Informação
          interna — o revendedor não vê custos nem margens da INUKA.
        </p>
      </header>

      {erro && (
        <div className="mb-6 flex items-start gap-2 rounded-xl border border-[#4A2020] bg-[#2A1010] p-4 text-sm text-[#FCA5A5]">
          <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{erro}</span>
        </div>
      )}

      {/* Totais */}
      <div className="mb-8 grid gap-3 sm:grid-cols-3">
        <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
          <p className="flex items-center gap-1.5 text-[10px] font-semibold uppercase tracking-[0.16em] text-[#9C8A5E]">
            <Boxes className="h-3.5 w-3.5 text-[#D4A017]" />
            Kits activos
          </p>
          <p className="mt-1 text-2xl font-bold text-[#F5F5F5]">{gestao.totais.kits}</p>
        </div>
        <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
          <p className="flex items-center gap-1.5 text-[10px] font-semibold uppercase tracking-[0.16em] text-[#9C8A5E]">
            <TrendingUp className="h-3.5 w-3.5 text-[#D4A017]" />
            Kits vendidos (não cancelados)
          </p>
          <p className="mt-1 text-2xl font-bold text-[#F5F5F5]">{gestao.totais.vendidos}</p>
        </div>
        <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
          <p className="flex items-center gap-1.5 text-[10px] font-semibold uppercase tracking-[0.16em] text-[#9C8A5E]">
            <Wallet className="h-3.5 w-3.5 text-[#D4A017]" />
            Valor vendido em kits
          </p>
          <p className="mt-1 text-2xl font-bold text-[#E8C766]">
            {formatCurrency(gestao.totais.valor_vendido)}
          </p>
        </div>
      </div>

      {gestao.kits.length === 0 && !erro && (
        <div className="rounded-xl border border-dashed border-[#2A2A2A] bg-[#111] px-6 py-12 text-center text-sm text-[#A3A3A3]">
          Ainda não há kits carregados nesta base.
        </div>
      )}

      <div className="space-y-6">
        {gestao.kits.map((kit) => (
          <section
            key={kit.id}
            className="min-w-0 rounded-2xl border border-[#2A2A2A] bg-[#161616] p-4 sm:p-5"
          >
            {/* Cabeçalho do kit */}
            <div className="flex flex-wrap items-start justify-between gap-3">
              <div className="min-w-0">
                <p className="flex items-center gap-1.5 text-[10px] font-semibold uppercase tracking-[0.18em] text-[#D4A017]">
                  <Crown className="h-3.5 w-3.5" />
                  {kit.nivel} · #{kit.ordem}
                </p>
                <h2 className="mt-0.5 text-xl font-bold leading-tight text-[#F5F5F5]">
                  {kit.nome}
                </h2>
                <p className="mt-0.5 text-xs text-[#8A8A8A]">
                  {kit.total_unidades} unidades · slug {kit.slug}
                </p>
              </div>
              <div className="flex flex-wrap items-center gap-2">
                <span
                  className={`rounded-full px-2.5 py-1 text-[10px] font-semibold uppercase tracking-wide ${
                    kit.ativo
                      ? "border border-[#2F6B45] bg-[#0F2A18] text-[#4ADE80]"
                      : "border border-[#4A2020] bg-[#2A1010] text-[#F87171]"
                  }`}
                >
                  {kit.ativo ? "Activo" : "Inactivo"}
                </span>
                <span className="rounded-full border border-[#D4A017]/40 bg-[#D4A017]/10 px-2.5 py-1 text-[10px] font-semibold text-[#FFD76A]">
                  Vendidos: {kit.vendidos}
                </span>
                <span
                  className={`rounded-full px-2.5 py-1 text-[10px] font-semibold ${
                    kit.kits_montaveis > 0
                      ? "border border-[#2F6B45] bg-[#0F2A18] text-[#4ADE80]"
                      : "border border-[#4A2020] bg-[#2A1010] text-[#F87171]"
                  }`}
                >
                  Kits montáveis: {kit.kits_montaveis}
                </span>
              </div>
            </div>

            {/* Valores */}
            <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-5">
              <div className="rounded-xl border border-[#3A3118] bg-[#201A0C]/50 p-3">
                <p className="text-[10px] font-semibold uppercase tracking-[0.14em] text-[#9C8A5E]">
                  Custo INUKA
                </p>
                <p className="mt-1 text-lg font-bold text-[#F5F5F5]">
                  {formatCurrency(kit.custo_inukha)}
                </p>
                <p className="text-[10px] text-[#6F6F6F]">aquisição · interno</p>
              </div>
              <div className="rounded-xl border border-[#D4A017]/35 bg-[#171308] p-3">
                <p className="text-[10px] font-semibold uppercase tracking-[0.14em] text-[#9C8A5E]">
                  Preço ao revendedor
                </p>
                <p className="mt-1 text-lg font-bold text-[#E8C766]">
                  {formatCurrency(kit.preco_revendedor)}
                </p>
                <p className="text-[10px] text-[#6F6F6F]">investimento do kit</p>
              </div>
              <div className="rounded-xl border border-[#2A2A2A] bg-[#111] p-3">
                <p className="text-[10px] font-semibold uppercase tracking-[0.14em] text-[#8A8A8A]">
                  Venda final recomendada
                </p>
                <p className="mt-1 text-lg font-bold text-[#F5F5F5]">
                  {formatCurrency(kit.venda_final)}
                </p>
                <p className="text-[10px] text-[#6F6F6F]">preços oficiais INUKA</p>
              </div>
              <div className="rounded-xl border border-[#2F6B45] bg-[#0F2A18] p-3">
                <p className="text-[10px] font-semibold uppercase tracking-[0.14em] text-[#4ADE80]">
                  Lucro INUKA
                </p>
                <p className="mt-1 text-lg font-bold text-[#4ADE80]">
                  {formatCurrency(kit.lucro_inukha)}
                </p>
                <p className="text-[10px] text-[#6F6F6F]">margem {pct(kit.margem_inukha_pct)}</p>
              </div>
              <div className="rounded-xl border border-[#2A2A2A] bg-[#111] p-3">
                <p className="text-[10px] font-semibold uppercase tracking-[0.14em] text-[#8A8A8A]">
                  Lucro do revendedor
                </p>
                <p className="mt-1 text-lg font-bold text-[#F5F5F5]">
                  {formatCurrency(kit.lucro_revendedor)}
                </p>
                <p className="text-[10px] text-[#6F6F6F]">margem {pct(kit.margem_revendedor_pct)}</p>
              </div>
            </div>

            {/* Composição */}
            <div className="mt-5">
              <h3 className="flex items-center gap-1.5 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
                <Layers className="h-3.5 w-3.5" />
                Composição
              </h3>
              <div className="mt-2 flex flex-wrap gap-2">
                {kit.componentes.map((c) => (
                  <span
                    key={c.categoria}
                    className="inline-flex items-center gap-1.5 rounded-lg border border-[#2A2A2A] bg-[#111] px-3 py-1.5 text-xs text-[#D6D6D6]"
                  >
                    <span className="font-bold text-[#E8C766]">{c.quantidade}×</span>
                    {c.rotulo_plural}
                  </span>
                ))}
              </div>
            </div>

            {/* Stock necessário para montagem */}
            <div className="mt-5">
              <h3 className="flex items-center gap-1.5 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
                <Boxes className="h-3.5 w-3.5" />
                Stock necessário para montagem
              </h3>
              <div className="mt-2 grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
                {kit.montagem.map((m) => (
                  <div
                    key={m.categoria}
                    className="rounded-xl border border-[#2A2A2A] bg-[#111] p-3"
                  >
                    <div className="flex items-center justify-between gap-2">
                      <span className="text-sm font-medium text-[#F5F5F5]">{m.rotulo_plural}</span>
                      <span
                        className={`rounded-full px-2 py-0.5 text-[10px] font-semibold ${
                          m.kits_possiveis > 0
                            ? "bg-[#0F2A18] text-[#4ADE80]"
                            : "bg-[#2A1010] text-[#F87171]"
                        }`}
                      >
                        {m.kits_possiveis} {m.kits_possiveis === 1 ? "kit" : "kits"}
                      </span>
                    </div>
                    <dl className="mt-2 grid grid-cols-3 gap-2 text-[11px]">
                      <div>
                        <dt className="text-[#6F6F6F]">Por kit</dt>
                        <dd className="font-semibold text-[#E5E5E5]">{m.necessario_por_kit}</dd>
                      </div>
                      <div>
                        <dt className="text-[#6F6F6F]">Stock</dt>
                        <dd className="font-semibold text-[#E5E5E5]">{m.stock_disponivel}</dd>
                      </div>
                      <div>
                        <dt className="text-[#6F6F6F]">Referências</dt>
                        <dd className="font-semibold text-[#E5E5E5]">{m.referencias_disponiveis}</dd>
                      </div>
                    </dl>
                  </div>
                ))}
              </div>
            </div>

            {/* Encomendas do kit */}
            <div className="mt-5">
              <h3 className="flex items-center gap-1.5 text-[11px] font-semibold uppercase tracking-[0.16em] text-[#D4A017]">
                <History className="h-3.5 w-3.5" />
                Encomendas do kit ({kit.encomendas.length})
              </h3>
              {kit.encomendas.length === 0 ? (
                <p className="mt-2 rounded-lg border border-dashed border-[#2A2A2A] bg-[#111] px-3 py-4 text-xs text-[#8A8A8A]">
                  Ainda não há encomendas deste kit.
                </p>
              ) : (
                <div className="mt-2 space-y-2">
                  {kit.encomendas.map((e) => (
                    <details
                      key={e.order_id}
                      className="group rounded-xl border border-[#2A2A2A] bg-[#111] open:border-[#D4A017]/40"
                    >
                      <summary className="flex cursor-pointer flex-wrap items-center justify-between gap-x-4 gap-y-1.5 p-3 text-xs">
                        <span className="min-w-0">
                          <span className="font-mono font-semibold text-[#D4A017]">
                            {e.tracking_code ?? e.reference}
                          </span>
                          <span className="ml-2 text-[#8A8A8A]">
                            {e.revendedor ?? "Revendedor"}
                          </span>
                          <span className="ml-2 text-[#6F6F6F]">{dataHora(e.created_at)}</span>
                        </span>
                        <span className="flex flex-wrap items-center gap-2">
                          <span className="rounded-full bg-[#262626] px-2 py-0.5 text-[10px] text-[#C9C9C9]">
                            {rotuloEstadoEncomenda(e.status)}
                          </span>
                          <span className="font-semibold text-[#F5F5F5]">
                            {formatCurrency(e.total_amount)}
                          </span>
                        </span>
                      </summary>
                      <ul className="space-y-1.5 border-t border-[#262626] p-3 text-xs">
                        {e.itens.map((item, i) => (
                          <li
                            key={`${e.order_id}-${i}`}
                            className="flex items-start justify-between gap-3"
                          >
                            <span className="min-w-0 text-[#D6D6D6]">
                              <span className="font-semibold text-[#E8C766]">
                                {item.quantidade}×
                              </span>{" "}
                              {item.nome}
                              <span className="ml-1.5 text-[10px] uppercase tracking-wide text-[#6F6F6F]">
                                {item.categoria_rotulo ?? item.categoria_kit ?? ""}
                                {item.sku ? ` · ${item.sku}` : ""}
                              </span>
                            </span>
                            <span className="shrink-0 text-[#A3A3A3]">
                              {formatCurrency(item.total_price)}
                            </span>
                          </li>
                        ))}
                      </ul>
                    </details>
                  ))}
                </div>
              )}
            </div>
          </section>
        ))}
      </div>
    </div>
  );
}
