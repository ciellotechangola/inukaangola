import { NextResponse, type NextRequest } from "next/server";
import { createServerClient } from "@supabase/ssr";
import {
  COOKIE_ECRA_FESTIVO,
  ehRotaFestiva,
  modoDoCookie,
  rotaDoModo,
  type ModoFestivo,
} from "./lib/ecra-festivo";
import { lerEcraFestivo, lerModoFestivoProxy } from "./lib/ecra-festivo-server";
import { ehGestorMaximo } from "./lib/permissoes";
import { COOKIE_SIMULACAO, lerSimulacaoDoValor } from "./lib/simulacao";

const PUBLIC_ROUTES = [
  "/",
  "/catalogo",
  "/produto",
  "/carrinho",
  "/promocoes",
  // Feed Clientes: promoções e testemunhos, aberto a quem não tem conta. Está
  // no menu a seguir ao catálogo e é a primeira coisa que um visitante vindo
  // de um link vê — pedir sessão aqui era fechar a porta à entrada.
  "/feed",
  "/login",
  "/registo",
  "/sobre",
  "/contactos",
  "/privacidade",
  // Candidatura a colaborador: quem chega aqui pode nem ter conta — é o
  // formulário que a própria pessoa preenche antes de trabalhar na INUKA.
  "/colaborador",
  // Candidatura a revendedor (grosso): mesma lógica, outra porta.
  "/revendedor",
  // Área de download: quem quer a aplicação ainda não é cliente. Pedir sessão
  // aqui era o mesmo que fechar a porta a quem chega pela primeira vez.
  "/download",
];

/**
 * O proxy precisa do Supabase em **todos** os pedidos que não sejam de API, para
 * saber se há sessão. Sem estas duas variáveis o `createServerClient` atira
 * "Your project's URL and Key are required to create a Supabase client!", que
 * não diz qual delas falta nem onde a pôr — e o sintoma no browser é só
 * "Internal Server Error" em todas as páginas.
 *
 * O `!` que aqui estava dizia ao TypeScript para confiar que o valor existia.
 * Não existia, e o erro aparecia três camadas abaixo. Passamos a verificar.
 */
const URL_SUPABASE = process.env.NEXT_PUBLIC_SUPABASE_URL;
const CHAVE_SUPABASE = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;

function exigirConfiguracao() {
  const emFalta = [
    URL_SUPABASE ? null : "NEXT_PUBLIC_SUPABASE_URL",
    CHAVE_SUPABASE ? null : "NEXT_PUBLIC_SUPABASE_ANON_KEY",
  ].filter(Boolean);

  if (emFalta.length === 0) return;

  throw new Error(
    `[INUKA] Variáveis de ambiente em falta: ${emFalta.join(", ")}.\n\n` +
      "O proxy (middleware) lê-as em cada pedido e sem elas nenhuma página abre.\n\n" +
      "No Vercel: Settings → Environment Variables → adicionar com âmbito " +
      "Production. Depois é OBRIGATÓRIO fazer Redeploy: o Next substitui " +
      "NEXT_PUBLIC_* pelo valor no momento do build, por isso criar a variável " +
      "sem refazer o deployment não altera o que está a correr.\n\n" +
      "A chave anon está em Supabase → Project Settings → API.",
  );
}

/**
 * Ecrã festivo (Natal 2026 / Ano Novo 2027) — `src/lib/ecra-festivo.ts`.
 *
 * O modo vive em `platform_settings` (chave `ecra_festivo`) e é escolhido pelo
 * Gestor Máximo no perfil dele (`/gerente/perfil`):
 *   `natal` · `ano_novo` → o site fica fechado e mostra o ecrã escolhido;
 *   `desativado`         → o site fica aberto, com todas as funcionalidades.
 *
 * Enquanto há ecrã:
 *  - visitantes, clientes, colaboradores e gestores provinciais não passam:
 *    qualquer página é reescrita para o ecrã (o URL não muda) com HTTP 503,
 *    `Retry-After` e sem cache; APIs e escritas levam 503 em JSON.
 *  - o **Gestor Máximo** (dono, +244 930 800 698) passa: é ele que abre o
 *    site, entra no perfil e desliga o ecrã. Também passa `/login`, para se
 *    autenticar enquanto o site está fechado.
 *  - os ecrãs (`/natal`, `/ano-novo`) e os estáticos (logo, fontes) passam.
 */
