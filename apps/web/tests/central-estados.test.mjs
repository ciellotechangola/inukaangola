/**
 * ESTADOS FUNCIONAIS DO PEDIDO (0052/0053) — testes de comportamento.
 *
 *   pending ─▶ confirmed ─▶ preparing ─┬▶ ready_pickup ─▶ delivered ─▶ completed
 *                                      └▶ in_delivery ──▶ delivered ─▶ completed
 *
 * A gestão pode avançar para qualquer estado à frente no fluxo da modalidade
 * (saltando passos) — nunca só o passo imediato — mas não pode voltar atrás,
 * nem usar estados da outra modalidade, nem estados antigos descontinuados.
 * As travas de pagamento (0049) e de taxa (0048) continuam a valer.
 *
 * Corre com `node tests/central-estados.test.mjs`.
 */

import { proximosEstados } from "../src/lib/central-pedidos.ts";
import {
  ESTADOS_TODOS,
  FLUXO,
  PASSOS,
  ROTULO_ESTADO,
  indicePasso,
  normalizarEstado,
  opcoesEstadoEncomenda,
  podeConfirmarRecebimento,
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

console.log("\n1. Os oito estados funcionais existem");
check(
  "lista completa: pendente, confirmado, preparação, retirada, entrega, entregue, concluído, cancelado",
  igual(ESTADOS_TODOS, [
    "pending",
    "confirmed",
    "preparing",
    "ready_pickup",
    "in_delivery",
    "delivered",
    "completed",
    "cancelled",
  ])
);
check(
  "rótulos do fluxo único",
  ROTULO_ESTADO.pending === "Pendente" &&
    ROTULO_ESTADO.confirmed === "Confirmado" &&
    ROTULO_ESTADO.preparing === "Em preparação" &&
    ROTULO_ESTADO.ready_pickup === "Pronto para retirada" &&
    ROTULO_ESTADO.in_delivery === "Em entrega" &&
    ROTULO_ESTADO.delivered === "Entregue" &&
    ROTULO_ESTADO.completed === "Concluído" &&
    ROTULO_ESTADO.cancelled === "Cancelado"
);

console.log("\n2. Pendente — todos os estados à frente, não só Confirmado");
check(
  "retirada: pending -> confirmed, preparing, ready_pickup, delivered, completed, cancelled",
  igual(valores(encomenda({ modalidade: "pickup" })), [
    "confirmed",
    "preparing",
    "ready_pickup",
    "delivered",
    "completed",
    "cancelled",
  ]),
  JSON.stringify(valores(encomenda({ modalidade: "pickup" })))
);
check(
  "entrega: pending -> confirmed, preparing, in_delivery, delivered, completed, cancelled",
  igual(valores(encomenda({ modalidade: "delivery" })), [
    "confirmed",
    "preparing",
    "in_delivery",
    "delivered",
    "completed",
    "cancelled",
  ]),
  JSON.stringify(valores(encomenda({ modalidade: "delivery" })))
);

console.log("\n3. Retirada na loja — fluxo independente");
check(
  "confirmed -> preparing, ready_pickup, delivered, completed, cancelled",
  igual(valores(encomenda({ estado: "confirmed", modalidade: "pickup" })), [
    "preparing",
    "ready_pickup",
    "delivered",
    "completed",
    "cancelled",
  ])
);
check(
  "preparing -> ready_pickup, delivered, completed, cancelled",
  igual(valores(encomenda({ estado: "preparing", modalidade: "pickup" })), [
    "ready_pickup",
    "delivered",
    "completed",
    "cancelled",
  ])
);
check(
  "ready_pickup -> delivered, completed, cancelled",
  igual(valores(encomenda({ estado: "ready_pickup", modalidade: "pickup" })), [
    "delivered",
    "completed",
    "cancelled",
  ])
);
check(
  "delivered -> completed (sem cancelar)",
  igual(valores(encomenda({ estado: "delivered", modalidade: "pickup" })), ["completed"])
);
check(
  "retirada nunca oferece «em entrega» nem estados antigos",
  FLUXO.pickup.every((estado) =>
    !valores(encomenda({ estado, modalidade: "pickup" })).some((v) =>
      ["in_delivery", "picked_up", "shipped", "in_transit", "arrived"].includes(v)
    )
  )
);

console.log("\n4. Entrega ao cliente — fluxo independente");
check(
  "confirmed -> preparing, in_delivery, delivered, completed, cancelled",
  igual(valores(encomenda({ estado: "confirmed", modalidade: "delivery" })), [
    "preparing",
    "in_delivery",
    "delivered",
    "completed",
    "cancelled",
  ])
);
check(
  "preparing -> in_delivery, delivered, completed, cancelled",
  igual(valores(encomenda({ estado: "preparing", modalidade: "delivery" })), [
    "in_delivery",
    "delivered",
    "completed",
    "cancelled",
  ])
);
check(
  "in_delivery -> delivered, completed (sem cancelar)",
  igual(valores(encomenda({ estado: "in_delivery", modalidade: "delivery" })), [
    "delivered",
    "completed",
  ])
);
check(
  "entrega nunca oferece «pronto para retirada» nem estados antigos",
  FLUXO.delivery.every((estado) =>
    !valores(encomenda({ estado, modalidade: "delivery" })).some((v) =>
      ["ready_pickup", "picked_up", "shipped", "in_transit", "arrived"].includes(v)
    )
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

console.log("\n5. Travas de pagamento (0049) e taxa (0048)");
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
    "antecipado pago deixa avançar",
    igual(r.opcoes.map((o) => o.valor), [
      "preparing",
      "ready_pickup",
      "delivered",
      "completed",
      "cancelled",
    ]),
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
    "taxa por definir deixa preparar mas não expedir",
    igual(r.opcoes.map((o) => o.valor), ["preparing", "cancelled"]),
    JSON.stringify(r.opcoes)
  );
  check("explica a taxa em falta", /taxa/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({ estado: "preparing", modalidade: "delivery", taxaPorDefinir: true })
  );
  check(
    "preparing com taxa pendente só deixa cancelar",
    igual(r.opcoes.map((o) => o.valor), ["cancelled"]),
    JSON.stringify(r.opcoes)
  );
  check("explica a taxa em falta", /taxa/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({ estado: "in_delivery", modalidade: "delivery", taxaPorDefinir: true })
  );
  check("taxa pendente em entrega bloqueia entregue/concluído", r.opcoes.length === 0);
  check("explica a taxa em falta", /taxa/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({ estado: "preparing", modalidade: "pickup", taxaPorDefinir: true })
  );
  check(
    "taxa pendente não afecta retirada na loja",
    igual(r.opcoes.map((o) => o.valor), ["ready_pickup", "delivered", "completed", "cancelled"]),
    JSON.stringify(r.opcoes)
  );
  check("retirada não tem bloqueio de taxa", r.bloqueio === null, r.bloqueio);
}

console.log("\n6. Encomendas fechadas, passos e pedidos de grosso");
check(
  "completed não tem próximos estados",
  valores(encomenda({ estado: "completed", modalidade: "pickup" })).length === 0
);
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

console.log("\n7. Dropdown do gestor — todos os estados visíveis");
function paraTransicao(over = {}) {
  return {
    status: "pending",
    delivery_method: "pickup",
    financial_status: "PAGAMENTO_COMBINADO",
    payment_policy: "pagamento_combinado",
    delivery_fee_pendente: false,
    total_confirmacao_pendente: false,
    ...over,
  };
}
{
  const { opcoes } = opcoesEstadoEncomenda(
    paraTransicao({ status: "pending", delivery_method: "pickup" })
  );
  check(
    "retirada mostra os 7 estados da modalidade",
    igual(opcoes.map((o) => o.valor), [
      "pending",
      "confirmed",
      "preparing",
      "ready_pickup",
      "delivered",
      "completed",
      "cancelled",
    ]),
    JSON.stringify(opcoes.map((o) => o.valor))
  );
  check(
    "o actual está marcado e não é escolhido como destino",
    opcoes[0].actual && !opcoes[0].permitido
  );
  check(
    "todos os estados à frente estão permitidos (inclui cancelar)",
    opcoes.slice(1).every((o) => o.permitido)
  );
}
{
  const { opcoes } = opcoesEstadoEncomenda(
    paraTransicao({ status: "pending", delivery_method: "delivery" })
  );
  const vals = opcoes.map((o) => o.valor);
  check(
    "entrega mostra in_delivery e não ready_pickup",
    vals.includes("in_delivery") && !vals.includes("ready_pickup"),
    JSON.stringify(vals)
  );
  check(
    "entrega mostra pending, confirmed, preparing, in_delivery, delivered, completed, cancelled",
    igual(vals, [
      "pending",
      "confirmed",
      "preparing",
      "in_delivery",
      "delivered",
      "completed",
      "cancelled",
    ]),
    JSON.stringify(vals)
  );
}
{
  const { opcoes, bloqueio } = opcoesEstadoEncomenda(
    paraTransicao({
      status: "confirmed",
      delivery_method: "pickup",
      financial_status: "AGUARDA_PAGAMENTO",
      payment_policy: "pagamento_antecipado",
    })
  );
  const permitidos = opcoes.filter((o) => o.permitido).map((o) => o.valor);
  check("bloqueado só permite cancelar", igual(permitidos, ["cancelled"]), JSON.stringify(permitidos));
  check(
    "mostra os estados antigos como não permitidos",
    opcoes.filter((o) => !o.actual && !o.permitido).length === 5
  );
  check("explica o bloqueio", /pagamento/i.test(bloqueio ?? ""), bloqueio);
}
{
  const { opcoes } = opcoesEstadoEncomenda(
    paraTransicao({ status: "delivered", delivery_method: "pickup" })
  );
  const permitidos = opcoes.filter((o) => o.permitido).map((o) => o.valor);
  check("entregue só permite concluído", igual(permitidos, ["completed"]), JSON.stringify(permitidos));
}

console.log("\n8. «Confirmo que recebi» — opcional, a partir de Entregue");
check("disponível em Entregue", podeConfirmarRecebimento("delivered", null) === true);
check("disponível em Concluído", podeConfirmarRecebimento("completed", null) === true);
check("indisponível antes de Entregue", podeConfirmarRecebimento("preparing", null) === false);
check("indisponível em Cancelado", podeConfirmarRecebimento("cancelled", null) === false);
check(
  "desaparece depois de confirmado",
  podeConfirmarRecebimento("delivered", "2026-12-17T10:00:00Z") === false
);

console.log(`\n${ok} ok, ${falhas} falhas`);
process.exit(falhas > 0 ? 1 : 0);
