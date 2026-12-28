/**
 * KITS DE REVENDA INUKA BUSINESS PARTNERS 2027 (0060).
 *
 * O catálogo de kits vem da base (`revenda_kits_catalogo`), já sem custos
 * internos: o browser nunca recebe `custo_inukha` nem `lucro_inukha`. Os
 * valores oficiais (preço ao revendedor, venda final e lucro potencial) são
 * os mesmos que a RPC `place_order` usa para fechar a encomenda.
 *
 * A selecção de referências (`revenda_kit_selecionar`) é uma proposta: não
 * reserva stock. A reserva só acontece quando o revendedor confirma o kit no
 * checkout, pela mesma `place_order` das encomendas normais.
 */

export type CategoriaKit =
  | "creme"
  | "classic"
  | "exclusive"
  | "signature"
  | "oleo_capilar"
  | "oleo_estrias"
  | "miniaturas";

export interface ComponenteKit {
  categoria: CategoriaKit;
  rotulo: string;
  rotulo_plural: string;
  quantidade: number;
}

export interface KitRevenda {
  id: string;
  slug: string;
  ordem: number;
  nome: string;
  nivel: string;
  total_unidades: number;
  /** O que o revendedor paga à INUKA pelo kit. */
  preco_revendedor: number;
  /** Valor potencial de venda ao cliente final (preços oficiais). */
  venda_final: number;
  lucro_revendedor: number;
  margem_revendedor_pct: number;
  componentes: ComponenteKit[];
  imagens: string[];
  stock_ok: boolean;
}

export interface ItemKitSelecionado {
  product_id: string;
  nome: string;
  sku: string | null;
  categoria: string | null;
  categoria_kit: CategoriaKit;
  categoria_rotulo: string;
  categoria_rotulo_plural: string;
  quantidade: number;
  stock_disponivel: number;
  imagem: string | null;
}

export interface FaltaKit {
  categoria: CategoriaKit;
  rotulo: string;
  rotulo_plural: string;
  quantidade_pedida: number;
  quantidade_disponivel: number;
  em_falta: number;
}

export interface SelecaoKit {
  ok: boolean;
  kit_id: string;
  kit_slug: string;
  kit_nome: string;
  kit_nivel: string;
  total_unidades: number;
  preco_revendedor: number;
  venda_final: number;
  lucro_revendedor: number;
  itens: ItemKitSelecionado[];
  faltas: FaltaKit[];
}

/** O kit já escolhido, à espera de ser confirmado no checkout. */
export interface KitPendente {
  kit_id: string;
  kit_slug: string;
  kit_nome: string;
  kit_nivel: string;
  total_unidades: number;
  preco_revendedor: number;
  venda_final: number;
  lucro_revendedor: number;
  itens: ItemKitSelecionado[];
}

/** Referência real que pode substituir outra dentro da mesma categoria do kit. */
export interface ReferenciaKit {
  product_id: string;
  nome: string;
  sku: string | null;
  categoria: string | null;
  categoria_kit: CategoriaKit;
  imagem: string | null;
  /** Unidades disponíveis (stock nacional menos reservado). */
  stock: number;
  preco_loja: number;
  preco_revenda: number;
}

/** `revenda_kit_referencias(p_kit_id, p_categoria)` → referências disponíveis. */
export interface ReferenciasKit {
  ok: boolean;
  kit_id: string;
  kit_slug: string;
  categoria: CategoriaKit;
  rotulo: string;
  rotulo_plural: string;
  quantidade: number;
  itens: ReferenciaKit[];
}

/** Rótulo curto de cada categoria do kit (para listas de itens de encomenda). */
export const ROTULO_CATEGORIA_KIT: Record<CategoriaKit, string> = {
  creme: "Creme",
  classic: "Perfume Classic",
  exclusive: "Perfume Exclusive",
  signature: "Perfume Signature",
  oleo_capilar: "Óleo capilar",
  oleo_estrias: "Óleo de estrias",
  miniaturas: "Miniatura",
};

/** Texto obrigatório antes de confirmar o kit. */
export const NOTA_LUCRO_POTENCIAL =
  "O lucro apresentado é potencial e depende da venda de todas as unidades aos preços oficiais recomendados pela INUKA Angola.";

function numero(valor: unknown): number {
  const n = Number(valor);
  return Number.isFinite(n) ? n : 0;
}

