import { redirect } from "next/navigation";
import { createClientServer } from "@/lib/supabase-server";
import { getProfile } from "@/lib/auth";
import { normalizarGestaoKits } from "@/lib/kits-revenda";
import GestaoKits from "./GestaoKits";

export const dynamic = "force-dynamic";

/**
 * GESTÃO DOS KITS DE REVENDA INUKA BUSINESS PARTNERS 2027 (0060).
 *
 * Só o perfil de gestão entra aqui. A RPC `gestao_kits_revenda` exige
 * `is_manager()` na própria base e é o único caminho para ver custo INUKA,
 * margem interna, stock para montagem e as referências escolhidas em cada
 * encomenda — o revendedor nunca recebe estes dados.
 */
export default async function GestaoKitsPage() {
  const profile = await getProfile();
  if (!profile || profile.role !== "manager") redirect("/");

  const supabase = await createClientServer();
  const { data, error } = await supabase.rpc("gestao_kits_revenda");
  const gestao = normalizarGestaoKits(data);

  const emFalta =
    !!error &&
    (error.code === "PGRST202" ||
      /PGRST202|PGRST205|does not exist|Could not find the function/i.test(error.message));

  return (
    <main className="mx-auto max-w-6xl px-4 py-8 sm:py-10">
      <GestaoKits
        gestao={gestao}
        erro={
          emFalta
            ? "Os kits de revenda ainda não estão nesta base. Aplique supabase/PATCH_KITS_REVENDA_2027.sql (ou a migração 0060) no SQL Editor do Supabase."
            : (error?.message ?? "")
        }
      />
    </main>
  );
}
