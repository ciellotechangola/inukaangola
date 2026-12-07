import { redirect } from "next/navigation";
import Link from "next/link";
import { getProfile } from "@/lib/auth";
import { createClientServer } from "@/lib/supabase-server";
import SeparadoresColaborador from "@/components/vendedor/SeparadoresColaborador";
import PremiosColaborador from "@/components/premios/PremiosColaborador";
import { normalizarMeusPremios } from "@/lib/premios";

export const dynamic = "force-dynamic";

/**
 * A aba «Bónus & Prémios» da área do colaborador.
 *
 * O selo da aba vem do servidor (para aparecer já no primeiro desenho); a lista
 * em si é carregada no cliente, que é quem sabe marcar os prémios como vistos
 * depois de os mostrar.
 */
export default async function SellerPrizesPage() {
  const profile = await getProfile();
  if (!profile || (profile.role !== "seller" && profile.role !== "manager")) redirect("/");

  const supabase = await createClientServer();
  // Sem a 0038 aplicada a chamada falha: a aba abre na mesma, sem selo.
  const { data } = await supabase.rpc("meus_premios");
  const premios = normalizarMeusPremios(data);

  return (
    <main className="mx-auto max-w-4xl px-4 py-8 sm:py-10">
      <p className="mb-3 text-[10px] uppercase tracking-[0.18em] text-[#6F6F6F]">
        Área de colaborador
      </p>

      <SeparadoresColaborador activo="premios" premiosNovos={premios.nao_vistos} />

      <header className="mb-5">
        <h1 className="flex items-center gap-2 text-3xl font-light text-[#F5F5F5]">
          Bónus & Prémios
        </h1>
        <p className="mt-1 max-w-2xl text-sm text-[#A3A3A3]">
          Os reconhecimentos que a INUKA Angola lhe atribuiu. Cada prémio guarda o mês, o
          motivo e a mensagem de quem o entregou.
        </p>
      </header>

      <PremiosColaborador />

      <div className="mt-8">
        <Link
          href="/vendedor"
          className="text-sm text-[#A3A3A3] transition hover:text-[#D4A017]"
        >
          ← Voltar ao resumo
        </Link>
      </div>
    </main>
  );
}
