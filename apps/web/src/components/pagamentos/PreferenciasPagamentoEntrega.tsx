"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import {
  ArrowRight,
  CreditCard,
  Info,
  MapPin,
  Store,
  Truck,
} from "lucide-react";
import {
  dadosPagamento,
  type DadosEntrega,
  type DadosPagamento,
  type MetodoPagamento,
} from "@/lib/api";
import SeletorLojaLevantamento from "@/components/encomendas/SeletorLojaLevantamento";
import CopiarReferencia from "@/components/CopiarReferencia";
import { Copiar } from "./Copiar";
import {
  gravarPreferenciaPagamento,
  lerPreferenciaPagamento,
} from "@/lib/preferencias-pagamento";
import type { Provincia } from "@/lib/provincias";

/**
 * Escolha de pagamento, levantamento e entrega no perfil — mesma experiência
 * do checkout de cliente, com os mesmos dados bancários, métodos activos e
 * províncias já configurados na base (`dados_pagamento_inuka`,
 * `metodos_pagamento`, `provincias`, `lojas_para_levantamento`).
 *
 * Não cria dados bancários, não envia comprovativo, não aplica taxa de entrega
 * e não bloqueia a continuação: «Continuar» só guarda a preferência no browser
 * da conta e abre o catálogo. Não significa pagamento confirmado nem entrega.
 */
