import { redirect } from "next/navigation";
import Link from "next/link";
import { createClientServer } from "@/lib/supabase-server";
import { getProfile } from "@/lib/auth";
import { formatCurrency } from "@/lib/utils";
import {
  numero,
  dataCurta,
  mensagemErro,
  type FichaColaborador,
  type PainelColaborador,
} from "@/lib/colaborador";
import ColaboradorIdentidade from "@/components/ColaboradorIdentidade";
import TresSaldos from "@/components/saldos/TresSaldos";
import TaxaAoVivo from "@/components/comissoes/TaxaAoVivo";
import PainelFinanceiro from "@/components/vendedor/PainelFinanceiro";
import SeparadoresColaborador from "@/components/vendedor/SeparadoresColaborador";
import { MinhasTarefas } from "@/components/tarefas/MinhasTarefas";
import { ordenarTarefas, type Tarefa } from "@/lib/tarefas";
import { formatarTaxa, normalizarTaxa } from "@/lib/comissoes";
import { normalizarResumo } from "@/lib/levantamentos";
import { normalizarSaldo } from "@/lib/vendas";
import { normalizarMeusPremios, type MeusPremios } from "@/lib/premios";
import { GraficoEvolucao, ProgressoMeta } from "@/components/Graficos";
import ProdutividadeCiclo from "@/components/comissoes/ProdutividadeCiclo";
import HistoricoComercialColaborador, {
  type HistoricoColaboradorDados,
} from "@/components/comissoes/HistoricoComercialColaborador";
import { normalizarProdutividade } from "@/lib/produtividade";
import DadosPessoais from "./DadosPessoais";

export const dynamic = "force-dynamic";

/**
 * Área de colaborador — a única página do colaborador.
 *
 * A ordem dos blocos é a ordem das perguntas que ele faz:
 *   1. quanto ganhei e quanto tenho na conta   (PainelFinanceiro)
 *   2. o que a gestão me pediu para hoje        (MinhasTarefas)
 *   3. como estão as minhas vendas              (gráficos e listas)
 *   4. quem sou eu para a INUKA                 (identidade e dados)
 *
 * O dinheiro vem primeiro de propósito: era a última coisa da página, e é a
 * primeira que ele quer ver. O código de referência aparece **uma vez**, no
 * cartão de identidade — é o que o colaborador mostra ao cliente e à INUKA.
 */
