"use client";

import { useCallback, useEffect, useState, type ChangeEvent } from "react";
import {
  Check,
  CreditCard,
  ImagePlus,
  Loader2,
  Pencil,
  Plus,
  Power,
  Trash2,
  X,
} from "lucide-react";
import {
  eliminarMetodoPagamento,
  guardarMetodoPagamento,
  listarMetodosPagamento,
  uploadImagemMetodo,
  type GuardarMetodoInput,
  type MetodoPagamento,
} from "@/lib/api";

const ENTRADA =
  "w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none disabled:opacity-60";
const ROTULO = "mb-1 block text-[10px] uppercase tracking-wider text-[#8A8A8A]";

function iniciais(nome: string): string {
  return nome
    .replace(/[^\p{L}\p{N} ]/gu, " ")
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((p) => p[0]?.toUpperCase() ?? "")
    .join("");
}

interface Formulario extends GuardarMetodoInput {
  id?: string | null;
}

function vazio(): Formulario {
  return {
    id: null,
    nome: "",
    tipo: "banco",
    banco: "",
    titular: "",
    iban: "",
    credencial: "",
    imagemUrl: "",
    instrucoes: "",
    ordem: 0,
    isActive: true,
  };
}

/**
 * «GESTÃO DE MÉTODOS DE PAGAMENTO» — só o Gestor Máximo (validado na base).
 * Cada cartão é editável individualmente; as alterações aparecem de imediato
 * na página de pagamento do cliente (`dados_pagamento_inuka`).
 */
