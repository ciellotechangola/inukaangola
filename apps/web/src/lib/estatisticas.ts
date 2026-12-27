/**
 * Estatísticas e visitas do site — funções puras.
 *
 * Partilhado entre o servidor (rotas de API) e o browser (painel do gestor).
 * Não fala com a base de dados nem com o Next: só contas, datas, validações e
 * classificação de origens/dispositivos.
 *
 * Privacidade: nada aqui guarda IP nem dados pessoais. O visitante é um UUID
 * aleatório criado no browser e a localização vem só dos cabeçalhos
 * aproximados do alojamento (país / região / cidade).
 */

/** Ecrãs que o sistema festivo pode mostrar. */
export type EcraFestivo = "site" | "natal" | "ano_novo";

export const ECRAS: EcraFestivo[] = ["site", "natal", "ano_novo"];

export function nomeDoEcra(ecra: string): string {
  if (ecra === "natal") return "Feliz Natal";
  if (ecra === "ano_novo") return "Feliz Ano Novo 2027";
  return "Site normal";
}

/* ── Períodos ─────────────────────────────────────────────────────────────── */

export type ChavePeriodo =
  | "hoje"
  | "ontem"
  | "7d"
  | "30d"
  | "90d"
  | "mes"
  | "mes_anterior"
  | "personalizado";

export const PERIODOS_ESTATISTICAS: { chave: ChavePeriodo; rotulo: string }[] = [
  { chave: "hoje", rotulo: "Hoje" },
  { chave: "ontem", rotulo: "Ontem" },
  { chave: "7d", rotulo: "Últimos 7 dias" },
  { chave: "30d", rotulo: "Últimos 30 dias" },
  { chave: "90d", rotulo: "Últimos 90 dias" },
  { chave: "mes", rotulo: "Este mês" },
  { chave: "mes_anterior", rotulo: "Mês anterior" },
  { chave: "personalizado", rotulo: "Personalizado" },
];

export function ehChavePeriodo(valor: string | null | undefined): valor is ChavePeriodo {
  return PERIODOS_ESTATISTICAS.some((p) => p.chave === valor);
}

export function rotuloDoPeriodo(chave: ChavePeriodo): string {
  return PERIODOS_ESTATISTICAS.find((p) => p.chave === chave)?.rotulo ?? chave;
}

/**
 * Luanda está sempre em UTC+1 (WAT), sem horário de verão. Trabalhar com o
 * desvio fixo evita depender da base de dados de fusos no browser e coincide
 * com o cálculo do SQL (`+ interval '1 hour'`).
 */
const LUANDA_MS = 60 * 60 * 1000;

/** Dia de hoje em Luanda, no formato `YYYY-MM-DD`. */
export function hojeEmLuanda(agora: Date = new Date()): string {
  return new Date(agora.getTime() + LUANDA_MS).toISOString().slice(0, 10);
}

function diaValido(texto: string | null | undefined): texto is string {
  return !!texto && /^\d{4}-\d{2}-\d{2}$/.test(texto) && !Number.isNaN(Date.parse(`${texto}T00:00:00Z`));
}

