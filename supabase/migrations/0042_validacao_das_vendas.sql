-- =============================================================================
-- 0042 — VALIDAÇÃO DA VENDA PELA GESTÃO
-- =============================================================================
--  O QUE SE PEDIU
--    O colaborador regista a venda, mas ela não conta: fica «Pendente de
--    Validação». A gestão analisa o registo, valida-o e só confirma o pagamento
--    depois de os valores entrarem de facto. A comissão só existe para vendas
--    validadas. Cada alteração fica com autor e data/hora. O colaborador não
--    confirma nada sozinho.
--
--  OS CINCO ESTADOS (`sales.estado_venda`)
--    pendente_validacao  registada, à espera da gestão — não conta como venda,
--                        não gera comissão, não mexe em saldos.
--    validada            a gestão aprovou o registo. O dinheiro ainda não
--                        entrou: é a venda «a aguardar pagamento».
--    pendente_pagamento  uma venda que já esteve paga e cujo pagamento foi
--                        reaberto. Conta exactamente como «validada».
--    pago                os valores entraram. Só aqui a comissão é dinheiro
--                        confirmado.
--    rejeitada           a gestão recusou o registo. O stock que saiu no
--                        registo volta ao inventário.
--
--  DECISÕES DO DONO (perguntadas e respondidas)
--    1. Validar já deixa a venda a aguardar pagamento — não há passo
--       intermédio. Um clique valida, outro confirma o pagamento.
--    2. Todas as vendas nascem «Pendente de Validação», incluindo as
--       registadas pela gestão e as do balcão da loja.
--    3. Rejeitar devolve o stock ao inventário, com movimento de entrada.
--
--  COMO O RESTO DO SISTEMA CONTINUA A FUNCIONAR
--    `sales.payment_status` e `sales.status` continuam a existir e a ser
--    lidos por 40+ funções antigas. Um gatilho passa a escrevê-los a partir do
--    estado: `pago` ⇔ `payment_status = 'paid'`; tudo o resto é `pending`.
--    Assim nenhuma leitura antiga precisa de saber que o estado existe — e
--    uma venda por validar nunca é lida como paga.
--
--    As leituras de CONTAGEM (estatísticas, painéis, relatórios) passam a ler
--    `public.vendas_validadas`, uma vista com as vendas já validadas. As de
--    DINHEIRO e a fila da gestão são reescritas à mão.
--
--  ARMADILHA PARA QUEM VIER A SEGUIR
--    `vendas_validadas` é `SELECT * FROM public.sales`. Se uma migração
--    futura acrescentar uma coluna a `sales`, tem de recriar a vista
--    (`DROP VIEW` + `CREATE VIEW`) — senão as funções que a leem deixam de ver
--    a coluna nova.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 0. «CONTA OU NÃO CONTA»
-- -----------------------------------------------------------------------------
-- Uma função pequena para não repetir a lista de estados em trinta sítios.
CREATE OR REPLACE FUNCTION public.venda_conta(p_estado text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $$
  SELECT COALESCE(p_estado, 'validada') IN ('validada', 'pendente_pagamento', 'pago');
$$;

COMMENT ON FUNCTION public.venda_conta(text) IS
  'True quando a venda já passou pela validação da gestão (e por isso conta como venda e como comissão).';


-- -----------------------------------------------------------------------------
-- 1. O ESTADO NA VENDA
-- -----------------------------------------------------------------------------
-- A coluna entra SEM default e só depois se preenche: é isso que torna o
-- preenchimento idempotente. Numa segunda corrida não há nenhuma linha a NULL,
-- e as vendas que entretanto nasceram «por validar» não são convertidas.
ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS estado_venda    text,
  ADD COLUMN IF NOT EXISTS validada_em     timestamptz,
  ADD COLUMN IF NOT EXISTS validada_por    uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS rejeitada_em    timestamptz,
  ADD COLUMN IF NOT EXISTS rejeitada_por   uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS motivo_rejeicao text;

-- As vendas que já existiam foram validadas pela própria história: contaram
-- nos saldos, nas metas e nas comissões. Nenhuma pode voltar atrás.
UPDATE public.sales
SET estado_venda = CASE WHEN payment_status = 'paid' THEN 'pago' ELSE 'validada' END,
    validada_em  = COALESCE(payment_confirmed_at, created_at)
WHERE estado_venda IS NULL;

ALTER TABLE public.sales ALTER COLUMN estado_venda SET DEFAULT 'pendente_validacao';
ALTER TABLE public.sales ALTER COLUMN estado_venda SET NOT NULL;

ALTER TABLE public.sales DROP CONSTRAINT IF EXISTS sales_estado_venda_check;
ALTER TABLE public.sales ADD CONSTRAINT sales_estado_venda_check
  CHECK (estado_venda IN (
    'pendente_validacao', 'validada', 'pendente_pagamento', 'pago', 'rejeitada'
  ));

CREATE INDEX IF NOT EXISTS idx_sales_estado_venda
  ON public.sales (estado_venda, created_at DESC);

-- A fila de trabalho da gestão: «o que está por validar nesta província».
CREATE INDEX IF NOT EXISTS idx_sales_por_validar
  ON public.sales (provincia_id, created_at DESC)
  WHERE estado_venda = 'pendente_validacao';

COMMENT ON COLUMN public.sales.estado_venda IS
  'pendente_validacao | validada | pendente_pagamento | pago | rejeitada. Ver 0042.';
COMMENT ON COLUMN public.sales.motivo_rejeicao IS
  'Porquê a gestão rejeitou o registo. Obrigatório ao rejeitar.';


-- -----------------------------------------------------------------------------
-- 2. O MOVIMENTO DE STOCK SABE DE ONDE SAIU
-- -----------------------------------------------------------------------------
-- Rejeitar uma venda devolve o stock. Para devolver exactamente o que saiu, o
-- movimento tem de apontar para a linha de inventário que foi mexida — sem
-- isto,havia casos (produto com linha de sede e linha de loja) em que a
-- devolução podia cair na linha errada.
ALTER TABLE public.inventory_movements
  ADD COLUMN IF NOT EXISTS inventory_id uuid
    REFERENCES public.inventory(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_movements_inventory
  ON public.inventory_movements (inventory_id);

CREATE INDEX IF NOT EXISTS idx_movements_reference
  ON public.inventory_movements (reference);


-- -----------------------------------------------------------------------------
-- 3. SINCRONIA COM AS COLUNAS ANTIGAS + A GUARDA
-- -----------------------------------------------------------------------------
-- Um só gatilho faz duas coisas:
--   · escreve `payment_status` a partir do estado, para as leituras antigas
--     continuarem certaintes;
--   · recusa que alguém que não é gestão mude o estado, o pagamento ou o
--     cancelamento de uma venda. As RPC são SECURITY DEFINER e por isso não
--     passam pela RLS — a regra tem de estar aqui, senão não estava em lado
--     nenhum.
CREATE OR REPLACE FUNCTION public.sale_estado_sincroniza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NOT public.is_manager() THEN
    IF NEW.estado_venda    IS DISTINCT FROM OLD.estado_venda
       OR NEW.payment_status IS DISTINCT FROM OLD.payment_status
       OR NEW.status         IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Só a gestão altera o estado de uma venda.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Só uma venda «paga» é paga. Tudo o resto está por receber — incluindo o
  -- que está por validar, que não pode entrar em nenhum saldo.
  IF NEW.estado_venda = 'pago' THEN
    NEW.payment_status       := 'paid';
    NEW.payment_confirmed_at := COALESCE(NEW.payment_confirmed_at, now());
    NEW.payment_confirmed_by := COALESCE(NEW.payment_confirmed_by, auth.uid());
  ELSE
    NEW.payment_status       := 'pending';
    NEW.payment_confirmed_at := NULL;
    NEW.payment_confirmed_by := NULL;
  END IF;

  -- Quem validou, quem rejeitou, e quando.
  IF TG_OP = 'UPDATE' AND NEW.estado_venda IS DISTINCT FROM OLD.estado_venda THEN
    IF NEW.estado_venda = 'validada' THEN
      NEW.validada_em     := now();
      NEW.validada_por    := auth.uid();
      NEW.rejeitada_em    := NULL;
      NEW.rejeitada_por   := NULL;
      NEW.motivo_rejeicao := NULL;
    ELSIF NEW.estado_venda = 'rejeitada' THEN
      NEW.rejeitada_em  := now();
      NEW.rejeitada_por := auth.uid();
    ELSIF NEW.estado_venda = 'pendente_validacao' THEN
      NEW.validada_em   := NULL;
      NEW.validada_por  := NULL;
      NEW.rejeitada_em  := NULL;
      NEW.rejeitada_por := NULL;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sale_estado ON public.sales;
CREATE TRIGGER trg_sale_estado
BEFORE INSERT OR UPDATE ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.sale_estado_sincroniza();


-- -----------------------------------------------------------------------------
-- 4. A COMISSÃO SÓ NASCE DEPOIS DA VALIDAÇÃO
-- -----------------------------------------------------------------------------
-- O `fill_commission` da 0008 criava uma comissão para todas as vendas. Agora:
--   · por validar → não há linha nenhuma em `sale_commissions`;
--   · rejeitada ou anulada → a comissão fica anulada (como sempre);
--   · validada / a aguardar / paga → a comissão de sempre, calculada sobre o
--     total praticado.
CREATE OR REPLACE FUNCTION public.fill_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rate numeric(5,4);
BEGIN
  IF TG_OP = 'UPDATE'
     AND NEW.status       IS NOT DISTINCT FROM OLD.status
     AND NEW.total_amount IS NOT DISTINCT FROM OLD.total_amount
     AND NEW.seller_id    IS NOT DISTINCT FROM OLD.seller_id
     AND NEW.estado_venda IS NOT DISTINCT FROM OLD.estado_venda THEN
    RETURN NEW;
  END IF;

  v_rate := public.taxa_comissao_efetiva(NEW.seller_id);

  -- Anulada ou rejeitada: não vale nada.
  IF NEW.status = 'cancelled' OR NEW.estado_venda = 'rejeitada' THEN
    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
    VALUES
      (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate, 0, 'cancelled')
    ON CONFLICT (sale_id) DO UPDATE
      SET status = 'cancelled', amount = 0, base_amount = EXCLUDED.base_amount,
          updated_at = now()
      WHERE c.status <> 'paid';   -- uma comissão já paga não se anula sozinha
    RETURN NEW;
  END IF;

  -- Por validar: não há comissão. Se já existia (a validação foi reaberta),
  -- anula-se a que lá estava.
  IF NOT public.venda_conta(NEW.estado_venda) THEN
    UPDATE public.sale_commissions c
       SET status = 'cancelled', amount = 0, base_amount = NEW.total_amount,
           updated_at = now()
     WHERE c.sale_id = NEW.id AND c.status <> 'paid';
    RETURN NEW;
  END IF;

  INSERT INTO public.sale_commissions AS c
    (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
  VALUES
    (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate,
     round(NEW.total_amount * v_rate, 2), 'pending')
  ON CONFLICT (sale_id) DO UPDATE
    SET seller_id = EXCLUDED.seller_id,
        provincia_id = EXCLUDED.provincia_id,
        base_amount = EXCLUDED.base_amount,
        rate = EXCLUDED.rate,
        amount = EXCLUDED.amount,
        -- uma comissão anulada por rejeição volta a valer quando a venda é
        -- validada outra vez
        status = 'pending',
        updated_at = now()
    WHERE c.status IN ('pending', 'cancelled');  -- paga fica como está

  RETURN NEW;
END;
$$;

-- O gatilho da 0006 só reage a `status`, `total_amount` e `seller_id`. Sem
-- acrescentar o estado, validar uma venda não criava comissão nenhuma — a
-- coluna nova ficava fora da lista e o gatilho nem era chamado.
DROP TRIGGER IF EXISTS trg_fill_commission ON public.sales;
CREATE TRIGGER trg_fill_commission
AFTER INSERT OR UPDATE OF status, total_amount, seller_id, estado_venda ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.fill_commission();


-- -----------------------------------------------------------------------------
-- 5. O LIVRO DE ALTERAÇÕES GANHA OS NOVOS ACONTECIMENTOS
-- -----------------------------------------------------------------------------
ALTER TABLE public.sale_events DROP CONSTRAINT IF EXISTS sale_event_tipo_valido;
ALTER TABLE public.sale_events ADD CONSTRAINT sale_event_tipo_valido
  CHECK (tipo IN (
    'registo', 'validacao', 'rejeicao', 'validacao_reaberta',
    'pagamento_pendente', 'pagamento_confirmado', 'pagamento_reaberto',
    'correcao', 'anulacao', 'reabertura'
  ));

-- O gatilho passa a registar a mudança de ESTADO (que é o eixo do fluxo) e só
-- usa o ramo antigo do `payment_status` quando o estado não mudou — senão cada
-- confirmação escrevia dois eventos.
CREATE OR REPLACE FUNCTION public.sale_regista_evento()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_det  text := NULLIF(current_setting('inuka.evento_detalhe', true), '');
  v_tipo text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'registo', NULL, NEW.estado_venda, v_det,
            COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);
    RETURN NEW;
  END IF;

  IF NEW.estado_venda IS DISTINCT FROM OLD.estado_venda THEN
    v_tipo := CASE NEW.estado_venda
      WHEN 'validada'           THEN 'validacao'
      WHEN 'rejeitada'          THEN 'rejeicao'
      WHEN 'pendente_validacao' THEN 'validacao_reaberta'
      WHEN 'pendente_pagamento' THEN 'pagamento_pendente'
      WHEN 'pago'               THEN 'pagamento_confirmado'
      ELSE 'alteracao'
    END;

    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, v_tipo, OLD.estado_venda, NEW.estado_venda, v_det,
            auth.uid(), now());

  ELSIF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
    -- Escrita directa na coluna antiga (caminho que a 0034 conhecia).
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id,
      CASE WHEN NEW.payment_status = 'paid' THEN 'pagamento_confirmado'
           ELSE 'pagamento_reaberto' END,
      OLD.payment_status::text,
      NEW.payment_status::text,
      v_det, auth.uid(), now()
    );
  END IF;

  IF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'anulacao', OLD.status::text, 'cancelled', v_det, auth.uid(), now());
  END IF;

  -- Correcção do valor (sem mudança de estado). `OLD.total_amount <> 0` porque
  -- uma venda nasce a zero e é o totalizador dos itens que lhe põe o valor:
  -- isso não é uma correcção, é o parto da venda.
  IF NEW.total_amount IS DISTINCT FROM OLD.total_amount
     AND OLD.total_amount <> 0
     AND NEW.estado_venda IS NOT DISTINCT FROM OLD.estado_venda
     AND NEW.status      IS NOT DISTINCT FROM OLD.status THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'correcao', OLD.total_amount::text, NEW.total_amount::text,
            v_det, auth.uid(), now());
  END IF;

  RETURN NEW;
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. A VISTA DAS VENDAS QUE CONTAM
-- -----------------------------------------------------------------------------
-- Só as leituras de contagem lhe acedem, e sempre de dentro de funções
-- SECURITY DEFINER. Por isso não se dá SELECT a ninguém: a vista não é um
-- atalho para ler vendas sem RLS.
CREATE OR REPLACE VIEW public.vendas_validadas AS
  SELECT * FROM public.sales WHERE public.venda_conta(estado_venda);