export default function GestaoMetodosPagamento() {
  const [metodos, setMetodos] = useState<MetodoPagamento[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const [form, setForm] = useState<Formulario | null>(null);
  const [aGravar, setAGravar] = useState(false);
  const [aCarregarImagem, setACarregarImagem] = useState(false);

  const carregar = useCallback(async () => {
    try {
      const lista = await listarMetodosPagamento(true);
      setMetodos(lista);
      setErro("");
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível carregar os métodos.");
    } finally {
      setCarregando(false);
    }
  }, []);

  useEffect(() => {
    void Promise.resolve().then(carregar);
  }, [carregar]);

  function abrirNovo() {
    setForm(vazio());
    setErro("");
    setAviso("");
  }

  function abrirEdicao(m: MetodoPagamento) {
    setForm({
      id: m.id,
      nome: m.nome,
      tipo: m.tipo,
      banco: m.banco ?? "",
      titular: m.titular ?? "",
      iban: m.iban ?? "",
      credencial: m.credencial ?? "",
      imagemUrl: m.imagem_url ?? "",
      instrucoes: m.instrucoes ?? "",
      ordem: m.ordem ?? 0,
      isActive: m.is_active !== false,
    });
    setErro("");
    setAviso("");
  }

  async function escolherImagem(e: ChangeEvent<HTMLInputElement>) {
    const f = e.target.files?.[0] ?? null;
    e.target.value = "";
    if (!f || !form) return;
    if (!/^image\/(png|jpeg|webp|svg\+xml)$/i.test(f.type)) {
      setErro("A imagem do método tem de ser PNG, JPG, WEBP ou SVG.");
      return;
    }
    if (f.size > 2 * 1024 * 1024) {
      setErro("A imagem do método tem de ter até 2 MB.");
      return;
    }
    setACarregarImagem(true);
    setErro("");
    try {
      const url = await uploadImagemMetodo(f);
      setForm((actual) => (actual ? { ...actual, imagemUrl: url } : actual));
    } catch (err) {
      setErro(
        err instanceof Error
          ? err.message
          : "Não foi possível carregar a imagem. Confirme que a migração 0055 foi aplicada."
      );
    } finally {
      setACarregarImagem(false);
    }
  }

  async function guardar() {
    if (!form) return;
    setErro("");
    setAviso("");
    setAGravar(true);
    try {
      const guardado = await guardarMetodoPagamento({
        id: form.id ?? null,
        nome: form.nome,
        tipo: form.tipo,
        banco: form.banco || null,
        titular: form.titular || null,
        iban: form.iban || null,
        credencial: form.credencial || null,
        imagemUrl: form.imagemUrl || null,
        instrucoes: form.instrucoes || null,
        ordem: Number(form.ordem) || 0,
        isActive: form.isActive !== false,
      });
      setAviso(
        `Método «${guardado.nome}» guardado. Já está visível na página de pagamento do cliente.`
      );
      setForm(null);
      await carregar();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível guardar o método.");
    } finally {
      setAGravar(false);
    }
  }

  async function alternarActivo(m: MetodoPagamento) {
    setErro("");
    setAviso("");
    try {
      await guardarMetodoPagamento({
        id: m.id,
        nome: m.nome,
        tipo: m.tipo,
        banco: m.banco,
        titular: m.titular,
        iban: m.iban,
        credencial: m.credencial,
        imagemUrl: m.imagem_url,
        instrucoes: m.instrucoes,
        ordem: m.ordem,
        isActive: !(m.is_active !== false),
      });
      setAviso(
        `Método «${m.nome}» ${m.is_active === false ? "activado" : "desactivado"}.`
      );
      await carregar();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível alterar o estado.");
    }
  }

  async function eliminar(m: MetodoPagamento) {
    if (!window.confirm(`Eliminar definitivamente o método «${m.nome}»?`)) return;
    setErro("");
    setAviso("");
    try {
      await eliminarMetodoPagamento(m.id);
      setAviso(`Método «${m.nome}» eliminado.`);
      await carregar();
    } catch (e) {
      setErro(e instanceof Error ? e.message : "Não foi possível eliminar o método.");
    }
  }

  return (
    <section>
      {erro && (
        <div className="mb-4 rounded-lg border border-[#5A2A2A] bg-[#241010] p-3 text-sm text-[#F87171]">
          {erro}
        </div>
      )}
      {aviso && (
        <div className="mb-4 rounded-lg border border-[#2A4A34] bg-[#0F1F15] p-3 text-sm text-[#5FBF8F]">
          {aviso}
        </div>
      )}

      <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
        <p className="text-sm text-[#A3A3A3]">
          {metodos.length} método(s). Só os activos aparecem ao cliente.
        </p>
        {!form && (
          <button
            type="button"
            onClick={abrirNovo}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-3 py-2 text-xs font-semibold text-[#111111] transition hover:bg-[#FFD76A]"
          >
            <Plus className="h-3.5 w-3.5" /> Novo método
          </button>
        )}
      </div>

      {form && (
        <div className="mb-6 rounded-xl border border-[#D4A017]/30 bg-[#141414] p-5">
          <div className="mb-4 flex items-center justify-between gap-2">
            <h3 className="flex items-center gap-2 text-sm font-medium text-[#F5F5F5]">
              <CreditCard className="h-4 w-4 text-[#D4A017]" />
              {form.id ? `Editar «${form.nome}»` : "Novo método de pagamento"}
            </h3>
            <button
              type="button"
              onClick={() => setForm(null)}
              className="rounded-lg border border-[#333] p-1.5 text-[#8A8A8A] hover:border-[#D4A017]/50 hover:text-[#D4A017]"
              aria-label="Fechar"
            >
              <X className="h-3.5 w-3.5" />
            </button>
          </div>

          <div className="grid gap-3 sm:grid-cols-2">
            <div>
              <label className={ROTULO} htmlFor="metodo-nome">
                Nome comercial
              </label>
              <input
                id="metodo-nome"
                value={form.nome ?? ""}
                onChange={(e) => setForm({ ...form, nome: e.target.value })}
                placeholder="Ex.: BAI"
                className={ENTRADA}
              />
            </div>
            <div>
              <label className={ROTULO} htmlFor="metodo-tipo">
                Tipo
              </label>
              <select
                id="metodo-tipo"
                value={form.tipo}
                onChange={(e) =>
                  setForm({ ...form, tipo: e.target.value as "banco" | "express" })
                }
                className={ENTRADA}
              >
                <option value="banco">Banco (transferência / IBAN)</option>
                <option value="express">Express (agente de pagamentos)</option>
              </select>
            </div>
            <div>
              <label className={ROTULO} htmlFor="metodo-banco">
                Banco / operador
              </label>
              <input
                id="metodo-banco"
                value={form.banco ?? ""}
                onChange={(e) => setForm({ ...form, banco: e.target.value })}
                placeholder="Ex.: Banco Angolano de Investimentos (BAI)"
                className={ENTRADA}
              />
            </div>
            <div>
              <label className={ROTULO} htmlFor="metodo-titular">
                Titular
              </label>
              <input
                id="metodo-titular"
                value={form.titular ?? ""}
                onChange={(e) => setForm({ ...form, titular: e.target.value })}
                placeholder="Nome do titular da conta"
                className={ENTRADA}
              />
            </div>
            {form.tipo === "banco" ? (
              <div>
                <label className={ROTULO} htmlFor="metodo-iban">
                  IBAN
                </label>
                <input
                  id="metodo-iban"
                  value={form.iban ?? ""}
                  onChange={(e) => setForm({ ...form, iban: e.target.value })}
                  placeholder="AO06.0000.0000.0000.0000.0000.0"
                  className={`${ENTRADA} font-mono`}
                />
              </div>
            ) : (
              <div>
                <label className={ROTULO} htmlFor="metodo-credencial">
                  Número / credencial
                </label>
                <input
                  id="metodo-credencial"
                  value={form.credencial ?? ""}
                  onChange={(e) => setForm({ ...form, credencial: e.target.value })}
                  placeholder="Ex.: 927 991 441"
                  className={ENTRADA}
                />
              </div>
            )}
            <div>
              <label className={ROTULO} htmlFor="metodo-ordem">
                Ordem de apresentação
              </label>
              <input
                id="metodo-ordem"
                type="number"
                value={form.ordem ?? 0}
                onChange={(e) => setForm({ ...form, ordem: Number(e.target.value) })}
                className={ENTRADA}
              />
            </div>
            <div className="sm:col-span-2">
              <label className={ROTULO} htmlFor="metodo-instrucoes">
                Instruções para o cliente
              </label>
              <textarea
                id="metodo-instrucoes"
                value={form.instrucoes ?? ""}
                onChange={(e) => setForm({ ...form, instrucoes: e.target.value })}
                rows={3}
                placeholder="Ex.: Transfira o valor total para o IBAN indicado e carregue o comprovativo."
                className={ENTRADA}
              />
            </div>
            <div className="sm:col-span-2">
              <p className={ROTULO}>Imagem / logótipo do método</p>
              <div className="flex flex-wrap items-center gap-3">
                {form.imagemUrl ? (
                  // eslint-disable-next-line @next/next/no-img-element
                  <img
                    src={form.imagemUrl}
                    alt={form.nome || "Método"}
                    className="h-12 w-20 rounded bg-white object-contain p-1"
                  />
                ) : (
                  <span className="flex h-12 w-20 items-center justify-center rounded bg-[#1F1F1F] text-[11px] font-semibold text-[#D4A017]">
                    {iniciais(form.nome || "INUKA")}
                  </span>
                )}
                <label className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-[#404040] px-3 py-2 text-xs text-[#E5E5E5] transition hover:border-[#D4A017] hover:text-[#D4A017]">
                  {aCarregarImagem ? (
                    <Loader2 className="h-3.5 w-3.5 animate-spin" />
                  ) : (
                    <ImagePlus className="h-3.5 w-3.5" />
                  )}
                  {aCarregarImagem ? "A carregar…" : "Carregar imagem"}
                  <input
                    type="file"
                    accept="image/png,image/jpeg,image/webp,image/svg+xml"
                    onChange={escolherImagem}
                    className="hidden"
                    disabled={aCarregarImagem}
                  />
                </label>
                {form.imagemUrl && (
                  <button
                    type="button"
                    onClick={() => setForm({ ...form, imagemUrl: "" })}
                    className="text-xs text-[#8A8A8A] hover:text-red-300"
                  >
                    Remover imagem
                  </button>
                )}
              </div>
            </div>
          </div>

          <label className="mt-4 flex items-center gap-2 text-xs text-[#A3A3A3]">
            <input
              type="checkbox"
              checked={form.isActive !== false}
              onChange={(e) => setForm({ ...form, isActive: e.target.checked })}
              className="h-3.5 w-3.5 accent-[#D4A017]"
            />
            Método activo (visível para os clientes)
          </label>

          <div className="mt-4 flex flex-wrap gap-2">
            <button
              type="button"
              onClick={guardar}
              disabled={aGravar || !(form.nome ?? "").trim()}
              className="inline-flex items-center gap-1.5 rounded-lg bg-[#D4A017] px-4 py-2 text-sm font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-40"
            >
              {aGravar ? (
                <Loader2 className="h-3.5 w-3.5 animate-spin" />
              ) : (
                <Check className="h-3.5 w-3.5" />
              )}
              {aGravar ? "A guardar…" : form.id ? "Guardar alterações" : "Criar método"}
            </button>
            <button
              type="button"
              onClick={() => setForm(null)}
              className="rounded-lg border border-[#333] px-4 py-2 text-sm text-[#A3A3A3] transition hover:border-[#D4A017]/50 hover:text-[#D4A017]"
            >
              Cancelar
            </button>
          </div>
        </div>
      )}

      {carregando ? (
        <p className="py-6 text-center text-sm text-[#8A8A8A]">A carregar métodos…</p>
      ) : metodos.length === 0 ? (
        <p className="py-6 text-center text-sm text-[#8A8A8A]">
          Ainda não há métodos de pagamento registados.
        </p>
      ) : (
        <div className="grid gap-4 md:grid-cols-2">
          {metodos.map((m) => (
            <article
              key={m.id}
              className={`rounded-xl border p-4 ${
                m.is_active !== false
                  ? "border-[#2A2A2A] bg-[#161616]"
                  : "border-[#2A2020] bg-[#121010] opacity-80"
              }`}
            >
              <div className="flex items-start gap-3">
                {m.imagem_url ? (
                  // eslint-disable-next-line @next/next/no-img-element
                  <img
                    src={m.imagem_url}
                    alt={m.nome}
                    className="h-12 w-20 shrink-0 rounded bg-white object-contain p-1"
                  />
                ) : (
                  <span className="flex h-12 w-20 shrink-0 items-center justify-center rounded bg-[#1F1F1F] text-[11px] font-semibold text-[#D4A017]">
                    {iniciais(m.nome)}
                  </span>
                )}
                <div className="min-w-0 flex-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <h3 className="text-[15px] font-medium text-[#F5F5F5]">{m.nome}</h3>
                    <span
                      className={`rounded-full px-2 py-0.5 text-[9px] font-semibold uppercase tracking-wide ${
                        m.is_active !== false
                          ? "bg-[#0F2A18] text-[#4ADE80]"
                          : "bg-[#2A1A1A] text-[#F87171]"
                      }`}
                    >
                      {m.is_active !== false ? "Activo" : "Inactivo"}
                    </span>
                    <span className="rounded-full bg-[#262626] px-2 py-0.5 text-[9px] uppercase tracking-wide text-[#A3A3A3]">
                      {m.tipo === "express" ? "Express" : "Banco"}
                    </span>
                  </div>
                  <p className="mt-0.5 text-[11px] text-[#8A8A8A]">
                    {m.banco ?? "—"} · ordem {m.ordem ?? 0}
                  </p>
                </div>
              </div>

              <dl className="mt-3 space-y-1 text-[12px]">
                <div className="flex gap-2">
                  <dt className="w-20 shrink-0 text-[#7A7A7A]">Titular</dt>
                  <dd className="min-w-0 break-words text-[#E5E5E5]">{m.titular ?? "—"}</dd>
                </div>
                <div className="flex gap-2">
                  <dt className="w-20 shrink-0 text-[#7A7A7A]">
                    {m.tipo === "express" ? "Credencial" : "IBAN"}
                  </dt>
                  <dd className="min-w-0 break-all font-mono text-[#E5E5E5]">
                    {m.tipo === "express" ? m.credencial ?? "—" : m.iban ?? "—"}
                  </dd>
                </div>
                {m.instrucoes && (
                  <div className="flex gap-2">
                    <dt className="w-20 shrink-0 text-[#7A7A7A]">Instruções</dt>
                    <dd className="min-w-0 text-[#A3A3A3]">{m.instrucoes}</dd>
                  </div>
                )}
              </dl>

              <div className="mt-4 flex flex-wrap gap-2">
                <button
                  type="button"
                  onClick={() => abrirEdicao(m)}
                  className="inline-flex items-center gap-1 rounded-lg border border-[#3A3A3A] px-2.5 py-1.5 text-[11px] text-[#E5E5E5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
                >
                  <Pencil className="h-3 w-3" /> Editar
                </button>
                <button
                  type="button"
                  onClick={() => void alternarActivo(m)}
                  className="inline-flex items-center gap-1 rounded-lg border border-[#3A3A3A] px-2.5 py-1.5 text-[11px] text-[#E5E5E5] transition hover:border-[#D4A017] hover:text-[#D4A017]"
                >
                  <Power className="h-3 w-3" />
                  {m.is_active !== false ? "Desactivar" : "Activar"}
                </button>
                <button
                  type="button"
                  onClick={() => void eliminar(m)}
                  className="inline-flex items-center gap-1 rounded-lg border border-[#4A2020] px-2.5 py-1.5 text-[11px] text-[#F87171] transition hover:bg-red-950/40"
                >
                  <Trash2 className="h-3 w-3" /> Eliminar
                </button>
              </div>
            </article>
          ))}
        </div>
      )}
    </section>
  );
}
