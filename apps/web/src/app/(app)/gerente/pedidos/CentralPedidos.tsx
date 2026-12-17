"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import {
  AlertTriangle,
  ArrowRight,
  Check,
  ChevronDown,
  Inbox,
  MapPin,
  MessageSquare,
  Package,
  Phone,
  Send,
  Store,
  Users,
  type LucideIcon,
} from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { updateOrderStatus, type OrderStatus } from "@/lib/api";
import { enviarMensagem } from "@/lib/chat";
import { formatCurrency } from "@/lib/utils";
import {
  ESTADOS_CANDIDATURA,
  corEstado,
  proximosEstados,
  rotuloEstado,
  rotuloFinanceiro,
  type Central,
  type PedidoMensagem,
  type PedidoProduto,
  type SolicitacaoColaborador,
  type SolicitacaoRevendedor,
  type TipoCentral,
} from "@/lib/central-pedidos";

const CATEGORIAS: {
  chave: TipoCentral;
  nome: string;
  descricao: string;
  Icone: LucideIcon;
}[] = [
  {
    chave: "produtos",
    nome: "Pedidos de produtos",
    descricao: "Encomendas de clientes e pedidos de grosso",
    Icone: Package,
  },
  {
    chave: "mensagens",
    nome: "Pedidos de mensagens",
    descricao: "Conversas à espera da sua resposta",
    Icone: MessageSquare,
  },
  {
    chave: "revendedores",
    nome: "Adesão de revendedores",
    descricao: "Candidaturas a revenda por grosso",
    Icone: Store,
  },
  {
    chave: "colaboradores",
    nome: "Solicitações de colaboradores",
    descricao: "Candidaturas a colaborador",
    Icone: Users,
  },
];

