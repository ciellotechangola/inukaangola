"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import {
  CalendarDays,
  CheckCircle2,
  Gift,
  Quote,
  Sparkles,
  Trophy,
  User,
} from "lucide-react";
import { formatCurrency } from "@/lib/utils";
import { mensagemDeErro } from "@/lib/erros";
import {
  COR_ESTADO_PREMIO,
  ROTULO_ESTADO_PREMIO,
  carregarMeusPremios,
  dataCurta,
  marcarPremiosVistos,
  rotuloMesAno,
  type MeusPremios,
  type Premio,
} from "@/lib/premios";

const PATCH = "supabase/migrations/0038_area_do_colaborador_e_premios.sql";

const VAZIO: MeusPremios = { premios: [], nao_vistos: 0, total: 0, quantidade: 0 };

/**
 * Bónus & Prémios — a aba onde o colaborador vê o que a marca lhe reconheceu.
 *
 * Não é uma lista de lançamentos financeiros: é uma parede de conquistas. Cada
 * prémio é um cartão com o mês, o motivo e a mensagem de quem o atribuiu, e os
 * que ele ainda não abriu têm um selo «Novo». Os prémios não entram no saldo —
 * a nota no fim diz isso, para ninguém os confundir com comissões.
 */
export default function PremiosColaborador() {
  const [dados, setDados] = useState<MeusPremios>(VAZIO);
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");

  const carregar = useCallback(async () => {
    try {
      const r = await carregarMeusPremios();
      setDados(r);
      setErro("");
    } catch (e) {
      setErro(mensagemDeErro(e, PATCH));
    } finally {
      setCarregando(false);
    }
  }, []);

  useEffect(() => {
    carregar();
  }, [carregar]);

  // Depois de a lista estar no ecrã (e não antes): marcar como visto no
  // servidor logo à entrada zerava o selo mesmo que a pessoa saísse.
  useEffect(() => {
    if (carregando || dados.nao_vistos === 0) return;
    const t = setTimeout(() => {
      marcarPremiosVistos().then(() => {
        // O contador baixa já; os selos «Novo» ficam até à próxima visita —
        // apagá-los à frente de quem está a ler seria um piscar sem sentido.
        setDados((d) => ({ ...d, nao_vistos: 0 }));
        if (typeof window !== "undefined") window.dispatchEvent(new Event("inuka:premios"));
      });
    }, 1500);
    return () => clearTimeout(t);
  }, [carregando, dados.nao_vistos]);

  /** Agrupado por mês — o histórico que o colaborador reconhece. */
  const porMes = useMemo(() => {
    const mapa = new Map<string, Premio[]>();
    for (const p of dados.premios) {
      const chave = p.mes_chave || "sem-mes";
      const lista = mapa.get(chave);
      if (lista) lista.push(p);
      else mapa.set(chave, [p]);
    }
    return [...mapa.entries()];
  }, [dados.premios]);

  if (carregando) {
    return (
      <div className="space-y-3">
        <div className="h-32 animate-pulse rounded-2xl border border-[#262626] bg-[#161616]" />
        <div className="h-40 animate-pulse rounded-2xl border border-[#262626] bg-[#161616]" />
      </div>
    );
  }

  if (erro) {
    return (
      <div className="rounded-xl border border-[#4A2020] bg-[#2A1010] p-5 text-sm text-[#F87171]">
        {erro}
      </div>
    );
  }

  return (
    <div>
      {/* ---------- Resumo: quanto já recebeu em prémios ---------- */}
      <div className="mb-5 grid gap-3 sm:grid-cols-3">
        <div className="relative overflow-hidden rounded-2xl border border-[#D4A017]/35 bg-gradient-to-br from-[#241E0E] via-[#1B1810] to-[#141414] p-5 sm:col-span-2">
          <div
            aria-hidden
            className="pointer-events-none absolute -right-8 -top-10 h-36 w-36 rounded-full bg-[#D4A017]/10 blur-2xl"
          />
          <p className="flex items-center gap-1.5 text-[10px] uppercase tracking-[0.18em] text-[#B9A15A]">
            <Trophy size={12} />
            Prémios recebidos
          </p>
          <p className="mt-2 text-3xl font-light leading-none text-[#FFD76A] sm:text-4xl">
            {formatCurrency(dados.total)}
          </p>
          <p className="mt-2 text-[11px] text-[#A3A3A3]">
            {dados.quantidade === 0
              ? "Ainda sem prémios. O primeiro pode chegar este mês."
              : `${dados.quantidade} reconhecimento${dados.quantidade === 1 ? "" : "s"} da INUKA Angola.`}
          </p>
        </div>

        <div className="rounded-2xl border border-[#262626] bg-[#161616] p-5">
          <p className="flex items-center gap-1.5 text-[10px] uppercase tracking-[0.18em] text-[#6F6F6F]">
            <Sparkles size={12} />
            Por abrir
          </p>
          <p className="mt-2 text-3xl font-light text-[#F5F5F5]">{dados.nao_vistos}</p>
          <p className="mt-2 text-[11px] leading-snug text-[#6F6F6F]">
            {dados.nao_vistos === 0
              ? "Já viu tudo."
              : "Novos prémios que ainda não abriu."}
          </p>
        </div>
      </div>

      {/* ---------- Sem prémios: uma porta, não um muro ---------- */}
      {dados.premios.length === 0 ? (
        <div className="rounded-2xl border border-dashed border-[#333333] bg-[#141414] p-8 text-center">
          <Trophy size={28} className="mx-auto mb-3 text-[#4A3F1F]" />
          <p className="text-sm text-[#F5F5F5]">Ainda não há prémios na sua conta</p>
          <p className="mx-auto mt-2 max-w-md text-[11px] leading-relaxed text-[#8A8A8A]">
            Todos os meses a INUKA Angola reconhece os colaboradores que mais se destacam.
            Continue a vender e a acompanhar os clientes — o próximo prémio pode ser seu.
          </p>
        </div>
      ) : (
        <div className="space-y-8">
          {porMes.map(([mes, lista]) => (
            <section key={mes}>
              <div className="mb-3 flex items-baseline justify-between gap-3">
                <h2 className="flex items-center gap-2 text-sm font-medium text-[#F5F5F5]">
                  <CalendarDays size={13} className="text-[#D4A017]" />
                  {mes === "sem-mes" ? "Sem mês definido" : rotuloMesAno(mes)}
                </h2>
                <span className="text-[11px] text-[#6F6F6F]">
                  {lista.length} prémio{lista.length === 1 ? "" : "s"} ·{" "}
                  {formatCurrency(lista.reduce((s, p) => s + p.valor, 0))}
                </span>
              </div>

              <div className="grid gap-3 lg:grid-cols-2">
                {lista.map((p) => (
                  <CartaoPremio key={p.id} premio={p} />
                ))}
              </div>
            </section>
          ))}
        </div>
      )}

      <p className="mt-6 rounded-xl border border-[#262626] bg-[#141414] p-4 text-[11px] leading-relaxed text-[#6F6F6F]">
        Os prémios são um reconhecimento da INUKA Angola e não entram no saldo de comissões
        nem no valor disponível para levantamento. Se tiver dúvidas sobre a entrega de um
        prémio, fale com o seu Apoio Inuka Business.
      </p>
    </div>
  );
}

