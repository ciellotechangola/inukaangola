import { NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabase-server";
import { getProfile } from "@/lib/auth";
import { normalizePhone } from "@/lib/utils";
import { phoneToEmail } from "@/lib/phone-email";
import { ehGestorMaximo } from "@/lib/permissoes";

export const dynamic = "force-dynamic";

/**
 * Gestão de Gestores — só o proprietário (930800698).
 *
 * O browser nunca recebe a service_role: esta rota usa-a para criar a conta
 * na Auth API e para escrever perfil/permissões. A identidade do dono vem da
 * sessão; a base de dados mantém as guardas (0047) para o caso de alguém
 * tentar chamar RPC ou escrever directamente.
 */
export async function GET() {
  const dono = await getProfile();
  if (!ehGestorMaximo(dono)) {
    return NextResponse.json({ error: "Sem permissão." }, { status: 403 });
  }

  const [{ data: perfis }, { data: permissoes }, { data: lojas }, { data: provincias }] =
    await Promise.all([
      supabaseAdmin
        .from("profiles")
        .select("id, full_name, phone, email, is_active, provincia_id, loja_id, created_at")
        .eq("role", "manager")
        .order("created_at", { ascending: false }),
      supabaseAdmin.from("gestor_permissoes").select("*"),
      supabaseAdmin
        .from("lojas")
        .select("id, codigo, nome, provincia_id, is_active")
        .eq("is_active", true)
        .order("codigo"),
      supabaseAdmin.from("provincias").select("id, nome, codigo").eq("is_active", true).order("nome"),
    ]);

  // O dono não aparece na lista de gestores provinciais: não há acção útil
  // sobre a própria conta e os privilégios dele não podem ser revogados.
  const gestores = (perfis ?? [])
    .filter((p) => !ehGestorMaximo({ role: "manager", phone: p.phone }))
    .map((p) => {
      const perm = (permissoes ?? []).find((x) => x.gestor_id === p.id);
      return {
        ...p,
        lojas_autorizadas: (perm?.lojas ?? []) as string[],
        permissoes: (perm?.permissoes ?? {}) as Record<string, boolean>,
        atualizado_em: perm?.atualizado_em ?? null,
      };
    });

  return NextResponse.json({
    gestores,
    lojas: lojas ?? [],
    provincias: provincias ?? [],
  });
}

/** Valida a província e garante que todas as lojas pertencem a ela. */
async function validarAmbito(provinciaId: string, lojas: string[]) {
  const { data: provincia } = await supabaseAdmin
    .from("provincias")
    .select("id, slug")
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

/** Escreve perfil + permissões + auditoria. Chamado só depois do dono ser validado. */
async function promover(
  id: string,
  donoId: string,
  provinciaId: string,
  lojas: string[],
  permissoes: Record<string, boolean>,
  acao: string
) {
  const { error: erroPerfil } = await supabaseAdmin
    .from("profiles")
    .update({
      role: "manager",
      provincia_id: provinciaId,
      is_national_admin: false,
      is_active: true,
      loja_id: lojas[0] ?? null,
    })
    .eq("id", id);

  if (erroPerfil) return erroPerfil.message;

  const { error: erroPerm } = await supabaseAdmin.from("gestor_permissoes").upsert(
    {
      gestor_id: id,
      provincia_id: provinciaId,
      lojas,
      permissoes,
      criado_por: donoId,
      atualizado_por: donoId,
      atualizado_em: new Date().toISOString(),
    },
    { onConflict: "gestor_id" }
  );
  if (erroPerm) return erroPerm.message;

  const { error: erroAudit } = await supabaseAdmin.from("audit_logs").insert({
    user_id: donoId,
    action: acao,
    entity: "gestor",
    entity_id: id,
    new_data: { provincia_id: provinciaId, lojas, permissoes },
  });
  // A auditoria não deve impedir a operação, mas ficar registada no servidor.
  if (erroAudit) console.error(" auditoria do gestor:", erroAudit.message);
  return null;
}

export async function POST(request: Request) {
  const dono = await getProfile();
  if (!ehGestorMaximo(dono)) {
    return NextResponse.json({ error: "Sem permissão." }, { status: 403 });
  }

  let corpo: Record<string, unknown>;
  try {
    corpo = await request.json();
  } catch {
    return NextResponse.json({ error: "Pedido inválido." }, { status: 400 });
  }

  const fullName = String(corpo.full_name ?? "").trim();
  const phone = normalizePhone(String(corpo.phone ?? "").trim());
  const password = String(corpo.password ?? "");
  const provinciaId = String(corpo.provincia_id ?? "").trim();
  const lojas = Array.isArray(corpo.lojas)
    ? (corpo.lojas as unknown[]).map(String).filter(Boolean)
    : [];
  const permissoes =
    corpo.permissoes && typeof corpo.permissoes === "object"
      ? (corpo.permissoes as Record<string, boolean>)
      : {};

  if (fullName.length < 3) {
    return NextResponse.json({ error: "Indique o nome completo." }, { status: 400 });
  }
  if (!/^\+244\d{9}$/.test(phone)) {
    return NextResponse.json({ error: "Telefone inválido." }, { status: 400 });
  }
  if (ehGestorMaximo({ role: "manager", phone })) {
    return NextResponse.json(
      { error: "O número do Gestor Máximo não pode ser usado para um gestor provincial." },
      { status: 400 }
    );
  }
  if (!provinciaId) {
    return NextResponse.json({ error: "Escolha a província." }, { status: 400 });
  }
  const ambito = await validarAmbito(provinciaId, lojas);
  if ("erro" in ambito) {
    return NextResponse.json({ error: ambito.erro }, { status: 400 });
  }

  // Conta já existe: promove-a em vez de criar duplicado.
  const { data: existente } = await supabaseAdmin
    .from("profiles")
    .select("id, role, phone")
    .eq("phone", phone)
    .maybeSingle();

  if (existente) {
    if (ehGestorMaximo({ role: "manager", phone: existente.phone })) {
      return NextResponse.json({ error: "Não é possível alterar o Gestor Máximo." }, { status: 403 });
    }
    if (password) {
      return NextResponse.json(
        { error: "A conta já existe. Deixe a palavra-passe vazia para promover." },
        { status: 400 }
      );
    }
    const erro = await promover(
      existente.id,
      dono!.id,
      provinciaId,
      lojas,
      permissoes,
      "promover_gestor_provincial"
    );
    if (erro) return NextResponse.json({ error: erro }, { status: 500 });
    return NextResponse.json({ id: existente.id, promovido: true });
  }

  if (password.length < 6) {
    return NextResponse.json({ error: "A palavra-passe precisa de 6 caracteres." }, { status: 400 });
  }

  const { data: criado, error: erroConta } = await supabaseAdmin.auth.admin.createUser({
    email: phoneToEmail(phone),
    password,
    email_confirm: true,
    user_metadata: {
      full_name: fullName,
      phone,
      provincia_slug: (ambito.provincia as { slug: string | null }).slug ?? undefined,
    },
  });

  if (erroConta || !criado?.user) {
    return NextResponse.json(
      { error: erroConta?.message ?? "Não foi possível criar a conta." },
      { status: 500 }
    );
  }

  const { error: erroNome } = await supabaseAdmin
    .from("profiles")
    .update({ full_name: fullName, phone })
    .eq("id", criado.user.id);
  if (erroNome) {
    await supabaseAdmin.auth.admin.deleteUser(criado.user.id).catch(() => {});
    return NextResponse.json({ error: erroNome.message }, { status: 500 });
  }

  const erro = await promover(
    criado.user.id,
    dono!.id,
    provinciaId,
    lojas,
    permissoes,
    "criar_gestor_provincial"
  );
  if (erro) {
    await supabaseAdmin.auth.admin.deleteUser(criado.user.id).catch(() => {});
    return NextResponse.json({ error: erro }, { status: 500 });
  }

  return NextResponse.json({ id: criado.user.id, promovido: false }, { status: 201 });
}
