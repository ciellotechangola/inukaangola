"use server";

import { cookies, headers } from "next/headers";
import { getProfile, getSimulacaoAtiva } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";
import {
  COOKIE_ECRA_FESTIVO,
  MODO_FESTIVO_PADRAO,
  rotaDoModo,
  type ModoFestivo,
} from "@/lib/ecra-festivo";
import { gravarEcraFestivo, lerEcraFestivo } from "@/lib/ecra-festivo-server";

export type ResultadoEcraFestivo =
  | { ok: true; modo: ModoFestivo; rota: string }
  | { ok: false; erro: string };

export type EstadoAtualEcra =
  | {
      ok: true;
      modo: ModoFestivo;
      atualizadoEm: string | null;
      atualizadoPorNome: string | null;
    }
  | { ok: false; erro: string };

/** O que um visitante anónimo recebe agora no domínio público. */
export type EstadoPublico =
  | {
      ok: true;
      status: number;
      modoPublico: "natal" | "ano_novo" | "site" | "desconhecido";
      verificadoEm: string;
    }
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
  const estado = await lerEcraFestivo(MODO_FESTIVO_PADRAO, true);
  return {
    ok: true,
    modo: estado.modo,
    atualizadoEm: estado.atualizadoEm,
    atualizadoPorNome: estado.atualizadoPorNome,
  };
}

/**
 * Confirmação real do que o domínio público está a mostrar.
 *
 * Faz um pedido ao próprio site **sem cookies** (como um visitante anónimo) e
 * lê o que responde: ecrã Feliz Natal, ecrã Feliz Ano Novo ou o site normal.
 * Serve para o painel mostrar «aplicado publicamente» com base no que o
 * servidor realmente entrega — não apenas no que ficou gravado na base.
 */
export async function verificarEstadoPublico(): Promise<EstadoPublico> {
  const perfil = await getProfile();
  if (!ehGestorMaximo(perfil)) {
    return { ok: false, erro: "Apenas o Gestor Máximo pode verificar o estado público." };
  }

  try {
    const cabecalhos = await headers();
    const host = cabecalhos.get("x-forwarded-host") ?? cabecalhos.get("host");
    if (!host) return { ok: false, erro: "Não foi possível determinar o endereço do site." };
    const proto =
      cabecalhos.get("x-forwarded-proto") ??
      (/^(localhost|127\.)/.test(host) ? "http" : "https");

    const resposta = await fetch(`${proto}://${host}/`, {
      method: "GET",
      redirect: "manual",
      cache: "no-store",
      headers: { "Cache-Control": "no-cache" },
      signal: AbortSignal.timeout(6000),
    });
    const corpo = await resposta.text().catch(() => "");

    let modoPublico: "natal" | "ano_novo" | "site" | "desconhecido" = "desconhecido";
    if (corpo.includes("natal-titulo")) modoPublico = "natal";
    else if (corpo.includes("ano-titulo")) modoPublico = "ano_novo";
    else if (corpo.includes("INUKA · Always with you") || corpo.includes('href="/catalogo"')) {
      modoPublico = "site";
    }

    return {
      ok: true,
      status: resposta.status,
      modoPublico,
      verificadoEm: new Date().toISOString(),
    };
  } catch {
    return { ok: false, erro: "Sem resposta do domínio público dentro do tempo limite." };
  }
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
  // Modo de simulação: nenhuma alteração real é gravada.
  if (await getSimulacaoAtiva()) {
    return { ok: false, erro: "Operação indisponível em modo de simulação." };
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
    // antigo). Expira sozinho; os outros visitantes leem a base em ≤ 1 s.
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
