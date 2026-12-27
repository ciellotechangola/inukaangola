import { NextResponse, type NextRequest } from "next/server";
import { getProfile } from "@/lib/auth";
import { calcularPeriodo } from "@/lib/estatisticas";
import { lerEstatisticas, podeVerEstatisticas } from "@/lib/estatisticas-server";

export const dynamic = "force-dynamic";

/**
 * Estatísticas e visitas — `GET /api/gerente/estatisticas`.
 *
 * Exclusivo do Gestor Máximo (e de gestores com a permissão expressa
 * `estatisticas`). A permissão é validada aqui, no servidor, em cada pedido:
 * esconder o menu não é segurança. Os dados vêm todos da base (0059), sem
 * números fictícios.
 */
export async function GET(request: NextRequest) {
  const perfil = await getProfile();
  if (!(await podeVerEstatisticas(perfil))) {
    return NextResponse.json({ ok: false, erro: "Sem permissão." }, { status: 403 });
  }

  const sp = request.nextUrl.searchParams;
  const calc = calcularPeriodo(sp.get("periodo"), sp.get("inicio"), sp.get("fim"));
  if (!calc.ok) {
    return NextResponse.json({ ok: false, erro: calc.erro }, { status: 400 });
  }
  const p = calc.periodo;

  const resultado = await lerEstatisticas(p.inicio, p.fim);
  if (!resultado.ok) {
    return NextResponse.json(
      {
        ok: false,
        pendente: resultado.pendente,
        erro: resultado.pendente
          ? "As estatísticas ainda não estão activas na base de dados. Aplique supabase/PATCH_ESTATISTICAS_VISITAS.sql no SQL Editor do Supabase."
          : resultado.erro,
      },
      { status: resultado.pendente ? 200 : 500 }
    );
  }

  return NextResponse.json(
    {
      ok: true,
      periodo: {
        chave: p.chave,
        rotulo: p.rotulo,
        inicio: p.inicio.toISOString(),
        fim: p.fim.toISOString(),
        inicioData: p.inicioData,
        fimData: p.fimData,
      },
      ...resultado.data,
    },
    { headers: { "Cache-Control": "no-store" } }
  );
}
