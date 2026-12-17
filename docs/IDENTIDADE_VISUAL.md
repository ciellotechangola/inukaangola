# Identidade visual — INUKA Angola

A marca digital é o **logótipo dourado «INUKA ANGOLA — SEMPRE COM VOCÊ»**
sobre preto. É a mesma arte em todo o lado: site, app, ícones, ecrãs de
arranque e imagem de partilha.

## Recursos

Todos vivem em `apps/web/public/brand/`. Não há segunda versão da mesma logo.

| Ficheiro | Para quê |
|---|---|
| `inuka-angola-logo.png` | **A logo da interface.** 1200 px de largura, fundo transparente — o preto do papel foi transformado em alfa e o dourado (com o halo) ficou intacto. É a versão para fundos escuros. |
| `inuka-angola-logo-claro.png` | O mesmo logótipo sobre branco, para superfícies claras, impressão ou documentos. |
| `inuka-angola-og.png` | 1200 × 630, logótipo ao centro sobre `#111111` com brilho dourado. É a imagem de partilha. |

Os ficheiros antigos (`inuka-business-emblema.png`, `inuka-business-emblema-claro.png`,
`inuka-business-institucional.png`, `inuka-business-og.png`) continuam a existir
**apenas** como aliás: já foram substituídos pelo logótipo novo, para que
conteúdos publicados anteriormente no designer ou no feed não fiquem com uma
imagem quebrada. O mesmo vale para `public/logo-inuka.png`.

A fonte única é `assets/logo-inuka.png` (o logótipo original em preto). O
logótipo antigo ficou guardado em `assets/logo-inuka-business-antigo.png`.

## Ícones

Gerados a partir de `public/brand/inuka-angola-logo.png` com
`cd apps/web && node scripts/gerar-icones.mjs`, sobre `#111111`:

- `public/ios/icon-192.png`, `icon-512.png`, `icon-1024.png`, `icon-167.png`
- `public/ios/icon-maskable-512.png` — logótipo a 58 % (zona segura do Android)
- `public/apple-touch-icon.png` — 180 px
- `public/favicon.ico`, `public/favicon.ico` e `src/app/favicon.ico` — 32/48 px,
  **RGBA** (o descodificador do Next recusa PNG em RGB dentro do `.ico`; foi um
  500 em todas as páginas até se corrigir)
- `public/ios/splash-*.png` — ecrãs de arranque do iPhone, fundo `#111111`
- `apps/mobile/android/.../mipmap-*` — lançador Android (marca + ícone adaptativo)

## Paleta

| Token | Valor | Onde |
|---|---|---|
| Dourado principal | `#D4A017` | links, botões, realces, `--inuka-gold` |
| Dourado claro | `#FFD76A` | hover e texto sobre fundo escuro, `--inuka-gold-light` |
| Dourado escuro | `#8C5A08` | reservado a superfícies claras (contraste) |
| Preto elegante | `#111111` | fundo da aplicação, `--inuka-dark` |
| Branco | `#FFFFFF` | painéis de fotografia de produto |
| Neutro claro | `#F8F7F4` | material institucional e impressão |

A interface continua **escura** — foi uma decisão anterior do projecto e o
contrário disto seria reconstruir a aplicação. O dourado é usado com conta-gotas:
realce, nunca fundo.

## Onde a logo aparece

| Sítio | Ficheiro |
|---|---|
| Cabeçalho | `src/components/Header.tsx` |
| Rodapé | `src/components/Footer.tsx` |
| Login e registo | `src/app/(auth)/layout.tsx` |
| Página inicial | `src/app/(public)/page.tsx` |
| Ecrã de carregamento | `src/app/loading.tsx` |
| Designer (bloco «Logótipo») | `src/components/designer/ToolPanels.tsx` |
| Metadados, favicon, PWA | `src/app/layout.tsx`, `public/manifest.json` |

Regra: `object-contain`, proporção original (1200 × 223), nunca esticar, nunca cortar.
