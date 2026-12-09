"use client";

import { useCallback, useEffect, useState } from "react";
import Link from "next/link";
import { createClientBrowser } from "@/lib/supabase-browser";

interface Gestor {
  id: string;
  full_name: string;
  phone: string | null;
  email: string | null;
  is_active: boolean;
  provincia_id: string | null;
  loja_id: string | null;
  lojas_autorizadas: string[];
  permissoes: Record<string, boolean>;
  atualizado_em: string | null;
}

interface Provincia {
  id: string;
  nome: string;
  codigo: string;
}

interface Loja {
  id: string;
  codigo: string;
  nome: string;
  provincia_id: string;
}

interface Historico {
  action: string;
  created_at: string;
  new_data: unknown;
  old_data: unknown;
}

const PERMISSOES = [
  { chave: "vendas", rotulo: "Vendas e pagamentos" },
  { chave: "stock", rotulo: "Stock e movimentações" },
  { chave: "lojas", rotulo: "Lojas autorizadas" },
  { chave: "relatorios", rotulo: "Relatórios da província" },
];

const campo =
  "w-full rounded-lg border border-[#3A3320] bg-[#181818] px-3 py-2 text-sm text-[#F5F5F5] outline-none focus:border-[#D4A017]";

const formularioVazio = () => ({
  id: null as string | null,
  full_name: "",
  phone: "",
  password: "",
  provincia_id: "",
  lojas: [] as string[],
  permissoes: {} as Record<string, boolean>,
  is_active: true,
});

