/**
 * AS TRANSIÇÕES DA CENTRAL DE PEDIDOS — testes de comportamento.
 *
 * A Central oferecia todos os estados em qualquer momento e a base recusava
 * quase todos («Transição de estado inválida: pending → preparing»). Aqui
 * fixa-se a regra: a lista de opções é só a das transições que
 * `update_order_status()` aceita, já com as travas de pagamento e de taxa.
 *
 * Corre com `node tests/central-estados.test.mjs`.
 */

import { proximosEstados } from "../src/lib/central-pedidos.ts";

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

console.log("\n1. Pendente — só confirmar ou cancelar");
check(
  "levantamento: pending -> confirmed, cancelled",
  JSON.stringify(valores(encomenda({ modalidade: "pickup" }))) ===
    JSON.stringify(["confirmed", "cancelled"]),
  JSON.stringify(valores(encomenda({ modalidade: "pickup" })))
);
check(
  "entrega: pending -> confirmed, cancelled",
  JSON.stringify(valores(encomenda({ modalidade: "delivery" }))) ===
    JSON.stringify(["confirmed", "cancelled"]),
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

console.log("\n2. Levantamento na delegação");
check(
  "confirmed -> preparing, cancelled",
  JSON.stringify(valores(encomenda({ estado: "confirmed", modalidade: "pickup" }))) ===
    JSON.stringify(["preparing", "cancelled"])
);
check(
  "preparing -> ready_pickup, cancelled",
  JSON.stringify(valores(encomenda({ estado: "preparing", modalidade: "pickup" }))) ===
    JSON.stringify(["ready_pickup", "cancelled"])
);
check(
  "ready_pickup -> delivered, cancelled",
  JSON.stringify(valores(encomenda({ estado: "ready_pickup", modalidade: "pickup" }))) ===
    JSON.stringify(["delivered", "cancelled"])
);
check(
  "levantamento não oferece estados de transporte",
  !valores(encomenda({ estado: "confirmed", modalidade: "pickup" })).some((v) =>
    ["picked_up", "shipped", "in_transit", "in_delivery", "arrived"].includes(v)
  )
);

console.log("\n3. Entrega ao domicílio");
check(
  "preparing -> picked_up, in_delivery, cancelled",
  JSON.stringify(valores(encomenda({ estado: "preparing", modalidade: "delivery" }))) ===
    JSON.stringify(["picked_up", "in_delivery", "cancelled"])
);
check(
  "picked_up -> shipped, cancelled",
  JSON.stringify(valores(encomenda({ estado: "picked_up", modalidade: "delivery" }))) ===
    JSON.stringify(["shipped", "cancelled"])
);
check(
  "shipped -> in_transit",
  JSON.stringify(valores(encomenda({ estado: "shipped", modalidade: "delivery" }))) ===
    JSON.stringify(["in_transit"])
);
check(
  "in_transit -> arrived",
  JSON.stringify(valores(encomenda({ estado: "in_transit", modalidade: "delivery" }))) ===
    JSON.stringify(["arrived"])
);
check(
  "arrived -> delivered",
  JSON.stringify(valores(encomenda({ estado: "arrived", modalidade: "delivery" }))) ===
    JSON.stringify(["delivered"])
);
check(
  "entrega não oferece ready_pickup",
  !valores(encomenda({ estado: "preparing", modalidade: "delivery" })).includes(
    "ready_pickup"
  )
);

console.log("\n4. Travas de pagamento (0049)");
{
  const r = proximosEstados(
    encomenda({
      estado: "confirmed",
      financeiro: "AGUARDA_PAGAMENTO",
      politicaPagamento: "pagamento_antecipado",
    })
  );
  check("antecipado por pagar só deixa cancelar", JSON.stringify(r.opcoes.map((o) => o.valor)) === JSON.stringify(["cancelled"]), JSON.stringify(r.opcoes));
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
    JSON.stringify(r.opcoes.map((o) => o.valor)) === JSON.stringify(["preparing", "cancelled"]),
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
  check("rejeitado só deixa cancelar", JSON.stringify(r.opcoes.map((o) => o.valor)) === JSON.stringify(["cancelled"]), JSON.stringify(r.opcoes));
  check("explica o comprovativo rejeitado", /comprovativo/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(encomenda({ estado: "confirmed", totalPorConfirmar: true }));
  check("total pendente só deixa cancelar", JSON.stringify(r.opcoes.map((o) => o.valor)) === JSON.stringify(["cancelled"]), JSON.stringify(r.opcoes));
  check("explica o novo total", /novo total/i.test(r.bloqueio ?? ""), r.bloqueio);
}
{
  const r = proximosEstados(
    encomenda({
      estado: "preparing",
      modalidade: "delivery",
      taxaPorDefinir: true,
    })
  );
  const vals = r.opcoes.map((o) => o.valor);
  check("taxa por definir não impede preparing", vals.includes("preparing") || vals.includes("picked_up") || vals.includes("in_delivery"), JSON.stringify(vals));
  check("taxa por definir tira shipped", !vals.includes("shipped"), JSON.stringify(vals));
}
{
  const r = proximosEstados(
    encomenda({ estado: "picked_up", modalidade: "delivery", taxaPorDefinir: true })
  );
  check("taxa por definir bloqueia expedição", !r.opcoes.some((o) => o.valor === "shipped"), JSON.stringify(r.opcoes));
  check("explica a taxa em falta", /taxa/i.test(r.bloqueio ?? ""), r.bloqueio);
}

console.log("\n5. Encomendas fechadas e pedidos de grosso");
check(
  "delivered não tem próximos estados",
  valores(encomenda({ estado: "delivered", modalidade: "delivery" })).length === 0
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

console.log(`\n${ok} ok, ${falhas} falhas`);
process.exit(falhas > 0 ? 1 : 0);
