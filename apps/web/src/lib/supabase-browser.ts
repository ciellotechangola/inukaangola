import { createBrowserClient } from "@supabase/ssr";
import type { SupabaseClient } from "@supabase/supabase-js";
import { CABECALHO_SIMULACAO, lerSimulacaoNoBrowser } from "./simulacao";

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL || "https://placeholder.supabase.co";
const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY || "placeholder-anon-key";

/**
 * Cliente Supabase do browser.
 *
 * Em modo de simulação de perfil devolve um cliente embrulhado:
 *  - as **leituras** (`.select()`, RPCs de leitura, downloads) vão à base real,
 *    com o cabeçalho `x-inuka-simulacao` (a migração 0061 recusa qualquer
 *    escrita que traga esse cabeçalho — segunda barreira, além desta);
 *  - as **escritas** (`insert/update/upsert/delete`, RPCs de escrita, uploads)
 *    nunca saem do browser: devolvem uma resposta fictícia de sucesso, para a
 *    interface percorrer o fluxo inteiro sem alterar stock, vendas, dinheiro,
 *    comissões ou encomendas reais.
 */
export function createClientBrowser(): SupabaseClient {
  const sim = lerSimulacaoNoBrowser();
  if (!sim) return createBrowserClient(supabaseUrl, supabaseAnonKey);

  const real = createBrowserClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { [CABECALHO_SIMULACAO]: "1" } },
  });
  return envolverSimulacao(real);
}

/* ── Simulação: cliente embrulhado ───────────────────────────────────────── */

/** RPCs que só lêem — podem ir à base real durante a simulação. */
const RPC_LEITURA = new Set<string>([
  "ativo_provincia",
  "catalogo_revenda_gestao",
  "central_resumo",
  "colaborador_ficha",
  "colaborador_painel",
  "colaboradores_overview",
  "conteudo_comentarios",
  "conteudo_feed",
  "conteudo_reacoes",
  "dashboard_stats",
  "dados_pagamento_inuka",
  "dados_recebimento",
  "despesas_equipa",
  "despesas_resumo",
  "design_snapshot",
  "design_versions_list",
  "diagnostico_rls",
  "escalao_provincia",
  "escaloes_comissao",
  "formacao_curso",
  "formacao_cursos",
  "formacao_estatisticas",
  "gestao_kits_revenda",
  "gestores_para_colaborador",
  "historico_gestor_provincial",
  "impacto_eliminar_colaborador",
  "impacto_eliminar_produto",
  "levantamento_resumo",
  "levantamentos_equipa",
  "listar_metodos_pagamento",
  "loja_detalhe",
  "loja_publica",
  "lojas_gestao",
  "lojas_overview",
  "lojas_para_levantamento",
  "minha_loja",
  "minha_produtividade",
  "minha_revenda",
  "minhas_comissoes",
  "minhas_compras",
  "minhas_parcerias",
  "meu_revendedor",
  "meus_levantamentos",
  "meus_premios",
  "painel_financeiro",
  "pesquisar_colaboradores",
  "pode_ver_conteudo",
  "precos_efetivos",
  "premio_unidades_min",
  "premios_gestao",
  "produtividade_gestao",
  "promocoes_lista",
  "promocoes_vigentes",
  "province_overview",
  "rede_revendedores",
  "resumo_caixa_loja",
  "revenda_kit_selecionar",
  "revenda_kits_catalogo",
  "revendedor_catalogo",
  "revendedor_ficha",
  "saldo_colaborador",
  "saldos_equipa",
  "seller_stats",
  "solicitacoes_gestao",
  "stock_produtos",
  "stock_valor",
  "taxa_comissao",
  "taxa_comissao_de",
  "taxa_comissao_global",
  "vendas_gestao",
]);

/** RPCs cujo resultado é o id (texto) de uma conversa. */
const RPC_DEVOLVE_ID = new Set<string>([
  "get_or_create_direct_conversation",
  "abrir_conversa_pedido",
  "abrir_conversa_equipa",
  "abrir_conversa_encomenda",
]);

