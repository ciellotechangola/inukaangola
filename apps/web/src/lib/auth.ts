import { cache } from "react";
import { cookies } from "next/headers";
import { createClientServer } from "./supabase-server";
import { Profile } from "@/types";
import {
  COOKIE_SIMULACAO,
  aplicarSimulacao,
  lerSimulacaoDoValor,
  type SimulacaoSessao,
} from "./simulacao";

export async function getSession() {
  const supabase = await createClientServer();
  const { data, error } = await supabase.auth.getSession();
  if (error) return null;
  return data.session;
}

export async function getUser() {
  const supabase = await createClientServer();
  const { data, error } = await supabase.auth.getUser();
  if (error || !data.user) return null;
  return data.user;
}

/**
 * O perfil real da sessão (nunca o simulado). Serve para validar a simulação:
 * só um gestor autêntico pode simular outro perfil.
 */
const perfilReal = cache(async (): Promise<Profile | null> => {
  const supabase = await createClientServer();
  const { data: userData } = await supabase.auth.getUser();
  if (!userData.user) return null;
  const { data, error } = await supabase
    .from("profiles")
    .select("*")
    .eq("id", userData.user.id)
    .single();
  if (error) return null;
  return data as Profile;
});

export async function getRealProfile(): Promise<Profile | null> {
  return perfilReal();
}

/**
 * Perfil que a aplicação deve mostrar.
 *
 * Em modo de simulação (cookie `inuka_simulacao` + sessão real de gestor)
 * devolve o perfil real com o papel e o nome do perfil simulado. O `id`
 * continua a ser o do gestor — a sessão Supabase não muda e nenhuma escrita
 * real acontece (ver `lib/simulacao.ts` e migração 0061).
 */
export const getProfile = cache(async (): Promise<Profile | null> => {
  const real = await perfilReal();
  if (!real) return null;
  if (real.role !== "manager") return real;

  const jar = await cookies();
  const sim = lerSimulacaoDoValor(jar.get(COOKIE_SIMULACAO)?.value);
  if (!sim) return real;
  return aplicarSimulacao(real, sim);
});

/**
 * Sessão de simulação válida (ou `null`). Só existe quando quem está
 * autenticado é mesmo gestor — um cookie forjado por outro perfil é ignorado.
 */
export const getSimulacaoAtiva = cache(async (): Promise<SimulacaoSessao | null> => {
  const real = await perfilReal();
  if (!real || real.role !== "manager") return null;
  const jar = await cookies();
  return lerSimulacaoDoValor(jar.get(COOKIE_SIMULACAO)?.value);
});

export async function signOut() {
  const supabase = await createClientServer();
  await supabase.auth.signOut();
}
