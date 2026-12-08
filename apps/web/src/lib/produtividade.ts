/**
 * Comissões por escalões (0044).
 *
 * A regra vive toda na base de dados: `comissao_marginal` decide quanto vale
 * cada unidade e `recalcular_comissoes_ciclo` aplica-a. Aqui não se calcula
 * comissão nenhuma — só se lê, se formata e se escreve a tabela de escalões.
 *
 * Há uma coisa que este ficheiro garante: a interface nunca mostra uma
 * percentagem sem dizer a que escalão pertence. «15 %» sozinho já enganou
 * gente a pensar que o mês inteiro passava a 15 %.
 */

import { createClientBrowser } from "@/lib/supabase-browser";

/* ------------------------------------------------------------------ tipos */

export interface Escalao {
  min: number;
  max: number | null;
  taxa: number;
}

export interface Produtividade {
  seller_id: string;
  ciclo_inicio: string;
  ciclo_fim: string;
  unidades_pagas: number;
  valor_pago: number;
  vendas_pagas: number;
  unidades_espera: number;
  valor_espera: number;
  comissao_ciclo: number;
  escaloes: Escalao[];
  escalao_atual: Escalao | null;
  proximo_escalao: Escalao | null;
  falta_proximo: number;
  progresso_pct: number;
  taxa_proxima: number;
  premio_unidades: number;
  premio_falta: number;
  premio_elegivel: boolean;
  posicao: number | null;
  equipa: number | null;
}

export interface LinhaRanking {
  id: string;
  nome: string;
  referencia: string | null;
  avatar_url: string | null;
  provincia: string | null;
  provincia_id: string | null;
  unidades: number;
  vendas: number;
  valor: number;
  comissao: number;
  escalao: Escalao | null;
  elegivel: boolean;
  falta_premio: number;
}

export interface ProdutividadeGestao {
  ciclo_inicio: string;
  ciclo_fim: string;
  premio_unidades: number;
  scope: "nacional" | "provincial";
  escaloes: Escalao[];
  totais: { colaboradores: number; unidades: number; elegiveis: number };
  ranking: LinhaRanking[];
}

export type EstadoSolicitacao = "registada" | "aprovada" | "rejeitada" | "paga" | "anulada";

export interface Solicitacao {
  id: string;
  referencia: string;
  empresa_nome: string;
  empresa_nif: string | null;
  contacto_nome: string | null;
  contacto_telefone: string | null;
  contacto_email: string | null;
  descricao: string;
  estado: EstadoSolicitacao;
  valor_proposta: number;
  valor_pago: number;
  comissao_taxa: number;
  comissao_valor: number;
  comissao_estado: "sem_comissao" | "pendente" | "paga" | "anulada";
  motivo_rejeicao: string | null;
  created_at: string;
  pago_em: string | null;
  seller_id?: string;
  seller_nome?: string;
  seller_telefone?: string | null;
  provincia?: string | null;
}

export interface SolicitacoesGestao {
  scope: "nacional" | "provincial";
  totais: {
    registadas: number;
    aprovadas: number;
    pagas: number;
    valor_pago: number;
    comissao: number;
  };
  linhas: Solicitacao[];
}

/* -------------------------------------------------------------- conversão */

const n = (v: unknown): number => {
  const x = Number(v);
  return Number.isFinite(x) ? x : 0;
};

function escalao(bruto: unknown): Escalao | null {
  if (!bruto || typeof bruto !== "object") return null;
  const e = bruto as { min?: unknown; max?: unknown; taxa?: unknown };
  if (e.min === undefined || e.min === null) return null;
  return {
    min: n(e.min),
    max: e.max === null || e.max === undefined ? null : n(e.max),
    taxa: n(e.taxa),
  };
}

export function normalizarProdutividade(bruto: unknown): Produtividade {
  const r = (bruto ?? {}) as Record<string, unknown>;
  return {
    seller_id: String(r.seller_id ?? ""),
    ciclo_inicio: String(r.ciclo_inicio ?? ""),
    ciclo_fim: String(r.ciclo_fim ?? ""),
    unidades_pagas: n(r.unidades_pagas),
    valor_pago: n(r.valor_pago),
    vendas_pagas: n(r.vendas_pagas),
    unidades_espera: n(r.unidades_espera),
    valor_espera: n(r.valor_espera),
    comissao_ciclo: n(r.comissao_ciclo),
    escaloes: Array.isArray(r.escaloes)
      ? (r.escaloes as unknown[]).map(escalao).filter((e): e is Escalao => !!e)
      : [],
    escalao_atual: escalao(r.escalao_atual),
    proximo_escalao: escalao(r.proximo_escalao),
    falta_proximo: n(r.falta_proximo),
    progresso_pct: n(r.progresso_pct),
    taxa_proxima: n(r.taxa_proxima),
    premio_unidades: n(r.premio_unidades) || 20,
    premio_falta: n(r.premio_falta),
    premio_elegivel: r.premio_elegivel === true,
    posicao: r.posicao === null || r.posicao === undefined ? null : n(r.posicao),
    equipa: r.equipa === null || r.equipa === undefined ? null : n(r.equipa),
  };
}

