import Link from "next/link";
import { redirect } from "next/navigation";
import { getProfile } from "@/lib/auth";
import SimuladorPerfis from "../definicoes/SimuladorPerfis";

export const dynamic = "force-dynamic";

/**
 * Simulador de perfis.
 *
 * Página própria no painel do gestor para o mesmo cartão que vive nas
 * Definições: escolher um perfil (Cliente, Colaborador de vendas, Vendedor de
 * loja, Revendedor, Gestor) e percorrer a aplicação com a interface desse
 * perfil — tudo fictício, sem tocar em stock, vendas, dinheiro, comissões ou
 * encomendas reais. O componente é o mesmo, não há segundo ecrã.
 */
export default async function SimuladorPage() {
  const perfil = await getProfile();
  if (!perfil || perfil.role !== "manager") redirect("/");

  return (
    <main className="mx-auto max-w-3xl px-4 py-10">
      <Link href="/gerente" className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
        ← Painel de gestão
      </Link>

      <div className="mb-2">
        <h1 className="text-3xl font-light text-[#F5F5F5]">Modo de simulação</h1>
        <p className="mt-1 text-sm text-[#A3A3A3]">
          Simule qualquer perfil da plataforma antes de publicar actualizações. Tudo o que fizer
          aqui é fictício.
        </p>
      </div>

      <SimuladorPerfis />
    </main>
  );
}