function CartaoPremio({ premio }: { premio: Premio }) {
  const novo = !premio.visto_em;

  return (
    <article
      className={`fade-in relative overflow-hidden rounded-2xl border p-5 transition ${
        novo
          ? "border-[#D4A017]/60 bg-gradient-to-br from-[#241E0E] via-[#1B1810] to-[#141414] shadow-[0_0_0_1px_rgba(212,160,23,0.12)]"
          : "border-[#262626] bg-[#1A1A1A] hover:border-[#D4A017]/30"
      }`}
    >
      {novo && (
        <span className="absolute right-4 top-4 rounded-full bg-[#D4A017] px-2 py-0.5 text-[9px] font-semibold uppercase tracking-wide text-[#111111]">
          Novo
        </span>
      )}

      <div className="flex items-start gap-3">
        <div className="mt-0.5 flex h-10 w-10 shrink-0 items-center justify-center rounded-xl border border-[#D4A017]/40 bg-[#D4A017]/10">
          <Trophy size={18} className="text-[#FFD76A]" />
        </div>

        <div className="min-w-0 flex-1">
          <h3 className="pr-12 text-sm font-medium text-[#F5F5F5]">{premio.nome}</h3>
          <div className="mt-1 flex flex-wrap items-center gap-2">
            <span
              className={`rounded-full border px-2 py-0.5 text-[10px] uppercase tracking-wide ${COR_ESTADO_PREMIO[premio.estado]}`}
            >
              {ROTULO_ESTADO_PREMIO[premio.estado]}
            </span>
            <span className="text-[10px] text-[#6F6F6F]">
              {premio.referencia ?? rotuloMesAno(premio.mes_chave)}
            </span>
          </div>
        </div>
      </div>

      <div className="mt-4">
        {premio.valor > 0 ? (
          <p className="text-2xl font-light text-[#FFD76A]">{formatCurrency(premio.valor)}</p>
        ) : (
          <p className="flex items-center gap-1.5 text-sm text-[#FFD76A]">
            <Gift size={14} />
            {premio.beneficio ?? "Benefício INUKA"}
          </p>
        )}
        {premio.valor > 0 && premio.beneficio && (
          <p className="mt-1 flex items-center gap-1.5 text-[11px] text-[#A3A3A3]">
            <Gift size={11} className="text-[#8A7A3F]" />
            {premio.beneficio}
          </p>
        )}
      </div>

      {premio.mensagem && (
        <blockquote className="mt-3 rounded-lg border-l-2 border-[#D4A017]/50 bg-[#141414] px-3 py-2">
          <p className="flex gap-1.5 text-[11px] leading-relaxed text-[#D4D4D4]">
            <Quote size={11} className="mt-0.5 shrink-0 text-[#8A7A3F]" />
            {premio.mensagem}
          </p>
        </blockquote>
      )}

      <div className="mt-3 space-y-1 text-[11px] leading-relaxed text-[#8A8A8A]">
        <p>
          <span className="text-[#6F6F6F]">Motivo: </span>
          {premio.motivo}
        </p>
        <p className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[10px] text-[#6F6F6F]">
          <span className="inline-flex items-center gap-1">
            <User size={10} />
            {premio.atribuido_por}
          </span>
          <span className="inline-flex items-center gap-1">
            <CalendarDays size={10} />
            {dataCurta(premio.atribuido_em)}
          </span>
          {premio.estado === "pago" && premio.pago_em && (
            <span className="inline-flex items-center gap-1 text-[#4ADE80]">
              <CheckCircle2 size={10} />
              pago em {dataCurta(premio.pago_em)}
            </span>
          )}
          {premio.estado === "entregue" && premio.entregue_em && (
            <span className="inline-flex items-center gap-1 text-[#4ADE80]">
              <CheckCircle2 size={10} />
              entregue em {dataCurta(premio.entregue_em)}
            </span>
          )}
        </p>
      </div>
    </article>
  );
}