function quando(iso: string | null): string {
  if (!iso) return "—";
  return new Date(iso).toLocaleString("pt-PT", {
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}

function telHref(telefone: string): string {
  return `tel:${telefone.replace(/[^+\d]/g, "")}`;
}

/**
 * A central de atendimento da gestão.
 *
 * Quatro categorias, cada uma com o que está pendente à vista; abre-se uma
 * para ver a lista, e cada linha abre os dados do solicitante, o histórico e
 * as acções (responder e mudar de estado).
 *
 * As acções falam com a base pelas funções que já existiam — nenhuma escreve
 * à mão em tabelas que não devia: `update_order_status`,
 * `responder_pedido_revendedor`, `decidir_candidatura_revendedor`, e o
 * mensageiro para as conversas.
 */
export default function CentralPedidos({ central }: { central: Central }) {
  const router = useRouter();
  const [tipo, setTipo] = useState<TipoCentral>("produtos");
  const [aberto, setAberto] = useState<string | null>(null);

  // Tempo real: quando o estado de uma encomenda ou de um pedido de grosso
  // muda (aqui, noutro painel, pela loja ou pelo cliente) a Central recarrega
  // os dados do servidor sem precisar de refrescar a página.
  useEffect(() => {
    const supabase = createClientBrowser();
    let timer: ReturnType<typeof setTimeout> | null = null;
    const agendar = () => {
      if (timer) clearTimeout(timer);
      timer = setTimeout(() => router.refresh(), 300);
    };
    const canal = supabase
      .channel("central-pedidos-tempo-real")
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "orders" },
        agendar
      )
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "revendedor_pedidos" },
        agendar
      )
      .subscribe();
    return () => {
      if (timer) clearTimeout(timer);
      void supabase.removeChannel(canal);
    };
  }, [router]);

  // Os números vêm da base (0051), não do tamanho da lista. Uma lista tem
  // limite; a central não pode ter um total inventado pelo limite.
  const contagem = (chave: TipoCentral) => central.totais[chave];

  const totalPendentes = CATEGORIAS.reduce((soma, c) => soma + contagem(c.chave).pendentes, 0);
  const ativa = CATEGORIAS.find((c) => c.chave === tipo)!;
  const totalAtiva = contagem(tipo).total;
  const mostrados = {
    produtos: central.produtos.length,
    mensagens: central.mensagens.length,
    revendedores: central.revendedores.length,
    colaboradores: central.colaboradores.length,
  }[tipo];
  const falhou = central.falhas.includes(tipo);

  function alternar(id: string) {
    setAberto((atual) => (atual === id ? null : id));
  }

  return (
    <div>
      <header className="mb-6">
        <Link href="/gerente" className="text-xs text-[#6F6F6F] hover:text-[#D4A017]">
          ← Painel de gestão
        </Link>
        <h1 className="mt-2 text-3xl font-light text-[#F5F5F5]">Central de pedidos</h1>
        <p className="mt-1 max-w-2xl text-sm leading-relaxed text-[#A3A3A3]">
          Tudo o que chega à gestão num sítio só: encomendas, mensagens, adesões de revendedores
          e candidaturas de colaboradores.
          {totalPendentes > 0 ? (
            <span className="text-[#FFD76A]">
              {" "}
              {totalPendentes} {totalPendentes === 1 ? "está à espera" : "estão à espera"} de
              resposta.
            </span>
          ) : (
            <span className="text-[#4ADE80]"> Nada pendente.</span>
          )}
        </p>

        {/* O âmbito por extenso. Sem isto, um zero tanto podia ser «não há
            pedidos» como «não há pedidos nesta província» — e a diferença é
            tudo para quem atende. */}
        {central.ambito && (
          <p className="mt-3 inline-flex flex-wrap items-center gap-2 rounded-full border border-[#2A2A2A] bg-[#141414] px-3 py-1 text-[11px] text-[#A3A3A3]">
            <MapPin className="h-3 w-3 text-[#D4A017]" />
            A ver: <span className="text-[#F5F5F5]">{central.ambito.rotulo}</span>
            <span className="text-[#525252]">·</span>
            {central.totais.produtos.total} encomenda
            {central.totais.produtos.total === 1 ? "" : "s"}
            {central.ambito.nacional ? " em todo o país" : " na sua província"}
          </p>
        )}

        {/* O caso que parece perda de dados e não é: um gestor sem província
            atribuída não tem âmbito nenhum, por isso não vê nada. Dizer isto
            evita horas a procurar encomendas que estão na base. */}
        {central.ambito &&
          central.ambito.gestor &&
          !central.ambito.nacional &&
          !central.ambito.provincia_id && (
            <div className="mt-3 rounded-xl border border-[#7A5A1E] bg-[#2A2410] p-4 text-xs leading-relaxed text-[#FFD76A]">
              <strong className="font-semibold">Esta conta não tem província atribuída.</strong>{" "}
              Sem província, o sistema não tem nada para lhe mostrar: as encomendas
              existem, mas ficam fora do seu âmbito. Peça ao gestor nacional para
              associar a conta a uma província em <em>Gestão de Gestores</em>.
            </div>
          )}
      </header>

      {central.avisos.length > 0 && (
        <div className="mb-5 rounded-xl border border-[#4A2020] bg-[#2A1010] p-3 text-xs text-[#F87171]">
          {central.avisos.map((a) => (
            <p key={a}>{a}</p>
          ))}
        </div>
      )}

      {/* ------------------------------------------------------- CATEGORIAS */}
      <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {CATEGORIAS.map((c) => {
          const { total, pendentes } = contagem(c.chave);
          const escolhida = tipo === c.chave;
          return (
            <button
              key={c.chave}
              type="button"
              onClick={() => {
                setTipo(c.chave);
                setAberto(null);
              }}
              aria-pressed={escolhida}
              className={`group flex flex-col items-start rounded-xl border p-4 text-left transition ${
                escolhida
                  ? "border-[#D4A017]/60 bg-[#171308]"
                  : "border-[#262626] bg-[#141414] hover:border-[#D4A017]/40"
              }`}
            >
              <span className="flex w-full items-start justify-between">
                <span
                  className={`grid h-9 w-9 place-items-center rounded-lg ${
                    escolhida ? "bg-[#D4A017]/20 text-[#D4A017]" : "bg-[#D4A017]/10 text-[#D4A017]"
                  }`}
                >
                  <c.Icone className="h-4 w-4" />
                </span>
                {pendentes > 0 && (
                  <span className="rounded-full bg-[#D4A017] px-2 py-0.5 text-[10px] font-semibold text-[#111111]">
                    {pendentes}
                  </span>
                )}
              </span>
              <span className="mt-3 text-sm font-medium text-[#F5F5F5]">{c.nome}</span>
              <span className="mt-0.5 text-[11px] leading-relaxed text-[#6F6F6F]">
                {c.descricao}
              </span>
              <span className="mt-2 text-[10px] uppercase tracking-wide text-[#525252]">
                {pendentes} {pendentes === 1 ? "pendente" : "pendentes"} · {total} no total
              </span>
            </button>
          );
        })}
      </section>

      {/* ------------------------------------------------------------ LISTA */}
      <section className="mt-8">
        <div className="mb-3 flex flex-wrap items-baseline justify-between gap-2">
          <h2 className="text-sm font-medium text-[#F5F5F5]">
            {ativa.nome}
            <span className="ml-2 text-[11px] font-normal text-[#6F6F6F]">
              {totalAtiva} registo{totalAtiva === 1 ? "" : "s"}
              {mostrados < totalAtiva ? ` · a mostrar os ${mostrados} mais recentes` : ""}
            </span>
          </h2>
          <p className="text-[11px] text-[#525252]">{ativa.descricao}</p>
        </div>

        {tipo === "produtos" && (
          <Lista
            vazia={central.produtos.length === 0}
            falhou={falhou}
            textoVazio={
              central.ambito && !central.ambito.nacional
                ? `Não há encomendas nem pedidos de grosso em ${central.ambito.provincia ?? "nesta província"}. Encomendas de outras províncias só são visíveis ao gestor nacional.`
                : "Ainda não há encomendas nem pedidos de grosso."
            }
          >
            {central.produtos.map((p) => (
              <ItemProduto
                key={`${p.origem}-${p.id}`}
                p={p}
                aberto={aberto === `${p.origem}-${p.id}`}
                onToggle={() => alternar(`${p.origem}-${p.id}`)}
              />
            ))}
          </Lista>
        )}

        {tipo === "mensagens" && (
          <Lista
            vazia={central.mensagens.length === 0}
            falhou={falhou}
            textoVazio="Não há conversas à espera de resposta."
          >
            {central.mensagens.map((m) => (
              <ItemMensagem
                key={m.id}
                m={m}
                aberto={aberto === m.id}
                onToggle={() => alternar(m.id)}
              />
            ))}
          </Lista>
        )}

        {tipo === "revendedores" && (
          <Lista
            vazia={central.revendedores.length === 0}
            falhou={falhou}
            textoVazio="Ainda não há candidaturas a revendedor."
          >
            {central.revendedores.map((c) => (
              <ItemRevendedor
                key={c.id}
                c={c}
                aberto={aberto === c.id}
                onToggle={() => alternar(c.id)}
              />
            ))}
          </Lista>
        )}

        {tipo === "colaboradores" && (
          <Lista
            vazia={central.colaboradores.length === 0}
            falhou={falhou}
            textoVazio="Ainda não há candidaturas a colaborador."
          >
            {central.colaboradores.map((c) => (
              <ItemColaborador
                key={c.id}
                c={c}
                aberto={aberto === c.id}
                onToggle={() => alternar(c.id)}
              />
            ))}
          </Lista>
        )}
      </section>

      <p className="mt-8 text-[11px] leading-relaxed text-[#525252]">
        Cada gerente vê o que a sua província lhe permite ver; a administração nacional vê todas
        as províncias. As acções ficam registadas com data, hora e o nome de quem as fez.
        {!central.totais.exatos && (
          <>
            {" "}
            Os totais desta página foram contados a partir das listas visíveis — a migração 0051
            ainda não está aplicada nesta base.
          </>
        )}
      </p>
    </div>
  );
}