function texto(valor: unknown): string | null {
  return typeof valor === "string" && valor.trim() !== "" ? valor : null;
}

function normalizarComponente(bruto: unknown): ComponenteKit {
  const c = (bruto ?? {}) as Record<string, unknown>;
  return {
    categoria: String(c.categoria ?? "creme") as CategoriaKit,
    rotulo: String(c.rotulo ?? ""),
    rotulo_plural: String(c.rotulo_plural ?? c.rotulo ?? ""),
    quantidade: numero(c.quantidade),
  };
}

function normalizarItem(bruto: unknown): ItemKitSelecionado {
  const i = (bruto ?? {}) as Record<string, unknown>;
  return {
    product_id: String(i.product_id ?? ""),
    nome: String(i.nome ?? ""),
    sku: texto(i.sku),
    categoria: texto(i.categoria),
    categoria_kit: String(i.categoria_kit ?? "creme") as CategoriaKit,
    categoria_rotulo: String(i.categoria_rotulo ?? ""),
    categoria_rotulo_plural: String(i.categoria_rotulo_plural ?? i.categoria_rotulo ?? ""),
    quantidade: numero(i.quantidade),
    stock_disponivel: numero(i.stock_disponivel),
    imagem: texto(i.imagem),
  };
}

/** `revenda_kits_catalogo()` → lista pela ordem oficial (1 a 5). */
export function normalizarKits(bruto: unknown): KitRevenda[] {
  if (!Array.isArray(bruto)) return [];
  return (bruto as unknown[])
    .map((linha) => {
      const k = (linha ?? {}) as Record<string, unknown>;
      return {
        id: String(k.id ?? ""),
        slug: String(k.slug ?? ""),
        ordem: numero(k.ordem),
        nome: String(k.nome ?? ""),
        nivel: String(k.nivel ?? ""),
        total_unidades: numero(k.total_unidades),
        preco_revendedor: numero(k.preco_revendedor),
        venda_final: numero(k.venda_final),
        lucro_revendedor: numero(k.lucro_revendedor),
        margem_revendedor_pct: numero(k.margem_revendedor_pct),
        componentes: Array.isArray(k.componentes)
          ? (k.componentes as unknown[]).map(normalizarComponente)
          : [],
        imagens: Array.isArray(k.imagens)
          ? (k.imagens as unknown[]).map(texto).filter((u): u is string => !!u)
          : [],
        stock_ok: k.stock_ok === true,
      };
    })
    .filter((k) => k.id !== "" && k.slug !== "")
    .sort((a, b) => a.ordem - b.ordem);
}

/** `revenda_kit_selecionar(p_kit_id)` → proposta de referências (ou faltas). */
export function normalizarSelecaoKit(bruto: unknown): SelecaoKit | null {
  if (!bruto || typeof bruto !== "object") return null;
  const s = bruto as Record<string, unknown>;
  if (!s.kit_id) return null;
  return {
    ok: s.ok === true,
    kit_id: String(s.kit_id),
    kit_slug: String(s.kit_slug ?? ""),
    kit_nome: String(s.kit_nome ?? ""),
    kit_nivel: String(s.kit_nivel ?? ""),
    total_unidades: numero(s.total_unidades),
    preco_revendedor: numero(s.preco_revendedor),
    venda_final: numero(s.venda_final),
    lucro_revendedor: numero(s.lucro_revendedor),
    itens: Array.isArray(s.itens) ? (s.itens as unknown[]).map(normalizarItem) : [],
    faltas: Array.isArray(s.faltas)
      ? (s.faltas as unknown[]).map((f) => {
          const x = (f ?? {}) as Record<string, unknown>;
          return {
            categoria: String(x.categoria ?? "") as CategoriaKit,
            rotulo: String(x.rotulo ?? ""),
            rotulo_plural: String(x.rotulo_plural ?? x.rotulo ?? ""),
            quantidade_pedida: numero(x.quantidade_pedida),
            quantidade_disponivel: numero(x.quantidade_disponivel),
            em_falta: numero(x.em_falta),
          };
        })
      : [],
  };
}