COMMENT ON VIEW public.vendas_validadas IS
  'Vendas que já passaram pela validação. Ver a armadilha no cabeçalho da 0042.';

REVOKE ALL ON public.vendas_validadas FROM PUBLIC, anon, authenticated;


-- -----------------------------------------------------------------------------
-- 7. O DINHEIRO
-- -----------------------------------------------------------------------------
-- 7.1 `levantamento_resumo` — os três degraus, agora só com vendas validadas,
--     mais dois números novos: o que está por validar e o que foi rejeitado.
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo      int := 5;
  v_validas     int := 0;   -- unidades de vendas validadas (pagas ou não)
  v_pagas       int := 0;   -- unidades de vendas pagas
  v_operacoes   int := 0;   -- registos de venda validados
  v_pendentes   int := 0;   -- validas − pagas
  v_valor_pend  numeric(12,2) := 0;  -- valor de venda validada por receber
  v_por_validar int := 0;   -- unidades à espera da gestão
  v_val_validar numeric(12,2) := 0;  -- o valor dessas
  v_rejeitadas  int := 0;
  v_val_rejeit  numeric(12,2) := 0;
  v_ganho       numeric(12,2) := 0;  -- comissões de vendas pagas
  v_por_pagar   numeric(12,2) := 0;  -- comissões de vendas validadas por liquidar
  v_pago        numeric(12,2) := 0;
  v_despesas    numeric(12,2) := 0;
  v_reservado   numeric(12,2) := 0;
  v_total       numeric(12,2) := 0;
  v_contab      numeric(12,2) := 0;
  v_disponivel  numeric(12,2) := 0;
  v_situacao    text;
  v_cfg         jsonb;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  -- VENDAS VÁLIDAS — só as validadas. Uma venda por validar não é venda: não
  -- desbloqueia o levantamento nem entra em nenhum total.
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_validas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.estado_venda = 'pago';

  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed';

  v_pendentes := GREATEST(v_validas - v_pagas, 0);

  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_valor_pend
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.estado_venda <> 'pago';

  -- O que está na fila da gestão. Não é dinheiro de ninguém — é a razão pela
  -- qual o total do colaborador ainda não é maior.
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_por_validar, v_val_validar
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status <> 'cancelled'
    AND s.estado_venda = 'pendente_validacao';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_rejeitadas, v_val_rejeit
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.estado_venda = 'rejeitada';

  -- COMISSÕES — só existem para vendas validadas (ver `fill_commission`).
  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND s.status = 'completed'
    AND s.estado_venda = 'pago';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_por_pagar
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND s.status = 'completed'
    AND s.estado_venda <> 'pago';

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_pago
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller;

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_despesas
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller
    AND p.method = 'despesa_empresa';

  SELECT COALESCE(SUM(l.valor), 0)::numeric(12,2) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller
    AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  v_total      := v_ganho + v_por_pagar;
  v_contab     := GREATEST(v_ganho - v_pago, 0);
  v_disponivel := GREATEST(v_contab - v_reservado, 0);

  IF v_validas < v_minimo THEN
    v_situacao := 'faltam_vendas';
  ELSIF v_disponivel <= 0 THEN
    v_situacao := CASE WHEN v_por_pagar > 0 THEN 'pagamentos_pendentes' ELSE 'sem_saldo' END;
  ELSE
    v_situacao := 'elegivel';
  END IF;

  RETURN jsonb_build_object(
    'seller_id',            p_seller,
    -- Vendas (só as validadas)
    'vendas_validas',       v_validas,
    'vendas_pagas',         v_pagas,
    'vendas_pendentes',     v_pendentes,
    'vendas_registadas',    v_operacoes,
    'vendas_minimas',       v_minimo,
    'vendas_faltam',        GREATEST(v_minimo - v_validas, 0),
    'valor_pendente',       v_valor_pend,
    -- Fora da conta, mas visível
    'vendas_por_validar',   v_por_validar,
    'valor_por_validar',    v_val_validar,
    'vendas_rejeitadas',    v_rejeitadas,
    'valor_rejeitado',      v_val_rejeit,
    -- Elegibilidade
    'habilitado',           v_validas >= v_minimo,
    'pode_levantar',        (v_validas >= v_minimo AND v_disponivel > 0),
    'situacao',             v_situacao,
    'tem_pendentes',        (v_por_pagar > 0),
    -- Dinheiro
    'total_ganho',          v_total,
    'saldo_contabilistico', v_contab,
    'comissoes_ganhas',     v_ganho,
    'comissoes_pendentes',  v_por_pagar,
    'total_pago',           v_pago,
    'pago_em_despesas',     v_despesas,
    'reservado',            v_reservado,
    'disponivel',           v_disponivel,
    'taxa',                 public.taxa_comissao_efetiva(p_seller)
  );
END;
$$;

COMMENT ON FUNCTION public.levantamento_resumo(uuid) IS
  'Cinco valores encadeados (total → contabilístico → disponível), só com vendas validadas, mais o que está por validar e o que foi rejeitado.';


-- 7.2 `saldo_colaborador` — os dois lados do dinheiro, com o estado.
CREATE OR REPLACE FUNCTION public.saldo_colaborador(p_seller uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id        uuid := COALESCE(p_seller, auth.uid());
  v_p         public.profiles;
  v_contab    numeric(14,2) := 0;
  v_pendente  numeric(14,2) := 0;
  v_activo    numeric(14,2) := 0;
  v_validar   numeric(14,2) := 0;
  v_n_contab  int := 0;
  v_n_pend    int := 0;
  v_n_activo  int := 0;
  v_n_validar int := 0;
  v_levant    jsonb;
BEGIN
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  IF NOT public.can_view_collaborator(v_id) THEN
    RAISE EXCEPTION 'Sem permissão para ver este saldo' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.profiles WHERE id = v_id;

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
  INTO v_contab, v_n_contab
  FROM public.vendas_validadas s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled';

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
  INTO v_pendente, v_n_pend
  FROM public.vendas_validadas s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled' AND s.estado_venda <> 'pago';

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
  INTO v_activo, v_n_activo
  FROM public.vendas_validadas s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled' AND s.estado_venda = 'pago';

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
  INTO v_validar, v_n_validar
  FROM public.sales s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled'
    AND s.estado_venda = 'pendente_validacao';

  v_levant := public.levantamento_resumo(v_id);

  RETURN jsonb_build_object(
    'seller_id', v_id,
    'nome', v_p.full_name,
    'vendas', jsonb_build_object(
      'contabilistico', v_contab,
      'pendente', v_pendente,
      'activo', v_activo,
      'por_validar', v_validar,
      'count', v_n_contab,
      'count_pendente', v_n_pend,
      'count_activo', v_n_activo,
      'count_por_validar', v_n_validar
    ),
    'comissoes', jsonb_build_object(
      'por_pagar', v_levant -> 'comissoes_pendentes',
      'ganho', v_levant -> 'comissoes_ganhas',
      'pago', v_levant -> 'total_pago',
      'reservado', v_levant -> 'reservado',
      'disponivel', v_levant -> 'disponivel',
      'taxa', v_levant -> 'taxa'
    ),
    'levantamento', jsonb_build_object(
      'habilitado', v_levant -> 'habilitado',
      'vendas_faltam', v_levant -> 'vendas_faltam',
      'vendas_minimas', v_levant -> 'vendas_minimas'
    )
  );
END;
$$;


-- 7.3 `saldos_equipa` — uma linha por colaborador, com a fila de validação.
CREATE OR REPLACE FUNCTION public.saldos_equipa(p_provincia uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := CASE WHEN public.is_national() THEN p_provincia
                      ELSE public.my_province() END;
  v_out  jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê os saldos da equipa' USING ERRCODE = '42501';
  END IF;

  WITH equipa AS (
    SELECT p.id, p.full_name, p.phone, p.is_active, p.provincia_id,
           pr.nome AS provincia_nome, pr.codigo AS provincia_codigo
    FROM public.profiles p
    LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
    WHERE (p.role = 'seller'
           OR EXISTS (SELECT 1 FROM public.seller_profiles sp WHERE sp.id = p.id)
           OR EXISTS (SELECT 1 FROM public.sales s WHERE s.seller_id = p.id))
      AND (v_prov IS NULL OR p.provincia_id = v_prov)
  ),
  vendas AS (
    SELECT s.seller_id,
           COUNT(*) FILTER (WHERE s.status <> 'cancelled') AS n,
           COALESCE(SUM(s.total_amount)
             FILTER (WHERE s.status <> 'cancelled'), 0) AS contabilistico,
           COALESCE(SUM(s.total_amount)
             FILTER (WHERE s.status <> 'cancelled'
                       AND s.estado_venda <> 'pago'), 0) AS pendente,
           COALESCE(SUM(s.total_amount)
             FILTER (WHERE s.status <> 'cancelled'
                       AND s.estado_venda = 'pago'), 0) AS activo,
           COUNT(*) FILTER (WHERE s.status <> 'cancelled'
                              AND s.estado_venda <> 'pago') AS n_pendente,
           COUNT(*) FILTER (WHERE s.status <> 'cancelled'
                              AND s.estado_venda = 'pago') AS n_activo
    FROM public.vendas_validadas s
    GROUP BY s.seller_id
  ),
  fila AS (
    SELECT s.seller_id,
           COUNT(*) AS n,
           COALESCE(SUM(s.total_amount), 0) AS valor
    FROM public.sales s
    WHERE s.estado_venda = 'pendente_validacao' AND s.status <> 'cancelled'
    GROUP BY s.seller_id
  ),
  comissoes AS (
    SELECT c.seller_id,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status <> 'cancelled'
             AND s.status = 'completed' AND s.estado_venda = 'pago'), 0) AS ganho,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status <> 'cancelled'
             AND s.status = 'completed' AND s.estado_venda <> 'pago'), 0) AS por_pagar
    FROM public.sale_commissions c
    JOIN public.vendas_validadas s ON s.id = c.sale_id
    GROUP BY c.seller_id
  ),
  pagos AS (
    SELECT p.seller_id, COALESCE(SUM(p.amount), 0) AS pago
    FROM public.commission_payouts p
    GROUP BY p.seller_id
  ),
  reservas AS (
    SELECT l.seller_id, COALESCE(SUM(l.valor), 0) AS reservado
    FROM public.levantamentos l
    WHERE l.estado IN ('pendente', 'aprovado', 'em_processamento')
    GROUP BY l.seller_id
  ),
  linhas AS (
    SELECT e.id AS seller_id, e.full_name AS nome, e.phone AS telefone,
           e.provincia_id, e.provincia_nome, e.provincia_codigo,
           e.is_active AS ativo,
           COALESCE(v.n, 0)             AS vendas,
           COALESCE(v.contabilistico, 0) AS contabilistico,
           COALESCE(v.pendente, 0)      AS pendente,
           COALESCE(v.activo, 0)        AS activo,
           COALESCE(v.n_pendente, 0)    AS count_pendente,
           COALESCE(v.n_activo, 0)      AS count_activo,
           COALESCE(f.n, 0)             AS count_por_validar,
           COALESCE(f.valor, 0)         AS valor_por_validar,
           COALESCE(c.ganho, 0)         AS comissao_ganha,
           COALESCE(c.por_pagar, 0)     AS comissao_por_pagar,
           COALESCE(pg.pago, 0)         AS comissao_paga,
           COALESCE(rs.reservado, 0)    AS reservado,
           GREATEST(COALESCE(c.ganho, 0) - COALESCE(pg.pago, 0)
                    - COALESCE(rs.reservado, 0), 0) AS disponivel
    FROM equipa e
    LEFT JOIN vendas    v  ON v.seller_id  = e.id
    LEFT JOIN fila      f  ON f.seller_id  = e.id
    LEFT JOIN comissoes c  ON c.seller_id  = e.id
    LEFT JOIN pagos     pg ON pg.seller_id = e.id
    LEFT JOIN reservas  rs ON rs.seller_id = e.id
  )
  SELECT jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'colaboradores',  (SELECT count(*) FROM linhas),
      'contabilistico', (SELECT COALESCE(SUM(contabilistico), 0) FROM linhas),
      'pendente',       (SELECT COALESCE(SUM(pendente), 0) FROM linhas),
      'activo',         (SELECT COALESCE(SUM(activo), 0) FROM linhas),
      'disponivel',     (SELECT COALESCE(SUM(disponivel), 0) FROM linhas),
      'pago',           (SELECT COALESCE(SUM(comissao_paga), 0) FROM linhas),
      'por_confirmar',  (SELECT COALESCE(SUM(count_pendente), 0) FROM linhas),
      'por_validar',    (SELECT COALESCE(SUM(count_por_validar), 0) FROM linhas),
      'valor_por_validar', (SELECT COALESCE(SUM(valor_por_validar), 0) FROM linhas)
    ),
    'linhas', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.count_por_validar DESC, t.contabilistico DESC, t.nome)
      FROM linhas t
    ), '[]'::jsonb)
  )
  INTO v_out;

  RETURN v_out;
