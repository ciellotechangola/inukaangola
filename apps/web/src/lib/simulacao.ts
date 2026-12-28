/**
 * Simulação de perfis — a parte partilhada entre servidor, proxy e browser.
 *
 * O gerente entra num perfil (cliente, colaborador, vendedor de loja,
 * revendedor ou gestor) sem largar a conta real. A sessão de simulação vive
 * num cookie (`inuka_simulacao`) com o papel escolhido; **só é aceite quando
 * a sessão real é de um gestor** — a validação é feita no servidor (proxy,
 * `getProfile` e rota `/api/simulacao`). Um visitante que escreva o cookie à
 * mão não ganha nada.
 *
 * Regra de ouro: em simulação **nada é escrito na base real**. O cliente
 * Supabase do browser passa a devolver respostas fictícias para escritas e
 * envia o cabeçalho `x-inuka-simulacao`, que a base recusa (migração 0061).
 * As leituras (catálogo, stock, produtos, províncias) continuam reais — são
 * só leitura e é o que permite testar a interface com dados verdadeiros.
 */

import type { Profile, UserRole } from "@/types";
import type { MinhaRevenda } from "./revenda";

export const COOKIE_SIMULACAO = "inuka_simulacao";
export const CABECALHO_SIMULACAO = "x-inuka-simulacao";

export type PapelSimulavel = Exclude<UserRole, "visitor">;

export interface SimulacaoSessao {
  papel: PapelSimulavel;
  /** Nome fictício mostrado no cabeçalho e no painel. */
  nome: string;
  /** ISO — quando a simulação começou (para auditoria visual). */
  inicio: string;
}

export interface OpcaoSimulacao {
  papel: PapelSimulavel;
  etiqueta: string;
  descricao: string;
  area: string;
  cor: string;
}

/**
 * Perfis que existem na plataforma. Não há perfil de «Entregador»: a entrega
 * é uma etapa das encomendas, não um papel com área própria.
 */
export const PAPEIS_SIMULAVEIS: OpcaoSimulacao[] = [
  {
    papel: "customer",
    etiqueta: "Cliente",
    descricao: "Compra, carrinho, encomendas, favoritos e reservas.",
    area: "/cliente",
    cor: "#E0E0E0",
  },
  {
    papel: "seller",
    etiqueta: "Colaborador de vendas",
    descricao: "Carteira de clientes, vendas, comissões e formação.",
    area: "/vendedor",
    cor: "#7BA7D9",
  },
  {
    papel: "store_seller",
    etiqueta: "Vendedor de loja",
    descricao: "Stock, venda ao balcão e encomendas da loja.",
    area: "/loja",
    cor: "#5FBF8F",
  },
  {
    papel: "reseller",
    etiqueta: "Revendedor (grosso)",
    descricao: "Catálogo de grosso, kits 2027 e encomendas de revenda.",
    area: "/revenda/catalogo",
    cor: "#D9A05B",
  },
  {
    papel: "manager",
    etiqueta: "Apoio Inuka Business (gestor)",
    descricao: "Painel de gestão completo, com todas as operações bloqueadas.",
    area: "/gerente",
    cor: "#D4A017",
  },
];

const PAPEIS = new Set<string>(PAPEIS_SIMULAVEIS.map((o) => o.papel));

export function opcaoDeSimulacao(papel: string | null | undefined): OpcaoSimulacao | null {
  return PAPEIS_SIMULAVEIS.find((o) => o.papel === papel) ?? null;
}

