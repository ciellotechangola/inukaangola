import { redirect } from "next/navigation";
import { getProfile } from "@/lib/auth";
import EncomendasDoPerfil from "@/components/encomendas/EncomendasDoPerfil";

export const dynamic = "force-dynamic";

/**
 * As minhas encomendas do revendedor (0050).
 *
 * É o mesmo ecrã do cliente final, ligado à mesma tabela `orders` e filtrado
 * por `tipo_conta = 'revendedor'`. Aqui estão o rastreio, a taxa, o estado
 * financeiro, o comprovativo, o histórico público e a conversa da encomenda.
 * As antigas cotações em `revendedor_pedidos` continuam em `/revenda/pedidos`.
 */
export default async function EncomendasRevendaPage() {
  const profile = await getProfile();
  if (!profile) redirect("/login?redirect=/revenda/encomendas");
  if (profile.role === "manager") redirect("/gerente/revendedores");
  if (profile.role !== "reseller") redirect("/");

  return (
    <EncomendasDoPerfil
      profile={profile}
      tipoConta="revendedor"
      voltarHref="/revenda"
      voltarLabel="Área de revenda"
      titulo="As minhas encomendas"
      descricao="Encomendas de revenda com o mesmo rastreio, pagamento e histórico da loja INUKA."
      conversasHref="/revenda/conversas"
      catalogoHref="/revenda/catalogo"
      catalogoLabel="Abrir catálogo de grosso"
      vazio="Ainda não tem encomendas de revenda."
    />
  );
}