export function normalizarRanking(bruto: unknown): ProdutividadeGestao {
  const r = (bruto ?? {}) as Record<string, unknown>;
  const totais = (r.totais ?? {}) as Record<string, unknown>;
  return {
    ciclo_inicio: String(r.ciclo_inicio ?? ""),
    ciclo_fim: String(r.ciclo_fim ?? ""),
    premio_unidades: n(r.premio_unidades) || 20,
    scope: r.scope === "nacional" ? "nacional" : "provincial",
    escaloes: Array.isArray(r.escaloes)
      ? (r.escaloes as unknown[]).map(escalao).filter((e): e is Escalao => !!e)
      : [],
    totais: {
      colaboradores: n(totais.colaboradores),
      unidades: n(totais.unidades),
      elegiveis: n(totais.elegiveis),
    },
    ranking: Array.isArray(r.ranking)
      ? (r.ranking as Record<string, unknown>[]).map((l) => ({
          id: String(l.id ?? ""),
          nome: String(l.nome ?? ""),
          referencia: (l.referencia as string | null) ?? null,
          avatar_url: (l.avatar_url as string | null) ?? null,
          provincia: (l.provincia as string | null) ?? null,
          provincia_id: (l.provincia_id as string | null) ?? null,
          unidades: n(l.unidades),
          vendas: n(l.vendas),
          valor: n(l.valor),
          comissao: n(l.comissao),
          escalao: escalao(l.escalao),
          elegivel: l.elegivel === true,
          falta_premio: n(l.falta_premio),
        }))
      : [],
  };
}

export function normalizarSolicitacoes(bruto: unknown): SolicitacoesGestao {
  const r = (bruto ?? {}) as Record<string, unknown>;
  const totais = (r.totais ?? {}) as Record<string, unknown>;
  return {
    scope: r.scope === "nacional" ? "nacional" : "provincial",
    totais: {
      registadas: n(totais.registadas),
      aprovadas: n(totais.aprovadas),
      pagas: n(totais.pagas),
      valor_pago: n(totais.valor_pago),
      comissao: n(totais.comissao),
    },
    linhas: Array.isArray(r.linhas)
      ? (r.linhas as Record<string, unknown>[]).map((l) => ({
          id: String(l.id ?? ""),
          referencia: String(l.referencia ?? ""),
          empresa_nome: String(l.empresa_nome ?? ""),
          empresa_nif: (l.empresa_nif as string | null) ?? null,
          contacto_nome: (l.contacto_nome as string | null) ?? null,
          contacto_telefone: (l.contacto_telefone as string | null) ?? null,
          contacto_email: (l.contacto_email as string | null) ?? null,
          descricao: String(l.descricao ?? ""),
          estado: (l.estado as EstadoSolicitacao) ?? "registada",
          valor_proposta: n(l.valor_proposta),
          valor_pago: n(l.valor_pago),
          comissao_taxa: n(l.comissao_taxa) || 0.15,
          comissao_valor: n(l.comissao_valor),
          comissao_estado: (l.comissao_estado as Solicitacao["comissao_estado"]) ?? "sem_comissao",
          motivo_rejeicao: (l.motivo_rejeicao as string | null) ?? null,
          created_at: String(l.created_at ?? ""),
          pago_em: (l.pago_em as string | null) ?? null,
          seller_id: l.seller_id ? String(l.seller_id) : undefined,
          seller_nome: l.seller_nome ? String(l.seller_nome) : undefined,
          seller_telefone: (l.seller_telefone as string | null) ?? null,
          provincia: (l.provincia as string | null) ?? null,
        }))
      : [],
  };
}

/* --------------------------------------------------------------- formato */

/** 0.1 -> "10 %". Sem casas decimais quando não são precisas. */
export function formatarTaxa(taxa: number): string {
  const pct = taxa * 100;
  const casas = Number.isInteger(Math.round(pct * 10) / 10) ? 0 : 1;
  return `${pct.toFixed(casas).replace(".", ",")} %`;
}

/** "1 a 10", "11 a 18", "19 ou mais". */
export function rotuloEscalao(e: Escalao | null): string {
  if (!e) return "—";
  return e.max === null ? `${e.min} ou mais` : `${e.min} a ${e.max}`;
}

/** Percentagem a mostrar para a próxima unidade. */
export function proximaTaxa(p: Produtividade): number {
  if (p.proximo_escalao) return p.proximo_escalao.taxa;
  return p.escalao_atual?.taxa ?? 0;
}