END;
$$;


-- 7.4 `vendas_gestao` — a fila de trabalho. Esta lê a tabela toda (não a
--     vista): é aqui que a gestão vê o que está por validar.
CREATE OR REPLACE FUNCTION public.vendas_gestao(
  p_estado  text DEFAULT NULL,
  p_seller  uuid DEFAULT NULL,
  p_limite  int  DEFAULT 200
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
  v_lim  int  := LEAST(GREATEST(COALESCE(p_limite, 200), 1), 1000);
  v_est  text := CASE
    WHEN p_estado IN ('por_validar', 'pendente_validacao', 'validada',
                      'pendente_pagamento', 'pago', 'rejeitada',
                      'pendente', 'pagas') THEN p_estado
    ELSE NULL END;
  v_out  jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê as vendas da rede' USING ERRCODE = '42501';
  END IF;

  WITH base AS (
    SELECT s.id, s.reference, s.total_amount, s.payment_status, s.status,
           s.estado_venda, s.created_at, s.payment_method,
           s.payment_confirmed_at, s.validada_em, s.rejeitada_em,
           s.motivo_rejeicao, s.seller_id,
           p.full_name  AS seller_nome,
           p.phone      AS seller_telefone,
           cb.full_name AS confirmado_por,
           vb.full_name AS validada_por,
           rj.full_name AS rejeitada_por,
           COALESCE(s.provincia_id, p.provincia_id) AS prov,
           (SELECT count(*) FROM public.sale_items si WHERE si.sale_id = s.id) AS linhas,
           (SELECT count(*) FROM public.sale_events ev WHERE ev.sale_id = s.id) AS eventos
    FROM public.sales s
    JOIN public.profiles p ON p.id = s.seller_id
    LEFT JOIN public.profiles cb ON cb.id = s.payment_confirmed_by
    LEFT JOIN public.profiles vb ON vb.id = s.validada_por
    LEFT JOIN public.profiles rj ON rj.id = s.rejeitada_por
    WHERE (v_prov IS NULL OR COALESCE(s.provincia_id, p.provincia_id) = v_prov)
      AND (p_seller IS NULL OR s.seller_id = p_seller)
  ),
  filtrado AS (
    SELECT * FROM base
    WHERE v_est IS NULL
       OR (v_est IN ('por_validar', 'pendente_validacao')
             AND estado_venda = 'pendente_validacao')
       OR (v_est = 'validada'         AND estado_venda = 'validada')
       OR (v_est = 'pendente_pagamento' AND estado_venda = 'pendente_pagamento')
       OR (v_est IN ('pago', 'pagas') AND estado_venda = 'pago')
       OR (v_est = 'rejeitada'        AND estado_venda = 'rejeitada')
       -- o filtro antigo «pendente» = ainda não paga, agora só entre as validadas
       OR (v_est = 'pendente'
             AND estado_venda IN ('validada', 'pendente_pagamento'))
  )
  SELECT jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'vendas',         (SELECT count(*) FROM base),
      'valor',          (SELECT COALESCE(SUM(total_amount), 0) FROM base),
      'por_validar',    (SELECT count(*) FROM base WHERE estado_venda = 'pendente_validacao'),
      'valor_por_validar', (SELECT COALESCE(SUM(total_amount), 0) FROM base
                             WHERE estado_venda = 'pendente_validacao'),
      'validadas',      (SELECT count(*) FROM base WHERE estado_venda = 'validada'),
      'valor_validada', (SELECT COALESCE(SUM(total_amount), 0) FROM base
                          WHERE estado_venda = 'validada'),
      'pendentes',      (SELECT count(*) FROM base
                          WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'valor_pendente', (SELECT COALESCE(SUM(total_amount), 0) FROM base
                          WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'pagas',          (SELECT count(*) FROM base WHERE estado_venda = 'pago'),
      'valor_pago',     (SELECT COALESCE(SUM(total_amount), 0) FROM base
                          WHERE estado_venda = 'pago'),
      'rejeitadas',     (SELECT count(*) FROM base WHERE estado_venda = 'rejeitada')
    ),
    'linhas', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.created_at DESC)
      FROM (
        SELECT id, reference, total_amount, payment_status::text AS payment_status,
               status::text AS status, estado_venda, created_at, payment_method,
               payment_confirmed_at, validada_em, rejeitada_em, motivo_rejeicao,
               seller_id, seller_nome, seller_telefone,
               confirmado_por, validada_por, rejeitada_por, linhas, eventos
        FROM filtrado
        ORDER BY created_at DESC
        LIMIT v_lim
      ) t
    ), '[]'::jsonb)
  )
  INTO v_out;

  RETURN v_out;
END;
$$;


-- -----------------------------------------------------------------------------
-- 8. AS CONTAGENS
-- -----------------------------------------------------------------------------
-- As funções de estatística e painéis passam a ler `vendas_validadas`: uma
-- venda por validar não entra em metas, indicadores nem relatórios. Os corpos
-- são os das migrações anteriores, com a leitura trocada — por isso não se
-- perde nada do que lá estava.
-- seller_stats (re-emitida de 0006_colaboradores.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.seller_stats(
  p_from timestamptz DEFAULT NULL,
  p_to   timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_from  timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to    timestamptz := COALESCE(p_to, now());
  v_total numeric(14,2);
  v_count int;
  v_units int;
  v_customers int;
  v_top jsonb;
BEGIN
  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
    INTO v_total, v_count
  FROM public.vendas_validadas s
  WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COALESCE(SUM(si.quantity), 0)
    INTO v_units
  FROM public.sale_items si
  JOIN public.vendas_validadas s ON s.id = si.sale_id
  WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COUNT(*) INTO v_customers
  FROM public.seller_customers sc
  WHERE sc.seller_id = v_uid AND sc.is_active = true;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_top
  FROM (
    SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
    FROM public.sale_items si
    JOIN public.vendas_validadas s ON s.id = si.sale_id
    WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
      AND s.created_at BETWEEN v_from AND v_to
    GROUP BY si.product_snapshot->>'name'
    ORDER BY SUM(si.quantity) DESC
    LIMIT 5
  ) t;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'total_sales_value', v_total,
    'sales_count', v_count,
    'units_sold', v_units,
    'customers_count', v_customers,
    'top_products', v_top
  );
END;
$$;

-- dashboard_stats (re-emitida de 0006_colaboradores.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.dashboard_stats(
  p_from         timestamptz DEFAULT NULL,
  p_to           timestamptz DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_from timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to   timestamptz := COALESCE(p_to, now());
  v_prov uuid := CASE
                   WHEN public.is_national() THEN p_provincia_id
                   ELSE public.my_province()
                 END;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar indicadores' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'provincia_id', v_prov,
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'sales_total_value', (
      SELECT COALESCE(SUM(s.total_amount), 0) FROM public.vendas_validadas s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND s.status <> 'cancelled'
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'sales_count', (
      SELECT COUNT(*) FROM public.vendas_validadas s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND s.status <> 'cancelled'
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'orders_count', (
      SELECT COUNT(*) FROM public.orders o
      WHERE o.created_at BETWEEN v_from AND v_to
        AND (v_prov IS NULL OR o.provincia_id = v_prov)
    ),
    'orders_by_status', (
      SELECT COALESCE(jsonb_object_agg(t.status, t.qty), '{}'::jsonb)
      FROM (
        SELECT o.status::text AS status, COUNT(*) AS qty
        FROM public.orders o
        WHERE o.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR o.provincia_id = v_prov)
        GROUP BY o.status
      ) t
    ),
    'customers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'customer'
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'sellers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'seller' AND p.is_active = true
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'active_reservations', (
      SELECT COUNT(*) FROM public.reservations r
      WHERE r.status = 'active'
        AND (v_prov IS NULL OR r.provincia_id = v_prov)
    ),
    'pending_discounts', (
      SELECT COUNT(*) FROM public.discount_requests d
      WHERE d.status = 'pending'
        AND (v_prov IS NULL OR EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = d.customer_id AND p.provincia_id = v_prov
        ))
    ),
    'low_stock_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.name, i.quantity, i.low_stock_threshold, pr.nome AS provincia
        FROM public.inventory i
        JOIN public.products p ON p.id = i.product_id
        LEFT JOIN public.provincias pr ON pr.id = i.provincia_id
        WHERE i.quantity <= i.low_stock_threshold
          AND (v_prov IS NULL OR i.provincia_id = v_prov)
        ORDER BY i.quantity ASC
        LIMIT 20
      ) t
    ),
    'sales_by_seller', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT pr.full_name AS seller, COUNT(*) AS sales, SUM(s.total_amount) AS value
        FROM public.vendas_validadas s
        JOIN public.profiles pr ON pr.id = s.seller_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND s.status <> 'cancelled'
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY pr.full_name
        ORDER BY SUM(s.total_amount) DESC
        LIMIT 20
      ) t
    ),
    'top_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
        FROM public.sale_items si
        JOIN public.vendas_validadas s ON s.id = si.sale_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND s.status <> 'cancelled'
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY si.product_snapshot->>'name'
        ORDER BY SUM(si.quantity) DESC
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- colaborador_painel (re-emitida de 0006_colaboradores.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.colaborador_painel(
  p_id   uuid DEFAULT NULL,
  p_from timestamptz DEFAULT NULL,
  p_to   timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id      uuid := COALESCE(p_id, auth.uid());
  v_from    timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to      timestamptz := COALESCE(p_to, now());
  v_p       public.profiles;
  v_sp      public.seller_profiles;
  v_prov    public.provincias;
  v_meta    public.sales_goals;
  v_meta_pv public.sales_goals;
  v_valor   numeric(14,2) := 0;
  v_qtd     int := 0;
  v_com_total numeric(14,2) := 0;
  v_com_paga  numeric(14,2) := 0;
  v_com_pend  numeric(14,2) := 0;
  v_clientes  int := 0;
  v_ativos    int := 0;
  v_posicao   int := NULL;
  v_equipa    int := NULL;
  v_alvo      numeric(14,2) := 0;
  v_pct       numeric(6,2) := 0;
  v_meses     text[] := ARRAY[]::text[];
  v_serie_v   numeric[] := ARRAY[]::numeric[];
  v_serie_c   numeric[] := ARRAY[]::numeric[];
  v_mes       date;
  i           int;
BEGIN
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;
  IF NOT public.can_view_collaborator(v_id) THEN
    RAISE EXCEPTION 'Sem permissão para ver este painel' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.profiles WHERE id = v_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;
  SELECT * INTO v_sp FROM public.seller_profiles WHERE id = v_id;
  IF v_p.provincia_id IS NOT NULL THEN
    SELECT * INTO v_prov FROM public.provincias WHERE id = v_p.provincia_id;
  END IF;

  -- Vendas válidas do período (canceladas fora).
  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
    INTO v_valor, v_qtd
  FROM public.vendas_validadas s
  WHERE s.seller_id = v_id
    AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COALESCE(SUM(c.amount), 0),
         COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'paid'), 0),
         COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'pending'), 0)
    INTO v_com_total, v_com_paga, v_com_pend
  FROM public.sale_commissions c
  WHERE c.seller_id = v_id;

  SELECT COUNT(*) INTO v_clientes
  FROM public.seller_customers sc WHERE sc.seller_id = v_id;
  SELECT COUNT(*) INTO v_ativos
  FROM public.seller_customers sc WHERE sc.seller_id = v_id AND sc.is_active = true;

  -- Meta individual do mês corrente; se não houver, a meta da província serve
  -- de referência (é o objectivo da equipa, não uma meta inventada).
  SELECT * INTO v_meta
  FROM public.sales_goals g
  WHERE g.seller_id = v_id
    AND CURRENT_DATE BETWEEN g.period_start AND g.period_end
  ORDER BY g.period_start DESC LIMIT 1;

  IF v_meta.id IS NULL AND v_p.provincia_id IS NOT NULL THEN
    SELECT * INTO v_meta_pv
    FROM public.sales_goals g
    WHERE g.provincia_id = v_p.provincia_id
      AND CURRENT_DATE BETWEEN g.period_start AND g.period_end
    ORDER BY g.period_start DESC LIMIT 1;
  END IF;

  v_alvo := COALESCE(NULLIF(v_meta.target_amount, 0), v_meta_pv.target_amount, 0);
  IF v_alvo > 0 THEN
    v_pct := round(LEAST(v_valor / v_alvo * 100, 999), 2);
  END IF;

  -- Posição no ranking da província (só faz sentido para colaboradores).
  IF v_p.provincia_id IS NOT NULL THEN
    SELECT COUNT(*) INTO v_equipa
    FROM public.profiles p
    WHERE p.role = 'seller' AND p.is_active = true AND p.provincia_id = v_p.provincia_id;

    SELECT COUNT(*) + 1 INTO v_posicao
    FROM (
      SELECT p.id, COALESCE(SUM(s.total_amount), 0) AS v
      FROM public.profiles p
      LEFT JOIN public.vendas_validadas s
        ON s.seller_id = p.id AND s.status <> 'cancelled'
       AND s.created_at BETWEEN v_from AND v_to
      WHERE p.role = 'seller' AND p.is_active = true AND p.provincia_id = v_p.provincia_id
      GROUP BY p.id
    ) t
    WHERE t.v > v_valor;
  END IF;

  -- Séries dos últimos 6 meses (inclui o corrente).
  -- `REVERSE` é obrigatório: sem ele, `5..0` não itera nenhuma vez.
  FOR i IN REVERSE 5..0 LOOP
    v_mes := date_trunc('month', now())::date - (i || ' month')::interval;
    v_meses := v_meses || to_char(v_mes, 'YYYY-MM');
    v_serie_v := v_serie_v || COALESCE((
      SELECT SUM(s.total_amount) FROM public.vendas_validadas s
      WHERE s.seller_id = v_id AND s.status <> 'cancelled'
        AND s.created_at >= v_mes AND s.created_at < (v_mes + interval '1 month')
    ), 0);
    v_serie_c := v_serie_c || COALESCE((
      SELECT SUM(c.amount) FROM public.sale_commissions c
      WHERE c.seller_id = v_id AND c.status <> 'cancelled'
        AND c.created_at >= v_mes AND c.created_at < (v_mes + interval '1 month')
    ), 0);
  END LOOP;

  RETURN jsonb_build_object(
    'identidade', jsonb_build_object(
      'id', v_p.id,
      'full_name', v_p.full_name,
      'avatar_url', v_p.avatar_url,
      'phone', v_p.phone,
      'whatsapp', v_sp.whatsapp,
      'email', v_p.email,
      'referencia', v_p.referencia,
      'role', v_p.role,
      'is_active', v_p.is_active,
      'created_at', v_p.created_at,
      'job_title', v_sp.job_title,
      'category', v_sp.category,
      'hired_at', v_sp.hired_at,
      'provincia_id', v_p.provincia_id,
      'provincia_nome', v_prov.nome,
      'provincia_codigo', v_prov.codigo,
      'delegacao_nome', v_prov.delegacao_nome,
      'delegacao_telefone', v_prov.delegacao_telefone
    ),
    'cartoes', jsonb_build_object(
      'clientes_total', v_clientes,
      'clientes_ativos', v_ativos,
      'vendas_count', v_qtd,
      'vendas_valor', v_valor,
      'comissao_total', v_com_total,
      'comissao_paga', v_com_paga,
      'comissao_pendente', v_com_pend,
      'meta_valor', v_alvo,
      'meta_pct', v_pct,
      'meta_origem', CASE WHEN v_meta.id IS NOT NULL THEN 'individual'
                          WHEN v_meta_pv.id IS NOT NULL THEN 'provincia'
                          ELSE NULL END,
      'posicao', v_posicao,
      'equipa', v_equipa
    ),
    'series', jsonb_build_object(
      'meses', to_jsonb(v_meses),
      'vendas', to_jsonb(v_serie_v),
      'comissoes', to_jsonb(v_serie_c)
    ),
    'historico', jsonb_build_object(
      'vendas', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT s.id, s.reference, s.total_amount, s.status, s.created_at,
                 COALESCE(c.amount, 0) AS comissao
          FROM public.vendas_validadas s
          LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
          WHERE s.seller_id = v_id
          ORDER BY s.created_at DESC LIMIT 8
        ) t
      ),
      'clientes', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT p.full_name, p.phone, sc.is_active, sc.assigned_at
          FROM public.seller_customers sc
          JOIN public.profiles p ON p.id = sc.customer_id
          WHERE sc.seller_id = v_id
          ORDER BY sc.assigned_at DESC LIMIT 8
        ) t
      ),
      'pagamentos', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT cp.id, cp.amount, cp.paid_at, cp.method, cp.notes
          FROM public.commission_payouts cp
          WHERE cp.seller_id = v_id
          ORDER BY cp.paid_at DESC LIMIT 8
        ) t
      )
    ),
    'alertas', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
        SELECT 'meta_atingida' AS tipo,
               'Meta mensal atingida: ' || v_pct || '%' AS texto
        WHERE v_alvo > 0 AND v_pct >= 100
        UNION ALL
        SELECT 'meta_perto',
               'Faltam ' || round(v_alvo - v_valor, 2) || ' AOA para a meta'
        WHERE v_alvo > 0 AND v_pct >= 80 AND v_pct < 100
        UNION ALL
        SELECT 'comissao_pendente',
               'Tem ' || v_com_pend || ' AOA de comissão por receber'
        WHERE v_com_pend > 0
      ) t
    )
  );
