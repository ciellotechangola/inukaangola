"use client";

import { useEffect, useRef, useState } from "react";
import { Check, Copy } from "lucide-react";

/**
 * Copia para a área de transferência com confirmação visual.
 *
 * Usa a API moderna quando existe e, se o browser a negar (contexto sem
 * HTTPS, permissões restritas, webview antigo), cai para o método clássico
 * com um `<textarea>` temporário — o número fica sempre copiado. Só depois de
 * a cópia correr bem é que o botão passa a verde «Copiado» (1,8 s).
 *
 * Partilhado pelo cartão de pagamento e pela escolha de pagamento/entrega do
 * perfil revendedor: mesma cópia, mesma confirmação, sem duplicar lógica.
 */
export async function copiarTexto(valor: string): Promise<boolean> {
  const limpo = valor.replace(/\s/g, "");
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(limpo);
      return true;
    }
  } catch {
    /* tenta o método clássico abaixo */
  }
  try {
    const area = document.createElement("textarea");
    area.value = limpo;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.top = "0";
    area.style.left = "0";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.focus();
    area.select();
    area.setSelectionRange(0, limpo.length);
    const ok = document.execCommand("copy");
    document.body.removeChild(area);
    return ok;
  } catch {
    return false;
  }
}

export function Copiar({ valor, rotulo }: { valor: string; rotulo: string }) {
  const [copiado, setCopiado] = useState(false);
  const [falhou, setFalhou] = useState(false);
  const timer = useRef<number | null>(null);

  useEffect(
    () => () => {
      if (timer.current) window.clearTimeout(timer.current);
    },
    []
  );

  async function copiar() {
    setFalhou(false);
    const ok = await copiarTexto(valor);
    if (ok) {
      setCopiado(true);
      if (timer.current) window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setCopiado(false), 1800);
    } else {
      setFalhou(true);
      if (timer.current) window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setFalhou(false), 2400);
    }
  }

  return (
    <button
      type="button"
      onClick={copiar}
      className={`inline-flex min-h-9 shrink-0 items-center gap-1.5 rounded-lg border px-2.5 py-1.5 text-[11px] font-medium transition ${
        copiado
          ? "border-[#2F6B45] bg-[#0F2A18] text-[#86EFAC]"
          : falhou
            ? "border-[#7A5A20] bg-[#201A0C] text-[#FBBF24]"
            : "border-[#3A3A3A] text-[#C9C9C9] hover:border-[#D4A017] hover:text-[#D4A017]"
      }`}
      aria-label={`Copiar ${rotulo}`}
    >
      <span aria-live="polite" className="inline-flex items-center gap-1.5">
        {copiado ? (
          <>
            <Check className="h-3.5 w-3.5" />
            Copiado
          </>
        ) : falhou ? (
          "Copie manualmente"
        ) : (
          <>
            <Copy className="h-3.5 w-3.5" />
            Copiar
          </>
        )}
      </span>
    </button>
  );
}