/** Soma (ou subtrai) dias a uma data `YYYY-MM-DD`. */
export function somarDias(data: string, dias: number): string {
  const d = new Date(`${data}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + dias);
  return d.toISOString().slice(0, 10);
}

/** Meia-noite em Luanda desse dia, como instante real (UTC). */
function inicioDoDiaLuanda(data: string): Date {
  return new Date(`${data}T00:00:00+01:00`);
}

export interface PeriodoCalculado {
  chave: ChavePeriodo;
  rotulo: string;
  inicio: Date;
  /** Exclusivo: o período é [inicio, fim). */
  fim: Date;
  /** Datas `YYYY-MM-DD` em Luanda (para inputs e CSV). */
  inicioData: string;
  fimData: string;
}

export type ResultadoPeriodo =
  | { ok: true; periodo: PeriodoCalculado }
  | { ok: false; erro: string };

const MAX_DIAS = 366;

/**
 * Converte a escolha do painel num intervalo concreto [inicio, fim).
 * - `hoje`, `7d`, `30d`, `90d`, `mes` terminam em «agora»;
 * - `ontem` e `mes_anterior` são dias/meses fechados;
 * - `personalizado` usa `inicio` e `fim` (YYYY-MM-DD, inclusive).
 */
export function calcularPeriodo(
  chave: string | null | undefined,
  inicioPersonalizado?: string | null,
  fimPersonalizado?: string | null,
  agora: Date = new Date()
): ResultadoPeriodo {
  const hoje = hojeEmLuanda(agora);
  const c = ehChavePeriodo(chave) ? chave : "7d";

  let inicioData: string;
  let fimData: string;
  let fimExclusivo: Date;

  switch (c) {
    case "hoje": {
      inicioData = hoje;
      fimData = hoje;
      fimExclusivo = agora;
      break;
    }
    case "ontem": {
      const ontem = somarDias(hoje, -1);
      inicioData = ontem;
      fimData = ontem;
      fimExclusivo = inicioDoDiaLuanda(hoje);
      break;
    }
    case "7d":
    case "30d":
    case "90d": {
      const dias = c === "7d" ? 7 : c === "30d" ? 30 : 90;
      inicioData = somarDias(hoje, -(dias - 1));
      fimData = hoje;
      fimExclusivo = agora;
      break;
    }
    case "mes": {
      inicioData = `${hoje.slice(0, 7)}-01`;
      fimData = hoje;
      fimExclusivo = agora;
      break;
    }
    case "mes_anterior": {
      const primeiroDesteMes = `${hoje.slice(0, 7)}-01`;
      const ultimoAnterior = somarDias(primeiroDesteMes, -1);
      inicioData = `${ultimoAnterior.slice(0, 7)}-01`;
      fimData = ultimoAnterior;
      fimExclusivo = inicioDoDiaLuanda(primeiroDesteMes);
      break;
    }
    case "personalizado":
    default: {
      if (!diaValido(inicioPersonalizado) || !diaValido(fimPersonalizado)) {
        return { ok: false, erro: "Escolha uma data de início e uma data de fim válidas." };
      }
      if (inicioPersonalizado > fimPersonalizado) {
        return { ok: false, erro: "A data de início não pode ser posterior à data de fim." };
      }
      const dias =
        Math.round(
          (Date.parse(`${fimPersonalizado}T00:00:00Z`) - Date.parse(`${inicioPersonalizado}T00:00:00Z`)) / 86400000
        ) + 1;
      if (dias > MAX_DIAS) {
        return { ok: false, erro: `O período máximo é de ${MAX_DIAS} dias.` };
      }
      inicioData = inicioPersonalizado;
      fimData = fimPersonalizado;
      fimExclusivo = fimData === hoje ? agora : inicioDoDiaLuanda(somarDias(fimData, 1));
      break;
    }
  }

  const inicio = inicioDoDiaLuanda(inicioData);
  if (fimExclusivo.getTime() <= inicio.getTime()) {
    // Ex.: «Hoje» pouco depois da meia-noite em que o relógio do servidor
    // ainda não chegou lá — garante pelo menos um milissegundo de janela.
    fimExclusivo = new Date(inicio.getTime() + 1000);
  }

  return {
    ok: true,
    periodo: {
      chave: c,
      rotulo: rotuloDoPeriodo(c),
      inicio,
      fim: fimExclusivo,
      inicioData,
      fimData,
    },
  };
}

/* ── Classificação técnica (servidor) ─────────────────────────────────────── */

/** Tráfego automatizado conhecido: não entra nas estatísticas. */
export function ehBot(userAgent: string | null | undefined): boolean {
  const ua = (userAgent ?? "").trim();
  if (!ua) return true;
  return /bot\b|crawler|spider|crawl|slurp|bingpreview|facebookexternalhit|meta-externalagent|whatsapp\/|telegrambot|twitterbot|discordbot|googlebot|bingbot|yandex|baidu|duckduckbot|semrush|ahrefs|mj12|dotbot|petalbot|applebot|headlesschrome|phantomjs|puppeteer|playwright|lighthouse|pagespeed|gtmetrix|pingdom|uptimerobot|curl\/|wget\/|python-requests|python-urllib|axios\/|node-fetch|go-http-client|okhttp|postman|insomnia|libwww-perl|scrapy/i.test(
    ua
  );
}

export function detectarDispositivo(userAgent: string): string {
  const ua = userAgent || "";
  if (/ipad|tablet|playbook|silk|kindle|android(?!.*mobile)/i.test(ua)) return "Tablet";
  if (/mobi|iphone|ipod|android.*mobile|windows phone|opera mini|iemobile/i.test(ua)) return "Telemóvel";
  return "Computador";
}

export function detectarNavegador(userAgent: string): string {
  const ua = userAgent || "";
  if (/Edg(e|A|iOS)?\//i.test(ua)) return "Edge";
  if (/OPR\/|Opera|OPiOS/i.test(ua)) return "Opera";
  if (/SamsungBrowser\//i.test(ua)) return "Samsung Internet";
  if (/Firefox\/|FxiOS\//i.test(ua)) return "Firefox";
  if (/Chrome\/|CriOS\//i.test(ua)) return "Chrome";
  if (/Safari\//i.test(ua)) return "Safari";
  return "Outro";
}

function hostLimpo(valor: string | null | undefined): string | null {
  const texto = (valor ?? "").trim();
  if (!texto) return null;
  try {
    const url = new URL(texto.includes("://") ? texto : `https://${texto}`);
    return url.hostname.toLowerCase().replace(/^www\./, "") || null;
  } catch {
    return null;
  }
}