type Resposta = { data: unknown; error: null; status: number; statusText: string };

function uuidFicticio(): string {
  try {
    if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
      return crypto.randomUUID();
    }
  } catch {
    // fallback abaixo
  }
  return "00000000-0000-4000-8000-" + Math.random().toString(16).slice(2, 14).padEnd(12, "0");
}

function referenciaFicticia(prefixo: string): string {
  const ano = new Date().getFullYear();
  const n = String(Math.floor(100000 + Math.random() * 900000));
  return `SIM-${prefixo}-${ano}-${n}`;
}

/**
 * Construtor falso de escrita: aceita qualquer encadeamento (`.eq`, `.select`,
 * `.single`, …) e resolve sempre com sucesso. `single`/`maybeSingle` devolvem
 * a primeira linha em vez da lista.
 */
function construtorFicticio(resultado: () => Resposta): unknown {
  let single = false;
  const alvo = function () {
    /* objeto apenas para o Proxy */
  } as unknown as Record<PropertyKey, unknown>;

  const proxy: unknown = new Proxy(alvo, {
    get(_t, prop) {
      if (prop === "then") {
        return (onFulfilled?: (v: Resposta) => unknown, onRejected?: (e: unknown) => unknown) => {
          const r = resultado();
          const final = single
            ? { ...r, data: Array.isArray(r.data) ? (r.data[0] ?? null) : r.data }
            : r;
          return Promise.resolve(final).then(onFulfilled, onRejected);
        };
      }
      if (prop === "catch") return (f: (e: unknown) => unknown) => Promise.resolve(resultado()).catch(f);
      if (prop === "finally") return (f: () => void) => Promise.resolve(resultado()).finally(f);
      if (prop === "single" || prop === "maybeSingle") {
        return () => {
          single = true;
          return proxy;
        };
      }
      return () => proxy;
    },
  });
  return proxy;
}

function escritorFicticio(tabela: string, operacao: string, args: unknown[]): unknown {
  const payload = args[0];
  const idBase = uuidFicticio();
  const agora = new Date().toISOString();

  return construtorFicticio(() => {
    if (operacao === "insert" || operacao === "upsert") {
      const linhas = (Array.isArray(payload) ? payload : [payload]).map((linha, i) => {
        const obj = (typeof linha === "object" && linha ? linha : {}) as Record<string, unknown>;
        return {
          ...obj,
          id: obj.id ?? (i === 0 ? idBase : uuidFicticio()),
          created_at: obj.created_at ?? agora,
          simulado: true,
        };
      });
      return { data: linhas, error: null, status: 201, statusText: "Created" };
    }
    return { data: [], error: null, status: 204, statusText: "No Content" };
  });
}

function fromSimulado(real: SupabaseClient, tabela: string): unknown {
  const realBuilder = real.from(tabela) as unknown as Record<PropertyKey, unknown>;
  return new Proxy({} as Record<PropertyKey, unknown>, {
    get(_t, prop) {
      if (prop === "select") {
        const sel = realBuilder.select as (...a: unknown[]) => unknown;
        return (...args: unknown[]) => sel.apply(realBuilder, args);
      }
      if (prop === "insert" || prop === "upsert" || prop === "update" || prop === "delete") {
        return (...args: unknown[]) => escritorFicticio(tabela, String(prop), args);
      }
      const valor = realBuilder[prop];
      if (typeof valor === "function") {
        return (...args: unknown[]) => (valor as (...a: unknown[]) => unknown).apply(realBuilder, args);
      }
      return valor;
    },
  });
}

async function totalDeItens(
  real: SupabaseClient,
  itens: unknown
): Promise<number> {
  try {
    const linhas = Array.isArray(itens) ? (itens as { product_id?: string; quantity?: number }[]) : [];
    const ids = [...new Set(linhas.map((l) => l.product_id).filter((v): v is string => !!v))];
    if (ids.length === 0) return 0;
    const { data } = await real.from("products").select("id, official_price").in("id", ids);
    const precos = new Map<string, number>();
    for (const p of (data ?? []) as { id: string; official_price?: number | string | null }[]) {
      precos.set(p.id, Number(p.official_price ?? 0) || 0);
    }
    return linhas.reduce(
      (soma, l) => soma + (precos.get(l.product_id ?? "") ?? 0) * (Number(l.quantity) || 0),
      0
    );
  } catch {
    return 0;
  }
}

