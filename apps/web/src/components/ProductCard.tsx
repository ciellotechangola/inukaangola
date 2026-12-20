import Link from "next/link";
import FotoProduto from "@/components/produto/FotoProduto";
import BotaoAdicionar from "@/components/carrinho/BotaoAdicionar";
import { formatCurrency } from "@/lib/utils";
import type { Product } from "@/types";

/** Desconto em percentagem inteira. 0 quando não há promoção válida. */
export function percentagemDesconto(product: Product): number {
  return descontoDe(Number(product.official_price), precoEfetivo(product));
}

/** Desconto de um preço sobre outro. 0 quando não há vantagem nenhuma. */
export function descontoDe(oficial: number, preco: number): number {
  if (!oficial || !Number.isFinite(oficial) || preco >= oficial) return 0;
  return Math.round((1 - preco / oficial) * 100);
}

/** Preço que o cliente paga. A base manda: promoção quando existe. */
export function precoEfetivo(product: Product): number {
  return Number(product.promotional_price ?? product.official_price);
}

/**
 * Fotografia de capa.
 *
 * Um produto pode ter várias; a que o representa é a marcada `is_primary`.
 * Sem marca (dados antigos) vale a primeira por `sort_order`.
 */
export function fotoPrincipal(product: Product): string | null {
  const imagens = product.images ?? [];
  const capa =
    imagens.find((i) => i.is_primary && i.url) ??
    [...imagens].sort((a, b) => (a.sort_order ?? 0) - (b.sort_order ?? 0))[0];
  return capa?.url ?? null;
}

/**
 * Primeira frase da descrição, para o cartão.
 *
 * Não se inventa texto: quando o produto não tem descrição devolve `null` e o
 * cartão não reserva a linha. Tira-se apenas o cabeçalho repetido «Descrição
 * do produto» que alguns registos antigos trazem no início.
 */
export function descricaoCurta(product: Product): string | null {
  const bruto = (product.description ?? "").replace(/\s+/g, " ").trim();
  if (!bruto) return null;
  const limpo = bruto.replace(/^descri[cç][ãa]o do produto[\s:–—-]*/i, "").trim();
  return limpo || null;
}

interface Props {
  product: Product;
  /** Unidades disponíveis; `null` = desconhecido, `0` = esgotado. */
  disponivel?: number | null;
  prioridade?: boolean;
  /** O cliente já comprou este produto — mostra a marca de recompra. */
  jaComprou?: boolean;
  /**
   * Preço de campanha já resolvido para a província de quem está a ver
   * (`precos_efetivos`). Sem isto o cartão mostra o preço do produto — que é
   * o correcto para quem não tem província ou quando não há campanha.
   */
  campanha?: { preco: number; nome: string | null } | null;
}

