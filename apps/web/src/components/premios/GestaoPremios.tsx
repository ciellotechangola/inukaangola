"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import {
  CalendarDays,
  CheckCircle2,
  Gift,
  Loader2,
  Sparkles,
  Trash2,
  Trophy,
  User,
} from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import { mensagemDeErro } from "@/lib/erros";
import {
  COR_ESTADO_PREMIO,
  ESTADOS_PREMIO,
  PROXIMO_ESTADO,
  ROTULO_ESTADO_PREMIO,
  ROTULO_PROXIMO,
  atribuirPremio,
  carregarPremiosGestao,
  dataCurta,
  eliminarPremio,
  mesActual,
  mudarEstadoPremio,
  rotuloMesAno,
  validarNovoPremio,
  type EstadoPremio,
  type PremioGestao,
  type PremiosGestao,
} from "@/lib/premios";

const PATCH = "supabase/migrations/0038_area_do_colaborador_e_premios.sql";

const ENTRADA =
  "w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none";
const ROTULO = "mb-1 block text-[10px] uppercase tracking-wider text-[#8A8A8A]";

const VAZIO: PremiosGestao = {
  scope: "provincial",
  totais: { premios: 0, valor: 0, entregues: 0, por_entregar: 0 },
  linhas: [],
};

export interface ColaboradorPremiavel {
  id: string;
  nome: string;
  referencia: string | null;
  provincia: string | null;
}

/**
 * Gestão dos prémios.
 *
 * A regra toda está na base (`atribuir_premio` valida colaborador, província,
 * mês, motivo, valor/benefício e duplicados). Aqui só se recolhe o que o gestor
 * escreve e se mostram os erros antes de submeter — para não se perder um
 * formulário inteiro por causa de um campo vazio.
 */
