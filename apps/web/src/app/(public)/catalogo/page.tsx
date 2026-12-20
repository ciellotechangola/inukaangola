import Link from "next/link";
import { ChevronDown, SlidersHorizontal, X } from "lucide-react";
import { createClientServer } from "@/lib/supabase-server";
import ProductCard, { fotoPrincipal, precoEfetivo } from "@/components/ProductCard";
import ComprarNovamente from "@/components/ComprarNovamente";
import OrdenarCatalogo from "@/components/OrdenarCatalogo";
import PesquisaCatalogo from "@/components/catalogo/PesquisaCatalogo";
import { produtosComprados } from "@/lib/recompras";
import { stockDosProdutos } from "@/lib/stock";
import { precosDeCampanha, provinciaDoVisitante } from "@/lib/promocoes-server";
import { ordenarCatalogo } from "@/lib/ordenacao-catalogo";
import { pesquisarCatalogo, sugestoesDePesquisa } from "@/lib/pesquisa-catalogo";
import type { Category, Product } from "@/types";

export const dynamic = "force-dynamic";

type ProdutoComEstoque = Product;

const ORDENS = [
  { chave: "relevancia", etiqueta: "Relevância" },
  { chave: "preco-asc", etiqueta: "Preço ↑" },
  { chave: "preco-desc", etiqueta: "Preço ↓" },
  { chave: "novidades", etiqueta: "Novidades" },
] as const;

const FAIXAS = [
  { chave: "ate-10", etiqueta: "Até 10 000 Kz", min: undefined, max: 10_000 },
  { chave: "10-20", etiqueta: "10 000 – 20 000 Kz", min: 10_000, max: 20_000 },
  { chave: "20-30", etiqueta: "20 000 – 30 000 Kz", min: 20_000, max: 30_000 },
  { chave: "mais-30", etiqueta: "Mais de 30 000 Kz", min: 30_000, max: undefined },
] as const;

function numero(valor: string | string[] | undefined): number | undefined {
  const bruto = Array.isArray(valor) ? valor[0] : valor;
  if (!bruto) return undefined;
  const n = Number(bruto);
  return Number.isFinite(n) && n >= 0 ? n : undefined;
}

function texto(valor: string | string[] | undefined): string | undefined {
  const bruto = Array.isArray(valor) ? valor[0] : valor;
  return bruto && bruto.trim() ? bruto.trim() : undefined;
}

function disponibilidade(stock: Map<string, number>, id: string): number | null {
  return stock.get(id) ?? null;
}

const CHIP_BASE =
  "inline-flex shrink-0 items-center whitespace-nowrap rounded-full border px-3.5 py-1.5 text-xs transition";
const CHIP_ATIVO = "border-[#D4A017] bg-[#D4A017] font-semibold text-[#111111]";
const CHIP_INATIVO =
  "border-[#2E2E2E] bg-[#161616] text-[#C9C9C9] hover:border-[#D4A017]/60 hover:text-[#D4A017]";

