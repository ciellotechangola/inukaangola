import { redirect } from "next/navigation";
import Link from "next/link";
import { getProfile } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";
import GestaoMetodosPagamento from "@/components/pagamentos/GestaoMetodosPagamento";

export const dynamic = "force-dynamic";

/**
 * «GESTÃO DE MÉTODOS DE PAGAMENTO» (0055).
 *
 * Exclusiva do Gestor Máximo — a base volta a validar `is_owner()` em todas
 * as RPCs de escrita, por isso esconder o ecrã é apenas cortesia.
 */
export default async function PagamentosGestaoPage() {
  const profile = await getProfile();
  if (!profile) redirect("/login");
  if (profile.role !== "manager") redirect("/");
  if (!ehGestorMaximo(profile)) redirect("/gerente");

  return (
    <main className="mx-auto max-w-6xl px-4 py-10">
      <Link href="/gerente" className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
        ← Painel de gestão
      </Link>

      <div className="mb-6">
        <h1 className="text-3xl font-light text-[#F5F5F5]">Gestão de métodos de pagamento</h1>
        <p className="mt-1 max-w-3xl text-sm text-[#A3A3A3]">
          Crie, edite, active, desactive ou elimine os métodos apresentados ao cliente (BAI,
          ATLÂNTICO, STANDER BANK, BCI EMBAIXADOR, BCI EMPRESA, EXPRESS ou outros). Cada
          alteração reflecte-se imediatamente na página de pagamento do cliente.
        </p>
      </div>

      <GestaoMetodosPagamento />
    </main>
  );
}
