import Link from "next/link";
import { Sparkles, Wallet } from "lucide-react";

/**
 * As abas da área do colaborador.
 *
 * São ligações a séries de páginas, não um estado no browser: cada aba tem
 * endereço próprio (dá para abrir «Bónus & Prémios» a partir de uma
 * notificação) e o botão «voltar» do telemóvel faz o que se espera.
 */
export default function SeparadoresColaborador({
  activo,
  premiosNovos = 0,
}: {
  activo: "resumo" | "premios";
  /** Prémios que o colaborador ainda não abriu — o número no selo. */
  premiosNovos?: number;
}) {
  const abas = [
    {
      chave: "resumo" as const,
      href: "/vendedor",
      rotulo: "Resumo",
      icone: <Wallet size={13} />,
      selo: 0,
    },
    {
      chave: "premios" as const,
      href: "/vendedor/premios",
      rotulo: "Bónus & Prémios",
      icone: <Sparkles size={13} />,
      selo: premiosNovos,
    },
  ];

  return (
    <nav
      aria-label="Área do colaborador"
      className="mb-5 inline-flex w-full max-w-md gap-1 rounded-xl border border-[#262626] bg-[#141414] p-1"
    >
      {abas.map((aba) => {
        const activa = aba.chave === activo;
        return (
          <Link
            key={aba.chave}
            href={aba.href}
            aria-current={activa ? "page" : undefined}
            className={`flex flex-1 items-center justify-center gap-1.5 rounded-lg px-3 py-2 text-[11px] font-medium tracking-wide transition ${
              activa
                ? "bg-[#241E0E] text-[#FFD76A] shadow-[inset_0_0_0_1px_rgba(212,160,23,0.35)]"
                : "text-[#8A8A8A] hover:text-[#D4A017]"
            }`}
          >
            {aba.icone}
            <span className="truncate">{aba.rotulo}</span>
            {aba.selo > 0 && (
              <span className="ml-0.5 inline-flex min-w-[16px] items-center justify-center rounded-full bg-[#D4A017] px-1 text-[9px] font-semibold text-[#111111]">
                {aba.selo}
              </span>
            )}
          </Link>
        );
      })}
    </nav>
  );
}
