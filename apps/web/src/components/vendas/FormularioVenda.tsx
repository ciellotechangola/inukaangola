"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { Check, Clock3, Plus, Trash2, UserCheck } from "lucide-react";
import { createClientBrowser } from "@/lib/supabase-browser";
import {
  registerSale,
  registerSaleByPhone,
  type EstadoNoRegisto,
  type PaymentStatus,
} from "@/lib/api";
import { formatCurrency } from "@/lib/utils";

interface ProductOption {
  id: string;
  name: string;
  sku: string | null;
  official_price: number;
  promotional_price: number | null;
}

interface Line {
  product_id: string;
  quantity: number;
  /** Preço unitário escrito pela gestão. Vazio = preço de catálogo. */
  preco?: string;
}

/** Um colaborador a quem a gestão pode atribuir a venda. */
export interface ColaboradorDaVenda {
  id: string;
  nome: string;
  provincia: string | null;
}

/**
 * Registar uma venda.
 *
 * O mesmo formulário serve o colaborador e a gestão. As diferenças são duas:
 * a gestão pode dizer **para quem** é a venda — «sem colaborador» (venda da
 * casa, fica com quem a registou) ou um colaborador da sua província — e pode
 * dizer **em que estado** ela fica: paga ou por pagar. O colaborador não tem
 * nenhuma das duas: a venda dele nasce «Pendente de validação» e é a gestão que
 * a valida e confirma o pagamento.
 *
 * O campo de estado não é uma porta escondida: a base de dados recusa com 42501
 * quem não for gestão e tente indicá-lo (`register_sale`, migração 0046). Aqui
 * só se deixa de mostrar um campo que a base não aceitaria.
 */
