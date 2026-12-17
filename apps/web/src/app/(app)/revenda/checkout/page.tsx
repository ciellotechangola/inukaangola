import { redirect } from "next/navigation";
import { createClientServer } from "@/lib/supabase-server";
import { getProfile } from "@/lib/auth";
import { normalizarCatalogo, normalizarMinhaRevenda } from "@/lib/revenda";
import { ordenarCatalogo } from "@/lib/ordenacao-catalogo";
import CheckoutRevenda from "./CheckoutRevenda";

export const dynamic = "force-dynamic";

/**
 * Checkout de revenda (0050).
 *
 * É o mesmo percurso do checkout de cliente: carrinho, modalidade de entrega,
 * endereço estruturado, política financeira e confirmação. A diferença está
 * no preço — sempre `preco_grosso`, nunca o preço de balcão — e no mínimo de
 * unidades da ficha do revendedor. A base congele esses valores na RPC.
 */
export default async function CheckoutRevendaPage() {
  const profile = await getProfile();
  if (!profile) redirect("/login?redirect=/revenda/checkout");
  if (profile.role === "manager") redirect("/gerente/revendedores");
  if (profile.role !== "reseller") redirect("/");

  const supabase = await createClientServer();
  const [{ data: catalogoRaw, error }, { data: painelRaw }, tipoContaRes] = await Promise.all([
    supabase.rpc("revendedor_catalogo"),
    supabase.rpc("minha_revenda"),
    // 0050 acrescenta `orders.tipo_conta` e o 12.º argumento de place_order.
    // Ler a coluna é a forma mais barata de saber se a migração já cá está.
    supabase.from("orders").select("tipo_conta").limit(1),
  ]);

  const painel = normalizarMinhaRevenda(painelRaw);
  if (!painel.revendedor) redirect("/revendedor");

  const produtos = ordenarCatalogo(
    normalizarCatalogo((catalogoRaw ?? []) as unknown[]),
    (p) => ({ nome: p.nome, categoria: p.categoria })
  );
  const semMigracao = !!error && /PGRST202|PGRST205|does not exist/i.test(error.message);
  const sem0050 =
    !!tipoContaRes.error &&
    (/tipo_conta|42703|column .* does not exist/i.test(tipoContaRes.error.message) ||
      tipoContaRes.error.code === "42703");

  return (
    <main className="mx-auto max-w-5xl px-4 py-8 sm:py-10">
      <CheckoutRevenda
        produtos={produtos}
        minimo={painel.regras.minimo_unidades}
        revendedor={{
          id: painel.revendedor.id,
          nome: painel.revendedor.nome,
          telefone: profile.phone ?? painel.revendedor.telefone,
          activo: painel.revendedor.status === "activo",
        }}
        clienteNome={profile.full_name}
        semMigracao={semMigracao}
        sem0050={sem0050}
      />
    </main>
  );
}
