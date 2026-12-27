import Link from "next/link";
import { redirect } from "next/navigation";
import { getProfile } from "@/lib/auth";
import { podeVerEstatisticas } from "@/lib/estatisticas-server";
import PainelEstatisticas from "./PainelEstatisticas";

export const dynamic = "force-dynamic";

export const metadata = {
  title: "Estatísticas e visitas · INUKA Angola",
};

/**
 * Estatísticas e visitas do site.
 *
 * Exclusivo do Gestor Máximo (e de gestores com a permissão expressa
 * `estatisticas` em `gestor_permissoes`). A permissão é confirmada aqui e em
 * cada pedido às rotas de API; os dados vêm todos da base (migração 0059).
 */
export default async function EstatisticasPage() {
  const perfil = await getProfile();
  if (!perfil || perfil.role !== "manager") redirect("/gerente");
  const autorizado = await podeVerEstatisticas(perfil);
  if (!autorizado) redirect("/gerente");

  return (
    <main className="mx-auto max-w-6xl px-4 py-10">
      <Link
        href="/gerente/perfil"
        className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]"
      >
        ← Perfil do gestor
      </Link>

      <div className="mb-6">
        <h1 className="text-3xl font-light text-[#F5F5F5]">Estatísticas e visitas</h1>
        <p className="mt-1 max-w-2xl text-sm text-[#A3A3A3]">
          Tráfego real do site INUKA Angola — visitas ao site normal e às experiências Feliz Natal e
          Feliz Ano Novo 2027. Os números são contados na base de dados a cada visita; não há valores
          fictícios.
        </p>
      </div>

      <PainelEstatisticas />
    </main>
  );
}
