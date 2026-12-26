"use client";

import { useEffect, useRef, useState } from "react";
import { OPCOES_ECRA_FESTIVO, nomeDoModo, type ModoFestivo } from "@/lib/ecra-festivo";
import { alterarEcraFestivo, obterEcraFestivoAtual } from "./actions";

/**
 * Controlo do ecrã festivo do site — só aparece ao Gestor Máximo.
 *
 * Três opções: «Feliz Natal», «Feliz Ano Novo 2027» e «Desativado». A escolha
 * grava em `platform_settings` (chave `ecra_festivo`) e o proxy aplica-a em
 * poucos segundos, sem publicar nada.
 */
export default function ControloEcraFestivo({
  modoInicial,
  atualizadoEm,
}: {
  modoInicial: ModoFestivo;
  atualizadoEm: string | null;
}) {
  const [modoAtual, setModoAtual] = useState<ModoFestivo>(modoInicial);
  const [escolha, setEscolha] = useState<ModoFestivo>(modoInicial);
  const [aGuardar, setAGuardar] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const [sucesso, setSucesso] = useState<string | null>(null);
  const [quando, setQuando] = useState<string | null>(atualizadoEm);
  // Verdadeiro enquanto o gestor tem uma escolha por guardar: nesse caso uma
  // leitura do estado não lhe apaga o que acabou de clicar.
  const sujo = useRef(false);

  // O servidor pode mandar novos props depois de guardar (revalidatePath).
  useEffect(() => {
    if (sujo.current) return;
    setModoAtual(modoInicial);
    setEscolha(modoInicial);
    setQuando(atualizadoEm);
  }, [modoInicial, atualizadoEm]);

  // Ao abrir, confirma na base qual é a opção ativa. Assim o cartão abre
  // sempre com o que o gestor ativou por último, mesmo que o browser tivesse
  // guardado a página em cache ou que o modo tenha mudado noutro separador.
  useEffect(() => {
    let cancelado = false;
    obterEcraFestivoAtual()
      .then((r) => {
        if (cancelado || !r.ok || sujo.current) return;
        setModoAtual(r.modo);
        setEscolha(r.modo);
        setQuando(r.atualizadoEm);
      })
      .catch(() => {});
    return () => {
      cancelado = true;
    };
  }, []);

  const alterado = escolha !== modoAtual;

  async function guardar() {
    setErro(null);
    setSucesso(null);
    setAGuardar(true);
    try {
      const r = await alterarEcraFestivo(escolha);
      if (!r.ok) {
        setErro(r.erro);
        return;
      }
      sujo.current = false;
      setModoAtual(r.modo);
      setEscolha(r.modo);
      setQuando(new Date().toISOString());
      setSucesso(
        r.modo === "desativado"
          ? "Guardado. O site está aberto, com todas as funcionalidades."
          : `Guardado. O site está fechado e mostra o ecrã «${nomeDoModo(r.modo)}».`
      );
    } catch {
      setErro("Não foi possível guardar. Verifique a ligação e tente novamente.");
    } finally {
      setAGuardar(false);
    }
  }

  const ativo = modoAtual !== "desativado";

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
        Escolha o que o site mostra a quem o visita. Enquanto um ecrã estiver ativo, o site fica
        fechado a visitantes, clientes, colaboradores e gestores provinciais — só o Gestor Máximo
        entra. Ao escolher <strong className="text-[#D4D4D4]">Desativado</strong>, o site fica
        acessível normalmente, sem ecrã festivo.
      </p>

      <fieldset className="mb-5">
        <legend className="sr-only">Estado do site</legend>
        <div className="grid gap-3 sm:grid-cols-3">
          {OPCOES_ECRA_FESTIVO.map((opcao) => {
            const selecionada = escolha === opcao.valor;
            return (
              <label
                key={opcao.valor}
                className={`relative flex cursor-pointer flex-col rounded-xl border p-4 transition ${
                  selecionada
                    ? "border-[#D4A017] bg-[#D4A017]/[0.08] shadow-[0_0_0_1px_rgba(212,160,23,0.35)]"
                    : "border-[#333333] bg-[#141414] hover:border-[#4A4A4A]"
                }`}
              >
                <input
                  type="radio"
                  name="ecra-festivo"
                  value={opcao.valor}
                  checked={selecionada}
                  onChange={() => {
                    sujo.current = true;
                    setEscolha(opcao.valor);
                    setSucesso(null);
                    setErro(null);
                  }}
                  className="sr-only"
                />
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
                    {selecionada && <span className="h-2 w-2 rounded-full bg-[#D4A017]" />}
                  </span>
                </span>
                <span className="text-xs leading-relaxed text-[#A3A3A3]">{opcao.descricao}</span>
              </label>
            );
          })}
        </div>
      </fieldset>

      {erro && (
        <p
          role="alert"
          className="mb-4 rounded-lg border border-red-900/60 bg-red-950/40 px-4 py-3 text-sm text-red-200"
        >
          {erro}
        </p>
      )}
      {sucesso && (
        <p
          role="status"
          className="mb-4 rounded-lg border border-[#D4A017]/40 bg-[#D4A017]/10 px-4 py-3 text-sm text-[#F5C95A]"
        >
          {sucesso}
        </p>
      )}

      <div className="flex flex-wrap items-center gap-3">
        <button
          type="button"
          onClick={guardar}
          disabled={!alterado || aGuardar}
          className="inline-flex items-center justify-center rounded-lg bg-[#D4A017] px-5 py-2.5 text-sm font-semibold text-[#111111] transition hover:bg-[#e3b02a] disabled:cursor-not-allowed disabled:opacity-40"
        >
          {aGuardar ? "A guardar…" : "Guardar alteração"}
        </button>
        {alterado && !aGuardar && (
          <button
            type="button"
            onClick={() => {
              sujo.current = false;
              setEscolha(modoAtual);
              setErro(null);
              setSucesso(null);
            }}
            className="rounded-lg border border-[#404040] px-4 py-2.5 text-sm text-[#A3A3A3] transition hover:border-[#666] hover:text-[#F5F5F5]"
          >
            Cancelar
          </button>
        )}
        {quando && (
          <span className="text-xs text-[#6F6F6F]">
            Última alteração:{" "}
            {new Date(quando).toLocaleString("pt-PT", { dateStyle: "short", timeStyle: "short" })}
          </span>
        )}
      </div>

      <div className="mt-6 rounded-xl border border-[#262626] bg-[#111111] p-4 text-xs leading-relaxed text-[#8F8F8F]">
        <p className="mb-1 font-semibold text-[#A3A3A3]">Como funciona</p>
        <ul className="list-disc space-y-1 pl-4">
          <li>
            <strong className="text-[#C9C9C9]">Feliz Natal</strong> ou{" "}
            <strong className="text-[#C9C9C9]">Feliz Ano Novo 2027</strong>: o site inteiro mostra
            esse ecrã (HTTP 503, sem cache) e ninguém consegue navegar, comprar nem gravar.
          </li>
          <li>
            O Gestor Máximo continua a entrar: faça login em{" "}
            <code className="font-mono text-[#B8B8B8]">/login</code> e, no ecrã festivo, clique em{" "}
            <strong className="text-[#C9C9C9]">«© INUKA Angola»</strong> no rodapé para abrir a
            página inicial com todas as funcionalidades.
          </li>
          <li>
            <strong className="text-[#C9C9C9]">Desativado</strong>: o ecrã desaparece e o site
            volta ao normal para todos.
          </li>
        </ul>
      </div>
    </section>
  );
}
