import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { Playfair_Display } from "next/font/google";
import { lerEcraFestivo } from "@/lib/ecra-festivo-server";
import { getProfile } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";
import "./natal.css";

export const dynamic = "force-dynamic";

/**
 * Ecrã de Natal / manutenção temporária.
 *
 * Não tem ligações, botões, formulários nem pedidos à base de dados: quem
 * abre o site vê só esta página. O bloqueio de todas as rotas (páginas,
 * áreas privadas, APIs, ações de servidor) é feito no proxy
 * (`src/proxy.ts`) enquanto o modo escolhido pelo Gestor Máximo for `natal`.
 *
 * O modo é escolhido pelo Gestor Máximo em `/gerente/perfil` (guardado em
 * `platform_settings`, chave `ecra_festivo`). Fora do modo `natal` esta rota
 * deixa de existir (404).
 */
export const metadata: Metadata = {
  title: "Feliz Natal · INUKA Angola",
  description:
    "A plataforma INUKA Angola está em manutenção. Voltamos em breve. Feliz Natal e um Próspero Ano Novo!",
  robots: { index: false, follow: false },
};

const display = Playfair_Display({
  subsets: ["latin"],
  weight: ["500", "600", "700"],
  style: ["normal", "italic"],
  variable: "--fonte-natal",
  display: "swap",
});

/** Bolas de Natal da árvore: [x, y, raio, tom]. */
const BOLAS: [number, number, number, "vermelha" | "ouro"][] = [
  [120, 82, 4.6, "vermelha"],
  [140, 88, 3.2, "ouro"],
  [130, 104, 3.4, "vermelha"],
  [112, 116, 5.4, "vermelha"],
  [149, 120, 4.4, "ouro"],
  [130, 152, 4.8, "vermelha"],
  [96, 160, 5.8, "ouro"],
  [166, 162, 5.8, "vermelha"],
  [114, 172, 3.4, "ouro"],
  [150, 174, 3.6, "vermelha"],
];

/** Brilhos de quatro pontas à volta da árvore: [x, y, meia-largura, atraso]. */
const BRILHOS: [number, number, number, number][] = [
  [78, 66, 6, 0],
  [186, 88, 5, 0.9],
  [50, 134, 4.5, 1.6],
  [212, 148, 5.5, 0.4],
  [74, 210, 4, 2.1],
  [190, 204, 4.5, 1.2],
];

function brilho(x: number, y: number, s: number) {
  return `M${x} ${y - s}Q${x} ${y} ${x + s} ${y}Q${x} ${y} ${x} ${y + s}Q${x} ${y} ${x - s} ${y}Q${x} ${y} ${x} ${y - s}Z`;
}

