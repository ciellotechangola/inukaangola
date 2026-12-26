/**
 * Ecrã festivo do site — Natal 2026 / Ano Novo 2027.
 *
 * O site pode estar em três estados, escolhidos pelo Gestor Máximo no perfil
 * dele (`/gerente/perfil`) e guardados em `platform_settings`, chave
 * `ecra_festivo`:
 *
 *  - `natal`      → o site mostra o ecrã «Feliz Natal» e fica fechado;
 *  - `ano_novo`   → o site mostra o ecrã «Feliz Ano Novo 2027» e fica fechado;
 *  - `desativado` → o site fica aberto, com todas as funcionalidades.
 *
 * Este ficheiro é **puro** (sem acesso à base nem ao servidor): pode ser
 * importado pelo proxy, por páginas de servidor e por componentes de browser.
 */

export type ModoFestivo = "desativado" | "natal" | "ano_novo";

/** Chave em `platform_settings`. */
export const CHAVE_ECRA_FESTIVO = "ecra_festivo";

/**
 * Cookie curto com o modo acabado de escolher pelo Gestor Máximo.
 *
 * O proxy tem uma cache de poucos segundos e pode correr em várias instâncias:
 * sem este cookie, o clique no perfil podia chegar a uma instância que ainda
 * tinha o modo antigo e o ecrã só aparecia uns segundos depois. O cookie vale
 * só para o browser do gestor e expira sozinho; todos os outros visitantes
 * apanham a alteração pela base em poucos segundos.
 */
export const COOKIE_ECRA_FESTIVO = "inuka_ecra_festivo";

/**
 * Estado quando ainda não há nada gravado na base: o ecrã de Natal, que é o
 * que está no ar desde o dia 23. O dono muda no perfil quando quiser.
 */
export const MODO_FESTIVO_PADRAO: ModoFestivo = "natal";

/** Rota interna de cada ecrã (não aparece no URL de quem visita o site). */
export const ROTAS_ECRA_FESTIVO: Record<Exclude<ModoFestivo, "desativado">, string> = {
  natal: "/natal",
  ano_novo: "/ano-novo",
};

export const OPCOES_ECRA_FESTIVO: {
  valor: ModoFestivo;
  titulo: string;
  descricao: string;
}[] = [
  {
    valor: "natal",
    titulo: "Feliz Natal",
    descricao:
      "Mostra o ecrã «Feliz Natal 2026». O site fica fechado a todos excepto ao Gestor Máximo.",
  },
  {
    valor: "ano_novo",
    titulo: "Feliz Ano Novo 2027",
    descricao:
      "Mostra o ecrã «Feliz Ano Novo 2027». O site fica fechado a todos excepto ao Gestor Máximo.",
  },
  {
    valor: "desativado",
    titulo: "Desativado",
    descricao:
      "Sem ecrã festivo. O site fica acessível normalmente, com todas as funcionalidades.",
  },
];

/** Aceita o que vier da base e devolve sempre um modo válido. */
export function normalizarModoFestivo(valor: unknown): ModoFestivo {
  let bruto: unknown = valor;
  if (bruto && typeof bruto === "object" && "modo" in (bruto as Record<string, unknown>)) {
    bruto = (bruto as Record<string, unknown>).modo;
  }
  const texto = typeof bruto === "string" ? bruto.trim().toLowerCase() : "";
  if (texto === "natal" || texto === "ano_novo" || texto === "desativado") {
    return texto;
  }
  return MODO_FESTIVO_PADRAO;
}

/** Rota do ecrã para um modo; `null` quando o site está aberto. */
export function rotaDoModo(modo: ModoFestivo): string | null {
  if (modo === "natal") return ROTAS_ECRA_FESTIVO.natal;
  if (modo === "ano_novo") return ROTAS_ECRA_FESTIVO.ano_novo;
  return null;
}

/** Lê o cookie do modo; `null` se não existir ou não for um modo válido. */
export function modoDoCookie(valor: string | undefined | null): ModoFestivo | null {
  const texto = (valor ?? "").trim().toLowerCase();
  if (texto === "natal" || texto === "ano_novo" || texto === "desativado") return texto;
  return null;
}

/** `/natal`, `/natal/…`, `/ano-novo`, `/ano-novo/…` — as rotas dos ecrãs. */
export function ehRotaFestiva(pathname: string): boolean {
  return Object.values(ROTAS_ECRA_FESTIVO).some(
    (rota) => pathname === rota || pathname.startsWith(`${rota}/`)
  );
}

/** Nome legível do modo (para o perfil do gestor). */
export function nomeDoModo(modo: ModoFestivo): string {
  if (modo === "natal") return "Feliz Natal";
  if (modo === "ano_novo") return "Feliz Ano Novo 2027";
  return "Desativado";
}
