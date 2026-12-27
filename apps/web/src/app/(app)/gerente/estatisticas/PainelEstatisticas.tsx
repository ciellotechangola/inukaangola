"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  PERIODOS_ESTATISTICAS,
  diaCurto,
  formatarHoraLuanda,
  hojeEmLuanda,
  nomeDaPagina,
  somarDias,
  type ChavePeriodo,
  type Estatisticas,
  type ItemContagem,
  type ItemDia,
  type RespostaEstatisticas,
} from "@/lib/estatisticas";

const fmt = new Intl.NumberFormat("pt-PT");
const REFRESCAR_MS = 30_000;

interface Consulta {
  periodo: ChavePeriodo;
  inicio: string;
  fim: string;
}

/**
 * Painel «Estatísticas e visitas».
 *
 * Lê os indicadores reais de `/api/gerente/estatisticas` (que por sua vez lê
 * a base de dados pela função `estatisticas_visitas`, 0059). Actualiza-se
 * sozinho a cada 30 segundos enquanto o separador está visível.
 */
export default function PainelEstatisticas() {
  const [periodo, setPeriodo] = useState<ChavePeriodo>("7d");
  const [inicio, setInicio] = useState(() => somarDias(hojeEmLuanda(), -6));
  const [fim, setFim] = useState(() => hojeEmLuanda());
  const [dados, setDados] = useState<Estatisticas | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [pendente, setPendente] = useState(false);
  const [carregando, setCarregando] = useState(true);
  const [actualizadoEm, setActualizadoEm] = useState<string | null>(null);
  const consultaRef = useRef<Consulta>({ periodo: "7d", inicio: "", fim: "" });

  const carregar = useCallback(async (q: Consulta, silencioso = false) => {
    if (!silencioso) setCarregando(true);
    try {
      const params = new URLSearchParams({ periodo: q.periodo });
      if (q.periodo === "personalizado") {
        params.set("inicio", q.inicio);
        params.set("fim", q.fim);
      }
      const resposta = await fetch(`/api/gerente/estatisticas?${params.toString()}`, {
        cache: "no-store",
      });
      const json = (await resposta.json().catch(() => null)) as RespostaEstatisticas | null;
      if (!resposta.ok || !json || !json.ok) {
        if (json && !json.ok) {
          setErro(json.erro);
          setPendente(!!json.pendente);
        } else {
          setErro(`Não foi possível carregar as estatísticas (HTTP ${resposta.status}).`);
          setPendente(false);
        }
        return;
      }
      setPendente(false);
      setErro(null);
      setDados(json);
      setActualizadoEm(new Date().toISOString());
    } catch {
      setErro("Sem ligação ao servidor. Tente novamente.");
    } finally {
      if (!silencioso) setCarregando(false);
    }
  }, []);

  useEffect(() => {
    const inicial: Consulta = { periodo: "7d", inicio: "", fim: "" };
    consultaRef.current = inicial;
    void carregar(inicial);
  }, [carregar]);

  // Actualização automática (só com o separador visível).
  useEffect(() => {
    const id = window.setInterval(() => {
      if (document.visibilityState === "visible") {
        void carregar(consultaRef.current, true);
      }
    }, REFRESCAR_MS);
    return () => window.clearInterval(id);
  }, [carregar]);

  const escolherPeriodo = (chave: ChavePeriodo) => {
    setPeriodo(chave);
    if (chave === "personalizado") return;
    const q: Consulta = { periodo: chave, inicio, fim };
    consultaRef.current = q;
    void carregar(q);
  };

  const aplicarPersonalizado = () => {
    if (!inicio || !fim) {
      setErro("Escolha uma data de início e uma data de fim.");
      setPendente(false);
      return;
    }
    if (inicio > fim) {
      setErro("A data de início não pode ser posterior à data de fim.");
      setPendente(false);
      return;
    }
    const q: Consulta = { periodo: "personalizado", inicio, fim };
    consultaRef.current = q;
    void carregar(q);
  };

  const actualizarAgora = () => {
    void carregar(consultaRef.current);
  };

  const urlExportar = useMemo(() => {
    const p = dados?.periodo;
    if (!p) return null;
    const params = new URLSearchParams({ periodo: p.chave });
    if (p.chave === "personalizado") {
      params.set("inicio", p.inicioData);
      params.set("fim", p.fimData);
    }
    return `/api/gerente/estatisticas/exportar?${params.toString()}`;
  }, [dados]);

  return (
    <div className="space-y-6">
      {/* ── Filtros de período ─────────────────────────────────────────── */}
      <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-4 sm:p-5">
        <div className="flex flex-wrap items-center gap-2">
          {PERIODOS_ESTATISTICAS.map((p) => {
            const activo = periodo === p.chave;
            return (
              <button
                key={p.chave}
                type="button"
                onClick={() => escolherPeriodo(p.chave)}
                aria-pressed={activo}
                className={
                  activo
                    ? "rounded-lg bg-[#D4A017] px-3 py-1.5 text-xs font-semibold text-[#111111]"
                    : "rounded-lg border border-[#333] px-3 py-1.5 text-xs text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017]"
                }
              >
                {p.rotulo}
              </button>
            );
          })}
        </div>

        {periodo === "personalizado" && (
          <div className="mt-3 flex flex-wrap items-end gap-3 border-t border-[#262626] pt-3">
            <label className="text-xs text-[#A3A3A3]">
              <span className="mb-1 block text-[10px] uppercase tracking-wider text-[#6F6F6F]">De</span>
              <input
                type="date"
                value={inicio}
                max={fim || undefined}
                onChange={(e) => setInicio(e.target.value)}
                className="rounded-lg border border-[#333] bg-[#111111] px-3 py-1.5 text-sm text-[#F5F5F5] outline-none focus:border-[#D4A017]"
              />
            </label>
            <label className="text-xs text-[#A3A3A3]">
              <span className="mb-1 block text-[10px] uppercase tracking-wider text-[#6F6F6F]">Até</span>
              <input
                type="date"
                value={fim}
                min={inicio || undefined}
                onChange={(e) => setFim(e.target.value)}
                className="rounded-lg border border-[#333] bg-[#111111] px-3 py-1.5 text-sm text-[#F5F5F5] outline-none focus:border-[#D4A017]"
              />
            </label>
            <button
              type="button"
              onClick={aplicarPersonalizado}
              className="rounded-lg bg-[#D4A017] px-4 py-1.5 text-xs font-semibold text-[#111111] transition hover:bg-[#E8B93A]"
            >
              Aplicar
            </button>
          </div>
        )}

        <div className="mt-3 flex flex-wrap items-center justify-between gap-2 border-t border-[#262626] pt-3 text-xs text-[#6F6F6F]">
          <span>
            {actualizadoEm
              ? `Actualizado às ${formatarHoraLuanda(actualizadoEm, true)} (actualização automática a cada 30 s)`
              : "A carregar…"}
          </span>
          <span className="flex items-center gap-2">
            <button
              type="button"
              onClick={actualizarAgora}
              disabled={carregando}
              className="rounded-lg border border-[#333] px-3 py-1.5 text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017] disabled:opacity-50"
            >
              {carregando ? "A actualizar…" : "Actualizar"}
            </button>
            {urlExportar && (
              <a
                href={urlExportar}
                className="rounded-lg border border-[#D4A017]/50 px-3 py-1.5 text-[#D4A017] transition hover:bg-[#D4A017]/10"
              >
                Exportar CSV
              </a>
            )}
          </span>
        </div>
      </section>

      {/* ── Base de dados por preparar ─────────────────────────────────── */}
      {pendente && (
        <section className="rounded-2xl border border-[#4A3F1F] bg-[#241E0E] p-5 text-sm leading-relaxed text-[#D4A017]">
          <p className="font-medium">As estatísticas ainda não estão activas na base de dados.</p>
          <p className="mt-1 text-[#C9B37A]">
            Abra o Supabase → SQL Editor, cole o conteúdo de{" "}
            <code className="font-mono text-xs">supabase/PATCH_ESTATISTICAS_VISITAS.sql</code> e execute.
            Depois carregue em «Actualizar». As visitas anteriores a esse passo não existem — os números
            começam a contar a partir daí, sem valores inventados.
          </p>
        </section>
      )}

      {/* ── Erro ───────────────────────────────────────────────────────── */}
      {erro && !pendente && (
        <section className="rounded-2xl border border-red-900/60 bg-red-950/40 p-4 text-sm text-red-200">
          {erro}
        </section>
      )}

      {!dados && carregando && !pendente && (
        <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-10 text-center text-sm text-[#6F6F6F]">
          A carregar estatísticas…
        </section>
      )}

      {dados && (
        <>
          {/* ── Indicadores ────────────────────────────────────────────── */}
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
            <Cartao
              rotulo="Visualizações"
              valor={fmt.format(dados.totais.visualizacoes)}
              detalhe="páginas vistas"
              destaque
            />
            <Cartao
              rotulo="Visitantes únicos"
              valor={fmt.format(dados.totais.visitantes)}
              detalhe="pessoas distintas"
            />
            <Cartao
              rotulo="Sessões"
              valor={fmt.format(dados.totais.sessoes)}
              detalhe="visitas iniciadas"
            />
            <Cartao
              rotulo="Online agora"
              valor={fmt.format(dados.totais.online)}
              detalhe="últimos 5 minutos"
              aoVivo
            />
            <Cartao
              rotulo="Novos visitantes"
              valor={fmt.format(dados.totais.novos)}
              detalhe={
                dados.totais.visitantes > 0
                  ? `${Math.round((dados.totais.novos / dados.totais.visitantes) * 100)}% dos visitantes`
                  : "primeira visita"
              }
            />
            <Cartao
              rotulo="Recorrentes"
              valor={fmt.format(dados.totais.recorrentes)}
              detalhe={
                dados.totais.visitantes > 0
                  ? `${Math.round((dados.totais.recorrentes / dados.totais.visitantes) * 100)}% dos visitantes`
                  : "já visitaram antes"
              }
            />
          </div>

          {dados.totais.visualizacoes === 0 && (
            <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6 text-sm text-[#A3A3A3]">
              Ainda não há visitas registadas neste período ({dados.periodo.rotulo.toLowerCase()}). Assim
              que alguém abrir o site, o número aparece aqui — em tempo real, sem valores de exemplo.
            </section>
          )}

          {/* ── Gráfico de evolução ────────────────────────────────────── */}
          <Grafico porDia={dados.porDia} />

          {/* ── Ecrãs (site normal / Natal / Ano Novo) ─────────────────── */}
          <section>
            <div className="mb-3 flex flex-wrap items-end justify-between gap-2">
              <div>
                <h2 className="text-lg font-medium text-[#F5F5F5]">Visitas por ecrã</h2>
                <p className="text-xs text-[#6F6F6F]">
                  O site normal e as experiências festivas são contados em separado — mesmo com o site
                  fechado ao público, as visitas ao ecrã festivo continuam a ser recolhidas.
                </p>
              </div>
            </div>
            <div className="grid gap-3 sm:grid-cols-3">
              {(["site", "natal", "ano_novo"] as const).map((chave) => {
                const item = dados.porEcra.find((e) => e.chave === chave);
                const visualizacoes = item?.visualizacoes ?? 0;
                const percentagem =
                  dados.totais.visualizacoes > 0
                    ? Math.round((visualizacoes / dados.totais.visualizacoes) * 100)
                    : 0;
                return (
                  <div
                    key={chave}
                    className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-5"
                  >
                    <div className="mb-2 flex items-center justify-between gap-2">
                      <BadgeEcra ecra={chave} />
                      <span className="text-xs text-[#6F6F6F]">{percentagem}%</span>
                    </div>
                    <p className="text-2xl font-medium text-[#F5F5F5]">{fmt.format(visualizacoes)}</p>
                    <p className="mb-3 text-xs text-[#6F6F6F]">
                      visualizações · {fmt.format(item?.visitantes ?? 0)} visitantes ·{" "}
                      {fmt.format(item?.sessoes ?? 0)} sessões
                    </p>
                    <div className="h-1.5 w-full overflow-hidden rounded-full bg-[#262626]">
                      <div
                        className="h-full rounded-full bg-[#D4A017]"
                        style={{ width: `${percentagem}%` }}
                      />
                    </div>
                  </div>
                );
              })}
            </div>
          </section>

          {/* ── Páginas mais visitadas + origem ────────────────────────── */}
          <div className="grid gap-6 lg:grid-cols-2">
            <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6">
              <h2 className="mb-1 text-lg font-medium text-[#F5F5F5]">Páginas mais visitadas</h2>
              <p className="mb-4 text-xs text-[#6F6F6F]">
                Classificação real por visualizações no período escolhido.
              </p>
              {dados.porPagina.length === 0 ? (
                <Vazio />
              ) : (
                <div className="overflow-x-auto">
                  <table className="w-full text-sm">
                    <thead>
                      <tr className="border-b border-[#262626] text-left text-[10px] uppercase tracking-wider text-[#6F6F6F]">
                        <th className="pb-2 pr-2 font-normal">#</th>
                        <th className="pb-2 pr-2 font-normal">Página</th>
                        <th className="pb-2 pr-2 text-right font-normal">Vistas</th>
                        <th className="pb-2 text-right font-normal">%</th>
                      </tr>
                    </thead>
                    <tbody>
                      {dados.porPagina.map((p, i) => (
                        <tr key={`${p.ecra}-${p.caminho}`} className="border-b border-[#1F1F1F] last:border-0">
                          <td className="py-2.5 pr-2 align-top text-xs text-[#525252]">{i + 1}</td>
                          <td className="py-2.5 pr-2">
                            <p className="text-[#F5F5F5]">{nomeDaPagina(p.caminho, p.ecra)}</p>
                            <p className="flex flex-wrap items-center gap-1.5 font-mono text-[10px] text-[#525252]">
                              <span>{p.caminho}</span>
                              {p.ecra !== "site" && <BadgeEcra ecra={p.ecra} pequeno />}
                            </p>
                          </td>
                          <td className="py-2.5 pr-2 text-right align-top text-[#D4A017]">
                            {fmt.format(p.visualizacoes)}
                          </td>
                          <td className="py-2.5 text-right align-top text-[#A3A3A3]">
                            {p.percentagem.toLocaleString("pt-PT", { maximumFractionDigits: 1 })}%
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>

            <Distribuicao
              titulo="Origem do tráfego"
              descricao="De onde chegaram os visitantes (utm_source ou domínio de origem)."
              itens={dados.porOrigem}
              total={dados.totais.visualizacoes}
            />
          </div>

          {/* ── Dispositivos, navegadores, países, localizações ────────── */}
          <div className="grid gap-6 sm:grid-cols-2 lg:grid-cols-4">
            <Distribuicao
              titulo="Dispositivos"
              descricao="Telemóvel, computador ou tablet."
              itens={dados.porDispositivo}
              total={dados.totais.visualizacoes}
            />
            <Distribuicao
              titulo="Navegadores"
              descricao="Browser usado na visita."
              itens={dados.porNavegador}
              total={dados.totais.visualizacoes}
            />
            <Distribuicao
              titulo="Países"
              descricao="Localização aproximada do visitante."
              itens={dados.porPais}
              total={dados.totais.visualizacoes}
            />
            <Distribuicao
              titulo="Províncias / cidades"
              descricao="Região aproximada indicada pelo alojamento."
              itens={dados.porLocalizacao}
              total={dados.totais.visualizacoes}
            />
          </div>

          {/* ── Actividade recente ─────────────────────────────────────── */}
          <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6">
            <h2 className="mb-1 text-lg font-medium text-[#F5F5F5]">Actividade recente</h2>
            <p className="mb-4 text-xs text-[#6F6F6F]">
              Últimas {dados.recentes.length} visualizações do período, com identificadores anonimizados
              (sem IP nem dados pessoais).
            </p>
            {dados.recentes.length === 0 ? (
              <Vazio />
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full min-w-[760px] text-sm">
                  <thead>
                    <tr className="border-b border-[#262626] text-left text-[10px] uppercase tracking-wider text-[#6F6F6F]">
                      <th className="pb-2 pr-3 font-normal">Quando</th>
                      <th className="pb-2 pr-3 font-normal">Visitante</th>
                      <th className="pb-2 pr-3 font-normal">Página</th>
                      <th className="pb-2 pr-3 font-normal">Ecrã</th>
                      <th className="pb-2 pr-3 font-normal">Dispositivo</th>
                      <th className="pb-2 pr-3 font-normal">Navegador</th>
                      <th className="pb-2 pr-3 font-normal">Origem</th>
                      <th className="pb-2 font-normal">Local</th>
                    </tr>
                  </thead>
                  <tbody>
                    {dados.recentes.map((r, i) => (
                      <tr key={`${r.quando}-${r.visitante}-${i}`} className="border-b border-[#1F1F1F] last:border-0">
                        <td className="whitespace-nowrap py-2 pr-3 text-xs text-[#A3A3A3]">
                          {horaDeRecente(r.quando)}
                        </td>
                        <td className="py-2 pr-3 font-mono text-xs text-[#6F6F6F]">{r.visitante}</td>
                        <td className="py-2 pr-3">
                          <span className="text-[#F5F5F5]">{nomeDaPagina(r.caminho, r.ecra)}</span>
                          <span className="ml-2 font-mono text-[10px] text-[#525252]">{r.caminho}</span>
                        </td>
                        <td className="py-2 pr-3">
                          <BadgeEcra ecra={r.ecra} pequeno />
                        </td>
                        <td className="py-2 pr-3 text-xs text-[#A3A3A3]">{r.dispositivo}</td>
                        <td className="py-2 pr-3 text-xs text-[#A3A3A3]">{r.navegador}</td>
                        <td className="py-2 pr-3 text-xs text-[#A3A3A3]">{r.origem}</td>
                        <td className="py-2 text-xs text-[#A3A3A3]">{r.local}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>

          {/* ── Nota de privacidade ────────────────────────────────────── */}
          <section className="rounded-2xl border border-[#262626] bg-[#141414] p-4 text-xs leading-relaxed text-[#6F6F6F]">
            <p>
              <span className="text-[#A3A3A3]">Privacidade:</span> as estatísticas usam identificadores
              anónimos e aleatórios (visitante e sessão), não guardam endereços IP nem dados pessoais. A
              localização é apenas aproximada (país/região/cidade indicados pelo alojamento). Os acessos
              da equipa interna (gestão, colaboradores e lojas) não entram nas visitas públicas, nem os
              robôs conhecidos. As visitas são conservadas 730 dias (retenção configurável na função{" "}
              <code className="font-mono">limpar_visitas_antigas</code>).
            </p>
          </section>
        </>
      )}
    </div>
  );
}

/* ── Peças ────────────────────────────────────────────────────────────────── */

function Cartao({
  rotulo,
  valor,
  detalhe,
  destaque = false,
  aoVivo = false,
}: {
  rotulo: string;
  valor: string;
  detalhe: string;
  destaque?: boolean;
  aoVivo?: boolean;
}) {
  return (
    <div className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-4">
      <p className="mb-1 flex items-center gap-1.5 text-[10px] uppercase tracking-wider text-[#6F6F6F]">
        {aoVivo && <span className="h-1.5 w-1.5 rounded-full bg-emerald-400" aria-hidden="true" />}
        {rotulo}
      </p>
      <p className={`text-2xl font-medium ${destaque ? "text-[#D4A017]" : "text-[#F5F5F5]"}`}>{valor}</p>
      <p className="mt-0.5 text-[11px] text-[#525252]">{detalhe}</p>
    </div>
  );
}

function BadgeEcra({ ecra, pequeno = false }: { ecra: string; pequeno?: boolean }) {
  const base = pequeno
    ? "inline-flex items-center rounded-full border px-1.5 py-0.5 text-[9px] leading-none"
    : "inline-flex items-center rounded-full border px-2.5 py-1 text-[11px] leading-none";
  if (ecra === "natal") {
    return (
      <span className={`${base} border-[#7E0C1B] bg-[#3A1218] text-[#F8B4BC]`}>Feliz Natal</span>
    );
  }
  if (ecra === "ano_novo") {
    return (
      <span className={`${base} border-[#33477A] bg-[#1E2A44] text-[#A9C4FF]`}>Ano Novo 2027</span>
    );
  }
  return <span className={`${base} border-[#333] bg-[#262626] text-[#A3A3A3]`}>Site normal</span>;
}

function Vazio() {
  return <p className="py-6 text-center text-sm text-[#525252]">Sem dados no período.</p>;
}

function horaDeRecente(quando: string): string {
  // `quando` já vem em hora de Luanda: YYYY-MM-DDTHH:MM:SS
  if (quando.length < 16) return quando;
  return `${quando.slice(8, 10)}/${quando.slice(5, 7)} ${quando.slice(11, 16)}`;
}

function Grafico({ porDia }: { porDia: ItemDia[] }) {
  const max = Math.max(1, ...porDia.map((d) => Math.max(d.visualizacoes, d.visitantes)));
  const passo = Math.max(1, Math.ceil(porDia.length / 8));
  const total = porDia.reduce((s, d) => s + d.visualizacoes, 0);

  return (
    <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6">
      <div className="mb-4 flex flex-wrap items-end justify-between gap-2">
        <div>
          <h2 className="text-lg font-medium text-[#F5F5F5]">Evolução das visitas</h2>
          <p className="text-xs text-[#6F6F6F]">
            Visualizações e visitantes únicos por dia (hora de Luanda)
          </p>
        </div>
        <div className="flex items-center gap-4 text-xs text-[#A3A3A3]">
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-2.5 rounded-sm bg-[#D4A017]" /> Visualizações
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-2.5 rounded-sm bg-[#6F6F6F]" /> Visitantes
          </span>
        </div>
      </div>

      {porDia.length === 0 || total === 0 ? (
        <p className="py-10 text-center text-sm text-[#525252]">
          Sem visitas registadas neste período.
        </p>
      ) : (
        <>
          <div className="flex h-48 items-end gap-[2px] border-b border-[#262626] pb-px">
            {porDia.map((d) => (
              <div
                key={d.dia}
                className="group flex h-full min-w-0 flex-1 items-end justify-center gap-[1px]"
                title={`${diaCurto(d.dia)} · ${fmt.format(d.visualizacoes)} visualizações · ${fmt.format(
                  d.visitantes
                )} visitantes · ${fmt.format(d.sessoes)} sessões`}
              >
                <span
                  className="w-1/2 max-w-[10px] rounded-t-sm bg-[#D4A017] transition group-hover:bg-[#E8B93A]"
                  style={{
                    height:
                      d.visualizacoes > 0 ? `${Math.max(2, (d.visualizacoes / max) * 100)}%` : "0%",
                  }}
                />
                <span
                  className="w-1/2 max-w-[10px] rounded-t-sm bg-[#6F6F6F] transition group-hover:bg-[#8A8A8A]"
                  style={{
                    height: d.visitantes > 0 ? `${Math.max(2, (d.visitantes / max) * 100)}%` : "0%",
                  }}
                />
              </div>
            ))}
          </div>
          <div className="mt-1.5 flex gap-[2px]">
            {porDia.map((d, i) => (
              <div
                key={d.dia}
                className="min-w-0 flex-1 text-center text-[10px] leading-none text-[#6F6F6F]"
              >
                {i % passo === 0 || i === porDia.length - 1 ? diaCurto(d.dia) : ""}
              </div>
            ))}
          </div>
          <p className="mt-3 text-[11px] text-[#525252]">
            Máximo diário: {fmt.format(max)} visualizações · total do período: {fmt.format(total)}
          </p>
        </>
      )}
    </section>
  );
}

function Distribuicao({
  titulo,
  descricao,
  itens,
  total,
}: {
  titulo: string;
  descricao: string;
  itens: ItemContagem[];
  total: number;
}) {
  const maximo = Math.max(1, ...itens.map((i) => i.visualizacoes));
  return (
    <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6">
      <h2 className="text-lg font-medium text-[#F5F5F5]">{titulo}</h2>
      <p className="mb-4 text-xs text-[#6F6F6F]">{descricao}</p>
      {itens.length === 0 ? (
        <Vazio />
      ) : (
        <ul className="space-y-3">
          {itens.map((item) => {
            const pct = total > 0 ? Math.round((item.visualizacoes / total) * 100) : 0;
            return (
              <li key={item.chave}>
                <div className="mb-1 flex items-baseline justify-between gap-2 text-sm">
                  <span className="truncate text-[#E5E5E5]">{item.chave}</span>
                  <span className="shrink-0 text-xs text-[#A3A3A3]">
                    {fmt.format(item.visualizacoes)}
                    <span className="ml-1.5 text-[#525252]">{pct}%</span>
                  </span>
                </div>
                <div className="h-1.5 w-full overflow-hidden rounded-full bg-[#262626]">
                  <div
                    className="h-full rounded-full bg-[#D4A017]"
                    style={{ width: `${Math.max(2, (item.visualizacoes / maximo) * 100)}%` }}
                  />
                </div>
              </li>
            );
          })}
        </ul>
      )}
    </section>
  );
}
