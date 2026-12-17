import Image from "next/image";

/**
 * Ecrã de espera da aplicação.
 *
 * O logótipo ao centro, sem texto: a marca diz o suficiente. O `animate-pulse`
 * é do Tailwind e não custa JavaScript — este componente é servido no servidor.
 */
export default function Loading() {
  return (
    <div className="flex min-h-screen items-center justify-center bg-[#111111]">
      <div className="flex flex-col items-center gap-6">
        <Image
          src="/brand/inuka-angola-logo.png"
          alt="INUKA Angola — Sempre com você"
          width={1200}
          height={223}
          className="h-12 w-auto animate-pulse object-contain sm:h-16"
          priority
        />
        <span className="text-[11px] uppercase tracking-[0.3em] text-[#6F6F6F]">A carregar</span>
      </div>
    </div>
  );
}
