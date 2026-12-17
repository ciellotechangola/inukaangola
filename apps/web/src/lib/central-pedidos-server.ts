import { createClientServer } from "./supabase-server";
import type {
  AmbitoCentral,
  Central,
  LinhaProduto,
  PedidoProduto,
  SolicitacaoColaborador,
  SolicitacaoRevendedor,
  TipoCentral,
  TotaisCentral,
} from "./central-pedidos";

/**
 * VAI BUSCAR OS QUATRO TIPOS DE PEDIDO — do lado do servidor, com a sessão do
 * gerente, para o RLS decidir o que ele pode ver.
 *
 * Quem vê o quê **não** é decidido aqui: as políticas já o fazem
 * (`can_see_province` nas candidaturas de revendedor e nos pedidos de grosso;
 * `is_manager` nas candidaturas de colaborador; o proprietário vê tudo).
 * Repetir o filtro em código só criava o risco de esconder linhas que a base
 * já tinha deixado passar — e «não perder solicitações» é uma regra.
 *
 * DUAS COISAS QUE MUDARAM (0051) — e que explicam o zero que aparecia:
 *
 *  1. **Os números deixam de ser `length` da lista.** As listas têm um limite
 *     (`LIMITE`); os totais vêm de `central_resumo()`, que conta na base com o
 *     RLS de quem pergunta. Com 200 encomendas, a central mostra 200 e a lista
 *     as 60 mais recentes.
 *
 *  2. **Uma falha de leitura deixa de parecer uma lista vazia.** Antes, um
 *     `select` que rebentava (coluna em falta, embed ambíguo) dava `data: null`
 *     e a categoria ficava a zero com um aviso discreto. Agora a categoria vai
 *     em `falhas` e a página diz «não foi possível ler», que é diferente de
 *     «não há».
 *
 * As encomendas são lidas com `select("*")`: assim uma base que ainda não
 * tenha a 0050 (`tipo_conta`) ou a 0049 (`financial_status`) continua a
 * mostrar as encomendas, em vez de as esconder por causa de uma coluna que
 * ainda não existe.
 */

const LIMITE = 60;

type Linha = Record<string, unknown>;

function texto(valor: unknown): string | null {
  return typeof valor === "string" && valor.trim() ? valor : null;
}

function numero(valor: unknown): number {
  const n = Number(valor);
  return Number.isFinite(n) ? n : 0;
}

function inteiro(valor: unknown): number {
  const n = Math.trunc(numero(valor));
  return n > 0 ? n : 0;
}

/** `profiles.id` é o mesmo id de `auth.users` — junta-se por id, nunca por embed. */
async function nomesDe(
  supabase: Awaited<ReturnType<typeof createClientServer>>,
  ids: (string | null)[]
): Promise<Map<string, string>> {
  const lista = [...new Set(ids.filter((id): id is string => Boolean(id)))];
  const nomes = new Map<string, string>();
  if (lista.length === 0) return nomes;

  const { data } = await supabase.from("profiles").select("id, full_name").in("id", lista);
  for (const p of (data ?? []) as Linha[]) {
    nomes.set(String(p.id), String(p.full_name ?? ""));
  }
  return nomes;
}

function embed(valor: unknown): Linha | null {
  if (Array.isArray(valor)) return (valor[0] as Linha) ?? null;
  return (valor as Linha) ?? null;
}

/** Contagem exacta de uma tabela com o RLS da sessão (plano B da 0051). */
async function contarExacto(
  supabase: Awaited<ReturnType<typeof createClientServer>>,
  tabela: string,
  filtros: [string, string][] = []
): Promise<number | null> {
  let q = supabase.from(tabela).select("*", { count: "exact", head: true });
  for (const [coluna, valor] of filtros) q = q.eq(coluna, valor);
  const { count, error } = await q;
  if (error) return null;
  return count ?? 0;
}

