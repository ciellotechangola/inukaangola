"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { BadgeCheck, Clock3 } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { formatCurrency } from "@/lib/utils";
import { mensagemDeErro } from "@/lib/erros";
import { formatarTaxa } from "@/lib/comissoes";
import {
  BANCO_VAZIO,
  COR_COMISSAO,
  COR_ESTADO,
  ESTADOS_ABERTOS,
  ROTULO_COMISSAO,
  ROTULO_ESTADO,
  ROTULO_METODO,
  XPRESS_VAZIO,
  bancoDe,
  limparDados,
  mensagemSituacao,
  normalizarComissoes,
  normalizarDadosRecebimento,
  normalizarMeusLevantamentos,
  normalizarResumo,
  progressoVendas,
  resumoDestino,
  validarBanco,
  validarXpress,
  xpressDe,
  type ComissaoLinha,
  type DadosBanco,
  type DadosRecebimento,
  type DadosXpress,
  type Levantamento,
  type MetodoRecebimento,
  type ResumoLevantamento,
} from "@/lib/levantamentos";
import {
  ROTULO_CATEGORIA,
  ROTULO_TIPO,
  normalizarDespesasParaColaborador,
  progressoDespesa,
  type DespesaParaColaborador,
} from "@/lib/despesas";

const PATCH = "supabase/PATCH_DESPESAS_INVESTIMENTO.sql";

/** Para onde vai o dinheiro. `receber` = para a mão; `empresa` = paga a INUKA. */
type Destino = "receber" | "empresa";

const ENTRADA =
  "w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none";
const ROTULO = "mb-1 block text-[10px] uppercase tracking-wider text-[#8A8A8A]";

