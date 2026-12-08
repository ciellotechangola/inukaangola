/**
 * A PESQUISA DO CATÁLOGO — testes de comportamento.
 *
 * Corre com `node tests/pesquisa-catalogo.test.mjs` (Node 22+ lê o `.ts`
 * directamente, sem compilar). Não testa a interface: testa as três promessas
 * que a pesquisa faz a quem escreve nela —
 *
 *   1. os acentos não atrapalham;
 *   2. o produto que *é* a palavra vem antes do que apenas a menciona;
 *   3. várias palavras exigem que todas casem.
 */

import {
  normalizar,
  palavras,
  pontuarProduto,
  pesquisarCatalogo,
  sugestoesDePesquisa,
} from "../src/lib/pesquisa-catalogo.ts";

let ok = 0;
let falhas = 0;

function check(nome, condicao, extra) {
  if (condicao) {
    ok++;
    console.log(`  ok      ${nome}`);
  } else {
    falhas++;
    console.log(`  FALHOU  ${nome}${extra ? ` -> ${extra}` : ""}`);
  }
}

const catalogo = [
  {
    id: "1",
    nome: "CRÈME PARADISE FOR HER",
    sku: "INK-001",
    categoria: "Perfumaria Feminina",
    descricao: "Creme corporal",
  },
  {
    id: "2",
    nome: "Creme de Noite",
    sku: "INK-002",
    categoria: "Cuidado da Pele",
    descricao: "Hidratação intensa",
  },
  {
    id: "3",
    nome: "Perfume LADY DELUXE",
    sku: "INK-003",
    categoria: "Perfumaria Feminina",
    descricao: "Notas florais",
  },
  {
    id: "4",
    nome: "Perfume Masculino BLACK",
    sku: "INK-004",
    categoria: "Perfumaria Masculina",
    descricao: "Amadeirado",
  },
  {
    id: "5",
    nome: "ÓLEO DE ARGAN",
    sku: "INK-005",
    categoria: "Cuidado do Corpo",
    descricao: "Repara o creme diário",
  },
  {
    id: "6",
    nome: "Sabonete ÍNTIMO",
    sku: "INK-006",
    categoria: "Cuidado do Corpo",
    descricao: null,
  },
];

const comoEntrada = (p) => p;
const nomes = (lista) => lista.map((p) => p.nome);

console.log("1. normalização");
check("sem acentos e sem maiúsculas", normalizar("CRÈME") === "creme", normalizar("CRÈME"));
check("palavras separadas", palavras("Creme  de   Noite").join("|") === "creme|de|noite");

console.log("2. acentos: quem procura sem acento encontra o que está acentuado");
check(
  "«creme» encontra «CRÈME»",
  nomes(pesquisarCatalogo(catalogo, "creme", comoEntrada)).includes("CRÈME PARADISE FOR HER")
);
check(
  "«oleo» encontra «ÓLEO»",
  nomes(pesquisarCatalogo(catalogo, "oleo", comoEntrada)).includes("ÓLEO DE ARGAN")
);
check(
  "«intimo» encontra «ÍNTIMO»",
  nomes(pesquisarCatalogo(catalogo, "intimo", comoEntrada)).includes("Sabonete ÍNTIMO")
);

console.log("3. relevância: o produto que É a palavra vem antes do que a menciona");
const cremes = nomes(pesquisarCatalogo(catalogo, "creme", comoEntrada));
check(
  "«Creme de Noite» antes do óleo (que só fala de creme na descrição)",
  cremes.indexOf("Creme de Noite") < cremes.indexOf("ÓLEO DE ARGAN"),
  cremes.join(" | ")
);
check(
  "«perfume» abre pelo perfume, não pelo creme",
  nomes(pesquisarCatalogo(catalogo, "perfume", comoEntrada))[0].startsWith("Perfume"),
  nomes(pesquisarCatalogo(catalogo, "perfume", comoEntrada)).join(" | ")
);

console.log("4. várias palavras: todas têm de casar");
const duas = nomes(pesquisarCatalogo(catalogo, "creme noite", comoEntrada));
check("«creme noite» devolve só o Creme de Noite", duas.length === 1 && duas[0] === "Creme de Noite", duas.join(" | "));
check(
  "«sabonete argan» não devolve nada",
  pesquisarCatalogo(catalogo, "sabonete argan", comoEntrada).length === 0
);
// A descrição conta como conteúdo do produto: a palavra está lá, o cliente
// pediu-a, e o resultado aparece — abaixo dos que a têm no nome.
check(
  "«creme argan» encontra o óleo (a descrição menciona creme)",
  nomes(pesquisarCatalogo(catalogo, "creme argan", comoEntrada))[0] === "ÓLEO DE ARGAN"
);

console.log("5. SKU e categoria também respondem");
check(
  "SKU exacto encontra o produto",
  nomes(pesquisarCatalogo(catalogo, "INK-004", comoEntrada))[0] === "Perfume Masculino BLACK"
);
check(
  "categoria encontra os produtos dela",
  pesquisarCatalogo(catalogo, "perfumaria masculina", comoEntrada).length === 1
);

console.log("6. casos-limite");
check("sem termo devolve tudo", pesquisarCatalogo(catalogo, "   ", comoEntrada).length === 6);
check("termo inexistente devolve nada", pesquisarCatalogo(catalogo, "xyz", comoEntrada).length === 0);
check("pontuação nula fora do catálogo", pontuarProduto(catalogo[0], "zzz") === null);

console.log("7. sugestões para a pesquisa vazia");
const sugestoes = sugestoesDePesquisa(
  ["Perfumaria Feminina", "Cuidado do Corpo"],
  catalogo.map((p) => p.nome)
);
check("começa por uma categoria que existe", sugestoes[0] === "Perfumaria Feminina", sugestoes.join(" | "));
check("não repete", new Set(sugestoes).size === sugestoes.length);

console.log(`\n${ok} ok · ${falhas} falhas`);
process.exit(falhas === 0 ? 0 : 1);