export default async function CatalogPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const sp = await searchParams;
  const supabase = await createClientServer();

  const cat = texto(sp.cat);
  const min = numero(sp.min);
  const max = numero(sp.max);
  const soPromocao = texto(sp.promo) === "1";
  const soDisponiveis = texto(sp.disp) === "1";
  /** Termo livre escrito na caixa de pesquisa. */
  const termo = texto(sp.q);
  /** Gama da perfumaria Classic: Grey, Blue, Red ou Pink. */
  const gama = texto(sp.faixa);
  const ordem = (texto(sp.ordem) ?? "relevancia") as (typeof ORDENS)[number]["chave"];

  const categoriasRes = await supabase
    .from("categories")
    .select("*")
    .eq("is_active", true)
    .order("sort_order");
  const categorias = (categoriasRes.data ?? []) as Category[];

  const categoriaAtual = cat ? categorias.find((c) => c.slug === cat) : undefined;

  // ---------------------------------------------------------------- consulta
  let consulta = supabase
    .from("products")
    .select("*, category:categories(*), images:product_images(*)")
    .eq("is_active", true);

  // Categoria inexistente não deve devolver o catálogo inteiro como se nada
  // fosse — devolve vazio, para se ver que o filtro não existe.
  if (cat) {
    consulta = consulta.eq(
      "category_id",
      categoriaAtual?.id ?? "00000000-0000-0000-0000-000000000000"
    );
  }
  // «Só promoções» passou a ser decidido depois de saber o preço de campanha:
  // um produto pode estar em campanha sem ter `promotional_price` gravado.

  // O preço que o cliente paga é `promotional_price` quando existe, senão
  // `official_price`. Filtrar só por `official_price` mostrava produtos fora
  // do intervalo escolhido.
  if (min !== undefined) {
    consulta = consulta.or(
      `and(promotional_price.is.null,official_price.gte.${min}),and(promotional_price.not.is.null,promotional_price.gte.${min})`
    );
  }
  if (max !== undefined) {
    consulta = consulta.or(
      `and(promotional_price.is.null,official_price.lte.${max}),and(promotional_price.not.is.null,promotional_price.lte.${max})`
    );
  }

  const { data, error } = await consulta;
  let produtos = ((data ?? []) as ProdutoComEstoque[]).filter(Boolean);
  if (error) produtos = [];

  // Gamas da perfumaria Classic (Grey, Blue, Red, Pink). A lista sai do que a
  // categoria trouxe — só aparece quando há produtos com `gama` no
  // `commercial_info`, por isso nenhuma outra categoria ganha filtros a mais.
  const gamaDe = (p: ProdutoComEstoque): string | null => {
    const valor = p.commercial_info?.gama;
    return typeof valor === "string" && valor.trim() ? valor : null;
  };
  // Ordem fixa das gamas do catálogo (as que existirem); as desconhecidas vão
  // para o fim por ordem alfabética, para nunca esconder um valor novo.
  const ORDEM_GAMAS = ["Grey", "Blue", "Red", "Pink"];
  const gamas = [...new Set(produtos.map(gamaDe).filter((g): g is string => Boolean(g)))].sort(
    (a, b) => {
      const ia = ORDEM_GAMAS.indexOf(a);
      const ib = ORDEM_GAMAS.indexOf(b);
      if (ia !== -1 || ib !== -1) return (ia === -1 ? 99 : ia) - (ib === -1 ? 99 : ib);
      return a.localeCompare(b, "pt");
    }
  );
  if (gama) produtos = produtos.filter((p) => gamaDe(p) === gama);

  // ------------------------------------------------- comprar novamente
  // Cliente com sessão: os últimos produtos que comprou (encomendas do site e
  // vendas registadas por um colaborador). Servem para a faixa de recompra e
  // para marcar os cartões na grelha.
  const {
    data: { user },
  } = await supabase.auth.getUser();
  const comprados = user ? await produtosComprados(user.id, 6) : [];
  const idsComprados = new Set(comprados.map((p) => p.id));

  // Stock numa só chamada, para a grelha e para a faixa de recompra. Vem de
  // uma função pública: um visitante sem conta também tem de ver «Esgotado».
  const stock = await stockDosProdutos(supabase, [
    ...new Set([...produtos.map((p) => p.id), ...comprados.map((p) => p.id)]),
  ]);

  // Preço de campanha válido na província de quem está a ver. Sem sessão só
  // contam as campanhas nacionais — a promoção do Uíge não aparece em Luanda.
  const provinciaId = await provinciaDoVisitante();
  const precos = await precosDeCampanha(
    [...new Set([...produtos.map((p) => p.id), ...comprados.map((p) => p.id)])],
    provinciaId
  );

  const precoDe = (p: ProdutoComEstoque) => precos.get(p.id)?.final ?? precoEfetivo(p);
  const campanhaDe = (p: ProdutoComEstoque) => {
    const c = precos.get(p.id);
    return c && c.final < c.base ? { preco: c.final, nome: c.promocaoNome } : null;
  };

  // Só promoções: fica quem está mais barato do que o preço oficial, venha o
  // desconto da campanha ou do `promotional_price` do produto.
  if (soPromocao) {
    produtos = produtos.filter((p) => precoDe(p) < Number(p.official_price));
  }

  // Só disponíveis: esgotado é `0`. Sem stock conhecido (`null`) o produto
  // fica — nesse caso a loja confirma a disponibilidade ao finalizar, e
  // esconder um produto que pode existir é pior do que mostrá-lo.
  if (soDisponiveis) {
    produtos = produtos.filter((p) => {
      const unidades = disponibilidade(stock, p.id);
      return unidades === null || unidades > 0;
    });
  }

  // A partir daqui a lista é o **universo** da pesquisa: já tem categoria,
  // preço, promoção e stock aplicados, mas ainda não tem o texto. As sugestões
  // saem daqui, para não proporem um produto que os filtros acabaram de tirar.
  const universo = produtos;

  // A pesquisa entra depois dos filtros: o termo não os substitui, refina-os.
  // Quando há termo, a «Relevância» passa a ser a pontuação do termo — quem
  // escreveu «perfume» quer à frente o perfume, não o creme que o menciona.
  produtos = termo
    ? pesquisarCatalogo(universo, termo, (p) => ({
        nome: p.name,
        sku: p.sku,
        categoria: p.category?.name ?? null,
        descricao: p.description,
      }))
    : universo;

  produtos = [...produtos].sort((a, b) => {
    if (ordem === "preco-asc") return precoDe(a) - precoDe(b);
    if (ordem === "preco-desc") return precoDe(b) - precoDe(a);
    if (ordem === "novidades") return (b.created_at ?? "").localeCompare(a.created_at ?? "");
    return 0;
  });

  // A ordem de abertura do catálogo: perfumes, depois cremes, depois o resto.
  // Só na «Relevância» — as outras opções são escolhas explícitas do visitante
  // («Preço ↑» tem de ser preço, não preço dentro de perfumes) e a regra está
  // num sítio só (`lib/ordenacao-catalogo`), partilhada com o catálogo de
  // grosso. Dentro de cada grupo a ordem que veio da base fica como está.
  // Com um termo escrito não se reordena: a pontuação da pesquisa manda.
  if (ordem === "relevancia" && !termo) {
    produtos = ordenarCatalogo(produtos, (p) => ({ nome: p.name, categoria: p.category }));
  }

  // ------------------------------------------------------------------- links
  function hrefCom(over: Record<string, string | undefined>) {
    const params = new URLSearchParams();
    const atual: Record<string, string | undefined> = {
      cat,
      min: min?.toString(),
      max: max?.toString(),
      promo: soPromocao ? "1" : undefined,
      disp: soDisponiveis ? "1" : undefined,
      q: termo,
      faixa: gama,
      ordem: ordem === "relevancia" ? undefined : ordem,
      ...over,
    };
    for (const [k, v] of Object.entries(atual)) if (v) params.set(k, v);
    const qs = params.toString();
    return qs ? `/catalogo?${qs}` : "/catalogo";
  }

  const temFiltro = Boolean(
    cat || soPromocao || soDisponiveis || termo || gama || min !== undefined || max !== undefined
  );

  // Filtros activos em pastilhas removíveis — o cliente vê o que está a
  // limitar a lista e tira um filtro com um toque, sem abrir o painel.
  const filtrosAtivos: { rotulo: string; href: string }[] = [];
  if (categoriaAtual) {
    filtrosAtivos.push({ rotulo: categoriaAtual.name, href: hrefCom({ cat: undefined }) });
  }
  const faixaAtual = FAIXAS.find((f) => min === f.min && max === f.max);
  if (faixaAtual) {
    filtrosAtivos.push({
      rotulo: faixaAtual.etiqueta,
      href: hrefCom({ min: undefined, max: undefined }),
    });
  } else if (min !== undefined || max !== undefined) {
    filtrosAtivos.push({
      rotulo: `Preço ${min !== undefined ? min : "0"}–${max !== undefined ? max : "…"} Kz`,
      href: hrefCom({ min: undefined, max: undefined }),
    });
  }
  if (soPromocao) {
    filtrosAtivos.push({ rotulo: "Com desconto", href: hrefCom({ promo: undefined }) });
  }
  if (soDisponiveis) {
    filtrosAtivos.push({ rotulo: "Disponíveis", href: hrefCom({ disp: undefined }) });
  }
  if (termo) {
    filtrosAtivos.push({ rotulo: `«${termo}»`, href: hrefCom({ q: undefined }) });
  }
  if (gama) {
    filtrosAtivos.push({ rotulo: `Gama ${gama}`, href: hrefCom({ faixa: undefined }) });
  }

  // Sugestões para a pesquisa vazia: as categorias que têm produtos e as
  // palavras que o catálogo realmente repete. Nada de inventar correcções.
  const sugestoes = sugestoesDePesquisa(
    [...new Set(universo.map((p) => p.category?.name).filter(Boolean) as string[])],
    universo.map((p) => p.name)
  );

  const filtros = (
    <div className="space-y-7">
      <div>
        <h2 className="mb-3 text-[11px] font-semibold uppercase tracking-wider text-[#6F6F6F]">
          Categorias
        </h2>
        <ul className="space-y-1">
          <li>
            <Link
              href={hrefCom({ cat: undefined, faixa: undefined })}
              className={`block rounded-md px-2 py-1.5 text-sm transition ${
                cat
                  ? "text-[#A3A3A3] hover:bg-[#1A1A1A] hover:text-[#E5E5E5]"
                  : "bg-[#D4A017]/10 text-[#D4A017]"
              }`}
            >
              Todas
            </Link>
          </li>
          {categorias.map((c) => (
            <li key={c.id}>
              <Link
                href={hrefCom({ cat: c.slug, faixa: undefined })}
                className={`block rounded-md px-2 py-1.5 text-sm transition ${
                  cat === c.slug
                    ? "bg-[#D4A017]/10 text-[#D4A017]"
                    : "text-[#A3A3A3] hover:bg-[#1A1A1A] hover:text-[#E5E5E5]"
                }`}
              >
                {c.name}
              </Link>
            </li>
          ))}
        </ul>
      </div>

      <div>
        <h2 className="mb-3 text-[11px] font-semibold uppercase tracking-wider text-[#6F6F6F]">
          Preço
        </h2>
        <ul className="space-y-1">
          {FAIXAS.map((f) => {
            const ativo = min === f.min && max === f.max;
            return (
              <li key={f.chave}>
                <Link
                  href={hrefCom({
                    min: ativo ? undefined : f.min?.toString(),
                    max: ativo ? undefined : f.max?.toString(),
                  })}
                  className={`block rounded-md px-2 py-1.5 text-sm transition ${
                    ativo
                      ? "bg-[#D4A017]/10 text-[#D4A017]"
                      : "text-[#A3A3A3] hover:bg-[#1A1A1A] hover:text-[#E5E5E5]"
                  }`}
                >
                  {f.etiqueta}
                </Link>
              </li>
            );
          })}
        </ul>
      </div>

      <div>
        <h2 className="mb-3 text-[11px] font-semibold uppercase tracking-wider text-[#6F6F6F]">
          Promoções
        </h2>
        <Link
          href={hrefCom({ promo: soPromocao ? undefined : "1" })}
          className={`inline-flex items-center gap-2 rounded-md px-2 py-1.5 text-sm transition ${
            soPromocao
              ? "bg-[#D4A017]/10 text-[#D4A017]"
              : "text-[#A3A3A3] hover:bg-[#1A1A1A] hover:text-[#E5E5E5]"
          }`}
        >
          <span
            className={`h-3.5 w-3.5 rounded border ${
              soPromocao ? "border-[#D4A017] bg-[#D4A017]" : "border-[#4A4A4A]"
            }`}
          />
          Só com desconto
        </Link>
      </div>

      <div>
        <h2 className="mb-3 text-[11px] font-semibold uppercase tracking-wider text-[#6F6F6F]">
          Disponibilidade
        </h2>
        <Link
          href={hrefCom({ disp: soDisponiveis ? undefined : "1" })}
          className={`inline-flex items-center gap-2 rounded-md px-2 py-1.5 text-sm transition ${
            soDisponiveis
              ? "bg-[#D4A017]/10 text-[#D4A017]"
              : "text-[#A3A3A3] hover:bg-[#1A1A1A] hover:text-[#E5E5E5]"
          }`}
        >
          <span
            className={`h-3.5 w-3.5 rounded border ${
              soDisponiveis ? "border-[#D4A017] bg-[#D4A017]" : "border-[#4A4A4A]"
            }`}
          />
          Só disponíveis
        </Link>
        <p className="mt-1.5 px-2 text-[11px] leading-relaxed text-[#525252]">
          Esconde o que está esgotado.
        </p>
      </div>

      {temFiltro && (
        <Link
          href="/catalogo"
          className="inline-block text-xs text-[#D4A017] underline-offset-4 hover:underline"
        >
          Limpar filtros
        </Link>
      )}
    </div>
  );

  return (
    <main className="mx-auto max-w-7xl px-4 py-5 sm:py-8">
      <nav className="mb-3 flex min-w-0 items-center gap-2 text-xs text-[#6F6F6F] sm:mb-5">
        <Link href="/" className="shrink-0 transition hover:text-[#D4A017]">
          Início
        </Link>
        <span className="shrink-0">/</span>
        {categoriaAtual ? (
          <>
            <Link href="/catalogo" className="shrink-0 transition hover:text-[#D4A017]">
              Catálogo
            </Link>
            <span className="shrink-0">/</span>
            <span className="truncate text-[#A3A3A3]">{categoriaAtual.name}</span>
          </>
        ) : (
          <span className="truncate text-[#A3A3A3]">Catálogo</span>
        )}
      </nav>

      {/* Cabeçalho: título e contagem. No telemóvel a ordenação vem numa linha
          própria (select nativo); a partir de `sm` são pastilhas à direita. */}
      <div className="mb-4 flex min-w-0 flex-col gap-3 sm:mb-5 sm:flex-row sm:flex-wrap sm:items-end sm:justify-between sm:gap-4">
        <div className="min-w-0">
          <h1 className="text-[26px] font-light leading-tight tracking-tight text-[#F5F5F5] sm:text-3xl">
            {categoriaAtual ? categoriaAtual.name : "Catálogo"}
          </h1>
          <p className="mt-1 text-xs text-[#7A7A7A] sm:mt-1.5 sm:text-sm">
            {termo ? (
              <>
                {produtos.length === 0
                  ? "Sem resultados"
                  : `${produtos.length} ${produtos.length === 1 ? "resultado" : "resultados"}`}
                {" para "}
                <span className="text-[#D4A017]">«{termo}»</span>
                {" · "}
                <Link
                  href={hrefCom({ q: undefined })}
                  className="underline underline-offset-4 transition hover:text-[#D4A017]"
                >
                  limpar pesquisa
                </Link>
              </>
            ) : produtos.length === 0 ? (
              "Nenhum produto encontrado."
            ) : produtos.length === 1 ? (
              `1 produto${categoriaAtual ? ` em ${categoriaAtual.name}` : " disponível"}`
            ) : (
              `${produtos.length} produtos${categoriaAtual ? ` em ${categoriaAtual.name}` : " disponíveis"}`
            )}
          </p>
        </div>

        <OrdenarCatalogo
          atual={ordem}
          opcoes={ORDENS.map((o) => ({
            chave: o.chave,
            etiqueta: o.etiqueta,
            href: hrefCom({ ordem: o.chave === "relevancia" ? undefined : o.chave }),
          }))}
        />

        <div className="hidden items-center gap-1.5 sm:flex sm:flex-wrap">
          <span className="mr-1 shrink-0 text-[11px] uppercase tracking-wider text-[#5A5A5A]">
            Ordenar
          </span>
          {ORDENS.map((o) => (
            <Link
              key={o.chave}
              href={hrefCom({ ordem: o.chave === "relevancia" ? undefined : o.chave })}
              className={`shrink-0 whitespace-nowrap rounded-full border px-3 py-1 text-xs transition ${
                ordem === o.chave
                  ? "border-[#D4A017] text-[#D4A017]"
                  : "border-[#333] text-[#8A8A8A] hover:border-[#D4A017]/60 hover:text-[#D4A017]"
              }`}
            >
              {o.etiqueta}
            </Link>
          ))}
        </div>
      </div>

      {/* A pesquisa fica acima da grelha e antes dos filtros: escrever um termo
          e escolher um filtro são o mesmo gesto — «mostra-me o que quero,
          agora». As sugestões saem do universo já filtrado, para não propor
          um produto que os filtros activos acabaram de esconder. */}
      <div className="mb-4 sm:mb-5">
        <PesquisaCatalogo
          termo={termo ?? ""}
          sugestoes={universo.map((p) => ({
            id: p.id,
            nome: p.name,
            sku: p.sku,
            categoria: p.category?.name ?? null,
            preco: precoDe(p),
            imagem: fotoPrincipal(p),
          }))}
          filtros={{
            cat,
            min: min?.toString(),
            max: max?.toString(),
            promo: soPromocao ? "1" : undefined,
            disp: soDisponiveis ? "1" : undefined,
            faixa: gama,
            ordem: ordem === "relevancia" ? undefined : ordem,
          }}
        />
      </div>

      {/* Categorias reais da base, numa fila que desliza no telemóvel. O
          contentor tem o seu próprio `overflow-x-auto` e `min-w-0`: a fila
          nunca estica a página. */}
      <div className="-mx-4 mb-4 min-w-0 max-w-[calc(100%+2rem)] overflow-x-auto px-4 pb-1 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden sm:mx-0 sm:mb-6 sm:max-w-none sm:px-0">
        <div className="flex w-max gap-2">
          <Link
            href={hrefCom({ cat: undefined, faixa: undefined })}
            aria-current={!cat ? "page" : undefined}
            className={`${CHIP_BASE} ${!cat ? CHIP_ATIVO : CHIP_INATIVO}`}
          >
            Todos
          </Link>
          {categorias.map((c) => (
            <Link
              key={c.id}
              href={hrefCom({ cat: c.slug, faixa: undefined })}
              aria-current={cat === c.slug ? "page" : undefined}
              className={`${CHIP_BASE} ${cat === c.slug ? CHIP_ATIVO : CHIP_INATIVO}`}
            >
              {c.name}
            </Link>
          ))}
        </div>
      </div>

      {/* Gamas da perfumaria Classic: Grey, Blue, Red e Pink. Só aparecem
          quando a categoria tem produtos com gama (Classic Feminino e
          Classic Masculino) — nas outras não muda nada. */}
      {gamas.length > 0 && (
        <div className="-mx-4 mb-4 min-w-0 max-w-[calc(100%+2rem)] overflow-x-auto px-4 pb-1 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden sm:mx-0 sm:mb-6 sm:max-w-none sm:px-0">
          <div className="flex w-max items-center gap-2">
            <span className="mr-1 shrink-0 text-[11px] uppercase tracking-wider text-[#5A5A5A]">
              Gama
            </span>
            <Link
              href={hrefCom({ faixa: undefined })}
              aria-current={!gama ? "page" : undefined}
              className={`${CHIP_BASE} ${!gama ? CHIP_ATIVO : CHIP_INATIVO}`}
            >
              Todas
            </Link>
            {gamas.map((g) => (
              <Link
                key={g}
                href={hrefCom({ faixa: g })}
                aria-current={gama === g ? "page" : undefined}
                className={`${CHIP_BASE} ${gama === g ? CHIP_ATIVO : CHIP_INATIVO}`}
              >
                {g}
              </Link>
            ))}
          </div>
        </div>
      )}

      <ComprarNovamente
        produtos={comprados.map((p) => ({
          id: p.id,
          name: p.name,
          price: precoDe(p),
          image: fotoPrincipal(p),
          disponivel: disponibilidade(stock, p.id),
        }))}
      />

      {filtrosAtivos.length > 0 && (
        <div className="mb-4 flex flex-wrap items-center gap-2">
          {filtrosAtivos.map((f) => (
            <Link
              key={f.rotulo}
              href={f.href}
              aria-label={`Remover filtro ${f.rotulo}`}
              className="inline-flex max-w-full items-center gap-1.5 rounded-full border border-[#D4A017]/40 bg-[#D4A017]/10 px-3 py-1.5 text-[11px] font-medium text-[#E8C15A] transition hover:border-[#D4A017] hover:text-[#FFD76A]"
            >
              <span className="truncate">{f.rotulo}</span>
              <X className="h-3 w-3 shrink-0" />
            </Link>
          ))}
          <Link
            href="/catalogo"
            className="px-1 text-[11px] text-[#8A8A8A] underline-offset-4 transition hover:text-[#D4A017] hover:underline"
          >
            Limpar tudo
          </Link>
        </div>
      )}

      <div className="lg:grid lg:grid-cols-[220px_minmax(0,1fr)] lg:items-start lg:gap-8">
        {/* Filtros no telemóvel: <details> nativo, sem JavaScript. */}
        <aside className="mb-4 min-w-0 sm:mb-6 lg:sticky lg:top-24 lg:mb-0 lg:self-start">
          <details className="group rounded-2xl border border-[#262626] bg-[#121212] px-3.5 py-3 lg:hidden">
            <summary className="flex cursor-pointer list-none items-center gap-2 text-sm font-medium text-[#E5E5E5] [&::-webkit-details-marker]:hidden">
              <SlidersHorizontal className="h-4 w-4 text-[#D4A017]" />
              Filtros
              <span className="ml-auto flex items-center gap-2">
                {filtrosAtivos.length > 0 && (
                  <span className="rounded-full bg-[#D4A017]/15 px-2 py-0.5 text-[10px] font-medium text-[#D4A017]">
                    {filtrosAtivos.length} {filtrosAtivos.length === 1 ? "activo" : "activos"}
                  </span>
                )}
                <ChevronDown className="h-4 w-4 text-[#6F6F6F] transition group-open:rotate-180" />
              </span>
            </summary>
            <div className="mt-4">{filtros}</div>
          </details>
          <div className="hidden lg:block">{filtros}</div>
        </aside>

        <div className="min-w-0">
          {produtos.length === 0 ? (
            <div className="rounded-2xl border border-[#262626] bg-[#141414] p-6 text-center sm:p-12">
              <p className="text-sm text-[#C9C9C9] sm:text-base">
                {termo
                  ? `Nenhum produto corresponde a «${termo}».`
                  : temFiltro
                    ? "Nenhum produto corresponde aos filtros escolhidos."
                    : "Nenhum produto disponível de momento."}
              </p>
              <p className="mt-2 text-xs text-[#7A7A7A] sm:text-sm">
                {termo
                  ? "Verifique a escrita ou comece por uma das sugestões abaixo."
                  : temFiltro
                    ? "Experimente alargar o intervalo de preço ou escolher outra categoria."
                    : "Os produtos aparecem aqui assim que a gerência os cadastrar."}
              </p>

              {/* Uma pesquisa sem resultados não pode ser um beco sem saída:
                  mostra-se o que o catálogo tem, com o termo escrito por quem
                  procura. As sugestões saem dos dados, não de uma lista fixa. */}
              {termo && sugestoes.length > 0 && (
                <div className="mt-6">
                  <p className="text-[10px] font-semibold uppercase tracking-[0.14em] text-[#5A5A5A]">
                    Talvez procure
                  </p>
                  <div className="mt-3 flex flex-wrap justify-center gap-2">
                    {sugestoes.map((s) => (
                      <Link
                        key={s}
                        href={hrefCom({ q: s })}
                        className="rounded-full border border-[#333] px-3 py-1.5 text-xs text-[#C9C9C9] transition hover:border-[#D4A017]/60 hover:text-[#D4A017]"
                      >
                        {s}
                      </Link>
                    ))}
                  </div>
                </div>
              )}

              {temFiltro && (
                <Link
                  href="/catalogo"
                  className="mt-6 inline-block rounded-lg border border-[#D4A017] px-5 py-2 text-sm font-medium text-[#D4A017] transition hover:bg-[#D4A017] hover:text-[#111111]"
                >
                  Limpar filtros
                </Link>
              )}
            </div>
          ) : (
            <div className="grid min-w-0 grid-cols-2 items-stretch gap-2.5 sm:grid-cols-3 sm:gap-4 xl:grid-cols-4">
              {produtos.map((p, i) => (
                <ProductCard
                  key={p.id}
                  product={p}
                  disponivel={disponibilidade(stock, p.id)}
                  jaComprou={idsComprados.has(p.id)}
                  campanha={campanhaDe(p)}
                  prioridade={i < 4}
                />
              ))}
            </div>
          )}
        </div>
      </div>
    </main>
  );
}
