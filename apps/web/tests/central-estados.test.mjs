/**
 * FLUXO ÚNICO DE ESTADOS DA ENCOMENDA (0052) — testes de comportamento.
 *
 *   pending ─▶ confirmed ─▶ preparing ─┬▶ ready_pickup ─▶ delivered ─▶ completed
 *                                      └▶ in_delivery ──▶ delivered ─▶ completed
 *
 * A interface nunca pode oferecer um estado que `update_order_status()` recusa:
 * um só fluxo, com `ready_pickup` só na retirada, `in_delivery` só na entrega,
 * travas de pagamento (0049) e de taxa de entrega (0048).
 *
 * Corre com `node tests/central-estados.test.mjs`.
 */

import { proximosEstados } from "../src/lib/central-pedidos.ts";
import {
  PASSOS,
  ROTULO_ESTADO,
  indicePasso,
  normalizarEstado,
} from "../src/lib/estados-encomenda.ts";

let ok = 0;
let falhas = 0;

function check(nome, condicao, extra) {
  if (condicao) {
    ok++;
    console.log(`  ok      ${nome}`);
  } else {
    falhas++;
    console.log(`  FALHOU  ${nome}${extra ? ` -> ${extra}` : ""}`);
  }
}

function encomenda(over = {}) {
  return {
    origem: "site",
    id: "x",
    referencia: "ENC-1",
    estado: "pending",
    valor: 0,
    unidades: 1,
    criadoEm: "2026-12-17T00:00:00Z",
    cliente: "Cliente",
    telefone: null,
    provincia: "Uíge",
    mensagem: null,
    resposta: null,
    itens: [],
    historico: [],
    tipoConta: "cliente",
    rastreio: null,
    financeiro: "PAGAMENTO_COMBINADO",
    politicaPagamento: "pagamento_combinado",
    modalidade: "pickup",
    taxaPorDefinir: false,
    totalPorConfirmar: false,
    ...over,
  };
}

const valores = (p) => proximosEstados(p).opcoes.map((o) => o.valor);
const igual = (a, b) => JSON.stringify(a) === JSON.stringify(b);

console.log("\n1. Pendente — só confirmar ou cancelar");
check(
  "retirada: pending -> confirmed, cancelled",
  igual(valores(encomenda({ modalidade: "pickup" })), ["confirmed", "cancelled"]),
  JSON.stringify(valores(encomenda({ modalidade: "pickup" })))
);
check(
  "entrega: pending -> confirmed, cancelled",
  igual(valores(encomenda({ modalidade: "delivery" })), ["confirmed", "cancelled"]),
  JSON.stringify(valores(encomenda({ modalidade: "delivery" })))
);
check(
  "não oferece preparing a partir de pending",
  !valores(encomenda()).includes("preparing")
);
check(
  "não oferece ready_pickup a partir de pending",
  !valores(encomenda()).includes("ready_pickup")
);

console.log("\n2. Retirada na loja — fluxo independente");
check(
  "confirmed -> preparing, cancelled",
  igual(valores(encomenda({ estado: "confirmed", modalidade: "pickup" })), [
    "preparing",
    "cancelled",
  ])
);
check(
  "preparing -> ready_pickup, cancelled",
  igual(valores(encomenda({ estado: "preparing", modalidade: "pickup" })), [
    "ready_pickup",
    "cancelled",
  ])
);
check(
  "ready_pickup -> delivered, cancelled",
  igual(valores(encomenda({ estado: "ready_pickup", modalidade: "pickup" })), [
    "delivered",
    "cancelled",
  ])
);
check(
  "delivered -> completed (sem cancelar)",
  igual(valores(encomenda({ estado: "delivered", modalidade: "pickup" })), ["completed"])
);
check(
  "completed -> fechada",
  valores(encomenda({ estado: "completed", modalidade: "pickup" })).length === 0
);
check(
  "retirada nunca oferece estados de entrega",
  !valores(encomenda({ estado: "confirmed", modalidade: "pickup" })).some((v) =>
    ["picked_up", "shipped", "in_transit", "in_delivery", "arrived"].includes(v)
  )
);

console.log("\n3. Entrega ao cliente — fluxo independente");
check(
  "confirmed -> preparing, cancelled",
  igual(valores(encomenda({ estado: "confirmed", modalidade: "delivery" })), [
    "preparing",
    "cancelled",
  ])
);
check(
  "preparing -> in_delivery, cancelled",
  igual(valores(encomenda({ estado: "preparing", modalidade: "delivery" })), [
    "in_delivery",
    "cancelled",
  ])
);
check(
  "in_delivery -> delivered (sem cancelar)",
  igual(valores(encomenda({ estado: "in_delivery", modalidade: "delivery" })), ["delivered"])
);
check(
  "delivered -> completed",
  igual(valores(encomenda({ estado: "delivered", modalidade: "delivery" })), ["completed"])
);
check(
  "entrega nunca oferece ready_pickup",
  !valores(encomenda({ estado: "preparing", modalidade: "delivery" })).includes("ready_pickup")
);
check(
  "estados descontinuados não aparecem",
  !valores(encomenda({ estado: "preparing", modalidade: "delivery" })).some((v) =>
    ["picked_up", "shipped", "in_transit", "arrived"].includes(v)
  )
);
check(
  "estado antigo é lido no fluxo novo (picked_up -> in_delivery)",
  normalizarEstado("picked_up", "delivery") === "in_delivery" &&
    normalizarEstado("arrived", "delivery") === "in_delivery" &&
    normalizarEstado("shipped", "pickup") === "ready_pickup"
);
check(
  "in_delivery em retirada é lido como ready_pickup",
  valores(encomenda({ estado: "in_delivery", modalidade: "pickup" })).includes("delivered")
);