function origemConhecida(host: string): string | null {
  if (/(^|\.)facebook\.com$|(^|\.)fb\.com$|(^|\.)fb\.me$|(^|\.)messenger\.com$/.test(host)) return "Facebook";
  if (/(^|\.)instagram\.com$|(^|\.)ig\.me$/.test(host)) return "Instagram";
  if (/(^|\.)google\.[a-z.]+$/.test(host)) return "Google";
  if (/(^|\.)bing\.com$/.test(host)) return "Bing";
  if (/(^|\.)tiktok\.com$/.test(host)) return "TikTok";
  if (/(^|\.)youtube\.com$|(^|\.)youtu\.be$/.test(host)) return "YouTube";
  if (/(^|\.)whatsapp\.com$|(^|\.)wa\.me$/.test(host)) return "WhatsApp";
  if (/(^|\.)linkedin\.com$|(^|\.)lnkd\.in$/.test(host)) return "LinkedIn";
  if (/(^|\.)twitter\.com$|(^|\.)x\.com$|(^|\.)t\.co$/.test(host)) return "X (Twitter)";
  if (/(^|\.)telegram\.(org|me)$/.test(host)) return "Telegram";
  if (/(^|\.)snapchat\.com$/.test(host)) return "Snapchat";
  if (/(^|\.)pinterest\.[a-z.]+$/.test(host)) return "Pinterest";
  return null;
}

function origemDeUtm(valor: string | null | undefined): string | null {
  const utm = (valor ?? "").trim().toLowerCase().slice(0, 40);
  if (!utm) return null;
  if (/^(fb|facebook|meta|fbads|facebookads)$/.test(utm)) return "Facebook";
  if (/^(ig|instagram|insta)$/.test(utm)) return "Instagram";
  if (/^(google|googleads|adwords|gads)$/.test(utm)) return "Google";
  if (/^(tiktok|tt)$/.test(utm)) return "TikTok";
  if (/^(whatsapp|wa)$/.test(utm)) return "WhatsApp";
  if (/^(youtube|yt)$/.test(utm)) return "YouTube";
  if (/^(bing|microsoft)$/.test(utm)) return "Bing";
  return utm.charAt(0).toUpperCase() + utm.slice(1);
}

export interface OrigemClassificada {
  origem: string;
  /** Só o domínio de origem (sem caminho nem query); `null` em acesso direto. */
  referenciador: string | null;
}

/**
 * Origem do tráfego a partir do `utm_source` (quando existe) ou do domínio
 * de quem veio. Nunca guarda o URL completo do referenciador.
 */
export function classificarOrigem(
  referenciador: string | null | undefined,
  utm: string | null | undefined,
  hostAtual: string | null | undefined
): OrigemClassificada {
  const porUtm = origemDeUtm(utm);
  const hostRef = hostLimpo(referenciador);
  const proprio = hostLimpo(hostAtual);

  if (hostRef && proprio && hostRef === proprio) {
    return { origem: porUtm ?? "Direto", referenciador: null };
  }
  if (hostRef) {
    return { origem: porUtm ?? origemConhecida(hostRef) ?? "Outros", referenciador: hostRef.slice(0, 120) };
  }
  return { origem: porUtm ?? "Direto", referenciador: null };
}

/** Caminho de página seguro: só o caminho, sem query nem fragmento. */
export function sanitizarCaminho(valor: unknown): string | null {
  if (typeof valor !== "string") return null;
  let caminho = valor.trim();
  if (!caminho.startsWith("/")) return null;
  // Remove query e fragmento (o painel só precisa da página).
  caminho = caminho.split("#")[0].split("?")[0];
  // Remove caracteres de controlo e espaços.
  caminho = caminho.replace(/[\u0000-\u001f\u007f\s]+/g, "");
  // Colapsa barras repetidas e tira a barra final (excepto na raiz).
  caminho = caminho.replace(/\/{2,}/g, "/");
  if (caminho.length > 1 && caminho.endsWith("/")) caminho = caminho.replace(/\/+$/, "");
  if (!caminho) return null;
  return caminho.slice(0, 300);
}

export function uuidValido(valor: unknown): valor is string {
  return (
    typeof valor === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(valor)
  );
}

export function normalizarEcra(valor: unknown): EcraFestivo {
  return valor === "natal" || valor === "ano_novo" ? valor : "site";
}

/* ── Rótulos de páginas ───────────────────────────────────────────────────── */

