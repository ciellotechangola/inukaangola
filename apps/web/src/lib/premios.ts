/**
 * Bónus & Prémios.
 *
 * Um prémio não é dinheiro de comissão: é um reconhecimento da marca. Por isso
 * não entra em `levantamento_resumo`, não mexe no disponível e não aparece no
 * histórico de levantamentos. Vive na sua própria tabela
 * (`colaborador_premios`, migração 0038) e a interface apresenta-o como
 * conquista — cartão, mês, motivo e a mensagem de quem o atribuiu.
 *
 * Toda a escrita passa por RPC: o colaborador só lê, a gestão atribui e muda o
 * estado. Aqui só se descrevem formas, se normalizam respostas e se formatam
 * datas — porque o PostgREST devolve `numeric` como texto.
 */

import { createClientBrowser } from "@/lib/supabase-browser";

export const ESTADOS_PREMIO = ["atribuido", "disponivel", "entregue", "pago"] as const;

export type EstadoPremio = (typeof ESTADOS_PREMIO)[number];

export const ROTULO_ESTADO_PREMIO: Record<EstadoPremio, string> = {
  atribuido: "Atribuído",
  disponivel: "Disponível",
  entregue: "Entregue",
  pago: "Pago",
};

/** Dourado = à espera; azul = disponível; verde = nas mãos de quem ganhou. */
export const COR_ESTADO_PREMIO: Record<EstadoPremio, string> = {
  atribuido: "border-[#4A3F1F] bg-[#241E0E] text-[#D4A017]",
  disponivel: "border-[#2A3F4A] bg-[#0E1E24] text-[#7DD3FC]",
  entregue: "border-[#1F4D2E] bg-[#0E2417] text-[#4ADE80]",
  pago: "border-[#1F4D2E] bg-[#0E2417] text-[#22C55E]",
};

/** O passo seguinte de cada estado — o botão que a gestão vê. */
export const PROXIMO_ESTADO: Record<EstadoPremio, EstadoPremio | null> = {
  atribuido: "disponivel",
  disponivel: "entregue",
  entregue: "pago",
  pago: null,
};

export const ROTULO_PROXIMO: Record<EstadoPremio, string> = {
  atribuido: "Marcar como disponível",
  disponivel: "Marcar como entregue",
  entregue: "Marcar como pago",
  pago: "",
};

/** Um prémio, tal como o colaborador o vê. */
export interface Premio {
  id: string;
  referencia: string | null;
  nome: string;
  /** Primeiro dia do mês de referência (`2026-11-01`). */
  mes: string;
  /** `2026-11` — chave para agrupar o histórico. */
  mes_chave: string;
  /** «novembro de 2026», já pronto a mostrar. */
  mes_nome: string;
  valor: number;
  beneficio: string | null;
  motivo: string;
  mensagem: string | null;
  estado: EstadoPremio;
  atribuido_em: string;
  disponivel_em: string | null;
  entregue_em: string | null;
  pago_em: string | null;
  visto_em: string | null;
  atribuido_por: string;
  atribuido_por_funcao: string | null;
}

/** O mesmo prémio, do lado da gestão: com quem o recebeu. */
export interface PremioGestao extends Premio {
  seller_id: string;
  seller_nome: string;
  seller_telefone: string | null;
  seller_referencia: string | null;
  provincia_nome: string | null;
}

export interface MeusPremios {
  premios: Premio[];
  nao_vistos: number;
  total: number;
  quantidade: number;
}

export interface PremiosGestao {
  scope: "nacional" | "provincial";
  totais: {
    premios: number;
    valor: number;
    entregues: number;
    por_entregar: number;
  };
  linhas: PremioGestao[];
}

function num(valor: unknown, omissao = 0): number {
  if (valor === null || valor === undefined || valor === "") return omissao;
  const n = Number(valor);
  return Number.isFinite(n) ? n : omissao;
}

function estadoPremio(bruto: unknown): EstadoPremio {
  return (ESTADOS_PREMIO as readonly string[]).includes(String(bruto))
    ? (bruto as EstadoPremio)
    : "atribuido";
}

/** «2026-11» → «novembro de 2026». Sem data válida, devolve o que recebeu. */
export function rotuloMesAno(chave: string): string {
  const [ano, mes] = (chave ?? "").split("-");
  const data = new Date(Number(ano), Number(mes) - 1, 1);
  if (Number.isNaN(data.getTime())) return chave || "—";
  return data.toLocaleDateString("pt-PT", { month: "long", year: "numeric" });
}

/** «2026-11-01» ou «2026-11» → «2026-11». */
export function chaveMes(valor: string | null | undefined): string {
  if (!valor) return "";
  return valor.slice(0, 7);
}

/** O mês corrente no formato `YYYY-MM`, para o formulário já vir preenchido. */
export function mesActual(): string {
  const agora = new Date();
  const mes = String(agora.getMonth() + 1).padStart(2, "0");
  return `${agora.getFullYear()}-${mes}`;
}

/** Data legível para o cartão: «18/11/2026». */
export function dataCurta(iso: string | null | undefined): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleDateString("pt-PT", { day: "2-digit", month: "2-digit", year: "numeric" });
}

