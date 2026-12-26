import {
  CHAVE_ECRA_FESTIVO,
  MODO_FESTIVO_PADRAO,
  normalizarModoFestivo,
  type ModoFestivo,
} from "@/lib/ecra-festivo";

/**
 * Leitura e escrita do ecrã festivo, do lado do servidor.
 *
 * Usa `fetch` directo ao PostgREST com a chave de serviço (tal como
 * `definicoes-server.ts`), e não o cliente de `next/headers`: este módulo é
 * importado pelo proxy (`src/proxy.ts`), onde `cookies()` não existe.
 *
 * A chave de serviço nunca sai daqui — o ficheiro só é importado no servidor.
 */

function configuracao(): { url: string; chave: string } | null {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const chave =
    process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SUPABASE_SECRET_KEY;
  if (!url || !chave) return null;
  return { url: url.replace(/\/$/, ""), chave };
}

export interface EstadoEcraFestivo {
  modo: ModoFestivo;
  atualizadoEm: string | null;
  atualizadoPor: string | null;
  /** Nome de quem alterou por último (quando o perfil ainda existe). */
  atualizadoPorNome: string | null;
}

/** Nome do perfil que gravou o modo; `null` se não existir ou a base falhar. */
async function nomeDoAutor(
  cfg: { url: string; chave: string },
  id: string | null
): Promise<string | null> {
  if (!id) return null;
  try {
    const resposta = await fetch(
      `${cfg.url}/rest/v1/profiles?id=eq.${encodeURIComponent(id)}&select=full_name`,
      {
        headers: { apikey: cfg.chave, Authorization: `Bearer ${cfg.chave}` },
        cache: "no-store",
      }
    );
    if (!resposta.ok) return null;
    const linhas = (await resposta.json()) as { full_name?: string | null }[];
    const nome = Array.isArray(linhas) ? linhas[0]?.full_name?.trim() : null;
    return nome || null;
  } catch {
    return null;
  }
}

/**
 * Lê a linha `ecra_festivo` de `platform_settings`. Nunca lança: se a base
 * não responder, devolve o modo indicado em `falha` (o proxy usa o último
 * valor conhecido; as páginas usam o padrão).
 */
export async function lerEcraFestivo(
  falha: ModoFestivo = MODO_FESTIVO_PADRAO,
  incluirAutor = false
): Promise<EstadoEcraFestivo> {
  const cfg = configuracao();
  if (!cfg) return { modo: falha, atualizadoEm: null, atualizadoPor: null, atualizadoPorNome: null };
  try {
    const resposta = await fetch(
      `${cfg.url}/rest/v1/platform_settings?key=eq.${CHAVE_ECRA_FESTIVO}&select=value,updated_at,updated_by`,
      {
        headers: { apikey: cfg.chave, Authorization: `Bearer ${cfg.chave}` },
        cache: "no-store",
      }
    );
    if (!resposta.ok) {
      return { modo: falha, atualizadoEm: null, atualizadoPor: null, atualizadoPorNome: null };
    }
    const linhas = (await resposta.json()) as {
      value?: unknown;
      updated_at?: string | null;
      updated_by?: string | null;
    }[];
    const linha = Array.isArray(linhas) ? linhas[0] : null;
    if (!linha) {
      return { modo: falha, atualizadoEm: null, atualizadoPor: null, atualizadoPorNome: null };
    }
    const autor = linha.updated_by ?? null;
    return {
      modo: normalizarModoFestivo(linha.value),
      atualizadoEm: linha.updated_at ?? null,
      atualizadoPor: autor,
      // Só o painel do gestor precisa do nome; o proxy e os ecrãs poupam a consulta.
      atualizadoPorNome: incluirAutor ? await nomeDoAutor(cfg, autor) : null,
    };
  } catch {
    return { modo: falha, atualizadoEm: null, atualizadoPor: null, atualizadoPorNome: null };
  }
}

/* ── Cache curta para o proxy ───────────────────────────────────────────────
 * O proxy corre em cada pedido do site. Sem cache seriam duas idas à base por
 * pedido (sessão + ecrã festivo). Com 1 segundo, mudar o modo no perfil do
 * gestor aparece em todos os visitantes quase de imediato e o tráfego normal
 * não paga a consulta extra em cada pedido.
 */
let cache: { modo: ModoFestivo; em: number } | null = null;
let ultimoConhecido: ModoFestivo | null = null;
const VALIDADE_MS = 1000;

export async function lerModoFestivoProxy(): Promise<ModoFestivo> {
  const agora = Date.now();
  if (cache && agora - cache.em < VALIDADE_MS) return cache.modo;
  const estado = await lerEcraFestivo(ultimoConhecido ?? MODO_FESTIVO_PADRAO);
  cache = { modo: estado.modo, em: Date.now() };
  ultimoConhecido = estado.modo;
  return estado.modo;
}

/** Grava o modo escolhido pelo Gestor Máximo. */
export async function gravarEcraFestivo(modo: ModoFestivo, porUserId: string): Promise<void> {
  const cfg = configuracao();
  if (!cfg) throw new Error("Base de dados não configurada (variáveis do Supabase em falta).");

  const resposta = await fetch(`${cfg.url}/rest/v1/platform_settings?on_conflict=key`, {
    method: "POST",
    headers: {
      apikey: cfg.chave,
      Authorization: `Bearer ${cfg.chave}`,
      "Content-Type": "application/json",
      Prefer: "resolution=merge-duplicates,return=minimal",
    },
    body: JSON.stringify({
      key: CHAVE_ECRA_FESTIVO,
      value: { modo },
      updated_by: porUserId,
      updated_at: new Date().toISOString(),
    }),
    cache: "no-store",
  });

  if (!resposta.ok) {
    const detalhe = await resposta.text().catch(() => "");
    throw new Error(`Não foi possível gravar o ecrã festivo (${resposta.status}): ${detalhe.slice(0, 200)}`);
  }

  // Este processo já sabe o modo novo; os restantes apanham-no em ≤ 4 s.
  cache = { modo, em: Date.now() };
  ultimoConhecido = modo;
}
