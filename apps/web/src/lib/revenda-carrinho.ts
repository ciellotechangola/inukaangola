/**
 * Carrinho de revenda partilhado entre o catálogo e o checkout.
 *
 * O carrinho de cliente vive em `cart-context.tsx` porque os preços vêm da
 * loja. O revendedor compra à tabela oficial (`preços_revenda`), por isso a
 * quantidade escolhida no catálogo tem de viajar para o checkout sem deixar
 * de ser preço de grosso. Guarda-se só `product_id → quantidade`: o preço é
 * sempre relido da base no checkout e congelado pela RPC ao criar a encomenda.
 */

const CHAVE = "inuka:revenda:carrinho-v1";

/** Um carrinho por conta de revendedor, para duas contas no mesmo dispositivo. */
function chave(revendedorId: string): string {
  return `${CHAVE}:${revendedorId}`;
}

export type CarrinhoRevenda = Record<string, number>;

export function lerCarrinhoRevenda(revendedorId: string): CarrinhoRevenda {
  if (typeof window === "undefined" || !revendedorId) return {};
  try {
    const bruto = window.localStorage.getItem(chave(revendedorId));
    if (!bruto) return {};
    const lido = JSON.parse(bruto) as Record<string, unknown>;
    const limpo: CarrinhoRevenda = {};
    for (const [id, valor] of Object.entries(lido)) {
      const n = Number(valor);
      if (Number.isFinite(n) && n > 0) limpo[id] = Math.max(1, Math.round(n));
    }
    return limpo;
  } catch {
    return {};
  }
}

export function gravarCarrinhoRevenda(revendedorId: string, carrinho: CarrinhoRevenda): void {
  if (typeof window === "undefined" || !revendedorId) return;
  try {
    window.localStorage.setItem(chave(revendedorId), JSON.stringify(carrinho));
  } catch {
    // Armazenamento é comodidade: o checkout continua a funcionar na sessão.
  }
}

export function limparCarrinhoRevenda(revendedorId: string): void {
  gravarCarrinhoRevenda(revendedorId, {});
}
