"use client";

import { useCallback, useEffect, useState } from "react";
import { createClientBrowser } from "@/lib/supabase-browser";
import { updateOrderStatus, type OrderStatus } from "@/lib/api";
import { formatCurrency } from "@/lib/utils";
import {
  COR_ESTADO,
  ROTULO_ESTADO,
  modalidadeDe,
  normalizarEstado,
  opcoesEstadoEncomenda,
} from "@/lib/estados-encomenda";

interface OrderRow {
  id: string;
  reference: string;
  status: OrderStatus;
  total_amount: number;
  delivery_method: string;
  financial_status: string | null;
  payment_policy: string | null;
  delivery_fee_pendente: boolean | null;
  total_confirmacao_pendente: boolean | null;
  created_at: string;
  customer_id: string;
  contact_phone: string | null;
  provincia_id: string | null;
  customer?: { full_name: string; phone: string | null } | null;
}

const ESTADOS_ATIVOS = ["pending", "confirmed", "preparing", "ready_pickup", "in_delivery"];

const FILTROS: { valor: string; etiqueta: string }[] = [
  { valor: "ativas", etiqueta: "Em curso" },
  { valor: "ready_pickup", etiqueta: "Prontas" },
  { valor: "completed", etiqueta: "Concluídas" },
  { valor: "all", etiqueta: "Todas" },
];

function estadoDe(o: OrderRow): string {
  return normalizarEstado(o.status, modalidadeDe(o.delivery_method));
}

function pertenceAoFiltro(o: OrderRow, filtro: string): boolean {
  if (filtro === "all") return true;
  if (filtro === "ativas") return ESTADOS_ATIVOS.includes(estadoDe(o));
  return estadoDe(o) === filtro;
}

export default function EncomendasLoja({ provinciaId }: { provinciaId: string | null }) {
  const [orders, setOrders] = useState<OrderRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const [filtro, setFiltro] = useState("ativas");
  const [aTrabalhar, setATrabalhar] = useState(false);

  const load = useCallback(async () => {
    const supabase = createClientBrowser();

    let consulta = supabase
      .from("orders")
      .select(
        `id, reference, status, total_amount, delivery_method, created_at, customer_id,
         contact_phone, provincia_id, financial_status, payment_policy,
         delivery_fee_pendente, total_confirmacao_pendente`
      )
      .order("created_at", { ascending: false })
      .limit(100);

    if (provinciaId) consulta = consulta.eq("provincia_id", provinciaId);

    const { data, error } = await consulta;
    if (error) {
      setErro(
        /financial_status|payment_policy|delivery_fee_pendente|total_confirmacao_pendente/i.test(
          error.message
        )
          ? "Aplique as migrações 0048–0052 (`supabase/setup/parte-05.sql`) no SQL Editor do Supabase."
          : error.message
      );
      setLoading(false);
      return;
    }

    const linhas = (data ?? []) as unknown as OrderRow[];
    const ids = [...new Set(linhas.map((o) => o.customer_id).filter(Boolean))];

    const clientes = new Map<string, { full_name: string; phone: string | null }>();
    if (ids.length > 0) {
      const { data: perfis } = await supabase
        .from("profiles")
        .select("id, full_name, phone")
        .in("id", ids);
      for (const p of perfis ?? []) {
        clientes.set(p.id as string, {
          full_name: p.full_name as string,
          phone: (p.phone as string | null) ?? null,
        });
      }
    }

    setErro("");
    setOrders(linhas.map((o) => ({ ...o, customer: clientes.get(o.customer_id) ?? null })));
    setLoading(false);
  }, [provinciaId]);

  useEffect(() => {
    void Promise.resolve().then(load);
  }, [load]);

  // Tempo real: o estado muda na base (gestão, cliente, outro posto) e a
  // lista da loja actualiza-se sozinha.
  useEffect(() => {
    const supabase = createClientBrowser();
    let timer: ReturnType<typeof setTimeout> | null = null;
    const canal = supabase
      .channel("loja-encomendas-tempo-real")
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "orders" },
        () => {
          if (timer) clearTimeout(timer);
          timer = setTimeout(() => void load(), 300);
        }
      )
      .subscribe();
    return () => {
      if (timer) clearTimeout(timer);
      void supabase.removeChannel(canal);
    };
  }, [load]);

  async function mudar(id: string, status: OrderStatus) {
    if (aTrabalhar) return;
    const anterior = orders.find((o) => o.id === id)?.status;
    if (!anterior || anterior === status) return;
    setErro("");
    setAviso("");
    setATrabalhar(true);
    // Optimista: o selo muda já; se a base recusar, volta atrás e mostra o erro.
    setOrders((prev) => prev.map((o) => (o.id === id ? { ...o, status } : o)));
    try {
      await updateOrderStatus(id, status);
      setAviso(`Estado actualizado para «${ROTULO_ESTADO[status] ?? status}».`);
      await load();
    } catch (e) {
      setOrders((prev) => prev.map((o) => (o.id === id ? { ...o, status: anterior } : o)));
      setErro(e instanceof Error ? e.message : "Não foi possível actualizar.");
    } finally {
      setATrabalhar(false);
    }
  }

  const visiveis = orders.filter((o) => pertenceAoFiltro(o, filtro));

  return (
    <div>
      <div className="mb-5 flex flex-wrap gap-2">
        {FILTROS.map((f) => (
          <button
            key={f.valor}
            onClick={() => setFiltro(f.valor)}
            className={`rounded-full px-4 py-1.5 text-sm transition ${
              filtro === f.valor
                ? "border border-[#5FBF8F] bg-[#5FBF8F]/10 text-[#5FBF8F]"
                : "border border-[#404040] text-[#A3A3A3] hover:border-[#5FBF8F]/50"
            }`}
          >
            {f.etiqueta}
            <span className="ml-2 text-[10px] text-[#6F6F6F]">
              {orders.filter((o) => pertenceAoFiltro(o, f.valor)).length}
            </span>
          </button>
        ))}
      </div>

      {erro && (
        <p className="mb-3 rounded-lg bg-[#2A1010] px-3 py-2 text-sm text-[#F87171]">{erro}</p>
      )}
      {aviso && (
        <p className="mb-3 rounded-lg bg-[#0F2A18] px-3 py-2 text-sm text-[#4ADE80]">{aviso}</p>
      )}

      {loading ? (
        <p className="text-sm text-[#A3A3A3]">A carregar…</p>
      ) : visiveis.length === 0 ? (
        <p className="rounded-xl border border-[#262626] bg-[#141414] p-8 text-center text-sm text-[#6F6F6F]">
          Sem encomendas neste filtro.
        </p>
      ) : (
        <ul className="space-y-2">
          {visiveis.map((o) => (
            <LinhaLoja key={o.id} o={o} aTrabalhar={aTrabalhar} mudar={mudar} />
          ))}
        </ul>
      )}
    </div>
  );
}