export default function FormularioVenda({
  colaboradores = [],
  podeEscolherColaborador = false,
  podeDefinirEstado = false,
  podeEditarPreco = true,
  voltar,
  titulo = "Registar venda",
}: {
  colaboradores?: ColaboradorDaVenda[];
  /** Só a gestão escolhe o colaborador — o colaborador vende em nome próprio. */
  podeEscolherColaborador?: boolean;
  /**
   * Mostrar «Pago / Não pago» e deixar a gestão decidir o estado no registo.
   * Só a página da gestão liga isto: a venda registada por um gestor não fica
   * pendente de validação.
   */
  podeDefinirEstado?: boolean;
  /**
   * Escrever o preço unitário de cada linha. Está ligado por omissão: quem
   * regista a venda é quem está ao balcão com o cliente, e é lá que o preço se
   * combina. O catálogo fica intacto — o valor escrito vale para aquela venda
   * e para mais nenhuma.
   */
  podeEditarPreco?: boolean;
  voltar: { href: string; label: string };
  titulo?: string;
}) {
  const [products, setProducts] = useState<ProductOption[]>([]);
  const [lines, setLines] = useState<Line[]>([]);
  const [vendedor, setVendedor] = useState("");
  const [customerName, setCustomerName] = useState("");
  const [customerPhone, setCustomerPhone] = useState("");
  const [paymentMethod, setPaymentMethod] = useState("cash");
  /**
   * Estado da venda no registo — só a gestão, e sem valor por omissão.
   *
   * Sem omissão de propósito: um campo que já vem preenchido nunca é
   * corrigido, e uma venda da gestão que nascesse paga por descuido punha
   * dinheiro no saldo do colaborador que ninguém tinha recebido. O colaborador
   * não vê este campo: a venda dele nasce «Pendente de validação».
   */
  const [estado, setEstado] = useState<EstadoNoRegisto | "">("");
  const [notes, setNotes] = useState("");
  const [error, setError] = useState("");
  const [info, setInfo] = useState("");
  const [saving, setSaving] = useState(false);
  const [result, setResult] = useState<{ reference: string; total: number } | null>(null);

  useEffect(() => {
    const supabase = createClientBrowser();
    supabase
      .from("products")
      .select("id, name, sku, official_price, promotional_price")
      .eq("is_active", true)
      .order("name")
      .then(({ data }) => setProducts((data ?? []) as ProductOption[]));
  }, []);

  const priceOf = (p?: ProductOption) =>
    p ? Number(p.promotional_price ?? p.official_price) : 0;

  /** O preço que a linha vai levar: o que a gestão escreveu, ou o de catálogo. */
  const precoDaLinha = (line: Line) => {
    const escrito = line.preco?.trim();
    if (!podeEditarPreco || !escrito) {
      return priceOf(products.find((x) => x.id === line.product_id));
    }
    return Number(escrito.replace(",", ".")) || 0;
  };

  const total = useMemo(
    () => lines.reduce((sum, line) => sum + precoDaLinha(line) * line.quantity, 0),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [lines, products, podeEditarPreco]
  );

  const colaboradorEscolhido = colaboradores.find((c) => c.id === vendedor) ?? null;

  function addLine() {
    const available = products.find((p) => !lines.some((l) => l.product_id === p.id));
    if (!available) return;
    setLines((prev) => [
      ...prev,
      {
        product_id: available.id,
        quantity: 1,
        // A gestão vê o preço de catálogo já preenchido — é a partir dele que
        // escreve o que combinou com o cliente.
        preco: podeEditarPreco ? String(priceOf(available)) : undefined,
      },
    ]);
  }

  function updateLine(index: number, patch: Partial<Line>) {
    setLines((prev) => prev.map((l, i) => (i === index ? { ...l, ...patch } : l)));
  }

  async function handleSubmit() {
    setError("");
    setInfo("");

    if (lines.length === 0) {
      setError("Adicione pelo menos um produto.");
      return;
    }
    if (lines.some((l) => l.quantity <= 0)) {
      setError("As quantidades devem ser superiores a zero.");
      return;
    }
    if (podeEditarPreco && lines.some((l) => precoDaLinha(l) <= 0)) {
      setError("O preço de cada produto tem de ser maior que zero.");
      return;
    }
    if (podeDefinirEstado && !estado) {
      setError("Escolha o estado da venda: paga ou não paga.");
      return;
    }
    setSaving(true);
    try {
      const telefone = customerPhone.trim();
      const itens = lines.map((l) => ({
        product_id: l.product_id,
        quantity: l.quantity,
        ...(podeEditarPreco && l.preco?.trim()
          ? { unit_price: Number(l.preco.trim().replace(",", ".")) }
          : {}),
      }));
      const detalhes = {
        paymentMethod,
        // A venda nasce sempre por validar (0042): quem confirma o pagamento é
        // a gestão, depois de validar, e só pela RPC.
        paymentStatus: "pending" as PaymentStatus,
        notes: notes || undefined,
        sellerId: vendedor || null,
        // Só a gestão envia o estado (0046). O colaborador não tem o campo, e
        // a base recusaria o argumento com 42501 se alguém o inventasse.
        estado: podeDefinirEstado && estado ? estado : undefined,
      };
      const rotuloEstado = podeDefinirEstado
        ? estado === "pago"
          ? "Venda registada e paga."
          : "Venda registada e validada, a aguardar pagamento."
        : "Venda registada e pendente de validação.";

      // O telefone é o cadastro: a base de dados decide sozinha se o cliente já
      // tem conta (entra na carteira) ou não (fica reservado). Não há aqui
      // passo nenhum de «associar primeiro».
      if (telefone) {
        const sale = await registerSaleByPhone(itens, telefone, {
          ...detalhes,
          customerName,
        });
        const nome = customerName.trim() || "O cliente";

        setResult({ reference: sale.reference, total: Number(sale.total) });
        setInfo(
          sale.duplicated
            ? "Operação já registada anteriormente."
            : `${rotuloEstado} ${nome} ${
                sale.conquistado
                  ? `entrou nos clientes conquistados${colaboradorEscolhido ? ` de ${colaboradorEscolhido.nome}` : ""}.`
                  : `ficou por activar na carteira${colaboradorEscolhido ? ` de ${colaboradorEscolhido.nome}` : ""} — recebe esta compra quando abrir conta com o número ${telefone}.`
              }${
                colaboradorEscolhido
                  ? ` A comissão será de ${colaboradorEscolhido.nome}${podeDefinirEstado ? "." : ", depois de validada."}`
                  : ""
              }`
        );
      } else {
        const sale = await registerSale(itens, detalhes);
        setResult({ reference: sale.reference, total: Number(sale.total) });
        setInfo(
          sale.duplicated
            ? "Operação já registada anteriormente."
            : colaboradorEscolhido
              ? `${rotuloEstado} A comissão será de ${colaboradorEscolhido.nome}${podeDefinirEstado ? "." : ", depois de validada."}`
              : rotuloEstado
        );
      }

      setLines([]);
      setNotes("");
      setCustomerName("");
      setCustomerPhone("");
      setEstado("");
    } catch (e) {
      setError(e instanceof Error ? e.message : "Não foi possível registar a venda.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <main className="mx-auto max-w-3xl px-4 py-10">
      <Link href={voltar.href} className="mb-6 inline-block text-sm text-[#A3A3A3] hover:text-[#D4A017]">
        ← {voltar.label}
      </Link>
      <h1 className="mb-2 text-3xl font-light text-[#F5F5F5]">{titulo}</h1>
      <p className="mb-8 text-sm text-[#8A8A8A]">
        {podeEscolherColaborador
          ? "Registe a venda e diga a quem pertence. Sem colaborador, fica com a casa — a gestão — e não gera comissão."
          : "Escolha os produtos, o cliente e a forma de pagamento. O stock e os preços são validados no servidor."}
      </p>

      {error && <div className="mb-4 rounded-lg bg-red-950/50 p-3 text-sm text-red-200">{error}</div>}
      {info && <div className="mb-4 rounded-lg bg-green-950/50 p-3 text-sm text-green-200">{info}</div>}

      {result && (
        <div className="mb-4 rounded-lg border border-[#D4A017]/40 bg-[#D4A017]/10 p-4">
          <p className="text-sm text-[#D4A017]">
            Venda <span className="font-medium">{result.reference}</span> —{" "}
            {formatCurrency(result.total)}
          </p>
        </div>
      )}

      <div className="rounded-xl border border-[#262626] bg-[#1A1A1A] p-6">
        {/* Quem vendeu: só a gestão tem esta escolha. */}
        {podeEscolherColaborador && (
          <div className="mb-5 rounded-xl border border-[#2A2A2A] bg-[#141414] p-4">
            <p className="mb-3 flex items-center gap-2 text-[10px] uppercase tracking-wider text-[#8A8A8A]">
              <UserCheck className="h-3.5 w-3.5 text-[#D4A017]" />
              A quem pertence esta venda
            </p>

            <select
              value={vendedor}
              onChange={(e) => setVendedor(e.target.value)}
              className="w-full rounded-lg border border-[#404040] bg-[#111111] px-3 py-2.5 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
            >
              <option value="">Sem colaborador — venda da casa</option>
              {colaboradores.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.nome}
                  {c.provincia ? ` · ${c.provincia}` : ""}
                </option>
              ))}
            </select>

            <p className="mt-2 text-[11px] leading-relaxed text-[#6F6F6F]">
              {colaboradorEscolhido ? (
                <>
                  A venda fica com{" "}
                  <span className="text-[#D4A017]">{colaboradorEscolhido.nome}</span>: a comissão
                  é calculada à taxa dele e o cliente entra na carteira dele.
                </>
              ) : (
                <>
                  A venda fica com a casa e <span className="text-[#D4A017]">não gera comissão</span>.
                  Escolha um colaborador quando a venda é dele.
                </>
              )}
              {colaboradores.length === 0 && (
                <> Ainda não há colaboradores activos na sua província para atribuir.</>
              )}
            </p>
          </div>
        )}

        <div className="mb-4 space-y-3">
          {lines.length === 0 && (
            <p className="text-sm text-[#525252]">Nenhum produto adicionado.</p>
          )}

          {lines.map((line, index) => (
            <div key={index} className="flex flex-wrap items-center gap-3">
              <select
                value={line.product_id}
                onChange={(e) => {
                  const novo = products.find((p) => p.id === e.target.value);
                  // Trocar de produto repõe o preço no de catálogo: o que a
                  // gestão escreveu era para o produto anterior.
                  updateLine(index, {
                    product_id: e.target.value,
                    preco: podeEditarPreco && novo ? String(priceOf(novo)) : undefined,
                  });
                }}
                className="min-w-0 flex-1 rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
              >
                {products.map((p) => (
                  <option key={p.id} value={p.id}>
                    {p.name} {p.sku ? `(${p.sku})` : ""} — {formatCurrency(priceOf(p))}
                  </option>
                ))}
              </select>

              <input
                type="number"
                min={1}
                value={line.quantity}
                onChange={(e) => updateLine(index, { quantity: Math.max(1, Number(e.target.value) || 1) })}
                className="w-20 rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
                aria-label="Quantidade"
              />

              {podeEditarPreco && (
                <input
                  type="number"
                  min={0}
                  step="0.01"
                  value={line.preco ?? ""}
                  onChange={(e) => updateLine(index, { preco: e.target.value })}
                  className="w-32 rounded-lg border border-[#D4A017]/40 bg-[#111111] px-3 py-2 text-sm text-[#FFD76A] focus:border-[#D4A017] focus:outline-none"
                  aria-label="Preço unitário praticado"
                  title="Preço unitário praticado nesta venda"
                />
              )}

              <span className="w-28 text-right text-sm text-[#D4A017]">
                {formatCurrency(precoDaLinha(line) * line.quantity)}
              </span>

              <button
                onClick={() => setLines((prev) => prev.filter((_, i) => i !== index))}
                className="text-[#A3A3A3] hover:text-[#DC2626]"
                aria-label="Remover linha"
              >
                <Trash2 className="h-4 w-4" />
              </button>
            </div>
          ))}
        </div>

        {podeEditarPreco && lines.length > 0 && (
          <p className="mb-4 text-[11px] leading-relaxed text-[#6F6F6F]">
            O campo a dourado é o{" "}
            <span className="text-[#FFD76A]">preço unitário praticado</span>. Deixe o valor de
            catálogo ou escreva o que combinou com o cliente — o total, a comissão e o saldo do
            colaborador saem todos deste número.
          </p>
        )}

        <button
          onClick={addLine}
          disabled={lines.length >= products.length}
          className="mb-6 inline-flex items-center gap-2 rounded-lg border border-[#404040] px-4 py-2 text-sm text-[#F5F5F5] transition hover:border-[#D4A017] hover:text-[#D4A017] disabled:opacity-50"
        >
          <Plus className="h-4 w-4" />
          Adicionar produto
        </button>

        <div className="mb-5 rounded-xl border border-[#2A2A2A] bg-[#141414] p-4">
          <p className="mb-3 text-[10px] uppercase tracking-wider text-[#8A8A8A]">
            Quem comprou
          </p>
          <div className="grid gap-3 sm:grid-cols-2">
            <input
              value={customerName}
              onChange={(e) => setCustomerName(e.target.value)}
              placeholder="Nome do cliente"
              className="rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none"
            />
            <input
              value={customerPhone}
              onChange={(e) => setCustomerPhone(e.target.value)}
              placeholder="Telefone (+244 9xx xxx xxx)"
              className="rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none"
            />
          </div>
          <p className="mt-2 text-[11px] leading-relaxed text-[#6F6F6F]">
            {customerPhone.trim() ? (
              <>
                Com o telefone, o cliente entra sozinho nos{" "}
                <span className="text-[#D4A017]">clientes conquistados</span>
                {colaboradorEscolhido ? ` de ${colaboradorEscolhido.nome}` : ""}: se já tiver
                conta fica logo associado; se ainda não tiver, fica na carteira como{" "}
                <span className="text-[#D4A017]">por activar</span>, com o nome, a compra e
                o valor — a conta abre-a ele quando quiser.
              </>
            ) : (
              <>
                O telefone é o que liga a compra a uma pessoa. Sem ele a venda fica registada à
                mesma, mas ninguém entra nos clientes conquistados.
              </>
            )}
          </p>
        </div>

        {podeDefinirEstado ? (
          <div className="mb-5 rounded-xl border border-[#4A3F1F] bg-[#241E0E]/60 p-4">
            <p className="mb-3 flex items-center gap-2 text-[10px] uppercase tracking-wider text-[#B9A15A]">
              <Clock3 className="h-3.5 w-3.5 text-[#D4A017]" />
              Estado da venda
            </p>

            <div className="grid gap-3 sm:grid-cols-2">
              {(
                [
                  { valor: "pago", titulo: "Pago", nota: "Valor recebido e confirmado." },
                  { valor: "nao_pago", titulo: "Não pago", nota: "Valor ainda por receber." },
                ] as const
              ).map((opcao) => {
                const activo = estado === opcao.valor;
                return (
                  <button
                    key={opcao.valor}
                    type="button"
                    onClick={() => setEstado(opcao.valor)}
                    aria-pressed={activo}
                    className={`rounded-lg border px-3 py-2.5 text-left transition ${
                      activo
                        ? "border-[#D4A017] bg-[#D4A017]/10 text-[#F5F5F5]"
                        : "border-[#404040] bg-[#111111] text-[#A3A3A3] hover:border-[#D4A017]/60"
                    }`}
                  >
                    <span className="block text-sm">{opcao.titulo}</span>
                    <span className="mt-0.5 block text-[11px] text-[#8A8A8A]">{opcao.nota}</span>
                  </button>
                );
              })}
            </div>

            <p className="mt-2 text-[11px] leading-relaxed text-[#8A8A8A]">
              A venda registada pela gestão não fica pendente de validação: nasce validada por si.
              Em «Não pago» fica a aguardar pagamento — confirme-o quando os valores entrarem.
            </p>
          </div>
        ) : (
          <div className="mb-5 rounded-xl border border-[#4A3F1F] bg-[#241E0E]/60 p-4">
            <p className="mb-2 flex items-center gap-2 text-[10px] uppercase tracking-wider text-[#B9A15A]">
              <Clock3 className="h-3.5 w-3.5 text-[#D4A017]" />
              Estado da venda
            </p>
            <p className="text-sm text-[#F5F5F5]">Pendente de validação</p>
            <p className="mt-1 text-[11px] leading-relaxed text-[#8A8A8A]">
              A venda fica à espera da gestão e ainda não conta como venda nem como comissão. A
              gestão valida o registo e confirma o pagamento quando os valores entrarem — quem
              regista não confirma nada sozinho.
            </p>
          </div>
        )}

        <div className="grid gap-3 sm:grid-cols-2">
          <select
            value={paymentMethod}
            onChange={(e) => setPaymentMethod(e.target.value)}
            className="rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] focus:border-[#D4A017] focus:outline-none"
          >
            <option value="cash">Numerário</option>
            <option value="transfer">Transferência</option>
            <option value="multicaixa">Multicaixa</option>
            <option value="other">Outro</option>
          </select>
          <input
            value={notes}
            onChange={(e) => setNotes(e.target.value)}
            placeholder="Observações"
            className="rounded-lg border border-[#404040] bg-[#111111] px-3 py-2 text-sm text-[#F5F5F5] placeholder:text-[#525252] focus:border-[#D4A017] focus:outline-none"
          />
        </div>

        <div className="mt-6 flex items-center justify-between border-t border-[#262626] pt-4">
          <span className="text-[#A3A3A3]">Total</span>
          <span className="text-lg font-medium text-[#D4A017]">{formatCurrency(total)}</span>
        </div>

        <button
          onClick={handleSubmit}
          disabled={saving}
          className="mt-4 inline-flex w-full items-center justify-center gap-2 rounded-lg bg-[#D4A017] py-3 font-medium text-[#111111] transition hover:bg-[#FFD76A] disabled:opacity-60"
        >
          {saving ? "A registar..." : "Registar venda"}
          {!saving && <Check className="h-4 w-4" />}
        </button>

        <p className="mt-3 text-xs text-[#525252]">
          O stock e os preços são validados no servidor. Vendas repetidas com a mesma referência
          não são duplicadas. O telefone é o cadastro do cliente: com ele, quem comprou passa a
          ser cliente conquistado — associado à carteira se já tiver conta, reservado com o nome
          e a compra se ainda não tiver.
        </p>
      </div>
    </main>
  );
}
