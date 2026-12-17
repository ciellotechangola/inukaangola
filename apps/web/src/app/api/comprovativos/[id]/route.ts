import { NextResponse } from "next/server";
import { createClientServer, supabaseAdmin } from "@/lib/supabase-server";
import { BUCKET_COMPROVATIVOS } from "@/lib/pagamentos-shared";

export const dynamic = "force-dynamic";

/**
 * GET /api/comprovativos/[id]
 *
 * Devolve um URL assinado de curta duração. A decisão de acesso é tomada pela
 * política RLS de `order_payment_proofs` com o cliente da sessão; o
 * `service_role` serve apenas para assinar o objeto no bucket privado.
 */
export async function GET(
  _request: Request,
  { params }: { params: Promise<{ id: string }> }
) {
  const { id } = await params;
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) {
    return NextResponse.json({ error: "Id inválido." }, { status: 400 });
  }

  const supabase = await createClientServer();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    return NextResponse.json({ error: "É necessário iniciar sessão." }, { status: 401 });
  }

  const { data: prova } = await supabase
    .from("order_payment_proofs")
    .select("storage_path, file_type")
    .eq("id", id)
    .maybeSingle();
  if (!prova) {
    return NextResponse.json({ error: "Comprovativo não encontrado." }, { status: 404 });
  }

  const { data, error } = await supabaseAdmin.storage
    .from(BUCKET_COMPROVATIVOS)
    .createSignedUrl((prova as { storage_path: string }).storage_path, 60 * 10);
  if (error || !data?.signedUrl) {
    return NextResponse.json({ error: "Ficheiro indisponível." }, { status: 404 });
  }

  return NextResponse.json(
    { url: data.signedUrl, tipo: (prova as { file_type: string }).file_type },
    { headers: { "Cache-Control": "private, no-store" } }
  );
}
