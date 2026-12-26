"use client";

import { useEffect, useState } from "react";
import {
  OPCOES_ECRA_FESTIVO,
  nomeDoModo,
  rotaDoModo,
  type ModoFestivo,
} from "@/lib/ecra-festivo";
import {
  alterarEcraFestivo,
  obterEcraFestivoAtual,
  verificarEstadoPublico,
} from "./actions";

type EstadoPublicoVisto =
  | { ok: true; status: number; modoPublico: "natal" | "ano_novo" | "site" | "desconhecido"; verificadoEm: string }
  | { ok: false; erro: string };

const NOME_PUBLICO: Record<string, string> = {
  natal: "o ecrã Feliz Natal",
  ano_novo: "o ecrã Feliz Ano Novo 2027",
  site: "o site normal",
  desconhecido: "uma página não reconhecida",
};

function formatarDataHora(iso: string): string {
  return new Date(iso).toLocaleString("pt-PT", {
    dateStyle: "short",
    timeStyle: "short",
    // Fuso fixo: servidor e browser escrevem o mesmo texto (sem erro de hidratação).
    timeZone: "Africa/Luanda",
  });
}

function formatarHora(iso: string): string {
  return new Date(iso).toLocaleTimeString("pt-PT", {
    hour: "2-digit",
    minute: "2-digit",
    timeZone: "Africa/Luanda",
  });
}

/**
 * Controlo do ecrã festivo do site — só aparece ao Gestor Máximo.
 *
 * Três opções: «Feliz Natal», «Feliz Ano Novo 2027» e «Desativado».
 *
 * Clicar numa opção **aplica-a de imediato**: grava em `platform_settings`
 * (chave `ecra_festivo`), o servidor deixa um cookie curto com o modo novo e o
 * browser segue logo para o ecrã escolhido (`/natal`, `/ano-novo`) ou para a
 * página inicial (`/`), quando a opção é «Desativado». Não há segundo passo
 * nem botão «Guardar» — o clique é a transição.
 *
 * O painel mostra ainda o estado global, quem alterou por último e uma
 * confirmação real do domínio público (pedido anónimo ao próprio site).
 */
