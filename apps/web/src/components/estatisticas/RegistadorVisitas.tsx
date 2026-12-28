"use client";

import { usePathname } from "next/navigation";
import { useEffect, useRef } from "react";
import { simulacaoAtivaNoBrowser } from "@/lib/simulacao";

/**
 * Registo de visitas do site (analytics interno anónimo).
 *
 * Montado uma vez no layout raiz: a cada mudança de página envia um POST para
 * `/api/estatisticas/visita` com um identificador anónimo do visitante
 * (localStorage) e da sessão (sessionStorage, renovada após 30 min sem
 * actividade). Nada de dados pessoais: sem IP, sem cookies de publicidade.
 *
 * - Respeita «Do Not Track» do browser.
 * - O ecrã festivo (Feliz Natal / Feliz Ano Novo 2027) é detectado pela
 *   página que está no DOM: o proxy reescreve o URL para `/natal` ou
 *   `/ano-novo` sem mudar o endereço no browser, por isso o caminho sozinho
 *   não distinguiria o site normal da experiência festiva.
 * - Recarregar a página não duplica: o servidor ignora a mesma sessão no
 *   mesmo caminho em menos de 5 segundos (`registar_visita_site`).
 * - Se o pedido falhar (rede, modo festivo, base em manutenção) o site
 *   continua a funcionar normalmente — este componente nunca mostra erros.
 */

const CHAVE_VISITANTE = "inuka_vid";
const CHAVE_SESSAO = "inuka_sessao";
const SESSAO_MS = 30 * 60 * 1000;
const ESPERA_MS = 450;
const REPETICAO_MS = 4000;

type Ecra = "site" | "natal" | "ano_novo";

let ultimoPedido = { caminho: "", ecra: "", quando: 0 };

function novoUuid(): string {
  try {
    if (typeof crypto !== "undefined" && typeof crypto.randomUUID === "function") {
      return crypto.randomUUID();
    }
  } catch {
    // continua com o método manual
  }
  const bytes = new Uint8Array(16);
  if (typeof crypto !== "undefined" && typeof crypto.getRandomValues === "function") {
    crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < 16; i++) bytes[i] = Math.floor(Math.random() * 256);
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const h = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

function uuidValido(valor: string | null): valor is string {
  return !!valor && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(valor);
}

/** Identificador persistente do visitante (sobrevive a fechar o browser). */
function obterVisitante(): string {
  try {
    const guardado = window.localStorage.getItem(CHAVE_VISITANTE);
    if (uuidValido(guardado)) return guardado;
    const id = novoUuid();
    window.localStorage.setItem(CHAVE_VISITANTE, id);
    return id;
  } catch {
    return novoUuid();
  }
}

/**
 * Identificador da sessão: vive no `sessionStorage` (um separador = uma
 * sessão; recarregar mantém a mesma). Passados 30 minutos sem actividade
 * começa uma sessão nova.
 */
function obterSessao(): string {
  try {
    const agora = Date.now();
    const bruto = window.sessionStorage.getItem(CHAVE_SESSAO);
    if (bruto) {
      const guardado = JSON.parse(bruto) as { id?: string; ultimo?: number };
      if (uuidValido(guardado.id ?? null) && agora - Number(guardado.ultimo ?? 0) < SESSAO_MS) {
        window.sessionStorage.setItem(
          CHAVE_SESSAO,
          JSON.stringify({ id: guardado.id, ultimo: agora })
        );
        return guardado.id as string;
      }
    }
    const id = novoUuid();
    window.sessionStorage.setItem(CHAVE_SESSAO, JSON.stringify({ id, ultimo: agora }));
    return id;
  } catch {
    return novoUuid();
  }
}

function ecraActual(): Ecra {
  if (typeof document === "undefined") return "site";
  if (document.querySelector(".natal-pagina")) return "natal";
  if (document.querySelector(".ano-pagina")) return "ano_novo";
  return "site";
}

function utmActual(): string {
  try {
    const params = new URLSearchParams(window.location.search);
    return (params.get("utm_source") ?? "").trim().slice(0, 40);
  } catch {
    return "";
  }
}

function pediuParaNaoSerSeguido(): boolean {
  try {
    const nav = navigator as Navigator & { doNotTrack?: string | null };
    const win = window as Window & { doNotTrack?: string | null };
    const valor = nav.doNotTrack ?? win.doNotTrack;
    return valor === "1" || valor === "yes";
  } catch {
    return false;
  }
}

export default function RegistadorVisitas() {
  const pathname = usePathname();
  const primeira = useRef(true);

  useEffect(() => {
    if (pediuParaNaoSerSeguido()) return;
    // Modo de simulação: não conta visitas reais.
    if (simulacaoAtivaNoBrowser()) return;

    const temporizador = window.setTimeout(() => {
      try {
        const ecra = ecraActual();
        const caminho = window.location.pathname || "/";
        const agora = Date.now();

        // Evita pedidos repetidos do próprio browser (eventos duplicados).
        if (
          ultimoPedido.caminho === caminho &&
          ultimoPedido.ecra === ecra &&
          agora - ultimoPedido.quando < REPETICAO_MS
        ) {
          return;
        }
        ultimoPedido = { caminho, ecra, quando: agora };

        const referenciador = primeira.current ? (document.referrer || "").slice(0, 500) : "";
        primeira.current = false;

        const corpo = JSON.stringify({
          visitante: obterVisitante(),
          sessao: obterSessao(),
          caminho,
          ecra,
          referenciador,
          utm: utmActual(),
        });

        void fetch("/api/estatisticas/visita", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: corpo,
          keepalive: true,
          cache: "no-store",
        }).catch(() => {
          // silencioso de propósito
        });
      } catch {
        // nunca perturbar a navegação
      }
    }, ESPERA_MS);

    return () => window.clearTimeout(temporizador);
  }, [pathname]);

  return null;
}
