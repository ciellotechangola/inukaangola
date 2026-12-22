# Perfumaria 2026 — Fotografias dos perfumes Classic 30 ml

**Missão:** preencher com fotografia real as 60 referências Classic 30 ml
(INUKA-2026-082 a INUKA-2026-141).
**Data:** 22 de dezembro de 2026.
**Manifesto (fonte de verdade):** `supabase/dados/perfumes-classic-imagens.json`
**Ferramenta:** `scripts/fotos-perfumaria.mjs` · pasta `imagens/perfumes-classic/`

---

## 1. Resultado em números

| Indicador | Valor |
|---|---|
| Produtos analisados individualmente | **60** |
| Produtos com fotografia carregada | **60** |
| Fotografias tratadas | **60** (1000×1000, fundo `#FFFFFF`, JPG q88) |
| Fotografias carregadas com sucesso | **60** |
| Produtos sem fotografia | **0** |
| Produtos com problemas no carregamento | **0** |
| Verificação Storage + base (`fotos:verificar`) | **60/60 OK** (todas principais) |
| Catálogo público `/catalogo` | **60** imagens Classic visíveis |
| Preços, stock, categorias, descrições, códigos ou estados alterados | **0** |

Nenhuma imagem foi gerada por inteligência artificial. Nenhuma fotografia existente
foi apagada ou substituída.

---

## 2. Que fotografias foram usadas (e porquê)

A pesquisa de 21–22/12 (catálogo oficial 2026 V4/V3, 2025, 2024, 2023, brochure 2021,
site `inuka.co.za`, portal, nove lojas/revendedores, Bing e DuckDuckGo Imagens) mostrou
que **não existe fotografia individual publicada por fragrância** para esta linha: o
catálogo lista os nomes em texto e o frasco/caixa Classic só diz
`INUKA — ALWAYS WITH YOU / PARFUM` (sem o nome do perfume).

A pedido do cliente, as 60 fichas foram preenchidas com as **fotografias oficiais do
frasco INUKA Classic 30 ml da gama correspondente** (género + cor), publicadas pela
revendedora INUKA *Aromas with Sylvia* (`aromaswithsylvia.co.za`). São fotografias
reais do produto, em fundo branco puro, e a gama/cor é a que o catálogo 2026 V4 atribui
a cada referência.

| Gama | Género | Referências | Fotografia oficial |
|---|---|---|---|
| Grey | Feminino | 30 (082–109) | `PULSFCLPF-Pulse-for-Her_-Perfume-30ml-Original.jpg` — frasco transparente, tampa quadrada |
| Blue | Feminino | 4 (110–113) | `image-10.webp` — frasco azul |
| Red | Feminino | 2 (114–115) | `image-73.webp` — frasco vermelho |
| Pink | Feminino | 6 (116–121) | `image-71.webp` — frasco rosa |
| Grey | Masculino | 19 (122–140) | `image-5-1.jpeg` — frasco transparente, tampa prateada |
| Blue | Masculino | 1 (141) | `image-25.webp` — frasco azul |

**Limitação assumida:** a fotografia é da gama, não da fragrância. O frasco é o que o
cliente recebe, mas a caixa de cada fragrância pode ter o nome do perfume. Quando
existir uma fotografia individual (com o nome visível), basta colocá-la em
`imagens/perfumes-classic/<SKU>.jpg` e correr `npm run fotos:aplicar`: o mesmo objeto
e a mesma linha são substituídos, sem duplicar nada.

---

## 3. Como foi feito

1. As 7 fotografias oficiais de gama foram descarregadas e vistas uma a uma (fundo
   `#FFFFFF`, frasco inteiro, sem marcas de água, sem texto sobreposto).
2. Copiadas para `imagens/perfumes-classic/<SKU>.<ext>` para as 60 referências, conforme
   género e gama de cada uma no manifesto.
3. Tratamento (`npm run fotos:tratar`): como os cantos já eram branco puro, o fundo não
   foi tocado; recorte ao frasco, reenquadramento em 1000×1000 com margem de 44 px,
   nitidez ligeira e JPG qualidade 88. Resultado em `imagens/perfumes-classic/tratadas/`.
4. Carregamento (`npm run fotos:aplicar`): backup prévio em
   `backups/2026-12-22-classic-antes.json`; upload para
   `product-images/<produtoId>/INUKA-2026-NNN.jpg`; inserção em `product_images` com
   `is_primary = true` e `sort_order = 0`; conferência de SKU/nome na base antes de
   associar; confirmação do URL público.
5. Verificação (`npm run fotos:verificar`): 60/60 objetos e linhas confirmados.
6. Verificação no catálogo público: `/produto/<id>` e `/catalogo` servem as 60 imagens.

---

## 4. Estado das 60 referências

