import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { Playfair_Display } from "next/font/google";
import { lerEcraFestivo } from "@/lib/ecra-festivo-server";
import { getProfile } from "@/lib/auth";
import { ehGestorMaximo } from "@/lib/permissoes";
import "./ano-novo.css";

export const dynamic = "force-dynamic";

/**
 * Ecrã de Ano Novo 2027 / manutenção temporária.
 *
 * Não tem ligações para dentro do site, botões, formulários nem pedidos à
 * base de dados: quem abre o site vê só esta página. O bloqueio de todas as
 * rotas é feito no proxy (`src/proxy.ts`) enquanto o modo for `ano_novo`.
 *
 * O modo é escolhido pelo Gestor Máximo em `/gerente/perfil` (guardado em
 * `platform_settings`, chave `ecra_festivo`). Fora do modo `ano_novo` esta
 * rota deixa de existir (404).
 */
export const metadata: Metadata = {
  title: "Feliz Ano Novo 2027 · INUKA Angola",
  description:
    "A plataforma INUKA Angola está em manutenção. Voltamos em breve. Feliz Ano Novo 2027!",
  robots: { index: false, follow: false },
};

const display = Playfair_Display({
  subsets: ["latin"],
  weight: ["500", "600", "700"],
  style: ["normal", "italic"],
  variable: "--fonte-ano",
  display: "swap",
});

type Fogo = {
  x: number;
  y: number;
  r: number;
  raios: number;
  cor: string;
  atraso: number;
  dur: number;
};

/** Fogo-de-artifício: raios a sair de um centro, com ponta redonda. */
function Explosao({ x, y, r, raios, cor, atraso, dur }: Fogo) {
  const linhas = Array.from({ length: raios }, (_, i) => {
    const ang = (Math.PI * 2 * i) / raios - Math.PI / 2;
    const cos = Math.cos(ang);
    const sin = Math.sin(ang);
    return {
      x1: x + cos * r * 0.3,
      y1: y + sin * r * 0.3,
      x2: x + cos * r,
      y2: y + sin * r,
      tx: x + cos * (r + 5.5),
      ty: y + sin * (r + 5.5),
    };
  });
  return (
    <g
      className="ano-fogo"
      style={{ animationDelay: `${atraso}s`, animationDuration: `${dur}s` }}
    >
      {linhas.map((l, i) => (
        <g key={i}>
          <line
            x1={l.x1}
            y1={l.y1}
            x2={l.x2}
            y2={l.y2}
            stroke={cor}
            strokeWidth={1.7}
            strokeLinecap="round"
            opacity={0.92}
          />
          <circle cx={l.tx} cy={l.ty} r={1.45} fill={cor} />
        </g>
      ))}
    </g>
  );
}

const FOGOS: Fogo[] = [
  { x: 130, y: 62, r: 50, raios: 16, cor: "#ffd76a", atraso: 0, dur: 4.4 },
  { x: 50, y: 92, r: 30, raios: 12, cor: "#ff7a86", atraso: 1.5, dur: 4.8 },
  { x: 210, y: 88, r: 31, raios: 12, cor: "#fff1c2", atraso: 2.7, dur: 4.6 },
];

/** Brilhos de quatro pontas: [x, y, meia-largura, atraso]. */
const BRILHOS: [number, number, number, number][] = [
  [30, 40, 4.5, 0],
  [96, 18, 3.6, 0.7],
  [172, 26, 4, 1.3],
  [236, 52, 3.4, 0.3],
  [92, 108, 3.2, 1.8],
  [168, 112, 3.6, 1.1],
  [14, 132, 3, 2.2],
  [244, 138, 3.2, 0.9],
];

function brilho(x: number, y: number, s: number) {
  return `M${x} ${y - s}Q${x} ${y} ${x + s} ${y}Q${x} ${y} ${x} ${y + s}Q${x} ${y} ${x - s} ${y}Q${x} ${y} ${x} ${y - s}Z`;
}

