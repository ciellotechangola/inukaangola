import type { Profile } from "@/types";
import { ehGestorMaximo } from "@/lib/permissoes";
import {
  formatarDataHoraLuanda,
  nomeDaPagina,
  nomeDoEcra,
  type Estatisticas,
  type ItemContagem,
  type ItemDia,
  type ItemEcra,
  type ItemPagina,
  type ItemRecente,
} from "@/lib/estatisticas";

/**
 * Estatísticas e visitas — acesso ao servidor.
 *
 * Usa `fetch` directo ao PostgREST com a chave de serviço (tal como
 * `ecra-festivo-server.ts`). A chave nunca sai daqui: este módulo só é
 * importado em rotas de API e componentes de servidor.
 *
 * Todas as funções são SECURITY DEFINER e só a `service_role` as pode chamar
 * (0059). A tabela `site_visits` está fechada a `anon` e `authenticated`.
 */

function configuracao(): { url: string; chave: string } | null {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const chave =
    process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SUPABASE_SECRET_KEY;
  if (!url || !chave) return null;
  return { url: url.replace(/\/$/, ""), chave };
}

export type ResultadoRpc<T> =
  | { ok: true; data: T }
  | { ok: false; pendente: boolean; erro: string };

async function chamarRpc<T>(
  nome: string,
  corpo: Record<string, unknown>
): Promise<ResultadoRpc<T>> {
  const cfg = configuracao();
  if (!cfg) {
    return { ok: false, pendente: false, erro: "Base de dados não configurada." };
  }
  try {
    const resposta = await fetch(`${cfg.url}/rest/v1/rpc/${nome}`, {
      method: "POST",
      headers: {
        apikey: cfg.chave,
        Authorization: `Bearer ${cfg.chave}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(corpo),
      cache: "no-store",
    });
    if (!resposta.ok) {
      const texto = await resposta.text().catch(() => "");
      // PGRST202 / 404 / 42883: função em falta (migração 0059 não aplicada).
      const pendente =
        resposta.status === 404 ||
        texto.includes("PGRST202") ||
        texto.includes("42883") ||
        texto.includes("42P01") ||
        texto.includes("schema cache");
      return { ok: false, pendente, erro: texto.slice(0, 300) || `HTTP ${resposta.status}` };
    }
    const data = (await resposta.json()) as T;
    return { ok: true, data };
  } catch (e) {
    return { ok: false, pendente: false, erro: e instanceof Error ? e.message : "Erro de rede." };
  }
}

/* ── Permissões ───────────────────────────────────────────────────────────── */

/**
 * Quem pode ver as estatísticas:
 *  - o Gestor Máximo (dono, 930800698);
 *  - um gestor provincial com a permissão `estatisticas: true` em
 *    `gestor_permissoes.permissoes` (autorização expressa do dono).
 * Clientes, colaboradores, lojas e revendedores nunca.
 */
export async function podeVerEstatisticas(perfil: Profile | null): Promise<boolean> {
  if (!perfil || perfil.role !== "manager") return false;
  if (ehGestorMaximo(perfil)) return true;

  const cfg = configuracao();
  if (!cfg) return false;
  try {
    const resposta = await fetch(
      `${cfg.url}/rest/v1/gestor_permissoes?gestor_id=eq.${encodeURIComponent(perfil.id)}&select=permissoes`,
      {
        headers: { apikey: cfg.chave, Authorization: `Bearer ${cfg.chave}` },
        cache: "no-store",
      }
    );
    if (!resposta.ok) return false;
    const linhas = (await resposta.json()) as { permissoes?: Record<string, unknown> | null }[];
    return linhas?.[0]?.permissoes?.estatisticas === true;
  } catch {
    return false;
  }
}

/* ── Registo de visita ────────────────────────────────────────────────────── */

export interface DadosVisita {
  visitante: string;
  sessao: string;
  caminho: string;
  ecra: string;
  referenciador: string | null;
  origem: string;
  dispositivo: string;
  navegador: string;
  pais: string | null;
  regiao: string | null;
  cidade: string | null;
}

export async function registarVisita(
  dados: DadosVisita
): Promise<{ registada: boolean; motivo?: string; pendente?: boolean }> {
  const r = await chamarRpc<{ registada?: boolean; motivo?: string }>("registar_visita_site", {
    p_visitante: dados.visitante,
    p_sessao: dados.sessao,
    p_caminho: dados.caminho,
    p_ecra: dados.ecra,
    p_referenciador: dados.referenciador,
    p_origem: dados.origem,
    p_dispositivo: dados.dispositivo,
    p_navegador: dados.navegador,
    p_pais: dados.pais,
    p_regiao: dados.regiao,
    p_cidade: dados.cidade,
  });
  if (!r.ok) return { registada: false, pendente: r.pendente, motivo: r.erro };
  return { registada: r.data?.registada === true, motivo: r.data?.motivo };
}

/* ── Leitura das estatísticas ─────────────────────────────────────────────── */

interface BrutoContagem {
  chave?: string;
  visualizacoes?: number | string;
  visitantes?: number | string;
  sessoes?: number | string;
}

interface BrutoPagina {
  caminho?: string;
  ecra?: string;
  visualizacoes?: number | string;
  visitantes?: number | string;
  percentagem?: number | string;
}

interface BrutoRecente {
  quando?: string;
  visitante?: string;
  caminho?: string;
  ecra?: string;
  dispositivo?: string;
  navegador?: string;
  origem?: string;
  local?: string;
}

interface BrutoEstatisticas {
  gerado_em?: string;
  totais?: {
    visualizacoes?: number | string;
    visitantes?: number | string;
    sessoes?: number | string;
    online?: number | string;
    novos?: number | string;
    recorrentes?: number | string;
  };
  por_dia?: { dia?: string; visualizacoes?: number | string; visitantes?: number | string; sessoes?: number | string }[];
  por_ecra?: BrutoContagem[];
  por_dispositivo?: BrutoContagem[];
  por_navegador?: BrutoContagem[];
  por_pais?: BrutoContagem[];
  por_localizacao?: BrutoContagem[];
  por_origem?: BrutoContagem[];
  por_pagina?: BrutoPagina[];
  recentes?: BrutoRecente[];
}

const n = (v: unknown): number => {
  const x = Number(v);
  return Number.isFinite(x) ? x : 0;
};

function normalizarContagens(lista: BrutoContagem[] | undefined): ItemContagem[] {
  if (!Array.isArray(lista)) return [];
  return lista.map((x) => ({
    chave: String(x.chave ?? "Desconhecido"),
    visualizacoes: n(x.visualizacoes),
    visitantes: n(x.visitantes),
  }));
}

export type DadosEstatisticas = Omit<Estatisticas, "ok" | "periodo">;

export async function lerEstatisticas(
  inicio: Date,
  fim: Date
): Promise<ResultadoRpc<DadosEstatisticas>> {
  const r = await chamarRpc<BrutoEstatisticas>("estatisticas_visitas", {
    p_inicio: inicio.toISOString(),
    p_fim: fim.toISOString(),
  });
  if (!r.ok) return r;

  const b = r.data ?? {};
  const porDia: ItemDia[] = Array.isArray(b.por_dia)
    ? b.por_dia.map((d) => ({
        dia: String(d.dia ?? ""),
        visualizacoes: n(d.visualizacoes),
        visitantes: n(d.visitantes),
        sessoes: n(d.sessoes),
      }))
    : [];
  const porEcra: ItemEcra[] = Array.isArray(b.por_ecra)
    ? b.por_ecra.map((e) => ({
        chave: String(e.chave ?? "site"),
        visualizacoes: n(e.visualizacoes),
        visitantes: n(e.visitantes),
        sessoes: n(e.sessoes),
      }))
    : [];
  const porPagina: ItemPagina[] = Array.isArray(b.por_pagina)
    ? b.por_pagina.map((p) => ({
        caminho: String(p.caminho ?? "/"),
        ecra: String(p.ecra ?? "site"),
        visualizacoes: n(p.visualizacoes),
        visitantes: n(p.visitantes),
        percentagem: n(p.percentagem),
      }))
    : [];
  const recentes: ItemRecente[] = Array.isArray(b.recentes)
    ? b.recentes.map((x) => ({
        quando: String(x.quando ?? ""),
        visitante: String(x.visitante ?? ""),
        caminho: String(x.caminho ?? "/"),
        ecra: String(x.ecra ?? "site"),
        dispositivo: String(x.dispositivo ?? "—"),
        navegador: String(x.navegador ?? "—"),
        origem: String(x.origem ?? "—"),
        local: String(x.local ?? "—"),
      }))
    : [];

  return {
    ok: true,
    data: {
      geradoEm: String(b.gerado_em ?? ""),
      totais: {
        visualizacoes: n(b.totais?.visualizacoes),
        visitantes: n(b.totais?.visitantes),
        sessoes: n(b.totais?.sessoes),
        online: n(b.totais?.online),
        novos: n(b.totais?.novos),
        recorrentes: n(b.totais?.recorrentes),
      },
      porDia,
      porEcra,
      porDispositivo: normalizarContagens(b.por_dispositivo),
      porNavegador: normalizarContagens(b.por_navegador),
      porPais: normalizarContagens(b.por_pais),
      porLocalizacao: normalizarContagens(b.por_localizacao),
      porOrigem: normalizarContagens(b.por_origem),
      porPagina,
      recentes,
    },
  };
}

/* ── Exportação CSV ───────────────────────────────────────────────────────── */

export interface LinhaExportacao {
  criado_em?: string;
  ecra?: string;
  caminho?: string;
  dispositivo?: string;
  navegador?: string;
  origem?: string;
  referenciador?: string | null;
  pais?: string | null;
  regiao?: string | null;
  cidade?: string | null;
  visitante?: string;
  sessao?: string;
}

export async function exportarVisitas(
  inicio: Date,
  fim: Date,
  limite = 5000
): Promise<ResultadoRpc<LinhaExportacao[]>> {
  const r = await chamarRpc<LinhaExportacao[]>("visitas_site_exportar", {
    p_inicio: inicio.toISOString(),
    p_fim: fim.toISOString(),
    p_limite: limite,
  });
  if (!r.ok) return r;
  return { ok: true, data: Array.isArray(r.data) ? r.data : [] };
}

/** Célula CSV segura: aspas, quebras de linha e fórmulas do Excel. */
function celula(valor: unknown): string {
  let texto = valor === null || valor === undefined ? "" : String(valor);
  texto = texto.replace(/[\r\n]+/g, " ").trim();
  // Um valor que começa por = + - @ podia ser executado como fórmula no Excel.
  if (/^[=+\-@]/.test(texto)) texto = `'${texto}`;
  if (/[",;]/.test(texto)) texto = `"${texto.replace(/"/g, '""')}"`;
  return texto;
}

const CABECALHO_CSV = [
  "Data (Luanda)",
  "Ecrã",
  "Página",
  "Página (nome)",
  "Dispositivo",
  "Navegador",
  "Origem",
  "Referenciador",
  "País",
  "Região",
  "Cidade",
  "Visitante",
  "Sessão",
];

/** Constrói o CSV (com BOM para o Excel abrir com acentos correctos). */
export function construirCsv(linhas: LinhaExportacao[]): string {
  const corpo = linhas.map((l) => {
    const ecra = String(l.ecra ?? "site");
    const caminho = String(l.caminho ?? "/");
    return [
      formatarDataHoraLuanda(String(l.criado_em ?? "")),
      nomeDoEcra(ecra),
      caminho,
      nomeDaPagina(caminho, ecra),
      l.dispositivo ?? "",
      l.navegador ?? "",
      l.origem ?? "",
      l.referenciador ?? "",
      l.pais ?? "",
      l.regiao ?? "",
      l.cidade ?? "",
      l.visitante ?? "",
      l.sessao ?? "",
    ]
      .map(celula)
      .join(",");
  });
  return `\uFEFF${CABECALHO_CSV.join(",")}\r\n${corpo.join("\r\n")}\r\n`;
}
