/**
 * Ecrã de Natal / manutenção temporária da INUKA Angola.
 *
 * Enquanto `ativa` for `true`, o proxy (`src/proxy.ts`) interceta TODOS os
 * pedidos do site — páginas públicas, áreas privadas, APIs e ações de
 * servidor — e mostra apenas o ecrã «Feliz Natal · Estamos em manutenção».
 * Ninguém consegue entrar, navegar, comprar, publicar nem escrever.
 *
 * ── PARA LEVANTAR A MANUTENÇÃO (só por ordem do gerente máximo) ─────────────
 *   1. mudar `ativa: true` para `ativa: false` neste ficheiro;
 *   2. publicar (commit + push para `main` — a Vercel faz o deploy).
 *
 * Não existe botão, atalho, cookie, parâmetro de URL nem conta com acesso:
 * o único caminho é uma nova alteração no front-end. A rota `/natal` deixa
 * de existir (404) assim que a manutenção for levantada.
 */
export const MANUTENCAO_NATAL = {
  ativa: true,
  /** Rota interna onde vive o ecrã (não aparece no URL do visitante). */
  rota: "/natal",
  /** Momento em que o ecrã entrou em vigor (informativo). */
  desde: "2026-12-23T12:00:00+01:00",
} as const;

/** Atalho booleano para o proxy e para a página. */
export const MANUTENCAO_NATAL_ATIVA: boolean = MANUTENCAO_NATAL.ativa;