export default function ProductCard({
  product,
  disponivel = null,
  prioridade = false,
  jaComprou = false,
  campanha = null,
}: Props) {
  const preco = campanha ? campanha.preco : precoEfetivo(product);
  const desconto = descontoDe(Number(product.official_price), preco);
  const imagem = fotoPrincipal(product);
  const esgotado = disponivel === 0;
  const variasFotos = (product.images?.filter((i) => i.url).length ?? 0) > 1;
  const descricao = descricaoCurta(product);

  // Só se mostra aviso quando há algo a dizer (esgotado, stock por confirmar ou
  // últimas unidades). Produto com stock normal não leva frase «Em stock».
  const estadoStock = esgotado
    ? { ponto: "bg-[#DC2626]", texto: "Esgotado", cor: "text-[#F87171]" }
    : disponivel === null
      ? { ponto: "bg-[#A3A3A3]", texto: "Stock a confirmar", cor: "text-[#A3A3A3]" }
      : disponivel <= 3
        ? {
            ponto: "bg-[#F59E0B]",
            texto:
              disponivel === 1 ? "Última unidade" : `Últimas ${disponivel} unidades`,
            cor: "text-[#FBBF24]",
          }
        : null;

  return (
    // O cartão é um <article>, não um <Link>: o botão de adicionar tem de ser
    // clicável sem abrir a página do produto. Só a fotografia e o nome são
    // links — o resto é conteúdo e o botão.
    <article className="group flex h-full w-full min-w-0 flex-col overflow-hidden rounded-2xl border border-[#232323] bg-[linear-gradient(180deg,#171717_0%,#101010_100%)] shadow-[0_1px_0_0_rgba(255,255,255,0.04)_inset,0_18px_38px_-26px_rgba(0,0,0,0.95)] transition duration-300 hover:border-[#D4A017]/45 hover:shadow-[0_1px_0_0_rgba(255,255,255,0.06)_inset,0_26px_48px_-22px_rgba(212,160,23,0.25)]">
      <Link
        href={`/produto/${product.id}`}
        aria-label={product.name}
        className="block rounded-t-2xl focus:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-[#D4A017]"
      >
        {/* A fotografia vive no painel branco de `FotoProduto` — quadrado,
            centrado e com `object-contain`. `aspect-ratio: 1/1` no painel
            reserva o espaço antes de a imagem carregar (sem CLS) e `contain`
            garante que o frasco nunca é cortado nem esticado. */}
        <div className="p-1.5 sm:p-2">
          <FotoProduto
            src={imagem}
            alt={product.name}
            raio="lg"
            respiro="normal"
            prioridade={prioridade}
            sizes="(max-width: 640px) 46vw, (max-width: 1024px) 30vw, 22vw"
            classNameImagem="transition duration-500 group-hover:scale-[1.04] sm:p-3"
          >
            <div className="absolute left-1.5 top-1.5 z-10 flex flex-col items-start gap-1 sm:left-2 sm:top-2">
              {desconto > 0 && (
                <span className="rounded-full bg-[#D4A017] px-1.5 py-0.5 text-[10px] font-bold leading-tight text-[#111111] shadow-sm sm:px-2 sm:text-[11px]">
                  -{desconto}%
                </span>
              )}
              {product.is_new && (
                <span className="rounded-full bg-[#111111]/85 px-1.5 py-0.5 text-[10px] font-medium leading-tight text-[#D4A017] backdrop-blur-sm sm:px-2 sm:text-[11px]">
                  Novo
                </span>
              )}
            </div>

            {jaComprou && !esgotado && (
              <span className="absolute right-1.5 top-1.5 z-10 rounded-full bg-[#111111]/85 px-1.5 py-0.5 text-[9px] font-medium leading-tight text-[#D4A017] backdrop-blur-sm sm:right-2 sm:top-2 sm:px-2 sm:text-[10px]">
                Já comprou
              </span>
            )}

            {esgotado && (
              <div className="absolute inset-0 z-10 flex items-center justify-center bg-white/70 backdrop-blur-[1px]">
                <span className="rounded-full bg-[#111111]/85 px-2.5 py-1 text-[11px] font-medium text-[#F5F5F5] sm:px-3 sm:text-xs">
                  Esgotado
                </span>
              </div>
            )}

            {/* Sinal de que há mais do que uma fotografia — a página do produto
                desliza entre elas. */}
            {variasFotos && (
              <span className="absolute bottom-1.5 right-1.5 z-10 rounded-full bg-[#111111]/80 px-1.5 py-0.5 text-[9px] font-medium text-[#E5E5E5] backdrop-blur-sm sm:text-[10px]">
                {(product.images ?? []).filter((i) => i.url).length} fotos
              </span>
            )}
          </FotoProduto>
        </div>
      </Link>

      <div className="flex min-w-0 flex-1 flex-col px-2.5 pb-2.5 pt-1 sm:px-3.5 sm:pb-3.5 sm:pt-1.5">
        {product.category?.name && (
          <p className="truncate text-[9.5px] uppercase tracking-wider text-[#7A7A7A] sm:text-[10.5px]">
            {product.category.name}
          </p>
        )}

        <Link
          href={`/produto/${product.id}`}
          className="mt-0.5 block rounded focus:outline-none focus-visible:ring-2 focus-visible:ring-[#D4A017]/60"
        >
          <h3 className="line-clamp-2 break-words text-[13px] font-medium leading-snug text-[#EDEDED] transition group-hover:text-[#D4A017] sm:text-sm">
            {product.name}
          </h3>
        </Link>

        {/* Descrição curta: duas linhas com altura reservada para os botões
            ficarem alinhados na mesma linha em todos os cartões. Sem descrição
            fica o espaço vazio — não se inventa texto. */}
        <p
          className="mt-1 line-clamp-2 min-h-[2.3em] break-words text-[10.5px] leading-[1.15] text-[#7A7A7A] sm:text-[11px]"
          aria-hidden={!descricao}
        >
          {descricao ?? ""}
        </p>

        <div className="mt-auto pt-2">
          <div className="flex min-w-0 flex-wrap items-baseline gap-x-1.5 gap-y-0.5">
            <span className="text-[15px] font-semibold leading-none text-[#D4A017] sm:text-base">
              {formatCurrency(preco)}
            </span>
            {desconto > 0 && (
              <span className="text-[11px] leading-none text-[#6F6F6F] line-through sm:text-xs">
                {formatCurrency(Number(product.official_price))}
              </span>
            )}
          </div>

          {estadoStock && (
            <p className={`mt-1.5 flex items-center gap-1.5 text-[10px] leading-tight sm:text-[10.5px] ${estadoStock.cor}`}>
              <span className={`inline-block h-1.5 w-1.5 shrink-0 rounded-full ${estadoStock.ponto}`} />
              <span className="truncate">{estadoStock.texto}</span>
            </p>
          )}

          <div className="mt-2">
            <BotaoAdicionar
              productId={product.id}
              name={product.name}
              price={preco}
              image={imagem}
              esgotado={esgotado}
              variante="cartao"
            />
          </div>
        </div>
      </div>
    </article>
  );
}
