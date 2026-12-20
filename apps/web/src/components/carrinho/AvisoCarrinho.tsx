"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { CheckCircle2, ShoppingBag } from "lucide-react";
import { useCart } from "@/components/cart-context";

/**
 * Aviso global de «adicionado ao carrinho».
 *
 * Qualquer botão de adicionar (cartão do catálogo, página do produto,
 * «Comprar novamente», catálogo de revenda) chama `add()` do `CartProvider`,
 * que regista `lastAdded`. Este aviso aparece em baixo com o nome do produto
 * e um atalho para o carrinho, e desaparece sozinho ao fim de 3,2 s.
 *
 * `pointer-events-none` no contentor: enquanto está visível não tapa nem
 * rouba o toque a nenhum botão que fique por baixo — só o próprio atalho
 * «Ver carrinho» é clicável.
 */
export default function AvisoCarrinho() {
  const { lastAdded, count } = useCart();
  const [visivel, setVisivel] = useState(false);

  useEffect(() => {
    if (!lastAdded) return;
    setVisivel(true);
    const t = window.setTimeout(() => setVisivel(false), 3200);
    return () => window.clearTimeout(t);
  }, [lastAdded]);

  return (
    <div
      aria-live="polite"
      aria-atomic="true"
      className="pointer-events-none fixed inset-x-0 bottom-0 z-[60] flex justify-center px-4 pb-[max(0.9rem,env(safe-area-inset-bottom))]"
    >
      {visivel && lastAdded && (
        <div className="fade-in pointer-events-auto flex w-full max-w-sm items-center gap-2.5 rounded-2xl border border-[#D4A017]/45 bg-[#171717] p-2.5 pr-2 shadow-[0_22px_50px_-14px_rgba(0,0,0,0.95)]">
          <span className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-[#D4A017]/15 text-[#D4A017]">
            <CheckCircle2 className="h-5 w-5" />
          </span>
          <div className="min-w-0 flex-1">
            <p className="text-[10px] font-semibold uppercase tracking-[0.12em] text-[#D4A017]">
              Adicionado ao carrinho
            </p>
            <p className="truncate text-xs text-[#E5E5E5]">{lastAdded.name}</p>
          </div>
          <Link
            href="/carrinho"
            onClick={() => setVisivel(false)}
            className="inline-flex shrink-0 items-center gap-1.5 rounded-xl bg-[#D4A017] px-3 py-2 text-[11px] font-semibold text-[#111111] transition hover:bg-[#FFD76A]"
          >
            <ShoppingBag className="h-3.5 w-3.5" />
            Ver{count > 0 ? ` (${count})` : ""}
          </Link>
        </div>
      )}
    </div>
  );
}