| Código | Produto | Gama | Género | Fotografia | Estado |
|---|---|---|---|---|---|
| INUKA-2026-082 | 212 VIP | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-083 | Alien | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-084 | Be You for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-085 | Billion for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-086 | Black Opium | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-087 | Black Orchid | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-088 | Coco Mademoiselle | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-089 | Crown | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-090 | Crystal for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-091 | Diamond for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-092 | Dolce & Gabbana | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-093 | Fabulous | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-094 | Famous | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-095 | Fierce for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-096 | Forever Creed for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-097 | Fortune | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-098 | Giorgio | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-099 | Gucci Bloom | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-100 | Gucci Rush for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-101 | Issey Miyake | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-102 | Midnight Million for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-103 | Pulse | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-104 | Radiant Gold | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-105 | Red Door | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-106 | Roberto Cavalli | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-107 | Si-Si | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-108 | Timeless for HER | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-109 | Yes I Am | Grey | Feminino | frasco Classic Grey | CARREGADA |
| INUKA-2026-110 | Dylan Blue for HER | Blue | Feminino | frasco Classic Blue | CARREGADA |
| INUKA-2026-111 | Intense | Blue | Feminino | frasco Classic Blue | CARREGADA |
| INUKA-2026-112 | La Vie Est Belle | Blue | Feminino | frasco Classic Blue | CARREGADA |
| INUKA-2026-113 | Milan for HER | Blue | Feminino | frasco Classic Blue | CARREGADA |
| INUKA-2026-114 | Hypnotic Poison | Red | Feminino | frasco Classic Red | CARREGADA |
| INUKA-2026-115 | Olympea | Red | Feminino | frasco Classic Red | CARREGADA |
| INUKA-2026-116 | Angel | Pink | Feminino | frasco Classic Pink | CARREGADA |
| INUKA-2026-117 | Inala for HER | Pink | Feminino | frasco Classic Pink | CARREGADA |
| INUKA-2026-118 | Flourish | Pink | Feminino | frasco Classic Pink | CARREGADA |
| INUKA-2026-119 | Lady Million | Pink | Feminino | frasco Classic Pink | CARREGADA |
| INUKA-2026-120 | Narciso Rodriguez | Pink | Feminino | frasco Classic Pink | CARREGADA |
| INUKA-2026-121 | Opulent | Pink | Feminino | frasco Classic Pink | CARREGADA |
| INUKA-2026-122 | 212 | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-123 | Acqua Absolu | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-124 | Antonio Banderas | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-125 | Be You for HIM | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-126 | Billion for HIM | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-127 | Champion | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-128 | Desire Blue | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-129 | Diesel | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-130 | Eternal Gold | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-131 | Forever Creed for HIM | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-132 | Invictus | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-133 | Invincible for HIM | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-134 | M7 | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-135 | Midnight Million for HIM | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-136 | Only You For HIM | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-137 | Power | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-138 | Storm for HIM | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-139 | Victory | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-140 | VIP Night | Grey | Masculino | frasco Classic Grey | CARREGADA |
| INUKA-2026-141 | Dylan Blue for HIM | Blue | Masculino | frasco Classic Blue | CARREGADA |

---

## 5. Candidatas rejeitadas na pesquisa (não usadas)

| Referência | Fonte | O que se viu | Decisão |
|---|---|---|---|
| 085 Billion for HER | ranxo.co.mz | A página diz «Billion for Her» mas a foto mostra a caixa **DIAMOND FOR HER**; foto de telemóvel, fundo de balcão | Rejeitada |
| 085 Billion for HER | tishsglamour.com | Cartaz publicitário **gerado por IA** (modelo, selo «PARFUM 30ml ORIGINAL») | Rejeitada |
| 085 Billion for HER | korabuy.com | Ficheiro `ChatGPT-Image…jpg` | Rejeitada |
| 115 Olympea | ranxo.co.mz | Foto real, frasco e caixa Classic Red sem nome de fragrância | Rejeitada (usada a foto oficial da gama Red) |
| 136 Only You For HIM | ranxo.co.mz | Foto real, frasco e caixa Classic Grey sem nome | Rejeitada (usada a foto oficial da gama Grey masculina) |
| 136 Only You For HIM | bobshop.co.za | Fotografia de conjunto sobre fundo azul | Rejeitada |
| 125 Be You for HIM | facebook.com | Imagem de revendedor não acessível sem sessão | Rejeitada |
| 087 Black Orchid | pinterest.com | Colagem promocional (LiveCollage) | Rejeitada |

---

## 6. Repetir ou actualizar

```bash
npm run fotos:plano        # o que existe / o que falta
npm run fotos:tratar       # só tratamento (1000×1000, #FFFFFF, JPG q88)
npm run fotos:aplicar      # tratar + carregar + associar (idempotente)
npm run fotos:verificar    # confirma Storage + product_images
npm run fotos:manifesto    # regenera o manifesto a partir da base (preserva CARREGADA)
```

Por referência: `node scripts/fotos-perfumaria.mjs --aplicar --sku INUKA-2026-085`.
