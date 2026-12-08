import { createClientServer } from "./supabase-server";

/**
 * Diagnóstico de visibilidade (0045).
 *
 * Uma tabela com RLS ligado e sem políticas devolve zero linhas a toda a
 * gente — na interface é indistinguível de «não há dados». Foi assim que a
 * lista de pedidos de revendedor apareceu a zero com o pedido lá dentro.
 *
 * Esta função diz à gestão se há alguma tabela nessa situação, para o zero
 * deixar de ser um beco sem saída. Se a 0045 ainda não estiver aplicada, a
 * página continua a funcionar: `disponivel` vem a `false` e não se mostra
 * nada.
 */
export interface TabelaOculta {
  tabela: string;
  linhas: number;
}

export interface DiagnosticoRls {
  /** `false` quando a função ainda não existe nesta base (0045 por aplicar). */
  disponivel: boolean;
  tabelasComRls: number;
  /** Tabelas com linhas e sem nenhuma política: ninguém as vê. */
  ocultas: TabelaOculta[];
}

export async function diagnosticoRls(): Promise<DiagnosticoRls> {
  const supabase = await createClientServer();
  const { data, error } = await supabase.rpc("diagnostico_rls");

  if (error || !data) {
    return { disponivel: false, tabelasComRls: 0, ocultas: [] };
  }

  const bruto = data as { tabelas_com_rls?: unknown; sem_politica?: unknown };
  const ocultas = Array.isArray(bruto.sem_politica)
    ? bruto.sem_politica
        .map((t) => {
          const linha = t as { tabela?: unknown; linhas?: unknown };
          return {
            tabela: String(linha.tabela ?? ""),
            linhas: Number(linha.linhas ?? 0),
          };
        })
        .filter((t) => t.tabela !== "")
    : [];

  return {
    disponivel: true,
    tabelasComRls: Number(bruto.tabelas_com_rls ?? 0),
    ocultas,
  };
}
