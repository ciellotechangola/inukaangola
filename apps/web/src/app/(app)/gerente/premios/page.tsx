import { redirect } from "next/navigation";
import Link from "next/link";
import { getProfile } from "@/lib/auth";
import { createClientServer } from "@/lib/supabase-server";
import GestaoPremios, {
  type ColaboradorPremiavel,
} from "@/components/premios/GestaoPremios";

export const dynamic = "force-dynamic";

/**
 * Gestão dos prémios mensais.
 *
 * A lista de colaboradores vem de `pesquisar_colaboradores` — a mesma que a
 * página de colaboradores usa, já limitada à província de quem gere. A regra
 * de quem pode premiar quem não se repete aqui: `atribuir_premio` recusa na
 * mesma se a pessoa estiver fora do âmbito.
 */
export default async function ManagerPrizesPage({
  searchParams,
}: {
  searchParams: Promise<{ seller?: string }>;
}) {
  const profile = await getProfile();
  if (!profile || profile.role !== "manager") redirect("/");

  const { seller } = await searchParams;

  const supabase = await createClientServer();
  const { data } = await supabase.rpc("pesquisar_colaboradores");

  const colaboradores: ColaboradorPremiavel[] = (
    (data ?? []) as {
      id: string;
      nome: string;
      referencia: string | null;
      provincia: string | null;
      is_active: boolean;
    }[]
  )
    .filter((c) => c.is_active !== false)
    .map((c) => ({
      id: c.id,
      nome: c.nome,
      referencia: c.referencia,
      provincia: c.provincia,
    }));

  return (
    <main className="mx-auto max-w-6xl px-4 py-10">
      <Link
        href="/gerente"
        className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]"
      >
        ← Painel de gestão
      </Link>

      <GestaoPremios colaboradores={colaboradores} inicialSeller={seller ?? null} />
    </main>
  );
}
