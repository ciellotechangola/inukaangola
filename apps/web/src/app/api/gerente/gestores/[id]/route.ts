import { NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabase-server";
import { getProfile } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";

export const dynamic = "force-dynamic";

type Contexto = { params: Promise<{ id: string }> };

async function alvoValido(id: string) {
  const { data: alvo } = await supabaseAdmin
    .from("profiles")
    .select("id, role, phone, full_name, provincia_id, is_active")
    .eq("id", id)
    .maybeSingle();

  if (!alvo || alvo.role !== "manager") {
    return { erro: "Gestor provincial não encontrado." } as const;
  }
  if (ehGestorMaximo({ role: "manager", phone: alvo.phone })) {
    return { erro: "Os privilégios do Gestor Máximo não podem ser alterados." } as const;
  }
  return { alvo } as const;
}

async function validarAmbito(provinciaId: string, lojas: string[]) {
  const { data: provincia } = await supabaseAdmin
    .from("provincias")
    .select("id")
    .eq("id", provinciaId)
    .eq("is_active", true)
    .maybeSingle();
  if (!provincia) return { erro: "Província inválida." } as const;

  if (lojas.length) {
    const { data: encontradas } = await supabaseAdmin
      .from("lojas")
      .select("id")
      .eq("provincia_id", provinciaId)
      .in("id", lojas);
    if (!encontradas || encontradas.length !== new Set(lojas).size) {
      return { erro: "Uma das lojas não pertence à província escolhida." } as const;
    }
  }
  return { provincia } as const;
}

export async function PATCH(request: Request, { params }: Contexto) {
  const dono = await getProfile();
  if (!ehGestorMaximo(dono)) {
    return NextResponse.json({ error: "Sem permissão." }, { status: 403 });
  }
  const { id } = await params;
  const alvo = await alvoValido(id);
  if ("erro" in alvo) {
    return NextResponse.json({ error: alvo.erro }, { status: 400 });
  }

  let corpo: Record<string, unknown>;
  try {
    corpo = await request.json();
  } catch {
    return NextResponse.json({ error: "Pedido inválido." }, { status: 400 });
  }

  const provinciaId = String(corpo.provincia_id ?? "").trim();
  const lojas = Array.isArray(corpo.lojas)
    ? (corpo.lojas as unknown[]).map(String).filter(Boolean)
    : [];
  const permissoes =
    corpo.permissoes && typeof corpo.permissoes === "object"
      ? (corpo.permissoes as Record<string, boolean>)
      : {};
  const activo = corpo.is_active === undefined ? true : Boolean(corpo.is_active);
  const nome = String(corpo.full_name ?? "").trim();

  const ambito = await validarAmbito(provinciaId, lojas);
  if ("erro" in ambito) {
    return NextResponse.json({ error: ambito.erro }, { status: 400 });
  }

  const { error: erroPerfil } = await supabaseAdmin
    .from("profiles")
    .update({
      ...(nome.length >= 3 ? { full_name: nome } : {}),
      provincia_id: provinciaId,
      is_active: activo,
      is_national_admin: false,
      loja_id: lojas[0] ?? null,
    })
    .eq("id", id);
  if (erroPerfil) {
    return NextResponse.json({ error: erroPerfil.message }, { status: 500 });
  }

  const { error: erroPerm } = await supabaseAdmin.from("gestor_permissoes").upsert(
    {
      gestor_id: id,
      provincia_id: provinciaId,
      lojas,
      permissoes,
      atualizado_por: dono!.id,
      atualizado_em: new Date().toISOString(),
    },
    { onConflict: "gestor_id" }
  );
  if (erroPerm) {
    return NextResponse.json({ error: erroPerm.message }, { status: 500 });
  }

  const { error: erroAudit } = await supabaseAdmin.from("audit_logs").insert({
    user_id: dono!.id,
    action: activo ? "alterar_gestor_provincial" : "suspender_gestor_provincial",
    entity: "gestor",
    entity_id: id,
    old_data: {
      provincia_id: alvo.alvo.provincia_id,
      is_active: alvo.alvo.is_active,
    },
    new_data: { provincia_id: provinciaId, lojas, permissoes, is_active: activo },
  });
  if (erroAudit) console.error(" auditoria do gestor:", erroAudit.message);

  return NextResponse.json({ id });
}

/**
 * DELETE = revogar. Não apaga a conta, nem o histórico, nem as lojas: retira
 * o acesso e as permissões. É a leitura literal de «não eliminar utilizadores».
 */
export async function DELETE(_request: Request, { params }: Contexto) {
  const dono = await getProfile();
  if (!ehGestorMaximo(dono)) {
    return NextResponse.json({ error: "Sem permissão." }, { status: 403 });
  }
  const { id } = await params;
  const alvo = await alvoValido(id);
  if ("erro" in alvo) {
    return NextResponse.json({ error: alvo.erro }, { status: 400 });
  }

  const { error: erroPerfil } = await supabaseAdmin
    .from("profiles")
    .update({ is_active: false, is_national_admin: false, loja_id: null })
    .eq("id", id);
  if (erroPerfil) {
    return NextResponse.json({ error: erroPerfil.message }, { status: 500 });
  }

  const { error: erroPerm } = await supabaseAdmin
    .from("gestor_permissoes")
    .update({
      lojas: [],
      permissoes: {},
      atualizado_por: dono!.id,
      atualizado_em: new Date().toISOString(),
    })
    .eq("gestor_id", id);
  if (erroPerm) {
    return NextResponse.json({ error: erroPerm.message }, { status: 500 });
  }

  const { error: erroAudit } = await supabaseAdmin.from("audit_logs").insert({
    user_id: dono!.id,
    action: "revogar_gestor_provincial",
    entity: "gestor",
    entity_id: id,
    old_data: { is_active: alvo.alvo.is_active },
    new_data: { is_active: false, revogado: true },
  });
  if (erroAudit) console.error(" auditoria do gestor:", erroAudit.message);

  return NextResponse.json({ id, revogado: true });
}