export default async function SellerDashboardPage() {
  const profile = await getProfile();
  if (!profile || (profile.role !== "seller" && profile.role !== "manager")) redirect("/");

  const supabase = await createClientServer();
  const [
    { data, error },
    { data: taxaBruta },
    { data: resumoBruto },
    fichaRes,
    tarefasRes,
    saldoRes,
    premiosRes,
    produtividadeRes,
    historicoRes,
  ] = await Promise.all([
    supabase.rpc("colaborador_painel"),
    supabase.rpc("taxa_comissao"),
    supabase.rpc("levantamento_resumo", { p_seller: profile.id }),
    // A ficha traz o BI, a morada e a função — o que antes só se via no
    // perfil. Se falhar, a área abre na mesma: os dados são o menos urgente.
    supabase.rpc("colaborador_ficha", { p_id: profile.id }),
    // Tarefas atribuídas pela gestão. Se a migração 0018 ainda não estiver
    // aplicada a consulta falha e a secção desaparece — o painel abre na mesma.
    supabase
      .from("colaborador_tarefas")
      .select(
        "id, seller_id, titulo, descricao, prazo, prioridade, estado, criado_por, criado_em, concluida_em, autor:profiles!criado_por(full_name)"
      )
      .eq("seller_id", profile.id)
      .order("prazo", { ascending: true, nullsFirst: false })
      .limit(50),
    // Os três valores de venda (0034). Sem esta migração a secção desaparece
    // e o painel continua a abrir com o que já havia.
    supabase.rpc("saldo_colaborador", { p_seller: profile.id }),
    // Prémios: só o contador serve nesta página (o selo da aba). A lista vive
    // em `/vendedor/premios`. Sem a 0038 a chamada falha e o selo não aparece.
    supabase.rpc("meus_premios"),
    // Escalões do ciclo (0044). Sem a migração o cartão não aparece — e o
    // resto da página continua a abrir.
    supabase.rpc("minha_produtividade", { p_seller: profile.id }),
    // Histórico anual comparativo e comissão acumulada (0066). Sem a patch
    // aplicada o cartão desaparece e o painel continua a abrir normalmente.
    supabase.rpc("historico_colaborador", { p_seller: profile.id }),
  ]);

  const taxa = normalizarTaxa(taxaBruta);
  // Se a migração dos levantamentos ainda não estiver aplicada, a RPC devolve
  // erro e o resumo fica a zeros — o painel continua a abrir.
  const resumo = normalizarResumo(resumoBruto);
  const saldo = normalizarSaldo(saldoRes.data);
  const ficha = (fichaRes.data ?? null) as FichaColaborador | null;
  const premios: MeusPremios | null = premiosRes.error
    ? null
    : normalizarMeusPremios(premiosRes.data);
  // Se a 0044 ainda não estiver aplicada, o cartão desaparece em vez de
  // mostrar zeros que parecem dados.
  const produtividade = produtividadeRes.error
    ? null
    : normalizarProdutividade(produtividadeRes.data);
  const historicoComercial = historicoRes.error
    ? null
    : (historicoRes.data as HistoricoColaboradorDados | null);

  if (error) {
    return (
      <main className="mx-auto max-w-6xl px-4 py-10">
        <h1 className="mb-2 text-3xl font-light text-[#F5F5F5]">Área de colaborador</h1>
        <div className="mt-6 rounded-xl border border-[#4A2020] bg-[#2A1010] p-6 text-sm text-[#F87171]">
          {mensagemErro(error)}
        </div>
      </main>
    );
  }

  const painel = data as PainelColaborador;
  const { identidade, cartoes, series, historico, alertas } = painel;
  const vendasValor = numero(cartoes.vendas_valor);

  // Reservar é cadastrar: quem está por activar já é cliente do colaborador.
  // O `colaborador_painel` conta só vínculos reais (`seller_customers`), por
  // isso a reserva soma-se aqui — sem mexer na função, que a gestão também usa.
  const { count: porActivar } = await supabase
    .from("reserved_customers")
    .select("id", { count: "exact", head: true })
    .eq("seller_id", profile.id)
    .eq("status", "reservado");

  const totalClientes = numero(cartoes.clientes_total) + (porActivar ?? 0);
  const tarefas = ordenarTarefas((tarefasRes.data ?? []) as unknown as Tarefa[]);

  return (
    <main className="mx-auto max-w-6xl px-4 py-8 sm:py-10">
      <p className="mb-3 text-[10px] uppercase tracking-[0.18em] text-[#6F6F6F]">
        Área de colaborador
      </p>

      <SeparadoresColaborador activo="resumo" premiosNovos={premios?.nao_vistos ?? 0} />

      <ColaboradorIdentidade
        nome={identidade.full_name}
        referencia={identidade.referencia}
        avatarUrl={identidade.avatar_url}
        provincia={identidade.provincia_nome}
        delegacao={identidade.delegacao_nome}
        telefone={identidade.phone}
        categoria={identidade.category}
        funcao={identidade.job_title}
        desde={identidade.hired_at ?? identidade.created_at}
        ativo={identidade.is_active}
        userId={identidade.id}
        podeEditarFoto
        acoes={
          <Link
            href="/vendedor/vendas/registar"
            className="rounded-lg bg-[#D4A017] px-3 py-1.5 text-xs font-medium text-[#111111] transition hover:bg-[#FFD76A]"
          >
            Registar venda
          </Link>
        }
        nota={
          cartoes.posicao && cartoes.equipa
            ? `${cartoes.posicao}.º de ${cartoes.equipa} colaboradores da província este mês`
            : undefined
        }
      />

      {/* ---------- 1. O DINHEIRO, PRIMEIRO ---------- */}
      <PainelFinanceiro
        resumo={resumo}
        vendasValor={vendasValor}
        vendasCount={numero(cartoes.vendas_count)}
        premios={
          premios
            ? {
                quantidade: premios.quantidade,
                nao_vistos: premios.nao_vistos,
                total: premios.total,
              }
            : undefined
        }
      />

      <div className="mb-4">
        <TaxaAoVivo inicial={taxa} />
      </div>

      {produtividade && (
        <div className="mb-4">
          <ProdutividadeCiclo dados={produtividade} />
        </div>
      )}

      {historicoComercial && (
        <div className="mb-4">
          <HistoricoComercialColaborador dados={historicoComercial} />
        </div>
      )}

      {/* O que a gestão pediu. Fica acima dos gráficos: uma tarefa com prazo é
          para hoje, o histórico já esperou até aqui. */}
      <MinhasTarefas tarefas={tarefas} />

      {alertas.length > 0 && (
        <div className="mb-6 space-y-2">
          {alertas.map((a) => (
            <div
              key={a.tipo}
              className={`rounded-lg border px-4 py-2 text-sm ${
                a.tipo === "meta_atingida"
                  ? "border-[#1F4D2E] bg-[#0F2A18] text-[#4ADE80]"
                  : a.tipo === "meta_perto"
                    ? "border-[#4A3F1A] bg-[#2A2410] text-[#FFD76A]"
                    : "border-[#333] bg-[#161616] text-[#A3A3A3]"
              }`}
            >
              {a.texto}
            </div>
          ))}
        </div>
      )}

      {/* ---------- 2. DESEMPENHO: meta, evolução e carteira ---------- */}
      <div className="mb-6 grid gap-4 lg:grid-cols-3">
        <div className="grid gap-4 sm:grid-cols-2 lg:col-span-2">
          <GraficoEvolucao
            titulo="Evolução das vendas"
            meses={series.meses}
            valores={series.vendas.map(numero)}
            formato={(n) => formatCurrency(n)}
          />
          <GraficoEvolucao
            titulo="Evolução das comissões"
            meses={series.meses}
            valores={series.comissoes.map(numero)}
            formato={(n) => formatCurrency(n)}
            cor="#FFD76A"
          />
        </div>
        <ProgressoMeta
          valor={vendasValor}
          meta={numero(cartoes.meta_valor)}
          percentagem={numero(cartoes.meta_pct)}
          origem={cartoes.meta_origem}
        />
      </div>

      <div className="mb-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Cartao
          rotulo="Clientes conquistados"
          valor={String(totalClientes)}
          detalhe={porActivar ? `${porActivar} por activar` : undefined}
        />
        <Cartao rotulo="Vendas realizadas" valor={String(cartoes.vendas_count)} />
        <Cartao rotulo="Volume vendido" valor={formatCurrency(vendasValor)} />
        <Cartao
          rotulo="Clientes ativos"
          valor={String(cartoes.clientes_ativos)}
          detalhe={`${totalClientes} no total`}
        />
      </div>

      {/* Os valores de VENDA (não de comissão), separados dos de cima de
          propósito: um colaborador que via 30.000 Kz de volume achava que tinha
          30.000 Kz para levantar. */}
      {saldo && (
        <section className="mb-6">
          <div className="mb-2 flex items-baseline justify-between">
            <p className="text-[10px] uppercase tracking-[0.18em] text-[#6F6F6F]">
              As suas vendas
            </p>
            <Link
              href="/vendedor/vendas"
              className="text-[11px] text-[#6F6F6F] transition hover:text-[#D4A017]"
            >
              ver histórico
            </Link>
          </div>
          <TresSaldos saldo={saldo} />
        </section>
      )}

      <div className="mb-8 grid gap-4 lg:grid-cols-3">
        <Lista
          titulo="Últimas vendas"
          href="/vendedor/vendas"
          vazio="Ainda não registou vendas."
          itens={historico.vendas.map((v) => ({
            chave: v.id,
            principal: v.reference,
            secundario: dataCurta(v.created_at),
            valor: formatCurrency(numero(v.total_amount)),
            aviso: v.status === "cancelled" ? "cancelada" : undefined,
          }))}
        />
        <Lista
          titulo="Clientes conquistados"
          href="/vendedor/clientes"
          vazio="Ainda não tem clientes associados."
          itens={historico.clientes.map((c, i) => ({
            chave: `${c.full_name}-${i}`,
            principal: c.full_name,
            secundario: dataCurta(c.assigned_at),
            valor: c.is_active ? "ativo" : "inativo",
          }))}
        />
        <Lista
          titulo="Pagamentos de comissões"
          href="/vendedor/levantamentos"
          vazio="Ainda não recebeu comissões."
          itens={historico.pagamentos.map((p) => ({
            chave: p.id,
            principal: formatCurrency(numero(p.amount)),
            secundario: dataCurta(p.paid_at),
            valor: p.method ?? "—",
          }))}
        />
      </div>

      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Acao href="/vendedor/vendas/registar" titulo="Registar venda" descricao="Nova operação" />
        <Acao href="/vendedor/vendas" titulo="Histórico" descricao="Todas as vendas" />
        <Acao
          href="/vendedor/levantamentos"
          titulo="Retirar dinheiro"
          descricao="Comissões e levantamentos"
        />
        <Acao
          href="/vendedor/premios"
          titulo="Bónus & Prémios"
          descricao={
            premios && premios.quantidade > 0
              ? `${premios.quantidade} prémio${premios.quantidade === 1 ? "" : "s"} recebido${premios.quantidade === 1 ? "" : "s"}`
              : "Reconhecimentos da INUKA"
          }
        />
        <Acao href="/vendedor/clientes" titulo="Meus clientes" descricao="Gerir associações" />
        <Acao
          href="/vendedor/parcerias"
          titulo="Parcerias"
          descricao="Empresas e contratos (15%)"
        />
        <Acao href="/vendedor/encomendas" titulo="Encomendas" descricao="Pedidos da carteira" />
        <Acao href="/cliente/conversas" titulo="Mensagens" descricao="Falar com clientes" />
        <Acao href="/vendedor/comunicados" titulo="Feed Inuka" descricao="Avisos da gestão" />
        <Acao href="/vendedor/formacao" titulo="Formação INUKA" descricao="Cursos e progresso" />
        {/* O menu do topo é desenhado no browser (só sabe o papel depois de
            hidratar); este cartão garante que «Perfil» está à vista mal a
            página abre — e leva à secção dos dados, mais abaixo. */}
        <Acao href="/vendedor#perfil" titulo="Perfil" descricao="Dados pessoais e profissionais" />
      </div>

      {/* ---------- 3. Dados pessoais e profissionais (o antigo «perfil») ---------- */}
      {ficha && (
        // `id="perfil"` é o destino do botão «Perfil» do menu: como a tela do
        // perfil foi fundida nesta, o menu leva à secção em vez de abrir outra
        // página. `scroll-mt` compensa o cabeçalho fixo.
        <div id="perfil" className="mt-8 grid scroll-mt-24 gap-4 lg:grid-cols-2">
          <section className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-6">
            <div className="mb-4 flex items-center justify-between gap-3">
              <h2 className="text-sm font-medium text-[#F5F5F5]">Dados pessoais</h2>
              <DadosPessoais
                id={ficha.id}
                whatsapp={ficha.whatsapp}
                address={ficha.address}
                municipio={ficha.municipio}
              />
            </div>

            <dl className="space-y-3 text-sm">
              <Linha rotulo="Nome completo" valor={ficha.full_name} />
              <Linha rotulo="Nº do Bilhete de Identidade" valor={ficha.bi_number} mono />
              <Linha
                rotulo="Data de nascimento"
                valor={ficha.birth_date ? dataCurta(ficha.birth_date) : null}
              />
              <Linha rotulo="Telefone" valor={ficha.phone} />
              <Linha rotulo="WhatsApp" valor={ficha.whatsapp} />
              <Linha rotulo="Endereço" valor={ficha.address} />
              <Linha rotulo="Município" valor={ficha.municipio} />
              <Linha rotulo="Província" valor={ficha.provincia_nome} />
              <Linha rotulo="Email" valor={ficha.email} />
            </dl>

            <p className="mt-4 text-[11px] leading-relaxed text-[#525252]">
              O BI e a morada só são visíveis para si e para a gestão da sua província.
              Para corrigir o BI, fale com o seu gestor.
            </p>
          </section>

          <section className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-6">
            <h2 className="mb-4 text-sm font-medium text-[#F5F5F5]">Dados profissionais</h2>
            <dl className="space-y-3 text-sm">
              <Linha
                rotulo="Data de entrada"
                valor={ficha.hired_at ? dataCurta(ficha.hired_at) : null}
              />
              <Linha rotulo="Função" valor={ficha.job_title} />
              <Linha rotulo="Categoria" valor={ficha.category} />
              <Linha rotulo="Estado" valor={ficha.is_active ? "Ativo" : "Inativo"} />
              <Linha rotulo="Apoio Inuka Business" valor={ficha.manager_name} />
              <Linha rotulo="Província de atuação" valor={ficha.provincia_nome} />
              <Linha rotulo="Delegação" valor={ficha.delegacao_nome} />
              <Linha
                rotulo="Taxa de comissão"
                valor={`${formatarTaxa(taxa.efetiva)} ${
                  taxa.origem === "ciclo"
                    ? "(definida para este ciclo)"
                    : taxa.origem === "ciclo_padrao"
                      ? "(escalão do ciclo)"
                      : taxa.origem === "pessoal"
                        ? "(pessoal)"
                        : taxa.origem === "loja"
                          ? "(venda ao balcão)"
                          : "(da empresa)"
                }`}
              />
              {taxa.ciclo_inicio && taxa.ciclo_fim && (
                <Linha
                  rotulo="Ciclo"
                  valor={`${new Date(taxa.ciclo_inicio).toLocaleDateString("pt-PT")} → ${new Date(taxa.ciclo_fim).toLocaleDateString("pt-PT")}`}
                />
              )}
              <Linha rotulo="Conta criada em" valor={dataCurta(ficha.created_at)} />
            </dl>
          </section>
        </div>
      )}
    </main>
  );
}

