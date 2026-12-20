"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { ArrowRight, Clock, Package, Search, X } from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import { normalizar, palavras, pesquisarCatalogo } from "@/lib/pesquisa-catalogo";

export interface SugestaoProduto {
  id: string;
  nome: string;
  sku: string | null;
  categoria: string | null;
  preco: number;
  /** Fotografia principal — miniatura real na lista de sugestões. */
  imagem?: string | null;
}

/** Onde ficam guardadas as últimas pesquisas deste dispositivo. */
const CHAVE_RECENTES = "inuka:catalogo:pesquisas";
const MAX_RECENTES = 5;

const ACENTOS: Record<string, string> = {
  a: "aáàâãä",
  e: "eéèêë",
  i: "iíìîï",
  o: "oóòôõö",
  u: "uúùûü",
  c: "cç",
  n: "nñ",
  y: "yýÿ",
};

/**
 * Realça no nome as letras que o cliente escreveu.
 *
 * A comparação é tolerante a acentos — escrever «creme» tem de acender o
 * «CRÈME» do nome —, por isso não se compara letra a letra: cada letra do
 * termo vira uma classe de caracteres com as suas variantes acentuadas. É o
 * que faz o realce cair no sítio certo sem deslocar índices.
 */
function realcar(nome: string, termo: string) {
  const tokens = palavras(termo).filter((t) => t.length > 1);
  if (tokens.length === 0) return nome;

  const corpo = tokens
    .map((t) =>
      [...t]
        .map((letra) => (ACENTOS[letra] ? `[${ACENTOS[letra]}]` : letra.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")))
        .join("")
    )
    .join("|");

  const partes = nome.split(new RegExp(`(${corpo})`, "gi"));
  return partes.map((parte, i) =>
    i % 2 === 1 ? (
      <mark key={i} className="bg-transparent font-semibold text-[#F0C24B]">
        {parte}
      </mark>
    ) : (
      <span key={i}>{parte}</span>
    )
  );
}

/**
 * PESQUISA DO CATÁLOGO — campo com sugestões ao vivo.
 *
 * O que faz disto uma pesquisa e não uma caixa de texto:
 *
 *   · **Sugere enquanto se escreve.** Os produtos que casam aparecem por
 *     relevância, com preço e categoria, e podem ser abertos directamente — o
 *     cliente não precisa de chegar à grelha para encontrar o que quer.
 *   · **Guarda as últimas pesquisas** neste dispositivo, para quem volta ao
 *     catálogo dias depois não recomeçar de zero.
 *   · **Teclado a sério**: ↑ ↓ percorrem, Enter abre, Esc fecha. Sem rato.
 *   · **Funciona sem JavaScript.** O campo vive dentro de um `<form
 *     method="get">` que leva os filtros escondidos; sem script, o Enter
 *     recarrega `/catalogo?q=…` com os filtros que estavam activos.
 */
export default function PesquisaCatalogo({
  termo,
  sugestoes,
  filtros,
}: {
  /** Termo activo, vindo do URL. */
  termo: string;
  /** Catálogo inteiro, para as sugestões. */
  sugestoes: SugestaoProduto[];
  /** Filtros activos, para não se perderem ao pesquisar. */
  filtros: Record<string, string | undefined>;
}) {
  const router = useRouter();
  const [texto, setTexto] = useState(termo);
  const [aberto, setAberto] = useState(false);
  const [ativo, setAtivo] = useState(-1);
  const [recentes, setRecentes] = useState<string[]>([]);
  const caixa = useRef<HTMLDivElement>(null);

  // As últimas pesquisas são deste dispositivo, não da conta: lêem-se depois da
  // montagem para o HTML do servidor não discordar do primeiro render.
  useEffect(() => {
    try {
      const bruto = window.localStorage.getItem(CHAVE_RECENTES);
      const lido = bruto ? (JSON.parse(bruto) as unknown) : [];
      if (Array.isArray(lido)) {
        // eslint-disable-next-line react-hooks/set-state-in-effect -- ler localStorage na montagem
        setRecentes(lido.filter((x): x is string => typeof x === "string").slice(0, MAX_RECENTES));
      }
    } catch {
      // Sem armazenamento: simplesmente não há recentes.
    }
  }, []);

  // Clicar fora fecha a lista. `pointerdown` e não `click`: fecha antes de o
  // botão de destino reagir, senão o clique era engolido.
  useEffect(() => {
    function fora(e: PointerEvent) {
      if (caixa.current && !caixa.current.contains(e.target as Node)) setAberto(false);
    }
    document.addEventListener("pointerdown", fora);
    return () => document.removeEventListener("pointerdown", fora);
  }, []);

  // O URL mudou (voltar atrás, limpar filtros): o campo acompanha.
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- sincronizar com o URL
    setTexto(termo);
  }, [termo]);

  const encontrados = useMemo(() => {
    const limpo = texto.trim();
    if (limpo.length < 2) return [];
    return pesquisarCatalogo(sugestoes, limpo, (p) => ({
      nome: p.nome,
      sku: p.sku,
      categoria: p.categoria,
    })).slice(0, 6);
  }, [texto, sugestoes]);

  const termoLimpo = texto.trim();
  const aMostrarRecentes = termoLimpo.length < 2 && recentes.length > 0;

  function guardarRecente(t: string) {
    const limpo = t.trim();
    if (limpo.length < 2) return;
    const lista = [limpo, ...recentes.filter((r) => normalizar(r) !== normalizar(limpo))].slice(
      0,
      MAX_RECENTES
    );
    setRecentes(lista);
    try {
      window.localStorage.setItem(CHAVE_RECENTES, JSON.stringify(lista));
    } catch {
      // Guardar é uma comodidade; falhar não pode travar a pesquisa.
    }
  }

  /** Constrói `/catalogo?…` mantendo categoria, preço, promoção e ordem. */
  function destino(t: string) {
    const params = new URLSearchParams();
    for (const [k, v] of Object.entries(filtros)) if (v) params.set(k, v);
    const limpo = t.trim();
    if (limpo) params.set("q", limpo);
    else params.delete("q");
    const qs = params.toString();
    return qs ? `/catalogo?${qs}` : "/catalogo";
  }

  function pesquisar(t: string) {
    guardarRecente(t);
    setAberto(false);
    setAtivo(-1);
    router.push(destino(t));
  }

  function abrirProduto(id: string) {
    guardarRecente(texto);
    setAberto(false);
    router.push(`/produto/${id}`);
  }

  function teclado(e: React.KeyboardEvent<HTMLInputElement>) {
    const linhas = encontrados.length;
    if (e.key === "Escape") {
      setAberto(false);
      setAtivo(-1);
      return;
    }
    if (e.key === "ArrowDown" && linhas > 0) {
      e.preventDefault();
      setAberto(true);
      setAtivo((i) => (i + 1) % linhas);
      return;
    }
    if (e.key === "ArrowUp" && linhas > 0) {
      e.preventDefault();
      setAberto(true);
      setAtivo((i) => (i <= 0 ? linhas - 1 : i - 1));
      return;
    }
    if (e.key === "Enter") {
      // Com uma sugestão escolhida, o Enter abre o produto; sem escolha, corre
      // a pesquisa normal.
      if (aberto && ativo >= 0 && encontrados[ativo]) {
        e.preventDefault();
        abrirProduto(encontrados[ativo].id);
      }
    }
  }

  return (
    <div className="min-w-0 sm:max-w-2xl">
      <form
        action="/catalogo"
        method="get"
        role="search"
        onSubmit={(e) => {
          // Com JavaScript o caminho é o `router.push`, que preserva os
          // filtros e não recarrega a página inteira.
          e.preventDefault();
          pesquisar(texto);
        }}
        className="min-w-0"
      >
        {Object.entries(filtros).map(([k, v]) =>
          v ? <input key={k} type="hidden" name={k} value={v} /> : null
        )}

        <div ref={caixa} className="relative">
          <Search className="pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 text-[#6F6F6F]" />
          <input
            type="search"
            name="q"
            value={texto}
            onChange={(e) => {
              setTexto(e.target.value);
              setAberto(true);
              setAtivo(-1);
            }}
            onFocus={() => setAberto(true)}
            onKeyDown={teclado}
            placeholder="Pesquisar produto…"
            aria-label="Pesquisar produto, referência ou categoria"
            role="combobox"
            aria-autocomplete="list"
            aria-expanded={aberto}
            aria-controls="sugestoes-catalogo"
            autoComplete="off"
            enterKeyHint="search"
            className="w-full rounded-xl border border-[#2E2E2E] bg-[#131313] py-3 pl-10 pr-12 text-sm text-[#F5F5F5] shadow-[inset_0_1px_0_rgba(255,255,255,0.03)] placeholder:text-[#6F6F6F] transition focus:border-[#D4A017]/70 focus:bg-[#161616] focus:outline-none focus:ring-1 focus:ring-[#D4A017]/25 sm:pr-24 [&::-webkit-search-cancel-button]:appearance-none"
          />

          {/* Limpar: só quando há algo escrito, para não competir com o botão. */}
          {texto.length > 0 && (
            <button
              type="button"
              onClick={() => {
                setTexto("");
                setAtivo(-1);
                if (termo) router.push(destino(""));
                else setAberto(true);
              }}
              aria-label="Limpar pesquisa"
              className="absolute right-11 top-1/2 grid h-7 w-7 -translate-y-1/2 place-items-center rounded-full text-[#8A8A8A] transition hover:bg-[#242424] hover:text-[#E5E5E5] sm:right-[4.6rem]"
            >
              <X className="h-3.5 w-3.5" />
            </button>
          )}

          <button
            type="submit"
            aria-label="Pesquisar"
            className="absolute right-1.5 top-1/2 inline-flex h-9 -translate-y-1/2 items-center justify-center gap-1.5 rounded-lg bg-[#D4A017] px-2.5 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A] sm:px-3"
          >
            <Search className="h-4 w-4 sm:hidden" />
            <span className="hidden sm:inline">Pesquisar</span>
          </button>

          {/* -------------------------------------------------- SUGESTÕES */}
          {aberto && (termoLimpo.length >= 2 || aMostrarRecentes) && (
            <div
              id="sugestoes-catalogo"
              role="listbox"
              className="absolute left-0 right-0 top-[calc(100%+6px)] z-30 max-h-[65vh] overflow-y-auto rounded-xl border border-[#2E2E2E] bg-[#151515] shadow-[0_24px_60px_-20px_rgba(0,0,0,0.9)]"
            >
              {aMostrarRecentes ? (
                <div className="p-2">
                  <p className="flex items-center gap-1.5 px-2 py-1.5 text-[10px] font-semibold uppercase tracking-[0.14em] text-[#6F6F6F]">
                    <Clock className="h-3 w-3" />
                    Pesquisas recentes
                  </p>
                  {recentes.map((r) => (
                    <button
                      key={r}
                      type="button"
                      onClick={() => {
                        setTexto(r);
                        pesquisar(r);
                      }}
                      className="flex w-full items-center justify-between gap-3 rounded-lg px-2 py-2 text-left text-sm text-[#C9C9C9] transition hover:bg-[#1F1F1F] hover:text-[#F5F5F5]"
                    >
                      <span className="truncate">{r}</span>
                      <ArrowRight className="h-3.5 w-3.5 shrink-0 text-[#4A4A4A]" />
                    </button>
                  ))}
                </div>
              ) : encontrados.length === 0 ? (
                <div className="px-4 py-6 text-center">
                  <Package className="mx-auto mb-2 h-5 w-5 text-[#3A3A3A]" />
                  <p className="text-sm text-[#A3A3A3]">
                    Nenhum produto com «{termoLimpo}».
                  </p>
                  <p className="mt-1 text-xs text-[#5F5F5F]">
                    Experimente uma palavra só — «creme», «perfume», «óleo».
                  </p>
                </div>
              ) : (
                <div className="p-1.5">
                  <p className="px-2 py-1.5 text-[10px] font-semibold uppercase tracking-[0.14em] text-[#6F6F6F]">
                    {encontrados.length === 1 ? "1 produto" : `${encontrados.length} produtos`}
                  </p>
                  {encontrados.map((p, i) => (
                    <button
                      key={p.id}
                      type="button"
                      role="option"
                      aria-selected={i === ativo}
                      onMouseEnter={() => setAtivo(i)}
                      onClick={() => abrirProduto(p.id)}
                      className={`flex w-full items-center gap-3 rounded-lg px-2 py-2 text-left transition ${
                        i === ativo ? "bg-[#1F1F1F]" : ""
                      }`}
                    >
                      {p.imagem ? (
                        // eslint-disable-next-line @next/next/no-img-element
                        <img
                          src={p.imagem}
                          alt=""
                          loading="lazy"
                          className="h-9 w-9 shrink-0 rounded-md border border-[#2A2A2A] bg-white object-contain p-0.5"
                        />
                      ) : (
                        <span className="grid h-9 w-9 shrink-0 place-items-center rounded-md border border-[#2A2A2A] bg-[#1A1A1A] text-[#6F6F6F]">
                          <Package className="h-3.5 w-3.5" />
                        </span>
                      )}
                      <span className="min-w-0 flex-1">
                        <span className="block truncate text-sm text-[#EDEDED]">
                          {realcar(p.nome, texto)}
                        </span>
                        <span className="block truncate text-[11px] text-[#6F6F6F]">
                          {[p.categoria, p.sku].filter(Boolean).join(" · ") || "—"}
                        </span>
                      </span>
                      <span className="shrink-0 text-xs font-medium text-[#D4A017]">
                        {formatCurrency(p.preco)}
                      </span>
                    </button>
                  ))}
                  <button
                    type="button"
                    onClick={() => pesquisar(texto)}
                    className="mt-1 flex w-full items-center justify-between gap-2 rounded-lg border-t border-[#242424] px-2 pb-1.5 pt-2.5 text-xs text-[#D4A017] transition hover:text-[#FFD76A]"
                  >
                    <span>Ver todos os resultados para «{termoLimpo}»</span>
                    <ArrowRight className="h-3.5 w-3.5" />
                  </button>
                </div>
              )}
            </div>
          )}
        </div>
      </form>
    </div>
  );
}