/* ------------------------------------------------------------------ listas */

function Lista({
  vazia,
  falhou = false,
  textoVazio,
  children,
}: {
  vazia: boolean;
  /** `true` quando a leitura rebentou — é diferente de não haver registos. */
  falhou?: boolean;
  textoVazio: string;
  children: React.ReactNode;
}) {
  if (vazia) {
    if (falhou) {
      return (
        <div className="rounded-xl border border-[#4A2020] bg-[#2A1010] px-6 py-12 text-center">
          <AlertTriangle className="mx-auto mb-3 h-6 w-6 text-[#F87171]" />
          <p className="text-sm font-medium text-[#F87171]">
            Não foi possível ler estes pedidos
          </p>
          <p className="mx-auto mt-2 max-w-md text-xs leading-relaxed text-[#A3A3A3]">
            Isto <strong className="text-[#E5E5E5]">não</strong> quer dizer que não há registos:
            a consulta falhou. Os dados continuam na base. Recarregue a página; se o aviso
            persistir, é uma migração em falta — não é perda de dados.
          </p>
        </div>
      );
    }
    return (
      <div className="rounded-xl border border-dashed border-[#2A2A2A] bg-[#111] px-6 py-14 text-center">
        <Inbox className="mx-auto mb-3 h-6 w-6 text-[#3A3A3A]" />
        <p className="text-sm text-[#A3A3A3]">{textoVazio}</p>
      </div>
    );
  }
  return <div className="space-y-2">{children}</div>;
}

/** A moldura de cada linha: cabeçalho clicável + detalhe quando aberto. */
function Cartao({
  aberto,
  onToggle,
  titulo,
  sub,
  estado,
  etiqueta,
  extra,
  direita,
  children,
}: {
  aberto: boolean;
  onToggle: () => void;
  titulo: string;
  sub: string;
  estado: string;
  etiqueta?: string;
  /** Etiquetas adicionais (tipo de conta, rastreio, financeiro). */
  extra?: React.ReactNode;
  direita?: React.ReactNode;
  children: React.ReactNode;
}) {
  return (
    <div
      className={`overflow-hidden rounded-xl border transition ${
        aberto ? "border-[#D4A017]/50 bg-[#141414]" : "border-[#262626] bg-[#141414]"
      }`}
    >
      <button
        type="button"
        onClick={onToggle}
        aria-expanded={aberto}
        className="flex w-full flex-wrap items-center gap-3 px-4 py-3 text-left transition hover:bg-[#181818]"
      >
        <ChevronDown
          className={`h-4 w-4 shrink-0 text-[#525252] transition ${aberto ? "rotate-180 text-[#D4A017]" : ""}`}
        />
        <span className="min-w-0 flex-1">
          <span className="flex flex-wrap items-center gap-2">
            <span className="text-sm font-medium text-[#F5F5F5]">{titulo}</span>
            <span className={`rounded-full px-2 py-0.5 text-[10px] ${corEstado(estado)}`}>
              {rotuloEstado(estado)}
            </span>
            {etiqueta && (
              <span className="rounded-full border border-[#333] px-2 py-0.5 text-[10px] text-[#8A8A8A]">
                {etiqueta}
              </span>
            )}
            {extra}
          </span>
          <span className="mt-0.5 block truncate text-[11px] text-[#6F6F6F]">{sub}</span>
        </span>
        {direita && <span className="shrink-0 text-right">{direita}</span>}
      </button>

      {aberto && <div className="border-t border-[#1F1F1F] px-4 py-4">{children}</div>}
    </div>
  );
}

