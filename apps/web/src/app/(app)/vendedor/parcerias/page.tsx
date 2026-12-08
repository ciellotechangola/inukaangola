import { redirect } from "next/navigation";
import Link from "next/link";
import { getProfile } from "@/lib/auth";
import { createClientServer } from "@/lib/supabase-server";
import Parcerias, { type Parceria } from "@/components/vendedor/Parcerias";

export const dynamic = "force-dynamic";

/**
 * Parcerias empresariais do colaborador.
 *
 * A lista e os totais vêm de `minhas_parcerias`, que já filtra pela sessão —
 * não há `p_seller` para ninguém tentar trocar. A RPC também é quem decide o
 * que conta como comissão: só o que a empresa pagou.
 */
export default async function SellerPartnersPage() {
  const profile = await getProfile();
  if (!profile || (profile.role !== "seller" && profile.role !== "manager")) redirect("/");

  const supabase = await createClientServer();
  const { data, error } = await supabase.rpc("minhas_parcerias");

  const bruto = (data ?? {}) as {
    total?: number | string;
    por_receber?: number | string;
    linhas?: Parceria[];
  };

  const linhas = (bruto.linhas ?? []) as Parceria[];
  const total = Number(bruto.total ?? 0);
  const porReceber = Number(bruto.por_receber ?? 0);

  return (
    <main className="mx-auto max-w-4xl px-4 py-10">
      <Link
        href="/vendedor"
        className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]"
      >
        ← Área de colaborador
      </Link>

      <p className="mb-1 text-[10px] uppercase tracking-[0.18em] text-[#6F6F6F]">
        Parcerias
      </p>
      <h1 className="mb-6 text-2xl font-light text-[#F5F5F5]">Empresas e contratos</h1>

      {error ? (
        <p className="rounded-xl border border-[#4A2020] bg-[#2A1010] p-4 text-sm text-[#F87171]">
          {error.message}
        </p>
      ) : (
        <Parcerias total={total} porReceber={porReceber} linhas={linhas} />
      )}
    </main>
  );
}