export default function PreferenciasPagamentoEntrega({
  conta = "revendedor",
  userId,
  referencia,
  telefone,
  provinciaInicial,
  provincias,
  continuarHref,
  titulo = "Pagamento, levantamento e entrega",
  descricao = "Escolha como prefere pagar e receber as suas encomendas. Pode continuar sem decidir agora.",
}: {
  conta?: "revendedor" | "cliente";
  userId: string;
  referencia?: string | null;
  telefone?: string | null;
  provinciaInicial?: string | null;
  provincias: Provincia[];
  continuarHref: string;
  titulo?: string;
  descricao?: string;
}) {
  const router = useRouter();
  const [dados, setDados] = useState<DadosPagamento | null>(null);
  const [metodoId, setMetodoId] = useState<string>("");
  const [carregando, setCarregando] = useState(true);
  const [erroDados, setErroDados] = useState("");

  const [modalidade, setModalidade] = useState<"pickup" | "delivery" | null>(null);
  const [pickupProvincia, setPickupProvincia] = useState(provinciaInicial ?? "");
  const [pickupLojaId, setPickupLojaId] = useState("");
  const [destino, setDestino] = useState<DadosEntrega>({
    provinciaId: provinciaInicial ?? "",
    municipio: "",
    bairro: "",
    rua: "",
    pontoReferencia: "",
  });

  useEffect(() => {
    let vivo = true;
    const pref = lerPreferenciaPagamento(conta, userId);
    void Promise.resolve().then(() => {
      if (!vivo || !pref) return;
      setModalidade(pref.modalidade);
      if (pref.provincia_id) setPickupProvincia(pref.provincia_id);
      if (pref.loja_id) setPickupLojaId(pref.loja_id);
      if (pref.destino?.provinciaId) setDestino(pref.destino);
      if (pref.metodo_pagamento_id) setMetodoId(pref.metodo_pagamento_id);
    });
    void dadosPagamento()
      .then((d) => {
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
      })
      .catch((e: unknown) => {
        if (!vivo) return;
        setErroDados(
          e instanceof Error ? e.message : "Não foi possível carregar os dados de pagamento."
        );
      })
      .finally(() => {
        if (vivo) setCarregando(false);
      });
    return () => {
      vivo = false;
    };
  }, [conta, userId]);

  const metodos: MetodoPagamento[] = dados?.metodos ?? [];
  const metodoEscolhido = metodos.find((m) => m.id === metodoId) ?? metodos[0] ?? null;

  function continuar() {
    gravarPreferenciaPagamento({
      conta,
      user_id: userId,
      metodo_pagamento_id: metodoEscolhido?.id ?? null,
      modalidade,
      provincia_id: modalidade === "pickup" ? pickupProvincia : destino.provinciaId,
      loja_id: modalidade === "pickup" ? pickupLojaId : "",
      destino: {
        ...destino,
        provinciaId: destino.provinciaId || provinciaInicial || "",
      },
      guardado_em: new Date().toISOString(),
    });
    router.push(continuarHref);
  }

  return (
    <section className="space-y-6">
      <header>
        <p className="text-[10px] uppercase tracking-[0.2em] text-[#D4A017]">
          INUKA Angola · {conta === "revendedor" ? "área de revenda" : "área de cliente"}
        </p>
        <h2 className="mt-1 text-xl font-light text-[#F5F5F5] sm:text-2xl">{titulo}</h2>
        <p className="mt-1 text-xs leading-relaxed text-[#8A8A8A] sm:text-sm">{descricao}</p>
      </header>

      {referencia && (
        <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-[#2E2A1C] bg-[#141210] px-4 py-3">
          <div>
            <p className="text-[10px] uppercase tracking-[0.16em] text-[#9C8A5E]">
              Referência da conta
            </p>
            <p className="mt-0.5 font-mono text-lg tracking-[0.1em] text-[#FFD76A]">
              {referencia}
            </p>
          </div>
          <CopiarReferencia valor={referencia} />
        </div>
      )}

      <div className="grid gap-6 lg:grid-cols-2">
        {/* ----------------------------------------------------- PAGAMENTO */}
        <section className="min-w-0 rounded-2xl border border-[#2A2A2A] bg-[#141414] p-4 sm:p-5">
          <h3 className="flex items-center gap-2 text-[15px] font-medium text-[#F5F5F5]">
            <CreditCard className="h-4 w-4 text-[#D4A017]" />
            Método de pagamento
          </h3>
          <p className="mt-1 text-[11px] leading-relaxed text-[#7A7A7A]">
            Coordenadas bancárias, referências e métodos já configurados pela INUKA. Nenhuma
            cobrança é feita nesta etapa.
          </p>

          {carregando ? (
            <p className="mt-4 text-[12px] text-[#7A7A7A]">A carregar métodos de pagamento…</p>
          ) : erroDados ? (
            <p className="mt-4 rounded-lg border border-[#4A2020] bg-[#2A1010] px-3 py-2 text-[12px] text-[#F87171]">
              {erroDados}
            </p>
          ) : metodos.length > 0 ? (
            <>
              <div className="mt-4 grid gap-2 sm:grid-cols-2">
                {metodos.map((m) => {
                  const activo = metodoEscolhido?.id === m.id;
                  return (
                    <button
                      key={m.id}
                      type="button"
                      onClick={() => setMetodoId(m.id)}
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
                          className="h-9 w-12 shrink-0 rounded bg-white object-contain p-0.5"
                        />
                      ) : (
                        <span className="flex h-9 w-12 shrink-0 items-center justify-center rounded bg-[#1F1F1F] text-[10px] font-semibold tracking-wide text-[#D4A017]">
                          {m.nome.slice(0, 3).toUpperCase()}
                        </span>
                      )}
                      <span className="min-w-0 flex-1">
                        <span className="block truncate text-[12.5px] font-medium text-[#F5F5F5]">
                          {m.nome}
                        </span>
                        <span className="block truncate text-[10.5px] text-[#7A7A7A]">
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

              {metodoEscolhido && (
                <div className="mt-3 rounded-xl border border-[#262626] bg-[#0F0F0F] p-3.5">
                  <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                    {metodoEscolhido.tipo === "express"
                      ? "Pagamento Express"
                      : "Transferência bancária"}
                  </p>
                  <p className="mt-0.5 text-[14px] font-medium text-[#F5F5F5]">
                    {metodoEscolhido.nome}
                  </p>
                  {metodoEscolhido.banco && (
                    <p className="text-[11px] text-[#7A7A7A]">{metodoEscolhido.banco}</p>
                  )}

                  <div className="mt-3 space-y-3">
                    {metodoEscolhido.tipo === "banco" && metodoEscolhido.iban && (
                      <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-3">
                        <div className="flex items-center justify-between gap-2">
                          <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                            IBAN
                          </p>
                          <Copiar valor={metodoEscolhido.iban} rotulo="IBAN" />
                        </div>
                        <p className="mt-2 break-all font-mono text-[13.5px] leading-relaxed tracking-wide text-[#F5F5F5] sm:text-[14px]">
                          {metodoEscolhido.iban}
                        </p>
                      </div>
                    )}
                    {metodoEscolhido.tipo === "express" && metodoEscolhido.credencial && (
                      <div className="rounded-xl border border-[#2A2A2A] bg-[#141414] p-3">
                        <div className="flex items-center justify-between gap-2">
                          <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">
                            Número Express
                          </p>
                          <Copiar valor={metodoEscolhido.credencial} rotulo="Express" />
                        </div>
                        <p className="mt-2 break-all text-[17px] font-medium tracking-wide text-[#F5F5F5]">
                          {metodoEscolhido.credencial}
                        </p>
                      </div>
                    )}
                    {metodoEscolhido.titular && (
                      <p className="break-words text-[12px] leading-relaxed text-[#C9C9C9]">
                        <span className="text-[#7A7A7A]">Titular: </span>
                        {metodoEscolhido.titular}
                      </p>
                    )}
                    {metodoEscolhido.instrucoes && (
                      <p className="text-[11px] leading-relaxed text-[#8A8A8A]">
                        {metodoEscolhido.instrucoes}
                      </p>
                    )}
                  </div>
                </div>
              )}
            </>
          ) : dados ? (
            // Base ainda sem 0055: mantém as coordenadas antigas legíveis.
            <div className="mt-4 space-y-3">
              <div className="rounded-xl border border-[#2A2A2A] bg-[#0F0F0F] p-3">
                <div className="flex items-center justify-between gap-2">
                  <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">Express</p>
                  <Copiar valor={dados.express} rotulo="Express" />
                </div>
                <p className="mt-2 break-all text-[16px] font-medium text-[#F5F5F5]">
                  {dados.express}
                </p>
              </div>
              <div className="rounded-xl border border-[#2A2A2A] bg-[#0F0F0F] p-3">
                <div className="flex items-center justify-between gap-2">
                  <p className="text-[10px] uppercase tracking-wider text-[#7A7A7A]">IBAN</p>
                  <Copiar valor={dados.iban} rotulo="IBAN" />
                </div>
                <p className="mt-2 break-all font-mono text-[13.5px] leading-relaxed tracking-wide text-[#F5F5F5]">
                  {dados.iban}
                </p>
              </div>
              <p className="break-words text-[12px] leading-relaxed text-[#C9C9C9]">
                <span className="text-[#7A7A7A]">Titular: </span>
                {dados.titular}
              </p>
            </div>
          ) : (
            <p className="mt-4 text-[12px] text-[#7A7A7A]">Sem dados bancários disponíveis.</p>
          )}

          {dados?.mensagem && (
            <p className="mt-3 rounded-lg border border-[#2A2A2A] bg-[#111111] p-3 text-[11px] leading-relaxed text-[#A3A3A3]">
              {dados.mensagem}
            </p>
          )}
        </section>

        {/* -------------------------------------- LEVANTAMENTO E ENTREGA */}
        <section className="min-w-0 rounded-2xl border border-[#2A2A2A] bg-[#141414] p-4 sm:p-5">
          <h3 className="flex items-center gap-2 text-[15px] font-medium text-[#F5F5F5]">
            <Truck className="h-4 w-4 text-[#D4A017]" />
            Levantamento e entrega
          </h3>
          <p className="mt-1 text-[11px] leading-relaxed text-[#7A7A7A]">
            Pode escolher agora ou deixar para decidir quando finalizar a encomenda. Todas as{" "}
            {provincias.length} províncias de Angola estão disponíveis.
          </p>

          <div className="mt-4 space-y-2">
            {(
              [
                ["pickup", "Retirada na loja", "sem taxa", Store],
                ["delivery", "Entrega ao cliente", "taxa por definir", Truck],
                [null, "Ainda não decidir", "pode escolher depois", MapPin],
              ] as const
            ).map(([valor, rotulo, nota, Icone]) => {
              const activo = modalidade === valor;
              return (
                <label
                  key={rotulo}
                  className={`flex cursor-pointer items-center gap-2.5 rounded-lg border p-2.5 text-sm transition ${
                    activo
                      ? "border-[#D4A017]/60 bg-[#D4A017]/5 text-[#F5F5F5]"
                      : "border-[#333] text-[#A3A3A3] hover:border-[#4A4A4A]"
                  }`}
                >
                  <input
                    type="radio"
                    name="modalidade-preferida"
                    checked={activo}
                    onChange={() => setModalidade(valor)}
                    className="accent-[#D4A017]"
                  />
                  <Icone className="h-4 w-4 shrink-0 text-[#D4A017]" />
                  <span className="flex-1">{rotulo}</span>
                  <span className="shrink-0 text-[11px] font-medium text-[#7A7A7A]">{nota}</span>
                </label>
              );
            })}
          </div>

          {modalidade === "pickup" && (
            <div className="mt-4">
              <SeletorLojaLevantamento
                provincias={provincias}
                provinciaId={pickupProvincia}
                onProvincia={(id) => {
                  setPickupProvincia(id);
                  setPickupLojaId("");
                }}
                itens={[]}
                lojaId={pickupLojaId}
                onLoja={setPickupLojaId}
              />
            </div>
          )}

          {modalidade === "delivery" && (
            <div className="mt-4">
              <div className="mb-3 flex items-start gap-2 rounded-lg border border-[#2A2A2A] bg-[#0F0F0F] p-2.5 text-[11px] leading-relaxed text-[#8A8A8A]">
                <Info className="mt-0.5 h-3.5 w-3.5 shrink-0 text-[#D4A017]" />
                <span>
                  Entrega disponível nas {provincias.length} províncias. Não é aplicada qualquer
                  taxa automaticamente: o valor e a descrição são definidos e validados pela
                  equipa INUKA antes de entrarem no total.
                </span>
              </div>
              <div className="space-y-2">
                <label className="block text-[11px] uppercase tracking-wider text-[#8A8A8A]">
                  Província de entrega
                  <div className="relative mt-1">
                    <MapPin className="pointer-events-none absolute left-2.5 top-2.5 h-3.5 w-3.5 text-[#D4A017]" />
                    <select
                      value={destino.provinciaId}
                      onChange={(e) => setDestino({ ...destino, provinciaId: e.target.value })}
                      className="w-full appearance-none rounded-lg border border-[#404040] bg-[#111111] py-2 pl-8 pr-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                    >
                      <option value="">Seleccione a província</option>
                      {provincias.map((p) => (
                        <option key={p.id} value={p.id}>
                          {p.nome}
                        </option>
                      ))}
                    </select>
                  </div>
                </label>
                {(
                  [
                    ["municipio", "Município"],
                    ["bairro", "Bairro"],
                    ["rua", "Rua"],
                    ["pontoReferencia", "Ponto de referência"],
                  ] as const
                ).map(([campo, rotulo]) => (
                  <label
                    key={campo}
                    className="block text-[11px] uppercase tracking-wider text-[#8A8A8A]"
                  >
                    {rotulo}
                    <input
                      value={destino[campo]}
                      onChange={(e) => setDestino({ ...destino, [campo]: e.target.value })}
                      className="mt-1 w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm normal-case tracking-normal text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                    />
                  </label>
                ))}
              </div>
            </div>
          )}

          {telefone && (
            <p className="mt-3 text-[11px] text-[#7A7A7A]">
              Contacto da conta: <span className="text-[#C9C9C9]">{telefone}</span>
            </p>
          )}
        </section>
      </div>

      <div className="rounded-2xl border border-[#3A3118] bg-[#141210]/70 p-4 sm:p-5">
        <button
          type="button"
          onClick={continuar}
          className="inline-flex w-full items-center justify-center gap-2 rounded-xl bg-[#D4A017] px-4 py-3 text-sm font-bold uppercase tracking-wide text-[#111111] transition hover:bg-[#FFD76A] sm:w-auto sm:px-8"
        >
          Continuar
          <ArrowRight className="h-4 w-4" />
        </button>
        <p className="mt-3 text-[11px] leading-relaxed text-[#A3A3A3]">
          Continuar não significa pagamento confirmado nem encomenda entregue: apenas guarda a
          sua preferência nesta conta e abre o catálogo. O pagamento e a entrega são validados
          pela gestão INUKA no fluxo da encomenda.
        </p>
      </div>
    </section>
  );
}
