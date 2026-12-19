import { NextResponse } from "next/server";
import { createClientServer, supabaseAdmin } from "@/lib/supabase-server";
import {
  ASSINATURAS_COMPROVATIVO,
  BUCKET_COMPROVATIVOS,
  LIMITE_COMPROVATIVO,
} from "@/lib/pagamentos-shared";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

/**
 * POST /api/comprovativos
 *
 * O browser envia o ficheiro cá. Aqui — não no cliente — conferimos a
 * assinatura real do ficheiro, o MIME declarado, a extensão e o tamanho.
 * Só depois vai para o bucket privado `payment-proofs`, com o id da encomenda
 * como primeira pasta (a política de Storage exige isso).
 */
export async function POST(request: Request) {
  const supabase = await createClientServer();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    return NextResponse.json({ error: "É necessário iniciar sessão." }, { status: 401 });
  }

  let corpo: FormData;
  try {
    corpo = await request.formData();
  } catch {
    return NextResponse.json({ error: "Pedido inválido." }, { status: 400 });
  }

  const orderId = String(corpo.get("order_id") ?? "");
  const ficheiro = corpo.get("ficheiro");
  const sha256 = String(corpo.get("sha256") ?? "");
  const metodoBruto = String(corpo.get("metodo_pagamento_id") ?? "");
  const metodoId =
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(metodoBruto)
      ? metodoBruto
      : null;

  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(orderId)) {
    return NextResponse.json({ error: "Encomenda inválida." }, { status: 400 });
  }
  if (!(ficheiro instanceof File)) {
    return NextResponse.json({ error: "Escolha um comprovativo." }, { status: 400 });
  }

  // A encomenda tem de ser do cliente e ter pagamento antecipado. O RLS da
  // sessão já limita a leitura às encomendas dele.
  const { data: encomenda, error: erroEncomenda } = await supabase
    .from("orders")
    .select(
      "id, customer_id, payment_policy, financial_status, status, delivery_fee_pendente, total_confirmacao_pendente"
    )
    .eq("id", orderId)
    .maybeSingle();
  if (erroEncomenda || !encomenda) {
    return NextResponse.json({ error: "Encomenda não encontrada." }, { status: 404 });
  }
  if ((encomenda as { customer_id: string }).customer_id !== user.id) {
    return NextResponse.json({ error: "Esta encomenda não é sua." }, { status: 403 });
  }
  const dadosEncomenda = encomenda as {
    payment_policy: string;
    financial_status: string;
    status: string;
    delivery_fee_pendente?: boolean | null;
    total_confirmacao_pendente?: boolean | null;
  };
  if (dadosEncomenda.payment_policy !== "pagamento_antecipado") {
    return NextResponse.json(
      { error: "Esta encomenda não exige comprovativo." },
      { status: 403 }
    );
  }
  if (["cancelled", "delivered", "completed"].includes(dadosEncomenda.status)) {
    return NextResponse.json({ error: "Esta encomenda já não aceita comprovativos." }, { status: 403 });
  }
  if (dadosEncomenda.financial_status === "PAGO_CONFIRMADO") {
    return NextResponse.json({ error: "O pagamento já foi confirmado." }, { status: 409 });
  }
  if (dadosEncomenda.delivery_fee_pendente) {
    return NextResponse.json(
      {
        error:
          "A taxa de entrega ainda está por validar. Aguarde a definição da taxa pela equipa INUKA antes de efectuar o pagamento.",
      },
      { status: 409 }
    );
  }
  if (dadosEncomenda.total_confirmacao_pendente) {
    return NextResponse.json(
      { error: "Confirme primeiro o novo total da encomenda antes de enviar o comprovativo." },
      { status: 409 }
    );
  }

  if (ficheiro.size <= 0 || ficheiro.size > LIMITE_COMPROVATIVO) {
    return NextResponse.json({ error: "O ficheiro tem de ter até 10 MB." }, { status: 400 });
  }

  const bytes = new Uint8Array(await ficheiro.arrayBuffer());
  const extensao = ficheiro.name.includes(".")
    ? ficheiro.name.split(".").pop()!.toLowerCase()
    : "";
  const formato = ASSINATURAS_COMPROVATIVO.find(
    (f) =>
      f.tipo === ficheiro.type &&
      f.extensoes.includes(extensao) &&
      f.bytes.every((b, i) => bytes[i] === b)
  );
  if (!formato) {
    return NextResponse.json(
      {
        error:
          "Ficheiro recusado: use um JPG, JPEG, PNG ou PDF verdadeiro, com a extensão correcta.",
      },
      { status: 400 }
    );
  }

  const caminho = `${orderId}/${crypto.randomUUID()}.${extensao}`;
  const envio = await supabaseAdmin.storage
    .from(BUCKET_COMPROVATIVOS)
    .upload(caminho, bytes, { contentType: formato.tipo, upsert: false });
  if (envio.error) {
    return NextResponse.json({ error: envio.error.message }, { status: 500 });
  }

  const { data: resultado, error: erroRpc } = await supabase.rpc("submeter_comprovativo", {
    p_order_id: orderId,
    p_storage_path: caminho,
    p_file_name: ficheiro.name,
    p_file_type: formato.tipo,
    p_file_size: ficheiro.size,
    p_sha256: /^[0-9a-f]{64}$/i.test(sha256) ? sha256 : null,
    ...(metodoId ? { p_metodo_pagamento_id: metodoId } : {}),
  });
  if (erroRpc) {
    await supabaseAdmin.storage.from(BUCKET_COMPROVATIVOS).remove([caminho]);
    return NextResponse.json({ error: erroRpc.message }, { status: 400 });
  }

  const provaId = (resultado as { id?: string } | null)?.id;
  const { data: prova } = await supabase
    .from("order_payment_proofs")
    .select(
      "id, order_id, file_name, file_type, file_size, status, rejection_reason, submitted_at, reviewed_at, validated_amount, metodo_pagamento_id, metodo_pagamento_nome"
    )
    .eq("id", provaId ?? "")
    .maybeSingle();

  return NextResponse.json({ comprovativo: prova ?? { id: provaId, status: "enviado" } });
}
