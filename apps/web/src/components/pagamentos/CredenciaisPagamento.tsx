"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { CreditCard, Info } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  dadosPagamento,
  type DadosPagamento,
  type MetodoPagamento,
} from "@/lib/api";
import CopiarReferencia from "@/components/CopiarReferencia";
import { Copiar } from "./Copiar";
import {
  gravarPreferenciaPagamento,
  lerPreferenciaPagamento,
} from "@/lib/preferencias-pagamento";

/**
 * Coordenadas bancárias e referências reais, já configuradas na INUKA
 * (`dados_pagamento_inuka` + `metodos_pagamento`), para a aba «Pagamento» no
 * finalizar da compra de cliente e de revendedor.
 *
 * Não cria dados novos, não cobra nada nesta etapa e não confirma pagamento:
 * apenas mostra o método escolhido e guarda a preferência ligada à conta, para
 * o cartão da encomenda a pré-seleccionar. A validação continua a ser da gestão.
 */
export default function CredenciaisPagamento({
  conta = "cliente",
  userId = null,
  referencia = null,
  compacto = false,
}: {
  conta?: "revendedor" | "cliente";
  userId?: string | null;
  referencia?: string | null;
  compacto?: boolean;
}) {
  const [dados, setDados] = useState<DadosPagamento | null>(null);
  const [metodoId, setMetodoId] = useState("");
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");
  const [semSessao, setSemSessao] = useState(false);

  useEffect(() => {
    let vivo = true;
    const pref = userId ? lerPreferenciaPagamento(conta, userId) : null;
    void (async () => {
      try {
        const supabase = createClientBrowser();
        const {
          data: { user },
        } = await supabase.auth.getUser();
        if (!vivo) return;
        if (!user) {
          setSemSessao(true);
          return;
        }
        const d = await dadosPagamento();
        if (!vivo) return;
        setDados(d);
        const metodos = d?.metodos ?? [];
        if (metodos.length > 0) {
          const preferido = pref?.metodo_pagamento_id;
          setMetodoId(
            preferido && metodos.some((m) => m.id === preferido)
              ? preferido
              : metodos[0].id
          );
        }
      } catch (e: unknown) {
        if (!vivo) return;
        setErro(
          e instanceof Error ? e.message : "Não foi possível carregar os dados de pagamento."
        );
      } finally {
        if (vivo) setCarregando(false);
      }
    })();
    return () => {
      vivo = false;
    };
  }, [conta, userId]);

  const metodos: MetodoPagamento[] = dados?.metodos ?? [];
  const metodo = metodos.find((m) => m.id === metodoId) ?? metodos[0] ?? null;

  function escolher(id: string) {
    setMetodoId(id);
    if (userId) {
      const anterior = lerPreferenciaPagamento(conta, userId);
      gravarPreferenciaPagamento({
        conta,
        user_id: userId,
        metodo_pagamento_id: id,
        modalidade: anterior?.modalidade ?? null,
        provincia_id: anterior?.provincia_id ?? "",
        loja_id: anterior?.loja_id ?? "",
        destino: anterior?.destino ?? {
          provinciaId: "",
          municipio: "",
          bairro: "",
          rua: "",
          pontoReferencia: "",
        },
        guardado_em: new Date().toISOString(),
      });
    }
  }

  return (
    <div className="space-y-3">
      <div className="flex items-start gap-2 rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-2.5 text-[11px] leading-relaxed text-[#8A8A8A]">
        <Info className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
        <span>
          Coordenadas já configuradas pela INUKA. Escolha o método e guarde os dados para pagar
          depois — nenhuma cobrança é feita ao confirmar a encomenda, e o pagamento é validado
          pela gestão.
        </span>
      </div>

      {referencia && (
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[#2E2A1C] bg-[#141210] px-3 py-2.5">
          <div>
            <p className="text-[9px] uppercase tracking-[0.16em] text-[#9C8A5E]">
              Referência da conta
            </p>
            <p className="mt-0.5 font-mono text-base tracking-[0.1em] text-[#FFD76A]">
              {referencia}
            </p>
          </div>
          <CopiarReferencia valor={referencia} />
        </div>
      )}

      {carregando ? (
        <p className="text-[12px] text-[#7A7A7A]">A carregar métodos de pagamento…</p>
      ) : semSessao ? (
        <div className="rounded-lg border border-[#3A3118] bg-[#201A0C]/50 p-3 text-[11px] leading-relaxed text-[#B9A15A]">
          Inicie sessão para ver as coordenadas bancárias e Express já configuradas pela INUKA.{" "}
          <Link
            href={conta === "revendedor" ? "/login?redirect=/revenda/checkout" : "/login?redirect=/carrinho"}
            className="text-[#D4A017] underline underline-offset-2"
          >
            Iniciar sessão
          </Link>
        </div>
      ) : erro ? (
        <p className="rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-2 text-[12px] text-[#F87171]">
          {erro}
        </p>
      ) : metodos.length > 0 ? (
        <>
          <p className="flex items-center gap-1.5 text-[10px] uppercase tracking-wider text-[#8A8A8A]">
            <CreditCard className="h-3 w-3 text-[#D4A017]" />
            Método de pagamento
          </p>
          <div className={`grid gap-2 ${compacto ? "grid-cols-1" : "sm:grid-cols-2"}`}>
            {metodos.map((m) => {
              const activo = metodo?.id === m.id;
              return (
                <button
                  key={m.id}
                  type="button"
                  onClick={() => escolher(m.id)}
                  aria-pressed={activo}
                  className={`flex w-full min-w-0 items-center gap-2.5 overflow-hidden rounded-xl border p-2.5 text-left transition ${
                    activo
                      ? "border-[#D4A017]/70 bg-[#D4A017]/10"
                      : "border-[#2E2E2E] bg-[#0F0F0F] hover:border-[#4A4A4A]"
                  }`}
                >
                  {m.imagem_url ? (
                    // eslint-disable-next-line @next/next/no-img-element
                    <img
                      src={m.imagem_url}
                      alt={m.nome}
                      className="h-8 w-11 shrink-0 rounded bg-white object-contain p-0.5"
                    />
                  ) : (
                    <span className="flex h-8 w-11 shrink-0 items-center justify-center rounded bg-[#1F1F1F] text-[10px] font-semibold tracking-wide text-[#D4A017]">
                      {m.nome.slice(0, 3).toUpperCase()}
                    </span>
                  )}
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[12px] font-medium text-[#F5F5F5]">
                      {m.nome}
                    </span>
                    <span className="block truncate text-[10px] text-[#7A7A7A]">
                      {m.tipo === "express"
                        ? "Pagamento por Express"
                        : m.banco ?? "Transferência bancária"}
                    </span>
                  </span>
                  <span
                    className={`h-3.5 w-3.5 shrink-0 rounded-full border ${
                      activo ? "border-[#D4A017] bg-[#D4A017]" : "border-[#4A4A4A]"
                    }`}
                  />
                </button>
              );
            })}
          </div>

          {metodo && (
            <div className="rounded-xl border border-[#262626] bg-[#0F0F0F] p-3">
              <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                {metodo.tipo === "express" ? "Pagamento Express" : "Transferência bancária"}
              </p>
              <p className="mt-0.5 text-[14px] font-medium text-[#F5F5F5]">{metodo.nome}</p>
              {metodo.banco && (
                <p className="text-[11px] text-[#7A7A7A]">{metodo.banco}</p>
              )}

              <div className="mt-3 space-y-2.5">
                {metodo.tipo === "banco" && metodo.iban && (
                  <div className="rounded-lg border border-[#2A2A2A] bg-[#141414] p-2.5">
                    <div className="flex items-center justify-between gap-2">
                      <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">IBAN</p>
                      <Copiar valor={metodo.iban} rotulo="IBAN" />
                    </div>
                    <p className="mt-1.5 break-all font-mono text-[12.5px] leading-relaxed tracking-wide text-[#F5F5F5]">
                      {metodo.iban}
                    </p>
                  </div>
                )}
                {metodo.tipo === "express" && metodo.credencial && (
                  <div className="rounded-lg border border-[#2A2A2A] bg-[#141414] p-2.5">
                    <div className="flex items-center justify-between gap-2">
                      <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                        Número Express
                      </p>
                      <Copiar valor={metodo.credencial} rotulo="Express" />
                    </div>
                    <p className="mt-1.5 break-all text-[16px] font-medium tracking-wide text-[#F5F5F5]">
                      {metodo.credencial}
                    </p>
                  </div>
                )}
                {metodo.titular && (
                  <p className="break-words text-[11.5px] leading-relaxed text-[#C9C9C9]">
                    <span className="text-[#7A7A7A]">Titular: </span>
                    {metodo.titular}
                  </p>
                )}
                {metodo.instrucoes && (
                  <p className="text-[11px] leading-relaxed text-[#8A8A8A]">
                    {metodo.instrucoes}
                  </p>
                )}
              </div>
            </div>
          )}
        </>
      ) : dados ? (
        // Base ainda sem 0055: mantém as coordenadas antigas legíveis.
        <div className="space-y-2.5">
          <div className="rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-3">
            <div className="flex items-center justify-between gap-2">
              <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">Express</p>
              <Copiar valor={dados.express} rotulo="Express" />
            </div>
            <p className="mt-1.5 break-all text-[15px] font-medium text-[#F5F5F5]">
              {dados.express}
            </p>
          </div>
          <div className="rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-3">
            <div className="flex items-center justify-between gap-2">
              <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">IBAN</p>
              <Copiar valor={dados.iban} rotulo="IBAN" />
            </div>
            <p className="mt-1.5 break-all font-mono text-[12.5px] leading-relaxed tracking-wide text-[#F5F5F5]">
              {dados.iban}
            </p>
          </div>
          <p className="break-words text-[11.5px] leading-relaxed text-[#C9C9C9]">
            <span className="text-[#7A7A7A]">Titular: </span>
            {dados.titular}
          </p>
        </div>
      ) : (
        <p className="text-[12px] text-[#7A7A7A]">Sem dados bancários disponíveis.</p>
      )}

      {dados?.mensagem && (
        <p className="rounded-lg border border-[#2A2A2A] bg-[#111111] p-2.5 text-[11px] leading-relaxed text-[#A3A3A3]">
          {dados.mensagem}
        </p>
      )}
    </div>
  );
}
