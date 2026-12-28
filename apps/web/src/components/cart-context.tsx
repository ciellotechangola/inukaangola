"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";
import { simulacaoAtivaNoBrowser } from "@/lib/simulacao";
import { CHAVE_CARRINHO_SIMULACAO } from "@/lib/simulacao-store";

export interface CartItem {
  product_id: string;
  name: string;
  price: number;
  quantity: number;
  image?: string | null;
}

interface CartContextValue {
  items: CartItem[];
  count: number;
  total: number;
  ready: boolean;
  /** Último produto adicionado (para o aviso visual global). */
  lastAdded: { name: string; id: number } | null;
  add: (item: Omit<CartItem, "quantity">, quantity?: number) => void;
  remove: (productId: string) => void;
  setQuantity: (productId: string, quantity: number) => void;
  clear: () => void;
}

const CartContext = createContext<CartContextValue | null>(null);
const STORAGE_KEY = "inuka.cart.v1";

/**
 * Em modo de simulação o carrinho vive numa chave à parte: o gestor pode
 * encher o carrinho à vontade sem misturar com o carrinho real do dispositivo,
 * e ao terminar a simulação o carrinho fictício é apagado.
 */
function chaveDoCarrinho(): string {
  return simulacaoAtivaNoBrowser() ? CHAVE_CARRINHO_SIMULACAO : STORAGE_KEY;
}

export function CartProvider({ children }: { children: React.ReactNode }) {
  const [items, setItems] = useState<CartItem[]>([]);
  const [ready, setReady] = useState(false);
  const [lastAdded, setLastAdded] = useState<{ name: string; id: number } | null>(null);

  // Carrega do armazenamento local (funciona offline)
  useEffect(() => {
    try {
      const raw = localStorage.getItem(chaveDoCarrinho());
      // eslint-disable-next-line react-hooks/set-state-in-effect -- ler localStorage na montagem
      if (raw) setItems(JSON.parse(raw));
    } catch {
      // ignora dados corrompidos
    }
    setReady(true);
  }, []);

  // Persiste sempre que muda
  useEffect(() => {
    if (!ready) return;
    try {
      localStorage.setItem(chaveDoCarrinho(), JSON.stringify(items));
    } catch {
      // armazenamento cheio ou bloqueado
    }
  }, [items, ready]);

  const add = useCallback((item: Omit<CartItem, "quantity">, quantity = 1) => {
    setLastAdded((prev) => ({ name: item.name, id: (prev?.id ?? 0) + 1 }));
    setItems((prev) => {
      const existing = prev.find((i) => i.product_id === item.product_id);
      if (existing) {
        return prev.map((i) =>
          i.product_id === item.product_id
            ? { ...i, quantity: i.quantity + quantity }
            : i
        );
      }
      return [...prev, { ...item, quantity }];
    });
  }, []);

  const remove = useCallback((productId: string) => {
    setItems((prev) => prev.filter((i) => i.product_id !== productId));
  }, []);

  const setQuantity = useCallback((productId: string, quantity: number) => {
    setItems((prev) =>
      quantity <= 0
        ? prev.filter((i) => i.product_id !== productId)
        : prev.map((i) => (i.product_id === productId ? { ...i, quantity } : i))
    );
  }, []);

  const clear = useCallback(() => setItems([]), []);

  const value = useMemo<CartContextValue>(
    () => ({
      items,
      count: items.reduce((sum, i) => sum + i.quantity, 0),
      total: items.reduce((sum, i) => sum + i.price * i.quantity, 0),
      ready,
      lastAdded,
      add,
      remove,
      setQuantity,
      clear,
    }),
    [items, ready, lastAdded, add, remove, setQuantity, clear]
  );

  return <CartContext.Provider value={value}>{children}</CartContext.Provider>;
}

export function useCart() {
  const ctx = useContext(CartContext);
  if (!ctx) throw new Error("useCart deve ser usado dentro de CartProvider");
  return ctx;
}
