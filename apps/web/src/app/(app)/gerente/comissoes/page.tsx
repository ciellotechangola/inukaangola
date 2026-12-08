import { redirect } from "next/navigation";
import Link from "next/link";
import { getProfile } from "@/lib/auth";
import { createClientServer } from "@/lib/supabase-server";
import GestaoComissoes from "@/components/gerente/GestaoComissoes";
import type { Escalao } from "@/lib/produtividade";

export const dynamic = "force-dynamic";

/**
 * Modelo de comissões: escalões, prémios, ranking e parcerias.
 *
 * A página é do gestor, mas não é só dele: um gestor provincial vê e edita a
 * tabela da sua província, um gestor nacional escolhe a província (ou o padrão
 * nacional). Quem manda nisto é `can_manage_province`, dentro de
 * `definir_escaloes` — a interface não repete a regra, só evita mostrar o que
 * vai ser recusado.
 */
export default async function ComissoesPage({
  searchParams,
}: {
  searchParams: Promise<{ provincia?: string }>;
}) {
  const profile = await getProfile();
  if (!profile || profile.role !== "manager") redirect("/");

  const { provincia } = await searchParams;
  // Nacional = admin nacional ou gestor sem província atribuída. É a mesma
  // regra de `is_national()` na base; aqui só serve para decidir se mostra o
  // selector de província.
  const nacional = profile.is_national_admin || !profile.provincia_id;
  const provinciaId = nacional ? (provincia || null) : profile.provincia_id;

  const supabase = await createClientServer();

  const [
    { data: provincias },
    { data: ranking },
    { data: solicitacoes },
    { data: escaloesBruto },
    { data: escalaoAmbito },
    { data: limiar },
  ] = await Promise.all([
    supabase.from("provincias").select("id, nome").eq("is_active", true).order("nome"),
    supabase.rpc("produtividade_gestao", { p_provincia: provinciaId }),
    supabase.rpc("solicitacoes_gestao", { p_estado: null }),
    supabase.rpc("escaloes_comissao", { p_provincia: provinciaId }),
    supabase.rpc("escalao_provincia", { p_provincia: provinciaId }),
    supabase.rpc("premio_unidades_min"),
  ]);

  const escaloes = (Array.isArray(escaloesBruto) ? escaloesBruto : []) as Escalao[];
  const lista = (provincias ?? []) as { id: string; nome: string }[];
  const nome = provinciaId ? lista.find((p) => p.id === provinciaId)?.nome ?? "Província" : "Padrão nacional";

  return (
    <main className="mx-auto max-w-6xl px-4 py-10">
      <Link
        href="/gerente"
        className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]"
      >
        ← Painel de gestão
      </Link>

      <GestaoComissoes
        provinciaId={provinciaId}
        provinciaNome={nome}
        provincias={lista}
        podeEscolherProvincia={nacional}
        tabelaPropria={!!escalaoAmbito && escalaoAmbito === provinciaId}
        escaloesIniciais={escaloes}
        limiarInicial={Number(limiar) || 20}
        rankingBruto={ranking}
        solicitacoesBruto={solicitacoes}
      />
    </main>
  );
}
