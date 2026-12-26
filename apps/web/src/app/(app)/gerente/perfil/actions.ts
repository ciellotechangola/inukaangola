"use server";

import { cookies } from "next/headers";
import { getProfile } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";
import {
  COOKIE_ECRA_FESTIVO,
  rotaDoModo,
  type ModoFestivo,
} from "@/lib/ecra-festivo";
import { gravarEcraFestivo, lerEcraFestivo } from "@/lib/ecra-festivo-server";

export type ResultadoEcraFestivo =
  | { ok: true; modo: ModoFestivo; rota: string }
  | { ok: false; erro: string };

export type EstadoAtualEcra =
  | { ok: true; modo: ModoFestivo; atualizadoEm: string | null }
  | { ok: false; erro: string };

const MODOS_VALIDOS: ModoFestivo[] = ["natal", "ano_novo", "desativado"];

/**
 * Devolve o modo que está ativo neste momento (o último que o Gestor Máximo
 * gravou). A página do perfil chama isto ao abrir para o cartão mostrar sempre
 * a opção realmente ativa, mesmo que o browser tivesse a página em cache.
 */
export async function obterEcraFestivoAtual(): Promise<EstadoAtualEcra> {
  const perfil = await getProfile();
  if (!ehGestorMaximo(perfil)) {
    return { ok: false, erro: "Apenas o Gestor Máximo pode ver o ecrã festivo." };
  }
  const estado = await lerEcraFestivo();
  return { ok: true, modo: estado.modo, atualizadoEm: estado.atualizadoEm };
}

/**
 * Altera o ecrã festivo do site (Natal / Ano Novo / Desativado).
 *
 * Só o Gestor Máximo (dono, +244 930 800 698) pode. A verificação é feita aqui
 * pelo perfil real da sessão — não por nada que o browser envie — e o proxy
 * também só deixa passar o dono enquanto o ecrã está ativo.
 */
export async function alterarEcraFestivo(modoEscolhido: string): Promise<ResultadoEcraFestivo> {
  const perfil = await getProfile();
  if (!ehGestorMaximo(perfil)) {
    return { ok: false, erro: "Apenas o Gestor Máximo pode alterar o ecrã festivo." };
  }

  if (!MODOS_VALIDOS.includes(modoEscolhido as ModoFestivo)) {
    return { ok: false, erro: "Opção inválida. Escolha Natal, Ano Novo ou Desativado." };
  }
  const modo = modoEscolhido as ModoFestivo;
  const userId = (perfil as { id?: string }).id;
  if (!userId) return { ok: false, erro: "Sessão expirada. Volte a iniciar sessão." };

  try {
    // Sem `revalidatePath`: o browser segue logo para o ecrã escolhido (ou
    // para a página inicial) e a página do perfil lê sempre o estado fresco
    // ao abrir (`lerEcraFestivo` + `obterEcraFestivoAtual`). Revalidar aqui
    // obrigava o Next a re-renderizar o perfil antes de navegar e o clique
    // demorava vários segundos em produção.
    await gravarEcraFestivo(modo, userId);

    // Cookie curto com o modo novo: o proxy dá-lhe prioridade sobre a cache
    // para o clique valer no próprio instante (o browser do gestor vai logo
    // para o ecrã escolhido e não pode apanhar uma instância ainda com o modo
    // antigo). Expira sozinho; os outros visitantes leem a base em ≤ 2 s.
    const jar = await cookies();
    jar.set(COOKIE_ECRA_FESTIVO, modo, {
      httpOnly: true,
      sameSite: "lax",
      secure: process.env.NODE_ENV === "production",
      path: "/",
      maxAge: 30,
    });

    // Para onde o browser deve ir a seguir: o ecrã festivo ou o site normal.
    return { ok: true, modo, rota: rotaDoModo(modo) ?? "/" };
  } catch (e) {
    return { ok: false, erro: e instanceof Error ? e.message : "Não foi possível guardar." };
  }
}
