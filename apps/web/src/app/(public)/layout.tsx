import Header from "@/components/Header";
import Footer from "@/components/Footer";

export default function PublicLayout({ children }: { children: React.ReactNode }) {
  return (
    <>
      <Header />
      {/* O `body` é uma coluna flex (`min-h-full flex flex-col`). Um `<main>`
          com `mx-auto` como filho directo de um contentor flex deixa de
          esticar e passa a medir-se pelo conteúdo (fit-content): com uma fila
          horizontal dentro (categorias, «Comprar novamente») ficava com a
          largura toda do conteúdo e o telemóvel via o site cortado à direita.
          Este bloco normal devolve ao `<main>` a largura da viewport. */}
      <div className="min-w-0 flex-1">{children}</div>
      <Footer />
    </>
  );
}