function Cartao({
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
    <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-4">
      <p className="mb-1 text-[10px] uppercase tracking-wide text-[#525252]">{rotulo}</p>
      <p className={`text-lg font-medium ${destaque ? "text-[#FFD76A]" : "text-[#D4A017]"}`}>{valor}</p>
      {detalhe && <p className="mt-0.5 text-[11px] text-[#525252]">{detalhe}</p>}
    </div>
  );
}

function Lista({
  titulo,
  href,
  vazio,
  itens,
}: {
  titulo: string;
  href: string;
  vazio: string;
  itens: { chave: string; principal: string; secundario: string; valor: string; aviso?: string }[];
}) {
  return (
    <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-6">
      <div className="mb-4 flex items-baseline justify-between">
        <h2 className="text-sm font-medium text-[#F5F5F5]">{titulo}</h2>
        <Link href={href} className="text-[11px] text-[#6F6F6F] transition hover:text-[#D4A017]">
          ver tudo
        </Link>
      </div>
      {itens.length === 0 ? (
        <p className="text-sm text-[#525252]">{vazio}</p>
      ) : (
        <ul className="space-y-3">
          {itens.map((item) => (
            <li key={item.chave} className="flex items-start justify-between gap-3 text-sm">
              <div className="min-w-0">
                <p className="truncate text-[#F5F5F5]">
                  {item.principal}
                  {item.aviso && (
                    <span className="ml-2 rounded bg-[#2A1010] px-1.5 py-0.5 text-[10px] text-[#F87171]">
                      {item.aviso}
                    </span>
                  )}
                </p>
                <p className="text-[11px] text-[#525252]">{item.secundario}</p>
              </div>
              <span className="shrink-0 text-xs text-[#D4A017]">{item.valor}</span>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

function Acao({ href, titulo, descricao }: { href: string; titulo: string; descricao: string }) {
  return (
    <Link
      href={href}
      className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-5 transition hover:border-[#D4A017]/40"
    >
      <h3 className="mb-1 text-sm font-medium text-[#D4A017]">{titulo}</h3>
      <p className="text-xs text-[#A3A3A3]">{descricao}</p>
    </Link>
  );
}

function Linha({ rotulo, valor, mono }: { rotulo: string; valor: string | null; mono?: boolean }) {
  return (
    <div className="flex items-start justify-between gap-4 border-b border-[#1F1F1F] pb-2 last:border-0">
      <dt className="text-[#6F6F6F]">{rotulo}</dt>
      <dd
        className={`text-right ${valor ? "text-[#E5E5E5]" : "text-[#3F3F3F]"} ${
          mono ? "font-mono text-xs" : ""
        }`}
      >
        {valor || "—"}
      </dd>
    </div>
  );
}