export async function carregarCentral(): Promise<Central> {
  const supabase = await createClientServer();
  const avisos: string[] = [];
  const falhas: TipoCentral[] = [];

  const {
    data: { user },
  } = await supabase.auth.getUser();
  const eu = user?.id ?? null;

  // ------------------------------------------------ 0. RESUMO E ÂMBITO (0051)
  // Uma chamada dá os totais exactos e o âmbito. Se a 0051 ainda não estiver
  // aplicada, cai-se para contagens `head` — que também são exactas — e o
  // âmbito fica por descobrir (a página não inventa um).
  let ambito: AmbitoCentral | null = null;
  let totais: TotaisCentral | null = null;

  const resumo = await supabase.rpc("central_resumo");
  if (!resumo.error && resumo.data) {
    const r = resumo.data as Record<string, unknown>;
    const bruto = (r.ambito ?? {}) as Record<string, unknown>;
    ambito = {
      papel: String(bruto.papel ?? "—"),
      gestor: Boolean(bruto.gestor),
      nacional: Boolean(bruto.nacional),
      provincia_id: texto(bruto.provincia_id),
      provincia: texto(bruto.provincia),
      rotulo: String(bruto.rotulo ?? "—"),
    };
    const cat = (chave: string) => {
      const c = (r[chave] ?? {}) as Record<string, unknown>;
      return { total: inteiro(c.total), pendentes: inteiro(c.pendentes) };
    };
    totais = {
      produtos: {
        ...cat("produtos"),
        site: inteiro(((r.produtos ?? {}) as Linha).site),
        grosso: inteiro(((r.produtos ?? {}) as Linha).grosso),
      },
      mensagens: cat("mensagens"),
      revendedores: cat("revendedores"),
      colaboradores: cat("colaboradores"),
      exatos: true,
    };
  } else {
    // Sem 0051: contagens directas. São exactas na mesma; o que falta é o
    // âmbito e a contagem de conversas por responder (calculada mais abaixo).
    const [site, grosso, rev, revPend, colab, colabPend] = await Promise.all([
      contarExacto(supabase, "orders"),
      contarExacto(supabase, "revendedor_pedidos"),
      contarExacto(supabase, "revendedor_candidaturas"),
      contarExacto(supabase, "revendedor_candidaturas", [["status", "novo"]]),
      contarExacto(supabase, "reseller_applications"),
      contarExacto(supabase, "reseller_applications", [["status", "novo"]]),
    ]);
    const encomendasPend = await contarExacto(supabase, "orders", [["status", "pending"]]);
    const grossoPend = await contarExacto(supabase, "revendedor_pedidos", [["status", "novo"]]);

    totais = {
      produtos: {
        total: (site ?? 0) + (grosso ?? 0),
        pendentes: (encomendasPend ?? 0) + (grossoPend ?? 0),
        site: site ?? 0,
        grosso: grosso ?? 0,
      },
      mensagens: { total: 0, pendentes: 0 },
      revendedores: { total: rev ?? 0, pendentes: revPend ?? 0 },
      colaboradores: { total: colab ?? 0, pendentes: colabPend ?? 0 },
      exatos: false,
    };
    if (resumo.error && resumo.error.code !== "PGRST202") {
      avisos.push(`Resumo da central: ${resumo.error.message}`);
    }
  }

  // ---------------------------------------------------------- 1. PRODUTOS
  const produtos: PedidoProduto[] = [];

  // `select("*")` de propósito: uma coluna em falta (0050 numa base por
  // migrar) esconderia a encomenda inteira. Assim mostra-se o que existe.
  //
  // A província leva a relação explícita: `orders` tem **duas** chaves para
  // `provincias` (`provincia_id` e `delivery_provincia_id`), e sem o nome da
  // chave o PostgREST responde 300 «mais do que uma relação». Foi um destes
  // que fez a lista aparecer a zero sem aviso — agora o erro aparece como
  // erro, mas o certo é não o provocar.
  const encomendasRes = await supabase
    .from("orders")
    .select(
      "*, itens:order_items(quantity, unit_price, product:products(name)), provincia:provincias!orders_provincia_id_fkey(nome)"
    )
    .order("created_at", { ascending: false })
    .limit(LIMITE);

  const grossoRes = await supabase
    .from("revendedor_pedidos")
    .select(
      "*, revendedor:revendedores(nome, telefone), provincia:provincias(nome), itens:revendedor_pedido_itens(nome_produto, quantidade, preco_unitario)"
    )
    .order("created_at", { ascending: false })
    .limit(LIMITE);

  if (encomendasRes.error) {
    avisos.push(`Encomendas: ${encomendasRes.error.message}`);
    falhas.push("produtos");
  }
  if (grossoRes.error) {
    avisos.push(`Pedidos de grosso: ${grossoRes.error.message}`);
    falhas.push("produtos");
  }

  const encomendas = (encomendasRes.data ?? []) as unknown as Linha[];
  const grosso = (grossoRes.data ?? []) as unknown as Linha[];

  // Nomes dos clientes das encomendas (customer_id → auth.users → profiles).
  const nomesClientes = await nomesDe(
    supabase,
    encomendas.map((o) => texto(o.customer_id))
  );

  // Histórico das encomendas: uma consulta para todas, não uma por pedido.
  const idsEncomendas = encomendas.map((o) => String(o.id));
  const historicoPorEncomenda = new Map<string, PedidoProduto["historico"]>();
  if (idsEncomendas.length > 0) {
    const { data: hist, error: erroHist } = await supabase
      .from("order_status_history")
      .select("order_id, status, changed_by, notes, created_at")
      .in("order_id", idsEncomendas)
      .order("created_at", { ascending: true });

    if (erroHist) avisos.push(`Histórico: ${erroHist.message}`);

    const linhas = (hist ?? []) as unknown as Linha[];
    const nomesAutores = await nomesDe(
      supabase,
      linhas.map((h) => texto(h.changed_by))
    );

    for (const h of linhas) {
      const id = String(h.order_id);
      const lista = historicoPorEncomenda.get(id) ?? [];
      lista.push({
        em: String(h.created_at),
        estado: String(h.status),
        por: nomesAutores.get(String(h.changed_by)) ?? null,
        nota: texto(h.notes),
      });
      historicoPorEncomenda.set(id, lista);
    }
  }

  for (const o of encomendas) {
    const itens = ((o.itens ?? []) as Linha[]).map<LinhaProduto>((i) => ({
      nome: texto(embed(i.product)?.name) ?? "Produto",
      quantidade: numero(i.quantity),
      preco: numero(i.unit_price),
    }));
    const id = String(o.id);
    produtos.push({
      origem: "site",
      id,
      referencia: String(o.reference ?? ""),
      estado: String(o.status ?? "pending"),
      valor: numero(o.total_amount),
      unidades: itens.reduce((s, i) => s + i.quantidade, 0) || null,
      criadoEm: String(o.created_at),
      cliente: nomesClientes.get(String(o.customer_id)) ?? "Cliente",
      telefone: texto(o.contact_phone),
      provincia: texto(embed(o.provincia)?.nome),
      mensagem: texto(o.notes),
      resposta: null,
      itens,
      historico: historicoPorEncomenda.get(id) ?? [],
      tipoConta: o.tipo_conta === "revendedor" ? "revendedor" : "cliente",
      rastreio: texto(o.tracking_code),
      financeiro: texto(o.financial_status),
      politicaPagamento: texto(o.payment_policy),
      modalidade:
        o.delivery_method === "delivery"
          ? "delivery"
          : o.delivery_method === "pickup"
            ? "pickup"
            : null,
      taxaPorDefinir: o.delivery_fee_pendente === true,
      totalPorConfirmar: o.total_confirmacao_pendente === true,
    });
  }

  // Pedidos de grosso: quem respondeu (respondido_por → profiles).
  const nomesGrosso = await nomesDe(
    supabase,
    grosso.map((p) => texto(p.respondido_por))
  );

  for (const p of grosso) {
    const itens = ((p.itens ?? []) as Linha[]).map<LinhaProduto>((i) => ({
      nome: texto(i.nome_produto) ?? "Produto",
      quantidade: numero(i.quantidade),
      preco: numero(i.preco_unitario),
    }));
    const rev = embed(p.revendedor);
    const historico: PedidoProduto["historico"] = [
      { em: String(p.created_at), estado: "novo", por: null, nota: texto(p.mensagem) },
    ];
    if (p.respondido_at) {
      historico.push({
        em: String(p.respondido_at),
        estado: String(p.status),
        por: nomesGrosso.get(String(p.respondido_por)) ?? null,
        nota: texto(p.resposta),
      });
    }

    produtos.push({
      origem: "grosso",
      id: String(p.id),
      referencia: String(p.numero ?? ""),
      estado: String(p.status ?? "novo"),
      valor: numero(p.valor_estimado),
      unidades: numero(p.total_unidades) || null,
      criadoEm: String(p.created_at),
      cliente: texto(rev?.nome) ?? "Revendedor",
      telefone: texto(rev?.telefone),
      provincia: texto(embed(p.provincia)?.nome),
      mensagem: texto(p.mensagem),
      resposta: texto(p.resposta),
      itens,
      historico,
      tipoConta: "revendedor",
      rastreio: null,
      financeiro: null,
      politicaPagamento: null,
      modalidade: null,
      taxaPorDefinir: false,
      totalPorConfirmar: false,
    });
  }

  produtos.sort((a, b) => b.criadoEm.localeCompare(a.criadoEm));

  // --------------------------------------------------------- 2. MENSAGENS
  // «Pedido de mensagem» = conversa em que eu estou e cuja última mensagem é
  // de outra pessoa, depois da última vez que a li. É o que está à minha
  // espera — uma conversa que eu respondi por último não é um pedido.
  const mensagens: Central["mensagens"] = [];

  if (eu) {
    const { data: minhas, error: erroMinhas } = await supabase
      .from("conversation_members")
      .select("conversation_id, last_read_at")
      .eq("user_id", eu);

    if (erroMinhas) {
      avisos.push(`Conversas: ${erroMinhas.message}`);
      falhas.push("mensagens");
    }

    const participacoes = (minhas ?? []) as unknown as Linha[];
    const lidoEm = new Map<string, string | null>();
    for (const m of participacoes) {
      lidoEm.set(String(m.conversation_id), texto(m.last_read_at));
    }

    const idsConversas = [...lidoEm.keys()];
    if (idsConversas.length > 0) {
      const { data: conversasRaw, error: erroConversas } = await supabase
        .from("conversations")
        .select("id, type, title, members:conversation_members(user_id)")
        .in("id", idsConversas)
        .limit(80);

      if (erroConversas) {
        avisos.push(`Conversas: ${erroConversas.message}`);
        falhas.push("mensagens");
      }

      const conversas = (conversasRaw ?? []) as unknown as Linha[];

      // As últimas mensagens de todas as conversas de uma vez: ordenadas do
      // mais recente para o mais antigo, a primeira de cada id é a última.
      const { data: msgsRaw, error: erroMsgs } = await supabase
        .from("messages")
        .select("id, conversation_id, sender_id, content, created_at")
        .in("conversation_id", idsConversas)
        .order("created_at", { ascending: false })
        .limit(400);

      if (erroMsgs) avisos.push(`Mensagens: ${erroMsgs.message}`);

      const msgs = (msgsRaw ?? []) as unknown as Linha[];

      const ultimaPorConversa = new Map<string, Linha>();
      for (const m of msgs) {
        const id = String(m.conversation_id);
        if (!ultimaPorConversa.has(id)) ultimaPorConversa.set(id, m);
      }

      // Autores das últimas mensagens e nomes dos membros.
      const idsAutores = [...new Set(msgs.map((m) => String(m.sender_id)))];
      const idsMembros = [
        ...new Set(conversas.flatMap((c) => ((c.members ?? []) as Linha[]).map((m) => String(m.user_id)))),
      ];
      const nomes = await nomesDe(supabase, [...idsAutores, ...idsMembros]);

      const { data: perfisPapeis } = await supabase
        .from("profiles")
        .select("id, role")
        .in("id", idsAutores.length > 0 ? idsAutores : ["00000000-0000-0000-0000-000000000000"]);
      const papelPorId = new Map<string, string>();
      for (const p of (perfisPapeis ?? []) as Linha[]) {
        papelPorId.set(String(p.id), String(p.role));
      }

      for (const c of conversas) {
        const id = String(c.id);
        const ultima = ultimaPorConversa.get(id);
        if (!ultima) continue;
        if (String(ultima.sender_id) === eu) continue; // já respondi

        const desde = lidoEm.get(id);
        const depoisDeLer =
          !desde || new Date(String(ultima.created_at)) > new Date(desde);
        if (!depoisDeLer) continue; // já li e não respondi: não é pedido novo

        const naoLidas = msgs.filter(
          (m) =>
            String(m.conversation_id) === id &&
            String(m.sender_id) !== eu &&
            (!desde || new Date(String(m.created_at)) > new Date(desde))
        ).length;

        const outros = ((c.members ?? []) as Linha[])
          .map((m) => String(m.user_id))
          .filter((uid) => uid !== eu)
          .map((uid) => nomes.get(uid) ?? "")
          .filter(Boolean);

        mensagens.push({
          id,
          titulo: texto(c.title) ?? (outros.join(", ") || "Conversa"),
          de: nomes.get(String(ultima.sender_id)) ?? "—",
          papel: papelPorId.get(String(ultima.sender_id)) ?? null,
          ultima: String(ultima.content ?? ""),
          quando: String(ultima.created_at),
          naoLidas,
        });
      }

      mensagens.sort((a, b) => b.quando.localeCompare(a.quando));
    }

    // Sem 0051, o total de mensagens é o que a lista conseguiu montar.
    if (!totais.exatos) {
      totais.mensagens = { total: mensagens.length, pendentes: mensagens.length };
    }
  }

  // -------------------------------------------- 3. CANDIDATURAS REVENDEDOR
  const revendedores: SolicitacaoRevendedor[] = [];

  const revRes = await supabase
    .from("revendedor_candidaturas")
    .select(
      "id, tipo, nome, telefone, email, nif, mensagem, status, resposta, created_at, handled_at, handled_by, provincia:provincias(nome)"
    )
    .order("created_at", { ascending: false })
    .limit(LIMITE);

  if (revRes.error) {
    avisos.push(`Candidaturas de revendedor: ${revRes.error.message}`);
    falhas.push("revendedores");
  }

  const candidaturasRev = (revRes.data ?? []) as unknown as Linha[];
  const nomesGestoresRev = await nomesDe(
    supabase,
    candidaturasRev.map((c) => texto(c.handled_by))
  );

  for (const c of candidaturasRev) {
    revendedores.push({
      id: String(c.id),
      tipo: c.tipo === "empresa" ? "empresa" : "pessoa",
      nome: String(c.nome ?? ""),
      telefone: String(c.telefone ?? ""),
      email: texto(c.email),
      nif: texto(c.nif),
      provincia: texto(embed(c.provincia)?.nome),
      mensagem: texto(c.mensagem),
      estado: String(c.status ?? "novo"),
      resposta: texto(c.resposta),
      criadoEm: String(c.created_at),
      tratadoEm: texto(c.handled_at),
      tratadoPor: nomesGestoresRev.get(String(c.handled_by)) ?? null,
    });
  }

  // ------------------------------------------- 4. CANDIDATURAS COLABORADOR
  const colaboradores: SolicitacaoColaborador[] = [];

  const colabRes = await supabase
    .from("reseller_applications")
    .select(
      "id, full_name, phone, message, source, status, created_at, handled_at, handled_by, provincia:provincias(nome)"
    )
    .order("created_at", { ascending: false })
    .limit(LIMITE);

  if (colabRes.error) {
    avisos.push(`Candidaturas de colaborador: ${colabRes.error.message}`);
    falhas.push("colaboradores");
  }

  const candidaturasColab = (colabRes.data ?? []) as unknown as Linha[];
  const nomesGestoresColab = await nomesDe(
    supabase,
    candidaturasColab.map((c) => texto(c.handled_by))
  );

  for (const c of candidaturasColab) {
    colaboradores.push({
      id: String(c.id),
      nome: String(c.full_name ?? ""),
      telefone: String(c.phone ?? ""),
      provincia: texto(embed(c.provincia)?.nome),
      mensagem: texto(c.message),
      origem: texto(c.source),
      estado: String(c.status ?? "novo"),
      criadoEm: String(c.created_at),
      tratadoEm: texto(c.handled_at),
      tratadoPor: nomesGestoresColab.get(String(c.handled_by)) ?? null,
    });
  }

  return {
    produtos,
    mensagens,
    revendedores,
    colaboradores,
    totais,
    ambito,
    limite: LIMITE,
    falhas: [...new Set(falhas)],
    avisos,
  };
}
