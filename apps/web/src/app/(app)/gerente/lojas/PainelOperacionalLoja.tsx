"use client";

import { useCallback, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { ArrowDownCircle, ArrowUpCircle, Check, Loader2, Wallet } from "lucide-react";
import {
  decidirValidacaoLoja,
  fecharCaixaLoja,
  lojaDetalhe,
  registarMovimentoCaixa,
  type EstadoValidacaoLoja,
  type LojaDetalhe,
} from "@/lib/api";
import { formatCurrency } from "@/lib/utils";

const ENTRADA =
  "w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none disabled:opacity-60";
const ROTULO = "mb-1 block text-[10px] uppercase tracking-wider text-[#8A8A8A]";

const ESTADOS: { valor: EstadoValidacaoLoja; rotulo: string; classe: string }[] = [
  { valor: "pendente", rotulo: "Pendente", classe: "bg-[#2A2416] text-[#D4A017]" },
  { valor: "em_analise", rotulo: "Em análise", classe: "bg-[#1E2433] text-[#93C5FD]" },
  { valor: "validada", rotulo: "Validada", classe: "bg-[#0F2A18] text-[#4ADE80]" },
  { valor: "rejeitada", rotulo: "Rejeitada", classe: "bg-[#2A1515] text-[#F87171]" },
  { valor: "suspensa", rotulo: "Suspensa", classe: "bg-[#2A1515] text-[#FCA5A5]" },
];

function etiquetaEstado(estado: string) {
  return ESTADOS.find((e) => e.valor === estado) ?? ESTADOS[0];
}

const TIPO_MOVIMENTO: Record<string, string> = {
  in: "Entrada de stock",
  out: "Saída",
  adjustment: "Ajuste",
  return: "Devolução",
  correction: "Correcção",
  reservation: "Reserva",
  release: "Libertação",
};

function num(v: unknown): number {
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

function dataHora(iso: string | null | undefined): string {
  if (!iso) return "—";
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? "—" : d.toLocaleString("pt-PT");
}

/**
 * Painel operacional da loja (0056): validação institucional, stock com
 * movimentos, caixa com abertura/entradas/saídas/fecho e saldo com histórico.
 * Tudo lido de `loja_detalhe()` — nada é calculado no browser.
 */
export default function PainelOperacionalLoja({
  lojaId,
  estadoInicial,
  motivoInicial,
  onFeito,
  onErro,
}: {
  lojaId: string;
  estadoInicial: string;
  motivoInicial: string | null;
  onFeito: (msg: string) => void;
  onErro: (msg: string) => void;
}) {
  const router = useRouter();
  const [detalhe, setDetalhe] = useState<LojaDetalhe | null>(null);
  const [carregando, setCarregando] = useState(true);
  const [aba, setAba] = useState<"stock" | "caixa" | "saldo">("stock");
  const [ocupado, setOcupado] = useState(false);
  const [estado, setEstado] = useState(estadoInicial);
  const [motivo, setMotivo] = useState(motivoInicial ?? "");
  const [movTipo, setMovTipo] = useState<"abertura" | "entrada" | "saida">("entrada");
  const [movValor, setMovValor] = useState("");
  const [movDesc, setMovDesc] = useState("");
  const [contado, setContado] = useState("");
  const [notaFecho, setNotaFecho] = useState("");

  const carregar = useCallback(async () => {
    try {
      const d = await lojaDetalhe(lojaId);
      setDetalhe(d);
      setEstado(d.loja.estado_validacao);
      setMotivo(d.loja.motivo_rejeicao ?? "");
    } catch (e) {
      onErro(e instanceof Error ? e.message : "Não foi possível carregar o detalhe da loja.");
    } finally {
      setCarregando(false);
    }
  }, [lojaId, onErro]);

  useEffect(() => {
    void Promise.resolve().then(carregar);
  }, [carregar]);

  async function mudarEstado(novo: EstadoValidacaoLoja) {
    let textoMotivo: string | null = null;
    if (novo === "rejeitada" || novo === "suspensa") {
      textoMotivo = window.prompt(
        novo === "suspensa"
          ? "Motivo da suspensão (a loja deixa de aceitar levantamentos):"
          : "Motivo da rejeição:",
        motivo || ""
      );
      if (!textoMotivo || !textoMotivo.trim()) {
        onErro("Indique o motivo para rejeitar ou suspender a loja.");
        return;
      }
    }
    setOcupado(true);
    onErro("");
    try {
      await decidirValidacaoLoja(lojaId, novo, textoMotivo);
      onFeito(`Estado de validação actualizado para «${etiquetaEstado(novo).rotulo}».`);
      await carregar();
      router.refresh();
    } catch (e) {
      onErro(e instanceof Error ? e.message : "Não foi possível alterar o estado de validação.");
    } finally {
      setOcupado(false);
    }
  }

  async function registarMovimento() {
    const valor = Number(movValor.replace(",", "."));
    if (!Number.isFinite(valor) || valor <= 0) {
      onErro("Indique um valor maior que zero.");
      return;
    }
    setOcupado(true);
    onErro("");
    try {
      await registarMovimentoCaixa(lojaId, movTipo, valor, movDesc || undefined);
      setMovValor("");
      setMovDesc("");
      onFeito("Movimento de caixa registado.");
      await carregar();
    } catch (e) {
      onErro(e instanceof Error ? e.message : "Não foi possível registar o movimento.");
    } finally {
      setOcupado(false);
    }
  }

  async function fecharCaixa() {
    const valor = Number(contado.replace(",", "."));
    if (!Number.isFinite(valor) || valor < 0) {
      onErro("Indique o valor contado em caixa (zero ou superior).");
      return;
    }
    setOcupado(true);
    onErro("");
    try {
      await fecharCaixaLoja(lojaId, valor, notaFecho || undefined);
      setContado("");
      setNotaFecho("");
      onFeito("Caixa fechado e conferido.");
      await carregar();
    } catch (e) {
      onErro(e instanceof Error ? e.message : "Não foi possível fechar o caixa.");
    } finally {
      setOcupado(false);
    }
  }

  if (carregando) {
    return (
      <p className="mb-6 flex items-center gap-2 text-xs text-[#8A8A8A]">
        <Loader2 className="h-3.5 w-3.5 animate-spin" /> A carregar stock, caixa e saldo…
      </p>
    );
  }
  if (!detalhe) return null;

  const badge = etiquetaEstado(estado);
  const { stock, movimentos, caixa, saldo, historico } = detalhe;
  const stockNacional = detalhe.stock_nacional ?? [];

  return (
    <div className="mb-6 space-y-4 rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
      {/* Validação institucional */}
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-[#262626] pb-4">
        <div>
          <p className="text-[11px] uppercase tracking-wider text-[#8A8A8A]">
            Estado de validação
          </p>
          <div className="mt-1 flex flex-wrap items-center gap-2">
            <span className={`rounded-full px-2.5 py-0.5 text-[10px] font-semibold ${badge.classe}`}>
              {badge.rotulo}
            </span>
            {estado === "validada" && detalhe.loja.validada_em && (
              <span className="text-[11px] text-[#6F6F6F]">
                validada em {dataHora(detalhe.loja.validada_em)}
              </span>
            )}
            {detalhe.loja.motivo_rejeicao && (
              <span className="text-[11px] text-[#F87171]">{detalhe.loja.motivo_rejeicao}</span>
            )}
          </div>
          <p className="mt-1 text-[10.5px] text-[#6F6F6F]">
            Só lojas validadas e activas aparecem nas opções de levantamento dos clientes.
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          {(
            [
              ["em_analise", "Em análise"],
              ["validada", "Validar"],
              ["rejeitada", "Rejeitar"],
              ["suspensa", "Suspender"],
            ] as const
          ).map(([valor, rotulo]) => (
            <button
              key={valor}
              type="button"
              disabled={ocupado || estado === valor}
              onClick={() => void mudarEstado(valor)}
              className={`rounded-lg border px-3 py-1.5 text-[11px] transition disabled:opacity-40 ${
                valor === "validada"
                  ? "border-[#2A4A34] text-[#5FBF8F] hover:bg-[#0F1F15]"
                  : valor === "suspensa" || valor === "rejeitada"
                    ? "border-[#4A2020] text-[#F87171] hover:bg-red-950/30"
                    : "border-[#3A3A3A] text-[#C9C9C9] hover:border-[#D4A017] hover:text-[#D4A017]"
              }`}
            >
              {rotulo}
            </button>
          ))}
        </div>
      </div>

      {/* Abas */}
      <div className="flex flex-wrap gap-2">
        {(
          [
            ["stock", `Stock (${stock.length})`],
            ["caixa", "Caixa"],
            ["saldo", "Saldo"],
          ] as const
        ).map(([valor, rotulo]) => (
          <button
            key={valor}
            type="button"
            onClick={() => setAba(valor)}
            className={`rounded-full px-3 py-1.5 text-[11px] ${
              aba === valor
                ? "bg-[#D4A017] font-semibold text-[#111111]"
                : "border border-[#333] text-[#A3A3A3] hover:text-[#F5F5F5]"
            }`}
          >
            {rotulo}
          </button>
        ))}
      </div>

      {aba === "stock" && (
        <div className="space-y-4">
          <div className="overflow-x-auto rounded-lg border border-[#262626]">
            <table className="w-full text-xs">
              <thead className="bg-[#141414] text-left text-[10px] uppercase tracking-wider text-[#5A5A5A]">
                <tr>
                  <th className="px-3 py-2 font-normal">Produto</th>
                  <th className="px-3 py-2 text-right font-normal">Quantidade</th>
                  <th className="px-3 py-2 text-right font-normal">Reservado</th>
                  <th className="px-3 py-2 text-right font-normal">Disponível</th>
                </tr>
              </thead>
              <tbody>
                {stock.map((s) => (
                  <tr key={s.product_id} className="border-t border-[#1F1F1F]">
                    <td className="px-3 py-2 text-[#F5F5F5]">
                      {s.nome}
                      {s.sku && <span className="ml-1 font-mono text-[10px] text-[#525252]">{s.sku}</span>}
                    </td>
                    <td className="px-3 py-2 text-right text-[#E5E5E5]">{s.quantity}</td>
                    <td className="px-3 py-2 text-right text-[#A3A3A3]">{s.reserved_quantity}</td>
                    <td
                      className={`px-3 py-2 text-right font-medium ${
                        s.disponivel > 0 ? "text-[#4ADE80]" : "text-[#F87171]"
                      }`}
                    >
                      {s.disponivel}
                    </td>
                  </tr>
                ))}
                {stock.length === 0 && (
                  <tr>
                    <td colSpan={4} className="px-3 py-6 text-center text-[#8A8A8A]">
                      Sem stock registado nesta loja.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>

          <div>
            <p className="mb-2 text-[11px] uppercase tracking-wider text-[#6F6F6F]">
              Stock nacional disponível (partilhado por todas as lojas validadas)
            </p>
            <div className="overflow-x-auto rounded-lg border border-[#262626]">
              <table className="w-full text-xs">
                <thead className="bg-[#141414] text-left text-[10px] uppercase tracking-wider text-[#5A5A5A]">
                  <tr>
                    <th className="px-3 py-2 font-normal">Produto</th>
                    <th className="px-3 py-2 text-right font-normal">Total</th>
                    <th className="px-3 py-2 text-right font-normal">Reservado</th>
                    <th className="px-3 py-2 text-right font-normal">Disponível</th>
                    <th className="px-3 py-2 font-normal">Onde está</th>
                  </tr>
                </thead>
                <tbody>
                  {stockNacional.map((s) => (
                    <tr key={s.product_id} className="border-t border-[#1F1F1F]">
                      <td className="px-3 py-2 text-[#F5F5F5]">{s.nome}</td>
                      <td className="px-3 py-2 text-right text-[#E5E5E5]">{s.quantity}</td>
                      <td className="px-3 py-2 text-right text-[#A3A3A3]">{s.reserved_quantity}</td>
                      <td
                        className={`px-3 py-2 text-right font-medium ${
                          s.disponivel > 0 ? "text-[#4ADE80]" : "text-[#F87171]"
                        }`}
                      >
                        {s.disponivel}
                      </td>
                      <td className="px-3 py-2 text-[#8A8A8A]">
                        {(s.por_loja ?? [])
                          .filter((l) => l.quantity > 0)
                          .map((l) => `${l.codigo ?? l.nome ?? "—"} (${l.quantity})`)
                          .join(" · ") || "—"}
                      </td>
                    </tr>
                  ))}
                  {stockNacional.length === 0 && (
                    <tr>
                      <td colSpan={5} className="px-3 py-6 text-center text-[#8A8A8A]">
                        Sem stock nacional registado.
                      </td>
                    </tr>
                  )}
                </tbody>
              </table>
            </div>
            <p className="mt-1.5 text-[10.5px] text-[#6F6F6F]">
              A loja reserva primeiro no seu próprio stock; se não chegar, reserva nas restantes
              lojas com saldo. A baixa é feita na loja que detinha o stock.
            </p>
          </div>

          <div>
            <p className="mb-2 text-[11px] uppercase tracking-wider text-[#6F6F6F]">
              Movimentos de stock (últimos 100)
            </p>
            <div className="max-h-64 space-y-1.5 overflow-y-auto">
              {movimentos.map((m) => (
                <div
                  key={m.id}
                  className="flex flex-wrap items-center gap-2 rounded-lg bg-[#0F0F0F] px-3 py-2 text-[11px]"
                >
                  <span className="rounded bg-[#1F1F1F] px-1.5 py-0.5 text-[10px] text-[#D4A017]">
                    {TIPO_MOVIMENTO[m.tipo] ?? m.tipo}
                  </span>
                  <span className="min-w-0 flex-1 truncate text-[#E5E5E5]">
                    {m.produto ?? "Produto"} · {m.quantity} un.
                    {m.notes ? ` · ${m.notes}` : ""}
                  </span>
                  <span className="text-[#525252]">{dataHora(m.created_at)}</span>
                </div>
              ))}
              {movimentos.length === 0 && (
                <p className="text-[11px] text-[#8A8A8A]">Ainda não há movimentos de stock.</p>
              )}
            </div>
          </div>
        </div>
      )}

      {aba === "caixa" && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-5">
            <Resumo rotulo="Saldo inicial" valor={num(caixa.saldo_inicial)} />
            <Resumo rotulo="Entradas" valor={num(caixa.entradas)} />
            <Resumo rotulo="Saídas" valor={num(caixa.saidas)} />
            <Resumo rotulo="Vendas" valor={num(caixa.vendas)} />
            <Resumo rotulo="Saldo esperado" valor={num(caixa.saldo_esperado)} destaque />
          </div>

          <div className="grid gap-4 lg:grid-cols-2">
            <div className="rounded-lg border border-[#262626] bg-[#141414] p-3">
              <p className="mb-2 flex items-center gap-1.5 text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                <Wallet className="h-3.5 w-3.5 text-[#D4A017]" /> Registar movimento de caixa
              </p>
              <div className="grid gap-2 sm:grid-cols-2">
                <div>
                  <label className={ROTULO} htmlFor="caixa-tipo">
                    Tipo
                  </label>
                  <select
                    id="caixa-tipo"
                    value={movTipo}
                    onChange={(e) =>
                      setMovTipo(e.target.value as "abertura" | "entrada" | "saida")
                    }
                    className={ENTRADA}
                  >
                    <option value="abertura">Abertura (fundo inicial)</option>
                    <option value="entrada">Entrada</option>
                    <option value="saida">Saída</option>
                  </select>
                </div>
                <div>
                  <label className={ROTULO} htmlFor="caixa-valor">
                    Valor (Kz)
                  </label>
                  <input
                    id="caixa-valor"
                    value={movValor}
                    onChange={(e) => setMovValor(e.target.value)}
                    inputMode="decimal"
                    placeholder="0"
                    className={ENTRADA}
                  />
                </div>
                <div className="sm:col-span-2">
                  <label className={ROTULO} htmlFor="caixa-desc">
                    Descrição
                  </label>
                  <input
                    id="caixa-desc"
                    value={movDesc}
                    onChange={(e) => setMovDesc(e.target.value)}
                    placeholder="Ex.: fundo de caixa, venda a dinheiro, compra de material"
                    className={ENTRADA}
                  />
                </div>
              </div>
              <button
                type="button"
                onClick={() => void registarMovimento()}
                disabled={ocupado || !movValor}
                className="mt-3 inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-2 text-[11px] font-semibold text-[#111111] disabled:opacity-40"
              >
                {ocupado ? (
                  <Loader2 className="h-3.5 w-3.5 animate-spin" />
                ) : movTipo === "saida" ? (
                  <ArrowDownCircle className="h-3.5 w-3.5" />
                ) : (
                  <ArrowUpCircle className="h-3.5 w-3.5" />
                )}
                Registar movimento
              </button>
            </div>

            <div className="rounded-lg border border-[#262626] bg-[#141414] p-3">
              <p className="mb-2 flex items-center gap-1.5 text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                <Check className="h-3.5 w-3.5 text-[#D4A017]" /> Fecho de caixa
              </p>
              <div className="grid gap-2 sm:grid-cols-2">
                <div>
                  <label className={ROTULO} htmlFor="caixa-contado">
                    Valor contado (Kz)
                  </label>
                  <input
                    id="caixa-contado"
                    value={contado}
                    onChange={(e) => setContado(e.target.value)}
                    inputMode="decimal"
                    placeholder={String(num(caixa.saldo_esperado))}
                    className={ENTRADA}
                  />
                </div>
                <div>
                  <label className={ROTULO} htmlFor="caixa-nota">
                    Nota
                  </label>
                  <input
                    id="caixa-nota"
                    value={notaFecho}
                    onChange={(e) => setNotaFecho(e.target.value)}
                    placeholder="Opcional"
                    className={ENTRADA}
                  />
                </div>
              </div>
              <button
                type="button"
                onClick={() => void fecharCaixa()}
                disabled={ocupado || contado === ""}
                className="mt-3 inline-flex items-center gap-1.5 rounded-lg border border-[#D4A017]/50 px-3 py-2 text-[11px] font-semibold text-[#D4A017] disabled:opacity-40"
              >
                Fechar caixa
              </button>
            </div>
          </div>

          <div className="grid gap-4 lg:grid-cols-2">
            <div>
              <p className="mb-2 text-[11px] uppercase tracking-wider text-[#6F6F6F]">
                Movimentos de caixa
              </p>
              <div className="max-h-56 space-y-1.5 overflow-y-auto">
                {(caixa.movimentos ?? []).map((m) => (
                  <div
                    key={m.id}
                    className="flex flex-wrap items-center gap-2 rounded-lg bg-[#0F0F0F] px-3 py-2 text-[11px]"
                  >
                    <span className="rounded bg-[#1F1F1F] px-1.5 py-0.5 text-[10px] uppercase text-[#D4A017]">
                      {m.tipo}
                    </span>
                    <span className="min-w-0 flex-1 truncate text-[#E5E5E5]">
                      {formatCurrency(num(m.valor))}
                      {m.descricao ? ` · ${m.descricao}` : ""}
                    </span>
                    <span className="text-[#525252]">{dataHora(m.created_at)}</span>
                  </div>
                ))}
                {(caixa.movimentos ?? []).length === 0 && (
                  <p className="text-[11px] text-[#8A8A8A]">Sem movimentos de caixa.</p>
                )}
              </div>
            </div>
            <div>
              <p className="mb-2 text-[11px] uppercase tracking-wider text-[#6F6F6F]">
                Fechos anteriores
              </p>
              <div className="max-h-56 space-y-1.5 overflow-y-auto">
                {(caixa.fechos ?? []).map((f) => (
                  <div key={f.id} className="rounded-lg bg-[#0F0F0F] px-3 py-2 text-[11px]">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <span className="text-[#E5E5E5]">{dataHora(f.fechado_em)}</span>
                      <span
                        className={
                          num(f.diferenca) === 0 ? "text-[#4ADE80]" : "text-[#F87171]"
                        }
                      >
                        Diferença: {formatCurrency(num(f.diferenca))}
                      </span>
                    </div>
                    <p className="mt-1 text-[10.5px] text-[#8A8A8A]">
                      Esperado {formatCurrency(num(f.saldo_esperado))} · Contado{" "}
                      {formatCurrency(num(f.saldo_contado))}
                      {f.nota ? ` · ${f.nota}` : ""}
                    </p>
                  </div>
                ))}
                {(caixa.fechos ?? []).length === 0 && (
                  <p className="text-[11px] text-[#8A8A8A]">Ainda não há fechos registados.</p>
                )}
              </div>
            </div>
          </div>
        </div>
      )}

      {aba === "saldo" && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-3 lg:grid-cols-6">
            <Resumo rotulo="Receitas" valor={num(saldo.receitas)} />
            <Resumo rotulo="Despesas" valor={num(saldo.despesas)} />
            <Resumo rotulo="Investimento" valor={num(saldo.investimento)} />
            <Resumo rotulo="Pendentes" valor={num(saldo.pendentes)} />
            <Resumo rotulo="Por pagar" valor={num(saldo.por_pagar)} />
            <Resumo rotulo="Saldo actual" valor={num(saldo.saldo)} destaque />
          </div>
          <div>
            <p className="mb-2 text-[11px] uppercase tracking-wider text-[#6F6F6F]">
              Histórico de indicadores
            </p>
            <div className="max-h-56 space-y-1.5 overflow-y-auto">
              {historico.map((h) => (
                <div key={h.id} className="rounded-lg bg-[#0F0F0F] px-3 py-2 text-[11px]">
                  <span className="text-[#E5E5E5]">{h.campo}</span>
                  <span className="text-[#8A8A8A]">
                    {" "}
                    · {h.valor_anterior !== null ? formatCurrency(num(h.valor_anterior)) : "—"} →{" "}
                    {h.valor_novo !== null ? formatCurrency(num(h.valor_novo)) : "—"}
                  </span>
                  {h.nota && <span className="text-[#6F6F6F]"> · {h.nota}</span>}
                  <span className="block text-[10px] text-[#525252]">{dataHora(h.created_at)}</span>
                </div>
              ))}
              {historico.length === 0 && (
                <p className="text-[11px] text-[#8A8A8A]">Sem histórico de indicadores.</p>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function Resumo({
  rotulo,
  valor,
  destaque = false,
}: {
  rotulo: string;
  valor: number;
  destaque?: boolean;
}) {
  return (
    <div className="rounded-lg border border-[#262626] bg-[#141414] p-3">
      <p className="text-[10px] uppercase tracking-wider text-[#6F6F6F]">{rotulo}</p>
      <p className={`mt-1 text-sm font-medium ${destaque ? "text-[#D4A017]" : "text-[#F5F5F5]"}`}>
        {formatCurrency(valor)}
      </p>
    </div>
  );
}