function b64urlCodificar(texto: string): string {
  if (typeof Buffer !== "undefined") {
    return Buffer.from(texto, "utf8").toString("base64url");
  }
  const bytes = new TextEncoder().encode(texto);
  let binario = "";
  for (const b of bytes) binario += String.fromCharCode(b);
  return btoa(binario).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function b64urlDescodificar(valor: string): string {
  if (typeof Buffer !== "undefined") {
    return Buffer.from(valor, "base64url").toString("utf8");
  }
  const normal = valor.replace(/-/g, "+").replace(/_/g, "/");
  const binario = atob(normal + "===".slice((normal.length + 3) % 4));
  const bytes = Uint8Array.from(binario, (c) => c.charCodeAt(0));
  return new TextDecoder().decode(bytes);
}

export function codificarSimulacao(sessao: SimulacaoSessao): string {
  return b64urlCodificar(JSON.stringify(sessao));
}

/** Lê e valida o valor do cookie. Qualquer lixo devolve `null`. */
export function lerSimulacaoDoValor(valor: string | null | undefined): SimulacaoSessao | null {
  if (!valor) return null;
  try {
    const bruto = JSON.parse(b64urlDescodificar(valor)) as Record<string, unknown>;
    const papel = String(bruto.papel ?? "");
    if (!PAPEIS.has(papel)) return null;
    const nome = String(bruto.nome ?? "").trim().slice(0, 80);
    const inicio = String(bruto.inicio ?? "");
    return {
      papel: papel as PapelSimulavel,
      nome: nome || nomeSimulacao(papel),
      inicio: /^\d{4}-\d{2}-\d{2}T/.test(inicio) ? inicio : new Date().toISOString(),
    };
  } catch {
    return null;
  }
}

export function nomeSimulacao(papel: string): string {
  const opcao = opcaoDeSimulacao(papel);
  return `Simulação · ${opcao?.etiqueta ?? "Perfil"}`;
}

export function criarSessaoSimulacao(papel: PapelSimulavel): SimulacaoSessao {
  return { papel, nome: nomeSimulacao(papel), inicio: new Date().toISOString() };
}

/** Lê o cookie no browser (não httpOnly, para o cabeçalho e o banner). */
export function lerSimulacaoNoBrowser(): SimulacaoSessao | null {
  if (typeof document === "undefined") return null;
  const partes = document.cookie ? document.cookie.split("; ") : [];
  for (const parte of partes) {
    const i = parte.indexOf("=");
    if (i < 0) continue;
    if (parte.slice(0, i) === COOKIE_SIMULACAO) {
      return lerSimulacaoDoValor(decodeURIComponent(parte.slice(i + 1)));
    }
  }
  return null;
}

export function simulacaoAtivaNoBrowser(): boolean {
  return lerSimulacaoNoBrowser() !== null;
}

/**
 * O perfil que a interface mostra durante a simulação. O `id` continua a ser
 * o do gestor real (é a sessão que fala com a base); só o papel e o nome
 * mudam — é o que faz o proxy, o menu e as páginas mostrarem a área do
 * perfil escolhido.
 */
export function aplicarSimulacao(real: Profile, sim: SimulacaoSessao): Profile {
  return {
    ...real,
    role: sim.papel,
    full_name: sim.nome,
    referencia: sim.papel === real.role ? real.referencia : "SIMULACAO",
  };
}

/**
 * Ficha de revendedor fictícia para a simulação.
 *
 * A base devolve `revendedor: null` para quem não é revendedor (o gestor não
 * tem ficha de grosso), e as páginas de revenda redireccionavam para a
 * candidatura. Em simulação usa-se esta ficha — com os valores por omissão da
 * casa (mínimo 5 unidades) — para o catálogo, os kits e o checkout abrirem
 * exactamente como para um revendedor real.
 */
export function painelRevendaSimulado(profile: Profile): MinhaRevenda {
  return {
    revendedor: {
      id: `sim-${profile.id}`,
      tipo: "pessoa",
      nome: "Revendedor (simulação)",
      nif: null,
      telefone: profile.phone ?? "+244 900 000 000",
      email: profile.email ?? null,
      provincia_id: profile.provincia_id ?? null,
      provincia: null,
      loja_id: null,
      desconto: null,
      minimo_unidades: 5,
      status: "activo",
      nota: "Ficha fictícia — modo de simulação.",
    },
    regras: {
      minimo_unidades: 5,
      minimo_produtos: 1,
      reducoes: [],
      margem_alvo: 0.2,
      margem_max: 0.3,
    },
    stats: {
      pedidos: 0,
      em_curso: 0,
      entregues: 0,
      valor_total: 0,
      valor_em_curso: 0,
    },
    gestores: { provincia: null, nacional: null },
  };
}
