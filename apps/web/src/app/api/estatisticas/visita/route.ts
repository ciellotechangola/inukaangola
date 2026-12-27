import { NextResponse, type NextRequest } from "next/server";
import { getProfile } from "@/lib/auth";
import {
  classificarOrigem,
  detectarDispositivo,
  detectarNavegador,
  ehBot,
  normalizarEcra,
  sanitizarCaminho,
  uuidValido,
} from "@/lib/estatisticas";
import { registarVisita } from "@/lib/estatisticas-server";

export const dynamic = "force-dynamic";

/**
 * Recolha de visitas do site — `POST /api/estatisticas/visita`.
 *
 * Chamada pelo componente `RegistadorVisitas` (montado no layout raiz) a cada
 * mudança de página. Regras:
 *  - é a única rota de estatísticas aberta a visitantes, e só aceita POST:
 *    não devolve dados nenhuns, apenas confirma que a visita foi tratada;
 *  - nunca guarda IP nem dados pessoais (o IP só existe em memória para um
 *    limite de pedidos por minuto);
 *  - ignora bots conhecidos (User-Agent) e pedidos de pré-carregamento;
 *  - exclui o tráfego interno: qualquer sessão de gestão, colaborador ou
 *    loja (equipa) não entra nas visitas públicas;
 *  - a localização vem só dos cabeçalhos aproximados do alojamento (Vercel);
 *  - o anti-duplicado (mesma sessão + mesmo caminho em 5 s) está no SQL
 *    (`registar_visita_site`), por isso um recarregamento não conta duas vezes.
 */

const PAPEIS_INTERNOS = new Set(["manager", "seller", "store_seller"]);

/** Limite simples em memória: 90 visitas por minuto por IP. */
const LIMITE_JANELA_MS = 60_000;
const LIMITE_POR_IP = 90;
const pedidosPorIp = new Map<string, { contagem: number; inicio: number }>();

function excedeuLimite(ip: string): boolean {
  const agora = Date.now();
  if (pedidosPorIp.size > 5000) pedidosPorIp.clear();
  const actual = pedidosPorIp.get(ip);
  if (!actual || agora - actual.inicio > LIMITE_JANELA_MS) {
    pedidosPorIp.set(ip, { contagem: 1, inicio: agora });
    return false;
  }
  actual.contagem += 1;
  return actual.contagem > LIMITE_POR_IP;
}

function limparCabecalho(valor: string | null, max = 80): string | null {
  if (!valor) return null;
  let texto = valor.trim();
  if (!texto) return null;
  // O Vercel codifica alguns valores (ex.: cidades com acentos ou espaços).
  try {
    texto = decodeURIComponent(texto);
  } catch {
    // fica como veio
  }
  texto = texto.replace(/[\u0000-\u001f\u007f]+/g, " ").trim();
  return texto ? texto.slice(0, max) : null;
}

export async function POST(request: NextRequest) {
  try {
    const tamanho = Number(request.headers.get("content-length") ?? "0");
    if (Number.isFinite(tamanho) && tamanho > 4096) {
      return NextResponse.json({ ok: false, erro: "Pedido demasiado grande." }, { status: 413 });
    }

    const ua = request.headers.get("user-agent") ?? "";
    if (ehBot(ua)) {
      return NextResponse.json({ ok: true, ignorada: "bot" });
    }
    if ((request.headers.get("sec-purpose") ?? "").includes("prefetch")) {
      return NextResponse.json({ ok: true, ignorada: "prefetch" });
    }

    const ip =
      request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ||
      request.headers.get("x-real-ip") ||
      "desconhecido";
    if (excedeuLimite(ip)) {
      return NextResponse.json({ ok: false, erro: "Demasiados pedidos." }, { status: 429 });
    }

    let corpo: Record<string, unknown>;
    try {
      const json = await request.json();
      if (!json || typeof json !== "object") throw new Error("inválido");
      corpo = json as Record<string, unknown>;
    } catch {
      return NextResponse.json({ ok: false, erro: "JSON inválido." }, { status: 400 });
    }

    if (!uuidValido(corpo.visitante) || !uuidValido(corpo.sessao)) {
      return NextResponse.json({ ok: false, erro: "Identificadores inválidos." }, { status: 400 });
    }
    const caminho = sanitizarCaminho(corpo.caminho);
    if (!caminho) {
      return NextResponse.json({ ok: false, erro: "Caminho inválido." }, { status: 400 });
    }

    // Tráfego interno (gestão, colaboradores, lojas) não conta como visita
    // pública. Visitantes sem sessão seguem sem qualquer consulta extra.
    try {
      const perfil = await getProfile();
      if (perfil && PAPEIS_INTERNOS.has(perfil.role)) {
        return NextResponse.json({ ok: true, ignorada: "interno" });
      }
    } catch {
      // Sem sessão legível: trata como visitante normal.
    }

    const ecra = normalizarEcra(corpo.ecra);
    const referenciadorBruto =
      typeof corpo.referenciador === "string" && corpo.referenciador.trim()
        ? corpo.referenciador
        : request.headers.get("referer");
    const utm = typeof corpo.utm === "string" ? corpo.utm : null;
    const host = request.headers.get("host");
    const { origem, referenciador } = classificarOrigem(referenciadorBruto, utm, host);

    const pais = limparCabecalho(request.headers.get("x-vercel-ip-country"));
    const regiao = limparCabecalho(request.headers.get("x-vercel-ip-country-region"));
    const cidade = limparCabecalho(request.headers.get("x-vercel-ip-city"));

    const resultado = await registarVisita({
      visitante: corpo.visitante,
      sessao: corpo.sessao,
      caminho,
      ecra,
      referenciador,
      origem,
      dispositivo: detectarDispositivo(ua),
      navegador: detectarNavegador(ua),
      pais,
      regiao,
      cidade,
    });

    return NextResponse.json({
      ok: true,
      registada: resultado.registada,
      ...(resultado.pendente ? { pendente: true } : {}),
    });
  } catch {
    // A recolha nunca pode perturbar a navegação de quem visita o site.
    return NextResponse.json({ ok: true });
  }
}