/** Normaliza a resposta de `revenda_kit_referencias`. */
export function normalizarReferenciasKit(bruto: unknown): ReferenciasKit | null {
  if (!bruto || typeof bruto !== "object") return null;
  const r = bruto as Record<string, unknown>;
  if (!r.kit_id || !r.categoria) return null;
  return {
    ok: r.ok === true,
    kit_id: String(r.kit_id),
    kit_slug: String(r.kit_slug ?? ""),
    categoria: String(r.categoria) as CategoriaKit,
    rotulo: String(r.rotulo ?? ""),
    rotulo_plural: String(r.rotulo_plural ?? r.rotulo ?? ""),
    quantidade: numero(r.quantidade),
    itens: Array.isArray(r.itens)
      ? (r.itens as unknown[])
          .map((linha) => {
            const x = (linha ?? {}) as Record<string, unknown>;
            return {
              product_id: String(x.product_id ?? ""),
              nome: String(x.nome ?? ""),
              sku: texto(x.sku),
              categoria: texto(x.categoria),
              categoria_kit: String(x.categoria_kit ?? r.categoria) as CategoriaKit,
              imagem: texto(x.imagem),
              stock: numero(x.stock),
              preco_loja: numero(x.preco_loja),
              preco_revenda: numero(x.preco_revenda),
            };
          })
          .filter((i) => i.product_id !== "")
      : [],
  };
}

export function selecaoParaPendente(s: SelecaoKit): KitPendente {
  return {
    kit_id: s.kit_id,
    kit_slug: s.kit_slug,
    kit_nome: s.kit_nome,
    kit_nivel: s.kit_nivel,
    total_unidades: s.total_unidades,
    preco_revendedor: s.preco_revendedor,
    venda_final: s.venda_final,
    lucro_revendedor: s.lucro_revendedor,
    itens: s.itens,
  };
}

/* ---------------------------------------------------------------------------
 * GESTÃO DOS KITS (só gerente — inclui custos e margens internas)
 * ------------------------------------------------------------------------- */

export interface MontagemKit {
  categoria: CategoriaKit;
  rotulo: string;
  rotulo_plural: string;
  necessario_por_kit: number;
  stock_disponivel: number;
  referencias_disponiveis: number;
  kits_possiveis: number;
}

export interface ItemEncomendaKit {
  nome: string;
  sku: string | null;
  quantidade: number;
  total_price: number;
  categoria_kit: CategoriaKit | null;
  categoria_rotulo: string | null;
}

export interface EncomendaKit {
  order_id: string;
  reference: string;
  tracking_code: string | null;
  status: string;
  total_amount: number;
  created_at: string;
  revendedor: string | null;
  itens: ItemEncomendaKit[];
}

export interface KitGestao {
  id: string;
  slug: string;
  ordem: number;
  nome: string;
  nivel: string;
  total_unidades: number;
  custo_inukha: number;
  preco_revendedor: number;
  venda_final: number;
  lucro_inukha: number;
  lucro_revendedor: number;
  margem_inukha_pct: number;
  margem_revendedor_pct: number;
  ativo: boolean;
  componentes: ComponenteKit[];
  imagens: string[];
  montagem: MontagemKit[];
  kits_montaveis: number;
  vendidos: number;
  encomendas: EncomendaKit[];
}

export interface GestaoKits {
  kits: KitGestao[];
  totais: { kits: number; vendidos: number; valor_vendido: number };
}

