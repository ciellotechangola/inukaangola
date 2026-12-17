"use client";

import Link from "next/link";
import { useState } from "react";
import { useRouter } from "next/navigation";
import {
  ArrowRight,
  Building2,
  ClipboardList,
  Headphones,
  Megaphone,
  MessageSquare,
  Package,
  Percent,
  ShoppingCart,
  User,
  UserRound,
} from "lucide-react";
import { abrirConversaDirecta } from "@/lib/chat";
import { formatCurrency } from "@/lib/utils";
import { ESTADOS, estadoDe, type MinhaRevenda, type PedidoGrosso } from "@/lib/revenda";

/**
 * Painel do revendedor — a segunda paragem, não a primeira.
 *
 * O revendedor entra direto no **catálogo de grosso** (é lá que o dia começa);
 * este ecrã é onde ele vê o que já comprou e fala com o gestor. A ordem é
 * deliberada: primeiro quem é e quanto já comprou; depois a única acção que
 * dá dinheiro (catálogo); só no fim o histórico e as conversas.
 */
export default function PainelRevenda({
  painel,
  pedidos,
  semMigracao,
}: {
  painel: MinhaRevenda;
  pedidos: PedidoGrosso[];
  semMigracao: boolean;
}) {
  const router = useRouter();
  const [aAbrir, setAAbrir] = useState<string | null>(null);
  const [erro, setErro] = useState("");
  const rev = painel.revendedor!;

  async function falarCom(quem: "provincia" | "nacional") {
    const gestor = painel.gestores[quem];
    if (!gestor) {
      setErro(
        quem === "provincia"
          ? "Ainda não há Apoio Inuka Business na sua província. Fale com o apoio nacional."
          : "Ainda não há Apoio Inuka Business Nacional disponível."
      );
      return;
    }

    setErro("");
    setAAbrir(quem);
    try {
      const conversa = await abrirConversaDirecta(gestor.id);
      router.push(`/revenda/conversas?c=${conversa}`);
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível abrir a conversa.");
      setAAbrir(null);
    }
  }

  const suspenso = rev.status !== "activo";

  return (
    <div>
      <header className="mb-8 flex flex-wrap items-start justify-between gap-4">
        <div>
          <p className="text-[10px] uppercase tracking-[0.22em] text-[#D4A017]">
            Revenda INUKA · preço de grosso
          </p>
          <h1 className="mt-2 flex items-center gap-2 text-3xl font-light text-[#F5F5F5]">
            {rev.tipo === "empresa" ? (
              <Building2 className="h-6 w-6 text-[#D4A017]" />
            ) : (
              <User className="h-6 w-6 text-[#D4A017]" />
            )}
            {rev.nome}
          </h1>
          <p className="mt-1 flex flex-wrap items-center gap-x-3 text-sm text-[#8A8A8A]">
            {rev.provincia && <span>{rev.provincia}</span>}
            {rev.telefone && <span>· {rev.telefone}</span>}
            <span className="rounded-full bg-[#D4A017]/10 px-2 py-0.5 text-[10px] uppercase tracking-wide text-[#D4A017]">
              {rev.tipo === "empresa" ? "Empresa" : "Pessoa"}
            </span>
          </p>
        </div>

        <Link
          href="/revenda/catalogo"
          className="inline-flex items-center gap-2 rounded-lg bg-[#D4A017] px-5 py-2.5 text-sm font-semibold text-[#111111] transition hover:bg-[#FFD76A]"
        >
          <ShoppingCart className="h-4 w-4" />
          Fazer pedido de grosso
        </Link>
      </header>

      {semMigracao && (
        <div className="mb-6 rounded-xl border border-[#D4A017]/40 bg-[#D4A017]/10 p-4 text-sm text-[#FFD76A]">
          Falta aplicar a migração 0026 (`PATCH_REVENDEDORES.sql`) — a base ainda não tem as
          tabelas da revenda.
        </div>
      )}

      {suspenso && (
        <div className="mb-6 rounded-xl border border-[#4A2020] bg-[#2A1010] p-4 text-sm text-[#F87171]">
          A sua conta de revendedor está{" "}
          {rev.status === "suspenso" ? "suspensa" : "encerrada"}. Não é possível fazer pedidos
          novos até a gestão reactivar. Pode continuar a falar com o Apoio Inuka Business.
        </div>
      )}

      {erro && (
        <p className="mb-6 rounded-xl border border-[#4A2020] bg-[#2A1010] p-3 text-sm text-[#F87171]">
          {erro}
        </p>
      )}

      {/* ------------------------------------------------------------- NÚMEROS */}
      <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Kpi rotulo="Pedidos" valor={String(painel.stats.pedidos)} />
        <Kpi rotulo="Em curso" valor={String(painel.stats.em_curso)} destaque />
        <Kpi rotulo="Entregues" valor={String(painel.stats.entregues)} />
        <Kpi
          rotulo="Valor em curso"
          valor={formatCurrency(painel.stats.valor_em_curso)}
          detalhe={`Total histórico: ${formatCurrency(painel.stats.valor_total)}`}
        />
      </section>

      {/* ------------------------------------------------------------- ACÇÕES */}
      <section className="mt-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        <Link
          href="/revenda/catalogo"
          className="group flex items-start gap-3 rounded-xl border border-[#262626] bg-[#141414] p-5 transition hover:border-[#D4A017]/50 hover:bg-[#181818]"
        >
          <span className="grid h-10 w-10 shrink-0 place-items-center rounded-lg bg-[#D4A017]/10 text-[#D4A017]">
            <Package className="h-5 w-5" />
          </span>
          <span className="min-w-0">
            <span className="block text-sm font-medium text-[#F5F5F5]">Catálogo de grosso</span>
            <span className="mt-0.5 block text-xs leading-relaxed text-[#8A8A8A]">
              Preço de aquisição e preço mínimo oficial de venda. Calcule o seu lucro e
              envie o pedido a partir de {rev.minimo_unidades} unidades no total.
            </span>
          </span>
          <ArrowRight className="ml-auto h-4 w-4 shrink-0 text-[#4A4A4A] transition group-hover:translate-x-0.5 group-hover:text-[#D4A017]" />
        </Link>

        <Link
          href="/revenda/encomendas"
          className="group flex items-start gap-3 rounded-xl border border-[#262626] bg-[#141414] p-5 transition hover:border-[#D4A017]/50 hover:bg-[#181818]"
        >
          <span className="grid h-10 w-10 shrink-0 place-items-center rounded-lg bg-[#D4A017]/10 text-[#D4A017]">
            <ShoppingCart className="h-5 w-5" />
          </span>
          <span className="min-w-0">
            <span className="block text-sm font-medium text-[#F5F5F5]">As minhas encomendas</span>
            <span className="mt-0.5 block text-xs leading-relaxed text-[#8A8A8A]">
              O mesmo checkout, pagamento e rastreio nacional do cliente final, com preços de
              revenda.
            </span>
          </span>
          <ArrowRight className="ml-auto h-4 w-4 shrink-0 text-[#4A4A4A] transition group-hover:translate-x-0.5 group-hover:text-[#D4A017]" />
        </Link>

        <Link
          href="/revenda/pedidos"
          className="group flex items-start gap-3 rounded-xl border border-[#262626] bg-[#141414] p-5 transition hover:border-[#D4A017]/50 hover:bg-[#181818]"
        >
          <span className="grid h-10 w-10 shrink-0 place-items-center rounded-lg bg-[#D4A017]/10 text-[#D4A017]">
            <ClipboardList className="h-5 w-5" />
          </span>
          <span className="min-w-0">
            <span className="block text-sm font-medium text-[#F5F5F5]">Os meus pedidos</span>
            <span className="mt-0.5 block text-xs leading-relaxed text-[#8A8A8A]">
              Estado de cada pedido, cotação e resposta da gestão.
            </span>
          </span>
          <ArrowRight className="ml-auto h-4 w-4 shrink-0 text-[#4A4A4A] transition group-hover:translate-x-0.5 group-hover:text-[#D4A017]" />
        </Link>

        {/* O Feed Inuka é o mesmo da equipa (0030): a gestão publica uma vez e
            o aviso chega a colaboradores e revendedores ao mesmo tempo. */}
        <Link
          href="/revenda/comunicados"
          className="group flex items-start gap-3 rounded-xl border border-[#262626] bg-[#141414] p-5 transition hover:border-[#D4A017]/50 hover:bg-[#181818]"
        >
          <span className="grid h-10 w-10 shrink-0 place-items-center rounded-lg bg-[#D4A017]/10 text-[#D4A017]">
            <Megaphone className="h-5 w-5" />
          </span>
          <span className="min-w-0">
            <span className="block text-sm font-medium text-[#F5F5F5]">Feed Inuka</span>
            <span className="mt-0.5 block text-xs leading-relaxed text-[#8A8A8A]">
              Os mesmos comunicados que a equipa recebe — campanhas, preços e avisos da marca.
            </span>
          </span>
          <ArrowRight className="ml-auto h-4 w-4 shrink-0 text-[#4A4A4A] transition group-hover:translate-x-0.5 group-hover:text-[#D4A017]" />
        </Link>

        <Link
          href="/conversas"
          className="group flex items-start gap-3 rounded-xl border border-[#262626] bg-[#141414] p-5 transition hover:border-[#D4A017]/50 hover:bg-[#181818]"
        >
          <span className="grid h-10 w-10 shrink-0 place-items-center rounded-lg bg-[#D4A017]/10 text-[#D4A017]">
            <MessageSquare className="h-5 w-5" />
          </span>
          <span className="min-w-0">
            <span className="block text-sm font-medium text-[#F5F5F5]">Mensagens</span>
            <span className="mt-0.5 block text-xs leading-relaxed text-[#8A8A8A]">
              Conversas directas com a gestão e os grupos da rede em que foi incluído.
            </span>
          </span>
          <ArrowRight className="ml-auto h-4 w-4 shrink-0 text-[#4A4A4A] transition group-hover:translate-x-0.5 group-hover:text-[#D4A017]" />
        </Link>

        {/* O perfil é a prova do trabalho: condições de grosso, histórico de
            seis meses e todos os pedidos com os itens. */}
        <Link
          href="/revenda/perfil"
          className="group flex items-start gap-3 rounded-xl border border-[#262626] bg-[#141414] p-5 transition hover:border-[#D4A017]/50 hover:bg-[#181818]"
        >
          <span className="grid h-10 w-10 shrink-0 place-items-center rounded-lg bg-[#D4A017]/10 text-[#D4A017]">
            <UserRound className="h-5 w-5" />
          </span>
          <span className="min-w-0">
            <span className="block text-sm font-medium text-[#F5F5F5]">
              O meu perfil de revendedor
            </span>
            <span className="mt-0.5 block text-xs leading-relaxed text-[#8A8A8A]">
              A sua ficha profissional: condições, números, histórico e pedidos.
            </span>
          </span>
          <ArrowRight className="ml-auto h-4 w-4 shrink-0 text-[#4A4A4A] transition group-hover:translate-x-0.5 group-hover:text-[#D4A017]" />
        </Link>
      </section>
      <section className="mt-6 rounded-xl border border-[#262626] bg-[#141414] p-5">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div>
            <p className="flex items-center gap-2 text-sm font-medium text-[#F5F5F5]">
              <Headphones className="h-4 w-4 text-[#D4A017]" />
              Falar com a gestão
            </p>
            <p className="mt-1 max-w-lg text-xs leading-relaxed text-[#8A8A8A]">
              O Apoio Inuka Business da sua província trata do dia-a-dia. O apoio nacional
              decide preços e condições especiais.
            </p>
          </div>
          {/* Um «Desconto 10%» aqui seria mentira desde a 0033: o preço do
              catálogo é o da tabela, e nenhum acordo o altera. O que se mostra
              é a origem do preço, que é a mesma para todos os revendedores. */}
          <span className="rounded-full bg-[#D4A017]/10 px-2.5 py-1 text-[10px] uppercase tracking-wide text-[#D4A017]">
            Tabela oficial 2026
          </span>
        </div>

        <div className="mt-4 flex flex-wrap gap-2">
          <button
            type="button"
            onClick={() => falarCom("provincia")}
            disabled={aAbrir !== null}
            className="inline-flex items-center gap-2 rounded-lg border border-[#D4A017]/50 bg-[#D4A017]/5 px-4 py-2 text-xs font-medium text-[#D4A017] transition hover:bg-[#D4A017] hover:text-[#111111] disabled:opacity-50"
          >
            <MessageSquare className="h-3.5 w-3.5" />
            {aAbrir === "provincia"
              ? "A abrir…"
              : painel.gestores.provincia
                ? `Apoio Inuka Business ${painel.gestores.provincia.nome}`
                : "Apoio Inuka Business"}
          </button>

          <button
            type="button"
            onClick={() => falarCom("nacional")}
            disabled={aAbrir !== null}
            className="inline-flex items-center gap-2 rounded-lg border border-[#333] px-4 py-2 text-xs font-medium text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017] disabled:opacity-50"
          >
            <MessageSquare className="h-3.5 w-3.5" />
            {aAbrir === "nacional"
              ? "A abrir…"
              : "Apoio Inuka Business Nacional"}
          </button>
        </div>
      </section>

      {/* ----------------------------------------------------------- HISTÓRICO */}
      <section className="mt-8">
        <div className="mb-3 flex items-end justify-between gap-3">
          <div>
            <h2 className="text-lg font-light text-[#F5F5F5]">Pedidos recentes</h2>
            <p className="text-xs text-[#6F6F6F]">
              Cada pedido tem número e estado — do primeiro clique à entrega.
            </p>
          </div>
          <Link href="/revenda/pedidos" className="text-xs text-[#D4A017] hover:text-[#FFD76A]">
            Ver todos →
          </Link>
        </div>

        {pedidos.length === 0 ? (
          <div className="rounded-xl border border-dashed border-[#2A2A2A] bg-[#111] px-6 py-12 text-center">
            <Percent className="mx-auto mb-3 h-6 w-6 text-[#3A3A3A]" />
            <p className="text-sm text-[#A3A3A3]">Ainda não fez nenhum pedido de grosso.</p>
            <Link
              href="/revenda/catalogo"
              className="mt-3 inline-flex items-center gap-1.5 text-xs text-[#D4A017] hover:underline"
            >
              Abrir o catálogo
              <ArrowRight className="h-3 w-3" />
            </Link>
          </div>
        ) : (
          <div className="overflow-hidden rounded-xl border border-[#262626]">
            <table className="w-full text-sm">
              <thead className="bg-[#141414] text-left text-[10px] uppercase tracking-wide text-[#6F6F6F]">
                <tr>
                  <th className="px-4 py-2.5">Pedido</th>
                  <th className="px-4 py-2.5">Unidades</th>
                  <th className="px-4 py-2.5">Valor</th>
                  <th className="px-4 py-2.5">Estado</th>
                  <th className="px-4 py-2.5">Data</th>
                </tr>
              </thead>
              <tbody>
                {pedidos.map((p) => {
                  const estado = estadoDe(p.status);
                  return (
                    <tr key={p.id} className="border-t border-[#1F1F1F] bg-[#0F0F0F]">
                      <td className="px-4 py-3 font-mono text-xs text-[#E5E5E5]">{p.numero}</td>
                      <td className="px-4 py-3 text-[#A3A3A3]">{p.total_unidades}</td>
                      <td className="px-4 py-3 text-[#E5E5E5]">
                        {formatCurrency(p.valor_estimado)}
                      </td>
                      <td className="px-4 py-3">
                        <span className={`rounded-full px-2 py-0.5 text-[10px] ${ESTADOS[estado].cor}`}>
                          {ESTADOS[estado].rotulo}
                        </span>
                      </td>
                      <td className="px-4 py-3 text-xs text-[#6F6F6F]">
                        {new Date(p.created_at).toLocaleDateString("pt-PT")}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <p className="mt-8 text-[11px] leading-relaxed text-[#525252]">
        O preço de grosso é o seu custo de compra, igual para todos os revendedores: vem da
        tabela oficial INUKA 2026 e não leva descontos nem acréscimos. O preço de venda ao
        público é decisão sua — a INUKA não impõe margem.
      </p>
    </div>
  );
}

function Kpi({
  rotulo,
  valor,
  detalhe,
  destaque,
}: {
  rotulo: string;
  valor: string;
  detalhe?: string;
  destaque?: boolean;
}) {
  return (
    <div className="rounded-xl border border-[#262626] bg-[#141414] p-4">
      <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">{rotulo}</p>
      <p className={`text-xl font-light ${destaque ? "text-[#FFD76A]" : "text-[#F5F5F5]"}`}>
        {valor}
      </p>
      {detalhe && <p className="mt-1 text-[10px] text-[#525252]">{detalhe}</p>}
    </div>
  );
}