/* --------------------------------------------------------------- produtos */

function ItemProduto({
  p,
  aberto,
  onToggle,
}: {
  p: PedidoProduto;
  aberto: boolean;
  onToggle: () => void;
}) {
  return (
    <Cartao
      aberto={aberto}
      onToggle={onToggle}
      titulo={p.referencia || "Pedido"}
      sub={`${p.cliente}${p.provincia ? ` · ${p.provincia}` : ""} · ${quando(p.criadoEm)}${
        p.rastreio ? ` · ${p.rastreio}` : ""
      }`}
      estado={p.estado}
      etiqueta={
        p.origem === "grosso" ? "grosso" : p.tipoConta === "revendedor" ? "revendedor" : "cliente"
      }
      extra={
        p.financeiro ? (
          <span className="rounded-full border border-[#333] px-2 py-0.5 text-[10px] text-[#A3A3A3]">
            {rotuloFinanceiro(p.financeiro)}
          </span>
        ) : null
      }
      direita={
        <span className="text-sm text-[#D4A017]">{formatCurrency(p.valor)}</span>
      }
    >
      <DetalheProduto p={p} />
    </Cartao>
  );
}

function DetalheProduto({ p }: { p: PedidoProduto }) {
  const router = useRouter();
  // Escolha optimista: `selecao.base` é o estado do servidor no momento em
  // que a mudança foi pedida. Quando o servidor confirma (p.estado passa a
  // ser o novo) ou outra pessoa muda o estado, o valor do servidor ganha —
  // não é preciso efeito nenhum a sincronizar.
  const [selecao, setSelecao] = useState<{ base: string; valor: string } | null>(null);
  const estado = selecao && selecao.base === p.estado ? selecao.valor : p.estado;
  const [resposta, setResposta] = useState(p.resposta ?? "");
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState("");
  const [feito, setFeito] = useState(false);

  // Só se oferecem as transições que a base aceita a partir do estado actual
  // (e depois das travas de pagamento/taxa). O estado actual já está no selo.
  const { opcoes, bloqueio } = proximosEstados(p);

  /**
   * Muda o estado JÁ, no momento em que é escolhido no dropdown — sem esperar
   * por um botão. Optimista: o selo muda logo; se a base recusar, volta ao
   * estado anterior e explica porquê.
   */
  async function aplicarEstado(novo: string) {
    if (ocupado || !novo || novo === estado) return;
    setErro("");
    setFeito(false);
    setSelecao({ base: p.estado, valor: novo });
    setOcupado(true);
    try {
      if (p.origem === "grosso") {
        const supabase = createClientBrowser();
        const { error } = await supabase.rpc("responder_pedido_revendedor", {
          p_pedido: p.id,
          p_status: novo,
          p_resposta: null,
        });
        if (error) throw new Error(error.message);
      } else {
        await updateOrderStatus(p.id, novo as OrderStatus);
      }
      setFeito(true);
      router.refresh();
    } catch (e) {
      setSelecao(null);
      setErro(e instanceof Error ? e.message : "Não foi possível mudar o estado.");
    } finally {
      setOcupado(false);
    }
  }

  /** Envia a «Resposta ao solicitante» com o estado actual (0054). */
  async function guardar() {
    setErro("");
    setFeito(false);
    if (!resposta.trim()) {
      setErro("Escreva a resposta ao solicitante antes de enviar.");
      return;
    }
    setOcupado(true);
    try {
      if (p.origem === "grosso") {
        const supabase = createClientBrowser();
        const { error } = await supabase.rpc("responder_pedido_revendedor", {
          p_pedido: p.id,
          p_status: estado,
          p_resposta: resposta.trim(),
        });
        if (error) throw new Error(error.message);
      } else {
        // Mesmo estado + nota: a 0054 grava a nota no histórico, notifica o
        // cliente e não mexe no estado logístico. Sem a 0054 a base devolve
        // `changed:false` sem `nota_guardada` — a resposta não pode
        // desaparecer em silêncio: diz-se o que falta aplicar.
        const r = await updateOrderStatus(p.id, estado as OrderStatus, resposta.trim());
        if (!r?.nota_guardada && !r?.changed) {
          setErro(
            "A resposta não ficou guardada: aplique a migração 0054 (`supabase/PATCH_RESPOSTA_SOLICITANTE.sql`) no SQL Editor do Supabase."
          );
          return;
        }
      }
      setFeito(true);
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível guardar.");
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="space-y-4">
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Dado rotulo="Solicitante" valor={p.cliente} />
        <Dado
          rotulo="Telefone"
          valor={
            p.telefone ? (
              <a href={telHref(p.telefone)} className="text-[#D4A017] hover:underline">
                {p.telefone}
              </a>
            ) : (
              "—"
            )
          }
        />
        <Dado rotulo="Província" valor={p.provincia ?? "—"} />
        <Dado
          rotulo={p.origem === "grosso" ? "Unidades" : "Artigos"}
          valor={p.unidades ? String(p.unidades) : "—"}
        />
      </div>

      {/* Rastreio e dinheiro: desde a 0048/0049/0050 uma encomenda tem três
          estados que não se confundem — logístico, financeiro e o tipo de
          conta que a fez. Quem atende precisa dos três à frente. */}
      {p.origem === "site" && (
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Dado rotulo="Rastreio" valor={p.rastreio ?? "—"} />
          <Dado rotulo="Pagamento" valor={rotuloFinanceiro(p.financeiro) ?? "—"} />
          <Dado
            rotulo="Condição"
            valor={
              p.politicaPagamento === "pagamento_combinado"
                ? "Pagamento na entrega"
                : p.politicaPagamento
                  ? "Pagamento antecipado"
                  : "—"
            }
          />
          <Dado
            rotulo="Conta"
            valor={p.tipoConta === "revendedor" ? "Revendedor" : "Cliente"}
          />
        </div>
      )}

      {p.mensagem && (
        <div>
          <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">
            Mensagem do solicitante
          </p>
          <p className="whitespace-pre-line rounded-lg border border-[#1F1F1F] bg-[#111111] p-3 text-xs leading-relaxed text-[#A3A3A3]">
            {p.mensagem}
          </p>
        </div>
      )}

      {p.itens.length > 0 && (
        <div className="overflow-x-auto">
          <table className="w-full min-w-[26rem] border-collapse text-left text-[12px]">
            <thead>
              <tr className="text-[9.5px] uppercase tracking-wide text-[#525252]">
                <th className="pb-1.5 pr-3 font-medium">Produto</th>
                <th className="pb-1.5 pr-3 text-right font-medium">Qtd</th>
                <th className="pb-1.5 pr-3 text-right font-medium">Preço</th>
                <th className="pb-1.5 text-right font-medium">Subtotal</th>
              </tr>
            </thead>
            <tbody className="text-[#D4D4D4]">
              {p.itens.map((i, n) => (
                <tr key={`${i.nome}-${n}`} className="border-t border-[#1F1F1F]">
                  <td className="py-1.5 pr-3">{i.nome}</td>
                  <td className="py-1.5 pr-3 text-right">{i.quantidade}</td>
                  <td className="py-1.5 pr-3 text-right text-[#8A8A8A]">
                    {formatCurrency(i.preco)}
                  </td>
                  <td className="py-1.5 text-right">
                    {formatCurrency(i.preco * i.quantidade)}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {/* A conversa do pedido: é aqui que o assunto continua depois da
          primeira resposta. Uma por pedido, sempre a mesma (0036) — abrir
          outra vez carrega tudo o que já foi dito. */}
      <Link
        href={
          p.origem === "grosso"
            ? `/gerente/conversas?pedido=${p.id}`
            : `/gerente/conversas?encomenda=${p.id}`
        }
        className="inline-flex items-center gap-2 rounded-lg border border-[#D4A017]/50 bg-[#D4A017]/10 px-4 py-2 text-xs font-semibold text-[#D4A017] transition hover:bg-[#D4A017] hover:text-[#111111]"
      >
        <MessageSquare className="h-3.5 w-3.5" />
        Abrir conversa
        <ArrowRight className="h-3.5 w-3.5" />
      </Link>

      <Historico eventos={p.historico} />

      <div className="rounded-lg border border-[#262626] bg-[#111111] p-3">
        <p className="mb-2 text-[10px] uppercase tracking-wide text-[#6F6F6F]">
          Estado actual: <span className="text-[#D4D4D4]">{rotuloEstado(estado)}</span>
        </p>
        <div className="flex flex-wrap items-end gap-3">
          <label className="block">
            <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#6F6F6F]">
              {p.origem === "grosso" ? "Mudar estado" : "Mudar estado (aplica de imediato)"}
            </span>
            <select
              value={estado}
              onChange={(e) => {
                const valor = e.target.value;
                if (valor && valor !== estado) void aplicarEstado(valor);
              }}
              disabled={ocupado}
              className="rounded-lg border border-[#404040] bg-[#141414] px-3 py-1.5 text-xs text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none disabled:cursor-not-allowed disabled:opacity-50"
            >
              {!opcoes.some((o) => o.valor === estado) && (
                <option value={estado} disabled>
                  {rotuloEstado(estado)} (actual)
                </option>
              )}
              {opcoes.map((o) => (
                <option key={o.valor} value={o.valor}>
                  {o.rotulo}
                </option>
              ))}
            </select>
          </label>

          <label className="min-w-0 flex-1">
            <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#6F6F6F]">
              Resposta ao solicitante
            </span>
            <input
              value={resposta}
              onChange={(e) => {
                setResposta(e.target.value);
                setFeito(false);
              }}
              placeholder="Ex.: cotação enviada, entrega na sexta…"
              maxLength={800}
              className="w-full rounded-lg border border-[#404040] bg-[#141414] px-3 py-1.5 text-xs text-[#F5F5F5] placeholder:text-[#4A4A4A] focus:border-[#D4A017] focus:outline-none"
            />
          </label>

          <button
            type="button"
            onClick={guardar}
            disabled={ocupado || !resposta.trim()}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-4 py-2 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:cursor-not-allowed disabled:opacity-50"
          >
            {feito ? <Check className="h-3.5 w-3.5" /> : <Send className="h-3.5 w-3.5" />}
            {feito ? "Guardado" : ocupado ? "A guardar…" : "Responder"}
          </button>
        </div>
        {bloqueio && <p className="mt-2 text-[11px] leading-relaxed text-[#FFD76A]">{bloqueio}</p>}
        {erro && <p className="mt-2 text-[11px] text-[#F87171]">{erro}</p>}
      </div>
    </div>
  );
}

/* --------------------------------------------------------------- mensagens */

function ItemMensagem({
  m,
  aberto,
  onToggle,
}: {
  m: PedidoMensagem;
  aberto: boolean;
  onToggle: () => void;
}) {
  return (
    <Cartao
      aberto={aberto}
      onToggle={onToggle}
      titulo={m.titulo}
      sub={`${m.de} · ${quando(m.quando)}`}
      estado="pending"
      etiqueta={m.papel ?? undefined}
      direita={
        m.naoLidas > 0 ? (
          <span className="rounded-full bg-[#D4A017] px-2 py-0.5 text-[10px] font-semibold text-[#111111]">
            {m.naoLidas} nova{m.naoLidas === 1 ? "" : "s"}
          </span>
        ) : null
      }
    >
      <DetalheMensagem m={m} />
    </Cartao>
  );
}

function DetalheMensagem({ m }: { m: PedidoMensagem }) {
  const router = useRouter();
  const [texto, setTexto] = useState("");
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState("");
  const [feito, setFeito] = useState(false);

  async function responder() {
    if (!texto.trim()) {
      setErro("Escreva a resposta antes de enviar.");
      return;
    }
    setErro("");
    setOcupado(true);
    try {
      const supabase = createClientBrowser();
      const {
        data: { user },
      } = await supabase.auth.getUser();
      if (!user) throw new Error("Sessão expirada. Volte a entrar.");
      await enviarMensagem(supabase, m.id, user.id, texto.trim());
      setTexto("");
      setFeito(true);
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível enviar.");
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="space-y-3">
      <div>
        <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">Última mensagem</p>
        <p className="whitespace-pre-line rounded-lg border border-[#1F1F1F] bg-[#111111] p-3 text-xs leading-relaxed text-[#A3A3A3]">
          {m.ultima || "(sem texto)"}
        </p>
        <p className="mt-1 text-[10px] text-[#525252]">
          {m.de} · {quando(m.quando)}
        </p>
      </div>

      <div className="rounded-lg border border-[#262626] bg-[#111111] p-3">
        <label className="block">
          <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#6F6F6F]">
            Responder
          </span>
          <textarea
            value={texto}
            onChange={(e) => {
              setTexto(e.target.value);
              setFeito(false);
            }}
            rows={3}
            placeholder="Escreva a resposta…"
            className="w-full rounded-lg border border-[#404040] bg-[#141414] px-3 py-2 text-xs text-[#F5F5F5] placeholder:text-[#4A4A4A] focus:border-[#D4A017] focus:outline-none"
          />
        </label>
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <button
            type="button"
            onClick={responder}
            disabled={ocupado}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-4 py-2 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
          >
            {feito ? <Check className="h-3.5 w-3.5" /> : <Send className="h-3.5 w-3.5" />}
            {feito ? "Enviada" : ocupado ? "A enviar…" : "Enviar resposta"}
          </button>
          <Link
            href={`/gerente/conversas?c=${m.id}`}
            className="inline-flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-2 text-xs text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017]"
          >
            Abrir conversa
            <ArrowRight className="h-3.5 w-3.5" />
          </Link>
        </div>
        {erro && <p className="mt-2 text-[11px] text-[#F87171]">{erro}</p>}
      </div>
    </div>
  );
}

/* ------------------------------------------------------------ revendedores */

function ItemRevendedor({
  c,
  aberto,
  onToggle,
}: {
  c: SolicitacaoRevendedor;
  aberto: boolean;
  onToggle: () => void;
}) {
  return (
    <Cartao
      aberto={aberto}
      onToggle={onToggle}
      titulo={c.nome}
      sub={`${c.telefone}${c.provincia ? ` · ${c.provincia}` : ""} · ${quando(c.criadoEm)}`}
      estado={c.estado}
      etiqueta={c.tipo === "empresa" ? "empresa" : "pessoa"}
      direita={
        <span className="text-[10px] uppercase tracking-wide text-[#525252]">
          {c.nif ? `NIF ${c.nif}` : ""}
        </span>
      }
    >
      <DetalheRevendedor c={c} />
    </Cartao>
  );
}

function DetalheRevendedor({ c }: { c: SolicitacaoRevendedor }) {
  const router = useRouter();
  const [estado, setEstado] = useState(c.estado);
  const [resposta, setResposta] = useState(c.resposta ?? "");
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState("");
  const [feito, setFeito] = useState(false);

  async function guardar() {
    setErro("");
    setFeito(false);
    setOcupado(true);
    try {
      const supabase = createClientBrowser();
      const { error } = await supabase.rpc("decidir_candidatura_revendedor", {
        p_id: c.id,
        p_estado: estado,
        p_resposta: resposta.trim() || null,
      });
      if (error) throw new Error(error.message);
      setFeito(true);
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível guardar.");
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="space-y-4">
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Dado rotulo="Telefone" valor={
          <a href={telHref(c.telefone)} className="text-[#D4A017] hover:underline">
            {c.telefone}
          </a>
        } />
        <Dado rotulo="E-mail" valor={c.email ?? "—"} />
        <Dado rotulo="Província" valor={c.provincia ?? "—"} />
        <Dado rotulo="NIF" valor={c.nif ?? "—"} />
      </div>

      {c.mensagem && (
        <div>
          <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">
            Mensagem do candidato
          </p>
          <p className="whitespace-pre-line rounded-lg border border-[#1F1F1F] bg-[#111111] p-3 text-xs leading-relaxed text-[#A3A3A3]">
            {c.mensagem}
          </p>
        </div>
      )}

      <Historico
        eventos={[
          { em: c.criadoEm, estado: "novo", por: null, nota: null },
          ...(c.tratadoEm
            ? [{ em: c.tratadoEm, estado: c.estado, por: c.tratadoPor, nota: c.resposta }]
            : []),
        ]}
      />

      <div className="rounded-lg border border-[#262626] bg-[#111111] p-3">
        <div className="flex flex-wrap items-end gap-3">
          <label className="block">
            <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#6F6F6F]">
              Estado
            </span>
            <select
              value={estado}
              onChange={(e) => {
                setEstado(e.target.value);
                setFeito(false);
              }}
              className="rounded-lg border border-[#404040] bg-[#141414] px-3 py-1.5 text-xs text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
            >
              {ESTADOS_CANDIDATURA.map((o) => (
                <option key={o.valor} value={o.valor}>
                  {o.rotulo}
                </option>
              ))}
            </select>
          </label>

          <label className="min-w-0 flex-1">
            <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#6F6F6F]">
              Resposta ao candidato
            </span>
            <input
              value={resposta}
              onChange={(e) => {
                setResposta(e.target.value);
                setFeito(false);
              }}
              placeholder="Ex.: reunião marcada, documentação em falta…"
              maxLength={1000}
              className="w-full rounded-lg border border-[#404040] bg-[#141414] px-3 py-1.5 text-xs text-[#F5F5F5] placeholder:text-[#4A4A4A] focus:border-[#D4A017] focus:outline-none"
            />
          </label>

          <button
            type="button"
            onClick={guardar}
            disabled={ocupado}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-4 py-2 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
          >
            {feito ? <Check className="h-3.5 w-3.5" /> : <Send className="h-3.5 w-3.5" />}
            {feito ? "Guardado" : ocupado ? "A guardar…" : "Responder"}
          </button>
        </div>
        {erro && <p className="mt-2 text-[11px] text-[#F87171]">{erro}</p>}
        <p className="mt-2 text-[10.5px] leading-relaxed text-[#525252]">
          Aprovar aqui não cria a conta. A conta faz-se em{" "}
          <Link href="/gerente/revendedores" className="text-[#D4A017] hover:underline">
            Revendedores
          </Link>
          .
        </p>
      </div>
    </div>
  );
}

/* ----------------------------------------------------------- colaboradores */

function ItemColaborador({
  c,
  aberto,
  onToggle,
}: {
  c: SolicitacaoColaborador;
  aberto: boolean;
  onToggle: () => void;
}) {
  return (
    <Cartao
      aberto={aberto}
      onToggle={onToggle}
      titulo={c.nome}
      sub={`${c.telefone}${c.provincia ? ` · ${c.provincia}` : ""} · ${quando(c.criadoEm)}`}
      estado={c.estado}
      etiqueta={c.origem ?? undefined}
    >
      <DetalheColaborador c={c} />
    </Cartao>
  );
}

function DetalheColaborador({ c }: { c: SolicitacaoColaborador }) {
  const router = useRouter();
  const [estado, setEstado] = useState(c.estado);
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState("");
  const [feito, setFeito] = useState(false);

  async function guardar() {
    setErro("");
    setFeito(false);
    setOcupado(true);
    try {
      const supabase = createClientBrowser();
      const {
        data: { user },
      } = await supabase.auth.getUser();

      // A candidatura a colaborador não tem campo de resposta: o contacto é
      // por telefone. Fica registado **quem** a tratou e **quando** — que é o
      // que impede duas pessoas da gestão de ligarem à mesma.
      const { error } = await supabase
        .from("reseller_applications")
        .update({
          status: estado,
          handled_by: estado === "novo" ? null : (user?.id ?? null),
          handled_at: estado === "novo" ? null : new Date().toISOString(),
        })
        .eq("id", c.id);
      if (error) throw new Error(error.message);
      setFeito(true);
      router.refresh();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível guardar.");
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="space-y-4">
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Dado
          rotulo="Telefone"
          valor={
            <a href={telHref(c.telefone)} className="text-[#D4A017] hover:underline">
              {c.telefone}
            </a>
          }
        />
        <Dado rotulo="Província" valor={c.provincia ?? "—"} />
        <Dado rotulo="Origem" valor={c.origem ?? "—"} />
        <Dado rotulo="Tratada por" valor={c.tratadoPor ?? "—"} />
      </div>

      {c.mensagem && (
        <div>
          <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">
            Mensagem do candidato
          </p>
          <p className="whitespace-pre-line rounded-lg border border-[#1F1F1F] bg-[#111111] p-3 text-xs leading-relaxed text-[#A3A3A3]">
            {c.mensagem}
          </p>
        </div>
      )}

      <Historico
        eventos={[
          { em: c.criadoEm, estado: "novo", por: null, nota: null },
          ...(c.tratadoEm
            ? [{ em: c.tratadoEm, estado: c.estado, por: c.tratadoPor, nota: null }]
            : []),
        ]}
      />

      <div className="rounded-lg border border-[#262626] bg-[#111111] p-3">
        <div className="flex flex-wrap items-end gap-3">
          <label className="block">
            <span className="mb-1 block text-[10px] uppercase tracking-wide text-[#6F6F6F]">
              Estado
            </span>
            <select
              value={estado}
              onChange={(e) => {
                setEstado(e.target.value);
                setFeito(false);
              }}
              className="rounded-lg border border-[#404040] bg-[#141414] px-3 py-1.5 text-xs text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
            >
              {ESTADOS_CANDIDATURA.map((o) => (
                <option key={o.valor} value={o.valor}>
                  {o.rotulo}
                </option>
              ))}
            </select>
          </label>

          <a
            href={telHref(c.telefone)}
            className="inline-flex items-center gap-1.5 rounded-lg border border-[#333] px-3 py-2 text-xs text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017]"
          >
            <Phone className="h-3.5 w-3.5" />
            Ligar
          </a>

          <button
            type="button"
            onClick={guardar}
            disabled={ocupado}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-4 py-2 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-50"
          >
            {feito ? <Check className="h-3.5 w-3.5" /> : <Send className="h-3.5 w-3.5" />}
            {feito ? "Guardado" : ocupado ? "A guardar…" : "Registar"}
          </button>
        </div>
        {erro && <p className="mt-2 text-[11px] text-[#F87171]">{erro}</p>}
        <p className="mt-2 text-[10.5px] leading-relaxed text-[#525252]">
          A resposta a um colaborador é feita por telefone. O estado guarda quem já falou com a
          pessoa, para não a chamarem duas vezes.
        </p>
      </div>
    </div>
  );
}

/* ---------------------------------------------------------------- pedaços */

function Dado({ rotulo, valor }: { rotulo: string; valor: React.ReactNode }) {
  return (
    <div className="rounded-lg border border-[#1F1F1F] bg-[#111111] px-3 py-2">
      <p className="text-[9.5px] uppercase tracking-wide text-[#525252]">{rotulo}</p>
      <p className="mt-0.5 truncate text-xs text-[#E5E5E5]">{valor}</p>
    </div>
  );
}

function Historico({ eventos }: { eventos: PedidoProduto["historico"] }) {
  if (eventos.length === 0) return null;
  return (
    <div>
      <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">Histórico</p>
      <ol className="space-y-1.5">
        {eventos.map((e, n) => (
          <li key={`${e.em}-${n}`} className="flex flex-wrap items-baseline gap-x-2 text-[11px]">
            <span className="font-mono text-[10px] text-[#525252]">{quando(e.em)}</span>
            <span className={`rounded-full px-1.5 py-0.5 text-[9.5px] ${corEstado(e.estado)}`}>
              {rotuloEstado(e.estado)}
            </span>
            {e.por && <span className="text-[#8A8A8A]">por {e.por}</span>}
            {e.nota && <span className="text-[#6F6F6F]">· {e.nota}</span>}
          </li>
        ))}
      </ol>
    </div>
  );
}
