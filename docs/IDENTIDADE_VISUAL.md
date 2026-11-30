# Identidade visual — INUKA Business

A marca digital é o **emblema circular dourado** (`Inuka` + folha + `Business`).
O emblema completo com NIF, contactos e redes é material institucional, não de
interface.

## Recursos

Todos vivem em `apps/web/public/brand/`. Não há segunda versão da mesma logo.

| Ficheiro | Para quê |
|---|---|
| `inuka-business-emblema.png` | **A logo da interface.** 512 px, fundo transparente — o branco do papel foi retirado e o dourado ficou intacto. É a versão para fundos escuros. |
| `inuka-business-emblema-claro.png` | O mesmo emblema sobre branco, para superfícies claras, impressão ou documentos. |
| `inuka-business-institucional.png` | Emblema completo (serviços, contactos, NIF). Só para material institucional — nunca abaixo de ~240 px, senão o texto desaparece. |
| `inuka-business-og.png` | 1200 × 630, emblema ao centro sobre `#111111` com brilho dourado. É a imagem de partilha. |

O ficheiro antigo `public/logo-inuka.png` continua a existir **apenas** como
aliás: já foi substituído pelo emblema novo, para que conteúdos publicados
anteriormente no designer ou no feed não fiquem com uma imagem quebrada.

## Ícones

Gerados a partir do emblema, sobre `#111111`:

- `public/ios/icon-192.png`, `icon-512.png`, `icon-1024.png`, `icon-167.png`
- `public/ios/icon-maskable-512.png` — emblema a 68 % (zona segura do Android)
- `public/apple-touch-icon.png` — 180 px
- `public/favicon.ico` e `src/app/favicon.ico` — 16/32/48 px, **RGBA**
  (o descodificador do Next recusa PNG em RGB dentro do `.ico`; foi um 500 em
  todas as páginas até se corrigir)
- `public/ios/splash-*.png` — ecrãs de arranque do iPhone, fundo `#111111`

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

Regra: `object-contain`, proporção original, nunca esticar, nunca cortar o anel.