/** Data e hora curtas, no fuso de Angola. */
function quando(iso: string | null): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleString("pt-PT", {
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}

export default function AreaLevantamento() {
  const [resumo, setResumo] = useState<ResumoLevantamento>(normalizarResumo(null));
  const [comissoes, setComissoes] = useState<ComissaoLinha[]>([]);
  const [historico, setHistorico] = useState<Levantamento[]>([]);
  const [recebimento, setRecebimento] = useState<DadosRecebimento>({ xpress: null, banco: null });
  const [despesas, setDespesas] = useState<DespesaParaColaborador[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");

  // Painel do saque
  const [aberto, setAberto] = useState(false);
  const [destino, setDestino] = useState<Destino | null>(null);
  const [metodo, setMetodo] = useState<MetodoRecebimento | null>(null);
  const [despesaId, setDespesaId] = useState<string | null>(null);
  const [valor, setValor] = useState("");
  const [xpress, setXpress] = useState<DadosXpress>({ ...XPRESS_VAZIO });
  const [banco, setBanco] = useState<DadosBanco>({ ...BANCO_VAZIO });
  const [notas, setNotas] = useState("");
  const [aEnviar, setAEnviar] = useState(false);
  const [erroForm, setErroForm] = useState("");

  const carregar = useCallback(async () => {
    const supabase = createClientBrowser();

    // O saldo é do próprio. Passa-se o id explicitamente em vez de confiar no
    // valor por omissão de `p_seller` — o PostgREST tem de reconhecer a
    // assinatura, e um parâmetro em falta dá PGRST202 em vez do saldo.
    const {
      data: { session },
    } = await supabase.auth.getSession();
    const uid = session?.user?.id ?? null;

    if (!uid) {
      setErro("É necessário iniciar sessão para ver as suas comissões.");
      setCarregando(false);
      return;
    }

    const [{ data: brutoResumo, error: e1 }, { data: brutoComissoes }, { data: brutoHist }] =
      await Promise.all([
        supabase.rpc("levantamento_resumo", { p_seller: uid }),
        supabase.rpc("minhas_comissoes", { p_limite: 200 }),
        supabase.rpc("meus_levantamentos", { p_limite: 50 }),
      ]);

    if (e1) {
      setErro(mensagemDeErro(e1, PATCH));
      setCarregando(false);
      return;
    }

    setErro("");
    setResumo(normalizarResumo(brutoResumo));
    setComissoes(normalizarComissoes(brutoComissoes));
    setHistorico(normalizarMeusLevantamentos(brutoHist));

    const { data: brutoDados } = await supabase.rpc("dados_recebimento");
    const guardados = normalizarDadosRecebimento(brutoDados);
    setRecebimento(guardados);
    setXpress(xpressDe(guardados.xpress));
    setBanco(bancoDe(guardados.banco));

    // As despesas que ele pode ajudar a pagar. Se a função ainda não existir
    // (base sem a 0021), a lista fica vazia — o painel continua a funcionar
    // para receber, que é o que já existia.
    const { data: brutoDespesas } = await supabase.rpc("despesas_para_colaborador");
    setDespesas(normalizarDespesasParaColaborador(brutoDespesas));

    setCarregando(false);
  }, []);

  useEffect(() => {
    carregar();
  }, [carregar]);

  /** Um pedido em curso bloqueia outro: o saldo já está reservado. */
  const pedidoAberto = useMemo(
    () => historico.find((l) => ESTADOS_ABERTOS.includes(l.estado)) ?? null,
    [historico]
  );

  const podePedir = resumo.pode_levantar && !pedidoAberto;
  const progresso = progressoVendas(resumo);

  /** A despesa escolhida, quando o destino é a empresa. */
  const despesaEscolhida = useMemo(
    () => despesas.find((d) => d.id === despesaId) ?? null,
    [despesas, despesaId]
  );

  function abrir() {
    setErro("");
    setAviso("");
    setErroForm("");
    setDestino(null);
    setMetodo(null);
    setDespesaId(null);
    setNotas("");
    // Sugere o saldo todo — o colaborador pode baixar.
    setValor(resumo.disponivel > 0 ? String(Math.floor(resumo.disponivel)) : "");
    setXpress(xpressDe(recebimento.xpress));
    setBanco(bancoDe(recebimento.banco));
    setAberto(true);
  }

  function fechar() {
    setAberto(false);
    setDestino(null);
    setMetodo(null);
    setDespesaId(null);
    setErroForm("");
  }

  function dadosDoMetodo(): Record<string, string> {
    return metodo === "xpress" ? limparDados(xpress) : limparDados(banco);
  }

  /** O máximo que faz sentido pedir: o saldo, ou o que falta na despesa. */
  function maximo(): number {
    if (destino === "empresa" && despesaEscolhida) {
      return Math.min(resumo.disponivel, despesaEscolhida.restante);
    }
    return resumo.disponivel;
  }

  function validar(): string | null {
    if (!destino) return "Escolha para onde vai o dinheiro.";
    const n = Number(String(valor).replace(/\s/g, "").replace(",", "."));
    if (!Number.isFinite(n) || n <= 0) return "Indique o valor que quer levantar.";
    if (n > resumo.disponivel) {
      return `O valor pedido é superior ao disponível (${formatCurrency(resumo.disponivel)}).`;
    }

    if (destino === "empresa") {
      if (despesaEscolhida && n > despesaEscolhida.restante) {
        return `Faltam só ${formatCurrency(despesaEscolhida.restante)} nesta despesa.`;
      }
      // Sem despesa escolhida, a nota é o único registo do destino do dinheiro.
      if (!despesaEscolhida && !notas.trim()) {
        return "Escolha a despesa ou escreva em que foi aplicado o dinheiro.";
      }
      return null;
    }

    if (!metodo) return "Escolha como quer receber.";
    const erroDados = metodo === "xpress" ? validarXpress(xpress) : validarBanco(banco);
    if (erroDados) return erroDados;
    return null;
  }

  function valorNumerico(): number {
    const n = Number(String(valor).replace(/\s/g, "").replace(",", "."));
    return Number.isFinite(n) ? n : 0;
  }

  async function confirmar() {
    setErroForm("");
    setAviso("");
    const problema = validar();
    if (problema) {
      setErroForm(problema);
      return;
    }

    const paraEmpresa = destino === "empresa";

    setAEnviar(true);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc("solicitar_levantamento", {
      p_valor: valorNumerico(),
      p_metodo: paraEmpresa ? "empresa" : metodo,
      // Uma despesa da empresa não tem coordenadas de recebimento.
      p_dados: paraEmpresa ? null : dadosDoMetodo(),
      p_notas: notas.trim() || null,
      p_destino: paraEmpresa ? "empresa" : "receber",
      p_despesa_id: paraEmpresa ? despesaId : null,
    });
    setAEnviar(false);

    if (error) {
      setErroForm(mensagemDeErro(error, PATCH));
      return;
    }

    setAviso(
      paraEmpresa
        ? "Pedido enviado para a gestão. O valor fica reservado até a despesa ser confirmada — o saldo baixa quando for marcada como paga."
        : "Pedido enviado para a gestão. O valor fica reservado até à decisão — pode acompanhar o estado aqui em baixo."
    );
    fechar();
    await carregar();
  }

  /** Guarda os dados sem pedir dinheiro: para quem quer deixar tudo pronto. */
  async function guardarDados() {
    setErroForm("");
    setAviso("");
    if (!metodo) {
      setErroForm("Escolha primeiro o método de recebimento.");
      return;
    }
    const problema = metodo === "xpress" ? validarXpress(xpress) : validarBanco(banco);
    if (problema) {
      setErroForm(problema);
      return;
    }

    setAEnviar(true);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc("guardar_dados_recebimento", {
      p_metodo: metodo,
      p_dados: dadosDoMetodo(),
    });
    setAEnviar(false);

    if (error) {
      setErroForm(mensagemDeErro(error, PATCH));
      return;
    }

    setAviso("Dados de recebimento guardados. Na próxima vez já aparecem preenchidos.");
    await carregar();
  }

  if (carregando) {
    return <p className="text-sm text-[#8A8A8A]">A carregar as suas comissões…</p>;
  }

  return (
    <div>
      <div className="mb-6">
        <h1 className="text-3xl font-light text-[#F5F5F5]">Retirar dinheiro</h1>
        <p className="mt-1 text-sm text-[#A3A3A3]">
          Comissão de {formatarTaxa(resumo.taxa)} por produto vendido, calculada venda a venda.
          Só contam as vendas confirmadas e pagas.
        </p>
        <p className="mt-1 text-xs text-[#6F6F6F]">
          Pode receber o dinheiro (XPRESS ou transferência) ou aplicá-lo numa despesa ou
          investimento da INUKA — o saldo baixa da mesma maneira.
        </p>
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

      {/* ---------- Os cinco valores, do maior para o mais líquido ----------
          Total (tudo o que as vendas geraram) → contabilístico (confirmado e
          ainda na conta) → disponível (o que se pode pedir). Os pendentes e o
          já levantado explicam a diferença entre eles. */}
      <div className="mb-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
        <Cartao
          rotulo="Total de comissões"
          valor={formatCurrency(resumo.total_ganho)}
          detalhe="tudo o que já gerou"
          grande
        />
        <Cartao
          rotulo="Saldo contabilístico"
          valor={formatCurrency(resumo.saldo_contabilistico)}
          detalhe="confirmado, na conta"
          grande
        />
        <Cartao
          rotulo="Disponível para levantar"
          valor={formatCurrency(resumo.disponivel)}
          detalhe={
            resumo.reservado > 0
              ? `${formatCurrency(resumo.reservado)} reservado`
              : "sem valores reservados"
          }
          destaque
        />
        <Cartao
          rotulo="Por confirmar"
          valor={formatCurrency(resumo.comissoes_pendentes)}
          detalhe={
            resumo.vendas_pendentes > 0
              ? `${resumo.vendas_pendentes} venda${resumo.vendas_pendentes === 1 ? "" : "s"} por liquidar`
              : "vendas ainda não pagas"
          }
        />
        <Cartao
          rotulo="Já levantado"
          valor={formatCurrency(resumo.total_pago)}
          detalhe={
            resumo.pago_em_despesas > 0
              ? `${formatCurrency(resumo.pago_em_despesas)} em despesas da empresa`
              : "total pago pela gestão"
          }
        />
      </div>

      {/* ---------- Desbloqueio / botão ---------- */}
      <div className="mb-8 rounded-xl border border-[#262626] bg-[#1A1A1A] p-5">
        {resumo.habilitado ? (
          <div>
            <div className="flex flex-wrap items-center justify-between gap-4">
              <div className="min-w-0">
                <p className="flex items-center gap-1.5 text-sm text-[#4ADE80]">
                  <BadgeCheck size={14} />
                  {mensagemSituacao(resumo)}
                </p>
                <p className="mt-1 text-xs text-[#8A8A8A]">
                  {resumo.vendas_validas} venda{resumo.vendas_validas === 1 ? "" : "s"} válida
                  {resumo.vendas_validas === 1 ? "" : "s"} · {resumo.vendas_pagas} já paga
                  {resumo.vendas_pagas === 1 ? "" : "s"} pelo cliente
                  {resumo.vendas_registadas !== resumo.vendas_validas
                    ? ` · ${resumo.vendas_registadas} operaç${resumo.vendas_registadas === 1 ? "ão" : "ões"} registada${resumo.vendas_registadas === 1 ? "" : "s"}`
                    : ""}
                </p>
                <p className="mt-1 text-xs text-[#8A8A8A]">
                  {pedidoAberto
                    ? `Tem o pedido ${pedidoAberto.referencia ?? ""} em curso (${ROTULO_ESTADO[pedidoAberto.estado].toLowerCase()}). O saldo fica reservado até à decisão.`
                    : resumo.disponivel > 0
                      ? "Pode levantar o valor que quiser, até ao saldo disponível."
                      : "Ainda não tem saldo confirmado para levantar."}
                </p>
              </div>
              <button
                onClick={abrir}
                disabled={!podePedir}
                title={
                  pedidoAberto
                    ? "Já tem um levantamento em curso"
                    : resumo.disponivel <= 0
                      ? "Sem saldo disponível"
                      : undefined
                }
                className="rounded-lg bg-[#D4A017] px-8 py-3 text-sm font-semibold tracking-wide text-[#111111] transition hover:bg-[#FFD76A] disabled:cursor-not-allowed disabled:opacity-40"
              >
                SACAR
              </button>
            </div>

            {/* Vendas por liquidar: avisa-se, mas não se congela o que já está
                confirmado. O dinheiro do cliente que ainda não pagou nunca
                entrou no disponível — é por isso que a frase fala em «parte
                confirmada» e não em «bloqueado». */}
            {resumo.tem_pendentes && (
              <p className="mt-3 rounded-lg border border-[#4A3F1F] bg-[#241E0E]/60 px-3 py-2 text-[11px] leading-relaxed text-[#D4A017]">
                Existem pagamentos de clientes pendentes:{" "}
                {formatCurrency(resumo.comissoes_pendentes)} em comissões ainda por
                confirmar{resumo.vendas_pendentes > 0
                  ? ` (${resumo.vendas_pendentes} venda${resumo.vendas_pendentes === 1 ? "" : "s"})`
                  : ""}
                . Só a parte confirmada — {formatCurrency(resumo.disponivel)} — pode ser
                levantada agora.
              </p>
            )}
          </div>
        ) : (
          <div>
            <p className="flex items-center gap-1.5 text-sm text-[#FFD76A]">
              <Clock3 size={14} />
              {mensagemSituacao(resumo)}
            </p>
            <p className="mt-1 text-xs text-[#8A8A8A]">
              O primeiro levantamento abre aos {resumo.vendas_minimas} produtos vendidos e
              válidos — uma venda anulada não conta. Já tem {resumo.vendas_validas}
              {resumo.vendas_registadas !== resumo.vendas_validas
                ? ` (em ${resumo.vendas_registadas} operações)`
                : ""}
              .
            </p>
            <div className="mt-3 h-2 w-full overflow-hidden rounded-full bg-[#262626]">
              <div
                className="h-full rounded-full bg-[#D4A017] transition-all"
                style={{ width: `${progresso}%` }}
              />
            </div>
            <div className="mt-1 flex justify-between text-[10px] text-[#6F6F6F]">
              <span>{progresso} %</span>
              <span>
                {resumo.vendas_validas} / {resumo.vendas_minimas} vendas
              </span>
            </div>
            <button
              disabled
              className="mt-4 cursor-not-allowed rounded-lg bg-[#D4A017] px-8 py-3 text-sm font-semibold tracking-wide text-[#111111] opacity-40"
            >
              SACAR
            </button>
          </div>
        )}
      </div>

      {/* ---------- Painel de saque ---------- */}
      {aberto && (
        <div className="mb-8 rounded-xl border border-[#D4A017]/40 bg-[#121212] p-5">
          <div className="mb-4 flex items-center justify-between">
            <h2 className="text-sm uppercase tracking-wider text-[#D4A017]">
              {!destino
                ? "Para onde vai o dinheiro?"
                : destino === "empresa"
                  ? "Pagar despesa da empresa"
                  : metodo
                    ? ROTULO_METODO[metodo]
                    : "Como quer receber?"}
            </h2>
            <button onClick={fechar} className="text-xs text-[#8A8A8A] hover:text-[#F5F5F5]">
              fechar
            </button>
          </div>

          {erroForm && (
            <div className="mb-4 rounded-lg border border-[#4A2020] bg-[#2A1010] p-3 text-sm text-[#F87171]">
              {erroForm}
            </div>
          )}

          {/* Passo 1 — o destino: receber, ou pagar uma despesa da INUKA */}
          {!destino ? (
            <div className="grid gap-3 sm:grid-cols-2">
              <OpcaoMetodo
                titulo="Receber agora"
                descricao="O dinheiro sai para si: XPRESS ou transferência bancária."
                activo={false}
                onClick={() => {
                  setDestino("receber");
                  setErroForm("");
                }}
              />
              <OpcaoMetodo
                titulo="Pagar despesa ou investimento da INUKA"
                descricao="A sua comissão paga uma despesa da empresa. O saldo baixa na mesma, mas o dinheiro fica na INUKA."
                activo={false}
                onClick={() => {
                  setDestino("empresa");
                  setErroForm("");
                }}
              />
            </div>
          ) : destino === "receber" && !metodo ? (
            /* Passo 2a — como recebe */
            <>
              <button
                onClick={() => {
                  setDestino(null);
                  setErroForm("");
                }}
                className="mb-4 text-[11px] text-[#8A8A8A] hover:text-[#D4A017]"
              >
                ← escolher outro destino
              </button>
              <div className="grid gap-3 sm:grid-cols-2">
                <OpcaoMetodo
                  titulo="XPRESS"
                  descricao="Recebe numa conta XPRESS. Indique o número da conta ou o telefone associado."
                  activo={false}
                  onClick={() => {
                    setMetodo("xpress");
                    setErroForm("");
                  }}
                />
                <OpcaoMetodo
                  titulo="Transferência bancária"
                  descricao="Recebe numa conta bancária. Indique o titular, o banco e o número de conta ou IBAN."
                  activo={false}
                  onClick={() => {
                    setMetodo("transferencia");
                    setErroForm("");
                  }}
                />
              </div>
            </>
          ) : (
            <>
              <button
                onClick={() => {
                  if (destino === "empresa") setDestino(null);
                  else setMetodo(null);
                  setErroForm("");
                }}
                className="mb-4 text-[11px] text-[#8A8A8A] hover:text-[#D4A017]"
              >
                {destino === "empresa" ? "← escolher outro destino" : "← escolher outro método"}
              </button>

              {/* Despesas por pagar: é o que ele pode escolher financiar */}
              {destino === "empresa" && (
                <div className="mb-4">
                  {despesas.length === 0 ? (
                    <p className="rounded-lg border border-[#262626] bg-[#161616] p-3 text-[11px] text-[#8A8A8A]">
                      A gestão ainda não registou despesas por pagar. Pode na mesma aplicar a
                      comissão na empresa — escreva em baixo em que foi aplicado.
                    </p>
                  ) : (
                    <div className="space-y-2">
                      {despesas.map((d) => (
                        <button
                          key={d.id}
                          type="button"
                          onClick={() => {
                            setDespesaId(despesaId === d.id ? null : d.id);
                            setErroForm("");
                          }}
                          aria-pressed={despesaId === d.id}
                          className={`w-full rounded-xl border p-3 text-left transition ${
                            despesaId === d.id
                              ? "border-[#D4A017] bg-[#241E0E]"
                              : "border-[#333333] bg-[#161616] hover:border-[#D4A017]/50"
                          }`}
                        >
                          <div className="flex flex-wrap items-baseline justify-between gap-2">
                            <p className="text-sm text-[#F5F5F5]">{d.descricao}</p>
                            <span className="shrink-0 text-sm text-[#D4A017]">
                              {formatCurrency(d.restante)}
                            </span>
                          </div>
                          <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
                            {ROTULO_TIPO[d.tipo]} · {ROTULO_CATEGORIA[d.categoria]}
                            {d.provincia ? ` · ${d.provincia}` : ""}
                            {d.referencia ? ` · ${d.referencia}` : ""}
                          </p>
                          {d.coberto > 0 && (
                            <div className="mt-2">
                              <div className="h-1 w-full overflow-hidden rounded-full bg-[#262626]">
                                <div
                                  className="h-full rounded-full bg-[#D4A017]"
                                  style={{ width: `${progressoDespesa(d)}%` }}
                                />
                              </div>
                              <p className="mt-1 text-[10px] text-[#6F6F6F]">
                                {formatCurrency(d.coberto)} de {formatCurrency(d.valor)} já pagos
                                por comissões
                              </p>
                            </div>
                          )}
                        </button>
                      ))}
                      <p className="text-[10px] text-[#525252]">
                        Toque outra vez para não escolher nenhuma.
                      </p>
                    </div>
                  )}
                </div>
              )}

              {/* Valor */}
              <div className="mb-4">
                <label className={ROTULO} htmlFor="valor">
                  {destino === "empresa" ? "Valor a aplicar (Kz)" : "Valor a levantar (Kz)"}
                </label>
                <div className="flex gap-2">
                  <input
                    id="valor"
                    value={valor}
                    onChange={(e) => setValor(e.target.value)}
                    inputMode="decimal"
                    placeholder="0"
                    className={ENTRADA}
                  />
                  <button
                    type="button"
                    onClick={() => setValor(String(Math.floor(maximo())))}
                    className="shrink-0 rounded-lg border border-[#404040] px-3 text-xs text-[#D4D4D4] transition hover:border-[#D4A017]"
                  >
                    Tudo
                  </button>
                </div>
                <p className="mt-1 text-[11px] text-[#525252]">
                  Disponível: {formatCurrency(resumo.disponivel)}
                  {destino === "empresa" && despesaEscolhida
                    ? ` · falta nesta despesa: ${formatCurrency(despesaEscolhida.restante)}`
                    : ""}
                </p>
              </div>

              {/* Dados do método — só quando recebe */}
              {destino === "receber" &&
                (metodo === "xpress" ? (
                  <div className="grid gap-3 sm:grid-cols-2">
                    <Campo
                      id="xp-titular"
                      rotulo="Titular da conta"
                      valor={xpress.titular}
                      onChange={(v) => setXpress({ ...xpress, titular: v })}
                      placeholder="Nome completo"
                    />
                    <Campo
                      id="xp-telefone"
                      rotulo="Telefone XPRESS"
                      valor={xpress.telefone}
                      onChange={(v) => setXpress({ ...xpress, telefone: v })}
                      placeholder="+244 9xx xxx xxx"
                    />
                    <Campo
                      id="xp-conta"
                      rotulo="Número da conta XPRESS"
                      valor={xpress.conta}
                      onChange={(v) => setXpress({ ...xpress, conta: v })}
                      placeholder="Opcional se indicar o telefone"
                    />
                  </div>
                ) : (
                  <div className="grid gap-3 sm:grid-cols-2">
                    <Campo
                      id="bk-titular"
                      rotulo="Titular da conta"
                      valor={banco.titular}
                      onChange={(v) => setBanco({ ...banco, titular: v })}
                      placeholder="Nome como está no banco"
                    />
                    <Campo
                      id="bk-banco"
                      rotulo="Banco"
                      valor={banco.banco}
                      onChange={(v) => setBanco({ ...banco, banco: v })}
                      placeholder="Ex.: BAI, BFA, BIC, Standard Bank"
                    />
                    <Campo
                      id="bk-conta"
                      rotulo="Número de conta"
                      valor={banco.conta}
                      onChange={(v) => setBanco({ ...banco, conta: v })}
                      placeholder="Número da conta"
                    />
                    <Campo
                      id="bk-iban"
                      rotulo="IBAN (opcional)"
                      valor={banco.iban}
                      onChange={(v) => setBanco({ ...banco, iban: v })}
                      placeholder="AO06 0000 0000 0000 0000 0000 0"
                    />
                    <Campo
                      id="bk-agencia"
                      rotulo="Agência (opcional)"
                      valor={banco.agencia}
                      onChange={(v) => setBanco({ ...banco, agencia: v })}
                      placeholder="Balcão / agência"
                    />
                  </div>
                ))}

              <div className="mt-4">
                <label className={ROTULO} htmlFor="notas">
                  {destino === "empresa"
                    ? "Em que foi aplicado? (obrigatório sem despesa escolhida)"
                    : "Nota para a gestão (opcional)"}
                </label>
                <input
                  id="notas"
                  value={notas}
                  onChange={(e) => setNotas(e.target.value)}
                  placeholder={
                    destino === "empresa"
                      ? "Ex.: material para a delegação do Uíge"
                      : "Ex.: pode processar até sexta"
                  }
                  className={ENTRADA}
                />
              </div>

              <p className="mt-3 rounded-lg border border-[#262626] bg-[#161616] p-3 text-[11px] text-[#8A8A8A]">
                {destino === "empresa" ? (
                  <>
                    O valor sai do seu saldo de comissões e fica na INUKA como pagamento de uma
                    despesa. A gestão confirma antes de o saldo baixar.
                  </>
                ) : (
                  <>
                    {resumoDestino(metodo ?? "xpress", dadosDoMetodo())} — estes dados ficam
                    guardados no seu perfil e aparecem preenchidos no próximo pedido. Só a gestão
                    os vê.
                  </>
                )}
              </p>

              <div className="mt-5 flex flex-wrap gap-2">
                <button
                  onClick={confirmar}
                  disabled={aEnviar}
                  className="rounded-lg bg-[#D4A017] px-5 py-2.5 text-sm font-semibold tracking-wide text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                >
                  {aEnviar
                    ? "A enviar…"
                    : destino === "empresa"
                      ? "APLICAR NA DESPESA"
                      : "CONFIRMAR SAQUE"}
                </button>
                {destino === "receber" && (
                  <button
                    onClick={guardarDados}
                    disabled={aEnviar}
                    className="rounded-lg border border-[#404040] px-4 py-2.5 text-sm text-[#D4D4D4] transition hover:border-[#D4A017] disabled:opacity-50"
                  >
                    Guardar dados
                  </button>
                )}
                <button
                  onClick={fechar}
                  className="rounded-lg px-4 py-2.5 text-sm text-[#8A8A8A] transition hover:text-[#F5F5F5]"
                >
                  Cancelar
                </button>
              </div>
            </>
          )}
        </div>
      )}

      {/* ---------- Histórico de pedidos ---------- */}
      <section className="mb-8">
        <h2 className="mb-3 text-sm font-medium text-[#F5F5F5]">Histórico de levantamentos</h2>
        {historico.length === 0 ? (
          <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-6 text-sm text-[#6F6F6F]">
            Ainda não pediu nenhum levantamento.
          </div>
        ) : (
          <div className="space-y-2">
            {historico.map((l) => (
              <div key={l.id} className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
                <div className="flex flex-wrap items-center justify-between gap-3">
                  <div className="min-w-0">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="text-sm font-medium text-[#F5F5F5]">
                        {l.referencia ?? "Levantamento"}
                      </span>
                      <span
                        className={`rounded-full border px-2 py-0.5 text-[10px] uppercase tracking-wide ${COR_ESTADO[l.estado]}`}
                      >
                        {ROTULO_ESTADO[l.estado]}
                      </span>
                      <span className="text-[10px] text-[#6F6F6F]">
                        {ROTULO_METODO[l.metodo]}
                      </span>
                    </div>
                    <p className="mt-1 text-[11px] text-[#8A8A8A]">
                      Pedido em {quando(l.solicitado_em)}
                      {l.pago_em ? ` · pago em ${quando(l.pago_em)}` : ""}
                    </p>
                    {l.despesa && (
                      <p className="mt-1 text-[11px] text-[#FFD76A]">
                        Aplicado em: {l.despesa}
                      </p>
                    )}
                    {l.estado === "rejeitado" && l.motivo && (
                      <p className="mt-1 text-[11px] text-[#F87171]">Motivo: {l.motivo}</p>
                    )}
                    {/* O estado em linguagem de quem espera pelo dinheiro:
                        «pendente» não diz nada a ninguém. */}
                    <p
                      className={`mt-1 text-[11px] ${
                        l.estado === "pago"
                          ? "text-[#4ADE80]"
                          : l.estado === "rejeitado"
                            ? "text-[#F87171]"
                            : "text-[#6F6F6F]"
                      }`}
                    >
                      {l.estado === "pendente"
                        ? "Levantamento solicitado — aguarda aprovação da gestão. O valor está reservado e não pode ser pedido outra vez."
                        : l.estado === "aprovado"
                          ? "Levantamento aprovado — a caminho do pagamento."
                          : l.estado === "em_processamento"
                            ? "Levantamento em processamento."
                            : l.estado === "pago"
                              ? "Levantamento concluído — dinheiro entregue."
                              : "Levantamento recusado."}
                    </p>
                  </div>
                  <span className="shrink-0 text-sm text-[#D4A017]">
                    {formatCurrency(l.valor)}
                  </span>
                </div>
              </div>
            ))}
          </div>
        )}
      </section>

      {/* ---------- Comissões por produto ---------- */}
      <section>
        <div className="mb-3 flex items-baseline justify-between">
          <h2 className="text-sm font-medium text-[#F5F5F5]">Comissões produto a produto</h2>
          <span className="text-[11px] text-[#6F6F6F]">
            {comissoes.length} produto{comissoes.length === 1 ? "" : "s"}
          </span>
        </div>
        {comissoes.length === 0 ? (
          <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-6 text-sm text-[#6F6F6F]">
            Ainda não tem vendas com comissão.
          </div>
        ) : (
          <div className="overflow-hidden rounded-xl border border-[#262626] bg-[#1A1A1A]">
            <div className="divide-y divide-[#262626]">
              {comissoes.map((c, i) => (
                <div
                  key={`${c.sale_id}-${i}`}
                  className="flex flex-wrap items-center gap-3 p-3 text-sm"
                >
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-[#F5F5F5]">
                      {c.produto}
                      {c.quantidade > 1 && (
                        <span className="ml-2 rounded bg-[#241E0E] px-1.5 py-0.5 text-[10px] text-[#D4A017]">
                          × {c.quantidade}
                        </span>
                      )}
                    </p>
                    <p className="text-[11px] text-[#6F6F6F]">
                      {c.referencia} · {quando(c.criada_em)}
                      {c.provincia ? ` · ${c.provincia}` : ""} · {formatarTaxa(c.taxa)}
                    </p>
                  </div>
                  <span className="text-xs text-[#A3A3A3]">{formatCurrency(c.total)}</span>
                  <span className={`w-24 text-right text-xs ${COR_COMISSAO[c.estado]}`}>
                    {ROTULO_COMISSAO[c.estado]}
                  </span>
                  <span className="w-24 text-right text-sm text-[#D4A017]">
                    {formatCurrency(c.comissao)}
                  </span>
                </div>
              ))}
            </div>
          </div>
        )}
        <p className="mt-3 text-[11px] text-[#525252]">
          Cada produto vendido é uma venda: leva 10 % do valor de cada um, mesmo quando saem
          vários na mesma operação. Uma venda cancelada não gera comissão; uma venda por
          confirmar fica «por pagar» até a gestão a marcar como paga.
        </p>
      </section>
    </div>
  );
}

function Cartao({
  rotulo,
  valor,
  detalhe,
  destaque,
  grande,
}: {
  rotulo: string;
  valor: string;
  detalhe?: string;
  destaque?: boolean;
  /** Os dois primeiros números são a hierarquia: valem mais um tamanho. */
  grande?: boolean;
}) {
  return (
    <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
      <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">{rotulo}</p>
      <p
        className={`${grande ? "text-xl" : "text-lg"} font-medium ${
          destaque ? "text-[#FFD76A]" : "text-[#D4A017]"
        }`}
      >
        {valor}
      </p>
      {detalhe && <p className="mt-0.5 text-[11px] text-[#525252]">{detalhe}</p>}
    </div>
  );
}

function OpcaoMetodo({
  titulo,
  descricao,
  activo,
  onClick,
}: {
  titulo: string;
  descricao: string;
  activo: boolean;
  onClick: () => void;
}) {
  return (
    <button
      onClick={onClick}
      className={`rounded-xl border p-4 text-left transition ${
        activo
          ? "border-[#D4A017] bg-[#241E0E]"
          : "border-[#333333] bg-[#161616] hover:border-[#D4A017]/50"
      }`}
    >
      <p className="text-sm font-medium text-[#F5F5F5]">{titulo}</p>
      <p className="mt-1 text-[11px] leading-relaxed text-[#8A8A8A]">{descricao}</p>
    </button>
  );
}

function Campo({
  id,
  rotulo,
  valor,
  onChange,
  placeholder,
}: {
  id: string;
  rotulo: string;
  valor: string;
  onChange: (v: string) => void;
  placeholder?: string;
}) {
  return (
    <div>
      <label className={ROTULO} htmlFor={id}>
        {rotulo}
      </label>
      <input
        id={id}
        value={valor}
        onChange={(e) => onChange(e.target.value)}
        placeholder={placeholder}
        className={ENTRADA}
      />
    </div>
  );
}
