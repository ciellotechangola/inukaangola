import { NextResponse, type NextRequest } from "next/server";
import { getProfile } from "@/lib/auth";
import { calcularPeriodo } from "@/lib/estatisticas";
import {
  construirCsv,
  exportarVisitas,
  podeVerEstatisticas,
} from "@/lib/estatisticas-server";

export const dynamic = "force-dynamic";

/**
 * Exportação CSV — `GET /api/gerente/estatisticas/exportar`.
 *
 * Mesmas regras de acesso que o painel: só o Gestor Máximo (ou gestor com a
 * permissão expressa `estatisticas`). Devolve uma linha por visualização
 * efectiva, com identificadores anonimizados (UUID truncado) e sem IP.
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

  const resultado = await exportarVisitas(p.inicio, p.fim);
  if (!resultado.ok) {
    return NextResponse.json(
      {
        ok: false,
        pendente: resultado.pendente,
        erro: resultado.pendente
          ? "Exportação indisponível: aplique supabase/PATCH_ESTATISTICAS_VISITAS.sql no SQL Editor do Supabase."
          : resultado.erro,
      },
      { status: resultado.pendente ? 503 : 500 }
    );
  }

  const csv = construirCsv(resultado.data);
  const nome = `inuka-visitas_${p.inicioData}_${p.fimData}.csv`;

  return new NextResponse(csv, {
    status: 200,
    headers: {
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="${nome}"`,
      "Cache-Control": "no-store",
    },
  });
}
