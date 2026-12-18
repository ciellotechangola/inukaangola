import Link from "next/link";
import Image from "next/image";

export default function AuthLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="flex min-h-screen flex-col">
      <div className="flex items-center justify-center border-b border-[#262626] bg-[#111111] py-4">
        <Link href="/catalogo" className="flex items-center" aria-label="INUKA Angola — Catálogo">
          <Image
            src="/brand/inuka-angola-logo.png"
            alt="INUKA Angola — Sempre com você"
            width={1200}
            height={223}
            className="h-9 w-auto object-contain sm:h-10"
          />
        </Link>
      </div>
      {children}
    </div>
  );
}