const ROTAS_CONHECIDAS: Record<string, string> = {
  "/": "Página inicial",
  "/catalogo": "Catálogo",
  "/promocoes": "Promoções",
  "/feed": "Feed Clientes",
  "/carrinho": "Carrinho",
  "/sobre": "Sobre",
  "/contactos": "Contactos",
  "/privacidade": "Privacidade",
  "/login": "Iniciar sessão",
  "/registo": "Criar conta",
  "/download": "Descarregar aplicação",
  "/colaborador": "Ser colaborador",
  "/revendedor": "Ser revendedor",
  "/referencia": "Referência",
  "/cliente": "Área do cliente",
  "/cliente/encomendas": "Encomendas do cliente",
  "/cliente/compras": "Compras do cliente",
  "/vendedor": "Área do colaborador",
  "/vendedor/comunicados": "Feed Inuka",
  "/loja": "Loja",
  "/revenda": "Revenda",
  "/revenda/catalogo": "Catálogo de grosso",
  "/gerente": "Painel de gestão",
  "/gerente/perfil": "Perfil do gestor",
  "/gerente/estatisticas": "Estatísticas e visitas",
};

/** Nome legível de uma página para a tabela e a actividade recente. */
export function nomeDaPagina(caminho: string, ecra?: string): string {
  if (ecra === "natal") return "Ecrã Feliz Natal";
  if (ecra === "ano_novo") return "Ecrã Feliz Ano Novo 2027";
  if (ROTAS_CONHECIDAS[caminho]) return ROTAS_CONHECIDAS[caminho];
  if (caminho.startsWith("/produto/")) return "Página de produto";
  if (caminho.startsWith("/catalogo/")) return "Categoria do catálogo";
  if (caminho.startsWith("/cliente/")) return "Área do cliente";
  if (caminho.startsWith("/vendedor/")) return "Área do colaborador";
  if (caminho.startsWith("/loja/")) return "Loja";
  if (caminho.startsWith("/revenda/")) return "Revenda";
  if (caminho.startsWith("/gerente/")) return "Gestão";
  return caminho;
}

/* ── Formato dos dados devolvidos pela API ────────────────────────────────── */

export interface ItemContagem {
  chave: string;
  visualizacoes: number;
  visitantes: number;
}

export interface ItemEcra extends ItemContagem {
  sessoes: number;
}

export interface ItemDia {
  dia: string;
  visualizacoes: number;
  visitantes: number;
  sessoes: number;
}

export interface ItemPagina {
  caminho: string;
  ecra: string;
  visualizacoes: number;
  visitantes: number;
  percentagem: number;
}

export interface ItemRecente {
  quando: string;
  visitante: string;
  caminho: string;
  ecra: string;
  dispositivo: string;
  navegador: string;
  origem: string;
  local: string;
}

export interface TotaisEstatisticas {
  visualizacoes: number;
  visitantes: number;
  sessoes: number;
  online: number;
  novos: number;
  recorrentes: number;
}

export interface Estatisticas {
  ok: true;
  periodo: {
    chave: ChavePeriodo;
    rotulo: string;
    inicio: string;
    fim: string;
    inicioData: string;
    fimData: string;
  };
  geradoEm: string;
  totais: TotaisEstatisticas;
  porDia: ItemDia[];
  porEcra: ItemEcra[];
  porDispositivo: ItemContagem[];
  porNavegador: ItemContagem[];
  porPais: ItemContagem[];
  porLocalizacao: ItemContagem[];
  porOrigem: ItemContagem[];
  porPagina: ItemPagina[];
  recentes: ItemRecente[];
}

export interface RespostaEstatisticasErro {
  ok: false;
  erro: string;
  pendente?: boolean;
}

export type RespostaEstatisticas = Estatisticas | RespostaEstatisticasErro;

/** Data/hora de Luanda (a partir de ISO/UTC) para mostrar no painel. */
export function formatarHoraLuanda(iso: string, segundos = false): string {
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return iso;
  const d = new Date(t + LUANDA_MS);
  const hh = String(d.getUTCHours()).padStart(2, "0");
  const mm = String(d.getUTCMinutes()).padStart(2, "0");
  const ss = String(d.getUTCSeconds()).padStart(2, "0");
  return segundos ? `${hh}:${mm}:${ss}` : `${hh}:${mm}`;
}

export function formatarDataHoraLuanda(iso: string): string {
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return iso;
  const d = new Date(t + LUANDA_MS);
  const dia = String(d.getUTCDate()).padStart(2, "0");
  const mes = String(d.getUTCMonth() + 1).padStart(2, "0");
  const ano = d.getUTCFullYear();
  const hh = String(d.getUTCHours()).padStart(2, "0");
  const mm = String(d.getUTCMinutes()).padStart(2, "0");
  return `${dia}/${mes}/${ano} ${hh}:${mm}`;
}

/** Rótulo curto de um dia `YYYY-MM-DD` (ex.: `27/12`). */
export function diaCurto(dia: string): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dia)) return dia;
  return `${dia.slice(8, 10)}/${dia.slice(5, 7)}`;
}
