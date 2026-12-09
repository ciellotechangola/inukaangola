import type { Profile } from "@/types";

/** Número oficial do proprietário — a única conta com visão nacional. */
export const TELEFONE_GESTOR_MAXIMO = "930800698";

/** Só os dígitos, para aceitar `+244 930 800 698`, `930800698`, etc. */
export function soDigitos(valor: string | null | undefined): string {
  return (valor ?? "").replace(/\D/g, "");
}

/**
 * O Gestor Máximo identifica-se pelo número oficial, não por uma bandeira que
 * qualquer gestor pudesse escrever. A bandeira `is_national_admin` continua a
 * existir por compatibilidade, mas a decisão é esta.
 */
export function ehGestorMaximo(
  perfil: Pick<Profile, "role" | "phone"> | null | undefined
): boolean {
  if (!perfil || perfil.role !== "manager") return false;
  return soDigitos(perfil.phone).endsWith(TELEFONE_GESTOR_MAXIMO);
}

/** Um gestor que não é o dono está limitado à sua província. */
export function ehGestorProvincial(
  perfil: Pick<Profile, "role" | "phone"> | null | undefined
): boolean {
  return perfil?.role === "manager" && !ehGestorMaximo(perfil);
}
