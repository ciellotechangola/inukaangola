# Fotografias reais — Perfumes Classic 30 ml

Pasta de entrada da missão fotográfica das 60 referências **INUKA-2026-082 a INUKA-2026-141**.

> **Estado (22-12-2026):** as 60 referências já estão carregadas com a fotografia
> oficial do frasco Classic 30 ml da gama correspondente (género + cor), fonte
> Aromas with Sylvia. A versão que vai para o catálogo é a de `tratadas/<SKU>.jpg`.
> Para substituir por uma fotografia individual da fragrância (com o nome na caixa),
> trocar o ficheiro `<SKU>.<ext>` nesta pasta e correr `npm run fotos:aplicar`.

## O que colocar aqui

Uma fotografia real por referência, com o nome exacto do código:

```
INUKA-2026-082.jpg
INUKA-2026-083.jpg
...
INUKA-2026-141.jpg
```

Aceita-se `.jpg`, `.jpeg`, `.png` ou `.webp`. O original fica intacto.

## Requisitos da fotografia

- Fotografia real do produto (frasco e/ou caixa original). **Nada de imagens geradas por IA.**
- Pelo menos 600 px no lado menor; quanto maior, melhor.
- Produto inteiro dentro do quadro, sem cortes, sem mãos, sem marcas de água, sem colagens.
- Fundo branco ou neutro claro (o tratamento converte-o em `#FFFFFF`).
- O nome da fragrância deve ser legível na caixa/rótulo — é o que permite confirmar
  que a fotografia é daquela referência e não de outra da mesma gama.

## Como funciona o tratamento e o carregamento

```bash
npm run fotos:plano        # mostra o que existe e o que falta (não escreve nada)
npm run fotos:tratar       # gera tratadas/<SKU>.jpg (1000×1000, fundo #FFFFFF, JPG q88)
npm run fotos:aplicar      # trata + carrega no Storage + associa ao produto
npm run fotos:verificar    # confirma Storage + product_images das já carregadas
```

Por referência: `node scripts/fotos-perfumaria.mjs --aplicar --sku INUKA-2026-085 --fonte "https://…"`.

O manifesto com o estado de cada referência está em
`supabase/dados/perfumes-classic-imagens.json` e o relatório em
`docs/PERFUMARIA_2026_IMAGENS.md`.

A pasta `tratadas/` é gerada pelo script (versão tratada, é a que vai para o catálogo).