END;
$$;

-- pesquisar_colaboradores (re-emitida de 0006_colaboradores.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.pesquisar_colaboradores(
  p_texto      text DEFAULT NULL,
  p_provincia  uuid DEFAULT NULL,
  p_municipio  text DEFAULT NULL,
  p_estado     text DEFAULT NULL,   -- 'ativos' | 'inativos' | NULL
  p_ordem      text DEFAULT NULL    -- 'nome' | 'vendas' | 'clientes' | 'comissao' | 'meta'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_texto  text := NULLIF(btrim(COALESCE(p_texto, '')), '');
  v_digitos text := regexp_replace(COALESCE(p_texto, ''), '[^0-9]', '', 'g');
  v_prov   uuid := CASE
                     WHEN public.is_national() THEN p_provincia
                     ELSE public.my_province()
                   END;
  v_mes    date := date_trunc('month', now())::date;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode pesquisar colaboradores' USING ERRCODE = '42501';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(t ORDER BY
      CASE p_ordem
        WHEN 'vendas'   THEN t.vendas_valor
        WHEN 'clientes' THEN t.clientes::numeric
        WHEN 'comissao' THEN t.comissao_total
        WHEN 'meta'     THEN t.meta_pct
      END DESC NULLS LAST,
      t.nome ASC
    )
    FROM (
      SELECT
        p.id,
        p.full_name  AS nome,
        p.referencia,
        p.avatar_url,
        p.phone,
        p.is_active,
        p.created_at,
        p.provincia_id,
        pr.nome      AS provincia,
        pr.codigo    AS provincia_codigo,
        sp.municipio,
        sp.bi_number,
        sp.job_title,
        sp.category,
        sp.commission_rate,
        COALESCE(cl.total, 0)  AS clientes,
        COALESCE(cl.ativos, 0) AS clientes_ativos,
        COALESCE(v.qtd, 0)     AS vendas_count,
        COALESCE(v.valor, 0)   AS vendas_valor,
        COALESCE(cm.total, 0)  AS comissao_total,
        COALESCE(cm.pendente, 0) AS comissao_pendente,
        COALESCE(m.alvo, 0)    AS meta_valor,
        CASE WHEN COALESCE(m.alvo, 0) > 0
             THEN round(COALESCE(v.valor, 0) / m.alvo * 100, 2)
             ELSE 0 END        AS meta_pct
      FROM public.profiles p
      LEFT JOIN public.seller_profiles sp ON sp.id = p.id
      LEFT JOIN public.provincias pr      ON pr.id = p.provincia_id
      LEFT JOIN LATERAL (
        SELECT COUNT(*) AS total, COUNT(*) FILTER (WHERE sc.is_active) AS ativos
        FROM public.seller_customers sc WHERE sc.seller_id = p.id
      ) cl ON true
      LEFT JOIN LATERAL (
        SELECT COUNT(*) AS qtd, SUM(s.total_amount) AS valor
        FROM public.vendas_validadas s
        WHERE s.seller_id = p.id AND s.status <> 'cancelled'
      ) v ON true
      LEFT JOIN LATERAL (
        SELECT SUM(c.amount) AS total,
               SUM(c.amount) FILTER (WHERE c.status = 'pending') AS pendente
        FROM public.sale_commissions c
        WHERE c.seller_id = p.id AND c.status <> 'cancelled'
      ) cm ON true
      LEFT JOIN LATERAL (
        SELECT g.target_amount AS alvo
        FROM public.sales_goals g
        WHERE g.seller_id = p.id AND v_mes BETWEEN g.period_start AND g.period_end
        ORDER BY g.period_start DESC LIMIT 1
      ) m ON true
      WHERE p.role = 'seller'
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
        AND (p_municipio IS NULL OR btrim(p_municipio) = '' OR sp.municipio = p_municipio)
        AND (p_estado IS NULL OR p_estado = ''
             OR (p_estado = 'ativos'   AND p.is_active)
             OR (p_estado = 'inativos' AND NOT p.is_active))
        AND (
          v_texto IS NULL
          OR p.referencia ILIKE '%' || v_texto || '%'
          OR p.full_name  ILIKE '%' || v_texto || '%'
          OR sp.bi_number ILIKE '%' || v_texto || '%'
          OR (length(v_digitos) >= 3 AND regexp_replace(COALESCE(p.phone, ''), '[^0-9]', '', 'g') LIKE '%' || v_digitos || '%')
        )
    ) t
  ), '[]'::jsonb);
END;
$$;

-- colaboradores_overview (re-emitida de 0006_colaboradores.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.colaboradores_overview(
  p_from timestamptz DEFAULT NULL,
  p_to   timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_from timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to   timestamptz := COALESCE(p_to, now());
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
  v_mes  date := date_trunc('month', now())::date;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver a rede' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'colaboradores', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'colaboradores_ativos', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND p.is_active AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'colaboradores_inativos', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND NOT p.is_active AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'clientes', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'customer' AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'vendas_count', (
        SELECT COUNT(*) FROM public.vendas_validadas s
        WHERE s.status <> 'cancelled' AND s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
      ),
      'vendas_valor', (
        SELECT COALESCE(SUM(s.total_amount), 0) FROM public.vendas_validadas s
        WHERE s.status <> 'cancelled' AND s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
      ),
      'comissao_gerada', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status <> 'cancelled' AND c.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'comissao_paga', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status = 'paid'
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'comissao_pendente', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status = 'pending'
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'metas_atingidas', (
        SELECT COUNT(*) FROM (
          SELECT g.seller_id, g.target_amount
          FROM public.sales_goals g
          WHERE g.seller_id IS NOT NULL
            AND v_mes BETWEEN g.period_start AND g.period_end
            AND (v_prov IS NULL OR EXISTS (
              SELECT 1 FROM public.profiles p
              WHERE p.id = g.seller_id AND p.provincia_id = v_prov))
        ) g
        WHERE g.target_amount > 0 AND COALESCE((
          SELECT SUM(s.total_amount) FROM public.vendas_validadas s
          WHERE s.seller_id = g.seller_id AND s.status <> 'cancelled'
            AND s.created_at BETWEEN v_from AND v_to
        ), 0) >= g.target_amount
      ),
      'metas_em_curso', (
        SELECT COUNT(*) FROM public.sales_goals g
        WHERE g.seller_id IS NOT NULL
          AND v_mes BETWEEN g.period_start AND g.period_end
          AND (v_prov IS NULL OR EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = g.seller_id AND p.provincia_id = v_prov))
      )
    ),
    'provincias', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.vendas_valor DESC), '[]'::jsonb)
      FROM (
        SELECT
          pr.id, pr.nome, pr.codigo,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'seller' AND p.provincia_id = pr.id) AS colaboradores,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'seller' AND p.is_active AND p.provincia_id = pr.id) AS colaboradores_ativos,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'customer' AND p.provincia_id = pr.id) AS clientes,
          (SELECT COUNT(*) FROM public.vendas_validadas s
           WHERE s.provincia_id = pr.id AND s.status <> 'cancelled'
             AND s.created_at BETWEEN v_from AND v_to) AS vendas_count,
          COALESCE((SELECT SUM(s.total_amount) FROM public.vendas_validadas s
           WHERE s.provincia_id = pr.id AND s.status <> 'cancelled'
             AND s.created_at BETWEEN v_from AND v_to), 0) AS vendas_valor,
          COALESCE((SELECT SUM(c.amount) FROM public.sale_commissions c
           WHERE c.provincia_id = pr.id AND c.status <> 'cancelled'), 0) AS comissao,
          COALESCE((SELECT SUM(c.amount) FROM public.sale_commissions c
           WHERE c.provincia_id = pr.id AND c.status = 'pending'), 0) AS comissao_pendente
        FROM public.provincias pr
        WHERE pr.is_active AND (v_prov IS NULL OR pr.id = v_prov)
      ) t
    ),
    'ranking', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.id, p.full_name AS nome, p.referencia, p.avatar_url,
               pr.nome AS provincia,
               COALESCE(SUM(s.total_amount), 0) AS vendas_valor,
               COUNT(s.id) AS vendas_count,
               COALESCE(SUM(c.amount) FILTER (WHERE c.status <> 'cancelled'), 0) AS comissao
        FROM public.profiles p
        LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
        LEFT JOIN public.vendas_validadas s
          ON s.seller_id = p.id AND s.status <> 'cancelled'
         AND s.created_at BETWEEN v_from AND v_to
        LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
        WHERE p.role = 'seller' AND p.is_active
          AND (v_prov IS NULL OR p.provincia_id = v_prov)
        GROUP BY p.id, p.full_name, p.referencia, p.avatar_url, pr.nome
        ORDER BY COALESCE(SUM(s.total_amount), 0) DESC, p.full_name
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- province_overview (re-emitida de 0005_provincias.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.province_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_national() THEN
    RAISE EXCEPTION 'Apenas a administração nacional pode comparar províncias'
      USING ERRCODE = '42501';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(t ORDER BY t.nome)
    FROM (
      SELECT
        pr.id,
        pr.nome,
        pr.codigo,
        pr.slug,
        pr.delegacao_nome,
        pr.is_active,
        (SELECT COUNT(*) FROM public.profiles p
          WHERE p.provincia_id = pr.id AND p.role = 'seller' AND p.is_active)::int AS colaboradores,
        (SELECT COUNT(*) FROM public.profiles p
          WHERE p.provincia_id = pr.id AND p.role = 'customer')::int AS clientes,
        (SELECT COUNT(*) FROM public.products pd
          WHERE pd.provincia_id = pr.id AND pd.is_active)::int AS produtos,
        (SELECT COALESCE(SUM(i.quantity), 0) FROM public.inventory i
          WHERE i.provincia_id = pr.id)::int AS stock_total,
        (SELECT COUNT(*) FROM public.inventory i
          WHERE i.provincia_id = pr.id AND i.quantity <= i.low_stock_threshold)::int AS stock_baixo,
        (SELECT COALESCE(SUM(s.total_amount), 0) FROM public.vendas_validadas s
          WHERE s.provincia_id = pr.id) AS vendas_valor,
        (SELECT COUNT(*) FROM public.vendas_validadas s WHERE s.provincia_id = pr.id)::int AS vendas_count,
        (SELECT COUNT(*) FROM public.orders o WHERE o.provincia_id = pr.id)::int AS encomendas_count
      FROM public.provincias pr
    ) t
  ), '[]'::jsonb);
END;
$$;

