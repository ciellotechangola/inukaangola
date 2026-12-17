// Utilitário partilhado para desenhar a marca INUKA ANGOLA.
//
// Existe porque três sítios diferentes precisam do mesmo ícone: o site (PWA e
// favicon), a app Android (mipmaps + ícone adaptativo) e o shell iOS. Antes
// cada um tinha a sua cópia da lógica e todos partilhavam o mesmo defeito.
//
// A fonte única é `public/brand/inuka-angola-logo.png`: o logótipo «INUKA
// ANGOLA — SEMPRE COM VOCÊ» já recortado às margens visíveis e com o preto
// transformado em transparência. Assim o mesmo ficheiro serve o site (fundos
// escuros) e a geração de ícones, sem costura quadrada à volta da marca.
import sharp from "sharp";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const AQUI = dirname(fileURLToPath(import.meta.url));

/** Fonte única da verdade: o logótipo oficial da INUKA Angola (transparente). */
export const ORIGEM = resolve(AQUI, "../../public/brand/inuka-angola-logo.png");

/** Preto elegante da aplicação — o mesmo fundo dos ícones e dos ecrãs de arranque. */
export const FUNDO = { r: 17, g: 17, b: 17 };

/** `#rrggbb` do fundo, para o XML do ícone adaptativo do Android. */
export const FUNDO_HEX = "#111111";

let _marca = null;

/** O logótipo (já sem margens). Calculado uma vez por execução. */
export async function marca() {
  if (!_marca) {
    _marca = await sharp(ORIGEM).png().toBuffer();
    const m = await sharp(_marca).metadata();
    console.log(`marca: ${m.width}×${m.height}`);
  }
  return _marca;
}

/**
 * Ícone quadrado com a marca centrada.
 *
 * `ocupacao` é a fracção do lado que a marca pode ocupar. 0,80 serve para
 * ícones de ecrã (iOS/PWA); 0,58 é o limite seguro do ícone adaptativo do
 * Android, onde o sistema recorta a 66% com a máscara que quiser.
 */
export async function icone(lado, ocupacao, { saida, fundo = FUNDO } = {}) {
  const m = await marca();
  const alvo = Math.round(lado * ocupacao);

  const redimensionada = await sharp(m)
    .resize(alvo, alvo, { fit: "inside", withoutEnlargement: false })
    .toBuffer();

  const imagem = sharp({
    create: { width: lado, height: lado, channels: 3, background: fundo },
  }).composite([{ input: redimensionada, gravity: "center" }]);

  if (saida) {
    await imagem.png({ compressionLevel: 9 }).toFile(saida);
    console.log(`${saida}  ${lado}×${lado} (marca a ${Math.round(ocupacao * 100)}%)`);
  }

  return imagem.png().toBuffer();
}

/** Ecrã de arranque: fundo liso com a marca ao centro. */
export async function arranque(largura, altura, saida, fraccao = 0.52) {
  const m = await marca();
  const alvo = Math.round(largura * fraccao);
  const marcaRedim = await sharp(m).resize(alvo, alvo, { fit: "inside" }).toBuffer();

  await sharp({ create: { width: largura, height: altura, channels: 3, background: FUNDO } })
    .composite([{ input: marcaRedim, gravity: "center" }])
    .png({ compressionLevel: 9 })
    .toFile(saida);

  console.log(`${saida}  ${largura}×${altura}`);
}
