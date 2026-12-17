"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { createClientBrowser } from "@/lib/supabase-browser";

/**
 * Actualiza uma página de servidor sempre que uma encomenda muda na base
 * (estado, pagamento, confirmação de recebimento…). É o complemento de
 * `SeguirEncomendas` para os ecrãs que só acompanham (colaborador) ou que
 * não têm estado local próprio: o gestor ou o cliente mudam noutro sítio e
 * o ecrã actualiza-se sozinho, sem recarregar.
 */
export default function AtualizarEmTempoReal({
  canal = "encomendas",
}: {
  canal?: string;
}) {
  const router = useRouter();

  useEffect(() => {
    const supabase = createClientBrowser();
    let timer: ReturnType<typeof setTimeout> | null = null;
    const agendar = () => {
      if (timer) clearTimeout(timer);
      timer = setTimeout(() => router.refresh(), 300);
    };
    const subscricao = supabase
      .channel(`${canal}-tempo-real`)
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "orders" },
        agendar
      )
      .subscribe();
    return () => {
      if (timer) clearTimeout(timer);
      void supabase.removeChannel(subscricao);
    };
  }, [canal, router]);

  return null;
}
