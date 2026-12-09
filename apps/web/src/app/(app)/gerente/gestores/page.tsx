import { redirect } from "next/navigation";
import { getProfile } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";
import GestaoGestores from "@/components/gerente/GestaoGestores";

export const dynamic = "force-dynamic";

/**
 * Esta aba só existe para o proprietário. Mesmo que um gestor provincial
 * escreva o URL directamente, a base de dados e a API recusam os dados — aqui
 * ele é apenas encaminhado para o painel que já pode ver.
 */
export default async function PaginaGestores() {
  const perfil = await getProfile();
  if (!ehGestorMaximo(perfil)) redirect("/gerente");
  return <GestaoGestores />;
}
