import Image from "next/image";

/**
 * Ecrã de espera da aplicação.
 *
 * O emblema ao centro, sem texto: a marca diz o suficiente. O `animate-pulse`
 * é do Tailwind e não custa JavaScript — este componente é servido no servidor.
 */
export default function Loading() {
  return (
    <div className="flex min-h-screen items-center justify-center bg-[#111111]">
      <div className="flex flex-col items-center gap-6">
        <Image
          src="/brand/inuka-business-emblema.png"
          alt="INUKA Business"
          width={160}
          height={160}
          className="h-24 w-24 animate-pulse object-contain"
          priority
        />
        <span className="text-[11px] uppercase tracking-[0.3em] text-[#6F6F6F]">A carregar</span>
      </div>
    </div>
  );
}