export default async function AnoNovoPage() {
  const { modo } = await lerEcraFestivo();
  if (modo !== "ano_novo") notFound();

  // O rodapé abre o site normal: para o Gestor Máximo (sessão válida) vai
  // direito à página inicial, que ele já vê; para os restantes vai ao login
  // do site normal — depois de entrar como Gestor Máximo segue para «/».
  const dono = ehGestorMaximo(await getProfile());

  return (
    <main className={`${display.variable} ano-pagina`}>
      {/* Céu estrelado e brilho — puramente decorativos */}
      <div className="ano-brilho" aria-hidden="true" />
      <div className="ano-estrelas" aria-hidden="true">
        <span className="ano-camada" />
        <span className="ano-camada" />
      </div>

      {/* Fogos-de-artifício suspensos nos cantos */}
      <svg className="ano-enfeite ano-enfeite-esq" viewBox="0 0 120 120" aria-hidden="true" focusable="false">
        <Explosao x={60} y={60} r={38} raios={14} cor="#ffd76a" atraso={0.4} dur={5} />
      </svg>
      <svg className="ano-enfeite ano-enfeite-dir" viewBox="0 0 120 120" aria-hidden="true" focusable="false">
        <Explosao x={60} y={60} r={38} raios={14} cor="#ff8d97" atraso={2.1} dur={5.4} />
      </svg>

      <div className="ano-conteudo">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          className="ano-marca"
          src="/brand/inuka-angola-logo.png"
          alt="INUKA Angola — Sempre com você"
          width={1200}
          height={223}
        />

        {/* Fogos + 2027, desenhados em SVG */}
        <div className="ano-arte" aria-hidden="true">
          <svg viewBox="0 0 260 200" focusable="false">
            <defs>
              <linearGradient id="ano-ouro" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0" stopColor="#fff7d6" />
                <stop offset="0.38" stopColor="#f7cf63" />
                <stop offset="0.74" stopColor="#d9a21b" />
                <stop offset="1" stopColor="#9c6e0c" />
              </linearGradient>
              <linearGradient id="ano-vinho" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0" stopColor="#ffb3bb" />
                <stop offset="0.45" stopColor="#e03a4e" />
                <stop offset="1" stopColor="#8a1220" />
              </linearGradient>
              <radialGradient id="ano-halo" cx="50%" cy="50%" r="50%">
                <stop offset="0" stopColor="#ffe08a" stopOpacity="0.5" />
                <stop offset="0.55" stopColor="#f5c95a" stopOpacity="0.16" />
                <stop offset="1" stopColor="#f5c95a" stopOpacity="0" />
              </radialGradient>
              <filter id="ano-sombra" x="-50%" y="-200%" width="200%" height="500%">
                <feGaussianBlur stdDeviation="5" />
              </filter>
              <filter id="ano-glow" x="-30%" y="-60%" width="160%" height="240%">
                <feGaussianBlur stdDeviation="3.2" result="b" />
                <feMerge>
                  <feMergeNode in="b" />
                  <feMergeNode in="SourceGraphic" />
                </feMerge>
              </filter>
            </defs>

            {/* Halo quente por trás dos fogos */}
            <circle className="ano-halo" cx="130" cy="76" r="74" fill="url(#ano-halo)" />

            {/* Chão: sombra suave */}
            <ellipse cx="130" cy="192" rx="74" ry="5" fill="#000" opacity="0.45" filter="url(#ano-sombra)" />

            {/* Fogos-de-artifício */}
            {FOGOS.map((f) => (
              <Explosao key={`${f.x}-${f.y}`} {...f} />
            ))}

            {/* Estrelas cintilantes */}
            {BRILHOS.map(([x, y, s, atraso]) => (
              <path
                key={`${x}-${y}`}
                className="ano-cintilar"
                d={brilho(x, y, s)}
                fill="#fff3c4"
                style={{ animationDelay: `${atraso}s` }}
              />
            ))}

            {/* 2027 em dourado */}
            <text
              x="130"
              y="186"
              textAnchor="middle"
              fontFamily="var(--fonte-ano), Georgia, serif"
              fontSize="70"
              fontWeight="700"
              letterSpacing="1.5"
              fill="url(#ano-ouro)"
              stroke="rgba(255,247,214,0.4)"
              strokeWidth="0.8"
              filter="url(#ano-glow)"
            >
              2027
            </text>
          </svg>
        </div>

        <p className="ano-epoca">Ano Novo 2027</p>
        <h1 className="ano-titulo">
          Feliz <em>Ano Novo</em>
        </h1>
        <p className="ano-desejo">
          Que 2027 chegue cheio de saúde, paz, prosperidade e conquistas — e que cada novo
          começo seja vivido com alegria, ao lado de quem mais ama.
        </p>

        <div className="ano-separador" aria-hidden="true">
          <span />
          <svg viewBox="0 0 24 24" fill="currentColor" focusable="false">
            <path d="M12 1.8l2.6 6.9 7.4.4-5.8 4.6 1.9 7.2L12 16.7 5.9 20.9l1.9-7.2L2 9.1l7.4-.4z" />
          </svg>
          <span />
        </div>

        <section className="ano-aviso" aria-labelledby="aviso-ano-novo">
          <p className="ano-selo" id="aviso-ano-novo">
            <span className="ano-pulso" aria-hidden="true" />
            Estamos em manutenção
          </p>
          <p className="ano-aviso-texto">
            A plataforma INUKA Angola está temporariamente indisponível enquanto preparamos
            novidades para 2027. Voltamos em breve.
          </p>
          <p className="ano-aviso-nota">
            Obrigado pela sua compreensão e paciência. Até já!
          </p>
        </section>

        <p className="ano-rodape">
          <Link
            href={dono ? "/" : "/login?redirect=/"}
            title={
              dono
                ? "Pré-visualizar o site normal (Gestor Máximo)"
                : "Abrir o site INUKA Angola — iniciar sessão"
            }
          >
            © 2027 INUKA Angola · Sempre com você
          </Link>
        </p>
      </div>
    </main>
  );
}
