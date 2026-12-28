"use client";

import { useEffect, useState } from "react";
import { FlaskConical, LogOut, Play, ShieldCheck } from "lucide-react";
import {
  PAPEIS_SIMULAVEIS,
  lerSimulacaoNoBrowser,
  opcaoDeSimulacao,
  type OpcaoSimulacao,
  type SimulacaoSessao,
} from "@/lib/simulacao";
import { limparDadosSimulados } from "@/lib/simulacao-store";

/**
 * «SIMULAR PERFIS» — cartão nas Definições do gestor.
 *
 * Permite entrar em qualquer perfil existente na plataforma com a mesma
 * interface e funcionalidades, para testar compras, encomendas, carrinho,
 * pagamentos fictícios, comissões e restantes operações sem tocar em dados
 * reais. A troca de perfil faz-se sem terminar sessão: a faixa «MODO DE
 * SIMULAÇÃO» no topo tem o selector e o botão «TERMINAR SIMULAÇÃO».
 */
export default function SimuladorPerfis() {
  const [actual, setActual] = useState<SimulacaoSessao | null>(null);
  const [aEntrar, setAEntrar] = useState<string | null>(null);
  const [erro, setErro] = useState("");

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- ler cookie na montagem
    setActual(lerSimulacaoNoBrowser());
  }, []);

  async function entrar(opcao: OpcaoSimulacao) {
    if (aEntrar) return;
    setAEntrar(opcao.papel);
    setErro("");
    try {
      const r = await fetch("/api/simulacao", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ papel: opcao.papel }),
      });
      const dados = (await r.json().catch(() => ({}))) as { ok?: boolean; area?: string; erro?: string };
      if (!r.ok || !dados.ok) throw new Error(dados.erro ?? "Não foi possível iniciar a simulação.");
      limparDadosSimulados();
      // Recarregamento completo: o servidor tem de reler o cookie novo.
      window.location.assign(dados.area ?? opcao.area);
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível iniciar a simulação.");
      setAEntrar(null);
    }
  }

  async function terminar() {
    if (aEntrar) return;
    setAEntrar("terminar");
    setErro("");
    try {
      await fetch("/api/simulacao", { method: "DELETE" });
      limparDadosSimulados();
      setActual(null);
      // eslint-disable-next-line @next/next/no-location-assign-relative-destination
      window.location.assign("/gerente");
    } catch {
      setErro("Não foi possível terminar a simulação.");
      setAEntrar(null);
    }
  }

  const actualOpcao = actual ? opcaoDeSimulacao(actual.papel) : null;

  return (
    <section
      id="simular-perfis"
      className="mt-10 rounded-2xl border border-[#D4A017]/40 bg-[#17150D] p-5 sm:p-6"
    >
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <p className="inline-flex items-center gap-1.5 rounded-full bg-[#D4A017] px-2.5 py-0.5 text-[10px] font-bold uppercase tracking-wider text-[#111111]">
            <FlaskConical className="h-3 w-3" />
            Simular perfis
          </p>
          <h2 className="mt-2 text-xl font-light text-[#F5F5F5]">
            Entrar na aplicação como outro perfil
          </h2>
          <p className="mt-1 max-w-2xl text-sm leading-relaxed text-[#A3A3A3]">
            Escolha um perfil e percorra a aplicação com a mesma interface e funcionalidades que
            esse utilizador vê. Pode comprar, encomendar, usar o carrinho, registar vendas e
            testar pagamentos — tudo <strong className="text-[#FFD76A]">fictício</strong>.
          </p>
        </div>
      </div>

      <ul className="mt-4 grid gap-2 rounded-xl border border-[#3A3218] bg-[#100E08] p-3 text-xs leading-relaxed text-[#C9B36B] sm:grid-cols-3">
        <li className="flex gap-2">
          <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-[#D4A017]" />
          Não altera stock, vendas, dinheiro, comissões nem encomendas reais.
        </li>
        <li className="flex gap-2">
          <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-[#D4A017]" />
          Não executa pagamentos, comprovativos, mensagens nem notificações reais.
        </li>
        <li className="flex gap-2">
          <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-[#D4A017]" />
          A faixa «MODO DE SIMULAÇÃO» permite trocar de perfil ou terminar a qualquer momento.
        </li>
      </ul>

      {actual && (
        <div className="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-[#6B5A24] bg-[#2A2108] px-4 py-3">
          <p className="text-sm text-[#FFE9A8]">
            Simulação activa:{" "}
            <strong className="text-[#FFD76A]">{actualOpcao?.etiqueta ?? actual.papel}</strong>
          </p>
          <button
            type="button"
            onClick={() => void terminar()}
            disabled={aEntrar !== null}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-1.5 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-60"
          >
            <LogOut className="h-3.5 w-3.5" />
            Terminar simulação
          </button>
        </div>
      )}

      <div className="mt-5 grid gap-3 sm:grid-cols-2">
        {PAPEIS_SIMULAVEIS.map((opcao) => {
          const activo = actual?.papel === opcao.papel;
          return (
            <article
              key={opcao.papel}
              className={`flex flex-col justify-between gap-3 rounded-xl border p-4 transition ${
                activo
                  ? "border-[#D4A017] bg-[#211B0B]"
                  : "border-[#2A2A2A] bg-[#141414] hover:border-[#D4A017]/50"
              }`}
            >
              <div>
                <div className="flex items-center gap-2">
                  <span
                    className="h-2.5 w-2.5 shrink-0 rounded-full"
                    style={{ backgroundColor: opcao.cor }}
                    aria-hidden
                  />
                  <h3 className="text-sm font-medium text-[#F5F5F5]">{opcao.etiqueta}</h3>
                  {activo && (
                    <span className="rounded-full bg-[#D4A017] px-2 py-0.5 text-[10px] font-bold uppercase text-[#111111]">
                      Em simulação
                    </span>
                  )}
                </div>
                <p className="mt-1.5 text-xs leading-relaxed text-[#8A8A8A]">{opcao.descricao}</p>
              </div>
              <button
                type="button"
                onClick={() => void entrar(opcao)}
                disabled={aEntrar !== null}
                className="inline-flex items-center justify-center gap-1.5 rounded-lg border border-[#D4A017]/50 px-3 py-2 text-xs font-medium text-[#D4A017] transition hover:bg-[#D4A017] hover:text-[#111111] disabled:opacity-50"
              >
                <Play className="h-3.5 w-3.5" />
                {aEntrar === opcao.papel ? "A entrar…" : `Entrar como ${opcao.etiqueta}`}
              </button>
            </article>
          );
        })}
      </div>

      {erro && (
        <p className="mt-4 rounded-lg border border-[#7A2020] bg-[#2A1010] px-3 py-2 text-xs text-[#FCA5A5]">
          {erro}
        </p>
      )}

      <p className="mt-4 text-[11px] leading-relaxed text-[#6F6F6F]">
        Perfis disponíveis na plataforma: Cliente, Colaborador de vendas, Vendedor de loja,
        Revendedor (grosso) e Apoio Inuka Business (gestor). Não existe perfil de «Entregador» —
        a entrega é uma etapa das encomendas, não um papel com área própria. As encomendas
        fictícias ficam guardadas apenas neste dispositivo e são apagadas ao terminar a simulação.
      </p>
    </section>
  );
}