function LinhaLoja({
  o,
  aTrabalhar,
  mudar,
}: {
  o: OrderRow;
  aTrabalhar: boolean;
  mudar: (id: string, status: OrderStatus) => Promise<void>;
}) {
  const modalidade = modalidadeDe(o.delivery_method);
  const estado = estadoDe(o);
  const { opcoes, bloqueio } = opcoesEstadoEncomenda({
    status: o.status,
    delivery_method: o.delivery_method,
    financial_status: o.financial_status,
    payment_policy: o.payment_policy,
    delivery_fee_pendente: o.delivery_fee_pendente,
    total_confirmacao_pendente: o.total_confirmacao_pendente,
  });
  const fechada = estado === "completed" || estado === "cancelled";

  return (
    <li className="flex flex-wrap items-center justify-between gap-4 rounded-xl border border-[#262626] bg-[#141414] p-4">
      <div className="min-w-[200px] flex-1">
        <p className="font-mono text-xs text-[#D4A017]">{o.reference}</p>
        <p className="text-sm text-[#EDEDED]">
          {o.customer?.full_name ?? "Cliente"}
          {o.customer?.phone ? ` · ${o.customer.phone}` : ""}
        </p>
        <p className="text-[11px] text-[#6F6F6F]">
          {modalidade === "delivery" ? "Entrega ao cliente" : "Retirada na loja"} ·{" "}
          {new Date(o.created_at).toLocaleString("pt-PT", {
            day: "2-digit",
            month: "2-digit",
            hour: "2-digit",
            minute: "2-digit",
          })}
        </p>
      </div>

      <span className="text-sm font-medium text-[#D4A017]">
        {formatCurrency(Number(o.total_amount))}
      </span>

      <div className="flex flex-col items-end gap-1.5">
        <span
          className={`rounded-full px-3 py-1 text-xs ${COR_ESTADO[estado] ?? "bg-[#262626] text-[#A3A3A3]"}`}
        >
          {ROTULO_ESTADO[estado] ?? estado}
        </span>
        {fechada ? (
          <span className="text-[11px] text-[#6F6F6F]">
            {estado === "cancelled" ? "Cancelada" : "Concluída"} — sem alterações.
          </span>
        ) : (
          <div className="flex flex-wrap items-center justify-end gap-1.5">
            <select
              value={estado}
              onChange={(e) => {
                const valor = e.target.value;
                if (valor && valor !== estado) void mudar(o.id, valor as OrderStatus);
              }}
              disabled={aTrabalhar}
              className="rounded-lg border border-[#404040] bg-[#111111] px-2.5 py-1.5 text-xs text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none disabled:opacity-50"
            >
              {opcoes.map((op) => (
                <option key={op.valor} value={op.valor} disabled={!op.permitido && !op.actual}>
                  {op.rotulo}
                  {op.actual ? " (actual)" : !op.permitido ? " — não permitido" : ""}
                </option>
              ))}
            </select>
            {aTrabalhar && <span className="text-[10.5px] text-[#B9A15A]">A actualizar…</span>}
          </div>
        )}
        {bloqueio && (
          <span className="max-w-xs text-right text-[10.5px] text-[#B9A15A]">{bloqueio}</span>
        )}
      </div>
    </li>
  );
}
