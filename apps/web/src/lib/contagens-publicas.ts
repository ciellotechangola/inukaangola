/**
 * Contadores públicos da página inicial (produtos disponíveis e clientes).
 *
 * Lidos da base de dados a cada pedido — nunca fixos no código. A contagem de
 * clientes usa a chave de serviço porque `profiles` está protegida por RLS e
 * um visitante anónimo não consegue contar as contas; a chave nunca sai do
 * servidor (este módulo só é importado em componentes de servidor).
 *
 * Devolve `null` quando a base não responde ou faltam variáveis: a página
 * mostra o que tiver, em vez de inventar um número.
 */

function configuracao(): { url: string; chave: string } | null {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const chave =
    process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SUPABASE_SECRET_KEY;
  if (!url || !chave) return null;
  return { url: url.replace(/\/$/, ""), chave };
}

export interface ContagensPublicas {
  /** Produtos activos no catálogo. */
  produtos: number | null;
  /** Contas de cliente registadas (`profiles.role = 'customer'`). */
  clientes: number | null;
}

async function contar(
  cfg: { url: string; chave: string },
  caminho: string
): Promise<number | null> {
  try {
    const resposta = await fetch(`${cfg.url}/rest/v1/${caminho}`, {
      headers: {
        apikey: cfg.chave,
        Authorization: `Bearer ${cfg.chave}`,
        Prefer: "count=exact",
        Range: "0-0",
      },
      cache: "no-store",
    });
    if (!resposta.ok) return null;
    // PostgREST devolve `Content-Range: 0-0/182` — o total está depois da barra.
    const total = resposta.headers.get("content-range")?.split("/")[1];
    const n = Number(total);
    return Number.isFinite(n) ? n : null;
  } catch {
    return null;
  }
}

export async function contagensPublicas(): Promise<ContagensPublicas> {
  const cfg = configuracao();
  if (!cfg) return { produtos: null, clientes: null };

  const [produtos, clientes] = await Promise.all([
    contar(cfg, "products?select=id&is_active=eq.true"),
    contar(cfg, "profiles?select=id&role=eq.customer"),
  ]);

  return { produtos, clientes };
}
