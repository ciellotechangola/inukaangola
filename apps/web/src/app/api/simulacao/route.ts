import { NextResponse } from "next/server";
import { createClientServer } from "@/lib/supabase-server";
import {
  COOKIE_SIMULACAO,
  PAPEIS_SIMULAVEIS,
  codificarSimulacao,
  criarSessaoSimulacao,
  lerSimulacaoDoValor,
  opcaoDeSimulacao,
  type PapelSimulavel,
} from "@/lib/simulacao";

export const dynamic = "force-dynamic";

const PAPEIS = new Set<string>(PAPEIS_SIMULAVEIS.map((o) => o.papel));

const OPCOES_COOKIE = {
  httpOnly: false, // o cabeçalho e o banner lêem-no no browser
  sameSite: "lax" as const,
  secure: process.env.NODE_ENV === "production",
  path: "/",
};

/**
 * Quem está autenticado é mesmo gestor? A validação é feita aqui, com a
 * sessão real do Supabase — nunca com o que o corpo do pedido diz.
 */
async function gestorAutenticado(): Promise<{ id: string } | null> {
  const supabase = await createClientServer();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return null;
  const { data: perfil } = await supabase
    .from("profiles")
    .select("role")
    .eq("id", user.id)
    .single();
  if ((perfil as { role?: string } | null)?.role !== "manager") return null;
  return { id: user.id };
}

/** Inicia (ou troca para) um perfil simulado. */
export async function POST(request: Request) {
  const gestor = await gestorAutenticado();
  if (!gestor) {
    return NextResponse.json(
      { ok: false, erro: "Apenas o perfil de gestor pode simular outros perfis." },
      { status: 403 }
    );
  }

  let papel = "";
  try {
    const corpo = (await request.json()) as { papel?: unknown };
    papel = String(corpo?.papel ?? "");
  } catch {
    papel = "";
  }

  if (!PAPEIS.has(papel)) {
    return NextResponse.json({ ok: false, erro: "Perfil inválido." }, { status: 400 });
  }

  const opcao = opcaoDeSimulacao(papel)!;
  const sessao = criarSessaoSimulacao(papel as PapelSimulavel);
  const resposta = NextResponse.json({
    ok: true,
    papel: sessao.papel,
    etiqueta: opcao.etiqueta,
    area: opcao.area,
    sessao,
  });
  resposta.cookies.set(COOKIE_SIMULACAO, codificarSimulacao(sessao), OPCOES_COOKIE);
  return resposta;
}

/** Termina a simulação: volta ao painel do gestor. */
export async function DELETE() {
  const resposta = NextResponse.json({ ok: true, area: "/gerente" });
  resposta.cookies.set(COOKIE_SIMULACAO, "", { ...OPCOES_COOKIE, maxAge: 0 });
  return resposta;
}

/** Estado atual da simulação (para diagnóstico). */
export async function GET(request: Request) {
  const valor = request.headers
    .get("cookie")
    ?.split(";")
    .map((p) => p.trim())
    .find((p) => p.startsWith(`${COOKIE_SIMULACAO}=`))
    ?.slice(COOKIE_SIMULACAO.length + 1);
  const sessao = lerSimulacaoDoValor(valor ? decodeURIComponent(valor) : null);
  return NextResponse.json({ ok: true, simulacao: sessao });
}
