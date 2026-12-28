"use client";

import { useEffect, useState } from "react";
import { FlaskConical, LogOut, RefreshCw } from "lucide-react";
import {
  PAPEIS_SIMULAVEIS,
  lerSimulacaoNoBrowser,
  opcaoDeSimulacao,
  type PapelSimulavel,
  type SimulacaoSessao,
} from "@/lib/simulacao";
import { limparDadosSimulados } from "@/lib/simulacao-store";

/**
 * Faixa «MODO DE SIMULAÇÃO» — visível em todas as páginas enquanto o gestor
 * está a testar outro perfil.
 *
 * Lê o cookie no browser (não httpOnly). Só aparece quando o cookie existe;
 * quem o escrever à mão sem ser gestor não ganha nada, porque o servidor
 * ignora a simulação fora de uma sessão real de gestor.
 */
export default function BannerSimulacao() {
  const [sessao, setSessao] = useState<SimulacaoSessao | null>(null);
  const [aTrocar, setATrocar] = useState(false);
  const [erro, setErro] = useState("");

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- ler cookie na montagem
    setSessao(lerSimulacaoNoBrowser());
  }, []);

  if (!sessao) return null;
  const opcao = opcaoDeSimulacao(sessao.papel);

  async function trocar(papel: string) {
    if (aTrocar || papel === sessao?.papel) return;
    setATrocar(true);
    setErro("");
    try {
      const r = await fetch("/api/simulacao", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ papel }),
      });
      const dados = (await r.json().catch(() => ({}))) as { ok?: boolean; area?: string; erro?: string };
      if (!r.ok || !dados.ok) throw new Error(dados.erro ?? "Não foi possível trocar de perfil.");
      // Recarregamento completo: o servidor tem de reler o cookie novo.
      window.location.assign(dados.area ?? "/");
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível trocar de perfil.");
      setATrocar(false);
    }
  }

  async function terminar() {
    if (aTrocar) return;
    setATrocar(true);
    setErro("");
    try {
      await fetch("/api/simulacao", { method: "DELETE" });
      limparDadosSimulados();
      // eslint-disable-next-line @next/next/no-location-assign-relative-destination
      window.location.assign("/gerente");
    } catch {
      setErro("Não foi possível terminar a simulação.");
      setATrocar(false);
    }
  }

  return (
    <div
      role="status"
      aria-live="polite"
      data-testid="banner-simulacao"
      className="sticky top-0 z-[70] border-b-2 border-[#D4A017] bg-[#2A2108] text-[#FFE9A8] shadow-lg"
    >
      <div className="mx-auto flex max-w-7xl flex-wrap items-center gap-x-3 gap-y-2 px-3 py-2 sm:px-4">
        <span className="inline-flex items-center gap-1.5 rounded-full bg-[#D4A017] px-2.5 py-1 text-[11px] font-bold uppercase tracking-wider text-[#111111]">
          <FlaskConical className="h-3.5 w-3.5" />
          Modo de simulação
        </span>

        <p className="min-w-0 flex-1 text-xs leading-snug">
          <span className="font-semibold text-[#FFD76A]">
            {opcao?.etiqueta ?? sessao.papel}
          </span>
          <span className="hidden text-[#C9B36B] sm:inline">
            {" "}
            · Operações fictícias. Stock, vendas, pagamentos, comissões e encomendas reais não são
            alterados.
          </span>
        </p>

        <div className="flex flex-wrap items-center gap-2">
          <label className="sr-only" htmlFor="banner-trocar-perfil">
            Trocar perfil simulado
          </label>
          <div className="relative">
            <RefreshCw className="pointer-events-none absolute left-2 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-[#D4A017]" />
            <select
              id="banner-trocar-perfil"
              value={sessao.papel}
              disabled={aTrocar}
              onChange={(e) => void trocar(e.target.value as PapelSimulavel)}
              className="h-8 rounded-lg border border-[#6B5A24] bg-[#1A1508] pl-7 pr-2 text-xs text-[#FFE9A8] focus:border-[#D4A017] focus:outline-none disabled:opacity-60"
            >
              {PAPEIS_SIMULAVEIS.map((o) => (
                <option key={o.papel} value={o.papel}>
                  {o.etiqueta}
                </option>
              ))}
            </select>
          </div>

          <button
            type="button"
            onClick={() => void terminar()}
            disabled={aTrocar}
            className="inline-flex h-8 items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-60"
          >
            <LogOut className="h-3.5 w-3.5" />
            Terminar simulação
          </button>
        </div>

        {erro && <p className="w-full text-[11px] text-[#FCA5A5]">{erro}</p>}
      </div>
    </div>
  );
}
