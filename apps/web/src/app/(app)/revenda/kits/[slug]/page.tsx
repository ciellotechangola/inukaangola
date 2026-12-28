import { notFound, redirect } from "next/navigation";
import { createClientServer } from "@/lib/supabase-server";
import { getProfile, getSimulacaoAtiva } from "@/lib/auth";
import { painelRevendaSimulado } from "@/lib/simulacao";
import { normalizarMinhaRevenda } from "@/lib/revenda";
import { normalizarKits } from "@/lib/kits-revenda";
import SelecaoKit from "./SelecaoKit";

export const dynamic = "force-dynamic";

/**
 * Selecção de um kit de revenda INUKA Business Partners 2027 (0060).
 *
 * O servidor só transporta o kit (sem custos internos) e o revendedor. As
 * referências são carregadas pela RPC `revenda_kit_selecionar` e podem ser
 * substituídas no browser, por outra da mesma categoria, com
 * `revenda_kit_referencias` — sem recarregar a página. Nada aqui reserva
 * stock: a reserva acontece no checkout.
 */
export default async function KitRevendaPage({
  params,
}: {
  params: Promise<{ slug: string }>;
}) {
  const { slug } = await params;

  const profile = await getProfile();
  if (!profile) redirect(`/login?redirect=/revenda/kits/${slug}`);
  if (profile.role === "manager") redirect("/gerente/kits");
  if (profile.role !== "reseller") redirect("/");

  const supabase = await createClientServer();
  const [{ data: kitsRaw }, { data: painelRaw }] = await Promise.all([
    supabase.rpc("revenda_kits_catalogo"),
    supabase.rpc("minha_revenda"),
  ]);

  const sim = await getSimulacaoAtiva();
  let painel = normalizarMinhaRevenda(painelRaw);
  if (!painel.revendedor && sim) painel = painelRevendaSimulado(profile);
  if (!painel.revendedor) redirect("/revendedor");

  const kit = normalizarKits(kitsRaw).find((k) => k.slug === slug);
  if (!kit) notFound();

  return (
    <main className="mx-auto max-w-5xl px-4 py-8 sm:py-10">
      <SelecaoKit
        kit={kit}
        revendedor={{
          id: painel.revendedor.id,
          nome: painel.revendedor.nome,
          activo: painel.revendedor.status === "activo",
        }}
      />
    </main>
  );
}
