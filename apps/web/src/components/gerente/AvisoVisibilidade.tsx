import Link from "next/link";
import { AlertTriangle } from "lucide-react";
import type { DiagnosticoRls } from "@/lib/diagnostico-rls";

/**
 * Aviso de tabelas escondidas pelo RLS.
 *
 * Só aparece quando há mesmo alguma coisa escondida — uma tabela com linhas e
 * sem nenhuma política. Enquanto estiver tudo bem, não ocupa espaço.
 */
export default function AvisoVisibilidade({ diag }: { diag: DiagnosticoRls }) {
  if (!diag.disponivel || diag.ocultas.length === 0) return null;

  const total = diag.ocultas.reduce((soma, t) => soma + t.linhas, 0);

  return (
    <div className="mb-6 rounded-xl border border-[#7A2E2E] bg-[#2A1010] p-5">
      <p className="flex items-center gap-2 text-sm font-medium text-[#F87171]">
        <AlertTriangle className="h-4 w-4" />
        Há dados que esta página não está a mostrar
      </p>

      <p className="mt-2 text-sm leading-relaxed text-[#E5E5E5]">
        {diag.ocultas.length === 1
          ? "Uma tabela tem linhas guardadas mas não tem nenhuma política de acesso."
          : `${diag.ocultas.length} tabelas têm linhas guardadas mas não têm nenhuma política de acesso.`}{" "}
        Não é perda de dados: as linhas continuam na base, só estão escondidas. Enquanto for
        assim, as listas aparecem a zero.
      </p>

      <ul className="mt-3 space-y-1 text-xs text-[#A3A3A3]">
        {diag.ocultas.map((t) => (
          <li key={t.tabela} className="font-mono">
            {t.tabela} · {t.linhas} {t.linhas === 1 ? "linha" : "linhas"}
          </li>
        ))}
      </ul>

      <p className="mt-4 text-sm leading-relaxed text-[#E5E5E5]">
        Corrige-se colando{" "}
        <code className="rounded bg-[#111] px-1.5 py-0.5 text-[#FFD76A]">
          supabase/REPARAR_RLS.sql
        </code>{" "}
        no SQL Editor do Supabase — ou aplicando{" "}
        <code className="rounded bg-[#111] px-1.5 py-0.5 text-[#FFD76A]">
          supabase/PATCH_CENTRAL_PEDIDOS.sql
        </code>{" "}
        quando a tabela em falta é um contador interno. Nenhum dos ficheiros apaga ou altera
        linhas ({total} {total === 1 ? "linha afetada" : "linhas afetadas"}).
      </p>

      <p className="mt-3 text-xs text-[#8A8A8A]">
        A migração 0002 já não pode ser executada sozinha numa base evoluída — recusa-se, para não
        repor políticas antigas por cima das actuais.{" "}
        <Link href="/gerente" className="text-[#D4A017] hover:underline">
          Voltar ao painel
        </Link>
      </p>
    </div>
  );
}
