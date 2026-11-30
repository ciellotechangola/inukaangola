import Image from "next/image";
import Link from "next/link";
import { EMAIL_INUKA, mailHref } from "@/lib/contactos";

export default function Footer() {
  const year = 2026;
  return (
    <footer className="border-t border-[#262626] bg-[#111111] px-4 py-10">
      <div className="mx-auto max-w-7xl">
        <div className="flex flex-col items-center gap-6 border-b border-[#262626] pb-8 sm:flex-row sm:justify-between">
          <div className="flex items-center gap-3">
            <Image
              src="/brand/inuka-business-emblema.png"
              alt="INUKA Business"
              width={80}
              height={80}
              className="h-10 w-10 object-contain"
            />
            <div>
              <p className="text-sm font-light tracking-wide text-[#D4A017]">INUKA Business</p>
              <p className="mt-0.5 text-[11px] text-[#6F6F6F]">
                Perfumamos momentos, marcamos presenças.
              </p>
            </div>
          </div>

          <div className="flex flex-wrap justify-center gap-6 text-sm text-[#A3A3A3]">
            <Link href="/feed" className="hover:text-[#D4A017]">Feed Clientes</Link>
            <Link href="/promocoes" className="hover:text-[#D4A017]">Promoções</Link>
            <Link href="/download" className="hover:text-[#D4A017]">Descarregar app</Link>
            <Link href="/sobre" className="hover:text-[#D4A017]">Sobre</Link>
            <Link href="/contactos" className="hover:text-[#D4A017]">Contactos</Link>
            <Link href="/privacidade" className="hover:text-[#D4A017]">Privacidade</Link>
          </div>
        </div>

        <div className="mt-6 flex flex-col items-center justify-between gap-2 sm:flex-row">
          <p className="text-center text-sm text-[#A3A3A3] sm:text-left">
            © {year} INUKA Business Angola. Todos os direitos reservados.
          </p>
          <a
            href={mailHref()}
            className="text-xs text-[#6F6F6F] transition hover:text-[#D4A017]"
          >
            {EMAIL_INUKA}
          </a>
        </div>
      </div>
    </footer>
  );
}
