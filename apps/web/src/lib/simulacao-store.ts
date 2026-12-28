/**
 * Encomendas fictícias da simulação de perfis.
 *
 * Vivem só no dispositivo (localStorage) — nunca tocam na base. É o que
 * permite ao gestor testar o checkout, ver a encomenda na lista «As minhas
 * encomendas» e apagá-la ao terminar a simulação.
 */

const CHAVE = "inuka:simulacao:encomendas-v1";
const MAXIMO = 50;

/** Carrinho fictício: separado do carrinho real do dispositivo. */
export const CHAVE_CARRINHO_SIMULACAO = "inuka.simulacao.cart.v1";

export interface ItemEncomendaSimulada {
  product_id: string;
  nome: string;
  sku?: string | null;
  quantity: number;
  unit_price: number;
  total_price: number;
  kit_categoria?: string | null;
}

export interface EncomendaSimulada {
  id: string;
  reference: string;
  tracking_code: string;
  created_at: string;
  total: number;
  delivery_fee: number;
  delivery_method: "pickup" | "delivery";
  tipo_conta: "cliente" | "revendedor";
  status: string;
  financial_status: string;
  pickup_store_nome?: string | null;
  kit_nome?: string | null;
  kit_slug?: string | null;
  delivery_municipio?: string | null;
  delivery_bairro?: string | null;
  delivery_rua?: string | null;
  items: ItemEncomendaSimulada[];
}

function uuid(): string {
  try {
    if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
      return crypto.randomUUID();
    }
  } catch {
    // segue para o fallback
  }
  return "sim-" + Math.random().toString(36).slice(2) + Date.now().toString(36);
}

export function referenciaSimulada(): { reference: string; tracking: string; id: string } {
  const ano = new Date().getFullYear();
  const n = String(Math.floor(100000 + Math.random() * 900000));
  return { id: uuid(), reference: `SIM-${ano}-${n}`, tracking: `SIM-INK-${ano}-${n}` };
}

export function lerEncomendasSimuladas(): EncomendaSimulada[] {
  if (typeof window === "undefined") return [];
  try {
    const bruto = window.localStorage.getItem(CHAVE);
    if (!bruto) return [];
    const lista = JSON.parse(bruto) as unknown;
    return Array.isArray(lista) ? (lista as EncomendaSimulada[]) : [];
  } catch {
    return [];
  }
}

export function gravarEncomendaSimulada(encomenda: EncomendaSimulada): void {
  if (typeof window === "undefined") return;
  try {
    const lista = [encomenda, ...lerEncomendasSimuladas()].slice(0, MAXIMO);
    window.localStorage.setItem(CHAVE, JSON.stringify(lista));
    window.dispatchEvent(new Event("inuka:simulacao:encomendas"));
  } catch {
    // sem armazenamento: a encomenda continua visível no ecrã de sucesso
  }
}

export function limparEncomendasSimuladas(): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.removeItem(CHAVE);
    window.dispatchEvent(new Event("inuka:simulacao:encomendas"));
  } catch {
    // nada a fazer
  }
}

export function limparCarrinhoSimulado(): void {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.removeItem(CHAVE_CARRINHO_SIMULACAO);
  } catch {
    // nada a fazer
  }
}

/** Apaga tudo o que a simulação guardou no dispositivo. */
export function limparDadosSimulados(): void {
  limparEncomendasSimuladas();
  limparCarrinhoSimulado();
}
