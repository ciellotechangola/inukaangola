"use client";

import { useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import {
  ArrowDownToLine,
  BadgeCheck,
  Ban,
  ChevronDown,
  ChevronUp,
  Clock3,
  Coins,
  Loader2,
  Pencil,
  Percent,
  RotateCcw,
  Wallet,
} from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { mensagemDeErro } from "@/lib/erros";
import { formatCurrency } from "@/lib/utils";
import {
  mensagemSituacao,
  normalizarResumo,
  progressoVendas,
  type ResumoLevantamento,
} from "@/lib/levantamentos";
import {
  COR_ESTADO_VENDA,
  ROTULO_ESTADO_VENDA,
  estadoVendaDe,
  type EstadoVenda,
} from "@/lib/vendas";

export interface LinhaVendaColaborador {
  id: string;
  quantity: number;
  unit_price: number;
  total_price: number;
  produto: string | null;
}

export interface VendaColaborador {
  id: string;
  reference: string;
  total_amount: number;
  status: string;
  payment_status: string;
  estado_venda: string;
  created_at: string;
  payment_method: string | null;
  /** Percentagem definida só para esta venda; nula = taxa do ciclo. */
  taxa_comissao_manual: number | null;
  taxa: number | null;
  comissao: number | null;
  comissao_status: string | null;
  linhas: LinhaVendaColaborador[];
}

/**
 * O dinheiro deste colaborador, e as vendas que o produzem.
 *
 * A ficha da gestão tinha o mesmo defeito que a área do colaborador tinha: os
 * números financeiros apareciam a seguir ao formulário, espalhados por oito
 * indicadores iguais, e o saldo pendente era um valor sem porta nenhuma. Para
 * confirmar um pagamento era preciso sair da ficha e procurar a venda em
 * «Vendas».
 *
 * Aqui as duas coisas estão juntas, pela ordem em que se usam:
 *
 *   1. os três degraus do dinheiro (total → contabilístico → disponível);
 *   2. o pendente, que é um botão: leva às vendas por confirmar;
 *   3. as vendas, onde «Marcar como pago» corre `confirmar_pagamento_venda` e
 *      relê o resumo — o saldo muda à vista, sem sair da página.
 *
 * Nada é calculado aqui: o resumo vem de `levantamento_resumo(p_seller)` e a
 * confirmação de `confirmar_pagamento_venda`. A interface só volta a ler.
 */
export default function FinanceiroColaborador({
  sellerId,
  resumoInicial,
  vendasIniciais,
  falhaLeitura,
}: {
  sellerId: string;
  resumoInicial: ResumoLevantamento;
  vendasIniciais: VendaColaborador[];
  falhaLeitura?: string | null;
}) {
  const router = useRouter();
  const listaRef = useRef<HTMLDivElement>(null);

  const [resumo, setResumo] = useState(resumoInicial);
  const [vendas, setVendas] = useState(vendasIniciais);
  const [filtro, setFiltro] = useState<"todas" | "por_validar" | "pendente" | "pago">("todas");
  const [aberta, setAberta] = useState<string | null>(null);
  const [ocupada, setOcupada] = useState<string | null>(null);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const [aCorrigir, setACorrigir] = useState<string | null>(null);
  const [aTaxa, setATaxa] = useState<string | null>(null);
  const [taxaEdicoes, setTaxaEdicoes] = useState<Record<string, string>>({});
  const [aRejeitar, setARejeitar] = useState<string | null>(null);
  const [motivoRejeicao, setMotivoRejeicao] = useState("");
  const [edicoes, setEdicoes] = useState<Record<string, { qtd: string; preco: string }>>({});

  const progresso = progressoVendas(resumo);

  const porValidar = useMemo(
    () => vendas.filter((v) => v.estado_venda === "pendente_validacao").length,
    [vendas]
  );

  const porConfirmar = useMemo(
    () =>
      vendas.filter(
        (v) =>
          v.status !== "cancelled" &&
          (v.estado_venda === "validada" || v.estado_venda === "pendente_pagamento")
      ).length,
    [vendas]
  );

  const linhas = useMemo(() => {
    return vendas.filter((v) => {
      if (filtro === "todas") return true;
      if (filtro === "por_validar") return v.estado_venda === "pendente_validacao";
      if (filtro === "pago") return v.estado_venda === "pago";
      return (
        v.status !== "cancelled" &&
        (v.estado_venda === "validada" || v.estado_venda === "pendente_pagamento")
      );
    });
  }, [vendas, filtro]);

  /** Volta a ler o resumo e a lista — é assim que o saldo acompanha. */
  async function sincronizar() {
    const supabase = createClientBrowser();
    const [resumoRes, vendasRes] = await Promise.all([
      supabase.rpc("levantamento_resumo", { p_seller: sellerId }),
      supabase
        .from("sales")
        .select(
          "id, reference, total_amount, status, payment_status, estado_venda, created_at, payment_method, taxa_comissao_manual, taxa, comissao, comissao_status, sale_items(id, quantity, unit_price, total_price, product_snapshot)"
        )
        .eq("seller_id", sellerId)
        .order("created_at", { ascending: false })
        .limit(20),
    ]);

    setResumo(normalizarResumo(resumoRes.data));
    if (!vendasRes.error) setVendas(normalizarVendas(vendasRes.data));
    router.refresh();
  }

  function irParaPendentes() {
    setFiltro("pendente");
    listaRef.current?.scrollIntoView({ behavior: "smooth", block: "start" });
  }

  /** Validar ou rejeitar o registo (0042). */
  async function validar(
    v: VendaColaborador,
    decisao: "validada" | "rejeitada",
    motivo: string | null
  ) {
    setErro("");
    setAviso("");
    setOcupada(v.id);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc("validar_venda", {
      p_venda: v.id,
      p_decisao: decisao,
      p_motivo: motivo,
    });

    if (error) {
      setErro(mensagemDeErro(error, "supabase/migrations/0042_validacao_das_vendas.sql"));
      setOcupada(null);
      return;
    }

    setAviso(
      decisao === "validada"
        ? `${v.reference} validada. Fica a aguardar o pagamento.`
        : `${v.reference} rejeitada. O stock voltou ao inventário.`
    );
    setARejeitar(null);
    setMotivoRejeicao("");
    setOcupada(null);
    await sincronizar();
  }

  async function confirmar(v: VendaColaborador) {
    setErro("");
    setAviso("");
    setOcupada(v.id);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc("confirmar_pagamento_venda", { p_venda: v.id });

    if (error) {
      setErro(mensagemDeErro(error, "supabase/PATCH_TAREFAS_GESTOR.sql"));
      setOcupada(null);
      return;
    }

    setAviso(
      `${v.reference} marcada como paga. A comissão passou a confirmada e o saldo do colaborador já reflecte isso.`
    );
    setAberta(null);
    await sincronizar();
    setOcupada(null);
  }

  async function reabrir(v: VendaColaborador) {
    if (
      !window.confirm(
        `Reabrir o pagamento de ${v.reference}? O valor volta a «por confirmar» e o saldo do colaborador desce.`
      )
    ) {
      return;
    }

    setErro("");
    setAviso("");
    setOcupada(v.id);
    const supabase = createClientBrowser();
    const { error } = await supabase.rpc("reabrir_pagamento_venda", {
      p_venda: v.id,
      p_motivo: "Reaberto pela ficha do colaborador",
    });

    if (error) {
      setErro(mensagemDeErro(error, "supabase/PATCH_TAREFAS_GESTOR.sql"));
      setOcupada(null);
      return;
    }

    setAviso(`${v.reference} voltou a «por confirmar».`);
    setAberta(null);
    await sincronizar();
    setOcupada(null);
  }

  async function anular(v: VendaColaborador) {
    if (
      !window.confirm(
        `Anular a venda ${v.reference}? Deixa de contar para as vendas e para a comissão. O registo mantém-se, marcado como cancelado.`
      )
    ) {
      return;
    }

    setErro("");
    setAviso("");
    setOcupada(v.id);
    const supabase = createClientBrowser();
    const { error } = await supabase.from("sales").update({ status: "cancelled" }).eq("id", v.id);

    if (error) {
      const texto = mensagemDeErro(error, "supabase/PATCH_TAREFAS_GESTOR.sql");
      setErro(
        /comissão paga/i.test(texto)
          ? "Esta venda já tem a comissão paga. Anule o pagamento em Levantamentos antes de a anular."
          : texto
      );
      setOcupada(null);
      return;
    }

    setAviso(`Venda ${v.reference} anulada.`);
    await sincronizar();
    setOcupada(null);
  }

  async function guardarCorrecao(v: VendaColaborador) {
    setErro("");
    setAviso("");
    setOcupada(v.id);
    const supabase = createClientBrowser();

    // Sequencial de propósito: cada UPDATE faz o Postgres recalcular o total a
    // partir de todas as linhas. Em paralelo, a última escrita podia somar um
    // estado que já não existe.
    for (const l of v.linhas) {
      const estado = edicoes[l.id];
      if (!estado) continue;

      const qtd = Math.max(1, Math.trunc(Number(estado.qtd) || 0));
      const preco = Math.max(0, Number(String(estado.preco).replace(",", ".")) || 0);
      if (qtd === l.quantity && preco === Number(l.unit_price)) continue;

      const { error } = await supabase
        .from("sale_items")
        .update({ quantity: qtd, unit_price: preco, total_price: qtd * preco })
        .eq("id", l.id);

      if (error) {
        const texto = mensagemDeErro(error, "supabase/PATCH_TAREFAS_GESTOR.sql");
        setErro(
          /comissão paga/i.test(texto)
            ? "Esta venda já tem a comissão paga. Anule o pagamento em Levantamentos antes de a corrigir."
            : texto
        );
        setOcupada(null);
        return;
      }
    }

    setAviso("Venda corrigida. O total e a comissão acompanharam.");
    setACorrigir(null);
    setAberta(null);
    await sincronizar();
    setOcupada(null);
  }

  /**
   * Percentagem a pagar SÓ nesta venda (0043). Vazia = voltar à taxa do ciclo.
   * A RPC recusa comissões já pagas e tudo o que não seja gestão; a base é a
   * regra, aqui só se mostra o erro e se volta a ler o saldo.
   */
  async function guardarTaxa(v: VendaColaborador) {
    const texto = (taxaEdicoes[v.id] ?? "").trim().replace(",", ".");
    if (texto !== "" && (!Number.isFinite(Number(texto)) || Number(texto) < 0 || Number(texto) > 100)) {
      setErro("A percentagem tem de estar entre 0 e 100. Deixe vazio para voltar à taxa do ciclo.");
      return;
    }

    setErro("");
    setAviso("");
    setOcupada(v.id);
    const supabase = createClientBrowser();
    const { data, error } = await supabase.rpc("definir_taxa_venda", {
      p_venda: v.id,
      p_taxa: texto === "" ? null : Number(texto) / 100,
      p_motivo: `Ficha do colaborador · ${v.reference}`,
    });

    if (error) {
      setErro(mensagemDeErro(error, "supabase/migrations/0043_ciclo_mensal_e_taxa_por_venda.sql"));
      setOcupada(null);
      return;
    }

    const r = data as { taxa?: number; comissao?: number } | null;
    setAviso(
      texto === ""
        ? `${v.reference} voltou à taxa do ciclo.`
        : `${v.reference} passa a pagar ${(Number(r?.taxa ?? Number(texto) / 100) * 100).toFixed(1).replace(".", ",")} % — comissão ${formatCurrency(Number(r?.comissao ?? 0))}.`
    );
    setATaxa(null);
    setAberta(null);
    await sincronizar();
    setOcupada(null);
  }

  function abrir(v: VendaColaborador) {
    setErro("");
    setAviso("");
    if (aberta === v.id) {
      setAberta(null);
      return;
    }
    const inicial: Record<string, { qtd: string; preco: string }> = {};
    for (const l of v.linhas) {
      inicial[l.id] = { qtd: String(l.quantity), preco: String(Number(l.unit_price)) };
    }
    setEdicoes((antes) => ({ ...antes, ...inicial }));
    setTaxaEdicoes((antes) => ({
      ...antes,
      [v.id]: v.taxa_comissao_manual === null ? "" : String(Number(v.taxa_comissao_manual) * 100),
    }));
    setACorrigir(null);
    setATaxa(null);
    setAberta(v.id);
  }

  return (
    <section className="mb-6">
      {/* ------------------------------------------------ os três degraus */}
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
              Tudo o que as vendas desta pessoa já geraram — comissões confirmadas e por
              confirmar.
            </p>

            <div className="mt-4 flex flex-wrap gap-2">
              <span className="inline-flex items-center gap-1.5 rounded-full border border-[#3A3220] bg-[#1F1A0B] px-2.5 py-1 text-[10px] text-[#D4A017]">
                {(resumo.taxa * 100).toFixed(1).replace(".", ",")} % neste ciclo
              </span>
              {resumo.ciclo_inicio && resumo.ciclo_fim && (
                <span
                  className="inline-flex items-center gap-1.5 rounded-full border border-[#2E2E2E] bg-[#141414] px-2.5 py-1 text-[10px] text-[#8A8A8A]"
                  title="O ciclo começa ao dia 8; a contagem e a percentagem renovam-se automaticamente"
                >
                  {new Date(resumo.ciclo_inicio).toLocaleDateString("pt-PT")} →{" "}
                  {new Date(resumo.ciclo_fim).toLocaleDateString("pt-PT")}
                </span>
              )}
              <span className="inline-flex items-center gap-1.5 rounded-full border border-[#3A3220] bg-[#1F1A0B] px-2.5 py-1 text-[10px] text-[#D4A017]">
                {resumo.vendas_ciclo} venda{resumo.vendas_ciclo === 1 ? "" : "s"} no ciclo
                {resumo.ciclo_inicio && ` · ${formatCurrency(resumo.valor_ciclo)}`}
              </span>
              <span className="inline-flex items-center gap-1.5 rounded-full border border-[#2E2E2E] bg-[#141414] px-2.5 py-1 text-[10px] text-[#8A8A8A]">
                {resumo.vendas_validas} venda{resumo.vendas_validas === 1 ? "" : "s"} válida
                {resumo.vendas_validas === 1 ? "" : "s"} no total
              </span>
              <span className="inline-flex items-center gap-1.5 rounded-full border border-[#2E2E2E] bg-[#141414] px-2.5 py-1 text-[10px] text-[#8A8A8A]">
                {resumo.vendas_pagas} já paga{resumo.vendas_pagas === 1 ? "" : "s"} pelo cliente
              </span>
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
            Confirmado e ainda na conta — depois de descontar o que já recebeu.
            <span className="text-[#6F6F6F]"> Não é o mesmo que disponível para levantar.</span>
          </p>
          {resumo.total_pago > 0 && (
            <p className="mt-3 text-[10px] uppercase tracking-wide text-[#525252]">
              {formatCurrency(resumo.total_pago)} já levantado
            </p>
          )}
        </div>
      </div>

      {/* ------------------------------------------------- os três de apoio */}
      <div className="mt-3 grid gap-3 sm:grid-cols-3">
        <Mini
          rotulo="Disponível para levantar"
          valor={formatCurrency(resumo.disponivel)}
          detalhe={
            resumo.reservado > 0
              ? `${formatCurrency(resumo.reservado)} reservado num pedido`
              : "pronto a levantar"
          }
          tom="ouro"
          icone={<ArrowDownToLine size={12} />}
        />

        {/* Este é o único cartão clicável: leva às vendas que o compõem. */}
        <button
          type="button"
          onClick={irParaPendentes}
          className="rounded-xl border border-[#4A3F1F] bg-[#1B1810] p-4 text-left transition hover:border-[#D4A017]/60"
          title="Ver as vendas que ainda não foram pagas"
        >
          <p className="flex items-center gap-1.5 text-[10px] uppercase tracking-wide text-[#8A7A3F]">
            <Clock3 size={12} />
            Comissões pendentes
          </p>
          <p className="mt-1.5 text-xl font-medium text-[#D4A017]">
            {formatCurrency(resumo.comissoes_pendentes)}
          </p>
          <p className="mt-1 text-[11px] leading-snug text-[#6F6231]">
            {porConfirmar > 0
              ? `${porConfirmar} venda${porConfirmar === 1 ? "" : "s"} à espera de pagamento · toque para confirmar`
              : "nada por confirmar"}
          </p>
        </button>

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

      {/* --------------------------------------------- elegibilidade e vendas */}
      <div ref={listaRef} className="mt-3 scroll-mt-24 rounded-2xl border border-[#262626] bg-[#1A1A1A]">
        <div className="flex flex-col gap-3 border-b border-[#232323] px-4 py-3 sm:flex-row sm:items-center sm:justify-between">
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
                ? ` · ${resumo.vendas_pendentes} ainda por pagar`
                : ""}
              {resumo.reservado > 0
                ? ` · ${formatCurrency(resumo.reservado)} reservado`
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

          <div className="flex flex-wrap items-center gap-3">
            <Link
              href={`/vendedor/vendas?seller=${sellerId}`}
              className="text-[11px] text-[#6F6F6F] transition hover:text-[#D4A017]"
            >
              histórico completo
            </Link>
            <div className="flex rounded-lg border border-[#262626] bg-[#141414] p-0.5">
              {(
                [
                  ["todas", "Todas", vendas.length],
                  ["por_validar", "Por validar", porValidar],
                  ["pendente", "Por pagar", porConfirmar],
                  ["pago", "Pagas", vendas.filter((v) => v.estado_venda === "pago").length],
                ] as const
              ).map(([chave, rotulo, n]) => (
                <button
                  key={chave}
                  type="button"
                  onClick={() => setFiltro(chave)}
                  className={`rounded-md px-3 py-1.5 text-[11px] transition ${
                    filtro === chave
                      ? "bg-[#D4A017] font-semibold text-[#111111]"
                      : "text-[#A3A3A3] hover:text-[#E5E5E5]"
                  }`}
                >
                  {rotulo} <span className="opacity-60">{n}</span>
                </button>
              ))}
            </div>
          </div>
        </div>

        <div className="px-4 py-3">
          {erro && (
            <p className="mb-3 rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-2 text-xs text-[#F87171]">
              {erro}
            </p>
          )}
          {aviso && (
            <p className="mb-3 rounded-lg border border-[#1F4D2E] bg-[#0F2A18] px-3 py-2 text-xs text-[#4ADE80]">
              {aviso}
            </p>
          )}
          {falhaLeitura && (
            <p className="mb-3 rounded-lg border border-[#4A3F1A] bg-[#2A2410] px-3 py-2 text-xs text-[#FFD76A]">
              {falhaLeitura}
            </p>
          )}

          {linhas.length === 0 ? (
            <p className="py-4 text-center text-sm text-[#525252]">
              {filtro === "por_validar"
                ? "Não há vendas por validar."
                : filtro === "pendente"
                  ? "Não há vendas por pagar."
                  : filtro === "pago"
                    ? "Ainda não há vendas pagas."
                    : "Sem vendas registadas."}
            </p>
          ) : (
            <ul className="space-y-2">
              {linhas.map((v) => {
                const cancelada = v.status === "cancelled";
                const estado: EstadoVenda = estadoVendaDe(v.estado_venda);
                const abertaAgora = aberta === v.id;
                const selo = COR_ESTADO_VENDA[estado];
                const rotulo = ROTULO_ESTADO_VENDA[estado];

                return (
                  <li
                    key={v.id}
                    className={`overflow-hidden rounded-lg border ${
                      cancelada
                        ? "border-[#232323] bg-[#131313]"
                        : abertaAgora
                          ? "border-[#D4A017]/45 bg-[#141414]"
                          : "border-[#2A2A2A] bg-[#141414]"
                    }`}
                  >
                    <div className="flex flex-wrap items-center gap-2 px-3 py-2">
                      <button
                        type="button"
                        onClick={() => abrir(v)}
                        className="flex min-w-0 flex-1 items-center gap-2 text-left"
                      >
                        <span className="font-mono text-[11px] tracking-wide text-[#D4A017]">
                          {v.reference}
                        </span>
                        <span className="text-[10px] text-[#6F6F6F]">
                          {new Date(v.created_at).toLocaleDateString("pt-PT")}
                        </span>
                        {cancelada ? (
                          <span className="rounded bg-[#2A1010] px-1.5 py-0.5 text-[9px] text-[#F87171]">
                            anulada
                          </span>
                        ) : (
                          <span className={`rounded-full border px-2 py-0.5 text-[9px] ${selo}`}>
                            {rotulo}
                          </span>
                        )}
                        <span className="ml-auto shrink-0 text-xs tabular-nums text-[#E5E5E5]">
                          {formatCurrency(Number(v.total_amount))}
                        </span>
                        {abertaAgora ? (
                          <ChevronUp className="h-3.5 w-3.5 shrink-0 text-[#6F6F6F]" />
                        ) : (
                          <ChevronDown className="h-3.5 w-3.5 shrink-0 text-[#6F6F6F]" />
                        )}
                      </button>

                      {!cancelada && estado === "pendente_validacao" && (
                        <button
                          type="button"
                          onClick={() => validar(v, "validada", null)}
                          disabled={ocupada === v.id}
                          className="flex shrink-0 items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[10px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                        >
                          {ocupada === v.id ? (
                            <Loader2 className="h-3 w-3 animate-spin" />
                          ) : (
                            <BadgeCheck className="h-3 w-3" />
                          )}
                          {ocupada === v.id ? "A validar…" : "Validar"}
                        </button>
                      )}

                      {!cancelada &&
                        (estado === "validada" || estado === "pendente_pagamento") && (
                          <button
                            type="button"
                            onClick={() => confirmar(v)}
                            disabled={ocupada === v.id}
                            className="flex shrink-0 items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[10px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                          >
                            {ocupada === v.id ? (
                              <Loader2 className="h-3 w-3 animate-spin" />
                            ) : (
                              <BadgeCheck className="h-3 w-3" />
                            )}
                            {ocupada === v.id ? "A confirmar…" : "Marcar como pago"}
                          </button>
                        )}
                    </div>

                    {abertaAgora && (
                      <div className="border-t border-[#232323] px-3 py-3">
                        {v.linhas.length === 0 ? (
                          <p className="text-[11px] text-[#6F6F6F]">
                            Esta venda não tem linhas de detalhe — só o valor total, que não se
                            corrige por aqui.
                          </p>
                        ) : aCorrigir === v.id ? (
                          <div className="space-y-2">
                            {v.linhas.map((l) => {
                              const estado = edicoes[l.id] ?? {
                                qtd: String(l.quantity),
                                preco: String(Number(l.unit_price)),
                              };
                              const total =
                                (Math.trunc(Number(estado.qtd) || 0) || 0) *
                                (Number(String(estado.preco).replace(",", ".")) || 0);
                              return (
                                <div
                                  key={l.id}
                                  className="grid grid-cols-12 items-center gap-2 text-xs"
                                >
                                  <span className="col-span-12 truncate text-[#D4D4D4] sm:col-span-4">
                                    {l.produto ?? "Produto"}
                                  </span>
                                  <input
                                    type="number"
                                    min={1}
                                    step={1}
                                    value={estado.qtd}
                                    onChange={(e) =>
                                      setEdicoes({
                                        ...edicoes,
                                        [l.id]: { ...estado, qtd: e.target.value },
                                      })
                                    }
                                    className="col-span-3 rounded border border-[#333] bg-[#111111] px-2 py-1 text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none sm:col-span-2"
                                    aria-label="Quantidade"
                                  />
                                  <input
                                    type="number"
                                    min={0}
                                    step="0.01"
                                    value={estado.preco}
                                    onChange={(e) =>
                                      setEdicoes({
                                        ...edicoes,
                                        [l.id]: { ...estado, preco: e.target.value },
                                      })
                                    }
                                    className="col-span-5 rounded border border-[#333] bg-[#111111] px-2 py-1 text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none sm:col-span-3"
                                    aria-label="Preço unitário"
                                  />
                                  <span className="col-span-4 text-right text-[#D4A017] sm:col-span-3">
                                    {formatCurrency(total)}
                                  </span>
                                </div>
                              );
                            })}

                            <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
                              <span className="text-[10px] text-[#6F6F6F]">
                                Quantidade · preço unitário · total da linha
                              </span>
                              <div className="flex items-center gap-2">
                                <button
                                  type="button"
                                  onClick={() => setACorrigir(null)}
                                  className="rounded-lg px-2 py-1.5 text-[11px] text-[#6F6F6F] hover:text-[#A3A3A3]"
                                >
                                  cancelar
                                </button>
                                <button
                                  type="button"
                                  onClick={() => guardarCorrecao(v)}
                                  disabled={ocupada === v.id}
                                  className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[11px] font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                                >
                                  {ocupada === v.id && <Loader2 className="h-3 w-3 animate-spin" />}
                                  Guardar correcção
                                </button>
                              </div>
                            </div>
                          </div>
                        ) : (
                          <>
                            <ul className="space-y-1.5">
                              {v.linhas.map((l) => (
                                <li
                                  key={l.id}
                                  className="flex items-baseline justify-between gap-3 text-xs"
                                >
                                  <span className="min-w-0 truncate text-[#D4D4D4]">
                                    {l.quantity}× {l.produto ?? "Produto"}
                                  </span>
                                  <span className="shrink-0 tabular-nums text-[#A3A3A3]">
                                    {formatCurrency(Number(l.total_price))}
                                  </span>
                                </li>
                              ))}
                            </ul>

                            <div className="mt-3 flex flex-wrap items-center gap-2 border-t border-[#232323] pt-3">
                              {!cancelada && estado === "pendente_validacao" && (
                                <>
                                  <button
                                    type="button"
                                    onClick={() => validar(v, "validada", null)}
                                    disabled={ocupada === v.id}
                                    className="flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[11px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                                  >
                                    {ocupada === v.id ? (
                                      <Loader2 className="h-3 w-3 animate-spin" />
                                    ) : (
                                      <BadgeCheck className="h-3 w-3" />
                                    )}
                                    Validar
                                  </button>
                                  <button
                                    type="button"
                                    onClick={() =>
                                      setARejeitar(aRejeitar === v.id ? null : v.id)
                                    }
                                    className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#F87171]/60 hover:text-[#F87171]"
                                  >
                                    <Ban className="h-3 w-3" /> Rejeitar
                                  </button>
                                </>
                              )}

                              {!cancelada &&
                                (estado === "validada" || estado === "pendente_pagamento") && (
                                  <button
                                    type="button"
                                    onClick={() => confirmar(v)}
                                    disabled={ocupada === v.id}
                                    className="flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[11px] font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                                  >
                                    {ocupada === v.id ? (
                                      <Loader2 className="h-3 w-3 animate-spin" />
                                    ) : (
                                      <BadgeCheck className="h-3 w-3" />
                                    )}
                                    Marcar como pago
                                  </button>
                                )}

                              {!cancelada && estado === "pago" && (
                                <button
                                  type="button"
                                  onClick={() => reabrir(v)}
                                  disabled={ocupada === v.id}
                                  className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#F87171]/60 hover:text-[#F87171] disabled:opacity-40"
                                >
                                  <RotateCcw className="h-3 w-3" /> Reabrir pagamento
                                </button>
                              )}

                              {!cancelada && (
                                <button
                                  type="button"
                                  onClick={() => setACorrigir(v.id)}
                                  className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#D4A017]/60 hover:text-[#D4A017]"
                                >
                                  <Pencil className="h-3 w-3" /> Corrigir valores
                                </button>
                              )}

                              {!cancelada && (
                                <button
                                  type="button"
                                  onClick={() => setATaxa(aTaxa === v.id ? null : v.id)}
                                  title="Alterar a percentagem paga nesta venda, sem mexer na dos outros nem no catálogo"
                                  className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#D4A017]/60 hover:text-[#D4A017]"
                                >
                                  <Percent className="h-3 w-3" /> Percentagem
                                  {v.taxa_comissao_manual !== null && (
                                    <span className="rounded bg-[#3A3220] px-1.5 py-0.5 text-[9px] text-[#FFD76A]">
                                      {(Number(v.taxa_comissao_manual) * 100).toFixed(0)} %
                                    </span>
                                  )}
                                </button>
                              )}

                              {!cancelada && estado !== "pendente_validacao" && (
                                <button
                                  type="button"
                                  onClick={() => anular(v)}
                                  disabled={ocupada === v.id}
                                  className="flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-1.5 text-[11px] text-[#A3A3A3] transition hover:border-[#DC2626]/60 hover:text-[#DC2626] disabled:opacity-40"
                                >
                                  <Ban className="h-3 w-3" /> Anular
                                </button>
                              )}
                            </div>

                            {!cancelada && aTaxa === v.id && (
                              <div className="mt-2 rounded-lg border border-[#3A3220] bg-[#1B1810] p-3">
                                <p className="text-[11px] leading-relaxed text-[#B9A15A]">
                                  Percentagem a pagar <strong>só nesta venda</strong>
                                  {v.taxa !== null && v.taxa_comissao_manual === null
                                    ? ` — a taxa do ciclo é ${(Number(v.taxa) * 100).toFixed(1).replace(".", ",")} %.`
                                    : "."}
                                </p>
                                <div className="mt-2 flex flex-wrap items-center gap-2">
                                  <div className="flex items-center gap-1.5">
                                    <input
                                      type="number"
                                      min={0}
                                      max={100}
                                      step="0.1"
                                      value={taxaEdicoes[v.id] ?? ""}
                                      onChange={(e) =>
                                        setTaxaEdicoes({
                                          ...taxaEdicoes,
                                          [v.id]: e.target.value,
                                        })
                                      }
                                      placeholder="automática"
                                      className="w-28 rounded-lg border border-[#3A3220] bg-[#111111] px-2 py-1.5 text-xs text-[#FFD76A] placeholder:text-[#6F6231] focus:border-[#D4A017] focus:outline-none"
                                      aria-label="Percentagem a pagar nesta venda"
                                    />
                                    <span className="text-xs text-[#8A7A3F]">%</span>
                                  </div>
                                  <span className="text-[10px] text-[#6F6231]">
                                    {formatCurrency(Number(v.total_amount))} × percentagem = comissão
                                  </span>
                                  <div className="ml-auto flex items-center gap-2">
                                    <button
                                      type="button"
                                      onClick={() => setATaxa(null)}
                                      className="rounded-lg px-2 py-1.5 text-[11px] text-[#6F6F6F] hover:text-[#A3A3A3]"
                                    >
                                      cancelar
                                    </button>
                                    <button
                                      type="button"
                                      onClick={() => void guardarTaxa(v)}
                                      disabled={ocupada === v.id}
                                      className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-[11px] font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
                                    >
                                      {ocupada === v.id && <Loader2 className="h-3 w-3 animate-spin" />}
                                      Atualizar
                                    </button>
                                  </div>
                                </div>
                                <p className="mt-2 text-[10px] leading-relaxed text-[#6F6231]">
                                  Deixe vazio para voltar à percentagem do ciclo. Não altera a taxa
                                  do colaborador nem o preço do catálogo. A alteração fica no
                                  histórico com o seu nome e a data.
                                </p>
                              </div>
                            )}

                            {!cancelada && aRejeitar === v.id && (
                              <div className="mt-2 flex flex-wrap items-center gap-2">
                                <input
                                  value={motivoRejeicao}
                                  onChange={(e) => setMotivoRejeicao(e.target.value)}
                                  placeholder="Motivo da rejeição (obrigatório, fica no histórico)"
                                  className="min-w-0 flex-1 rounded-lg border border-[#262626] bg-[#111111] px-3 py-1.5 text-[11px] text-[#E5E5E5] placeholder:text-[#525252] focus:border-[#F87171]/60 focus:outline-none"
                                />
                                <button
                                  type="button"
                                  onClick={() => {
                                    if (!motivoRejeicao.trim()) {
                                      setErro("Escreva o motivo da rejeição.");
                                      return;
                                    }
                                    void validar(v, "rejeitada", motivoRejeicao.trim());
                                  }}
                                  disabled={ocupada === v.id}
                                  className="rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-1.5 text-[11px] text-[#F87171] transition hover:bg-[#3A1616] disabled:opacity-50"
                                >
                                  Confirmar rejeição
                                </button>
                              </div>
                            )}
                          </>
                        )}
                      </div>
                    )}
                  </li>
                );
              })}
            </ul>
          )}

          <p className="mt-3 text-[10px] leading-relaxed text-[#4A4A4A]">
            Uma venda registada fica pendente de validação e não conta para nada. Validar aceita o
            registo; confirmar o pagamento declara que os valores entraram — só aí a comissão fica
            disponível. Rejeitar devolve o stock ao inventário.
          </p>
        </div>
      </div>
    </section>
  );
}

/* ---------------------------------------------------------------- pedaços */

function normalizarVendas(bruto: unknown): VendaColaborador[] {
  const linhas = Array.isArray(bruto) ? (bruto as Record<string, unknown>[]) : [];
  return linhas.map((v) => {
    const itens = Array.isArray(v.sale_items) ? (v.sale_items as Record<string, unknown>[]) : [];
    return {
      id: String(v.id),
      reference: String(v.reference ?? ""),
      total_amount: Number(v.total_amount) || 0,
      status: String(v.status ?? "completed"),
      payment_status: String(v.payment_status ?? "pending"),
      estado_venda: String(v.estado_venda ?? "pendente_validacao"),
      created_at: String(v.created_at ?? ""),
      payment_method: (v.payment_method as string | null) ?? null,
      taxa_comissao_manual:
        v.taxa_comissao_manual === null || v.taxa_comissao_manual === undefined
          ? null
          : Number(v.taxa_comissao_manual),
      taxa: v.taxa === null || v.taxa === undefined ? null : Number(v.taxa),
      comissao: v.comissao === null || v.comissao === undefined ? null : Number(v.comissao),
      comissao_status: (v.comissao_status as string | null) ?? null,
      linhas: itens.map((l) => {
        const snap = (l.product_snapshot ?? {}) as Record<string, unknown>;
        return {
          id: String(l.id),
          quantity: Number(l.quantity) || 0,
          unit_price: Number(l.unit_price) || 0,
          total_price: Number(l.total_price) || 0,
          produto: typeof snap.name === "string" ? snap.name : null,
        };
      }),
    };
  });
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
  tom: "ouro" | "neutro";
  icone: React.ReactNode;
}) {
  const estilos =
    tom === "ouro"
      ? {
          caixa: "border-[#D4A017]/40 bg-[#1F1A0B]",
          rotulo: "text-[#B9A15A]",
          valor: "text-[#FFD76A]",
          detalhe: "text-[#8A7A3F]",
        }
      : {
          caixa: "border-[#262626] bg-[#1A1A1A]",
          rotulo: "text-[#6F6F6F]",
          valor: "text-[#E5E5E5]",
          detalhe: "text-[#525252]",
        };

  return (
    <div className={`rounded-xl border p-4 ${estilos.caixa}`}>
      <p className={`flex items-center gap-1.5 text-[10px] uppercase tracking-wide ${estilos.rotulo}`}>
        {icone}
        {rotulo}
      </p>
      <p className={`mt-1.5 text-xl font-medium ${estilos.valor}`}>{valor}</p>
      <p className={`mt-1 text-[11px] leading-snug ${estilos.detalhe}`}>{detalhe}</p>
    </div>
  );
}
