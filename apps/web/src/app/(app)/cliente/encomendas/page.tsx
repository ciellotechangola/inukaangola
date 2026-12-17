import { redirect } from "next/navigation";
import { getProfile } from "@/lib/auth";
import EncomendasDoPerfil from "@/components/encomendas/EncomendasDoPerfil";

export const dynamic = "force-dynamic";

export default async function MyOrdersPage() {
  const profile = await getProfile();
  if (!profile) redirect("/login?redirect=/cliente/encomendas");

  return (
    <EncomendasDoPerfil
      profile={profile}
      tipoConta="cliente"
      voltarHref="/cliente"
      voltarLabel="Área de cliente"
      titulo="As minhas encomendas"
      descricao="Código de rastreio, estado actual e histórico de cada encomenda — só suas."
      conversasHref="/cliente/conversas"
      catalogoHref="/catalogo"
      catalogoLabel="Ver catálogo"
      vazio="Ainda não tem encomendas."
    />
  );
}
