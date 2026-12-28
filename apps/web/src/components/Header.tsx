"use client";

import Image from "next/image";
import Link from "next/link";
import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { Menu, X, ShoppingBag, User, LogOut, MessageSquare, ClipboardList, ChevronDown } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { ehGestorMaximo } from "@/lib/permissoes";
import { COOKIE_SIMULACAO, aplicarSimulacao, lerSimulacaoNoBrowser } from "@/lib/simulacao";
import { limparDadosSimulados } from "@/lib/simulacao-store";
import { useCart } from "@/components/cart-context";
import { useNotificacoes } from "@/lib/notificacoes";
import type { Profile, Provincia } from "@/types";

/**
 * O número pequeno por cima do ícone.
 *
 * `99+` porque um contador de quatro dígitos rebenta a pastilha — e o número
 * exacto acima de cem não muda a decisão de ninguém.
 */
function Contador({ valor, pequeno = false }: { valor: number; pequeno?: boolean }) {
  if (valor <= 0) return null;
  return (
    <span
      className={`absolute flex items-center justify-center rounded-full bg-[#D4A017] font-semibold text-[#111111] ${
        pequeno
          ? "right-1 top-1 h-4 min-w-4 px-1 text-[10px]"
          : "-right-2 -top-2 h-5 min-w-5 px-1 text-[11px]"
      }`}
    >
      {valor > 99 ? "99+" : valor}
    </span>
  );
}