export default async function NatalPage() {
  // Só existe enquanto o ecrã de Natal for o escolhido; nos outros modos é
  // 404, como qualquer página que não faz parte do site.
  const { modo } = await lerEcraFestivo();
  if (modo !== "natal") notFound();

  // O rodapé abre o site normal: para o Gestor Máximo (sessão válida) vai
  // direito à página inicial, que ele já vê; para os restantes vai ao login
  // do site normal — depois de entrar como Gestor Máximo segue para «/».
  const dono = ehGestorMaximo(await getProfile());

  return (
    <main className={`${display.variable} natal-pagina`}>
      {/* Céu e neve — puramente decorativos */}
      <div className="natal-brilho" aria-hidden="true" />
      <div className="natal-neve" aria-hidden="true">
        <span className="natal-floco" />
        <span className="natal-floco" />
        <span className="natal-floco" />
      </div>

      {/* Bolas suspensas nos cantos */}
      <svg
        className="natal-enfeite natal-enfeite-esq"
        viewBox="0 0 90 230"
        aria-hidden="true"
        focusable="false"
      >
        <defs>
          <radialGradient id="n-bola-vermelha" cx="35%" cy="30%" r="78%">
            <stop offset="0" stopColor="#ff9aa2" />
            <stop offset="0.42" stopColor="#d7263d" />
            <stop offset="1" stopColor="#7e0c1b" />
          </radialGradient>
          <linearGradient id="n-tampa" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" stopColor="#ffe9a8" />
            <stop offset="1" stopColor="#c8901a" />
          </linearGradient>
        </defs>
        <line x1="45" y1="0" x2="45" y2="96" stroke="#f5c95a" strokeWidth="1.4" opacity="0.65" />
        <circle cx="45" cy="94" r="5" fill="none" stroke="#f7cf63" strokeWidth="2.2" />
        <rect x="37" y="98" width="16" height="11" rx="2.5" fill="url(#n-tampa)" />
        <circle cx="45" cy="148" r="40" fill="url(#n-bola-vermelha)" />
        <circle cx="45" cy="148" r="40" fill="none" stroke="rgba(255,255,255,0.18)" strokeWidth="1.5" />
        <path d="M12 137q33 12 66 0" fill="none" stroke="rgba(255,225,150,0.6)" strokeWidth="2.2" />
        <ellipse
          cx="30"
          cy="131"
          rx="10"
          ry="15"
          fill="rgba(255,255,255,0.32)"
          transform="rotate(-28 30 131)"
        />
      </svg>
      <svg
        className="natal-enfeite natal-enfeite-dir"
        viewBox="0 0 90 230"
        aria-hidden="true"
        focusable="false"
      >
        <defs>
          <radialGradient id="n-bola-ouro-canto" cx="35%" cy="30%" r="78%">
            <stop offset="0" stopColor="#fff6d5" />
            <stop offset="0.45" stopColor="#edb92e" />
            <stop offset="1" stopColor="#8f6208" />
          </radialGradient>
          <linearGradient id="n-tampa-2" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0" stopColor="#fff4cc" />
            <stop offset="1" stopColor="#b8860b" />
          </linearGradient>
        </defs>
        <line x1="45" y1="0" x2="45" y2="96" stroke="#f5c95a" strokeWidth="1.4" opacity="0.65" />
        <circle cx="45" cy="94" r="5" fill="none" stroke="#f7cf63" strokeWidth="2.2" />
        <rect x="37" y="98" width="16" height="11" rx="2.5" fill="url(#n-tampa-2)" />
        <circle cx="45" cy="148" r="40" fill="url(#n-bola-ouro-canto)" />
        <circle cx="45" cy="148" r="40" fill="none" stroke="rgba(255,255,255,0.22)" strokeWidth="1.5" />
        <path d="M12 137q33 12 66 0" fill="none" stroke="rgba(126,12,27,0.55)" strokeWidth="2.2" />
        <ellipse
          cx="30"
          cy="131"
          rx="10"
          ry="15"
          fill="rgba(255,255,255,0.4)"
          transform="rotate(-28 30 131)"
        />
      </svg>

      <div className="natal-conteudo">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          className="natal-marca"
          src="/brand/inuka-angola-logo.png"
          alt="INUKA Angola — Sempre com você"
          width={1200}
          height={223}
        />

        {/* Árvore de Natal dourada, desenhada em SVG */}
        <div className="natal-arvore" aria-hidden="true">
          <svg viewBox="0 0 260 300" focusable="false">
            <defs>
              <linearGradient id="n-ouro" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0" stopColor="#fff4cc" />
                <stop offset="0.35" stopColor="#f7cf63" />
                <stop offset="0.72" stopColor="#d9a21b" />
                <stop offset="1" stopColor="#9c6e0c" />
              </linearGradient>
              <linearGradient id="n-estrela" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0" stopColor="#fffbe6" />
                <stop offset="0.5" stopColor="#ffd75e" />
                <stop offset="1" stopColor="#e0a81c" />
              </linearGradient>
              <radialGradient id="n-halo" cx="50%" cy="50%" r="50%">
                <stop offset="0" stopColor="#ffe08a" stopOpacity="0.55" />
                <stop offset="0.55" stopColor="#f5c95a" stopOpacity="0.18" />
                <stop offset="1" stopColor="#f5c95a" stopOpacity="0" />
              </radialGradient>
              <radialGradient id="n-vermelha" cx="35%" cy="30%" r="78%">
                <stop offset="0" stopColor="#ff9aa2" />
                <stop offset="0.42" stopColor="#d7263d" />
                <stop offset="1" stopColor="#7e0c1b" />
              </radialGradient>
              <radialGradient id="n-ouro-bola" cx="35%" cy="30%" r="78%">
                <stop offset="0" stopColor="#fff6d5" />
                <stop offset="0.45" stopColor="#edb92e" />
                <stop offset="1" stopColor="#8f6208" />
              </radialGradient>
              <filter id="n-sombra" x="-50%" y="-200%" width="200%" height="500%">
                <feGaussianBlur stdDeviation="6" />
              </filter>
            </defs>

            {/* Halo da estrela */}
            <circle className="natal-halo" cx="130" cy="34" r="46" fill="url(#n-halo)" />

            {/* Sombra no chão */}
            <ellipse cx="130" cy="214" rx="52" ry="5" fill="#000" opacity="0.5" filter="url(#n-sombra)" />

            {/* Tronco */}
            <path d="M119 184h22v18q0 7-7 7h-8q-7 0-7-7z" fill="#8a5f0c" />

            {/* Copa: três camadas de fita dourada, de baixo para cima */}
            <path
              d="M130 126c-14 22-40 44-70 60 26-10 114-10 140 0-30-16-56-38-70-60Z"
              fill="url(#n-ouro)"
              stroke="rgba(255,244,204,0.45)"
              strokeWidth="1.2"
              strokeLinejoin="round"
            />
            <path
              d="M130 92c-10 18-30 36-52 50 20-8 84-8 104 0-22-14-42-32-52-50Z"
              fill="url(#n-ouro)"
              stroke="rgba(255,244,204,0.5)"
              strokeWidth="1.2"
              strokeLinejoin="round"
            />
            <path
              d="M130 58C124 72 112 86 98 98c14-6 50-6 64 0-14-12-26-26-32-40Z"
              fill="url(#n-ouro)"
              stroke="rgba(255,244,204,0.55)"
              strokeWidth="1.2"
              strokeLinejoin="round"
            />

            {/* Estrela no topo */}
            <path
              d="M130 14 135.06 27.04 149.02 27.82 138.18 36.66 141.76 50.18 130 42.6 118.24 50.18 121.82 36.66 110.98 27.82 124.94 27.04Z"
              fill="url(#n-estrela)"
              stroke="rgba(255,251,230,0.75)"
              strokeWidth="1"
              strokeLinejoin="round"
            />

            {/* Bolas */}
            {BOLAS.map(([x, y, r, tom]) => (
              <g key={`${x}-${y}`}>
                <circle
                  cx={x}
                  cy={y}
                  r={r}
                  fill={tom === "vermelha" ? "url(#n-vermelha)" : "url(#n-ouro-bola)"}
                />
                <circle cx={x - r * 0.3} cy={y - r * 0.32} r={r * 0.24} fill="rgba(255,255,255,0.78)" />
              </g>
            ))}

            {/* Brilhos cintilantes */}
            {BRILHOS.map(([x, y, s, atraso]) => (
              <path
                key={`${x}-${y}`}
                className="natal-cintilar"
                d={brilho(x, y, s)}
                fill="#fff3c4"
                style={{ animationDelay: `${atraso}s` }}
              />
            ))}
          </svg>
        </div>

        <p className="natal-epoca">Natal 2026</p>
        <h1 className="natal-titulo">
          Feliz <em>Natal</em>
        </h1>
        <p className="natal-desejo">
          Que esta quadra encha o seu lar de paz, saúde e alegria — e que o novo ano chegue cheio
          de prosperidade para si e para todos os que ama.
        </p>

        <div className="natal-separador" aria-hidden="true">
          <span />
          <svg viewBox="0 0 24 24" fill="currentColor" focusable="false">
            <path d="M12 1.8l2.6 6.9 7.4.4-5.8 4.6 1.9 7.2L12 16.7 5.9 20.9l1.9-7.2L2 9.1l7.4-.4z" />
          </svg>
          <span />
        </div>

        <section className="natal-aviso" aria-labelledby="aviso-manutencao">
          <p className="natal-selo" id="aviso-manutencao">
            <span className="natal-pulso" aria-hidden="true" />
            Estamos em manutenção
          </p>
          <p className="natal-aviso-texto">
            A plataforma INUKA Angola está temporariamente indisponível enquanto preparamos
            novidades para si. Voltamos em breve.
          </p>
          <p className="natal-aviso-nota">
            Obrigado pela sua compreensão e paciência. Até já!
          </p>
        </section>

        <p className="natal-rodape">
          <Link
            href={dono ? "/" : "/login?redirect=/"}
            title={
              dono
                ? "Pré-visualizar o site normal (Gestor Máximo)"
                : "Abrir o site INUKA Angola — iniciar sessão"
            }
          >
            © 2026 INUKA Angola · Sempre com você
          </Link>
        </p>
      </div>
    </main>
  );
}