export default function GestaoGestores() {
  const [gestores, setGestores] = useState<Gestor[]>([]);
  const [provincias, setProvincias] = useState<Provincia[]>([]);
  const [lojas, setLojas] = useState<Loja[]>([]);
  const [form, setForm] = useState(formularioVazio);
  const [historico, setHistorico] = useState<{ gestor: string; linhas: Historico[] } | null>(null);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const [aCarregar, setACarregar] = useState(true);
  const [aGuardar, setAGuardar] = useState(false);

  const carregar = useCallback(async () => {
    setACarregar(true);
    const resp = await fetch("/api/gerente/gestores", { cache: "no-store" });
    const dados = await resp.json();
    if (!resp.ok) setErro(dados.error ?? "Não foi possível carregar os gestores.");
    else {
      setGestores(dados.gestores ?? []);
      setProvincias(dados.provincias ?? []);
      setLojas(dados.lojas ?? []);
      setErro("");
    }
    setACarregar(false);
  }, []);

  useEffect(() => {
    // Difere para um microtask: o carregamento altera estado e a regra do
    // React proíbe setState síncrono dentro do corpo do efeito.
    void Promise.resolve().then(carregar);
  }, [carregar]);

  const lojasDaProvincia = lojas.filter((l) => l.provincia_id === form.provincia_id);
  const nomeProvincia = (id: string | null) =>
    provincias.find((p) => p.id === id)?.nome ?? "Sem província";
  const nomeLoja = (id: string) => lojas.find((l) => l.id === id)?.codigo ?? id;

  function editar(g: Gestor) {
    setForm({
      id: g.id,
      full_name: g.full_name,
      phone: g.phone ?? "",
      password: "",
      provincia_id: g.provincia_id ?? "",
      lojas: g.lojas_autorizadas ?? [],
      permissoes: g.permissoes ?? {},
      is_active: g.is_active,
    });
    setHistorico(null);
    setErro("");
    setAviso("");
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  function limpar() {
    setForm(formularioVazio());
    setErro("");
    setAviso("");
  }

  async function guardar(evento: React.FormEvent) {
    evento.preventDefault();
    setAGuardar(true);
    setErro("");
    setAviso("");
    try {
      const metodo = form.id ? "PATCH" : "POST";
      const url = form.id ? `/api/gerente/gestores/${form.id}` : "/api/gerente/gestores";
      const corpo = form.id
        ? {
            full_name: form.full_name,
            provincia_id: form.provincia_id,
            lojas: form.lojas,
            permissoes: form.permissoes,
            is_active: form.is_active,
          }
        : {
            full_name: form.full_name,
            phone: form.phone,
            password: form.password,
            provincia_id: form.provincia_id,
            lojas: form.lojas,
            permissoes: form.permissoes,
          };
      const resp = await fetch(url, {
        method: metodo,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(corpo),
      });
      const dados = await resp.json();
      if (!resp.ok) {
        setErro(dados.error ?? "Não foi possível guardar.");
        return;
      }
      setAviso(
        form.id
          ? "Gestor actualizado."
          : dados.promovido
            ? "Conta existente promovida a gestor provincial."
            : "Gestor provincial criado."
      );
      limpar();
      await carregar();
    } finally {
      setAGuardar(false);
    }
  }

  async function revogar(g: Gestor) {
    if (!window.confirm(`Revogar o acesso de ${g.full_name}? A conta e o histórico ficam guardados.`)) {
      return;
    }
    const resp = await fetch(`/api/gerente/gestores/${g.id}`, { method: "DELETE" });
    const dados = await resp.json();
    if (!resp.ok) setErro(dados.error ?? "Não foi possível revogar.");
    else {
      setAviso("Acesso revogado. A conta e o histórico permanecem.");
      await carregar();
    }
  }

  async function verHistorico(g: Gestor) {
    const supabase = createClientBrowser();
    const { data, error } = await supabase.rpc("historico_gestor_provincial", {
      p_gestor_id: g.id,
    });
    if (error) {
      setErro(error.message);
      return;
    }
    setHistorico({ gestor: g.full_name, linhas: (data ?? []) as Historico[] });
  }

  return (
    <main className="mx-auto max-w-6xl px-4 py-10">
      <Link href="/gerente" className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
        ← Painel de gestão
      </Link>

      <div className="mb-7">
        <p className="text-[10px] uppercase tracking-[0.2em] text-[#B9A15A]">Controlo nacional</p>
        <h1 className="mt-1 text-3xl font-light text-[#F5F5F5]">Gestão de Gestores</h1>
        <p className="mt-2 max-w-3xl text-xs leading-relaxed text-[#8A8A8A]">
          Cada gestor fica preso a uma província. As lojas autorizadas vazas significam todas as
          lojas da província. O Gestor Máximo mantém visão nacional e não pode ser alterado aqui.
        </p>
      </div>

      {erro && <p className="mb-4 rounded-lg border border-[#7A2B2B] bg-[#2A1414] p-3 text-sm text-[#FFB4B4]">{erro}</p>}
      {aviso && <p className="mb-4 rounded-lg border border-[#4A3F1F] bg-[#241E0E] p-3 text-sm text-[#E8D9A8]">{aviso}</p>}

      <section className="mb-10 rounded-xl border border-[#2C2C2C] bg-[#171717] p-5">
        <h2 className="mb-4 text-lg font-light text-[#F5F5F5]">
          {form.id ? `Editar ${form.full_name}` : "Novo gestor provincial"}
        </h2>
        <form onSubmit={guardar} className="grid gap-4 md:grid-cols-2">
          <label className="text-xs text-[#A3A3A3]">
            Nome completo
            <input
              className={`${campo} mt-1`}
              value={form.full_name}
              onChange={(e) => setForm({ ...form, full_name: e.target.value })}
              required
              minLength={3}
            />
          </label>
          <label className="text-xs text-[#A3A3A3]">
            Telefone
            <input
              className={`${campo} mt-1`}
              value={form.phone}
              onChange={(e) => setForm({ ...form, phone: e.target.value })}
              placeholder="+244 9xx xxx xxx"
              disabled={!!form.id}
              required={!form.id}
            />
          </label>
          <label className="text-xs text-[#A3A3A3]">
            Palavra-passe provisória {form.id && "(deixe vazia)"}
            <input
              className={`${campo} mt-1`}
              type="password"
              value={form.password}
              onChange={(e) => setForm({ ...form, password: e.target.value })}
              minLength={form.id ? undefined : 6}
              required={!form.id}
            />
          </label>
          <label className="text-xs text-[#A3A3A3]">
            Província
            <select
              className={`${campo} mt-1`}
              value={form.provincia_id}
              onChange={(e) => setForm({ ...form, provincia_id: e.target.value, lojas: [] })}
              required
            >
              <option value="">Escolha a província</option>
              {provincias.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.nome}
                </option>
              ))}
            </select>
          </label>

          <fieldset className="md:col-span-2 rounded-lg border border-[#2C2C2C] p-3">
            <legend className="px-1 text-xs text-[#B9A15A]">
              Lojas autorizadas {form.lojas.length === 0 && "(vazio = todas as lojas da província)"}
            </legend>
            <div className="flex flex-wrap gap-3">
              {lojasDaProvincia.length === 0 && (
                <span className="text-xs text-[#6F6F6F]">Escolha primeiro uma província.</span>
              )}
              {lojasDaProvincia.map((l) => (
                <label key={l.id} className="flex items-center gap-2 text-xs text-[#C9C9C9]">
                  <input
                    type="checkbox"
                    checked={form.lojas.includes(l.id)}
                    onChange={(e) =>
                      setForm({
                        ...form,
                        lojas: e.target.checked
                          ? [...form.lojas, l.id]
                          : form.lojas.filter((x) => x !== l.id),
                      })
                    }
                  />
                  {l.codigo} — {l.nome}
                </label>
              ))}
            </div>
          </fieldset>

          <fieldset className="md:col-span-2 rounded-lg border border-[#2C2C2C] p-3">
            <legend className="px-1 text-xs text-[#B9A15A]">Permissões na província</legend>
            <div className="flex flex-wrap gap-3">
              {PERMISSOES.map((p) => (
                <label key={p.chave} className="flex items-center gap-2 text-xs text-[#C9C9C9]">
                  <input
                    type="checkbox"
                    checked={!!form.permissoes[p.chave]}
                    onChange={(e) =>
                      setForm({
                        ...form,
                        permissoes: { ...form.permissoes, [p.chave]: e.target.checked },
                      })
                    }
                  />
                  {p.rotulo}
                </label>
              ))}
            </div>
          </fieldset>

          {form.id && (
            <label className="flex items-center gap-2 text-xs text-[#A3A3A3]">
              <input
                type="checkbox"
                checked={form.is_active}
                onChange={(e) => setForm({ ...form, is_active: e.target.checked })}
              />
              Conta activa
            </label>
          )}

          <div className="flex items-end gap-2 md:col-span-2">
            <button
              type="submit"
              disabled={aGuardar}
              className="rounded-lg bg-[#D4A017] px-4 py-2 text-sm font-medium text-[#111111] disabled:opacity-50"
            >
              {aGuardar ? "A guardar…" : form.id ? "Guardar alterações" : "Criar gestor"}
            </button>
            {form.id && (
              <button
                type="button"
                onClick={limpar}
                className="rounded-lg border border-[#3A3320] px-4 py-2 text-sm text-[#C9C9C9]"
              >
                Cancelar
              </button>
            )}
          </div>
        </form>
      </section>

      <section className="rounded-xl border border-[#2C2C2C] bg-[#171717]">
        <div className="border-b border-[#2C2C2C] px-5 py-4">
          <h2 className="text-lg font-light text-[#F5F5F5]">Gestores provinciais</h2>
        </div>
        {aCarregar ? (
          <p className="p-5 text-sm text-[#8A8A8A]">A carregar…</p>
        ) : gestores.length === 0 ? (
          <p className="p-5 text-sm text-[#8A8A8A]">Ainda não há gestores provinciais.</p>
        ) : (
          <div className="divide-y divide-[#252525]">
            {gestores.map((g) => (
              <div key={g.id} className="flex flex-wrap items-center justify-between gap-3 px-5 py-4">
                <div>
                  <p className="text-sm text-[#F5F5F5]">
                    {g.full_name}{" "}
                    <span className={g.is_active ? "text-[#7DBB7D]" : "text-[#C97A7A]"}>
                      · {g.is_active ? "activo" : "suspenso"}
                    </span>
                  </p>
                  <p className="mt-1 text-[11px] text-[#8A8A8A]">
                    {nomeProvincia(g.provincia_id)} · {g.phone ?? "sem telefone"} ·{" "}
                    {g.lojas_autorizadas.length
                      ? g.lojas_autorizadas.map(nomeLoja).join(", ")
                      : "todas as lojas da província"}
                  </p>
                </div>
                <div className="flex flex-wrap gap-2">
                  <button onClick={() => editar(g)} className="rounded border border-[#3A3320] px-3 py-1 text-xs text-[#D4A017]">
                    Editar
                  </button>
                  <button onClick={() => void verHistorico(g)} className="rounded border border-[#3A3320] px-3 py-1 text-xs text-[#C9C9C9]">
                    Histórico
                  </button>
                  <button onClick={() => void revogar(g)} className="rounded border border-[#7A2B2B] px-3 py-1 text-xs text-[#FFB4B4]">
                    Revogar acesso
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}
      </section>

      {historico && (
        <section className="mt-8 rounded-xl border border-[#2C2C2C] bg-[#171717] p-5">
          <div className="mb-3 flex items-center justify-between">
            <h2 className="text-lg font-light text-[#F5F5F5]">Histórico de {historico.gestor}</h2>
            <button onClick={() => setHistorico(null)} className="text-xs text-[#8A8A8A]">Fechar</button>
          </div>
          {historico.linhas.length === 0 ? (
            <p className="text-sm text-[#8A8A8A]">Sem registos.</p>
          ) : (
            <div className="divide-y divide-[#252525]">
              {historico.linhas.map((h, i) => (
                <div key={i} className="py-2 text-xs text-[#C9C9C9]">
                  <span className="text-[#D4A017]">{h.action}</span> ·{" "}
                  {new Date(h.created_at).toLocaleString("pt-AO")}
                </div>
              ))}
            </div>
          )}
        </section>
      )}
    </main>
  );
}