function mensagemDoModo(modo: ModoFestivo): string {
  const festa = modo === "ano_novo" ? "Feliz Ano Novo 2027!" : "Feliz Natal!";
  return `A plataforma INUKA Angola está em manutenção. Voltamos em breve. ${festa}`;
}

function respostaJsonDeManutencao(modo: ModoFestivo): NextResponse {
  return NextResponse.json(
    { erro: "manutencao", mensagem: mensagemDoModo(modo) },
    {
      status: 503,
      headers: {
        "Retry-After": "3600",
        "Cache-Control": "no-store",
        "X-Robots-Tag": "noindex, nofollow",
      },
    }
  );
}

function reescreverParaEcra(request: NextRequest, modo: ModoFestivo): NextResponse {
  const rota = rotaDoModo(modo);
  if (!rota) return NextResponse.next({ request });
  const url = request.nextUrl.clone();
  url.pathname = rota;
  return NextResponse.rewrite(url, {
    status: 503,
    headers: {
      "Cache-Control": "no-store, max-age=0",
      "Retry-After": "3600",
      "X-Robots-Tag": "noindex, nofollow",
    },
  });
}

/**
 * O pedido traz sessão do Gestor Máximo?
 *
 * Cliente Supabase só de leitura (não renova cookies nem escreve resposta):
 * serve apenas para saber quem é. Qualquer falha conta como «não é o dono» —
 * na dúvida, a porta fica fechada.
 */
async function perfilDoPedido(
  request: NextRequest
): Promise<{ role: string; phone: string | null } | null> {
  if (!URL_SUPABASE || !CHAVE_SUPABASE) return null;
  try {
    const supabase = createServerClient(URL_SUPABASE, CHAVE_SUPABASE, {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll() {
          // Leitura apenas.
        },
      },
    });
    const {
      data: { user },
    } = await supabase.auth.getUser();
    if (!user) return null;
    const { data: perfil } = await supabase
      .from("profiles")
      .select("role, phone")
      .eq("id", user.id)
      .single();
    const p = perfil as { role?: string; phone?: string | null } | null;
    return p?.role ? { role: p.role, phone: p.phone ?? null } : null;
  } catch {
    return null;
  }
}

async function pedidoDoGestorMaximo(request: NextRequest): Promise<boolean> {
  const perfil = await perfilDoPedido(request);
  return !!perfil && perfil.role === "manager" && ehGestorMaximo({ role: "manager", phone: perfil.phone });
}