export default function GestaoPremios({
  colaboradores,
  inicialSeller,
}: {
  colaboradores: ColaboradorPremiavel[];
  inicialSeller?: string | null;
}) {
  const [dados, setDados] = useState<PremiosGestao>(VAZIO);
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");

  // Filtros da lista
  const [filtroEstado, setFiltroEstado] = useState<EstadoPremio | "todos">("todos");
  const [filtroMes, setFiltroMes] = useState("");

  // Formulário
  const [seller, setSeller] = useState(inicialSeller ?? "");
  const [mes, setMes] = useState(mesActual());
  const [nome, setNome] = useState("");
  const [valor, setValor] = useState("");
  const [beneficio, setBeneficio] = useState("");
  const [motivo, setMotivo] = useState("");
  const [mensagem, setMensagem] = useState("");
  const [estadoInicial, setEstadoInicial] = useState<EstadoPremio>("atribuido");
  const [aEnviar, setAEnviar] = useState(false);
  const [erroForm, setErroForm] = useState("");
  const [aMudar, setAMudar] = useState<string | null>(null);

  const carregar = useCallback(async () => {
    try {
      const r = await carregarPremiosGestao({
        estado: filtroEstado === "todos" ? null : filtroEstado,
        mes: filtroMes || null,
      });
      setDados(r);
      setErro("");
    } catch (e) {
      setErro(mensagemDeErro(e, PATCH));
    } finally {
      setCarregando(false);
    }
  }, [filtroEstado, filtroMes]);

  useEffect(() => {
    carregar();
  }, [carregar]);

  const colaboradorEscolhido = useMemo(
    () => colaboradores.find((c) => c.id === seller) ?? null,
    [colaboradores, seller]
  );

  function limparFormulario() {
    setNome("");
    setValor("");
    setBeneficio("");
    setMotivo("");
    setMensagem("");
    setEstadoInicial("atribuido");
    setErroForm("");
  }

  async function publicar() {
    setErroForm("");
    setAviso("");

    const n = Number(String(valor).replace(/\s/g, "").replace(",", ".")) || 0;
    const problema = validarNovoPremio({
      seller_id: seller,
      mes,
      nome,
      valor: n,
      beneficio,
      motivo,
    });
    if (problema) {
      setErroForm(problema);
      return;
    }

    setAEnviar(true);
    try {
      const r = await atribuirPremio({
        seller_id: seller,
        mes,
        nome: nome.trim(),
        valor: n,
        beneficio: beneficio.trim() || null,
        motivo: motivo.trim(),
        mensagem: mensagem.trim() || null,
        estado: estadoInicial,
      });
      setAviso(
        `Prémio publicado${r.referencia ? ` (${r.referencia})` : ""}. ${
          colaboradorEscolhido?.nome ?? "O colaborador"
        } recebeu uma notificação.`
      );
      limparFormulario();
      await carregar();
    } catch (e) {
      setErroForm(mensagemDeErro(e, PATCH));
    } finally {
      setAEnviar(false);
    }
  }

  async function avancar(p: PremioGestao) {
    const proximo = PROXIMO_ESTADO[p.estado];
    if (!proximo) return;
    setAMudar(p.id);
    setErro("");
    try {
      await mudarEstadoPremio(p.id, proximo);
      await carregar();
    } catch (e) {
      setErro(mensagemDeErro(e, PATCH));
    } finally {
      setAMudar(null);
    }
  }

  async function apagar(p: PremioGestao) {
    if (!window.confirm(`Apagar o prémio «${p.nome}» de ${p.seller_nome}?`)) return;
    setAMudar(p.id);
    setErro("");
    try {
      await eliminarPremio(p.id);
      await carregar();
    } catch (e) {
      setErro(mensagemDeErro(e, PATCH));
    } finally {
      setAMudar(null);
    }
  }

  return (
    <div>
      <header className="mb-6">
        <h1 className="flex items-center gap-2 text-3xl font-light text-[#F5F5F5]">
          <Trophy size={22} className="text-[#D4A017]" />
          Bónus & Prémios
        </h1>
        <p className="mt-1 max-w-2xl text-sm text-[#A3A3A3]">
          Reconheça o trabalho da equipa. O prémio aparece na conta do colaborador, com o
          motivo e a sua mensagem, e ele recebe uma notificação.
        </p>
      </header>

      {/* ---------- Totais do âmbito ---------- */}
      <div className="mb-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Indicador rotulo="Prémios atribuídos" valor={String(dados.totais.premios)} />
        <Indicador rotulo="Valor total" valor={formatCurrency(dados.totais.valor)} destaque />
        <Indicador rotulo="Por entregar" valor={String(dados.totais.por_entregar)} />
        <Indicador rotulo="Entregues ou pagos" valor={String(dados.totais.entregues)} />
      </div>

      {erro && (
        <div className="mb-4 rounded-lg border border-[#4A2020] bg-[#2A1010] p-3 text-sm text-[#F87171]">
          {erro}
        </div>
      )}
      {aviso && (
        <div className="mb-4 rounded-lg border border-[#1F4D2E] bg-[#0E2417] p-3 text-sm text-[#22C55E]">
          {aviso}
        </div>
      )}

      <div className="grid gap-5 lg:grid-cols-5">
        {/* ---------------- Formulário ---------------- */}
        <section className="rounded-2xl border border-[#D4A017]/30 bg-[#161616] p-5 lg:col-span-2 lg:self-start">
          <h2 className="mb-1 flex items-center gap-1.5 text-sm font-medium text-[#F5F5F5]">
            <Sparkles size={13} className="text-[#D4A017]" />
            Atribuir prémio
          </h2>
          <p className="mb-4 text-[11px] text-[#6F6F6F]">
            Um prémio por colaborador, mês e nome. O valor pode ser zero se o prémio for um
            benefício.
          </p>

          {erroForm && (
            <div className="mb-3 rounded-lg border border-[#4A2020] bg-[#2A1010] p-2.5 text-[11px] text-[#F87171]">
              {erroForm}
            </div>
          )}

          <div className="space-y-3">
            <div>
              <label className={ROTULO} htmlFor="premio-seller">
                Colaborador
              </label>
              <select
                id="premio-seller"
                value={seller}
                onChange={(e) => setSeller(e.target.value)}
                className={ENTRADA}
              >
                <option value="">Escolher colaborador…</option>
                {colaboradores.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.nome}
                    {c.referencia ? ` · ${c.referencia}` : ""}
                    {c.provincia ? ` · ${c.provincia}` : ""}
                  </option>
                ))}
              </select>
            </div>

            <div className="grid gap-3 sm:grid-cols-2">
              <div>
                <label className={ROTULO} htmlFor="premio-mes">
                  Mês de referência
                </label>
                <input
                  id="premio-mes"
                  type="month"
                  value={mes}
                  onChange={(e) => setMes(e.target.value)}
                  className={ENTRADA}
                />
              </div>
              <div>
                <label className={ROTULO} htmlFor="premio-valor">
                  Valor (Kz)
                </label>
                <input
                  id="premio-valor"
                  value={valor}
                  onChange={(e) => setValor(e.target.value)}
                  inputMode="decimal"
                  placeholder="0"
                  className={ENTRADA}
                />
              </div>
            </div>

            <div>
              <label className={ROTULO} htmlFor="premio-nome">
                Nome do prémio
              </label>
              <input
                id="premio-nome"
                value={nome}
                onChange={(e) => setNome(e.target.value)}
                placeholder="Ex.: Prémio de Desempenho"
                className={ENTRADA}
              />
            </div>

            <div>
              <label className={ROTULO} htmlFor="premio-beneficio">
                Benefício (quando não é dinheiro)
              </label>
              <input
                id="premio-beneficio"
                value={beneficio}
                onChange={(e) => setBeneficio(e.target.value)}
                placeholder="Ex.: kit de produtos INUKA"
                className={ENTRADA}
              />
            </div>

            <div>
              <label className={ROTULO} htmlFor="premio-motivo">
                Motivo da atribuição
              </label>
              <textarea
                id="premio-motivo"
                value={motivo}
                onChange={(e) => setMotivo(e.target.value)}
                rows={2}
                placeholder="Ex.: excelente desempenho nas vendas e dedicação à marca."
                className={ENTRADA}
              />
            </div>

            <div>
              <label className={ROTULO} htmlFor="premio-mensagem">
                Mensagem para o colaborador
              </label>
              <textarea
                id="premio-mensagem"
                value={mensagem}
                onChange={(e) => setMensagem(e.target.value)}
                rows={3}
                placeholder="Ex.: Parabéns! Foste um dos colaboradores que mais se destacou neste mês."
                className={ENTRADA}
              />
            </div>

            <div>
              <label className={ROTULO} htmlFor="premio-estado">
                Publicar como
              </label>
              <select
                id="premio-estado"
                value={estadoInicial}
                onChange={(e) => setEstadoInicial(e.target.value as EstadoPremio)}
                className={ENTRADA}
              >
                <option value="atribuido">Atribuído (só anunciar)</option>
                <option value="disponivel">Disponível (pronto a entregar)</option>
              </select>
            </div>

            <button
              onClick={publicar}
              disabled={aEnviar}
              className="mt-1 flex w-full items-center justify-center gap-2 rounded-lg bg-[#D4A017] px-4 py-2.5 text-sm font-semibold tracking-wide text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
            >
              {aEnviar ? (
                <>
                  <Loader2 size={14} className="animate-spin" /> A publicar…
                </>
              ) : (
                <>
                  <Trophy size={14} /> PUBLICAR PRÉMIO
                </>
              )}
            </button>
          </div>
        </section>

        {/* ---------------- Lista ---------------- */}
        <section className="lg:col-span-3">
          <div className="mb-3 flex flex-wrap items-center gap-2">
            <select
              value={filtroEstado}
              onChange={(e) => setFiltroEstado(e.target.value as EstadoPremio | "todos")}
              className="rounded-lg border border-[#333333] bg-[#141414] px-2.5 py-1.5 text-[11px] text-[#D4D4D4] focus:border-[#D4A017] focus:outline-none"
              aria-label="Filtrar por estado"
            >
              <option value="todos">Todos os estados</option>
              {ESTADOS_PREMIO.map((e) => (
                <option key={e} value={e}>
                  {ROTULO_ESTADO_PREMIO[e]}
                </option>
              ))}
            </select>

            <input
              type="month"
              value={filtroMes}
              onChange={(e) => setFiltroMes(e.target.value)}
              className="rounded-lg border border-[#333333] bg-[#141414] px-2.5 py-1.5 text-[11px] text-[#D4D4D4] focus:border-[#D4A017] focus:outline-none"
              aria-label="Filtrar por mês"
            />

            {(filtroEstado !== "todos" || filtroMes) && (
              <button
                onClick={() => {
                  setFiltroEstado("todos");
                  setFiltroMes("");
                }}
                className="text-[11px] text-[#6F6F6F] hover:text-[#D4A017]"
              >
                limpar filtros
              </button>
            )}

            <span className="ml-auto text-[11px] text-[#6F6F6F]">
              {dados.linhas.length} prémio{dados.linhas.length === 1 ? "" : "s"}
            </span>
          </div>

          {carregando ? (
            <div className="space-y-2">
              <div className="h-24 animate-pulse rounded-xl border border-[#262626] bg-[#161616]" />
              <div className="h-24 animate-pulse rounded-xl border border-[#262626] bg-[#161616]" />
            </div>
          ) : dados.linhas.length === 0 ? (
            <div className="rounded-xl border border-dashed border-[#333333] bg-[#141414] p-8 text-center">
              <Trophy size={24} className="mx-auto mb-2 text-[#4A3F1F]" />
              <p className="text-sm text-[#8A8A8A]">Ainda não há prémios com este filtro.</p>
            </div>
          ) : (
            <div className="space-y-2">
              {dados.linhas.map((p) => (
                <article
                  key={p.id}
                  className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4 transition hover:border-[#D4A017]/30"
                >
                  <div className="flex flex-wrap items-start justify-between gap-3">
                    <div className="min-w-0">
                      <div className="flex flex-wrap items-center gap-2">
                        <h3 className="text-sm font-medium text-[#F5F5F5]">{p.nome}</h3>
                        <span
                          className={`rounded-full border px-2 py-0.5 text-[10px] uppercase tracking-wide ${COR_ESTADO_PREMIO[p.estado]}`}
                        >
                          {ROTULO_ESTADO_PREMIO[p.estado]}
                        </span>
                        {!p.visto_em && (
                          <span className="rounded-full bg-[#241E0E] px-2 py-0.5 text-[9px] uppercase tracking-wide text-[#D4A017]">
                            não visto
                          </span>
                        )}
                      </div>

                      <p className="mt-1 flex flex-wrap items-center gap-x-3 gap-y-1 text-[11px] text-[#8A8A8A]">
                        <span className="inline-flex items-center gap-1">
                          <User size={10} />
                          {p.seller_nome}
                          {p.seller_referencia ? ` · ${p.seller_referencia}` : ""}
                        </span>
                        <span className="inline-flex items-center gap-1">
                          <CalendarDays size={10} />
                          {rotuloMesAno(p.mes_chave)}
                        </span>
                        {p.provincia_nome && <span>{p.provincia_nome}</span>}
                      </p>

                      <p className="mt-1 text-[11px] leading-relaxed text-[#6F6F6F]">
                        {p.motivo}
                      </p>
                      {p.mensagem && (
                        <p className="mt-1 border-l border-[#333333] pl-2 text-[11px] italic text-[#8A8A8A]">
                          «{p.mensagem}»
                        </p>
                      )}
                      {p.beneficio && (
                        <p className="mt-1 inline-flex items-center gap-1 text-[11px] text-[#D4A017]">
                          <Gift size={10} />
                          {p.beneficio}
                        </p>
                      )}
                    </div>

                    <div className="text-right">
                      <p className="text-sm text-[#FFD76A]">
                        {p.valor > 0 ? formatCurrency(p.valor) : "benefício"}
                      </p>
                      <p className="text-[10px] text-[#525252]">{dataCurta(p.atribuido_em)}</p>
                    </div>
                  </div>

                  <div className="mt-3 flex flex-wrap items-center gap-2 border-t border-[#242424] pt-3">
                    {PROXIMO_ESTADO[p.estado] && (
                      <button
                        onClick={() => avancar(p)}
                        disabled={aMudar === p.id}
                        className="inline-flex items-center gap-1.5 rounded-lg border border-[#D4A017]/40 bg-[#241E0E] px-3 py-1.5 text-[11px] text-[#FFD76A] transition hover:border-[#D4A017] disabled:opacity-50"
                      >
                        {aMudar === p.id ? (
                          <Loader2 size={11} className="animate-spin" />
                        ) : (
                          <CheckCircle2 size={11} />
                        )}
                        {ROTULO_PROXIMO[p.estado]}
                      </button>
                    )}

                    {p.estado !== "entregue" && p.estado !== "pago" && (
                      <button
                        onClick={() => apagar(p)}
                        disabled={aMudar === p.id}
                        className="inline-flex items-center gap-1.5 rounded-lg px-2 py-1.5 text-[11px] text-[#6F6F6F] transition hover:text-[#F87171] disabled:opacity-50"
                      >
                        <Trash2 size={11} />
                        apagar
                      </button>
                    )}

                    <span className="ml-auto text-[10px] text-[#525252]">
                      {p.referencia ?? ""} · por {p.atribuido_por}
                    </span>
                  </div>
                </article>
              ))}
            </div>
          )}
        </section>
      </div>
    </div>
  );
}

function Indicador({
  rotulo,
  valor,
  destaque,
}: {
  rotulo: string;
  valor: string;
  destaque?: boolean;
}) {
  return (
    <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
      <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">{rotulo}</p>
      <p className={`text-lg font-medium ${destaque ? "text-[#FFD76A]" : "text-[#D4A017]"}`}>
        {valor}
      </p>
    </div>
  );
}
