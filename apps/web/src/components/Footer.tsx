import Image from "next/image";
import Link from "next/link";
import { EMAIL_INUKA, mailHref } from "@/lib/contactos";

export default function Footer() {
  const year = 2026;
  return (
    <footer className="border-t border-[#262626] bg-[#111111] px-4 py-10">
      <div className="mx-auto max-w-7xl">
        <div className="flex flex-col items-center gap-6 border-b border-[#262626] pb-8 sm:flex-row sm:justify-between">
          <Link href="/catalogo" className="flex items-center" aria-label="INUKA Angola — Catálogo">
            {/* A logo já traz o nome e o lema («Sempre com você»). */}
            <Image
              src="/brand/inuka-angola-logo.png"
              alt="INUKA Angola — Sempre com você"
              width={1200}
              height={223}
              className="h-10 w-auto object-contain sm:h-12"
            />
          </Link>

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
            © {year} INUKA Angola. Todos os direitos reservados.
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