export default function ControloEcraFestivo({
  modoInicial,
  atualizadoEm,
}: {
  modoInicial: ModoFestivo;
  atualizadoEm: string | null;
}) {
  const [modoAtual, setModoAtual] = useState<ModoFestivo>(modoInicial);
  const [aAplicar, setAAplicar] = useState<ModoFestivo | null>(null);
  const [erro, setErro] = useState<string | null>(null);
  const [quando, setQuando] = useState<string | null>(atualizadoEm);
  const [autor, setAutor] = useState<string | null>(null);
  const [publico, setPublico] = useState<EstadoPublicoVisto | null>(null);
  const [aVerificar, setAVerificar] = useState(false);

  // O servidor pode mandar novos props depois de guardar.
  useEffect(() => {
    setModoAtual(modoInicial);
    setQuando(atualizadoEm);
  }, [modoInicial, atualizadoEm]);

  async function verificarPublico() {
    setAVerificar(true);
    try {
      const r = await verificarEstadoPublico();
      if (r.ok) {
        setPublico({
          ok: true,
          status: r.status,
          modoPublico: r.modoPublico,
          verificadoEm: r.verificadoEm,
        });
      } else {
        setPublico({ ok: false, erro: r.erro });
      }
    } catch {
      setPublico({ ok: false, erro: "Não foi possível verificar o domínio público." });
    } finally {
      setAVerificar(false);
    }
  }

  // Ao abrir, confirma na base qual é a opção ativa (e quem a gravou) e
  // verifica o que o domínio público está realmente a entregar.
  useEffect(() => {
    let cancelado = false;
    obterEcraFestivoAtual()
      .then((r) => {
        if (cancelado || !r.ok) return;
        setModoAtual(r.modo);
        setQuando(r.atualizadoEm);
        setAutor(r.atualizadoPorNome);
      })
      .catch(() => {});
    verificarPublico();
    return () => {
      cancelado = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function aplicar(valor: ModoFestivo) {
    if (aAplicar) return;
    setErro(null);

    // Já é o modo ativo: não há nada para gravar — abre-se só o ecrã (ou o
    // site, no caso de «Desativado»), para o gestor poder vê-lo na hora.
    if (valor === modoAtual) {
      window.location.assign(rotaDoModo(valor) ?? "/");
      return;
    }

    setAAplicar(valor);
    try {
      const r = await alterarEcraFestivo(valor);
      if (!r.ok) {
        setErro(r.erro);
        setAAplicar(null);
        return;
      }
      setModoAtual(r.modo);
      setQuando(new Date().toISOString());
      // Navegação completa: o cookie do modo já vai no pedido seguinte, por
      // isso o ecrã (ou o site) aparece logo, sem esperar pela cache do proxy.
      window.location.assign(r.rota);
    } catch {
      setErro("Não foi possível aplicar a alteração. Verifique a ligação e tente novamente.");
      setAAplicar(null);
    }
  }

  const ativo = modoAtual !== "desativado";
  const esperadoPublico = modoAtual === "desativado" ? "site" : modoAtual;
  const publicoConfirmado =
    publico?.ok === true && publico.modoPublico === esperadoPublico;

  return (
    <section
      id="ecra-festivo"
      className="rounded-2xl border border-[#262626] bg-[#1A1A1A] p-6 sm:p-7"
      aria-labelledby="titulo-ecra-festivo"
    >
      <div className="mb-1 flex flex-wrap items-center justify-between gap-2">
        <h2 id="titulo-ecra-festivo" className="text-xl font-medium text-[#F5F5F5]">
          Ecrã de Natal / Ano Novo
        </h2>
        <span
          className={`inline-flex items-center gap-2 rounded-full border px-3 py-1 text-xs font-medium ${
            ativo
              ? "border-[#D4A017]/45 bg-[#D4A017]/10 text-[#D4A017]"
              : "border-[#3A3A3A] bg-[#111111] text-[#A3A3A3]"
          }`}
        >
          <span
            className={`h-1.5 w-1.5 rounded-full ${ativo ? "bg-[#D4A017]" : "bg-[#6F6F6F]"}`}
            aria-hidden="true"
          />
          {ativo ? `Ativo · ${nomeDoModo(modoAtual)}` : "Desativado · site aberto"}
        </span>
      </div>
      <p className="mb-5 text-sm leading-relaxed text-[#A3A3A3]">
        Clique na opção que quer no site. A alteração é aplicada no mesmo instante: o ecrã
        escolhido abre-se logo à frente e o site inteiro passa a mostrá-lo a quem o visita. Ao
        clicar em <strong className="text-[#D4D4D4]">Desativado</strong>, o site volta ao normal,
        com todas as funcionalidades.
      </p>

      {/* Estado global + confirmação no domínio público */}
      <div className="mb-5 grid gap-4 rounded-xl border border-[#262626] bg-[#111111] p-4 text-xs sm:grid-cols-3">
        <div>
          <p className="text-[10px] uppercase tracking-wider text-[#6F6F6F]">Estado global</p>
          <p className="mt-1 text-sm font-medium text-[#F5F5F5]">
            {ativo ? nomeDoModo(modoAtual) : "Site normal"}
          </p>
          <p className="mt-1 text-[11px] leading-relaxed text-[#8F8F8F]">
            {ativo
              ? "Ecrã exclusivo para todos os visitantes; só o Gestor Máximo navega no site."
              : "Site aberto a todos, com as permissões normais de cada perfil."}
          </p>
        </div>
        <div>
          <p className="text-[10px] uppercase tracking-wider text-[#6F6F6F]">Última alteração</p>
          <p className="mt-1 text-sm text-[#E5E5E5]">
            {quando ? formatarDataHora(quando) : "—"}
          </p>
          <p className="mt-1 text-[11px] text-[#8F8F8F]">
            {autor ? `Por ${autor}` : "Sem registo de autor"}
          </p>
        </div>
        <div>
          <p className="text-[10px] uppercase tracking-wider text-[#6F6F6F]">Confirmação pública</p>
          {publico === null || aVerificar ? (
            <p className="mt-1 text-sm text-[#A3A3A3]">A verificar…</p>
          ) : publico.ok ? (
            <>
              <p
                className={`mt-1 text-sm font-medium ${
                  publicoConfirmado ? "text-[#D4A017]" : "text-red-300"
                }`}
              >
                {publicoConfirmado
                  ? "✓ Confirmado no domínio público"
                  : "⚠ Estado diferente do guardado"}
              </p>
              <p className="mt-1 text-[11px] leading-relaxed text-[#8F8F8F]">
                O domínio mostra {NOME_PUBLICO[publico.modoPublico] ?? NOME_PUBLICO.desconhecido}{" "}
                (HTTP {publico.status}) · {formatarHora(publico.verificadoEm)}
              </p>
            </>
          ) : (
            <p className="mt-1 text-sm text-red-300">⚠ {publico.erro}</p>
          )}
          <button
            type="button"
            onClick={verificarPublico}
            disabled={aVerificar}
            className="mt-2 rounded-md border border-[#3A3A3A] px-2.5 py-1 text-[11px] text-[#C9C9C9] transition hover:border-[#D4A017] hover:text-[#D4A017] disabled:opacity-50"
          >
            {aVerificar ? "A verificar…" : "Verificar agora"}
          </button>
        </div>
      </div>

      <div role="radiogroup" aria-label="Estado do site" className="mb-5 grid gap-3 sm:grid-cols-3">
        {OPCOES_ECRA_FESTIVO.map((opcao) => {
          const selecionada = modoAtual === opcao.valor;
          const aAplicarEsta = aAplicar === opcao.valor;
          const bloqueado = aAplicar !== null;
          return (
            <button
              key={opcao.valor}
              type="button"
              role="radio"
              aria-checked={selecionada}
              aria-busy={aAplicarEsta}
              disabled={bloqueado}
              onClick={() => aplicar(opcao.valor)}
              className={`relative flex flex-col rounded-xl border p-4 text-left transition focus:outline-none focus-visible:ring-2 focus-visible:ring-[#D4A017] focus-visible:ring-offset-2 focus-visible:ring-offset-[#1A1A1A] ${
                selecionada
                  ? "border-[#D4A017] bg-[#D4A017]/[0.08] shadow-[0_0_0_1px_rgba(212,160,23,0.35)]"
                  : "border-[#333333] bg-[#141414] hover:border-[#D4A017]/70 hover:bg-[#181818]"
              } ${bloqueado && !aAplicarEsta ? "cursor-wait opacity-60" : "cursor-pointer"}`}
            >
              <span className="mb-2 flex items-center justify-between gap-2">
                <span
                  className={`text-sm font-semibold ${
                    selecionada ? "text-[#F5C95A]" : "text-[#F5F5F5]"
                  }`}
                >
                  {opcao.titulo}
                </span>
                <span
                  className={`flex h-4 w-4 shrink-0 items-center justify-center rounded-full border ${
                    selecionada ? "border-[#D4A017]" : "border-[#525252]"
                  }`}
                  aria-hidden="true"
                >
                  {aAplicarEsta ? (
                    <span className="h-2 w-2 animate-pulse rounded-full bg-[#D4A017]" />
                  ) : (
                    selecionada && <span className="h-2 w-2 rounded-full bg-[#D4A017]" />
                  )}
                </span>
              </span>
              <span className="text-xs leading-relaxed text-[#A3A3A3]">{opcao.descricao}</span>
              <span className="mt-3 text-[11px] font-medium text-[#D4A017]">
                {aAplicarEsta
                  ? "A aplicar…"
                  : selecionada
                    ? opcao.valor === "desativado"
                      ? "Ativo · clique para abrir o site"
                      : "Ativo · clique para ver o ecrã"
                    : opcao.valor === "desativado"
                      ? "Clique para abrir o site"
                      : "Clique para ativar este ecrã"}
              </span>
            </button>
          );
        })}
      </div>

      {erro && (
        <p
          role="alert"
          className="mb-4 rounded-lg border border-red-900/60 bg-red-950/40 px-4 py-3 text-sm text-red-200"
        >
          {erro}
        </p>
      )}

      <div className="mb-5 flex flex-wrap items-center gap-3">
        <a
          href="/"
          className="inline-flex items-center gap-2 rounded-lg border border-[#3A3A3A] px-4 py-2 text-xs text-[#C9C9C9] transition hover:border-[#D4A017] hover:text-[#D4A017]"
        >
          Pré-visualizar o site normal
        </a>
        <span className="text-[11px] leading-relaxed text-[#6F6F6F]">
          Só o Gestor Máximo vê o site normal com o ecrã ativo — o público continua a ver o ecrã.
        </span>
      </div>

      <div className="rounded-xl border border-[#262626] bg-[#111111] p-4 text-xs leading-relaxed text-[#8F8F8F]">
        <p className="mb-1 font-semibold text-[#A3A3A3]">Como funciona</p>
        <ul className="list-disc space-y-1 pl-4">
          <li>
            <strong className="text-[#C9C9C9]">Feliz Natal</strong> ou{" "}
            <strong className="text-[#C9C9C9]">Feliz Ano Novo 2027</strong>: o site inteiro mostra
            esse ecrã (HTTP 503, sem cache) e ninguém consegue navegar, comprar nem gravar. O ecrã
            não tem menus, ligações nem outras opções — só o texto do rodapé.
          </li>
          <li>
            <strong className="text-[#C9C9C9]">Desativado</strong>: o ecrã desaparece e o site
            volta ao normal para todos, no mesmo instante, sem nova publicação.
          </li>
          <li>
            O <strong className="text-[#C9C9C9]">Gestor Máximo</strong> continua com acesso total
            ao painel de gestão com qualquer ecrã ativo. Para voltar aqui, abra o site normal
            (pré-visualização) e entre em <strong className="text-[#C9C9C9]">Perfil</strong>.
          </li>
        </ul>
      </div>
    </section>
  );
}
