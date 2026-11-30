import Link from "next/link";
import Image from "next/image";

export default function AuthLayout({ children }: { children: React.ReactNode }) {
  return (
    <div className="flex min-h-screen flex-col">
      <div className="flex items-center justify-center border-b border-[#262626] bg-[#111111] py-4">
        <Link href="/" className="flex items-center gap-3">
          <Image
            src="/brand/inuka-business-emblema.png"
            alt="INUKA Business"
            width={96}
            height={96}
            className="h-11 w-11 object-contain"
          />
          <span className="font-light tracking-wide text-[#D4A017]">Angola</span>
        </Link>
      </div>
      {children}
    </div>
  );
}