console.log("\n4. Travas de pagamento (0049) e taxa (0048)");
{
  const r = proximosEstados(
    encomenda({
      estado: "confirmed",
      financeiro: "AGUARDA_PAGAMENTO",
      politicaPagamento: "pagamento_antecipado",
    })
  );
  check(
    "antecipado por pagar só deixa cancelar",
    igual(r.opcoes.map((o) => o.valor), ["cancelled"]),
    JSON.stringify(r.opcoes)
  );
  check("explica que falta validar o pagamento", /pagamento/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({
      estado: "confirmed",
      financeiro: "PAGO_CONFIRMADO",
      politicaPagamento: "pagamento_antecipado",
    })
  );
  check(
    "antecipado pago já prepara",
    igual(r.opcoes.map((o) => o.valor), ["preparing", "cancelled"]),
    JSON.stringify(r.opcoes)
  );
  check("sem bloqueio quando pago", r.bloqueio === null, r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({
      estado: "confirmed",
      financeiro: "PAGAMENTO_REJEITADO",
      politicaPagamento: "pagamento_antecipado",
    })
  );
  check(
    "rejeitado só deixa cancelar",
    igual(r.opcoes.map((o) => o.valor), ["cancelled"]),
    JSON.stringify(r.opcoes)
  );
  check("explica o comprovativo rejeitado", /comprovativo/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(encomenda({ estado: "confirmed", totalPorConfirmar: true }));
  check(
    "total pendente só deixa cancelar",
    igual(r.opcoes.map((o) => o.valor), ["cancelled"]),
    JSON.stringify(r.opcoes)
  );
  check("explica o novo total", /novo total/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({ estado: "confirmed", modalidade: "delivery", taxaPorDefinir: true })
  );
  check(
    "taxa por definir não impede confirmar -> preparar",
    valores(encomenda({ estado: "confirmed", modalidade: "delivery", taxaPorDefinir: true })).includes(
      "preparing"
    )
  );
  check("confirmed com taxa pendente não tem bloqueio ainda", r.bloqueio === null, r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({ estado: "preparing", modalidade: "delivery", taxaPorDefinir: true })
  );
  const vals = r.opcoes.map((o) => o.valor);
  check("taxa por definir bloqueia «em entrega»", !vals.includes("in_delivery"), JSON.stringify(vals));
  check("só resta cancelar", igual(vals, ["cancelled"]), JSON.stringify(vals));
  check("explica a taxa em falta", /taxa/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({ estado: "in_delivery", modalidade: "delivery", taxaPorDefinir: true })
  );
  check("taxa por definir bloqueia «entregue»", !r.opcoes.some((o) => o.valor === "delivered"));
  check("explica a taxa em falta", /taxa/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(encomenda({ estado: "preparing", modalidade: "pickup", taxaPorDefinir: true }));
  check(
    "taxa pendente não afecta retirada na loja",
    igual(r.opcoes.map((o) => o.valor), ["ready_pickup", "cancelled"]),
    JSON.stringify(r.opcoes)
  );
}

console.log("\n5. Encomendas fechadas, passos e pedidos de grosso");
check(
  "cancelled não tem próximos estados",
  valores(encomenda({ estado: "cancelled" })).length === 0
);
check(
  "fechada explica-se",
  /fechada/i.test(proximosEstados(encomenda({ estado: "completed" })).bloqueio ?? "")
);
check(
  "grosso mantém a lista própria",
  valores(encomenda({ origem: "grosso", estado: "novo" })).includes("cotado")
);
check(
  "grosso mantém o estado actual na lista",
  valores(encomenda({ origem: "grosso", estado: "novo" })).includes("novo")
);
check(
  "passos da retirada: confirmed, preparing, ready_pickup, delivered, completed",
  igual(
    PASSOS.pickup.map((p) => p.estado),
    ["confirmed", "preparing", "ready_pickup", "delivered", "completed"]
  )
);
check(
  "passos da entrega: confirmed, preparing, in_delivery, delivered, completed",
  igual(
    PASSOS.delivery.map((p) => p.estado),
    ["confirmed", "preparing", "in_delivery", "delivered", "completed"]
  )
);
check("pending fica antes do primeiro passo", indicePasso("pending", "pickup") === -1);
check("preparing é o 2.º passo (índice 1)", indicePasso("preparing", "delivery") === 1);
check("completed é o último passo", indicePasso("completed", "pickup") === 4);
check("cancelado não tem passo", indicePasso("cancelled", "pickup") === -1);
check(
  "rótulos do fluxo único",
  ROTULO_ESTADO.pending === "Pedido registado" &&
    ROTULO_ESTADO.confirmed === "Confirmado" &&
    ROTULO_ESTADO.preparing === "Em preparação" &&
    ROTULO_ESTADO.ready_pickup === "Pronto para retirada" &&
    ROTULO_ESTADO.in_delivery === "Em entrega" &&
    ROTULO_ESTADO.delivered === "Entregue" &&
    ROTULO_ESTADO.completed === "Concluído" &&
    ROTULO_ESTADO.cancelled === "Cancelado"
);

console.log(`\n${ok} ok, ${falhas} falhas`);
process.exit(falhas > 0 ? 1 : 0);