export default function Header() {
  const router = useRouter();
  const [profile, setProfile] = useState<Profile | null>(null);
  const [provincia, setProvincia] = useState<Provincia | null>(null);
  const [loading, setLoading] = useState(true);
  const [mobileOpen, setMobileOpen] = useState(false);
  const [maisAberto, setMaisAberto] = useState(false);
  const { count, ready } = useCart();
  // Contadores vivos (0036). Só depois de haver sessão: sem perfil a RPC
  // devolveria zeros e o cabeçalho ficava a bater na base sem motivo.
  const { contadores } = useNotificacoes(Boolean(profile));

  useEffect(() => {
    const supabase = createClientBrowser();
    supabase.auth.getUser().then(({ data: { user } }) => {
      if (!user) {
        setLoading(false);
        return;
      }
      // A província vem embutida: `profiles.provincia_id` tem chave estrangeira
      // para `provincias`, por isso o PostgREST consegue resolver o embutido.
      supabase
        .from("profiles")
        .select("*, provincia:provincias(nome, codigo, delegacao_nome)")
        .eq("id", user.id)
        .single()
        .then(({ data }) => {
          const linha = data as (Profile & { provincia: Provincia | null }) | null;
          if (linha) {
            const { provincia: prov, ...resto } = linha;
            // Simulação de perfis: o gestor real vê o menu e o nome do perfil
            // simulado (o servidor já faz o mesmo em `getProfile`).
            const sim = lerSimulacaoNoBrowser();
            const perfil = resto as Profile;
            setProfile(sim && perfil.role === "manager" ? aplicarSimulacao(perfil, sim) : perfil);
            setProvincia(prov ?? null);
          }
          setLoading(false);
        });
    });

    const { data: sub } = supabase.auth.onAuthStateChange(() => {
      router.refresh();
    });
    return () => sub.subscription.unsubscribe();
  }, [router]);

  async function handleSignOut() {
    const supabase = createClientBrowser();
    await supabase.auth.signOut();
    // Terminar sessão encerra também qualquer simulação em curso.
    if (typeof document !== "undefined") {
      document.cookie = `${COOKIE_SIMULACAO}=; path=/; max-age=0; samesite=lax`;
    }
    limparDadosSimulados();
    setProfile(null);
    setProvincia(null);
    router.push("/");
    router.refresh();
  }

  // Os dois destinos com contador. A gestão tem uma central de mensagens com
  // filtros; os restantes usam o mensageiro comum.
  const conversasHref = profile?.role === "manager" ? "/gerente/conversas" : "/conversas";
  const pedidosHref =
    profile?.role === "manager"
      ? "/gerente/pedidos"
      : profile?.role === "reseller"
        ? "/revenda/pedidos"
        : profile?.role === "customer"
          ? "/cliente/encomendas"
          : null;

  // `desde` adia a ligação para ecrãs largos: com a logo larga («INUKA ANGOLA
  // — SEMPRE COM VOCÊ») e as áreas novas (conteúdos e formação) o menu não
  // cabe numa linha em ecrãs pequenos. A barra nunca parte um link em duas
  // linhas: os menos usados só aparecem a partir do tamanho onde cabem.
  type Desde = "md" | "lg" | "xl";
  // `secundario` não vai para a barra: vive no menu «Mais», ao lado. Assim a
  // barra fica sempre numa linha só, sem partir links nem esconder páginas.
  const navLinks: { href: string; label: string; desde?: Desde; secundario?: boolean }[] = [
    // O catálogo público é a montra a preço de cliente final. O revendedor não
    // o vê no menu: o catálogo dele é o de grosso, com os preços de aquisição,
    // e dois catálogos lado a lado só deixavam a dúvida de qual é o dele.
    // A página continua pública — sai do menu, não do site.
    ...(profile?.role === "reseller" ? [] : [{ href: "/catalogo", label: "Catálogo" }]),
    // Feed Clientes logo a seguir ao catálogo, e para todos: é a montra viva
    // da marca — promoções e testemunhos — e abre **sem sessão**. Quem chega
    // de um link não pode ter de criar conta para ver o que a INUKA oferece.
    //
    // O revendedor é a excepção: ele já tem o Feed Inuka no menu, e dois feeds
    // lado a lado só deixavam a dúvida de qual é o dele. A página continua
    // pública — sai do menu, não do site.
    ...(profile?.role === "reseller"
      ? []
      : [{ href: "/feed", label: "Feed Clientes" }]),
    // Descarregar fica junto ao catálogo: é a segunda coisa que um visitante
    // procura depois de ver os produtos — ter a app no telemóvel.
    { href: "/download", label: "Descarregar", secundario: true },
    // Pedidos fica logo a seguir ao catálogo: é a página que o cliente e a
    // gestão abrem todos os dias. Cada perfil vê a que lhe compete — o cliente
    // os seus, o gestor os de toda a operação.
    ...(profile?.role === "customer"
      ? [
          { href: "/cliente/encomendas", label: "Pedidos" },
          // Compras = o que um colaborador registou em nome deste número,
          // incluindo antes de a conta existir.
          { href: "/cliente/compras", label: "Compras" },
          // «Perfil» é a área de cliente inteira numa tela: identidade,
          // referência, colaborador e atalhos. O botão com o nome também leva lá.
          { href: "/cliente", label: "Perfil" },
        ]
      : []),
    // O estúdio de design é ferramenta de gestão: não aparece ao cliente nem
    // ao colaborador.
    ...(profile?.role === "manager"
      ? [
          // «Pedidos» é a central: encomendas, mensagens e as duas
          // candidaturas num sítio só. As páginas antigas continuam a existir
          // para quem vai directo a elas.
          { href: "/gerente/pedidos", label: "Pedidos" },
          { href: "/designer", label: "Designer", desde: "lg" as const },
          { href: "/gerente/conteudos", label: "Conteúdos", desde: "lg" as const },
          // O mesmo feed que a equipa lê, com a lista de quem reagiu em cada
          // publicação. Fica depois de «Conteúdos» (que é o estúdio) e só em
          // ecrãs largos: o menu da gestão já vai longo.
          { href: "/vendedor/comunicados", label: "Feed Inuka", secundario: true },
          { href: "/gerente/formacao", label: "Formação", desde: "xl" as const },
          // Prémios da equipa: atribuir e acompanhar. Fica junto da formação
          // (é o outro lado do mesmo assunto: desenvolver pessoas) e só em
          // ecrãs largos, porque o menu da gestão já vai longo.
          { href: "/gerente/premios", label: "Prémios", secundario: true },
          { href: "/gerente/perfis", label: "Perfis", desde: "xl" as const },
          // A aba exclusive do proprietário. Um gestor provincial não a vê
          // nem sabe que existe; escrever o URL não lhe dá dados (0047).
          ...(ehGestorMaximo(profile)
            ? [
                { href: "/gerente/estatisticas", label: "Estatísticas e visitas", secundario: true },
                { href: "/gerente/gestores", label: "Gestores", secundario: true },
                { href: "/gerente/pagamentos", label: "Pagamentos", secundario: true },
              ]
            : []),
          // O perfil do gestor: dados dele e, para o Gestor Máximo, o controlo
          // do ecrã de Natal / Ano Novo do site.
          { href: "/gerente/perfil", label: "Perfil", secundario: true },
        ]
      : []),
    ...(profile?.role === "seller"
      ? [
          // «Perfil» abre a Área de Colaborador já na secção dos dados. A tela
          // separada deixou de existir (era a mesma identidade, os mesmos
          // indicadores e a mesma referência), mas o colaborador continua a
          // precisar de chegar lá num clique.
          { href: "/vendedor#perfil", label: "Perfil" },
          // Os prémios são uma conquista pessoal: têm de estar no menu, não
          // escondidos dentro do painel. É o que faz alguém voltar à app num
          // mês em que ainda não vendeu.
          { href: "/vendedor/premios", label: "Prémios" },
          { href: "/vendedor/comunicados", label: "Feed Inuka" },
          { href: "/vendedor/formacao", label: "Formação" },
        ]
      : []),
    // A loja tem o seu próprio menu: stock e balcão são o dia-a-dia.
    ...(profile?.role === "store_seller"
      ? [
          { href: "/loja", label: "Loja" },
          { href: "/loja/stock", label: "Stock" },
          { href: "/loja/vendas", label: "Vendas" },
          { href: "/loja/encomendas", label: "Encomendas" },
          // O vendedor de loja é equipa: lê os comunicados como os colegas.
          { href: "/vendedor/comunicados", label: "Feed Inuka" },
        ]
      : []),
    // O revendedor tem o seu próprio menu: catálogo de grosso e pedidos.
    // O catálogo vem primeiro — é o único catálogo que ele tem, e é lá que o
    // dia de trabalho começa.
    ...(profile?.role === "reseller"
      ? [
          { href: "/revenda/catalogo", label: "Catálogo de grosso" },
          { href: "/revenda", label: "Revenda" },
          // 0050: encomendas reais (checkout, pagamento e rastreio) usam o
          // mesmo ecrã do cliente. As cotações antigas continuam em «Pedidos».
          { href: "/revenda/encomendas", label: "Encomendas" },
          { href: "/revenda/pedidos", label: "Cotações" },
          // O revendedor lê o mesmo Feed Inuka da equipa (0030). Publicar
          // continua a ser só da gestão.
          { href: "/revenda/comunicados", label: "Feed Inuka" },
          { href: "/revenda/perfil", label: "Perfil" },
        ]
      : []),
    // O colaborador vê a referência no cartão de identidade da Área de
    // Colaborador — uma vez, e com o botão de copiar. A aba «Referência» fica
    // para clientes e gestão, que não têm esse cartão.
    ...(profile && profile.role !== "seller" ? [{ href: "/referencia", label: "Referência", secundario: true }] : []),
    ...(profile ? [{ href: conversasHref, label: "Mensagens" }] : []),
    { href: "/sobre", label: "Sobre", secundario: true },
    // «Ser colaborador» e «Ser revendedor» são as portas de quem ainda não
    // trabalha com a INUKA: uma por comissão, outra por margem. Quem já é da
    // casa não precisa delas — e não as vê.
    ...(profile?.role === "seller" ||
    profile?.role === "store_seller" ||
    profile?.role === "manager" ||
    profile?.role === "reseller"
      ? []
      : [
          { href: "/colaborador", label: "Ser colaborador", desde: "md" as const },
          { href: "/revendedor", label: "Ser revendedor", desde: "lg" as const },
        ]),
    { href: "/contactos", label: "Contactos", secundario: true },
  ];

  // Classes de visibilidade por tamanho de ecrã. Sem `desde`, o link aparece
  // sempre que a barra aparece (md+).
  const desdeClasse: Record<Desde, string> = {
    md: "inline-flex",
    lg: "hidden lg:inline-flex",
    xl: "hidden xl:inline-flex",
  };

  const linksBarra = navLinks.filter((l) => !l.secundario);
  const linksMais = navLinks.filter((l) => l.secundario);

  const dashboardLink = profile
    ? profile.role === "manager"
      ? "/gerente"
      : profile.role === "store_seller"
        ? "/loja"
        : profile.role === "seller"
          ? "/vendedor"
          : profile.role === "reseller"
            ? // O revendedor aterra no catálogo de grosso — a primeira página
              // da plataforma para ele. O painel (/revenda) fica no menu, não
              // é a porta de entrada.
              "/revenda/catalogo"
            : "/cliente"
    : "/login";

  // O carrinho é de cliente final: preço de loja, uma unidade, entrega. O
  // revendedor compra por grosso noutro sítio (o carrinho do catálogo), por
  // isso o ícone não lhe aparece — dois carrinhos davam dois totais.
  const temCarrinho = profile?.role !== "reseller";

  /**
   * Que contador pertence a cada link do menu.
   *
   * Só dois links têm número — «Mensagens» e «Pedidos». O resto devolve zero e
   * a pastilha nem chega a nascer.
   */
  function contadorDe(href: string): number {
    if (href === conversasHref) return contadores.mensagens;
    if (pedidosHref && href === pedidosHref) return contadores.pedidos;
    return 0;
  }

  return (
    <header className="sticky top-0 z-50 border-b border-[#262626] bg-[#111111]/95 backdrop-blur">
      <div className="mx-auto flex h-16 max-w-7xl items-center gap-2 px-3 sm:gap-3 sm:px-4">
        <Link href="/catalogo" className="flex shrink-0 items-center" aria-label="INUKA Angola — Catálogo">
          <Image
            src="/brand/inuka-angola-logo.png"
            alt="INUKA Angola — Sempre com você"
            width={1200}
            height={223}
            className="h-6 w-auto object-contain min-[360px]:h-7 xl:h-9"
            priority
          />
        </Link>

        {/* min-w-0 + overflow-x-auto: em ecrãs onde a barra não cabe, o menu
            desliza na horizontal em vez de partir os links em duas linhas. */}
        <nav className="hidden min-w-0 flex-1 items-center justify-center gap-2.5 overflow-x-auto md:flex lg:gap-3 xl:gap-4 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden">
          {linksBarra.map((link) => {
            const n = contadorDe(link.href);
            return (
              <Link
                key={link.href}
                href={link.href}
                className={`shrink-0 items-center gap-1.5 whitespace-nowrap text-[13px] font-medium text-[#A3A3A3] transition hover:text-[#D4A017] ${
                  link.desde ? desdeClasse[link.desde] : "inline-flex"
                }`}
              >
                {link.label}
                {n > 0 && (
                  <span className="rounded-full bg-[#D4A017] px-1.5 py-0.5 text-[10px] font-semibold leading-none text-[#111111]">
                    {n > 99 ? "99+" : n}
                  </span>
                )}
              </Link>
            );
          })}
        </nav>

        {/* «Mais»: os links secundários (Sobre, Contactos, Descarregar, etc.)
            vivem aqui para a barra ficar sempre numa linha só. Fica fora do
            <nav> de propósito — o overflow-x-auto do nav cortaria o menu. */}
        {linksMais.length > 0 && (
          <div className="relative hidden shrink-0 items-center self-stretch md:flex">
            <button
              type="button"
              onClick={() => setMaisAberto((v) => !v)}
              aria-expanded={maisAberto}
              aria-haspopup="menu"
              className="inline-flex items-center gap-1 whitespace-nowrap text-[13px] font-medium text-[#A3A3A3] transition hover:text-[#D4A017]"
            >
              Mais
              <ChevronDown
                className={`h-3.5 w-3.5 transition-transform ${maisAberto ? "rotate-180" : ""}`}
              />
            </button>
            {maisAberto && (
              <>
                {/* Camada invisível: um clique fora fecha o menu. */}
                <button
                  type="button"
                  aria-hidden
                  tabIndex={-1}
                  onClick={() => setMaisAberto(false)}
                  className="fixed inset-0 z-40 cursor-default"
                />
                <div
                  role="menu"
                  className="absolute right-0 top-full z-50 mt-1 w-56 rounded-xl border border-[#262626] bg-[#151515] p-1.5 shadow-2xl"
                >
                  {linksMais.map((link) => {
                    const n = contadorDe(link.href);
                    return (
                      <Link
                        key={link.href}
                        href={link.href}
                        role="menuitem"
                        onClick={() => setMaisAberto(false)}
                        className="flex items-center justify-between gap-2 whitespace-nowrap rounded-lg px-3 py-2 text-sm text-[#D4D4D4] transition hover:bg-[#1F1F1F] hover:text-[#D4A017]"
                      >
                        {link.label}
                        {n > 0 && (
                          <span className="rounded-full bg-[#D4A017] px-1.5 py-0.5 text-[10px] font-semibold leading-none text-[#111111]">
                            {n > 99 ? "99+" : n}
                          </span>
                        )}
                      </Link>
                    );
                  })}
                </div>
              </>
            )}
          </div>
        )}

        <div className="hidden shrink-0 items-center gap-4 md:flex">
          {/* Mensagens e pedidos com contador, ao lado do carrinho: são os dois
              números que mudam sozinhos enquanto a pessoa navega. */}
          {profile && (
            <Link
              href={conversasHref}
              className="relative text-[#A3A3A3] transition hover:text-[#D4A017]"
              aria-label={
                contadores.mensagens > 0
                  ? `Mensagens, ${contadores.mensagens} por ler`
                  : "Mensagens"
              }
            >
              <MessageSquare className="h-5 w-5" />
              <Contador valor={contadores.mensagens} />
            </Link>
          )}
          {profile && pedidosHref && (
            <Link
              href={pedidosHref}
              className="relative text-[#A3A3A3] transition hover:text-[#D4A017]"
              aria-label={
                contadores.pedidos > 0
                  ? `Pedidos, ${contadores.pedidos} novidades`
                  : "Pedidos"
              }
            >
              <ClipboardList className="h-5 w-5" />
              <Contador valor={contadores.pedidos} />
            </Link>
          )}
          {temCarrinho && (
            <Link
              href="/carrinho"
              className="relative text-[#A3A3A3] transition hover:text-[#D4A017]"
              aria-label="Carrinho"
            >
              <ShoppingBag className="h-5 w-5" />
              {ready && count > 0 && (
                <span className="absolute -right-2 -top-2 flex h-5 min-w-5 items-center justify-center rounded-full bg-[#D4A017] px-1 text-[11px] font-semibold text-[#111111]">
                  {count}
                </span>
              )}
            </Link>
          )}

          {profile ? (
            <div className="flex items-center gap-3">
              <Link
                href={dashboardLink}
                className="inline-flex max-w-[150px] items-center gap-2 whitespace-nowrap rounded-lg border border-[#404040] px-4 py-2 text-sm font-medium text-[#F5F5F5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
              >
                <User className="h-4 w-4 shrink-0" />
                <span className="truncate">{profile.full_name.split(" ")[0]}</span>
              </Link>
              <button
                onClick={handleSignOut}
                className="text-[#A3A3A3] transition hover:text-[#DC2626]"
                aria-label="Terminar sessão"
              >
                <LogOut className="h-4 w-4" />
              </button>
            </div>
          ) : (
            <Link
              href="/login"
              className="inline-flex items-center gap-2 rounded-lg bg-[#D4A017] px-4 py-2 text-sm font-semibold text-[#111111] transition hover:bg-[#FFD76A]"
            >
              <User className="h-4 w-4" />
              {loading ? "..." : "Iniciar sessão"}
            </Link>
          )}
        </div>

        <div className="flex items-center gap-0.5 min-[360px]:gap-1 md:hidden">
          {/* No telemóvel o contador tem de estar à vista: é lá que a pessoa
              está quando chega a resposta. Em ecrãs de 320 px os ícones
              encolhem para 36 px para o cabeçalho continuar numa linha só. */}
          {profile && (
            <Link
              href={conversasHref}
              className="relative flex h-9 w-9 items-center justify-center text-[#A3A3A3] transition hover:text-[#D4A017] min-[360px]:h-10 min-[360px]:w-10"
              aria-label={
                contadores.mensagens > 0
                  ? `Mensagens, ${contadores.mensagens} por ler`
                  : "Mensagens"
              }
            >
              <MessageSquare className="h-5 w-5" />
              <Contador valor={contadores.mensagens} pequeno />
            </Link>
          )}
          {profile && pedidosHref && (
            <Link
              href={pedidosHref}
              className="relative flex h-9 w-9 items-center justify-center text-[#A3A3A3] transition hover:text-[#D4A017] min-[360px]:h-10 min-[360px]:w-10"
              aria-label={
                contadores.pedidos > 0
                  ? `Pedidos, ${contadores.pedidos} novidades`
                  : "Pedidos"
              }
            >
              <ClipboardList className="h-5 w-5" />
              <Contador valor={contadores.pedidos} pequeno />
            </Link>
          )}
          {/* No telemóvel o carrinho fica sempre à vista: é o que mais se usa.
              Para o revendedor não há carrinho de cliente — ele leva o pedido
              de grosso no próprio catálogo. */}
          {temCarrinho && (
            <Link
              href="/carrinho"
              className="relative flex h-9 w-9 items-center justify-center text-[#A3A3A3] transition hover:text-[#D4A017] min-[360px]:h-10 min-[360px]:w-10"
              aria-label={ready && count > 0 ? `Carrinho, ${count} artigos` : "Carrinho"}
            >
              <ShoppingBag className="h-5 w-5" />
              {ready && count > 0 && (
                <span className="absolute right-0.5 top-0.5 flex h-4 min-w-4 items-center justify-center rounded-full bg-[#D4A017] px-1 text-[10px] font-semibold text-[#111111] min-[360px]:right-1 min-[360px]:top-1">
                  {count}
                </span>
              )}
            </Link>
          )}

          <button
            className="flex h-9 w-9 items-center justify-center text-[#F5F5F5] min-[360px]:h-10 min-[360px]:w-10"
            onClick={() => setMobileOpen(!mobileOpen)}
            aria-label={mobileOpen ? "Fechar menu" : "Abrir menu"}
            aria-expanded={mobileOpen}
          >
            {mobileOpen ? <X className="h-6 w-6" /> : <Menu className="h-6 w-6" />}
          </button>
        </div>
      </div>

      {/* Identidade provincial: marca + província + colaborador + delegação.
          Só aparece depois de iniciar sessão. */}
      {profile && (
        <div className="border-t border-[#1C1C1C] bg-[#0D0D0D]">
          <div className="mx-auto flex max-w-7xl flex-wrap items-center gap-x-2 gap-y-1 px-4 py-1.5 text-[11px] uppercase tracking-[0.12em]">
            <span className="text-[#D4A017]">INUKA Angola</span>
            <span className="text-[#333]">·</span>
            <span className="text-[#E5E5E5]">{provincia?.nome ?? "Nacional"}</span>
            {/* No telemóvel a barra fica só com o essencial: três linhas de
                texto empurravam o conteúdo para baixo. */}
            <span className="hidden text-[#333] sm:inline">·</span>
            <span className="hidden text-[#8A8A8A] sm:inline">
              {provincia?.delegacao_nome ?? "Administração nacional"}
            </span>
            <span className="hidden text-[#333] sm:inline">·</span>
            <span className="hidden text-[#8A8A8A] sm:inline">{profile.full_name}</span>
            {/* A referência não se repete aqui: o colaborador vê-a no cartão da
                Área de Colaborador e os restantes na aba «Referência». Um
                código em cada canto deixava de ser um código de referência. */}
          </div>
        </div>
      )}

      {mobileOpen && (
        <div className="max-h-[calc(100dvh-4rem)] overflow-y-auto overscroll-contain border-t border-[#262626] bg-[#1A1A1A] px-4 py-4 md:hidden">
          <nav className="flex flex-col gap-4">
            {navLinks.map((link) => {
              const n = contadorDe(link.href);
              return (
                <Link
                  key={link.href}
                  href={link.href}
                  className="flex items-center gap-2 text-[#A3A3A3] transition hover:text-[#D4A017]"
                  onClick={() => setMobileOpen(false)}
                >
                  {link.label}
                  {n > 0 && (
                    <span className="rounded-full bg-[#D4A017] px-1.5 py-0.5 text-[10px] font-semibold leading-none text-[#111111]">
                      {n > 99 ? "99+" : n}
                    </span>
                  )}
                </Link>
              );
            })}
            {temCarrinho && (
              <Link
                href="/carrinho"
                className="text-[#A3A3A3] transition hover:text-[#D4A017]"
                onClick={() => setMobileOpen(false)}
              >
                Carrinho {ready && count > 0 ? `(${count})` : ""}
              </Link>
            )}
            <Link
              href={dashboardLink}
              className="inline-flex items-center gap-2 rounded-lg bg-[#D4A017] px-4 py-2.5 font-semibold text-[#111111]"
              onClick={() => setMobileOpen(false)}
            >
              <User className="h-4 w-4" />
              {profile ? "A minha conta" : "Iniciar sessão"}
            </Link>
            {profile && (
              <button onClick={handleSignOut} className="text-left text-[#DC2626]">
                Terminar sessão
              </button>
            )}
          </nav>
        </div>
      )}
    </header>
  );
}
