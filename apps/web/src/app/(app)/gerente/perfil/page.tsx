import Link from "next/link";
import { redirect } from "next/navigation";
import { BarChart3 } from "lucide-react";
import { getProfile } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";
import { lerEcraFestivo } from "@/lib/ecra-festivo-server";
import ControloEcraFestivo from "./ControloEcraFestivo";

export const dynamic = "force-dynamic";

export const metadata = {
  title: "Perfil do gestor · INUKA Angola",
};

/**
 * Perfil do gestor.
 *
 * Para o Gestor Máximo (dono) é aqui que se liga e desliga o ecrã festivo do
 * site: «Feliz Natal», «Feliz Ano Novo 2027» ou «Desativado». A alteração é
 * gravada em `platform_settings` e aplicada pelo proxy em poucos segundos.
 */
export default async function PerfilGestorPage() {
  const perfil = await getProfile();
  if (!perfil || perfil.role !== "manager") redirect("/");

  const dono = ehGestorMaximo(perfil);
  const estado = dono ? await lerEcraFestivo() : null;

  const iniciais = (perfil.full_name || "G")
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((p) => p[0]?.toUpperCase() ?? "")
    .join("");

  return (
    <main className="mx-auto max-w-3xl px-4 py-10">
      <Link href="/gerente" className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
        ← Painel de gestão
      </Link>

      <div className="mb-6">
        <h1 className="text-3xl font-light text-[#F5F5F5]">Perfil do gestor</h1>
        <p className="mt-1 text-sm text-[#A3A3A3]">
          Os seus dados e os controlos do site.
        </p>
      </div>

      <section className="mb-6 rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6 sm:p-7">
        <div className="flex items-center gap-4">
          <span
            className="flex h-14 w-14 shrink-0 items-center justify-center rounded-full border border-[#D4A017]/40 bg-[#111111] text-lg font-semibold text-[#D4A017]"
            aria-hidden="true"
          >
            {iniciais || "G"}
          </span>
          <div className="min-w-0">
            <p className="truncate text-lg font-medium text-[#F5F5F5]">
              {perfil.full_name || "Gestor"}
            </p>
            <p className="text-sm text-[#D4A017]">
              {dono ? "Gestor Máximo" : "Gestor provincial"}
            </p>
          </div>
        </div>

        <dl className="mt-5 grid gap-4 border-t border-[#262626] pt-5 text-sm sm:grid-cols-2">
          <div>
            <dt className="text-xs uppercase tracking-wider text-[#6F6F6F]">Telefone</dt>
            <dd className="mt-1 text-[#E5E5E5]">{perfil.phone ?? "—"}</dd>
          </div>
          <div>
            <dt className="text-xs uppercase tracking-wider text-[#6F6F6F]">E-mail</dt>
            <dd className="mt-1 break-all text-[#E5E5E5]">{perfil.email ?? "—"}</dd>
          </div>
        </dl>
      </section>

      {dono && (
        <Link
          href="/gerente/estatisticas"
          className="mb-6 flex items-center gap-4 rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6 transition hover:border-[#D4A017]/50"
        >
          <span
            className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border border-[#D4A017]/30 bg-[#111111] text-[#D4A017]"
            aria-hidden="true"
          >
            <BarChart3 className="h-5 w-5" />
          </span>
          <span className="min-w-0 flex-1">
            <span className="block text-base font-medium text-[#F5F5F5]">
              Estatísticas e Visitas
            </span>
            <span className="mt-0.5 block text-sm text-[#A3A3A3]">
              Visualizações, visitantes únicos, sessões, origem do tráfego e páginas mais visitadas —
              dados reais do site, incluindo os ecrãs de Natal e Ano Novo.
            </span>
          </span>
          <span className="shrink-0 text-sm text-[#D4A017]" aria-hidden="true">
            Abrir →
          </span>
        </Link>
      )}

      {dono && estado ? (
        <ControloEcraFestivo modoInicial={estado.modo} atualizadoEm={estado.atualizadoEm} />
      ) : (
        <section className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6 text-sm leading-relaxed text-[#A3A3A3]">
          O ecrã de Natal / Ano Novo do site só pode ser ligado ou desligado pelo Gestor Máximo.
        </section>
      )}
    </main>
  );
}
