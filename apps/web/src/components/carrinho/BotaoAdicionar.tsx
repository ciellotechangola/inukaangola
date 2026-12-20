"use client";

import { useEffect, useRef, useState } from "react";
import { Check, Plus } from "lucide-react";
import { useCart } from "@/components/cart-context";

interface Props {
  productId: string;
  name: string;
  price: number;
  image?: string | null;
  /** `true` quando não há stock — o botão fica inactivo e diz «Esgotado». */
  esgotado?: boolean;
  quantidade?: number;
  /** `cartao` = botão compacto da grelha; `destaque` = botão grande da página. */
  variante?: "cartao" | "destaque";
  className?: string;
}

/**
 * BOTÃO DE ADICIONAR AO CARRINHO.
 *
 * Vive separado do cartão porque o cartão inteiro era um `<Link>`: um botão
 * dentro de um link não pode ser clicado sem abrir a página do produto. Aqui
 * fica fora do link, com estado próprio («Adicionado» durante 1,8 s) e o
 * aviso global do carrinho (`AvisoCarrinho`) trata do resto.
 */
export default function BotaoAdicionar({
  productId,
  name,
  price,
  image,
  esgotado = false,
  quantidade = 1,
  variante = "cartao",
  className = "",
}: Props) {
  const { add } = useCart();
  const [adicionado, setAdicionado] = useState(false);
  const timer = useRef<number | null>(null);

  useEffect(
    () => () => {
      if (timer.current) window.clearTimeout(timer.current);
    },
    []
  );

  function adicionar() {
    if (esgotado) return;
    add({ product_id: productId, name, price, image }, quantidade);
    setAdicionado(true);
    if (timer.current) window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => setAdicionado(false), 1800);
  }

  const base =
    "inline-flex w-full items-center justify-center gap-1.5 rounded-xl font-semibold transition focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#D4A017]/60 active:scale-[0.98]";
  const tamanho =
    variante === "destaque"
      ? "px-4 py-3 text-sm"
      : "px-2 py-2 text-[11px] leading-none sm:text-xs";
  const cor = esgotado
    ? "cursor-not-allowed border border-[#333] bg-transparent text-[#6F6F6F]"
    : adicionado
      ? "bg-[#14532D] text-[#86EFAC] ring-1 ring-inset ring-[#2F6B45]"
      : "bg-[#D4A017] text-[#111111] shadow-[0_10px_24px_-14px_rgba(212,160,23,0.9)] hover:bg-[#FFD76A]";

  return (
    <button
      type="button"
      onClick={adicionar}
      disabled={esgotado}
      aria-label={
        esgotado
          ? `${name} esgotado`
          : adicionado
            ? `${name} adicionado ao carrinho`
            : `Adicionar ${name} ao carrinho`
      }
      className={`${base} ${tamanho} ${cor} ${className}`}
    >
      <span aria-live="polite" className="inline-flex items-center justify-center gap-1.5">
        {esgotado ? (
          "Esgotado"
        ) : adicionado ? (
          <>
            <Check className="h-3.5 w-3.5 shrink-0" />
            Adicionado
          </>
        ) : (
          <>
            <Plus className="h-3.5 w-3.5 shrink-0" />
            Adicionar
          </>
        )}
      </span>
    </button>
  );
}