-- activo_provincia (re-emitida de 0024_painel_financeiro.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.activo_provincia(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov       uuid;
  v_linhas     jsonb;
  v_total      jsonb;
  v_max        jsonb;
  v_risco      int;
  v_saldo_nac  numeric;
  v_nac        public.indicadores_financeiros%ROWTYPE;
  v_tot_at     numeric;
  v_tot_dr     numeric;
  v_tot_meta   numeric;
  v_tot_al     numeric;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar o activo' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH vendas AS (
    SELECT COALESCE(s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.vendas_validadas s
    WHERE s.status <> 'cancelled'
    GROUP BY 1
  ),
  gastos AS (
    SELECT COALESCE(d.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada'
    GROUP BY 1
  ),
  stock AS (
    SELECT COALESCE(i.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(i.quantity), 0)::int AS unidades,
           COALESCE(SUM(i.quantity * p.official_price), 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active
    GROUP BY 1
  ),
  base AS (
    SELECT pr.id,
           pr.nome,
           pr.codigo,
           COALESCE(v.valor, 0)        AS vendas,
           COALESCE(v.qtd, 0)          AS vendas_count,
           COALESCE(g.pagas, 0)        AS despesas_pagas,
           COALESCE(g.investimento, 0) AS investimento_pago,
           COALESCE(g.por_pagar, 0)    AS por_pagar,
           COALESCE(g.ja_coberto, 0)   AS ja_coberto,
           COALESCE(g.pendentes, 0)    AS pendentes_count,
           COALESCE(st.unidades, 0)    AS stock_unidades,
           COALESCE(st.valor, 0)       AS stock_valor,
           sa.valor                    AS saldo_manual,
           fi.activo_total             AS i_at,
           fi.activo_contabilistico    AS i_ac,
           fi.investimentos            AS i_inv,
           fi.valores_a_pagar          AS i_vp,
           fi.meta_financeira          AS i_meta,
           fi.vendas                   AS i_vendas,
           fi.despesas_reais           AS i_dr,
           fi.activo_liquido           AS i_al
    FROM public.provincias pr
    LEFT JOIN vendas v   ON v.pid = pr.id
    LEFT JOIN gastos g   ON g.pid = pr.id
    LEFT JOIN stock st   ON st.pid = pr.id
    LEFT JOIN public.saldos_contabilisticos   sa ON sa.provincia_id = pr.id
    LEFT JOIN public.indicadores_financeiros  fi ON fi.provincia_id = pr.id
    WHERE v_prov IS NULL OR pr.id = v_prov
  ),
  ef AS (
    SELECT *,
           COALESCE(i_vendas, vendas)                AS vendas_ef,
           COALESCE(i_inv, investimento_pago)        AS inv_ef,
           COALESCE(i_vp, por_pagar)                 AS vp_ef,
           COALESCE(i_dr, despesas_pagas + COALESCE(i_inv, investimento_pago)
                          + ja_coberto + por_pagar)  AS desp_ef,
           COALESCE(i_at, saldo_manual,
                    COALESCE(i_vendas, vendas)
                    + COALESCE(i_inv, investimento_pago)) AS at_ef
    FROM base
  )
  SELECT COALESCE(
           jsonb_agg(linha ORDER BY (linha->>'activo_total')::numeric DESC, linha->>'nome'),
           '[]'::jsonb
         )
  INTO v_linhas
  FROM (
    SELECT jsonb_build_object(
             'id',                id,
             'nome',              nome,
             'codigo',            codigo,
             'vendas',            vendas_ef,
             'vendas_automatico', vendas,
             'vendas_manual',     i_vendas,
             'vendas_count',      vendas_count,
             'despesas_pagas',    despesas_pagas,
             'investimento_pago', inv_ef,
             'investimento_automatico', investimento_pago,
             'por_pagar',         vp_ef,
             'por_pagar_automatico', por_pagar,
             'ja_coberto',        ja_coberto,
             'pendentes_count',   pendentes_count,
             'stock_unidades',    stock_unidades,
             'stock_valor',       stock_valor,
             'activo_contabilistico', COALESCE(i_ac, stock_valor + inv_ef),
             'activo_contabilistico_manual', i_ac,
             'despesas_total',    desp_ef,
             'despesas_manual',   i_dr,
             -- O automático nunca desaparece: é a referência com que o gestor
             -- compara o valor que declarou.
             'activo_calculado',  vendas + investimento_pago,
             'saldo_manual',      i_at,
             'meta',              COALESCE(i_meta, saldo_manual),
             'meta_manual',       i_meta,
             'origem',            CASE
                                    WHEN i_at IS NOT NULL OR i_ac IS NOT NULL
                                      OR i_inv IS NOT NULL OR i_vp IS NOT NULL
                                      OR i_meta IS NOT NULL OR i_vendas IS NOT NULL
                                      OR i_dr IS NOT NULL OR i_al IS NOT NULL
                                      OR saldo_manual IS NOT NULL
                                      THEN 'gestor'
                                    ELSE 'automatico'
                                  END,
             'activo_total',      at_ef,
             'activo_liquido',    COALESCE(i_al, at_ef - desp_ef),
             'activo_liquido_manual', i_al,
             'progresso',         CASE
                                    WHEN COALESCE(i_meta, saldo_manual) IS NULL
                                      OR COALESCE(i_meta, saldo_manual) <= 0 THEN NULL
                                    ELSE round(
                                      100 * COALESCE(i_al, at_ef - desp_ef)
                                      / COALESCE(i_meta, saldo_manual)
                                    )
                                  END,
             'excedido',          desp_ef > at_ef,
             'cobertura',         CASE
                                    WHEN desp_ef > 0
                                      THEN round(100 * at_ef / desp_ef)
                                    ELSE 100
                                  END
           ) AS linha
    FROM ef
  ) t;

  SELECT jsonb_build_object(
           'vendas',            COALESCE(SUM((l->>'vendas')::numeric), 0),
           'vendas_count',      COALESCE(SUM((l->>'vendas_count')::int), 0),
           'despesas_pagas',    COALESCE(SUM((l->>'despesas_pagas')::numeric), 0),
           'investimento_pago', COALESCE(SUM((l->>'investimento_pago')::numeric), 0),
           'por_pagar',         COALESCE(SUM((l->>'por_pagar')::numeric), 0),
           'ja_coberto',        COALESCE(SUM((l->>'ja_coberto')::numeric), 0),
           'pendentes_count',   COALESCE(SUM((l->>'pendentes_count')::int), 0),
           'stock_unidades',    COALESCE(SUM((l->>'stock_unidades')::int), 0),
           'stock_valor',       COALESCE(SUM((l->>'stock_valor')::numeric), 0),
           'activo_contabilistico', COALESCE(SUM((l->>'activo_contabilistico')::numeric), 0),
           'despesas_total',    COALESCE(SUM((l->>'despesas_total')::numeric), 0),
           'activo_calculado',  COALESCE(SUM((l->>'activo_calculado')::numeric), 0),
           'activo_total',      COALESCE(SUM((l->>'activo_total')::numeric), 0),
           'activo_liquido',    COALESCE(SUM((l->>'activo_liquido')::numeric), 0),
           'saldo_manual',      COALESCE(SUM((l->>'saldo_manual')::numeric), 0),
           'meta',              SUM((l->>'meta')::numeric),
           'tem_manual',        COALESCE(BOOL_OR((l->>'origem') = 'gestor'), false)
         )
  INTO v_total
  FROM jsonb_array_elements(v_linhas) l;

  IF v_total IS NULL THEN
    v_total := jsonb_build_object(
      'vendas', 0, 'vendas_count', 0,
      'despesas_pagas', 0, 'investimento_pago', 0,
      'por_pagar', 0, 'ja_coberto', 0, 'pendentes_count', 0,
      'stock_unidades', 0, 'stock_valor', 0, 'activo_contabilistico', 0,
      'despesas_total', 0, 'activo_calculado', 0,
      'activo_total', 0, 'activo_liquido', 0,
      'saldo_manual', 0, 'meta', NULL, 'tem_manual', false
    );
  END IF;

  IF v_prov IS NULL THEN
    SELECT * INTO v_nac
    FROM public.indicadores_financeiros
    WHERE provincia_id IS NULL;

    SELECT valor INTO v_saldo_nac
    FROM public.saldos_contabilisticos
    WHERE provincia_id IS NULL;
  END IF;

  -- O valor da empresa toda, quando escrito, manda no total nacional. Sem ele,
  -- o total é a soma das províncias — e cada província pode ter o seu manual.
  v_tot_at   := COALESCE(v_nac.activo_total, v_saldo_nac,
                         (v_total->>'activo_total')::numeric, 0);
  v_tot_dr   := COALESCE(v_nac.despesas_reais,
                         (v_total->>'despesas_total')::numeric, 0);
  v_tot_meta := COALESCE(v_nac.meta_financeira, v_saldo_nac,
                         (v_total->>'meta')::numeric);
  v_tot_al   := COALESCE(
                  v_nac.activo_liquido,
                  CASE WHEN v_nac.activo_total IS NOT NULL OR v_saldo_nac IS NOT NULL
                       THEN v_tot_at - v_tot_dr
                       ELSE (v_total->>'activo_liquido')::numeric END,
                  0);

  v_total := v_total || jsonb_build_object(
    'saldo_manual', COALESCE(v_nac.activo_total, v_saldo_nac,
                             (v_total->>'saldo_manual')::numeric),
    'meta',         v_tot_meta,
    'origem',       CASE WHEN v_nac.id IS NOT NULL OR v_saldo_nac IS NOT NULL
                              OR (v_total->>'tem_manual')::boolean
                         THEN 'gestor' ELSE 'automatico' END,
    'vendas',       COALESCE(v_nac.vendas, (v_total->>'vendas')::numeric),
    'investimento_pago', COALESCE(v_nac.investimentos, (v_total->>'investimento_pago')::numeric),
    'por_pagar',    COALESCE(v_nac.valores_a_pagar, (v_total->>'por_pagar')::numeric),
    'despesas_total', v_tot_dr,
    'activo_contabilistico', COALESCE(v_nac.activo_contabilistico,
                                      (v_total->>'activo_contabilistico')::numeric),
    'activo_total', v_tot_at,
    'activo_liquido', v_tot_al,
    'progresso',    CASE
                      WHEN v_tot_meta IS NULL OR v_tot_meta <= 0 THEN NULL
                      ELSE round(100 * v_tot_al / v_tot_meta)
                    END,
    'excedido',     v_tot_dr > v_tot_at,
    'cobertura',    CASE
                      WHEN v_tot_dr > 0 THEN round(100 * v_tot_at / v_tot_dr)
                      ELSE 100
                    END
  );

  SELECT x INTO v_max
  FROM jsonb_array_elements(v_linhas) AS e(x)
  ORDER BY (x->>'activo_total')::numeric DESC
  LIMIT 1;

  SELECT COUNT(*) INTO v_risco
  FROM jsonb_array_elements(v_linhas) l
  WHERE (l->>'excedido')::boolean;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'linhas',       v_linhas,
    'total',        v_total,
    'maximo',       v_max,
    'em_risco',     v_risco
  );
END;
$$;

-- painel_financeiro (re-emitida de 0024_painel_financeiro.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.painel_financeiro(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov   uuid;
  v_linhas jsonb;
  v_total  jsonb;
  v_hist   jsonb;
  v_nac    public.indicadores_financeiros%ROWTYPE;
  v_saldo  numeric;
  v_soma   record;
  v_at     numeric;
  v_ac     numeric;
  v_inv    numeric;
  v_vp     numeric;
  v_meta   numeric;
  v_vendas numeric;
  v_dr     numeric;
  v_al     numeric;
  v_auto_at numeric;
  v_auto_ac numeric;
  v_auto_inv numeric;
  v_auto_vp numeric;
  v_auto_vendas numeric;
  v_auto_dr numeric;
  v_auto_al numeric;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar o painel financeiro' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH vendas AS (
    SELECT COALESCE(s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.vendas_validadas s
    WHERE s.status <> 'cancelled'
    GROUP BY 1
  ),
  gastos AS (
    SELECT COALESCE(d.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada'
    GROUP BY 1
  ),
  stock AS (
    SELECT COALESCE(i.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(i.quantity), 0)::int AS unidades,
           COALESCE(SUM(i.quantity * p.official_price), 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active
    GROUP BY 1
  ),
  comissoes AS (
    SELECT COALESCE(c.provincia_id, s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'pending'), 0)::numeric AS pendente
    FROM public.sale_commissions c
    JOIN public.vendas_validadas s ON s.id = c.sale_id
    GROUP BY 1
  ),
  base AS (
    SELECT pr.id,
           pr.nome,
           pr.codigo,
           COALESCE(v.valor, 0)        AS vendas_auto,
           COALESCE(v.qtd, 0)          AS vendas_count,
           COALESCE(g.pagas, 0)        AS despesas_pagas,
           COALESCE(g.investimento, 0) AS investimento_auto,
           COALESCE(g.por_pagar, 0)    AS por_pagar,
           COALESCE(g.ja_coberto, 0)   AS ja_coberto,
           COALESCE(g.pendentes, 0)    AS pendentes_count,
           COALESCE(st.unidades, 0)    AS stock_unidades,
           COALESCE(st.valor, 0)       AS stock_valor,
           COALESCE(cm.pendente, 0)    AS comissoes_pendentes,
           fi.activo_total             AS m_at,
           fi.activo_contabilistico    AS m_ac,
           fi.investimentos            AS m_inv,
           fi.valores_a_pagar          AS m_vp,
           fi.meta_financeira          AS m_meta,
           fi.vendas                   AS m_vendas,
           fi.despesas_reais           AS m_dr,
           fi.activo_liquido           AS m_al,
           fi.nota,
           fi.updated_at,
           fi.definido_por,
           (SELECT p.full_name FROM public.profiles p WHERE p.id = fi.definido_por) AS definido_por_nome,
           sa.valor                    AS saldo_antigo
    FROM public.provincias pr
    LEFT JOIN vendas v    ON v.pid = pr.id
    LEFT JOIN gastos g    ON g.pid = pr.id
    LEFT JOIN stock st    ON st.pid = pr.id
    LEFT JOIN comissoes cm ON cm.pid = pr.id
    LEFT JOIN public.indicadores_financeiros fi ON fi.provincia_id = pr.id
    LEFT JOIN public.saldos_contabilisticos  sa ON sa.provincia_id = pr.id
    WHERE v_prov IS NULL OR pr.id = v_prov
  ),
  ef AS (
    SELECT *,
           -- O saldo antigo é tratado como um activo total escrito à mão.
           COALESCE(m_at, saldo_antigo) AS man_at,
           COALESCE(m_meta, saldo_antigo) AS man_meta,
           COALESCE(m_at, saldo_antigo, vendas_auto + investimento_auto) AS at_ef,
           COALESCE(m_ac, stock_valor + investimento_auto) AS ac_ef,
           COALESCE(m_inv, investimento_auto) AS inv_ef,
           COALESCE(m_vp, por_pagar + comissoes_pendentes) AS vp_ef,
           COALESCE(m_vendas, vendas_auto) AS vendas_ef,
           COALESCE(m_dr, despesas_pagas + investimento_auto + ja_coberto + por_pagar) AS dr_ef
    FROM base
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'id',                id,
               'nome',              nome,
               'codigo',            codigo,
               'stock_unidades',    stock_unidades,
               'stock_valor',       stock_valor,
               'vendas_count',      vendas_count,
               'pendentes_count',   pendentes_count,
               'comissoes_pendentes', comissoes_pendentes,
               'despesas_pagas',    despesas_pagas,
               'ja_coberto',        ja_coberto,
               'nota',              nota,
               'definido_por',      definido_por_nome,
               'updated_at',        updated_at,
               'indicadores', jsonb_build_object(
                 'activo_total', jsonb_build_object(
                   'automatico', vendas_auto + investimento_auto,
                   'manual',     man_at,
                   'valor',      at_ef,
                   'origem',     CASE WHEN man_at IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'activo_contabilistico', jsonb_build_object(
                   'automatico', stock_valor + investimento_auto,
                   'manual',     m_ac,
                   'valor',      ac_ef,
                   'origem',     CASE WHEN m_ac IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'investimentos', jsonb_build_object(
                   'automatico', investimento_auto,
                   'manual',     m_inv,
                   'valor',      inv_ef,
                   'origem',     CASE WHEN m_inv IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'valores_a_pagar', jsonb_build_object(
                   'automatico', por_pagar + comissoes_pendentes,
                   'manual',     m_vp,
                   'valor',      vp_ef,
                   'origem',     CASE WHEN m_vp IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'meta_financeira', jsonb_build_object(
                   'automatico', NULL,
                   'manual',     man_meta,
                   'valor',      man_meta,
                   'origem',     CASE WHEN man_meta IS NULL THEN 'vazio' ELSE 'gestor' END),
                 'vendas', jsonb_build_object(
                   'automatico', vendas_auto,
                   'manual',     m_vendas,
                   'valor',      vendas_ef,
                   'origem',     CASE WHEN m_vendas IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'despesas_reais', jsonb_build_object(
                   'automatico', despesas_pagas + investimento_auto + ja_coberto + por_pagar,
                   'manual',     m_dr,
                   'valor',      dr_ef,
                   'origem',     CASE WHEN m_dr IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'activo_liquido', jsonb_build_object(
                   'automatico', (vendas_auto + investimento_auto)
                                 - (despesas_pagas + investimento_auto + ja_coberto + por_pagar),
                   'manual',     m_al,
                   'valor',      COALESCE(m_al, at_ef - dr_ef),
                   'origem',     CASE WHEN m_al IS NULL THEN 'automatico' ELSE 'gestor' END)
               )
             )
             ORDER BY at_ef DESC, nome
           ),
           '[]'::jsonb
         )
  INTO v_linhas
  FROM ef;

  SELECT SUM((l->'indicadores'->'activo_total'->>'automatico')::numeric)          AS auto_at,
         SUM((l->'indicadores'->'activo_contabilistico'->>'automatico')::numeric) AS auto_ac,
         SUM((l->'indicadores'->'investimentos'->>'automatico')::numeric)         AS auto_inv,
         SUM((l->'indicadores'->'valores_a_pagar'->>'automatico')::numeric)       AS auto_vp,
         SUM((l->'indicadores'->'vendas'->>'automatico')::numeric)                AS auto_vendas,
         SUM((l->'indicadores'->'despesas_reais'->>'automatico')::numeric)        AS auto_dr,
         SUM((l->'indicadores'->'activo_liquido'->>'automatico')::numeric)        AS auto_al,
         SUM((l->'indicadores'->'activo_total'->>'valor')::numeric)               AS val_at,
         SUM((l->'indicadores'->'activo_contabilistico'->>'valor')::numeric)      AS val_ac,
         SUM((l->'indicadores'->'investimentos'->>'valor')::numeric)              AS val_inv,
         SUM((l->'indicadores'->'valores_a_pagar'->>'valor')::numeric)            AS val_vp,
         SUM((l->'indicadores'->'vendas'->>'valor')::numeric)                     AS val_vendas,
         SUM((l->'indicadores'->'despesas_reais'->>'valor')::numeric)             AS val_dr,
         SUM((l->'indicadores'->'activo_liquido'->>'valor')::numeric)             AS val_al,
         SUM((l->>'vendas_count')::int)                                           AS vendas_count,
         SUM((l->>'pendentes_count')::int)                                        AS pendentes_count,
         SUM((l->>'stock_valor')::numeric)                                        AS stock_valor,
         SUM((l->>'stock_unidades')::int)                                         AS stock_unidades
  INTO v_soma
  FROM jsonb_array_elements(v_linhas) l;

  v_auto_at     := COALESCE(v_soma.auto_at, 0);
  v_auto_ac     := COALESCE(v_soma.auto_ac, 0);
  v_auto_inv    := COALESCE(v_soma.auto_inv, 0);
  v_auto_vp     := COALESCE(v_soma.auto_vp, 0);
  v_auto_vendas := COALESCE(v_soma.auto_vendas, 0);
  v_auto_dr     := COALESCE(v_soma.auto_dr, 0);
  v_auto_al     := COALESCE(v_soma.auto_al, 0);
  v_at          := COALESCE(v_soma.val_at, 0);
  v_ac          := COALESCE(v_soma.val_ac, 0);
  v_inv         := COALESCE(v_soma.val_inv, 0);
  v_vp          := COALESCE(v_soma.val_vp, 0);
  v_vendas      := COALESCE(v_soma.val_vendas, 0);
  v_dr          := COALESCE(v_soma.val_dr, 0);
  v_al          := COALESCE(v_soma.val_al, 0);

  -- O valor da empresa toda, quando escrito, manda no total nacional.
  IF v_prov IS NULL THEN
    SELECT * INTO v_nac
    FROM public.indicadores_financeiros
    WHERE provincia_id IS NULL;

    SELECT valor INTO v_saldo
    FROM public.saldos_contabilisticos
    WHERE provincia_id IS NULL;

    v_at     := COALESCE(v_nac.activo_total,          v_saldo, v_at);
    v_ac     := COALESCE(v_nac.activo_contabilistico, v_ac);
    v_inv    := COALESCE(v_nac.investimentos,         v_inv);
    v_vp     := COALESCE(v_nac.valores_a_pagar,       v_vp);
    v_meta   := COALESCE(v_nac.meta_financeira,       v_saldo);
    v_vendas := COALESCE(v_nac.vendas,                v_vendas);
    v_dr     := COALESCE(v_nac.despesas_reais,        v_dr);
    v_al     := COALESCE(v_nac.activo_liquido,        v_at - v_dr);
  ELSE
    -- Âmbito provincial: a meta é a da província (já vem no somatório).
    SELECT (l->'indicadores'->'meta_financeira'->>'valor')::numeric
    INTO v_meta
    FROM jsonb_array_elements(v_linhas) l
    LIMIT 1;
  END IF;

  v_total := jsonb_build_object(
    'indicadores', jsonb_build_object(
      'activo_total', jsonb_build_object(
        'automatico', v_auto_at,
        'manual',     CASE WHEN v_prov IS NULL THEN COALESCE(v_nac.activo_total, v_saldo) ELSE NULL END,
        'valor',      v_at,
        'origem',     CASE WHEN (v_prov IS NULL AND (v_nac.activo_total IS NOT NULL OR v_saldo IS NOT NULL))
                           THEN 'gestor' ELSE 'automatico' END),
      'activo_contabilistico', jsonb_build_object(
        'automatico', v_auto_ac,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.activo_contabilistico ELSE NULL END,
        'valor',      v_ac,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.activo_contabilistico IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'investimentos', jsonb_build_object(
        'automatico', v_auto_inv,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.investimentos ELSE NULL END,
        'valor',      v_inv,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.investimentos IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'valores_a_pagar', jsonb_build_object(
        'automatico', v_auto_vp,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.valores_a_pagar ELSE NULL END,
        'valor',      v_vp,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.valores_a_pagar IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'meta_financeira', jsonb_build_object(
        'automatico', NULL,
        'manual',     v_meta,
        'valor',      v_meta,
        'origem',     CASE WHEN v_meta IS NULL THEN 'vazio' ELSE 'gestor' END),
      'vendas', jsonb_build_object(
        'automatico', v_auto_vendas,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.vendas ELSE NULL END,
        'valor',      v_vendas,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.vendas IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'despesas_reais', jsonb_build_object(
        'automatico', v_auto_dr,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.despesas_reais ELSE NULL END,
        'valor',      v_dr,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.despesas_reais IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'activo_liquido', jsonb_build_object(
        'automatico', v_auto_al,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.activo_liquido ELSE NULL END,
        'valor',      v_al,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.activo_liquido IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END)
    ),
    'activo_bruto',   v_at + v_ac,
    'excedido',       v_dr > v_at,
    'progresso',      CASE
                        WHEN v_meta IS NULL OR v_meta <= 0 THEN NULL
                        ELSE round(100 * v_al / v_meta)
                      END,
    'vendas_count',   COALESCE(v_soma.vendas_count, 0),
    'pendentes_count', COALESCE(v_soma.pendentes_count, 0),
    'stock_valor',    COALESCE(v_soma.stock_valor, 0),
    'stock_unidades', COALESCE(v_soma.stock_unidades, 0)
  );

  SELECT COALESCE(jsonb_agg(h ORDER BY ordem DESC, id DESC), '[]'::jsonb)
  INTO v_hist
  FROM (
    SELECT hi.created_at AS ordem,
           hi.id,
           jsonb_build_object(
             'id',             hi.id,
             'provincia_id',   hi.provincia_id,
             'provincia',      pr.nome,
             'campo',          hi.campo,
             'valor_anterior', hi.valor_anterior,
             'valor_novo',     hi.valor_novo,
             'nota',           hi.nota,
             'quem',           p.full_name,
             'quando',         hi.created_at
           ) AS h
    FROM public.indicadores_financeiros_hist hi
    LEFT JOIN public.provincias pr ON pr.id = hi.provincia_id
    LEFT JOIN public.profiles   p  ON p.id  = hi.alterado_por
    WHERE public.can_manage_province(hi.provincia_id)
      AND (v_prov IS NULL OR hi.provincia_id = v_prov)
    ORDER BY hi.created_at DESC, hi.id DESC
    LIMIT 40
  ) x;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'pode_editar',  public.is_manager() AND public.can_manage_province(v_prov),
    'linhas',       v_linhas,
    'total',        v_total,
    'historico',    v_hist
  );
END;
$$;

-- lojas_overview (re-emitida de 0025_lojas.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.lojas_overview(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov   uuid;
  v_lojas  jsonb;
  v_total  jsonb;
BEGIN
  IF NOT (public.is_manager() OR public.is_store_seller()) THEN
    RAISE EXCEPTION 'Apenas a loja e a gestão consultam as lojas' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH stock AS (
    SELECT i.loja_id,
           COALESCE(SUM(i.quantity), 0)::int AS unidades,
           COALESCE(SUM(i.quantity * p.official_price), 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active AND i.loja_id IS NOT NULL
    GROUP BY 1
  ),
  vendas AS (
    SELECT s.loja_id,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.vendas_validadas s
    WHERE s.status <> 'cancelled' AND s.loja_id IS NOT NULL
    GROUP BY 1
  ),
  gastos AS (
    SELECT d.loja_id,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada' AND d.loja_id IS NOT NULL
    GROUP BY 1
  ),
  comissoes AS (
    SELECT s.loja_id,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'pending'), 0)::numeric AS pendente
    FROM public.sale_commissions c
    JOIN public.vendas_validadas s ON s.id = c.sale_id
    WHERE s.loja_id IS NOT NULL
    GROUP BY 1
  ),
  base AS (
    SELECT l.id,
           l.codigo,
           l.nome,
           l.provincia_id,
           pr.nome AS provincia,
           l.manager_id,
           p.full_name AS manager,
           l.telefone,
           l.endereco,
           l.nota AS loja_nota,
           l.is_default,
           l.is_active,
           COALESCE(st.unidades, 0)     AS stock_unidades,
           COALESCE(st.valor, 0)        AS stock_valor,
           COALESCE(v.valor, 0)         AS vendas,
           COALESCE(v.qtd, 0)           AS vendas_count,
           COALESCE(g.pagas, 0)         AS despesas_pagas,
           COALESCE(g.investimento, 0)  AS investimento_pago,
           COALESCE(g.por_pagar, 0)     AS por_pagar,
           COALESCE(g.ja_coberto, 0)    AS ja_coberto,
           COALESCE(g.pendentes, 0)     AS pendentes_count,
           COALESCE(cm.pendente, 0)     AS comissoes_pendentes,
           li.caixa                     AS m_caixa,
           li.saldo                     AS m_saldo,
           li.investimento              AS m_inv,
           li.valores_a_pagar           AS m_vp,
           li.nota,
           li.updated_at,
           public.pode_editar_loja(l.id) AS pode_editar
    FROM public.lojas l
    JOIN public.provincias pr ON pr.id = l.provincia_id
    LEFT JOIN public.profiles p ON p.id = l.manager_id
    LEFT JOIN stock st      ON st.loja_id = l.id
    LEFT JOIN vendas v      ON v.loja_id = l.id
    LEFT JOIN gastos g      ON g.loja_id = l.id
    LEFT JOIN comissoes cm  ON cm.loja_id = l.id
    LEFT JOIN public.lojas_indicadores li ON li.loja_id = l.id
    WHERE (v_prov IS NULL OR l.provincia_id = v_prov)
      AND (
        public.is_national()
        OR public.can_manage_province(l.provincia_id)
        OR l.id = public.minha_loja()
      )
  ),
  ef AS (
    SELECT *,
           COALESCE(m_caixa, vendas - despesas_pagas - investimento_pago) AS caixa,
           COALESCE(m_saldo, vendas - (despesas_pagas + investimento_pago
                                       + ja_coberto + por_pagar)) AS saldo,
           COALESCE(m_inv, investimento_pago) AS investimento,
           COALESCE(m_vp, por_pagar + comissoes_pendentes) AS valores_a_pagar
    FROM base
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'id', id, 'codigo', codigo, 'nome', nome,
               'provincia_id', provincia_id, 'provincia', provincia,
               'manager_id', manager_id, 'manager', manager,
               'telefone', telefone, 'endereco', endereco, 'loja_nota', loja_nota,
               'is_default', is_default, 'is_active', is_active,
               'stock_unidades', stock_unidades, 'stock_valor', stock_valor,
               'vendas', vendas, 'vendas_count', vendas_count,
               'despesas_pagas', despesas_pagas,
               'investimento_pago', investimento_pago,
               'por_pagar', por_pagar, 'ja_coberto', ja_coberto,
               'pendentes_count', pendentes_count,
               'comissoes_pendentes', comissoes_pendentes,
               'caixa', jsonb_build_object(
                 'automatico', vendas - despesas_pagas - investimento_pago,
                 'manual', m_caixa, 'valor', caixa,
                 'origem', CASE WHEN m_caixa IS NULL THEN 'automatico' ELSE 'gestor' END),
               'saldo', jsonb_build_object(
                 'automatico', vendas - (despesas_pagas + investimento_pago
                                         + ja_coberto + por_pagar),
                 'manual', m_saldo, 'valor', saldo,
                 'origem', CASE WHEN m_saldo IS NULL THEN 'automatico' ELSE 'gestor' END),
               'investimento', jsonb_build_object(
                 'automatico', investimento_pago,
                 'manual', m_inv, 'valor', investimento,
                 'origem', CASE WHEN m_inv IS NULL THEN 'automatico' ELSE 'gestor' END),
               'valores_a_pagar', jsonb_build_object(
                 'automatico', por_pagar + comissoes_pendentes,
                 'manual', m_vp, 'valor', valores_a_pagar,
                 'origem', CASE WHEN m_vp IS NULL THEN 'automatico' ELSE 'gestor' END),
               'pode_editar', pode_editar,
               'nota', nota, 'updated_at', updated_at
             )
             ORDER BY is_default DESC, nome
           ),
           '[]'::jsonb
         )
  INTO v_lojas
  FROM ef;

  SELECT jsonb_build_object(
           'lojas',          COUNT(*),
           'stock_unidades', COALESCE(SUM((l->>'stock_unidades')::int), 0),
           'stock_valor',    COALESCE(SUM((l->>'stock_valor')::numeric), 0),
           'vendas',         COALESCE(SUM((l->>'vendas')::numeric), 0),
           'despesas_pagas', COALESCE(SUM((l->>'despesas_pagas')::numeric), 0),
           'investimento_pago', COALESCE(SUM((l->>'investimento_pago')::numeric), 0),
           'por_pagar',      COALESCE(SUM((l->>'por_pagar')::numeric), 0),
           'caixa',          COALESCE(SUM((l->'caixa'->>'valor')::numeric), 0),
           'saldo',          COALESCE(SUM((l->'saldo'->>'valor')::numeric), 0)
         )
  INTO v_total
  FROM jsonb_array_elements(v_lojas) l;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'lojas',        v_lojas,
    'total',        v_total
  );
END;
$$;

-- minhas_comissoes (re-emitida de 0015_promocoes_levantamentos.sql, com a leitura trocada)
CREATE OR REPLACE FUNCTION public.minhas_comissoes(p_limite int DEFAULT 100)
RETURNS TABLE (
  sale_id     uuid,
  referencia  text,
  criada_em   timestamptz,
  produto     text,
  quantidade  int,
  total       numeric,
  taxa        numeric,
  comissao    numeric,
  estado      text,
  provincia   text,
  metodo      text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT s.id,
         s.reference,
         s.created_at,
         COALESCE(NULLIF(it.nome, ''), 'Venda ' || s.reference),
         it.quantidade,
         it.valor,
         c.rate,
         ROUND(it.valor * c.rate, 2),
         CASE
           WHEN c.status = 'cancelled' THEN 'cancelada'
           WHEN s.status = 'cancelled' THEN 'cancelada'
           WHEN s.payment_status <> 'paid' THEN 'pendente'
           WHEN c.status = 'paid' THEN 'paga'
           ELSE 'disponivel'
         END,
         pr.nome,
         s.payment_method
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  LEFT JOIN public.provincias pr ON pr.id = c.provincia_id
  CROSS JOIN LATERAL (
    SELECT COALESCE(NULLIF(si.product_snapshot->>'name', ''), p.name) AS nome,
           si.quantity::int AS quantidade,
           si.total_price   AS valor
    FROM public.sale_items si
    LEFT JOIN public.products p ON p.id = si.product_id
    WHERE si.sale_id = s.id
    UNION ALL
    SELECT NULL::text, 1, s.total_amount
    WHERE NOT EXISTS (SELECT 1 FROM public.sale_items x WHERE x.sale_id = s.id)
  ) it
  WHERE c.seller_id = auth.uid()
  ORDER BY s.created_at DESC, it.nome
  LIMIT GREATEST(COALESCE(p_limite, 100), 1);
$$;

-- -----------------------------------------------------------------------------
-- 9. REGISTAR A VENDA
-- -----------------------------------------------------------------------------
-- 9.1 `register_sale` — igual à 0041, com duas diferenças: o movimento de
--     stock aponta para a linha de inventário que mexeu (para a devolução ser
--     exacta) e a resposta diz em que estado a venda ficou.
CREATE OR REPLACE FUNCTION public.register_sale(
  p_items          jsonb,
  p_customer_id    uuid DEFAULT NULL,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_seller_id      uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_seller   uuid;
  v_sale_id  uuid;
  v_ref      text;
  v_item     jsonb;
  v_prod     record;
  v_inv      record;
  v_prov     uuid;
  v_qty      int;
  v_price    numeric(12,2);
  v_tabela   numeric(12,2);
  v_pedido   text;
  v_negocia  boolean := false;
  v_total    numeric(12,2) := 0;
  v_existing public.sales;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem registar vendas' USING ERRCODE = '42501';
  END IF;

  v_seller := COALESCE(p_seller_id, v_uid);

  IF v_seller <> v_uid THEN
    IF NOT public.is_manager() THEN
      RAISE EXCEPTION 'Só a gestão regista vendas em nome de outra pessoa'
        USING ERRCODE = '42501';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM public.seller_profiles sp
      JOIN public.profiles p ON p.id = sp.id
      WHERE sp.id = v_seller
        AND p.is_active
    ) THEN
      RAISE EXCEPTION 'Esse colaborador não existe ou está inactivo'
        USING ERRCODE = '22023';
    END IF;

    IF NOT public.is_national()
       AND public.my_province() IS NOT NULL
       AND (SELECT p.provincia_id FROM public.profiles p WHERE p.id = v_seller)
           IS DISTINCT FROM public.my_province() THEN
      RAISE EXCEPTION 'Esse colaborador não é da sua província' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF p_items IS NULL OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  IF p_customer_id IS NOT NULL
     AND NOT public.is_manager()
     AND NOT public.is_my_customer(p_customer_id) THEN
    RAISE EXCEPTION 'Cliente não associado a este vendedor' USING ERRCODE = '42501';
  END IF;

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales s
    WHERE s.seller_id = v_seller AND s.client_ref = p_client_ref;

    IF FOUND THEN
      RETURN jsonb_build_object(
        'sale_id', v_existing.id,
        'reference', v_existing.reference,
        'total', v_existing.total_amount,
        'estado', v_existing.estado_venda,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_sale_reference();
  v_prov := public.my_province();

  IF v_prov IS NULL AND public.is_manager() THEN
    SELECT pr.id INTO v_prov FROM public.provincias pr WHERE pr.is_default LIMIT 1;
  END IF;

  -- Toda a venda nasce por validar — mesmo a registada pela gestão. O
  -- `p_payment_status` deixa de mandar: quem confirma o pagamento é a gestão,
  -- depois de validar, e só pela RPC.
  INSERT INTO public.sales (
    reference, client_ref, seller_id, customer_id, payment_method,
    payment_status, notes, is_offline, sync_status, provincia_id, estado_venda
  )
  VALUES (
    v_ref, p_client_ref, v_seller, p_customer_id,
    NULLIF(btrim(p_payment_method), ''), 'pending',
    NULLIF(btrim(p_notes), ''), p_client_ref IS NOT NULL, 'synced', v_prov,
    'pendente_validacao'
  )
  RETURNING id INTO v_sale_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT p.id, p.name, p.sku, p.official_price, p.promotional_price, p.is_active, p.provincia_id
      INTO v_prod
    FROM public.products p
    WHERE p.id = (v_item->>'product_id')::uuid;

    IF NOT FOUND OR NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível';
    END IF;

    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    v_tabela := round(COALESCE(v_prod.promotional_price, v_prod.official_price), 2);
    v_price  := v_tabela;
    v_negocia := false;

    -- ------------------------------------------------------- preço negociado
    -- Quem regista a venda pode escrever o preço que praticou. Um valor igual
    -- ao da tabela não é alteração.
    v_pedido := NULLIF(btrim(COALESCE(v_item->>'unit_price', '')), '');

    IF v_pedido IS NOT NULL THEN
      IF v_pedido !~ '^[0-9]+([.,][0-9]+)?$' THEN
        RAISE EXCEPTION 'Preço inválido na linha de %: use só números', v_prod.name
          USING ERRCODE = '22023';
      END IF;

      IF round(replace(v_pedido, ',', '.')::numeric, 2) <> v_tabela THEN
        v_price := round(replace(v_pedido, ',', '.')::numeric, 2);

        IF v_price <= 0 THEN
          RAISE EXCEPTION 'O preço de % tem de ser maior que zero', v_prod.name
            USING ERRCODE = '22023';
        END IF;

        v_negocia := true;
      END IF;
    END IF;

    SELECT i.id, i.quantity INTO v_inv
    FROM public.inventory i
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov
    LIMIT 1;

    IF NOT FOUND AND v_prov IS NOT NULL THEN
      SELECT i.id, i.quantity INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_prod.id AND i.provincia_id IS NULL
      LIMIT 1;
    END IF;

    IF v_inv.id IS NOT NULL THEN
      IF v_inv.quantity < v_qty THEN
        RAISE EXCEPTION 'Stock insuficiente para % (disponível: %)', v_prod.name, v_inv.quantity;
      END IF;

      UPDATE public.inventory i
      SET quantity = i.quantity - v_qty, updated_at = now()
      WHERE i.id = v_inv.id;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, inventory_id, type, quantity,
        previous_quantity, new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_prov, v_inv.id, 'out', v_qty, v_inv.quantity, v_inv.quantity - v_qty,
        v_ref, 'Venda registada (por validar)', v_uid
      );
    END IF;

    INSERT INTO public.sale_items (
      sale_id, product_id, quantity, unit_price, total_price, product_snapshot
    )
    VALUES (
      v_sale_id, v_prod.id, v_qty, v_price, v_price * v_qty,
      jsonb_build_object(
        'name', v_prod.name,
        'sku', v_prod.sku,
        'official_price', v_prod.official_price,
        'promotional_price', v_prod.promotional_price,
        'preco_tabela', v_tabela,
        'preco_negociado', v_negocia,
        'sold_at', now()
      )
    );
  END LOOP;

  SELECT COALESCE(SUM(si.total_price), 0) INTO v_total
  FROM public.sale_items si WHERE si.sale_id = v_sale_id;

  RETURN jsonb_build_object(
    'sale_id', v_sale_id,
    'reference', v_ref,
    'total', v_total,
    'estado', 'pendente_validacao',
    'duplicated', false,
    'seller_id', v_seller
  );
END;
$$;


-- 9.2 `registar_venda_loja` — venda ao balcão. Passa a nascer por validar
--     como todas as outras, e o movimento de stock fica ligado à linha certa.
CREATE OR REPLACE FUNCTION public.registar_venda_loja(
  p_items          jsonb,
  p_payment_method text DEFAULT 'dinheiro',
  p_customer_phone text DEFAULT NULL,
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_provincia_id   uuid DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'paid'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_prov      uuid := COALESCE(p_provincia_id, public.my_province());
  v_item      jsonb;
  v_prod      public.products;
  v_qty       int;
  v_price     numeric(12,2);
  v_total     numeric(12,2) := 0;
  v_stock     int;
  v_inv_id    uuid;
  v_sale_id   uuid;
  v_ref       text;
  v_existing  public.sales;
  v_telefone  text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.can_sell_at_store() THEN
    RAISE EXCEPTION 'Apenas a loja e a gerência podem registar vendas ao balcão'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_manager() AND v_prov IS DISTINCT FROM public.my_province() THEN
    RAISE EXCEPTION 'Só pode vender na sua província' USING ERRCODE = '42501';
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales s
    WHERE s.seller_id = v_uid AND s.client_ref = p_client_ref;

    IF FOUND THEN
      RETURN jsonb_build_object(
        'sale_id', v_existing.id,
        'reference', v_existing.reference,
        'total', v_existing.total_amount,
        'estado', v_existing.estado_venda,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_sale_reference();
  v_telefone := public.normalize_phone(p_customer_phone);

  INSERT INTO public.sales (
    reference, client_ref, seller_id, total_amount, payment_status,
    payment_method, notes, provincia_id, is_offline, sync_status, estado_venda
  )
  VALUES (
    v_ref, p_client_ref, v_uid, 0, 'pending',
    NULLIF(btrim(COALESCE(p_payment_method, '')), ''),
    NULLIF(btrim(COALESCE(p_notes, '')), ''), v_prov, false, 'synced',
    'pendente_validacao'
  )
  RETURNING id INTO v_sale_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := GREATEST(COALESCE((v_item->>'quantity')::int, 0), 0);

    IF v_qty = 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT * INTO v_prod FROM public.products
    WHERE id = (v_item->>'product_id')::uuid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente';
    END IF;

    -- Preço da base de dados. O que o browser manda é ignorado de propósito.
    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

    v_inv_id := NULL;
    SELECT i.id, COALESCE(i.quantity, 0) INTO v_inv_id, v_stock
    FROM public.inventory i
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov
    FOR UPDATE;

    v_stock := COALESCE(v_stock, 0);

    IF v_stock < v_qty THEN
      RAISE EXCEPTION 'Stock insuficiente para «%»: pediu %, existem %',
        v_prod.name, v_qty, v_stock USING ERRCODE = '23514';
    END IF;

    IF v_inv_id IS NOT NULL THEN
      UPDATE public.inventory i
      SET quantity = i.quantity - v_qty,
          updated_at = now()
      WHERE i.id = v_inv_id;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, inventory_id, type, quantity,
        previous_quantity, new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_prov, v_inv_id, 'out', v_qty, v_stock, v_stock - v_qty,
        v_ref, 'Venda ao balcão (por validar)', v_uid
      );
    END IF;

    INSERT INTO public.sale_items (
      sale_id, product_id, quantity, unit_price, total_price, product_snapshot
    )
    VALUES (
      v_sale_id, v_prod.id, v_qty, v_price, v_price * v_qty,
      jsonb_build_object('name', v_prod.name, 'sku', v_prod.sku)
    );

    v_total := v_total + (v_price * v_qty);
  END LOOP;

  UPDATE public.sales SET total_amount = v_total, updated_at = now()
  WHERE id = v_sale_id;

  IF v_telefone IS NOT NULL THEN
    UPDATE public.sales
    SET notes = concat_ws(' · ', NULLIF(notes, ''), 'Contacto: ' || v_telefone)
    WHERE id = v_sale_id;
  END IF;

  RETURN jsonb_build_object(
    'sale_id', v_sale_id,
    'reference', v_ref,
    'total', v_total,
    'estado', 'pendente_validacao',
    'items', jsonb_array_length(p_items),
    'provincia_id', v_prov
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 10. AS OPERAÇÕES DA GESTÃO
-- -----------------------------------------------------------------------------
-- 10.1 Validar ou rejeitar.
CREATE OR REPLACE FUNCTION public.validar_venda(
  p_venda   uuid,
  p_decisao text DEFAULT 'validada',
  p_motivo  text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s    public.sales;
  v_dec  text := CASE WHEN p_decisao IN ('validada', 'rejeitada') THEN p_decisao END;
  v_mot  text := NULLIF(btrim(COALESCE(p_motivo, '')), '');
  v_por  text;
  v_mov  record;
  v_inv  uuid;
  v_qtd  int;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão valida vendas.' USING ERRCODE = '42501';
  END IF;

  IF v_dec IS NULL THEN
    RAISE EXCEPTION 'Decisão inválida: use «validada» ou «rejeitada».'
      USING ERRCODE = '22023';
  END IF;

  IF v_dec = 'rejeitada' AND v_mot IS NULL THEN
    RAISE EXCEPTION 'Para rejeitar é preciso escrever o motivo.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;

  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;

  IF v_s.status = 'cancelled' THEN
    RAISE EXCEPTION 'Esta venda está anulada.';
  END IF;

  IF v_s.estado_venda = 'pago' THEN
    RAISE EXCEPTION 'Esta venda já está paga. Reabra o pagamento antes de a revalidar.';
  END IF;

  IF v_s.estado_venda = v_dec THEN
    RAISE EXCEPTION 'Esta venda já está %.',
      CASE WHEN v_dec = 'validada' THEN 'validada' ELSE 'rejeitada' END;
  END IF;

  IF v_dec = 'rejeitada' AND EXISTS (
    SELECT 1 FROM public.sale_commissions c
    WHERE c.sale_id = p_venda AND c.status = 'paid'
  ) THEN
    RAISE EXCEPTION
      'A comissão desta venda já foi paga ao colaborador. Trate do levantamento antes de a rejeitar.'
      USING ERRCODE = '42501';
  END IF;

  -- A nota do evento viaja por aqui: o gatilho lê e o valor é limpo a seguir.
  PERFORM set_config('inuka.evento_detalhe', COALESCE(v_mot, ''), true);

  -- Rejeitar devolve o stock que saiu no registo.
  IF v_dec = 'rejeitada' THEN
    FOR v_mov IN
      SELECT m.product_id, m.provincia_id, m.loja_id, m.inventory_id, m.quantity
      FROM public.inventory_movements m
      WHERE m.reference = v_s.reference AND m.type = 'out'
      ORDER BY m.created_at
    LOOP
      v_inv := v_mov.inventory_id;

      -- Movimentos anteriores à 0042 não apontam para a linha: procura-se a
      -- mais provável (mesmo produto, mesma província e mesma loja).
      IF v_inv IS NULL THEN
        SELECT i.id INTO v_inv
        FROM public.inventory i
        WHERE i.product_id = v_mov.product_id
          AND i.provincia_id IS NOT DISTINCT FROM v_mov.provincia_id
          AND i.loja_id IS NOT DISTINCT FROM v_mov.loja_id
        ORDER BY i.updated_at DESC
        LIMIT 1;
      END IF;

      IF v_inv IS NULL THEN
        CONTINUE;
      END IF;

      UPDATE public.inventory i
      SET quantity = i.quantity + v_mov.quantity, updated_at = now()
      WHERE i.id = v_inv
      RETURNING i.quantity INTO v_qtd;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, loja_id, inventory_id, type, quantity,
        previous_quantity, new_quantity, reference, notes, created_by
      )
      VALUES (
        v_mov.product_id, v_mov.provincia_id, v_mov.loja_id, v_inv, 'return',
        v_mov.quantity, v_qtd - v_mov.quantity, v_qtd, v_s.reference,
        'Venda rejeitada — stock devolvido', auth.uid()
      );
    END LOOP;
  END IF;

  UPDATE public.sales
  SET estado_venda    = v_dec,
      motivo_rejeicao = CASE WHEN v_dec = 'rejeitada' THEN v_mot ELSE NULL END,
      updated_at      = now()
  WHERE id = p_venda;

  PERFORM set_config('inuka.evento_detalhe', '', true);

  SELECT p.full_name INTO v_por FROM public.profiles p WHERE p.id = auth.uid();

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_s.seller_id,
    'venda',
    CASE WHEN v_dec = 'validada' THEN '✅ Venda validada' ELSE '❌ Venda rejeitada' END,
    'A venda ' || v_s.reference || ' (' || round(v_s.total_amount)::text || ' Kz) foi ' ||
      CASE WHEN v_dec = 'validada'
           THEN 'validada pela gestão. Fica a aguardar o pagamento.'
           ELSE 'rejeitada: ' || v_mot END,
    jsonb_build_object(
      'sale_id', p_venda,
      'reference', v_s.reference,
      'estado', v_dec,
      'motivo', v_mot
    )
  );

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'reference', v_s.reference,
    'estado', v_dec,
    'decidido_por', COALESCE(v_por, 'Gestão'),
    'decidido_em', now(),
    'valor', v_s.total_amount
  );
END;
$$;


-- 10.2 Voltar a pôr em análise (um engano na decisão, ou um registo que a
--      gestão quer ver outra vez).
CREATE OR REPLACE FUNCTION public.reabrir_validacao(
  p_venda  uuid,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s public.sales;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão reabre a validação de uma venda.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;

  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;

  IF v_s.status = 'cancelled' THEN
    RAISE EXCEPTION 'Esta venda está anulada.';
  END IF;

  IF v_s.estado_venda = 'pendente_validacao' THEN
    RAISE EXCEPTION 'Esta venda já está pendente de validação.';
  END IF;

  IF v_s.estado_venda = 'pago' THEN
    RAISE EXCEPTION 'Esta venda está paga. Reabra o pagamento primeiro.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.sale_commissions c
    WHERE c.sale_id = p_venda AND c.status = 'paid'
  ) THEN
    RAISE EXCEPTION
      'A comissão desta venda já foi paga ao colaborador. Trate do levantamento antes de a reabrir.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('inuka.evento_detalhe', COALESCE(NULLIF(btrim(COALESCE(p_motivo, '')), ''), ''), true);

  UPDATE public.sales
  SET estado_venda = 'pendente_validacao',
      updated_at   = now()
  WHERE id = p_venda;

  PERFORM set_config('inuka.evento_detalhe', '', true);

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'estado', 'pendente_validacao'
  );
END;
$$;


-- 10.3 Confirmar o pagamento — só depois de os valores entrarem, e só numa
--      venda já validada.
CREATE OR REPLACE FUNCTION public.confirmar_pagamento_venda(p_venda uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s   public.sales;
  v_por text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão confirma pagamentos.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;

  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;

  IF v_s.status = 'cancelled' THEN
    RAISE EXCEPTION 'Esta venda está anulada — não há pagamento a confirmar.';
  END IF;

  IF v_s.estado_venda = 'pendente_validacao' THEN
    RAISE EXCEPTION 'Valide a venda antes de confirmar o pagamento.';
  END IF;

  IF v_s.estado_venda = 'rejeitada' THEN
    RAISE EXCEPTION 'Esta venda foi rejeitada — não há pagamento a confirmar.';
  END IF;

  IF v_s.estado_venda = 'pago' THEN
    RAISE EXCEPTION 'Esta venda já está confirmada como paga.';
  END IF;

  UPDATE public.sales
  SET estado_venda         = 'pago',
      payment_confirmed_at = now(),
      payment_confirmed_by = auth.uid(),
      updated_at           = now()
  WHERE id = p_venda;

  SELECT p.full_name INTO v_por FROM public.profiles p WHERE p.id = auth.uid();

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_s.seller_id,
    'venda',
    '💰 Pagamento confirmado',
    'A gestão confirmou o pagamento da venda ' || v_s.reference ||
      ' (' || round(v_s.total_amount)::text || ' Kz).',
    jsonb_build_object('sale_id', p_venda, 'reference', v_s.reference, 'estado', 'pago')
  );

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'estado', 'pago',
    'confirmado_em', now(),
    'confirmado_por', COALESCE(v_por, 'Gestão'),
    'valor', v_s.total_amount,
    'saldo', public.saldo_colaborador(v_s.seller_id)
  );
END;
$$;


-- 10.4 Reabrir o pagamento — a venda volta a «pendente de pagamento» e a
--      comissão deixa de contar como recebida.
CREATE OR REPLACE FUNCTION public.reabrir_pagamento_venda(
  p_venda  uuid,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s public.sales;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão reabre pagamentos.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;

  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;

  IF v_s.estado_venda <> 'pago' THEN
    RAISE EXCEPTION 'Esta venda ainda não estava confirmada.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.sale_commissions c
    WHERE c.sale_id = p_venda AND c.status = 'paid'
  ) THEN
    RAISE EXCEPTION
      'A comissão desta venda já foi paga ao colaborador. Anule o levantamento antes de reabrir.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('inuka.evento_detalhe', COALESCE(p_motivo, ''), true);

  UPDATE public.sales
  SET estado_venda         = 'pendente_pagamento',
      payment_confirmed_at = NULL,
      payment_confirmed_by = NULL,
      updated_at           = now()
  WHERE id = p_venda;

  PERFORM set_config('inuka.evento_detalhe', '', true);

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'estado', 'pendente_pagamento',
    'saldo', public.saldo_colaborador(v_s.seller_id)
  );
END;
$$;


-- 10.5 O histórico de uma venda: quem mudou o quê, e quando.
CREATE OR REPLACE FUNCTION public.historico_venda(p_venda uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s   public.sales;
  v_out jsonb;
BEGIN
  SELECT * INTO v_s FROM public.sales WHERE id = p_venda;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;

  IF NOT (public.is_manager() OR v_s.seller_id = auth.uid()) THEN
    RAISE EXCEPTION 'Sem permissão para ver o histórico desta venda' USING ERRCODE = '42501';
  END IF;

  IF public.is_manager() AND NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', e.id,
           'tipo', e.tipo,
           'de', e.de,
           'para', e.para,
           'detalhe', e.detalhe,
           'em', e.em,
           'por', e.por,
           'por_nome', p.full_name
         ) ORDER BY e.ordem), '[]'::jsonb)
  INTO v_out
  FROM public.sale_events e
  LEFT JOIN public.profiles p ON p.id = e.por
  WHERE e.sale_id = p_venda;

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'reference', v_s.reference,
    'estado', v_s.estado_venda,
    'eventos', v_out
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 11. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.venda_conta(text)                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.validar_venda(uuid, text, text)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.reabrir_validacao(uuid, text)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirmar_pagamento_venda(uuid)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.reabrir_pagamento_venda(uuid, text)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.historico_venda(uuid)                    TO authenticated;
GRANT EXECUTE ON FUNCTION public.levantamento_resumo(uuid)                TO authenticated;
GRANT EXECUTE ON FUNCTION public.saldo_colaborador(uuid)                  TO authenticated;
GRANT EXECUTE ON FUNCTION public.vendas_gestao(text, uuid, int)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.saldos_equipa(uuid)                      TO authenticated;
GRANT EXECUTE ON FUNCTION public.register_sale(
  jsonb, uuid, text, public.payment_status, text, text, uuid)             TO authenticated;
GRANT EXECUTE ON FUNCTION public.registar_venda_loja(
  jsonb, text, text, text, text, uuid, public.payment_status)             TO authenticated;


-- -----------------------------------------------------------------------------
-- 12. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   -- a fila da gestão
--   SELECT * FROM public.vendas_gestao('por_validar');
--
--   -- o que mudou numa venda
--   SELECT public.historico_venda('<uuid>');
--
--   -- nenhuma venda por validar pode ter comissão
--   SELECT count(*) FROM public.sale_commissions c
--   JOIN public.sales s ON s.id = c.sale_id
--   WHERE s.estado_venda IN ('pendente_validacao', 'rejeitada')
--     AND c.status <> 'cancelled';