async function rpcSimulado(
  real: SupabaseClient,
  fn: string,
  args?: Record<string, unknown>
): Promise<Resposta> {
  const chamarReal = real.rpc as unknown as (
    nome: string,
    params?: Record<string, unknown>
  ) => Promise<{ data: unknown; error: unknown }>;

  if (RPC_LEITURA.has(fn)) {
    const { data, error } = await chamarReal.call(real, fn, args);
    if (!error) return { data, error: null, status: 200, statusText: "OK" };
    return { data: null, error: null, status: 200, statusText: "OK" };
  }

  if (fn === "contadores_nao_lidas") {
    return { data: { mensagens: 0, pedidos: 0 }, error: null, status: 200, statusText: "OK" };
  }
  if (RPC_DEVOLVE_ID.has(fn)) {
    return { data: uuidFicticio(), error: null, status: 200, statusText: "OK" };
  }
  if (fn === "registar_venda_loja" || fn === "register_sale" || fn === "register_sale_by_phone") {
    const total = await totalDeItens(real, args?.p_items);
    const id = uuidFicticio();
    return {
      data: {
        ok: true,
        simulado: true,
        sale_id: id,
        id,
        reference: referenciaFicticia("VND"),
        total,
        duplicated: false,
        estado: "pendente_validacao",
        customer_id: uuidFicticio(),
        customer_phone: args?.p_customer_phone ?? null,
        customer_name: args?.p_customer_name ?? null,
        conquistado: false,
        reservado: false,
      },
      error: null,
      status: 200,
      statusText: "OK",
    };
  }

  return {
    data: {
      ok: true,
      simulado: true,
      id: uuidFicticio(),
      reference: referenciaFicticia("REG"),
      total: 0,
      duplicated: false,
    },
    error: null,
    status: 200,
    statusText: "OK",
  };
}

function storageSimulado(real: SupabaseClient): unknown {
  const realStorage = real.storage as unknown as Record<PropertyKey, unknown>;
  return new Proxy({} as Record<PropertyKey, unknown>, {
    get(_t, prop) {
      if (prop !== "from") {
        const v = realStorage[prop as string];
        return typeof v === "function" ? (v as (...a: unknown[]) => unknown).bind(real.storage) : v;
      }
      return (bucket: string) =>
        new Proxy({} as Record<PropertyKey, unknown>, {
          get(_b, metodo) {
            if (metodo === "upload" || metodo === "update" || metodo === "remove" || metodo === "move" || metodo === "copy") {
              return async (...args: unknown[]) => {
                if (metodo === "remove") return { data: [], error: null };
                const caminho =
                  typeof args[0] === "string" ? args[0] : `simulacao/${uuidFicticio()}`;
                return {
                  data: { path: caminho, id: uuidFicticio(), fullPath: `${bucket}/${caminho}` },
                  error: null,
                };
              };
            }
            const realBucket = real.storage.from(bucket) as unknown as Record<PropertyKey, unknown>;
            const v = realBucket[metodo as string];
            return typeof v === "function"
              ? (...args: unknown[]) => (v as (...a: unknown[]) => unknown).apply(realBucket, args)
              : v;
          },
        });
    },
  });
}

function envolverSimulacao(real: SupabaseClient): SupabaseClient {
  return new Proxy(real, {
    get(target, prop) {
      if (prop === "from") return (tabela: string) => fromSimulado(target, tabela);
      if (prop === "rpc") {
        return (fn: string, args?: Record<string, unknown>) => rpcSimulado(target, fn, args);
      }
      if (prop === "storage") return storageSimulado(target);
      const valor = Reflect.get(target, prop, target);
      return typeof valor === "function" ? valor.bind(target) : valor;
    },
  }) as unknown as SupabaseClient;
}
