/**
 * Constantes partilhadas entre o browser, as route handlers e o SQL (0049).
 *
 * O servidor valida assinatura do ficheiro, tipo MIME, extensão e tamanho.
 * Estes valores são apenas a primeira linha de defesa — nunca a única.
 */
export const BUCKET_COMPROVATIVOS = "payment-proofs";

export const LIMITE_COMPROVATIVO = 10 * 1024 * 1024;

/** Assinaturas reais dos formatos aceites. */
export const ASSINATURAS_COMPROVATIVO: {
  tipo: string;
  extensoes: string[];
  bytes: number[];
}[] = [
  {
    tipo: "image/jpeg",
    extensoes: ["jpg", "jpeg"],
    bytes: [0xff, 0xd8, 0xff],
  },
  {
    tipo: "image/png",
    extensoes: ["png"],
    bytes: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
  },
  {
    tipo: "application/pdf",
    extensoes: ["pdf"],
    bytes: [0x25, 0x50, 0x44, 0x46, 0x2d],
  },
];

export const ACEITACAO_COMPROVATIVO =
  "Aceitamos JPG, JPEG, PNG ou PDF até 10 MB.";
