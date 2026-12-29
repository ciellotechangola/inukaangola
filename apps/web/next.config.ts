import type { NextConfig } from "next";
import path from "node:path";

const nextConfig: NextConfig = {
  cacheComponents: false,
  distDir: process.env.NEXT_DIST_DIR || ".next",
  images: {
    // O optimizador de imagens da Vercel (/ _next/image) passou a responder
    // 402 OPTIMIZED_IMAGE_REQUEST_PAYMENT_REQUIRED quando a quota do plano
    // acabou — e todas as <Image> do site (logo incluída) ficaram quebradas.
    // Com `unoptimized`, o Next emite um <img src="…"> normal: a logo e as
    // fotos vêm direitas do Supabase Storage / /public, sem depender da quota.
    unoptimized: true,
    // As imagens de produto são servidas pelo Supabase Storage. Qualquer
    // outro host é renderizado como <img> simples por ProductImage, para
    // que um URL externo inválido não derrube a página.
    remotePatterns: [
      { protocol: "https", hostname: "**.supabase.co" },
      { protocol: "https", hostname: "**.supabase.in" },
    ],
  },
  turbopack: {
    // Sem isto o Turbopack procura a raiz do workspace a partir do git e, no
    // monorepo, encontra o package-lock.json da raiz — que não é o deste site.
    // Fixar a raiz em apps/web torna o build igual na máquina e no Netlify.
    root: path.resolve("."),
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
