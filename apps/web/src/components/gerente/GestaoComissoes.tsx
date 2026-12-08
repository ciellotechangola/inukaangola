"use client";

import { useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import {
  BadgeCheck,
  Building2,
  Check,
  Gift,
  Loader2,
  Plus,
  RefreshCw,
  Trash2,
  Trophy,
  X,
} from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import {
  COR_ESTADO,
  ROTULO_ESTADO,
  dataCurta,
  decidirSolicitacao,
  definirEscaloes,
  definirLimiarPremio,
  formatarTaxa,
  normalizarSolicitacoes,
  normalizarRanking,
  recalcularCiclo,
  rotuloEscalao,
  validarEscaloes,
  confirmarPagamentoSolicitacao,
  type Escalao,
  type ProdutividadeGestao,
  type Solicitacao,
  type SolicitacoesGestao,
} from "@/lib/produtividade";

const ENTRADA =
  "w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none";

interface LinhaEdicao {
  max: string;
  taxa: string;
}

export default function GestaoComissoes({
  provinciaId,
  provinciaNome,
  provincias,
  podeEscolherProvincia,
  tabelaPropria,
  escaloesIniciais,
  limiarInicial,
  rankingBruto,
  solicitacoesBruto,
}: {
  provinciaId: string | null;
  provinciaNome: string;
  provincias: { id: string; nome: string }[];
  podeEscolherProvincia: boolean;
  tabelaPropria: boolean;
  escaloesIniciais: Escalao[];
  limiarInicial: number;
  rankingBruto: unknown;
  solicitacoesBruto: unknown;
}) {
  const router = useRouter();
  const ranking: ProdutividadeGestao = useMemo(() => normalizarRanking(rankingBruto), [rankingBruto]);
  const solicitacoes: SolicitacoesGestao = useMemo(
    () => normalizarSolicitacoes(solicitacoesBruto),
    [solicitacoesBruto]
  );

  const [linhas, setLinhas] = useState<LinhaEdicao[]>(() =>
    escaloesIniciais.map((e) => ({
      max: e.max === null ? "" : String(e.max),
      taxa: String(Number((e.taxa * 100).toFixed(2))),
    }))
  );
  const [limiar, setLimiar] = useState(String(limiarInicial));
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const [aGravar, setAGravar] = useState(false);

  /** Reconstrói os escalões a partir das linhas. Os mínimos são derivados. */
  const escaloes: Escalao[] = useMemo(
    () =>
      linhas.reduce<Escalao[]>((acc, l) => {
        const anterior = acc.length > 0 ? acc[acc.length - 1] : null;
        const min = anterior ? (anterior.max ?? anterior.min) + 1 : 1;
        const max = l.max.trim() === "" ? null : Number(l.max);
        return [
          ...acc,
          { min, max, taxa: Number(l.taxa.replace(",", ".")) / 100 },
        ];
      }, []),
    [linhas]
  );

  function mudar(i: number, campo: keyof LinhaEdicao, valor: string) {
    setLinhas((ls) => ls.map((l, j) => (j === i ? { ...l, [campo]: valor } : l)));
    setErro("");
    setAviso("");
  }

  function adicionar() {
    setLinhas((ls) => {
      if (ls.length === 0) return [{ max: "", taxa: "10" }];
      const ultima = ls[ls.length - 1];
      // A última linha é a aberta. Para acrescentar outra, fecha-se esta num
      // intervalo curto — a partir do mínimo DELA, não de 1 — e deixa-se a
      // nova em aberto.
      const minUltima = escaloes[escaloes.length - 1]?.min ?? 1;
      const fechada = { ...ultima, max: String(minUltima + 4) };
      return [...ls.slice(0, -1), fechada, { max: "", taxa: ultima.taxa }];
    });
    setErro("");
  }

  function remover(i: number) {
    setLinhas((ls) => {
      if (ls.length <= 1) return ls;
      const nova = ls.filter((_, j) => j !== i);
      // Se a removida era a última (aberta), a anterior passa a ser a aberta.
      if (i === ls.length - 1) nova[nova.length - 1] = { ...nova[nova.length - 1], max: "" };
      return nova;
    });
    setErro("");
  }

  async function gravarEscaloes() {
    setErro("");
    setAviso("");

    const problema = validarEscaloes(escaloes);
    if (problema) {
      setErro(problema);
      return;
    }

    setAGravar(true);
    try {
      await definirEscaloes(provinciaId, escaloes);
      const n = await recalcularCiclo(provinciaId);
      setAviso(
        `Tabela gravada. ${n} comissõe(s) por pagar recalculada(s) neste ciclo. As já pagas não foram tocadas.`
      );
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível gravar.");
    } finally {
      setAGravar(false);
    }
  }

  async function gravarLimiar() {
    setErro("");
    setAviso("");
    const v = Number(limiar);
    if (!Number.isInteger(v) || v < 1 || v > 1000) {
      setErro("O limiar tem de ser um número inteiro entre 1 e 1000.");
      return;
    }
    setAGravar(true);
    try {
      await definirLimiarPremio(v);
      setAviso(`Prémio de produtividade desbloqueado a partir de ${v} unidades confirmadas.`);
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível gravar.");
    } finally {
      setAGravar(false);
    }
  }

  function trocarProvincia(id: string) {
    router.push(id ? `/gerente/comissoes?provincia=${id}` : "/gerente/comissoes");
  }

  return (
    <div className="space-y-8">
      {/* ------------------------------------------------ âmbito */}
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <p className="text-[10px] uppercase tracking-[0.18em] text-[#6F6F6F]">
            Modelo de comissões
          </p>
          <h1 className="mt-1 text-2xl font-light text-[#F5F5F5]">
            {provinciaId ? provinciaNome : "Padrão nacional"}
          </h1>
          <p className="mt-1 text-xs text-[#8A8A8A]">
            {provinciaId === null
              ? "Tabela padrão nacional — aplica-se a todas as províncias que ainda não tenham tabela própria."
              : tabelaPropria
                ? "Esta província tem tabela própria."
                : "Esta província usa a tabela padrão. Grave para criar uma tabela própria."}
          </p>
        </div>

        {podeEscolherProvincia && (
          <label className="block">
            <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#8A8A8A]">
              Província
            </span>
            <select
              value={provinciaId ?? ""}
              onChange={(e) => trocarProvincia(e.target.value)}
              className={`${ENTRADA} min-w-[220px]`}
            >
              <option value="">Padrão nacional (todas as províncias)</option>
              {provincias.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.nome}
                </option>
              ))}
            </select>
          </label>
        )}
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

      {/* ------------------------------------------------ escalões */}
      <section className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
        <div className="mb-4 flex flex-wrap items-start justify-between gap-3">
          <div>
            <h2 className="text-sm font-medium text-[#F5F5F5]">Escalões mensais</h2>
            <p className="mt-0.5 max-w-2xl text-[11px] leading-relaxed text-[#8A8A8A]">
              Cada escalão aplica-se <strong className="text-[#A3A3A3]">só às unidades desse
              escalão</strong>. Uma venda que atravessa a fronteira paga uma parte a cada
              percentagem. Os mínimos são calculados automaticamente: o escalão seguinte começa
              sempre onde o anterior acaba.
            </p>
          </div>

          <button
            onClick={adicionar}
            className="inline-flex items-center gap-1.5 rounded-lg border border-[#404040] px-3 py-2 text-xs text-[#D4A017] transition hover:border-[#D4A017]"
          >
            <Plus className="h-3.5 w-3.5" /> Escalão
          </button>
        </div>

        <div className="space-y-2">
          <div className="grid grid-cols-[1fr_1fr_1fr_2rem] gap-2 px-1 text-[10px] uppercase tracking-wide text-[#525252]">
            <span>De</span>
            <span>Até</span>
            <span>Percentagem</span>
            <span />
          </div>

          {linhas.map((l, i) => (
            <div key={i} className="grid grid-cols-[1fr_1fr_1fr_2rem] items-center gap-2">
              <span className="rounded-lg border border-[#262626] bg-[#141414] px-3 py-2 text-sm text-[#A3A3A3]">
                {escaloes[i]?.min ?? 1}
              </span>

              <input
                type="number"
                min={escaloes[i]?.min ?? 1}
                value={l.max}
                placeholder={i === linhas.length - 1 ? "sem limite" : ""}
                onChange={(e) => mudar(i, "max", e.target.value)}
                className={ENTRADA}
              />

              <div className="flex items-center gap-1 rounded-lg border border-[#404040] bg-[#111111] px-3 focus-within:border-[#D4A017]">
                <input
                  type="number"
                  min={0}
                  max={100}
                  step={0.5}
                  value={l.taxa}
                  onChange={(e) => mudar(i, "taxa", e.target.value)}
                  className="w-full bg-transparent py-2 text-sm text-[#F5F5F5] outline-none"
                />
                <span className="text-sm text-[#6F6F6F]">%</span>
              </div>

              <button
                onClick={() => remover(i)}
                disabled={linhas.length <= 1}
                title="Remover escalão"
                className="rounded-lg p-2 text-[#6F6F6F] transition hover:text-[#F87171] disabled:opacity-30"
              >
                <Trash2 className="h-3.5 w-3.5" />
              </button>
            </div>
          ))}
        </div>

        <div className="mt-4 flex flex-wrap items-center justify-between gap-3">
          <p className="text-[11px] text-[#6F6F6F]">
            A tabela tem de cobrir todas as unidades: do 1 até ao último escalão, sem buracos.
          </p>
          <button
            onClick={gravarEscaloes}
            disabled={aGravar}
            className="inline-flex items-center gap-2 rounded-lg bg-[#D4A017] px-4 py-2 text-sm font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
          >
            {aGravar ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}
            Gravar e recalcular
          </button>
        </div>
      </section>

      {/* ------------------------------------------------ prémios */}
      <section className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div className="flex items-start gap-3">
            <span className="mt-0.5 rounded-lg bg-[#D4A017]/10 p-2 text-[#D4A017]">
              <Gift className="h-4 w-4" />
            </span>
            <div>
              <h2 className="text-sm font-medium text-[#F5F5F5]">Prémio de produtividade</h2>
              <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
                Unidades confirmadas no ciclo a partir das quais o colaborador fica elegível.
                O prémio em si continua a ser atribuído à mão, em Bónus e prémios.
              </p>
            </div>
          </div>

          <div className="flex items-end gap-2">
            <label className="block">
              <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#8A8A8A]">
                Unidades
              </span>
              <input
                type="number"
                min={1}
                max={1000}
                value={limiar}
                onChange={(e) => setLimiar(e.target.value)}
                className={`${ENTRADA} w-24`}
              />
            </label>
            <button
              onClick={gravarLimiar}
              disabled={aGravar}
              className="rounded-lg border border-[#404040] px-4 py-2 text-sm text-[#D4A017] transition hover:border-[#D4A017] disabled:opacity-50"
            >
              Gravar
            </button>
          </div>
        </div>
      </section>

      {/* ------------------------------------------------ ranking */}
      <section className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
        <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
          <div className="flex items-center gap-2">
            <Trophy className="h-4 w-4 text-[#D4A017]" />
            <h2 className="text-sm font-medium text-[#F5F5F5]">Ranking do ciclo</h2>
          </div>
          <p className="text-[11px] text-[#6F6F6F]">
            {ranking.totais.colaboradores} colaborador(es) · {ranking.totais.unidades} unidades ·{" "}
            {ranking.totais.elegiveis} elegível(is)
          </p>
        </div>

        {ranking.ranking.length === 0 ? (
          <p className="text-sm text-[#525252]">Ainda não há vendas confirmadas neste ciclo.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-[#262626] text-left text-[10px] uppercase tracking-wide text-[#525252]">
                  <th className="py-2 pr-3">#</th>
                  <th className="py-2 pr-3">Colaborador</th>
                  <th className="py-2 pr-3">Província</th>
                  <th className="py-2 pr-3 text-right">Unid.</th>
                  <th className="py-2 pr-3 text-right">Vendas</th>
                  <th className="py-2 pr-3">Escalão</th>
                  <th className="py-2 pr-3 text-right">Comissão</th>
                  <th className="py-2 text-right">Prémio</th>
                </tr>
              </thead>
              <tbody>
                {ranking.ranking.map((l, i) => (
                  <tr key={l.id} className="border-b border-[#1F1F1F] last:border-0">
                    <td className="py-2.5 pr-3 text-[#6F6F6F]">{i + 1}</td>
                    <td className="py-2.5 pr-3">
                      <span className="text-[#F5F5F5]">{l.nome}</span>
                      {l.referencia && (
                        <span className="ml-2 font-mono text-[10px] text-[#525252]">
                          {l.referencia}
                        </span>
                      )}
                    </td>
                    <td className="py-2.5 pr-3 text-[#8A8A8A]">{l.provincia ?? "—"}</td>
                    <td className="py-2.5 pr-3 text-right text-[#D4A017]">{l.unidades}</td>
                    <td className="py-2.5 pr-3 text-right text-[#A3A3A3]">{l.vendas}</td>
                    <td className="py-2.5 pr-3 text-[#A3A3A3]">
                      {l.escalao ? (
                        <span className="rounded bg-[#262626] px-1.5 py-0.5 text-[10px]">
                          {rotuloEscalao(l.escalao)} · {formatarTaxa(l.escalao.taxa)}
                        </span>
                      ) : (
                        "—"
                      )}
                    </td>
                    <td className="py-2.5 pr-3 text-right text-[#A3A3A3]">
                      {formatCurrency(l.comissao)}
                    </td>
                    <td className="py-2.5 text-right">
                      {l.elegivel ? (
                        <span className="inline-flex items-center gap-1 rounded bg-[#0F1F16] px-1.5 py-0.5 text-[10px] text-[#6EE7A0]">
                          <BadgeCheck className="h-3 w-3" /> elegível
                        </span>
                      ) : (
                        <span className="text-[10px] text-[#525252]">faltam {l.falta_premio}</span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {/* ------------------------------------------------ parcerias */}
      <Parcerias solicitacoes={solicitacoes} aoMudar={() => router.refresh()} />
    </div>
  );
}

/* ====================================================== parcerias */

function Parcerias({
  solicitacoes,
  aoMudar,
}: {
  solicitacoes: SolicitacoesGestao;
  aoMudar: () => void;
}) {
  const [aProcessar, setAProcessar] = useState<string | null>(null);
  const [erro, setErro] = useState("");
  const [valores, setValores] = useState<Record<string, string>>({});

  async function decidir(s: Solicitacao, estado: "aprovada" | "rejeitada" | "anulada") {
    setErro("");
    setAProcessar(s.id);
    try {
      await decidirSolicitacao(s.id, estado);
      aoMudar();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível decidir.");
    } finally {
      setAProcessar(null);
    }
  }

  async function receber(s: Solicitacao) {
    setErro("");
    const valor = Number((valores[s.id] ?? "").replace(",", "."));
    if (!Number.isFinite(valor) || valor <= 0) {
      setErro("Indique o valor que a empresa pagou.");
      return;
    }
    setAProcessar(s.id);
    try {
      await confirmarPagamentoSolicitacao(s.id, valor);
      aoMudar();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível confirmar o pagamento.");
    } finally {
      setAProcessar(null);
    }
  }

  return (
    <section className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
      <div className="mb-4 flex flex-wrap items-start justify-between gap-3">
        <div className="flex items-start gap-3">
          <span className="mt-0.5 rounded-lg bg-[#D4A017]/10 p-2 text-[#D4A017]">
            <Building2 className="h-4 w-4" />
          </span>
          <div>
            <h2 className="text-sm font-medium text-[#F5F5F5]">Parcerias empresariais</h2>
            <p className="mt-0.5 max-w-2xl text-[11px] leading-relaxed text-[#8A8A8A]">
              15 % sobre o valor <strong className="text-[#A3A3A3]">efectivamente pago</strong> pela
              empresa. A comissão só nasce depois de confirmar o pagamento — nunca sobre a
              proposta.
            </p>
          </div>
        </div>
        <p className="text-[11px] text-[#6F6F6F]">
          {solicitacoes.totais.registadas} por aprovar · {formatCurrency(solicitacoes.totais.comissao)}{" "}
          em comissões
        </p>
      </div>

      {erro && (
        <p className="mb-3 rounded-lg border border-[#4A2020] bg-[#2A1010] p-2 text-xs text-[#F87171]">
          {erro}
        </p>
      )}

      {solicitacoes.linhas.length === 0 ? (
        <p className="text-sm text-[#525252]">Ainda não há solicitações empresariais.</p>
      ) : (
        <ul className="space-y-3">
          {solicitacoes.linhas.map((s) => (
            <li key={s.id} className="rounded-lg border border-[#262626] bg-[#141414] p-4">
              <div className="flex flex-wrap items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="text-sm text-[#F5F5F5]">{s.empresa_nome}</span>
                    <span
                      className={`rounded border px-1.5 py-0.5 text-[10px] ${COR_ESTADO[s.estado]}`}
                    >
                      {ROTULO_ESTADO[s.estado]}
                    </span>
                    <span className="font-mono text-[10px] text-[#525252]">{s.referencia}</span>
                  </div>
                  <p className="mt-1 text-[11px] text-[#8A8A8A]">{s.descricao}</p>
                  <p className="mt-1 text-[11px] text-[#525252]">
                    {s.seller_nome ?? "Colaborador"}
                    {s.provincia ? ` · ${s.provincia}` : ""} · {dataCurta(s.created_at)}
                  </p>
                  {s.motivo_rejeicao && (
                    <p className="mt-1 text-[11px] text-[#F87171]">{s.motivo_rejeicao}</p>
                  )}
                </div>

                <div className="text-right">
                  <p className="text-[10px] uppercase tracking-wide text-[#525252]">Proposta</p>
                  <p className="text-sm text-[#F5F5F5]">{formatCurrency(s.valor_proposta)}</p>
                  {s.valor_pago > 0 && (
                    <p className="mt-1 text-[11px] text-[#6EE7A0]">
                      pago: {formatCurrency(s.valor_pago)}
                    </p>
                  )}
                  {s.comissao_valor > 0 && (
                    <p className="text-[11px] text-[#D4A017]">
                      comissão: {formatCurrency(s.comissao_valor)}
                      {s.comissao_estado === "paga" ? " (paga)" : ""}
                    </p>
                  )}
                </div>
              </div>

              <div className="mt-3 flex flex-wrap items-end justify-end gap-2 border-t border-[#1F1F1F] pt-3">
                {aProcessar === s.id && (
                  <Loader2 className="h-4 w-4 animate-spin text-[#D4A017]" />
                )}

                {s.estado === "registada" && (
                  <>
                    <button
                      onClick={() => decidir(s, "rejeitada")}
                      disabled={aProcessar === s.id}
                      className="inline-flex items-center gap-1.5 rounded-lg border border-[#4A2020] px-3 py-1.5 text-xs text-[#F87171] transition hover:bg-[#2A1010] disabled:opacity-50"
                    >
                      <X className="h-3.5 w-3.5" /> Rejeitar
                    </button>
                    <button
                      onClick={() => decidir(s, "aprovada")}
                      disabled={aProcessar === s.id}
                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-xs font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                    >
                      <Check className="h-3.5 w-3.5" /> Aprovar
                    </button>
                  </>
                )}

                {s.estado === "aprovada" && (
                  <>
                    <label className="block">
                      <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#8A8A8A]">
                        Valor recebido (AOA)
                      </span>
                      <input
                        type="number"
                        min={1}
                        max={s.valor_proposta}
                        value={valores[s.id] ?? ""}
                        placeholder={String(s.valor_proposta)}
                        onChange={(e) =>
                          setValores((v) => ({ ...v, [s.id]: e.target.value }))
                        }
                        className={`${ENTRADA} w-40`}
                      />
                    </label>
                    <button
                      onClick={() => receber(s)}
                      disabled={aProcessar === s.id}
                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-2 text-xs font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                    >
                      <RefreshCw className="h-3.5 w-3.5" /> Confirmar pagamento
                    </button>
                  </>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