/** `gestao_kits_revenda()` → visão completa para a gestão. */
export function normalizarGestaoKits(bruto: unknown): GestaoKits {
  const g = (bruto ?? {}) as Record<string, unknown>;
  const totais = (g.totais ?? {}) as Record<string, unknown>;
  const kits = Array.isArray(g.kits) ? (g.kits as unknown[]) : [];
  return {
    kits: kits
      .map((linha) => {
        const k = (linha ?? {}) as Record<string, unknown>;
        return {
          id: String(k.id ?? ""),
          slug: String(k.slug ?? ""),
          ordem: numero(k.ordem),
          nome: String(k.nome ?? ""),
          nivel: String(k.nivel ?? ""),
          total_unidades: numero(k.total_unidades),
          custo_inukha: numero(k.custo_inukha),
          preco_revendedor: numero(k.preco_revendedor),
          venda_final: numero(k.venda_final),
          lucro_inukha: numero(k.lucro_inukha),
          lucro_revendedor: numero(k.lucro_revendedor),
          margem_inukha_pct: numero(k.margem_inukha_pct),
          margem_revendedor_pct: numero(k.margem_revendedor_pct),
          ativo: k.ativo === true,
          componentes: Array.isArray(k.componentes)
            ? (k.componentes as unknown[]).map(normalizarComponente)
            : [],
          imagens: Array.isArray(k.imagens)
            ? (k.imagens as unknown[]).map(texto).filter((u): u is string => !!u)
            : [],
          montagem: Array.isArray(k.montagem)
            ? (k.montagem as unknown[]).map((m) => {
                const x = (m ?? {}) as Record<string, unknown>;
                return {
                  categoria: String(x.categoria ?? "") as CategoriaKit,
                  rotulo: String(x.rotulo ?? ""),
                  rotulo_plural: String(x.rotulo_plural ?? x.rotulo ?? ""),
                  necessario_por_kit: numero(x.necessario_por_kit),
                  stock_disponivel: numero(x.stock_disponivel),
                  referencias_disponiveis: numero(x.referencias_disponiveis),
                  kits_possiveis: numero(x.kits_possiveis),
                };
              })
            : [],
          kits_montaveis: numero(k.kits_montaveis),
          vendidos: numero(k.vendidos),
          encomendas: Array.isArray(k.encomendas)
            ? (k.encomendas as unknown[]).map((e) => {
                const x = (e ?? {}) as Record<string, unknown>;
                return {
                  order_id: String(x.order_id ?? ""),
                  reference: String(x.reference ?? ""),
                  tracking_code: texto(x.tracking_code),
                  status: String(x.status ?? ""),
                  total_amount: numero(x.total_amount),
                  created_at: String(x.created_at ?? ""),
                  revendedor: texto(x.revendedor),
                  itens: Array.isArray(x.itens)
                    ? (x.itens as unknown[]).map((i) => {
                        const y = (i ?? {}) as Record<string, unknown>;
                        return {
                          nome: String(y.nome ?? ""),
                          sku: texto(y.sku),
                          quantidade: numero(y.quantidade),
                          total_price: numero(y.total_price),
                          categoria_kit: texto(y.categoria_kit) as CategoriaKit | null,
                          categoria_rotulo: texto(y.categoria_rotulo),
                        };
                      })
                    : [],
                };
              })
            : [],
        };
      })
      .filter((k) => k.id !== "")
      .sort((a, b) => a.ordem - b.ordem),
    totais: {
      kits: numero(totais.kits),
      vendidos: numero(totais.vendidos),
      valor_vendido: numero(totais.valor_vendido),
    },
  };
}

/* ---------------------------------------------------------------------------
 * O kit escolhido viaja do ecrã de selecção para o checkout no dispositivo
 * (`localStorage`), por conta de revendedor — tal como o carrinho. O preço
 * continua a ser relido e congelado pela base ao criar a encomenda.
 * ------------------------------------------------------------------------- */

const CHAVE_KIT = "inuka:revenda:kit-pendente-v1";

function chaveKit(revendedorId: string): string {
  return `${CHAVE_KIT}:${revendedorId}`;
}

export function lerKitPendente(revendedorId: string): KitPendente | null {
  if (typeof window === "undefined" || !revendedorId) return null;
  try {
    const bruto = window.localStorage.getItem(chaveKit(revendedorId));
    if (!bruto) return null;
    const lido = JSON.parse(bruto) as Record<string, unknown>;
    if (!lido || typeof lido !== "object" || !lido.kit_id || !Array.isArray(lido.itens)) {
      return null;
    }
    return {
      kit_id: String(lido.kit_id),
      kit_slug: String(lido.kit_slug ?? ""),
      kit_nome: String(lido.kit_nome ?? ""),
      kit_nivel: String(lido.kit_nivel ?? ""),
      total_unidades: numero(lido.total_unidades),
      preco_revendedor: numero(lido.preco_revendedor),
      venda_final: numero(lido.venda_final),
      lucro_revendedor: numero(lido.lucro_revendedor),
      itens: (lido.itens as unknown[]).map(normalizarItem).filter((i) => i.product_id && i.quantidade > 0),
    };
  } catch {
    return null;
  }
}

export function gravarKitPendente(revendedorId: string, kit: KitPendente): void {
  if (typeof window === "undefined" || !revendedorId) return;
  try {
    window.localStorage.setItem(chaveKit(revendedorId), JSON.stringify(kit));
  } catch {
    // Sem armazenamento o checkout mostra «nenhum kit seleccionado».
  }
}

export function limparKitPendente(revendedorId: string): void {
  if (typeof window === "undefined" || !revendedorId) return;
  try {
    window.localStorage.removeItem(chaveKit(revendedorId));
  } catch {
    // Nada a limpar.
  }
}