function normalizarPremio(bruto: Record<string, unknown>): Premio {
  const mesChave = String(bruto.mes_chave ?? chaveMes(String(bruto.mes ?? "")));
  return {
    id: String(bruto.id ?? ""),
    referencia: (bruto.referencia as string | null) ?? null,
    nome: String(bruto.nome ?? "Prémio"),
    mes: String(bruto.mes ?? ""),
    mes_chave: mesChave,
    mes_nome: String(bruto.mes_nome ?? rotuloMesAno(mesChave)),
    valor: num(bruto.valor),
    beneficio: (bruto.beneficio as string | null) ?? null,
    motivo: String(bruto.motivo ?? ""),
    mensagem: (bruto.mensagem as string | null) ?? null,
    estado: estadoPremio(bruto.estado),
    atribuido_em: String(bruto.atribuido_em ?? ""),
    disponivel_em: (bruto.disponivel_em as string | null) ?? null,
    entregue_em: (bruto.entregue_em as string | null) ?? null,
    pago_em: (bruto.pago_em as string | null) ?? null,
    visto_em: (bruto.visto_em as string | null) ?? null,
    atribuido_por: String(bruto.atribuido_por ?? "INUKA Angola"),
    atribuido_por_funcao: (bruto.atribuido_por_funcao as string | null) ?? null,
  };
}

export function normalizarMeusPremios(bruto: unknown): MeusPremios {
  const r = (bruto ?? {}) as Record<string, unknown>;
  const lista = Array.isArray(r.premios) ? (r.premios as Record<string, unknown>[]) : [];
  return {
    premios: lista.map(normalizarPremio),
    nao_vistos: num(r.nao_vistos),
    total: num(r.total),
    quantidade: num(r.quantidade, lista.length),
  };
}

export function normalizarPremiosGestao(bruto: unknown): PremiosGestao {
  const r = (bruto ?? {}) as Record<string, unknown>;
  const t = (r.totais ?? {}) as Record<string, unknown>;
  const linhas = Array.isArray(r.linhas) ? (r.linhas as Record<string, unknown>[]) : [];
  return {
    scope: r.scope === "nacional" ? "nacional" : "provincial",
    totais: {
      premios: num(t.premios),
      valor: num(t.valor),
      entregues: num(t.entregues),
      por_entregar: num(t.por_entregar),
    },
    linhas: linhas.map((l) => ({
      ...normalizarPremio(l),
      seller_id: String(l.seller_id ?? ""),
      seller_nome: String(l.seller_nome ?? "Colaborador"),
      seller_telefone: (l.seller_telefone as string | null) ?? null,
      seller_referencia: (l.seller_referencia as string | null) ?? null,
      provincia_nome: (l.provincia_nome as string | null) ?? null,
    })),
  };
}

/* ------------------------------------------------------------------ leituras */

export async function carregarMeusPremios(): Promise<MeusPremios> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("meus_premios");
  if (error) throw error;
  return normalizarMeusPremios(data);
}

/** Marca os prémios como vistos. Chamado depois de a lista estar no ecrã. */
export async function marcarPremiosVistos(): Promise<number> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("marcar_premios_vistos");
  if (error) return 0;
  return num(data);
}

export async function carregarPremiosGestao(filtros?: {
  seller?: string | null;
  estado?: EstadoPremio | null;
  mes?: string | null;
}): Promise<PremiosGestao> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("premios_gestao", {
    p_seller: filtros?.seller ?? null,
    p_estado: filtros?.estado ?? null,
    // A RPC espera `date`: «2026-11» sozinho não é uma data válida.
    p_mes: filtros?.mes ? `${filtros.mes}-01` : null,
  });
  if (error) throw error;
  return normalizarPremiosGestao(data);
}

/* ------------------------------------------------------------------ escritas */

export interface NovoPremio {
  seller_id: string;
  /** `YYYY-MM` (o dia é sempre 1). */
  mes: string;
  nome: string;
  valor: number;
  beneficio: string | null;
  motivo: string;
  mensagem: string | null;
  estado?: EstadoPremio;
}

export async function atribuirPremio(dados: NovoPremio): Promise<{ id: string; referencia: string }> {
  const supabase = createClientBrowser();
  const { data, error } = await supabase.rpc("atribuir_premio", {
    p_seller: dados.seller_id,
    p_mes: `${dados.mes}-01`,
    p_nome: dados.nome,
    p_valor: dados.valor,
    p_beneficio: dados.beneficio,
    p_motivo: dados.motivo,
    p_mensagem: dados.mensagem,
    p_estado: dados.estado ?? "atribuido",
  });
  if (error) throw error;
  const r = (data ?? {}) as { id?: string; referencia?: string };
  return { id: String(r.id ?? ""), referencia: String(r.referencia ?? "") };
}

export async function mudarEstadoPremio(id: string, estado: EstadoPremio): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("mudar_estado_premio", {
    p_id: id,
    p_estado: estado,
  });
  if (error) throw error;
}

export async function eliminarPremio(id: string): Promise<void> {
  const supabase = createClientBrowser();
  const { error } = await supabase.rpc("eliminar_premio", { p_id: id });
  if (error) throw error;
}

/** Validação do formulário antes de enviar — o erro aparece no campo. */
export function validarNovoPremio(d: {
  seller_id: string;
  mes: string;
  nome: string;
  valor: number;
  beneficio: string;
  motivo: string;
}): string | null {
  if (!d.seller_id) return "Escolha o colaborador.";
  if (!d.mes) return "Indique o mês de referência.";
  if (!d.nome.trim()) return "Dê um nome ao prémio.";
  if (!Number.isFinite(d.valor) || d.valor < 0) return "O valor não pode ser negativo.";
  if (d.valor === 0 && !d.beneficio.trim()) {
    return "Indique um valor ou descreva o benefício.";
  }
  if (!d.motivo.trim()) return "Explique o motivo da atribuição.";
  return null;
}
