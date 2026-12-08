/**
 * A PESQUISA DO CATÁLOGO — relevância, não filtro.
 *
 * O catálogo já tinha categoria, preço e promoção. Faltava o gesto mais natural
 * de todos: escrever «creme» e ver cremes. Um `ilike` na base não serve por
 * três razões, e são as três que este ficheiro resolve:
 *
 *   1. **Acentos.** Quem procura escreve «perfume» ou «creme» sem acento, e os
 *      nomes na base têm acentos («CRÈME», «L'ÉLIXIR»). Uma comparação crua
 *      falha. Aqui tudo é reduzido a minúsculas e sem diacríticos antes de se
 *      comparar.
 *   2. **Ordem.** O `ilike` devolve o que encontrar pela ordem da tabela. Quem
 *      escreve «perfume» quer primeiro o produto chamado «Perfume …», não o
 *      creme cuja descrição menciona a palavra. Aqui cada resultado tem uma
 *      pontuação e a lista sai ordenada por ela.
 *   3. **Várias palavras.** «creme noite» tem de encontrar «Creme de Noite»,
 *      mesmo que as palavras estejam em campos diferentes. Cada palavra é
 *      procurada em separado e **todas** têm de casar.
 *
 * A pesquisa corre em memória sobre a lista que a página já carregou. O
 * catálogo tem dezenas de produtos, não milhares; uma ida à base por cada
 * tecla escrita seria mais lenta e não daria melhores resultados.
 */

/** Sem acentos, sem maiúsculas, sem espaços a mais. */
export function normalizar(texto: string): string {
  return texto
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9\s'-]/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

/** Palavras do termo, já normalizadas. Ignora palavras de uma letra. */
export function palavras(termo: string): string[] {
  return normalizar(termo)
    .split(" ")
    .filter((p) => p.length > 0);
}

/**
 * Pontuação de um campo isolado. `peso` distingue o nome (o que o produto é)
 * da descrição (onde a palavra pode aparecer por acaso).
 */
function pontuarCampo(campo: string, termo: string, peso: number): number {
  if (!campo || !termo) return 0;
  if (campo === termo) return peso * 3;
  // Palavra do campo que começa pelo termo: «crem» → «creme».
  const comecaPalavra = new RegExp(`(^|\\s)${escapar(termo)}`).test(campo);
  if (comecaPalavra) return peso * 2;
  if (campo.includes(termo)) return peso;
  return 0;
}

function escapar(texto: string): string {
  return texto.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** O que a pesquisa precisa de saber de um produto. Nada de tipos da base. */
export interface Pesquisavel {
  nome: string;
  sku?: string | null;
  categoria?: string | null;
  descricao?: string | null;
}

/**
 * Quanto este produto responde ao termo. `null` = não responde.
 *
 * A soma é feita **por palavra**: um produto que casa com «creme» e com
 * «noite» soma os dois, e sobe acima de outro que só casa com um. Se alguma
 * palavra não casar em campo nenhum, o produto sai — é isso que impede
 * «creme noite» de devolver todos os cremes.
 */
export function pontuarProduto(produto: Pesquisavel, termo: string): number | null {
  const alvo = normalizar(termo);
  if (!alvo) return 0;

  const nome = normalizar(produto.nome ?? "");
  const sku = normalizar(produto.sku ?? "");
  const categoria = normalizar(produto.categoria ?? "");
  const descricao = normalizar(produto.descricao ?? "");

  // O termo inteiro, tal como foi escrito, vale mais do que a soma das partes.
  // «creme de noite» escrito todo seguido encontra o nome exacto.
  let total = 0;
  const inteiro =
    pontuarCampo(nome, alvo, 100) * 3 +
    pontuarCampo(sku, alvo, 90) +
    pontuarCampo(categoria, alvo, 30) +
    pontuarCampo(descricao, alvo, 12);
  total += inteiro;

  for (const palavra of palavras(termo)) {
    const parte =
      pontuarCampo(nome, palavra, 100) +
      pontuarCampo(sku, palavra, 90) +
      pontuarCampo(categoria, palavra, 30) +
      pontuarCampo(descricao, palavra, 12);

    // Palavra sem eco em lado nenhum: o produto não serve.
    if (parte === 0) return null;
    total += parte;
  }

  // Desempate: o nome mais curto é o mais específico. «Perfume» bate «Perfume
  // Feminino Floral 100 ml» quando ambos casam por igual.
  return total - Math.min(nome.length, 40) / 100;
}

/**
 * A lista filtrada e ordenada por relevância. `null` (ou vazio) devolve tudo
 * na ordem em que veio — sem termo não há relevância para calcular.
 */
export function pesquisarCatalogo<T>(
  lista: readonly T[],
  termo: string,
  produtoDe: (item: T) => Pesquisavel
): T[] {
  const alvo = normalizar(termo);
  if (!alvo) return [...lista];

  const pontuados: { item: T; pontos: number; ordem: number }[] = [];
  lista.forEach((item, ordem) => {
    const pontos = pontuarProduto(produtoDe(item), termo);
    if (pontos !== null) pontuados.push({ item, pontos, ordem });
  });

  pontuados.sort((a, b) => b.pontos - a.pontos || a.ordem - b.ordem);
  return pontuados.map((p) => p.item);
}

/** Quantos produtos casam com o termo — para o «N resultados» do cabeçalho. */
export function contarResultados<T>(
  lista: readonly T[],
  termo: string,
  produtoDe: (item: T) => Pesquisavel
): number {
  const alvo = normalizar(termo);
  if (!alvo) return lista.length;
  return lista.reduce(
    (soma, item) => soma + (pontuarProduto(produtoDe(item), termo) !== null ? 1 : 0),
    0
  );
}

/**
 * Sugestões para quando a pesquisa não devolve nada.
 *
 * Não se inventa uma pesquisa difusa: em vez de adivinhar o que o cliente
 * queria dizer, mostram-se os caminhos que existem — as categorias com
 * produtos e algumas palavras que o catálogo realmente contém.
 */
export function sugestoesDePesquisa(
  categorias: readonly string[],
  nomes: readonly string[],
  limite = 6
): string[] {
  const vistas = new Set<string>();
  const saida: string[] = [];

  for (const categoria of categorias) {
    const chave = normalizar(categoria);
    if (!chave || vistas.has(chave)) continue;
    vistas.add(chave);
    saida.push(categoria);
    if (saida.length >= limite) return saida;
  }

  // Palavras frequentes nos nomes, ignorando as que aparecem uma vez só.
  const frequencia = new Map<string, number>();
  for (const nome of nomes) {
    for (const palavra of palavras(nome)) {
      if (palavra.length < 4) continue;
      frequencia.set(palavra, (frequencia.get(palavra) ?? 0) + 1);
    }
  }
  const comuns = [...frequencia.entries()]
    .filter(([, n]) => n > 1)
    .sort((a, b) => b[1] - a[1])
    .map(([palavra]) => palavra);

  for (const palavra of comuns) {
    if (saida.length >= limite) break;
    if (vistas.has(palavra)) continue;
    vistas.add(palavra);
    saida.push(palavra);
  }

  return saida.slice(0, limite);
}
