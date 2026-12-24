import { NextResponse, type NextRequest } from "next/server";
import { createServerClient } from "@supabase/ssr";
import { MANUTENCAO_NATAL, MANUTENCAO_NATAL_ATIVA } from "./lib/manutencao-natal";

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
 * Ecrã de Natal / manutenção temporária (`src/lib/manutencao-natal.ts`).
 *
 * Enquanto a manutenção estiver activa, TUDO passa por aqui antes de qualquer
 * verificação de sessão: nenhuma página abre, nenhuma API responde, nenhuma
 * escrita (formulário, ação de servidor, checkout) é executada — para
 * visitantes, clientes, colaboradores, gestores e dono, sem exceção.
 *
 *  - Páginas: reescrita interna para `/natal` (o URL não muda) com estado
 *    HTTP 503 e `Retry-After`, para motores de busca e monitorização saberem
 *    que é temporário. O HTML nunca é guardado em cache.
 *  - APIs e pedidos de escrita: 503 em JSON, sem tocar na base de dados.
 *  - Recursos estáticos (logo, fontes, imagens) seguem pelo matcher do
 *    proxy e continuam a carregar, senão o próprio ecrã ficava sem arte.
 */
function respostaDeManutencao(request: NextRequest): NextResponse {
  const { pathname } = request.nextUrl;

  // O próprio ecrã de Natal passa (e é a única coisa que passa).
  if (pathname === MANUTENCAO_NATAL.rota || pathname.startsWith(`${MANUTENCAO_NATAL.rota}/`)) {
    return NextResponse.next();
  }

  // APIs, formulários e ações de servidor: recusa imediata, sem sessão nem base.
  if (pathname.startsWith("/api/") || (request.method !== "GET" && request.method !== "HEAD")) {
    return NextResponse.json(
      {
        erro: "manutencao",
        mensagem: "A plataforma INUKA Angola está em manutenção. Voltamos em breve. Feliz Natal!",
      },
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

  // Qualquer página (pública ou privada): mostra o ecrã de Natal no mesmo URL.
  const url = request.nextUrl.clone();
  url.pathname = MANUTENCAO_NATAL.rota;
  return NextResponse.rewrite(url, {
    status: 503,
    headers: {
      "Cache-Control": "no-store, max-age=0",
      "Retry-After": "3600",
      "X-Robots-Tag": "noindex, nofollow",
    },
  });
}

export default async function proxy(request: NextRequest) {
  const { pathname } = request.nextUrl;

  // Manutenção de Natal: porta fechada antes de qualquer outra coisa.
  if (MANUTENCAO_NATAL_ATIVA) {
    return respostaDeManutencao(request);
  }

  // As rotas de API fazem a sua própria validação de autenticação.
  // Redireccioná-las para /login devolveria HTML a um cliente que espera JSON.
  if (pathname.startsWith("/api/")) {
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

    const role = profile?.role || "customer";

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