export function dataCurta(iso: string | null): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleDateString("pt-PT", { day: "2-digit", month: "short", year: "numeric" });
}

export const ROTULO_ESTADO: Record<EstadoSolicitacao, string> = {
  registada: "Por aprovar",
  aprovada: "Aprovada",
  rejeitada: "Rejeitada",
  paga: "Paga pela empresa",
  anulada: "Anulada",
};

export const COR_ESTADO: Record<EstadoSolicitacao, string> = {
  registada: "border-[#4A3F1A] bg-[#2A2410] text-[#FFD76A]",
  aprovada: "border-[#1F3D5A] bg-[#0F1E2A] text-[#7DD3FC]",
  rejeitada: "border-[#4A2020] bg-[#2A1010] text-[#F87171]",
  paga: "border-[#1F3D2B] bg-[#0F1F16] text-[#6EE7A0]",
  anulada: "border-[#333] bg-[#161616] text-[#A3A3A3]",
};

/* ------------------------------------------------------------------ RPCs */

export async function carregarProdutividade(): Promise<Produtividade> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("minha_produtividade");
  if (error) throw new Error(error.message);
  return normalizarProdutividade(data);
}

export async function definirEscaloes(
  provinciaId: string | null,
  escaloes: Escalao[]
): Promise<Escalao[]> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("definir_escaloes", {
    p_provincia: provinciaId,
    p_escaloes: escaloes.map((e) => ({
      min: e.min,
      max: e.max,
      taxa: e.taxa,
    })),
  });
  if (error) throw new Error(error.message);
  return Array.isArray(data)
    ? (data as unknown[]).map(escalao).filter((e): e is Escalao => !!e)
    : [];
}

export async function recalcularCiclo(provinciaId: string | null): Promise<number> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("recalcular_escaloes_do_ciclo", {
    p_provincia: provinciaId,
  });
  if (error) throw new Error(error.message);
  return Number(data) || 0;
}

export async function definirLimiarPremio(unidades: number): Promise<number> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("definir_limiar_premio", {
    p_unidades: unidades,
  });
  if (error) throw new Error(error.message);
  return Number((data as { unidades_min?: number })?.unidades_min ?? unidades);
}

export async function decidirSolicitacao(
  id: string,
  estado: "aprovada" | "rejeitada" | "anulada",
  motivo?: string
): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("decidir_solicitacao_empresarial", {
    p_id: id,
    p_estado: estado,
    p_motivo: motivo ?? null,
  });
  if (error) throw new Error(error.message);
}

export async function confirmarPagamentoSolicitacao(
  id: string,
  valor: number
): Promise<{ comissao: number }> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("confirmar_pagamento_solicitacao", {
    p_id: id,
    p_valor: valor,
  });
  if (error) throw new Error(error.message);
  return { comissao: Number((data as { comissao?: number })?.comissao ?? 0) };
}

export async function registarSolicitacao(dados: {
  empresa: string;
  descricao: string;
  valor: number;
  nif?: string;
  contacto?: string;
  telefone?: string;
  email?: string;
  notas?: string;
}): Promise<{ referencia: string }> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("registar_solicitacao_empresarial", {
    p_empresa: dados.empresa,
    p_descricao: dados.descricao,
    p_valor: dados.valor,
    p_nif: dados.nif?.trim() || null,
    p_contacto: dados.contacto?.trim() || null,
    p_telefone: dados.telefone?.trim() || null,
    p_email: dados.email?.trim() || null,
    p_notas: dados.notas?.trim() || null,
  });
  if (error) throw new Error(error.message);
  return { referencia: String((data as { referencia?: string })?.referencia ?? "") };
}

/**
 * Valida a tabela antes de a enviar. A base recusa o mesmo, mas um erro que
 * aparece por baixo do formulário é mais útil do que uma excepção do Postgres.
 */
export function validarEscaloes(escaloes: Escalao[]): string | null {
  if (escaloes.length === 0) return "Indique pelo menos um escalão.";
  let anterior = 0;
  for (let i = 0; i < escaloes.length; i++) {
    const e = escaloes[i];
    if (!Number.isFinite(e.min) || e.min !== anterior + 1) {
      return `O escalão ${i + 1} tem de começar em ${anterior + 1}.`;
    }
    if (e.taxa < 0 || e.taxa > 1) {
      return `A percentagem do escalão ${i + 1} tem de estar entre 0 % e 100 %.`;
    }
    if (e.max !== null && e.max < e.min) {
      return `O escalão ${i + 1} termina antes de começar.`;
    }
    if (i < escaloes.length - 1 && e.max === null) {
      return "Só o último escalão pode não ter tecto.";
    }
    if (i === escaloes.length - 1 && e.max !== null) {
      return "O último escalão tem de estar aberto (sem máximo).";
    }
    anterior = e.max ?? e.min;
  }
  return null;
}