export default async function proxy(request: NextRequest) {
  const { pathname } = request.nextUrl;

  // Ecrã festivo: porta fechada antes de qualquer outra coisa.
  //
  // O cookie `inuka_ecra_festivo` (escrito no momento em que o Gestor Máximo
  // clica numa opção do perfil) manda sobre a cache: assim a transição é
  // imediata no browser dele, mesmo que este pedido caia numa instância que
  // ainda não leu a base. SÓ é aceite com sessão de Gestor Máximo validada no
  // servidor — um visitante que escreva o cookie à mão não contorna o ecrã.
  // Para os restantes visitantes vale sempre a base (≤ 1 s de cache).
  let ehGestor: boolean | null = null;
  const gestorMaximo = async () => {
    if (ehGestor === null) ehGestor = await pedidoDoGestorMaximo(request);
    return ehGestor;
  };
  const cookieModo = modoDoCookie(request.cookies.get(COOKIE_ECRA_FESTIVO)?.value);
  const modoCookie = cookieModo && (await gestorMaximo()) ? cookieModo : null;
  const modoFestivo = modoCookie ?? (await lerModoFestivoProxy());
  if (modoFestivo !== "desativado" && !ehRotaFestiva(pathname)) {
    const ehLeitura = request.method === "GET" || request.method === "HEAD";
    const ehApi = pathname.startsWith("/api/");
    // O login passa para o dono poder autenticar-se com o site fechado.
    const ehLogin = !ehApi && ehLeitura && pathname === "/login";
    // A recolha de visitas passa sempre: o bloqueio público dos ecrãs festivos
    // não pode impedir contar as visitas ao próprio ecrã. Esta rota só aceita
    // POST e só escreve uma visita anónima — não devolve dados nem abre nada.
    const ehRegistoVisita =
      pathname === "/api/estatisticas/visita" && request.method === "POST";

    if (!ehLogin && !ehRegistoVisita && !(await gestorMaximo())) {
      if (ehApi || !ehLeitura) return respostaJsonDeManutencao(modoFestivo);
      return reescreverParaEcra(request, modoFestivo);
    }
  }

  // Os ecrãs festivos são públicos e não pedem sessão.
  if (ehRotaFestiva(pathname)) {
    // Aqui lê-se a base sem cache: abrir `/natal` ou `/ano-novo` logo depois
    // de escolher a opção tem de mostrar o ecrã certo (ou 404, se desligado),
    // e não o que uma instância antiga ainda tinha em memória.
    const modoReal = modoCookie ?? (await lerEcraFestivo(modoFestivo)).modo;
    // Com o ecrã desligado as rotas deixam de existir: 404.
    if (modoReal === "desativado") {
      const inexistente = request.nextUrl.clone();
      inexistente.pathname = "/ecra-inexistente";
      return NextResponse.rewrite(inexistente, { status: 404 });
    }
    const rotaAtiva = rotaDoModo(modoReal)!;
    if (pathname === rotaAtiva || pathname.startsWith(`${rotaAtiva}/`)) {
      return NextResponse.next();
    }
    // Pediu o outro ecrã: mostra o que está ativo (o site está fechado de
    // qualquer forma, e o URL /natal ou /ano-novo não abre nada diferente).
    const ativo = request.nextUrl.clone();
    ativo.pathname = rotaAtiva;
    return NextResponse.rewrite(ativo);
  }

  // Simulação de perfis: o cookie só vale para sessões reais de gestor. Um
  // cookie forjado por outro perfil é ignorado (e limpo mais abaixo).
  const simulacao = lerSimulacaoDoValor(request.cookies.get(COOKIE_SIMULACAO)?.value);

  // As rotas de API fazem a sua própria validação de autenticação.
  // Redireccioná-las para /login devolveria HTML a um cliente que espera JSON.
  if (pathname.startsWith("/api/")) {
    // Em modo de simulação nenhuma escrita chega às rotas de API: mensagens,
    // comprovativos, candidaturas, visitas e restantes operações ficam
    // bloqueadas (a rota /api/simulacao é a única que pode escrever o cookie).
    const escrita = request.method !== "GET" && request.method !== "HEAD";
    if (simulacao && escrita && pathname !== "/api/simulacao") {
      const perfil = await perfilDoPedido(request);
      if (perfil?.role === "manager") {
        return NextResponse.json(
          {
            erro: "simulacao",
            mensagem:
              "Modo de simulação de perfil: esta operação é fictícia e não é enviada para a base de dados.",
          },
          { status: 403, headers: { "Cache-Control": "no-store" } }
        );
      }
    }
    return NextResponse.next({ request });
  }

  exigirConfiguracao();

  const response = NextResponse.next({ request });

  const supabase = createServerClient(
    URL_SUPABASE!,
    CHAVE_SUPABASE!,
    {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(({ name, value, options }) => {
            request.cookies.set(name, value);
            response.cookies.set(name, value, options);
          });
        },
      },
    }
  );

  const {
    data: { user },
  } = await supabase.auth.getUser();

  const isPublic = PUBLIC_ROUTES.some((route) => pathname === route || pathname.startsWith(`${route}/`));

  if (!user && !isPublic) {
    const redirect = new URL("/login", request.url);
    redirect.searchParams.set("redirect", pathname);
    return NextResponse.redirect(redirect);
  }

  if (user) {
    const { data: profile } = await supabase
      .from("profiles")
      .select("role")
      .eq("id", user.id)
      .single();

    const roleReal = profile?.role || "customer";
    // Simulação: só um gestor autêntico pode vestir outro papel. A partir
    // daqui — guardas de área, destino e menu — vale o papel simulado.
    const emSimulacao = !!simulacao && roleReal === "manager";
    const role = emSimulacao ? simulacao!.papel : roleReal;
    if (simulacao && !emSimulacao) {
      // Cookie antigo de outra conta: limpa-se para não bloquear nada.
      response.cookies.set(COOKIE_SIMULACAO, "", { path: "/", maxAge: 0 });
    }

    // Cada perfil tem a sua área. Em vez de mandar toda a gente para a home
    // (o que parece um erro), encaminhamos para o painel que lhe pertence.
    const AREA: Record<string, string> = {
      customer: "/cliente",
      seller: "/vendedor",
      store_seller: "/loja",
      reseller: "/revenda",
      manager: "/gerente",
    };
    const destino = AREA[role] ?? "/";

    if (pathname.startsWith("/cliente") && role !== "customer" && role !== "manager") {
      return NextResponse.redirect(new URL(destino, request.url));
    }
    // A revenda é de quem compra ao grosso. Nem cliente, nem colaborador, nem
    // loja entram aqui — são negócios diferentes.
    if (pathname.startsWith("/revenda") && role !== "reseller" && role !== "manager") {
      return NextResponse.redirect(new URL(destino, request.url));
    }
    if (pathname.startsWith("/vendedor") && role !== "seller" && role !== "manager") {
      // O Feed Inuka é de **toda** a equipa: o vendedor de loja também lê os
      // comunicados da administração. O resto da área /vendedor (carteira,
      // comissões, levantamentos) continua a ser só do colaborador de vendas.
      const soFeed = role === "store_seller" && pathname.startsWith("/vendedor/comunicados");
      if (!soFeed) return NextResponse.redirect(new URL(destino, request.url));
    }
    // A loja é de quem conta stock e vende ao balcão. O colaborador de vendas
    // tem a área dele (/vendedor) e não entra aqui.
    if (pathname.startsWith("/loja") && role !== "store_seller" && role !== "manager") {
      return NextResponse.redirect(new URL(destino, request.url));
    }
    if (pathname.startsWith("/gerente") && role !== "manager") {
      return NextResponse.redirect(new URL(destino, request.url));
    }
    // O estúdio é ferramenta de gestão: colaboradores e clientes não entram.
    if (pathname.startsWith("/designer") && role !== "manager") {
      return NextResponse.redirect(new URL(destino, request.url));
    }
  }

  return response;
}

export const config = {
  // Ficheiros de metadados servidos de /public, fora do alcance do proxy.
  //
  // O `manifest.json` é lido pelo Safari e pelo Chrome para saber o nome, os
  // ícones, o `display` e o `start_url` da aplicação instalada. Passando pelo
  // proxy era redireccionado para /login (307), o telefone ficava sem manifesto
  // e o ícone no ecrã principal abria sem sessão — apanhando o portão de acesso
  // do alojamento (403). As imagens já estavam excluídas pela extensão; estes
  // ficheiros não têm extensão de imagem, por isso ficam nomeados à mão.
  //
  // `apk` entrou pela mesma razão, com uma diferença que importa: um APK não
  // tem sessão nenhuma para apresentar. O `/downloads/inuka-angola.apk` estava
  // a responder 307 para /login, e quem clicasse em «Descarregar» recebia a
  // página de entrada em vez da aplicação.
  matcher: [
    "/((?!_next/static|_next/image|favicon.ico|manifest.json|manifest.webmanifest|robots.txt|sitemap.xml|.*\\.(?:svg|png|jpg|jpeg|gif|webp|ico|woff2|apk|ipa|zip|pdf)$).*)",
  ],
};
