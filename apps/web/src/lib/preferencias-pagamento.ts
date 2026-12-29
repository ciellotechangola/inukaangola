/**
 * Preferências de pagamento e entrega escolhidas no perfil, guardadas só no
 * browser do titular da conta. Nunca são uma confirmação de pagamento nem de
 * entrega: servem apenas para o checkout e o cartão de pagamento recordarem
 * a escolha já feita, ligada ao `user_id` da conta.
 */

export interface PreferenciaPagamentoEntrega {
  conta: "revendedor" | "cliente";
  user_id: string;
  /** Método de `metodos_pagamento` escolhido no perfil. */
  metodo_pagamento_id: string | null;
  /** Modalidade escolhida; `null` = ainda não decidida. */
  modalidade: "pickup" | "delivery" | null;
  provincia_id: string;
  loja_id: string;
  destino: {
    provinciaId: string;
    municipio: string;
    bairro: string;
    rua: string;
    pontoReferencia: string;
  };
  guardado_em: string;
}

const CHAVE = "inuka_preferencias_pagamento_entrega_v1";

function lerTudo(): Record<string, PreferenciaPagamentoEntrega> {
  if (typeof window === "undefined") return {};
  try {
    const bruto = window.localStorage.getItem(CHAVE);
    if (!bruto) return {};
    const obj = JSON.parse(bruto) as unknown;
    return obj && typeof obj === "object" && !Array.isArray(obj)
      ? (obj as Record<string, PreferenciaPagamentoEntrega>)
      : {};
  } catch {
    return {};
  }
}

function chave(conta: "revendedor" | "cliente", userId: string): string {
  return `${conta}:${userId}`;
}

export function lerPreferenciaPagamento(
  conta: "revendedor" | "cliente",
  userId: string
): PreferenciaPagamentoEntrega | null {
  return lerTudo()[chave(conta, userId)] ?? null;
}

export function gravarPreferenciaPagamento(pref: PreferenciaPagamentoEntrega): void {
  if (typeof window === "undefined") return;
  const tudo = lerTudo();
  tudo[chave(pref.conta, pref.user_id)] = pref;
  try {
    window.localStorage.setItem(CHAVE, JSON.stringify(tudo));
  } catch {
    /* armazenamento indisponível: a preferência não bloqueia a compra */
  }
}

/** Só o id do método, para o cartão de pagamento pré-seleccionar a escolha. */
export function lerMetodoPreferido(
  conta: "revendedor" | "cliente",
  userId: string | null | undefined
): string | null {
  if (!userId) return null;
  return lerPreferenciaPagamento(conta, userId)?.metodo_pagamento_id ?? null;
}
