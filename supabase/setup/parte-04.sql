-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS · PARTE 04 DE 04
-- =============================================================================
--  COMO USAR
--  1. Supabase -> SQL Editor -> New query
--  2. Cole TODO este ficheiro
--  3. RUN
--  4. Só depois de terminar sem erros, avance para a parte seguinte.
--
--  APLICAR POR ORDEM. Este ficheiro cobre:
--     VALIDAÇÃO DA VENDA PELA GESTÃO
--     … até …
--     CONTROLO NACIONAL DO PROPRIETÁRIO E ISOLAMENTO PROVINCIAL
--
--  É idempotente: repetir uma parte não estraga nada.
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
-- =============================================================================


-- ###########################################################################
-- ##  VALIDAÇÃO DA VENDA PELA GESTÃO
-- ###########################################################################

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


-- ###########################################################################
-- ##  CICLO MENSAL DO DIA 8 E PERCENTAGEM POR VENDA
-- ###########################################################################

-- =============================================================================
-- 0043 — CICLO MENSAL (DIA 8) E PERCENTAGEM POR VENDA
-- =============================================================================
--  O QUE SE PEDIU
--    · O «mês» da INUKA não é o mês do calendário: começa no dia 8.
--    · No primeiro dia de cada ciclo a percentagem de TODOS os colaboradores
--      volta a 10%, e a meta e o contador de vendas do mês recomeçam.
--    · Aplicar isto agora NÃO mexe em nada do que já está: a renovação só
--      começa no ciclo seguinte ao da instalação (`renovar_a_partir`).
--    · A gestão pode editar a percentagem a pagar NUMA venda, e só nessa.
--
--  COMO A RENOVAÇÃO ACONTECE SEM UM TRABALHO AGENDADO
--    Não há cron, nem botão, nem atualização em massa de linhas. A taxa e o
--    período são *derivados da data*: `taxa_comissao_efetiva_em()` recebe a
--    data da venda e escolhe o ciclo a que ela pertence. Um ciclo novo não
--    tem linha em `comissao_ciclos` ⇒ vale a taxa padrão (10%).
--    Assim, no dia 8, todos «voltam» a 10% sem ninguém escrever na base.
--
--  O CORTE (`renovar_a_partir`)
--    Calculado no momento em que a migração corre: início do ciclo SEGUINTE.
--    Instalada a 2026-12-08, a renovação começa a 2027-01-08. Todo o dado
--    anterior continua a ser lido exatamente como era (taxa pessoal antiga,
--    mês do calendário). Só a partir do corte é que o ciclo manda.
--
--  AS DUAS TAXAS
--    · `comissao_ciclos` — percentagem de uma pessoa NUM ciclo. A gestão pode
--      alterá-la; no ciclo seguinte não existe e volta aos 10%.
--    · `sales.taxa_comissao_manual` — percentagem de UMA venda, para sempre,
--      mesmo depois de mudar de ciclo. Só a gestão a escreve.
--    A ordem é: manual > ciclo > pessoal antiga (antes do corte) > empresa.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. A CONFIGURAÇÃO DO CICLO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ciclo_dia_inicio()
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT LEAST(GREATEST(COALESCE(
    (SELECT (value ->> 'dia_inicio')::int
       FROM public.platform_settings WHERE key = 'ciclo_mensal'), 8), 1), 28);
$$;

CREATE OR REPLACE FUNCTION public.taxa_ciclo_padrao()
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT (value ->> 'taxa_padrao')::numeric
       FROM public.platform_settings WHERE key = 'ciclo_mensal'), 0.10);
$$;

/** Dia em que começa o ciclo que contém `p_data`. */
CREATE OR REPLACE FUNCTION public.ciclo_inicio(
  p_data date DEFAULT CURRENT_DATE
)
RETURNS date
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_dia int := public.ciclo_dia_inicio();
BEGIN
  IF extract(day FROM p_data) >= v_dia THEN
    RETURN (date_trunc('month', p_data)::date + (v_dia - 1));
  END IF;
  RETURN ((date_trunc('month', p_data) - interval '1 month')::date + (v_dia - 1));
END;
$$;

/** Último dia do ciclo que começa em `p_inicio`. */
CREATE OR REPLACE FUNCTION public.ciclo_fim(p_inicio date)
RETURNS date
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT (p_inicio + interval '1 month')::date - 1;
$$;

/** O corte: só a partir daqui a regra do ciclo se aplica. */
CREATE OR REPLACE FUNCTION public.ciclo_renovacao_ativa(
  p_data date DEFAULT CURRENT_DATE
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT p_data >= COALESCE(
    (SELECT (value ->> 'renovar_a_partir')::date
       FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    DATE '9999-12-31'
  );
$$;

/**
 * Início do «mês» usado pelos painéis. Antes do corte é o mês do calendário
 * (comportamento antigo, intacto); depois é o ciclo que começa ao dia 8.
 */
CREATE OR REPLACE FUNCTION public.periodo_inicio(
  p_data timestamptz DEFAULT now()
)
RETURNS timestamptz
LANGUAGE sql
STABLE
AS $$
  SELECT CASE
    WHEN public.ciclo_renovacao_ativa(p_data::date)
      THEN public.ciclo_inicio(p_data::date)::timestamptz
    ELSE date_trunc('month', p_data)
  END;
$$;

/** Fim do período usado pelos painéis (o dia anterior ao período seguinte). */
CREATE OR REPLACE FUNCTION public.periodo_fim(p_inicio date)
RETURNS date
LANGUAGE sql
STABLE
AS $$
  SELECT CASE
    WHEN public.ciclo_renovacao_ativa(p_inicio)
      THEN public.ciclo_fim(p_inicio)
    ELSE (date_trunc('month', p_inicio) + interval '1 month - 1 day')::date
  END;
$$;

/**
 * A configuração que a interface mostra. `renovar_a_partir` é gravado uma vez,
 * na primeira instalação: uma segunda corrida NÃO adia o corte.
 */
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.platform_settings WHERE key = 'ciclo_mensal'
  ) THEN
    INSERT INTO public.platform_settings (key, value)
    VALUES ('ciclo_mensal', jsonb_build_object(
      'dia_inicio',       8,
      'taxa_padrao',      0.10,
      'renovar_a_partir', to_char(
        (public.ciclo_inicio(CURRENT_DATE) + interval '1 month')::date, 'YYYY-MM-DD'
      )
    ));
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.ciclo_atual()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT jsonb_build_object(
    'dia_inicio',        public.ciclo_dia_inicio(),
    'inicio',            public.ciclo_inicio(CURRENT_DATE),
    'fim',               public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE)),
    'taxa_padrao',       public.taxa_ciclo_padrao(),
    'renovar_a_partir',  (SELECT value ->> 'renovar_a_partir'
                            FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'renovada',          public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
$$;


-- -----------------------------------------------------------------------------
-- 2. A TAXA DE CADA COLABORADOR EM CADA CICLO
-- -----------------------------------------------------------------------------
-- Sem linha para um ciclo, a taxa é a padrão. É isto que faz a «renovação»:
-- chega o dia 8, não há linha nova, toda a gente passa a 10% automaticamente.
CREATE TABLE IF NOT EXISTS public.comissao_ciclos (
  seller_id     uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  ciclo_inicio  date NOT NULL,
  taxa          numeric(5,4) NOT NULL CHECK (taxa >= 0 AND taxa <= 1),
  definido_por  uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  definido_em   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (seller_id, ciclo_inicio)
);

CREATE INDEX IF NOT EXISTS idx_comissao_ciclos_ciclo
  ON public.comissao_ciclos (ciclo_inicio);

ALTER TABLE public.comissao_ciclos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS comissao_ciclos_leitura ON public.comissao_ciclos;
CREATE POLICY comissao_ciclos_leitura ON public.comissao_ciclos
  FOR SELECT TO authenticated
  USING (seller_id = auth.uid() OR public.is_manager());
-- Sem política de escrita: só as RPC SECURITY DEFINER escrevem aqui.

/** Taxa efetiva de uma pessoa num momento concreto. */
CREATE OR REPLACE FUNCTION public.taxa_comissao_efetiva_em(
  p_seller uuid,
  p_data   timestamptz DEFAULT now()
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_papel text;
  v_taxa  numeric(5,4);
BEGIN
  SELECT role::text INTO v_papel FROM public.profiles WHERE id = p_seller;

  -- Venda ao balcão não tem comissão (regra da 0013, preservada).
  IF v_papel = 'store_seller' THEN
    RETURN 0::numeric;
  END IF;

  -- Antes do corte, nada muda: a taxa pessoal antiga continua a valer.
  IF NOT public.ciclo_renovacao_ativa(p_data::date) THEN
    RETURN COALESCE(
      (SELECT sp.commission_rate FROM public.seller_profiles sp WHERE sp.id = p_seller),
      public.taxa_comissao_global()
    );
  END IF;

  SELECT taxa INTO v_taxa
  FROM public.comissao_ciclos
  WHERE seller_id = p_seller
    AND ciclo_inicio = public.ciclo_inicio(p_data::date);

  -- Ciclo novo, sem linha: 10%. Isto é a renovação.
  RETURN COALESCE(v_taxa, public.taxa_ciclo_padrao());
END;
$$;

-- Mantém a assinatura de uma só coluna: dezenas de funções e o GRANT antigo
-- chamam-na assim. O corpo é que passa a ir à data da venda.
CREATE OR REPLACE FUNCTION public.taxa_comissao_efetiva(
  p_seller uuid DEFAULT auth.uid()
)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.taxa_comissao_efetiva_em(p_seller, now());
$$;

CREATE OR REPLACE FUNCTION public.taxa_comissao_de(p_seller uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_global  numeric := public.taxa_comissao_global();
  v_pessoal numeric;
  v_taxa    numeric;
  v_efetiva numeric;
  v_papel   text;
  v_ini     date := public.ciclo_inicio(CURRENT_DATE);
BEGIN
  IF NOT public.is_manager() AND p_seller IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Sem permissão para ver a taxa de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT role::text INTO v_papel FROM public.profiles WHERE id = p_seller;

  IF v_papel = 'store_seller' THEN
    RETURN jsonb_build_object(
      'global', v_global, 'pessoal', NULL, 'efetiva', 0, 'origem', 'loja',
      'ciclo_inicio', v_ini, 'ciclo_fim', public.ciclo_fim(v_ini),
      'taxa_ciclo', NULL, 'renovada', public.ciclo_renovacao_ativa(CURRENT_DATE)
    );
  END IF;

  SELECT sp.commission_rate INTO v_pessoal
  FROM public.seller_profiles sp WHERE sp.id = p_seller;
  SELECT taxa INTO v_taxa
  FROM public.comissao_ciclos
  WHERE seller_id = p_seller AND ciclo_inicio = v_ini;
  v_efetiva := public.taxa_comissao_efetiva(p_seller);

  RETURN jsonb_build_object(
    'global',  v_global,
    'pessoal', v_pessoal,
    'efetiva', v_efetiva,
    'origem',  CASE
                 WHEN public.ciclo_renovacao_ativa(CURRENT_DATE) AND v_taxa IS NOT NULL
                   THEN 'ciclo'
                 WHEN public.ciclo_renovacao_ativa(CURRENT_DATE)
                   THEN 'ciclo_padrao'
                 WHEN v_pessoal IS NULL THEN 'empresa'
                 ELSE 'pessoal'
               END,
    'ciclo_inicio', v_ini,
    'ciclo_fim',    public.ciclo_fim(v_ini),
    'taxa_ciclo',   v_taxa,
    'renovada',     public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
END;
$$;

-- A gestão continua a usar o mesmo RPC. Antes do corte escreve na coluna de
-- sempre; depois escreve no ciclo corrente, que se perde no ciclo seguinte.
CREATE OR REPLACE FUNCTION public.definir_taxa_colaborador(
  p_id   uuid,
  p_rate numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid;
  v_ini  date := public.ciclo_inicio(CURRENT_DATE);
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode alterar a taxa de um colaborador' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;
  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Sem permissão sobre colaboradores desta província' USING ERRCODE = '42501';
  END IF;
  IF p_rate IS NOT NULL AND (p_rate < 0 OR p_rate > 1) THEN
    RAISE EXCEPTION 'Taxa inválida: tem de estar entre 0%% e 100%%';
  END IF;

  IF public.ciclo_renovacao_ativa(CURRENT_DATE) THEN
    IF p_rate IS NULL THEN
      DELETE FROM public.comissao_ciclos
      WHERE seller_id = p_id AND ciclo_inicio = v_ini;
    ELSE
      INSERT INTO public.comissao_ciclos AS c (seller_id, ciclo_inicio, taxa, definido_por)
      VALUES (p_id, v_ini, p_rate, auth.uid())
      ON CONFLICT (seller_id, ciclo_inicio)
      DO UPDATE SET taxa = EXCLUDED.taxa, definido_por = EXCLUDED.definido_por,
                    definido_em = now();
    END IF;
  ELSE
    UPDATE public.seller_profiles sp
    SET commission_rate = p_rate, updated_at = now()
    WHERE sp.id = p_id;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (
    auth.uid(), 'update_seller_commission_rate', 'seller_profiles', p_id,
    jsonb_build_object('rate', p_rate, 'ciclo_inicio', v_ini)
  );

  RETURN public.taxa_comissao_de(p_id);
END;
$$;


-- -----------------------------------------------------------------------------
-- 3. A PERCENTAGEM DE UMA VENDA (SÓ ESSA)
-- -----------------------------------------------------------------------------
ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS taxa_comissao_manual  numeric(5,4),
  ADD COLUMN IF NOT EXISTS taxa_manual_por       uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS taxa_manual_em        timestamptz,
  ADD COLUMN IF NOT EXISTS taxa_manual_motivo    text;

ALTER TABLE public.sales DROP CONSTRAINT IF EXISTS sales_taxa_manual_valida;
ALTER TABLE public.sales ADD CONSTRAINT sales_taxa_manual_valida
  CHECK (taxa_comissao_manual IS NULL OR (taxa_comissao_manual >= 0 AND taxa_comissao_manual <= 1));

COMMENT ON COLUMN public.sales.taxa_comissao_manual IS
  'Percentagem definida pela gestão para ESTA venda. NULL = usar a taxa do ciclo.';

-- A 0042 avisa: `vendas_validadas` é SELECT * e tem de ser refeita quando
-- `sales` ganha colunas. Senão as contagens deixam de ver os campos novos.
DROP VIEW IF EXISTS public.vendas_validadas;
CREATE VIEW public.vendas_validadas AS
  SELECT * FROM public.sales WHERE public.venda_conta(estado_venda);
REVOKE ALL ON public.vendas_validadas FROM PUBLIC, anon, authenticated;

-- A guarda da 0042 passa a proteger também a percentagem manual.
CREATE OR REPLACE FUNCTION public.sale_estado_sincroniza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NOT public.is_manager() THEN
    IF NEW.estado_venda       IS DISTINCT FROM OLD.estado_venda
       OR NEW.payment_status  IS DISTINCT FROM OLD.payment_status
       OR NEW.status          IS DISTINCT FROM OLD.status
       OR NEW.taxa_comissao_manual IS DISTINCT FROM OLD.taxa_comissao_manual THEN
      RAISE EXCEPTION 'Só a gestão altera o estado ou a percentagem de uma venda.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF NEW.estado_venda = 'pago' THEN
    NEW.payment_status       := 'paid';
    NEW.payment_confirmed_at := COALESCE(NEW.payment_confirmed_at, now());
    NEW.payment_confirmed_by := COALESCE(NEW.payment_confirmed_by, auth.uid());
  ELSE
    NEW.payment_status       := 'pending';
    NEW.payment_confirmed_at := NULL;
    NEW.payment_confirmed_by := NULL;
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.estado_venda IS DISTINCT FROM OLD.estado_venda THEN
    IF NEW.estado_venda = 'validada' THEN
      NEW.validada_em     := now();
      NEW.validada_por    := auth.uid();
      NEW.rejeitada_em    := NULL;
      NEW.rejeitada_por   := NULL;
      NEW.motivo_rejeicao := NULL;
    ELSIF NEW.estado_venda = 'rejeitada' THEN
      NEW.rejeitada_em    := now();
      NEW.rejeitada_por   := auth.uid();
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

-- `fill_commission` passa a escolher a taxa pela DATA DA VENDA e a respeitar
-- a percentagem manual. Se uma venda antiga for corrigida hoje, não herda a
-- taxa do ciclo novo — usa a do ciclo em que foi feita.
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
     AND NEW.estado_venda IS NOT DISTINCT FROM OLD.estado_venda
     AND NEW.taxa_comissao_manual IS NOT DISTINCT FROM OLD.taxa_comissao_manual THEN
    RETURN NEW;
  END IF;

  v_rate := COALESCE(
    NEW.taxa_comissao_manual,
    public.taxa_comissao_efetiva_em(NEW.seller_id, NEW.created_at)
  );

  IF NEW.status = 'cancelled' OR NEW.estado_venda = 'rejeitada' THEN
    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
    VALUES
      (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate, 0, 'cancelled')
    ON CONFLICT (sale_id) DO UPDATE
      SET status = 'cancelled', amount = 0, base_amount = EXCLUDED.base_amount,
          updated_at = now()
      WHERE c.status <> 'paid';
    RETURN NEW;
  END IF;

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
        status = 'pending',
        updated_at = now()
    WHERE c.status IN ('pending', 'cancelled');

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_fill_commission ON public.sales;
CREATE TRIGGER trg_fill_commission
AFTER INSERT OR UPDATE OF status, total_amount, seller_id, estado_venda, taxa_comissao_manual
ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.fill_commission();

-- O livro de alterações ganha o tipo novo.
ALTER TABLE public.sale_events DROP CONSTRAINT IF EXISTS sale_event_tipo_valido;
ALTER TABLE public.sale_events ADD CONSTRAINT sale_event_tipo_valido
  CHECK (tipo IN (
    'registo', 'validacao', 'rejeicao', 'validacao_reaberta',
    'pagamento_pendente', 'pagamento_confirmado', 'pagamento_reaberto',
    'correcao', 'anulacao', 'reabertura', 'taxa_alterada'
  ));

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
    VALUES (NEW.id, v_tipo, OLD.estado_venda, NEW.estado_venda, v_det, auth.uid(), now());

  ELSIF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id,
      CASE WHEN NEW.payment_status = 'paid' THEN 'pagamento_confirmado'
           ELSE 'pagamento_reaberto' END,
      OLD.payment_status::text, NEW.payment_status::text, v_det, auth.uid(), now()
    );
  END IF;

  IF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'anulacao', OLD.status::text, 'cancelled', v_det, auth.uid(), now());
  END IF;

  IF NEW.total_amount IS DISTINCT FROM OLD.total_amount
     AND OLD.total_amount <> 0
     AND NEW.estado_venda IS NOT DISTINCT FROM OLD.estado_venda
     AND NEW.status      IS NOT DISTINCT FROM OLD.status THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'correcao', OLD.total_amount::text, NEW.total_amount::text,
            v_det, auth.uid(), now());
  END IF;

  IF NEW.taxa_comissao_manual IS DISTINCT FROM OLD.taxa_comissao_manual THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id, 'taxa_alterada',
      COALESCE(OLD.taxa_comissao_manual::text, 'automática'),
      COALESCE(NEW.taxa_comissao_manual::text, 'automática'),
      -- O motivo vive na própria venda: não depende de uma variável de
      -- sessão que um gatilho AFTER pode não chegar a ver.
      COALESCE(NEW.taxa_manual_motivo, v_det), auth.uid(), now()
    );
  END IF;

  RETURN NEW;
END;
$$;


-- -----------------------------------------------------------------------------
-- 4. A RPC DA GESTÃO: ALTERAR A PERCENTAGEM DE UMA VENDA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.definir_taxa_venda(
  p_venda  uuid,
  p_taxa   numeric,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s       public.sales;
  v_c       public.sale_commissions;
  v_mot     text := NULLIF(btrim(COALESCE(p_motivo, '')), '');
  v_efetiva numeric(5,4);
  v_por     text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão altera a percentagem de uma venda.' USING ERRCODE = '42501';
  END IF;

  IF p_taxa IS NOT NULL AND (p_taxa < 0 OR p_taxa > 1) THEN
    RAISE EXCEPTION 'Percentagem inválida: tem de estar entre 0%% e 100%%.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;
  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;
  IF v_s.status = 'cancelled' OR v_s.estado_venda = 'rejeitada' THEN
    RAISE EXCEPTION 'Não se altera a percentagem de uma venda anulada ou rejeitada.';
  END IF;

  SELECT * INTO v_c FROM public.sale_commissions WHERE sale_id = p_venda;
  IF FOUND AND v_c.status = 'paid' THEN
    RAISE EXCEPTION
      'A comissão desta venda já foi paga ao colaborador. Trate do levantamento antes de a alterar.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('inuka.evento_detalhe', COALESCE(v_mot, ''), true);

  UPDATE public.sales
  SET taxa_comissao_manual = p_taxa,
      taxa_manual_por      = auth.uid(),
      taxa_manual_em       = now(),
      taxa_manual_motivo   = v_mot,
      updated_at           = now()
  WHERE id = p_venda;

  PERFORM set_config('inuka.evento_detalhe', '', true);

  v_efetiva := COALESCE(p_taxa,
    public.taxa_comissao_efetiva_em(v_s.seller_id, v_s.created_at));

  SELECT p.full_name INTO v_por FROM public.profiles p WHERE p.id = auth.uid();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (
    auth.uid(), 'update_sale_commission_rate', 'sales', p_venda,
    jsonb_build_object('taxa', p_taxa, 'anterior', v_s.taxa_comissao_manual,
                       'motivo', v_mot)
  );

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_s.seller_id, 'venda', 'Percentagem da venda alterada',
    'A gestão alterou a percentagem da venda ' || v_s.reference || ' para ' ||
      round(v_efetiva * 100)::text || '%.',
    jsonb_build_object('sale_id', p_venda, 'reference', v_s.reference,
                       'taxa', v_efetiva)
  );

  SELECT * INTO v_c FROM public.sale_commissions WHERE sale_id = p_venda;

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'reference', v_s.reference,
    'taxa', v_efetiva,
    'manual', p_taxa IS NOT NULL,
    'base', COALESCE(v_c.base_amount, v_s.total_amount),
    'comissao', COALESCE(v_c.amount, round(v_s.total_amount * v_efetiva, 2)),
    'estado_comissao', COALESCE(v_c.status::text, 'sem comissão'),
    'alterada_por', COALESCE(v_por, 'Gestão'),
    'alterada_em', now()
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. O RESUMO DO COLABORADOR GANHA O CICLO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo      int := 5;
  v_validas     int := 0;
  v_pagas       int := 0;
  v_operacoes   int := 0;
  v_pendentes   int := 0;
  v_valor_pend  numeric(12,2) := 0;
  v_por_validar int := 0;
  v_val_validar numeric(12,2) := 0;
  v_rejeitadas  int := 0;
  v_val_rejeit  numeric(12,2) := 0;
  v_ganho       numeric(12,2) := 0;
  v_por_pagar   numeric(12,2) := 0;
  v_pago        numeric(12,2) := 0;
  v_despesas    numeric(12,2) := 0;
  v_reservado   numeric(12,2) := 0;
  v_total       numeric(12,2) := 0;
  v_contab      numeric(12,2) := 0;
  v_disponivel  numeric(12,2) := 0;
  v_situacao    text;
  v_cfg         jsonb;
  v_ini         date := public.ciclo_inicio(CURRENT_DATE);
  v_fim         date := public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE));
  v_ciclo_qtd   int := 0;
  v_ciclo_val   numeric(12,2) := 0;
  v_ciclo_com   numeric(12,2) := 0;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_validas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed' AND s.estado_venda = 'pago';

  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller AND s.status = 'completed';

  v_pendentes := GREATEST(v_validas - v_pagas, 0);

  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(12,2) INTO v_valor_pend
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller AND s.status = 'completed' AND s.estado_venda <> 'pago';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_por_validar, v_val_validar
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status <> 'cancelled'
    AND s.estado_venda = 'pendente_validacao';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_rejeitadas, v_val_rejeit
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.estado_venda = 'rejeitada';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.status = 'completed' AND s.estado_venda = 'pago';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_por_pagar
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.status = 'completed' AND s.estado_venda <> 'pago';

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_pago
  FROM public.commission_payouts p WHERE p.seller_id = p_seller;

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_despesas
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller AND p.method = 'despesa_empresa';

  SELECT COALESCE(SUM(l.valor), 0)::numeric(12,2) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  -- O contador DO CICLO. A elegibilidade (5 vendas) continua acumulada; o que
  -- recomeça no dia 8 é este número e a meta do painel.
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_ciclo_qtd, v_ciclo_val
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed'
    AND s.created_at >= public.periodo_inicio() AND s.created_at < public.periodo_inicio() + interval '1 month';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ciclo_com
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.created_at >= public.periodo_inicio() AND s.created_at < public.periodo_inicio() + interval '1 month';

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
    'seller_id', p_seller,
    'vendas_validas', v_validas, 'vendas_pagas', v_pagas,
    'vendas_pendentes', v_pendentes, 'vendas_registadas', v_operacoes,
    'vendas_minimas', v_minimo, 'vendas_faltam', GREATEST(v_minimo - v_validas, 0),
    'valor_pendente', v_valor_pend,
    'vendas_por_validar', v_por_validar, 'valor_por_validar', v_val_validar,
    'vendas_rejeitadas', v_rejeitadas, 'valor_rejeitado', v_val_rejeit,
    'habilitado', v_validas >= v_minimo,
    'pode_levantar', (v_validas >= v_minimo AND v_disponivel > 0),
    'situacao', v_situacao, 'tem_pendentes', (v_por_pagar > 0),
    'total_ganho', v_total, 'saldo_contabilistico', v_contab,
    'comissoes_ganhas', v_ganho, 'comissoes_pendentes', v_por_pagar,
    'total_pago', v_pago, 'pago_em_despesas', v_despesas,
    'reservado', v_reservado, 'disponivel', v_disponivel,
    'taxa', public.taxa_comissao_efetiva(p_seller),
    -- ciclo
    'ciclo_inicio', public.periodo_inicio()::date,
    'ciclo_fim', public.periodo_fim(public.periodo_inicio()::date),
    'vendas_ciclo', v_ciclo_qtd, 'valor_ciclo', v_ciclo_val,
    'comissao_ciclo', v_ciclo_com,
    'ciclo_renovado', public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
END;
$$;

-- `definir_meta` passa a usar o período do ciclo (antes do corte, continua a
-- ser o mês do calendário — não há mudança retroativa).
CREATE OR REPLACE FUNCTION public.definir_meta(
  p_seller_id     uuid DEFAULT NULL,
  p_provincia_id  uuid DEFAULT NULL,
  p_inicio        date DEFAULT NULL,
  p_fim           date DEFAULT NULL,
  p_valor         numeric DEFAULT 0,
  p_vendas        int DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_inicio date := COALESCE(p_inicio, public.periodo_inicio()::date);
  v_fim    date := COALESCE(p_fim, public.periodo_fim(COALESCE(p_inicio, public.periodo_inicio()::date)));
  v_prov   uuid;
  v_id     uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode definir metas' USING ERRCODE = '42501';
  END IF;
  IF (p_seller_id IS NULL) = (p_provincia_id IS NULL) THEN
    RAISE EXCEPTION 'Indique um colaborador OU uma província';
  END IF;

  IF p_seller_id IS NOT NULL THEN
    SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Colaborador inexistente'; END IF;
  ELSE
    v_prov := p_provincia_id;
  END IF;
  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode definir metas na província que gere' USING ERRCODE = '42501';
  END IF;

  IF p_seller_id IS NOT NULL THEN
    INSERT INTO public.sales_goals AS g
      (seller_id, period_start, period_end, target_amount, target_sales, created_by)
    VALUES (p_seller_id, v_inicio, v_fim, COALESCE(p_valor, 0), COALESCE(p_vendas, 0), auth.uid())
    ON CONFLICT (seller_id, period_start, period_end) WHERE seller_id IS NOT NULL
    DO UPDATE SET target_amount = EXCLUDED.target_amount, target_sales = EXCLUDED.target_sales,
                  updated_at = now()
    RETURNING g.id INTO v_id;
  ELSE
    INSERT INTO public.sales_goals AS g
      (provincia_id, period_start, period_end, target_amount, target_sales, created_by)
    VALUES (p_provincia_id, v_inicio, v_fim, COALESCE(p_valor, 0), COALESCE(p_vendas, 0), auth.uid())
    ON CONFLICT (provincia_id, period_start, period_end) WHERE provincia_id IS NOT NULL
    DO UPDATE SET target_amount = EXCLUDED.target_amount, target_sales = EXCLUDED.target_sales,
                  updated_at = now()
    RETURNING g.id INTO v_id;
  END IF;

  RETURN jsonb_build_object('id', v_id, 'inicio', v_inicio, 'fim', v_fim,
                            'valor', COALESCE(p_valor, 0), 'vendas', COALESCE(p_vendas, 0));
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. AS CONTAGENS: O «MÊS» DOS PAINÉIS PASSA A SER O CICLO
-- -----------------------------------------------------------------------------
-- Re-emissão das contagens de 0042 com a janela mensal trocada pelo ciclo.
-- `periodo_inicio()` devolve o mês do calendário antes do corte, por isso
-- nenhum número muda até 2027-01-08. A partir daí a janela começa ao dia 8.

-- seller_stats (0043)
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
  v_from  timestamptz := COALESCE(p_from, public.periodo_inicio());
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

-- dashboard_stats (0043)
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
  v_from timestamptz := COALESCE(p_from, public.periodo_inicio());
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

-- colaborador_painel (0043)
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
  v_from    timestamptz := COALESCE(p_from, public.periodo_inicio());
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
    v_mes := public.periodo_inicio()::date - (i || ' month')::interval;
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

-- pesquisar_colaboradores (0043)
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
  v_mes    date := public.periodo_inicio()::date;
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

-- colaboradores_overview (0043)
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
  v_from timestamptz := COALESCE(p_from, public.periodo_inicio());
  v_to   timestamptz := COALESCE(p_to, now());
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
  v_mes  date := public.periodo_inicio()::date;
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


-- -----------------------------------------------------------------------------
-- 7. A FILA DA GESTÃO TAMBÉM MOSTRA A PERCENTAGEM DA VENDA
-- -----------------------------------------------------------------------------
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
           s.taxa_comissao_manual,
           COALESCE(c.rate, public.taxa_comissao_efetiva_em(s.seller_id, s.created_at)) AS taxa,
           COALESCE(c.amount, 0) AS comissao,
           COALESCE(c.status::text, 'sem comissão') AS comissao_status,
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
    LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
    LEFT JOIN public.profiles cb ON cb.id = s.payment_confirmed_by
    LEFT JOIN public.profiles vb ON vb.id = s.validada_por
    LEFT JOIN public.profiles rj ON rj.id = s.rejeitada_por
    WHERE (v_prov IS NULL OR COALESCE(s.provincia_id, p.provincia_id) = v_prov)
      AND (p_seller IS NULL OR s.seller_id = p_seller)
  ),
  filtrado AS (
    SELECT * FROM base
    WHERE v_est IS NULL
       OR (v_est IN ('por_validar', 'pendente_validacao') AND estado_venda = 'pendente_validacao')
       OR (v_est = 'validada' AND estado_venda = 'validada')
       OR (v_est = 'pendente_pagamento' AND estado_venda = 'pendente_pagamento')
       OR (v_est IN ('pago', 'pagas') AND estado_venda = 'pago')
       OR (v_est = 'rejeitada' AND estado_venda = 'rejeitada')
       OR (v_est = 'pendente' AND estado_venda IN ('validada', 'pendente_pagamento'))
  )
  SELECT jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'vendas', (SELECT count(*) FROM base),
      'valor', (SELECT COALESCE(SUM(total_amount), 0) FROM base),
      'por_validar', (SELECT count(*) FROM base WHERE estado_venda = 'pendente_validacao'),
      'valor_por_validar', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'pendente_validacao'),
      'validadas', (SELECT count(*) FROM base WHERE estado_venda = 'validada'),
      'valor_validada', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'validada'),
      'pendentes', (SELECT count(*) FROM base WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'valor_pendente', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'pagas', (SELECT count(*) FROM base WHERE estado_venda = 'pago'),
      'valor_pago', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'pago'),
      'rejeitadas', (SELECT count(*) FROM base WHERE estado_venda = 'rejeitada')
    ),
    'linhas', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.created_at DESC)
      FROM (
        SELECT id, reference, total_amount, payment_status::text AS payment_status,
               status::text AS status, estado_venda, created_at, payment_method,
               payment_confirmed_at, validada_em, rejeitada_em, motivo_rejeicao,
               seller_id, seller_nome, seller_telefone,
               confirmado_por, validada_por, rejeitada_por, linhas, eventos,
               taxa_comissao_manual, taxa, comissao, comissao_status
        FROM filtrado ORDER BY created_at DESC LIMIT v_lim
      ) t
    ), '[]'::jsonb)
  ) INTO v_out;

  RETURN v_out;
END;
$$;


-- -----------------------------------------------------------------------------
-- 8. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT SELECT ON public.comissao_ciclos TO authenticated;
GRANT EXECUTE ON FUNCTION public.ciclo_dia_inicio()                TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.taxa_ciclo_padrao()               TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_inicio(date)                TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_fim(date)                   TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_renovacao_ativa(date)       TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.periodo_inicio(timestamptz)       TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.periodo_fim(date)                 TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_atual()                     TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.taxa_comissao_efetiva_em(uuid, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_taxa_venda(uuid, numeric, text)  TO authenticated;


-- ###########################################################################
-- ##  MODELO DE COMISSÕES: ESCALÕES, PARCERIAS E REVENDA
-- ###########################################################################

-- =============================================================================
-- 0044 — MODELO OFICIAL DE COMISSÕES: ESCALÕES, PARCERIAS E REVENDA
-- =============================================================================
--  O QUE SE PEDIU (Uíge; as outras províncias copiam quando forem definidas)
--
--   1. COLABORADORES — a comissão deixa de ser uma taxa única. Passa a haver
--      escalões mensais, contados em UNIDADES e não em número de vendas:
--          1 a 10 unidades  -> 10%
--          11 a 18          -> 15%
--          19 ou mais       -> 18%
--      A percentagem de cada escalão aplica-se SÓ às unidades desse escalão.
--      Uma venda de 5 unidades quando já há 8 no mês paga 2 a 10% e 3 a 15%.
--      Não é retroactivo: as primeiras 8 nunca são «corrigidas» para 15%.
--
--   2. CICLO — o mês da INUKA passa a começar ao DIA 5 (era 8). A contagem
--      recomeça no primeiro escalão e a comissão é recalculada.
--
--   3. PRÉMIOS — só a partir de 20 unidades confirmadas no ciclo.
--
--   4. PARCERIAS — 15% sobre o valor efectivamente PAGO pela empresa. A
--      solicitação é registada pelo colaborador, aprovada pela gestão, e a
--      comissão só nasce quando o dinheiro entra.
--
--   5. REVENDA — a encomenda mínima passa de 4 para 10 unidades.
--
--  AS TRÊS DECISÕES QUE SUSTENTAM ISTO
--
--   · «CONFIRMADA» = PAGA. O contador do escalão só avança com vendas em
--     `estado_venda = 'pago'`. Uma venda validada mas por receber recebe uma
--     percentagem PROVISÓRIA (a do escalão seguinte) e é reclassificada no
--     momento em que o pagamento é confirmado. Nada é pago por antecipação.
--
--   · A ORDEM É A DO DINHEIRO. Os escalões são atribuídos pela ordem em que
--     os pagamentos foram confirmados (`payment_confirmed_at`), não pela data
--     em que a venda foi escrita. É isso que torna a contagem reproduzível.
--
--   · UMA COMISSÃO PAGA NUNCA É REESCRITA. O recálculo do ciclo salta todas
--     as linhas com `status = 'paid'`. Se o escalão de uma venda paga mudar
--     por causa de uma venda anterior, o valor pago fica como está — a
--     diferença não é inventada nem devolvida.
--
--  O QUE **NÃO** MUDA
--    · Nada antes do corte é recalculado. As vendas anteriores a
--      `renovar_a_partir` continuam com a taxa pessoal/empresa que tinham.
--    · `definir_taxa_colaborador` continua a valer: uma taxa de ciclo escrita
--      pela gestão substitui os escalões para aquela pessoa e aquele ciclo.
--    · A percentagem manual de uma venda (`taxa_comissao_manual`) manda sobre
--      tudo o resto.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 0. O CORTE DO DIA 5
-- -----------------------------------------------------------------------------
-- O dia do ciclo passa a ser 5, mas só a partir de um corte. Antes dele,
-- `ciclo_dia_inicio()` devolve o dia antigo (8) e todo o histórico continua a
-- ser lido como sempre foi.
--
-- Porque é que a mudança não é imediata: a 8 de Dezembro de 2026 está a correr
-- um ciclo do dia 8. Mudar o dia a meio faria o período em curso encolher e
-- mudaria os contadores de um mês já a decorrer. O corte fica no primeiro dia
-- 5 depois do ciclo corrente — 5 de Janeiro de 2027.
DROP FUNCTION IF EXISTS public.ciclo_dia_inicio();

CREATE OR REPLACE FUNCTION public.ciclo_dia_inicio(
  p_data date DEFAULT CURRENT_DATE
)
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT LEAST(GREATEST(
    CASE
      WHEN p_data >= COALESCE(
        (SELECT (value ->> 'corte_dia_inicio')::date
           FROM public.platform_settings WHERE key = 'ciclo_mensal'),
        DATE '9999-12-31'
      )
        THEN COALESCE(
          (SELECT (value ->> 'dia_inicio')::int
             FROM public.platform_settings WHERE key = 'ciclo_mensal'), 5)
      ELSE COALESCE(
        (SELECT (value ->> 'dia_inicio_antes')::int
           FROM public.platform_settings WHERE key = 'ciclo_mensal'), 8)
    END, 1), 28);
$$;

COMMENT ON FUNCTION public.ciclo_dia_inicio(date) IS
  'Dia em que começa o ciclo na data indicada: 8 antes do corte, 5 depois.';

/** Data do corte: a partir daqui o ciclo começa ao dia novo. */
CREATE OR REPLACE FUNCTION public.ciclo_corte()
RETURNS date
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT (value ->> 'renovar_a_partir')::date
       FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    DATE '9999-12-31'
  );
$$;

/**
 * Data a partir da qual a comissão é por escalões.
 *
 * É uma data diferente da anterior de propósito: o ciclo pode já ter renovado
 * (dia 8) e os escalões ainda não terem começado (dia 5). Separar as duas
 * evita que uma venda do ciclo de transição seja reclassificada.
 */
CREATE OR REPLACE FUNCTION public.corte_escaloes()
RETURNS date
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT (value ->> 'corte_dia_inicio')::date
       FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    DATE '9999-12-31'
  );
$$;

-- `ciclo_inicio` passa a perguntar o dia À DATA que recebe. Antes perguntava
-- «qual é o dia?» sem data, o que só funcionava enquanto o dia fosse um só.
CREATE OR REPLACE FUNCTION public.ciclo_inicio(
  p_data date DEFAULT CURRENT_DATE
)
RETURNS date
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_dia int := public.ciclo_dia_inicio(p_data);
BEGIN
  IF extract(day FROM p_data) >= v_dia THEN
    RETURN (date_trunc('month', p_data)::date + (v_dia - 1));
  END IF;
  RETURN ((date_trunc('month', p_data) - interval '1 month')::date + (v_dia - 1));
END;
$$;

-- A configuração. `renovar_a_partir` NÃO é tocado: o ciclo corrente (8 Dez a
-- 7 Jan) fecha como estava. `corte_dia_inicio` é que manda no dia.
DO $$
DECLARE
  v     jsonb;
  v_ant int;
BEGIN
  SELECT value INTO v FROM public.platform_settings WHERE key = 'ciclo_mensal';

  IF v IS NULL THEN
    INSERT INTO public.platform_settings (key, value)
    VALUES ('ciclo_mensal', jsonb_build_object(
      'dia_inicio',        5,
      'dia_inicio_antes',  8,
      'corte_dia_inicio',  '2027-01-05',
      'taxa_padrao',       0.10,
      'renovar_a_partir',  '2027-01-08'
    ));
  ELSE
    -- Guarda o dia antigo antes de o substituir: numa segunda corrida o valor
    -- já está lá e não se perde.
    v_ant := COALESCE((v ->> 'dia_inicio_antes')::int, (v ->> 'dia_inicio')::int, 8);

    UPDATE public.platform_settings
    SET value = v || jsonb_build_object(
          'dia_inicio',        5,
          'dia_inicio_antes',  v_ant,
          'corte_dia_inicio',  COALESCE(v ->> 'corte_dia_inicio', '2027-01-05')
        ),
        updated_at = now()
    WHERE key = 'ciclo_mensal';
  END IF;
END $$;

-- `ciclo_atual` passa a dizer qual é o dia e quando é o corte do dia.
CREATE OR REPLACE FUNCTION public.ciclo_atual()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT jsonb_build_object(
    'dia_inicio',        public.ciclo_dia_inicio(CURRENT_DATE),
    'dia_anterior',      (SELECT (value ->> 'dia_inicio_antes')::int
                            FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'inicio',            public.ciclo_inicio(CURRENT_DATE),
    'fim',               public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE)),
    'taxa_padrao',       public.taxa_ciclo_padrao(),
    'corte_dia_inicio',  (SELECT value ->> 'corte_dia_inicio'
                            FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'renovar_a_partir',  (SELECT value ->> 'renovar_a_partir'
                            FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'renovada',          public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
$$;


-- -----------------------------------------------------------------------------
-- 1. OS ESCALÕES
-- -----------------------------------------------------------------------------
-- Uma linha por escalão. `provincia_id NULL` é o padrão nacional — é a tabela
-- do Uíge, que as outras províncias herdam até alguém as definir.
--
-- Porque é que os escalões são por província: o modelo é o mesmo, mas o custo
-- de vida e a rede de venda não são. O Uíge arranca com 10/15/18; Luanda pode
-- precisar de outros números sem tocar nos do Uíge.
CREATE TABLE IF NOT EXISTS public.comissao_escaloes (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provincia_id  uuid REFERENCES public.provincias(id) ON DELETE CASCADE,
  min_unidades  int NOT NULL CHECK (min_unidades >= 1),
  max_unidades  int CHECK (max_unidades IS NULL OR max_unidades >= min_unidades),
  taxa          numeric(5,4) NOT NULL CHECK (taxa >= 0 AND taxa <= 1),
  ativo         boolean NOT NULL DEFAULT true,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.comissao_escaloes IS
  'Escalões mensais de comissão por unidades confirmadas. provincia_id NULL = padrão nacional.';
COMMENT ON COLUMN public.comissao_escaloes.max_unidades IS
  'NULL = último escalão, sem tecto.';

-- Um escalão por ponto de partida, em cada âmbito. Dois índices parciais
-- porque `UNIQUE (provincia_id, min_unidades)` não trava o NULL do padrão.
CREATE UNIQUE INDEX IF NOT EXISTS uq_escaloes_provincia
  ON public.comissao_escaloes (provincia_id, min_unidades)
  WHERE provincia_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_escaloes_padrao
  ON public.comissao_escaloes (min_unidades)
  WHERE provincia_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_escaloes_provincia
  ON public.comissao_escaloes (provincia_id, min_unidades);

-- A tabela do Uíge (padrão nacional). Só entra se ainda não houver nenhuma.
INSERT INTO public.comissao_escaloes (provincia_id, min_unidades, max_unidades, taxa)
SELECT NULL, v.min_u, v.max_u, v.taxa
FROM (VALUES
  (1,  10,   0.10::numeric),
  (11, 18,   0.15::numeric),
  (19, NULL, 0.18::numeric)
) AS v(min_u, max_u, taxa)
WHERE NOT EXISTS (
  SELECT 1 FROM public.comissao_escaloes WHERE provincia_id IS NULL
);

ALTER TABLE public.comissao_escaloes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS escaloes_leitura ON public.comissao_escaloes;
CREATE POLICY escaloes_leitura ON public.comissao_escaloes
  FOR SELECT TO authenticated
  USING (true);
-- Sem política de escrita: só `definir_escaloes` (SECURITY DEFINER) escreve.

/** Âmbito que manda numa província: ela própria, se tiver escalões; senão o padrão. */
CREATE OR REPLACE FUNCTION public.escalao_provincia(p_provincia uuid)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT CASE
    WHEN p_provincia IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.comissao_escaloes
      WHERE provincia_id = p_provincia AND ativo
    ) THEN p_provincia
    ELSE NULL::uuid
  END;
$$;

/** A tabela de escalões que se aplica a uma província. */
CREATE OR REPLACE FUNCTION public.escaloes_comissao(p_provincia uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'min',  e.min_unidades,
        'max',  e.max_unidades,
        'taxa', e.taxa
      ) ORDER BY e.min_unidades
    ), '[]'::jsonb)
  FROM public.comissao_escaloes e
  WHERE e.ativo
    AND e.provincia_id IS NOT DISTINCT FROM public.escalao_provincia(p_provincia);
$$;

/** Taxa da unidade nº `p_unidade` do ciclo (1 = primeira unidade do mês). */
CREATE OR REPLACE FUNCTION public.taxa_escalao(
  p_provincia uuid,
  p_unidade   int
)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE((
    SELECT e.taxa
    FROM public.comissao_escaloes e
    WHERE e.ativo
      AND e.provincia_id IS NOT DISTINCT FROM public.escalao_provincia(p_provincia)
      AND p_unidade >= e.min_unidades
      AND (e.max_unidades IS NULL OR p_unidade <= e.max_unidades)
    ORDER BY e.min_unidades DESC
    LIMIT 1
  ), 0::numeric);
$$;

/** O escalão em que uma unidade cai — para a interface mostrar «11 a 18». */
CREATE OR REPLACE FUNCTION public.escalao_de(
  p_provincia uuid,
  p_unidade   int
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE((
    SELECT jsonb_build_object('min', e.min_unidades, 'max', e.max_unidades, 'taxa', e.taxa)
    FROM public.comissao_escaloes e
    WHERE e.ativo
      AND e.provincia_id IS NOT DISTINCT FROM public.escalao_provincia(p_provincia)
      AND p_unidade >= e.min_unidades
      AND (e.max_unidades IS NULL OR p_unidade <= e.max_unidades)
    ORDER BY e.min_unidades DESC
    LIMIT 1
  ), '{}'::jsonb);
$$;


-- -----------------------------------------------------------------------------
-- 2. A COMISSÃO MARGINAL DE UMA VENDA
-- -----------------------------------------------------------------------------
-- Recebe as unidades que já contam no ciclo e as linhas da venda, e devolve
-- quanto vale a comissão. Cada unidade é taxada pelo escalão em que cai.
--
-- A conta é feita unidade a unidade de propósito: é a única forma de manter
-- a regra «só as unidades do escalão» quando uma venda atravessa a fronteira.
-- Quantidades por venda são pequenas; a clareza vale mais do que o micro-ciclo.
CREATE OR REPLACE FUNCTION public.comissao_marginal(
  p_provincia       uuid,
  p_inicio_unidades int,
  p_linhas          jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_inicio int := GREATEST(COALESCE(p_inicio_unidades, 0), 0);
  v_u      int := v_inicio;
  v_amt    numeric(14,2) := 0;
  v_linha  record;
  v_i      int;
  v_qtd    int;
  v_preco  numeric(12,2);
  v_taxa   numeric(5,4);
  v_taxas  numeric[] := ARRAY[]::numeric[];
  v_qtys   int[]     := ARRAY[]::int[];
  v_vals   numeric[] := ARRAY[]::numeric[];
  v_idx    int;
  v_det    jsonb := '[]'::jsonb;
  v_ult    numeric(5,4) := 0;
  v_n      int;
BEGIN
  FOR v_linha IN
    SELECT x.qtd, x.preco
    FROM jsonb_to_recordset(COALESCE(p_linhas, '[]'::jsonb)) AS x(qtd int, preco numeric)
  LOOP
    v_qtd   := GREATEST(COALESCE(v_linha.qtd, 0), 0);
    v_preco := COALESCE(v_linha.preco, 0);

    IF v_qtd > 0 THEN
      FOR v_i IN 1..v_qtd LOOP
        v_u    := v_u + 1;
        v_taxa := public.taxa_escalao(p_provincia, v_u);
        v_amt  := v_amt + (v_preco * v_taxa);
        v_ult  := v_taxa;

        v_idx := array_position(v_taxas, v_taxa);
        IF v_idx IS NULL THEN
          v_taxas := v_taxas || v_taxa;
          v_qtys  := v_qtys  || 1;
          v_vals  := v_vals  || (v_preco * v_taxa);
        ELSE
          v_qtys[v_idx] := v_qtys[v_idx] + 1;
          v_vals[v_idx] := v_vals[v_idx] + (v_preco * v_taxa);
        END IF;
      END LOOP;
    END IF;
  END LOOP;

  v_n := COALESCE(array_length(v_taxas, 1), 0);
  IF v_n > 0 THEN
    FOR v_i IN 1..v_n LOOP
      v_det := v_det || jsonb_build_object(
        'taxa',     v_taxas[v_i],
        'unidades', v_qtys[v_i],
        'valor',    round(v_vals[v_i], 2)
      );
    END LOOP;
  END IF;

  RETURN jsonb_build_object(
    'unidades', v_u - v_inicio,
    'amount',   round(v_amt, 2),
    'taxa',     v_ult,
    'detalhe',  v_det
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 3. O RECÁLCULO DE UM CICLO
-- -----------------------------------------------------------------------------
-- Recalcula todas as comissões de uma pessoa num ciclo. É chamado pelo
-- gatilho da venda, por isso qualquer caminho que escreva em `sales` — RPC,
-- importação, correcção — passa pela mesma regra.
--
-- A ordem importa: primeiro as vendas PAGAS (pela ordem do pagamento), depois
-- as validadas por receber, com uma percentagem provisória. As por validar não
-- têm comissão nenhuma — como já acontecia na 0042.
CREATE OR REPLACE FUNCTION public.recalcular_comissoes_ciclo(
  p_seller uuid,
  p_inicio date DEFAULT NULL
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_ini     date := COALESCE(p_inicio, public.ciclo_inicio(CURRENT_DATE));
  v_prov    uuid;
  v_papel   text;
  v_ciclo   numeric(5,4);
  v_corte   date := public.corte_escaloes();
  v_sale    record;
  v_row     public.sale_commissions;
  v_tinha   boolean;
  v_linhas  jsonb;
  v_units   int;
  v_base    numeric(12,2);
  v_res     jsonb;
  v_amt     numeric(12,2);
  v_rate    numeric(5,4);
  v_det     jsonb;
  v_escal   text;
  v_pagas   int := 0;
  v_espera  int := 0;
  v_inicio_u int;
  v_flat    numeric(5,4);
  v_n       int := 0;
BEGIN
  SELECT p.provincia_id, p.role::text INTO v_prov, v_papel
  FROM public.profiles p WHERE p.id = p_seller;

  -- Uma taxa de ciclo escrita pela gestão substitui os escalões nesta pessoa.
  SELECT taxa INTO v_ciclo
  FROM public.comissao_ciclos
  WHERE seller_id = p_seller AND ciclo_inicio = v_ini;

  FOR v_sale IN
    SELECT s.id, s.total_amount, s.estado_venda, s.status, s.provincia_id,
           s.taxa_comissao_manual, s.created_at, s.payment_confirmed_at,
           (s.estado_venda = 'pago') AS confirmada
    FROM public.sales s
    WHERE s.seller_id = p_seller
      AND s.created_at >= v_ini::timestamptz
      AND s.created_at < (v_ini + interval '1 month')::timestamptz
    ORDER BY (s.estado_venda = 'pago') DESC,
             CASE WHEN s.estado_venda = 'pago'
                  THEN COALESCE(s.payment_confirmed_at, s.created_at) END,
             s.created_at, s.id
  LOOP
    -- As linhas da venda: é delas que sai o preço de cada unidade.
    SELECT jsonb_agg(jsonb_build_object('qtd', si.quantity, 'preco', si.unit_price)
                     ORDER BY si.created_at, si.id)
      INTO v_linhas
    FROM public.sale_items si
    WHERE si.sale_id = v_sale.id;

    SELECT COALESCE(SUM(si.quantity), 0)::int
      INTO v_units
    FROM public.sale_items si
    WHERE si.sale_id = v_sale.id;

    v_base := COALESCE(v_sale.total_amount, 0);

    -- Venda sem linhas (correcção manual, importação antiga): uma unidade só,
    -- pelo valor total. Não se inventam unidades que não existem.
    IF v_units <= 0 THEN
      v_units  := 1;
      v_linhas := jsonb_build_array(jsonb_build_object('qtd', 1, 'preco', v_base));
    END IF;

    SELECT * INTO v_row FROM public.sale_commissions WHERE sale_id = v_sale.id;
    v_tinha := FOUND;

    -- Uma comissão já paga nunca é reescrita — mas as unidades dela contam
    -- para o escalão das vendas seguintes.
    IF v_tinha AND v_row.status = 'paid' THEN
      IF v_sale.confirmada THEN
        v_pagas := v_pagas + GREATEST(COALESCE(v_row.unidades, 0), v_units);
      END IF;
      CONTINUE;
    END IF;

    -- ------------------------------------------------ anuladas e rejeitadas
    IF v_sale.status = 'cancelled' OR v_sale.estado_venda = 'rejeitada' THEN
      INSERT INTO public.sale_commissions AS c
        (sale_id, seller_id, provincia_id, base_amount, rate, amount, status, unidades)
      VALUES
        (v_sale.id, p_seller, COALESCE(v_sale.provincia_id, v_prov),
         v_base, 0, 0, 'cancelled', v_units)
      ON CONFLICT (sale_id) DO UPDATE
        SET status = 'cancelled', amount = 0, rate = 0,
            base_amount = EXCLUDED.base_amount,
            unidades = EXCLUDED.unidades,
            updated_at = now()
        WHERE c.status <> 'paid';
      CONTINUE;
    END IF;

    -- --------------------------------------------- por validar: sem comissão
    IF v_sale.estado_venda = 'pendente_validacao' THEN
      IF v_tinha THEN
        UPDATE public.sale_commissions c
           SET status = 'cancelled', amount = 0, rate = 0,
               base_amount = v_base, unidades = v_units, updated_at = now()
         WHERE c.sale_id = v_sale.id AND c.status <> 'paid';
      END IF;
      CONTINUE;
    END IF;

    -- ------------------------------------------------ posição no ciclo
    IF v_sale.confirmada THEN
      v_inicio_u := v_pagas;
    ELSE
      v_inicio_u := v_pagas + v_espera;
    END IF;

    -- ------------------------------------------------ quanto vale
    IF v_sale.taxa_comissao_manual IS NOT NULL THEN
      v_rate  := v_sale.taxa_comissao_manual;
      v_amt   := round(v_base * v_rate, 2);
      v_det   := NULL;
      v_escal := 'manual';

    ELSIF v_ciclo IS NOT NULL THEN
      v_rate  := v_ciclo;
      v_amt   := round(v_base * v_rate, 2);
      v_det   := NULL;
      v_escal := 'ciclo';

    ELSIF v_sale.created_at::date < v_corte THEN
      -- Antes do corte: exactamente o que a 0006/0043 faziam. Nada é
      -- reclassificado. A taxa é a pessoal (ou a da empresa); o vendedor de
      -- loja continua a zero.
      IF v_papel = 'store_seller' THEN
        v_flat := 0::numeric;
      ELSE
        SELECT COALESCE(sp.commission_rate, public.taxa_comissao_global())
          INTO v_flat
        FROM public.seller_profiles sp WHERE sp.id = p_seller;
        v_flat := COALESCE(v_flat, public.taxa_comissao_global());
      END IF;
      v_rate  := v_flat;
      v_amt   := round(v_base * v_rate, 2);
      v_det   := NULL;
      v_escal := 'anterior';

    ELSE
      v_res  := public.comissao_marginal(v_prov, v_inicio_u, v_linhas);
      v_amt  := (v_res ->> 'amount')::numeric;
      v_det  := v_res -> 'detalhe';
      v_rate := CASE WHEN v_base > 0 THEN LEAST(round(v_amt / v_base, 4), 1) ELSE 0 END;
      v_escal := CASE
                   WHEN jsonb_array_length(COALESCE(v_det, '[]'::jsonb)) = 0 THEN NULL
                   ELSE to_char(((v_det -> -1 ->> 'taxa')::numeric) * 100, 'FM990.0') || '%'
                 END;
    END IF;

    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount,
       status, unidades, escalao, detalhe)
    VALUES
      (v_sale.id, p_seller, COALESCE(v_sale.provincia_id, v_prov),
       v_base, v_rate, v_amt, 'pending', v_units, v_escal, v_det)
    ON CONFLICT (sale_id) DO UPDATE
      SET seller_id    = EXCLUDED.seller_id,
          provincia_id = EXCLUDED.provincia_id,
          base_amount  = EXCLUDED.base_amount,
          rate         = EXCLUDED.rate,
          amount       = EXCLUDED.amount,
          status       = 'pending',
          unidades     = EXCLUDED.unidades,
          escalao      = EXCLUDED.escalao,
          detalhe      = EXCLUDED.detalhe,
          updated_at   = now()
      WHERE c.status <> 'paid';

    IF v_sale.confirmada THEN
      v_pagas := v_pagas + v_units;
    ELSE
      v_espera := v_espera + v_units;
    END IF;

    v_n := v_n + 1;
  END LOOP;

  RETURN v_n;
END;
$$;

COMMENT ON FUNCTION public.recalcular_comissoes_ciclo(uuid, date) IS
  'Recalcula as comissões de uma pessoa num ciclo pelos escalões marginais. Nunca toca em comissões pagas.';

-- O gatilho deixa de calcular uma taxa única e passa a mandar recalcular o
-- ciclo. Uma venda nova desloca o escalão de todas as seguintes — só assim a
-- conta fica certa.
CREATE OR REPLACE FUNCTION public.fill_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.seller_id IS DISTINCT FROM OLD.seller_id THEN
    PERFORM public.recalcular_comissoes_ciclo(
      OLD.seller_id, public.ciclo_inicio(OLD.created_at::date));
  END IF;

  PERFORM public.recalcular_comissoes_ciclo(
    NEW.seller_id, public.ciclo_inicio(NEW.created_at::date));

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_fill_commission ON public.sales;
CREATE TRIGGER trg_fill_commission
AFTER INSERT OR UPDATE OF status, total_amount, seller_id, estado_venda, taxa_comissao_manual
ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.fill_commission();

-- As colunas novas da comissão. `unidades` é o que a venda contou para o
-- escalão; `detalhe` guarda o mapa por escalão para a interface poder abrir a
-- conta sem a refazer.
ALTER TABLE public.sale_commissions
  ADD COLUMN IF NOT EXISTS unidades int NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS escalao  text,
  ADD COLUMN IF NOT EXISTS detalhe  jsonb;

COMMENT ON COLUMN public.sale_commissions.detalhe IS
  'Mapa por escalão: [{"taxa":0.10,"unidades":2,"valor":2000}, …]. NULL quando a taxa é única.';


-- -----------------------------------------------------------------------------
-- 4. A TAXA «DE REFERÊNCIA» PASSA A SER A DO PRÓXIMO ESCALÃO
-- -----------------------------------------------------------------------------
-- Várias telas mostram «a tua taxa». Com escalões, o número útil é o que a
-- PRÓXIMA unidade vai pagar. A função mantém a assinatura e o significado
-- antigo antes do corte.
CREATE OR REPLACE FUNCTION public.taxa_comissao_efetiva_em(
  p_seller uuid,
  p_data   timestamptz DEFAULT now()
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_papel text;
  v_taxa  numeric(5,4);
  v_prov  uuid;
  v_ini   date;
  v_pagas int;
BEGIN
  SELECT role::text, provincia_id INTO v_papel, v_prov
  FROM public.profiles WHERE id = p_seller;

  -- Venda ao balcão não tem comissão (regra da 0013, preservada).
  IF v_papel = 'store_seller' THEN
    RETURN 0::numeric;
  END IF;

  -- Antes do corte, nada muda: a taxa pessoal antiga continua a valer.
  IF NOT public.ciclo_renovacao_ativa(p_data::date) THEN
    RETURN COALESCE(
      (SELECT sp.commission_rate FROM public.seller_profiles sp WHERE sp.id = p_seller),
      public.taxa_comissao_global()
    );
  END IF;

  v_ini := public.ciclo_inicio(p_data::date);

  -- Taxa escrita pela gestão para este ciclo: manda sobre os escalões.
  SELECT taxa INTO v_taxa
  FROM public.comissao_ciclos
  WHERE seller_id = p_seller AND ciclo_inicio = v_ini;

  IF v_taxa IS NOT NULL THEN
    RETURN v_taxa;
  END IF;

  -- Escalão da próxima unidade: é o que esta venda vai pagar.
  SELECT COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.sales s
  LEFT JOIN public.sale_items si ON si.sale_id = s.id
  WHERE s.seller_id = p_seller
    AND s.status <> 'cancelled'
    AND s.estado_venda = 'pago'
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_ini + interval '1 month')::timestamptz;

  RETURN public.taxa_escalao(v_prov, v_pagas + 1);
END;
$$;

-- `taxa_comissao_de` passa a devolver também a tabela e o próximo escalão.
CREATE OR REPLACE FUNCTION public.taxa_comissao_de(p_seller uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_global  numeric := public.taxa_comissao_global();
  v_pessoal numeric;
  v_taxa    numeric;
  v_efetiva numeric;
  v_papel   text;
  v_prov    uuid;
  v_ini     date := public.ciclo_inicio(CURRENT_DATE);
  v_pagas   int := 0;
BEGIN
  IF NOT public.is_manager() AND p_seller IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Sem permissão para ver a taxa de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT role::text, provincia_id INTO v_papel, v_prov
  FROM public.profiles WHERE id = p_seller;

  IF v_papel = 'store_seller' THEN
    RETURN jsonb_build_object(
      'global', v_global, 'pessoal', NULL, 'efetiva', 0, 'origem', 'loja',
      'ciclo_inicio', v_ini, 'ciclo_fim', public.ciclo_fim(v_ini),
      'taxa_ciclo', NULL, 'renovada', public.ciclo_renovacao_ativa(CURRENT_DATE),
      'escaloes', public.escaloes_comissao(v_prov),
      'escalao_atual', NULL, 'proximo_escalao', NULL, 'unidades_ciclo', 0
    );
  END IF;

  SELECT sp.commission_rate INTO v_pessoal
  FROM public.seller_profiles sp WHERE sp.id = p_seller;

  SELECT taxa INTO v_taxa
  FROM public.comissao_ciclos
  WHERE seller_id = p_seller AND ciclo_inicio = v_ini;

  v_efetiva := public.taxa_comissao_efetiva(p_seller);

  SELECT COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.sales s
  LEFT JOIN public.sale_items si ON si.sale_id = s.id
  WHERE s.seller_id = p_seller
    AND s.status <> 'cancelled'
    AND s.estado_venda = 'pago'
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_ini + interval '1 month')::timestamptz;

  RETURN jsonb_build_object(
    'global',  v_global,
    'pessoal', v_pessoal,
    'efetiva', v_efetiva,
    'origem',  CASE
                 WHEN public.ciclo_renovacao_ativa(CURRENT_DATE) AND v_taxa IS NOT NULL
                   THEN 'ciclo'
                 WHEN public.ciclo_renovacao_ativa(CURRENT_DATE)
                   THEN 'ciclo_padrao'
                 WHEN v_pessoal IS NULL THEN 'empresa'
                 ELSE 'pessoal'
               END,
    'ciclo_inicio', v_ini,
    'ciclo_fim',    public.ciclo_fim(v_ini),
    'taxa_ciclo',   v_taxa,
    'renovada',     public.ciclo_renovacao_ativa(CURRENT_DATE),
    'escaloes',        public.escaloes_comissao(v_prov),
    'escalao_atual',   public.escalao_de(v_prov, GREATEST(v_pagas, 1)),
    'proximo_escalao', public.escalao_de(v_prov, v_pagas + 1),
    'unidades_ciclo',  v_pagas
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. A GESTÃO EDITA OS ESCALÕES
-- -----------------------------------------------------------------------------
-- Substitui a tabela de uma província (ou do padrão, com `p_provincia` NULL).
-- Recusa tabelas com buracos ou sobreposições: um buraco seria uma unidade
-- sem taxa, e uma sobreposição seria uma unidade com duas.
CREATE OR REPLACE FUNCTION public.definir_escaloes(
  p_provincia uuid,
  p_escaloes  jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_n     int;
  v_i     int;
  v_min   int;
  v_max   int;
  v_taxa  numeric;
  v_antes int := 0;
  v_lista jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão define escalões de comissão' USING ERRCODE = '42501';
  END IF;
  IF NOT public.can_manage_province(p_provincia) THEN
    RAISE EXCEPTION 'Sem permissão sobre esta província' USING ERRCODE = '42501';
  END IF;
  IF p_escaloes IS NULL OR jsonb_typeof(p_escaloes) <> 'array'
     OR jsonb_array_length(p_escaloes) = 0 THEN
    RAISE EXCEPTION 'Indique pelo menos um escalão' USING ERRCODE = '22023';
  END IF;

  v_n := jsonb_array_length(p_escaloes);

  -- Validação antes de escrever: ou entra tudo, ou não entra nada.
  FOR v_i IN 0..(v_n - 1) LOOP
    v_min  := (p_escaloes -> v_i ->> 'min')::int;
    v_max  := NULLIF(p_escaloes -> v_i ->> 'max', '')::int;
    v_taxa := (p_escaloes -> v_i ->> 'taxa')::numeric;

    IF v_min IS NULL OR v_taxa IS NULL THEN
      RAISE EXCEPTION 'Escalão % incompleto: faltam o mínimo ou a taxa', v_i + 1
        USING ERRCODE = '22023';
    END IF;
    IF v_taxa < 0 OR v_taxa > 1 THEN
      RAISE EXCEPTION 'Taxa inválida no escalão %: tem de estar entre 0%% e 100%%', v_i + 1
        USING ERRCODE = '22023';
    END IF;
    IF v_min <> v_antes + 1 THEN
      RAISE EXCEPTION
        'Escalões têm de ser contínuos: o escalão % devia começar em % (e começa em %)',
        v_i + 1, v_antes + 1, v_min
        USING ERRCODE = '22023';
    END IF;
    IF v_max IS NOT NULL AND v_max < v_min THEN
      RAISE EXCEPTION 'Escalão % termina antes de começar', v_i + 1 USING ERRCODE = '22023';
    END IF;
    IF v_i < v_n - 1 AND v_max IS NULL THEN
      RAISE EXCEPTION 'Só o último escalão pode não ter tecto' USING ERRCODE = '22023';
    END IF;
    IF v_i = v_n - 1 AND v_max IS NOT NULL THEN
      RAISE EXCEPTION 'O último escalão tem de estar aberto (sem máximo)' USING ERRCODE = '22023';
    END IF;

    v_antes := COALESCE(v_max, v_min);
  END LOOP;

  DELETE FROM public.comissao_escaloes
  WHERE provincia_id IS NOT DISTINCT FROM p_provincia;

  FOR v_i IN 0..(v_n - 1) LOOP
    INSERT INTO public.comissao_escaloes (provincia_id, min_unidades, max_unidades, taxa)
    VALUES (
      p_provincia,
      (p_escaloes -> v_i ->> 'min')::int,
      NULLIF(p_escaloes -> v_i ->> 'max', '')::int,
      (p_escaloes -> v_i ->> 'taxa')::numeric
    );
  END LOOP;

  v_lista := public.escaloes_comissao(p_provincia);

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (
    auth.uid(), 'definir_escaloes_comissao', 'comissao_escaloes', p_provincia,
    jsonb_build_object('provincia_id', p_provincia, 'escaloes', v_lista)
  );

  RETURN v_lista;
END;
$$;

-- A tabela mudou: as comissões POR PAGAR do ciclo corrente passam a reflectir
-- a nova tabela. As pagas ficam como estão — a regra de sempre.
CREATE OR REPLACE FUNCTION public.recalcular_escaloes_do_ciclo(p_provincia uuid DEFAULT NULL)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := COALESCE(p_provincia, public.my_province());
  v_ini  date := public.ciclo_inicio(CURRENT_DATE);
  v_p    record;
  v_n    int := 0;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão recalcula escalões' USING ERRCODE = '42501';
  END IF;

  FOR v_p IN
    SELECT p.id FROM public.profiles p
    WHERE p.role = 'seller'
      AND p.is_active
      AND (v_prov IS NULL OR p.provincia_id = v_prov)
  LOOP
    v_n := v_n + public.recalcular_comissoes_ciclo(v_p.id, v_ini);
  END LOOP;

  RETURN v_n;
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. PRÉMIOS: 20 UNIDADES CONFIRMADAS
-- -----------------------------------------------------------------------------
-- O limiar é configuração, não constante: a gestão pode subir ou descer sem
-- migração. 20 é o valor oficial.
INSERT INTO public.platform_settings (key, value)
VALUES ('premios_produtividade', '{"unidades_min": 20}'::jsonb)
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.premio_unidades_min()
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT GREATEST(COALESCE(
    (SELECT (value ->> 'unidades_min')::int
       FROM public.platform_settings WHERE key = 'premios_produtividade'), 20), 1);
$$;

CREATE OR REPLACE FUNCTION public.definir_limiar_premio(p_unidades int)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão define o limiar dos prémios' USING ERRCODE = '42501';
  END IF;
  IF p_unidades IS NULL OR p_unidades < 1 OR p_unidades > 1000 THEN
    RAISE EXCEPTION 'Limiar inválido: indique entre 1 e 1000 unidades' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.platform_settings AS ps (key, value, updated_by, updated_at)
  VALUES ('premios_produtividade', jsonb_build_object('unidades_min', p_unidades), auth.uid(), now())
  ON CONFLICT (key) DO UPDATE
    SET value = jsonb_build_object('unidades_min', p_unidades),
        updated_by = auth.uid(), updated_at = now();

  INSERT INTO public.audit_logs (user_id, action, entity, new_data)
  VALUES (auth.uid(), 'definir_limiar_premio', 'platform_settings',
          jsonb_build_object('unidades_min', p_unidades));

  RETURN jsonb_build_object('unidades_min', p_unidades);
END;
$$;


-- -----------------------------------------------------------------------------
-- 7. A PRODUTIVIDADE DO COLABORADOR
-- -----------------------------------------------------------------------------
-- Um só RPC para o cartão: em que escalão está, quanto falta para o próximo,
-- quantas unidades contam para o prémio e quanto já ganhou no ciclo.
CREATE OR REPLACE FUNCTION public.minha_produtividade(
  p_seller uuid DEFAULT auth.uid()
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id      uuid := COALESCE(p_seller, auth.uid());
  v_ini     date := public.ciclo_inicio(CURRENT_DATE);
  v_fim     date := public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE));
  v_prov    uuid;
  v_pagas   int := 0;
  v_valor   numeric(14,2) := 0;
  v_espera  int := 0;
  v_val_esp numeric(14,2) := 0;
  v_ops     int := 0;
  v_com     numeric(14,2) := 0;
  v_min     int := public.premio_unidades_min();
  v_atual   jsonb;
  v_prox    jsonb;
  v_pos     int := NULL;
  v_equipa  int := NULL;
  v_pct     numeric(6,2) := 0;
BEGIN
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;
  IF NOT public.can_view_collaborator(v_id) THEN
    RAISE EXCEPTION 'Sem permissão para ver esta produtividade' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = v_id;

  SELECT COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.sales s
  LEFT JOIN public.sale_items si ON si.sale_id = s.id
  WHERE s.seller_id = v_id AND s.status <> 'cancelled' AND s.estado_venda = 'pago'
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_ini + interval '1 month')::timestamptz;

  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(14,2), COUNT(*)::int
    INTO v_valor, v_ops
  FROM public.sales s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled' AND s.estado_venda = 'pago'
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_ini + interval '1 month')::timestamptz;

  SELECT COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0)::int
    INTO v_espera
  FROM public.sales s
  LEFT JOIN public.sale_items si ON si.sale_id = s.id
  WHERE s.seller_id = v_id AND s.status <> 'cancelled'
    AND s.estado_venda IN ('validada', 'pendente_pagamento')
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_ini + interval '1 month')::timestamptz;

  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(14,2)
    INTO v_val_esp
  FROM public.sales s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled'
    AND s.estado_venda IN ('validada', 'pendente_pagamento')
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_ini + interval '1 month')::timestamptz;

  SELECT COALESCE(SUM(c.amount), 0)::numeric(14,2)
    INTO v_com
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = v_id AND c.status <> 'cancelled'
    AND s.estado_venda = 'pago'
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_ini + interval '1 month')::timestamptz;

  v_atual := public.escalao_de(v_prov, GREATEST(v_pagas, 1));
  v_prox  := public.escalao_de(v_prov, v_pagas + 1);

  IF (v_atual ->> 'max') IS NOT NULL AND v_pagas > 0 THEN
    v_pct := round(LEAST(v_pagas::numeric / ((v_atual ->> 'max')::int) * 100, 100), 1);
  ELSIF v_pagas > 0 THEN
    v_pct := 100;
  END IF;

  -- Posição no ranking da província, pelas unidades confirmadas do ciclo.
  IF v_prov IS NOT NULL THEN
    SELECT COUNT(*) INTO v_equipa
    FROM public.profiles p
    WHERE p.role = 'seller' AND p.is_active AND p.provincia_id = v_prov;

    SELECT COUNT(*) + 1 INTO v_pos
    FROM (
      SELECT p.id,
             COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0) AS u
      FROM public.profiles p
      LEFT JOIN public.sales s
        ON s.seller_id = p.id AND s.status <> 'cancelled' AND s.estado_venda = 'pago'
       AND s.created_at >= v_ini::timestamptz
       AND s.created_at < (v_ini + interval '1 month')::timestamptz
      LEFT JOIN public.sale_items si ON si.sale_id = s.id
      WHERE p.role = 'seller' AND p.is_active AND p.provincia_id = v_prov
      GROUP BY p.id
    ) t
    WHERE t.u > v_pagas;
  END IF;

  RETURN jsonb_build_object(
    'seller_id',        v_id,
    'ciclo_inicio',     v_ini,
    'ciclo_fim',        v_fim,
    'unidades_pagas',   v_pagas,
    'valor_pago',       v_valor,
    'vendas_pagas',     v_ops,
    'unidades_espera',  v_espera,
    'valor_espera',     v_val_esp,
    'comissao_ciclo',   v_com,
    'escaloes',         public.escaloes_comissao(v_prov),
    'escalao_atual',    v_atual,
    'proximo_escalao',  v_prox,
    'falta_proximo',    CASE WHEN v_prox ? 'min' THEN ((v_prox ->> 'min')::int - v_pagas) ELSE 0 END,
    'progresso_pct',    v_pct,
    'taxa_proxima',     public.taxa_escalao(v_prov, v_pagas + 1),
    'premio_unidades',  v_min,
    'premio_falta',     GREATEST(v_min - v_pagas, 0),
    'premio_elegivel',  v_pagas >= v_min,
    'posicao',          v_pos,
    'equipa',           v_equipa
  );
END;
$$;

-- O ranking da gestão: a mesma conta, para toda a província, de uma vez.
CREATE OR REPLACE FUNCTION public.produtividade_gestao(
  p_provincia uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := CASE
                   WHEN public.is_national() THEN p_provincia
                   ELSE public.my_province()
                 END;
  v_ini  date := public.ciclo_inicio(CURRENT_DATE);
  v_fim  date := public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE));
  v_min  int  := public.premio_unidades_min();
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê a produtividade da rede' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'ciclo_inicio', v_ini,
    'ciclo_fim',    v_fim,
    'premio_unidades', v_min,
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'escaloes',     public.escaloes_comissao(v_prov),
    'totais', jsonb_build_object(
      'colaboradores', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND p.is_active
          AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'unidades', (
        SELECT COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0)
        FROM public.sales s
        LEFT JOIN public.sale_items si ON si.sale_id = s.id
        JOIN public.profiles p ON p.id = s.seller_id
        WHERE s.status <> 'cancelled' AND s.estado_venda = 'pago'
          AND s.created_at >= v_ini::timestamptz
          AND s.created_at < (v_ini + interval '1 month')::timestamptz
          AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'elegiveis', (
        SELECT COUNT(*) FROM (
          SELECT s.seller_id
          FROM public.sales s
          LEFT JOIN public.sale_items si ON si.sale_id = s.id
          JOIN public.profiles p ON p.id = s.seller_id
          WHERE s.status <> 'cancelled' AND s.estado_venda = 'pago'
            AND s.created_at >= v_ini::timestamptz
            AND s.created_at < (v_ini + interval '1 month')::timestamptz
            AND (v_prov IS NULL OR p.provincia_id = v_prov)
          GROUP BY s.seller_id
          HAVING COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0) >= v_min
        ) t
      )
    ),
    'ranking', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.unidades DESC, t.nome ASC), '[]'::jsonb)
      FROM (
        SELECT
          p.id,
          p.full_name AS nome,
          p.referencia,
          p.avatar_url,
          pr.nome AS provincia,
          p.provincia_id,
          COALESCE(u.unidades, 0)::int AS unidades,
          COALESCE(vl.vendas, 0)::int AS vendas,
          COALESCE(vl.valor, 0)       AS valor,
          COALESCE(cm.comissao, 0)     AS comissao,
          public.escalao_de(p.provincia_id, GREATEST(COALESCE(u.unidades, 0), 1)::int) AS escalao,
          (COALESCE(u.unidades, 0) >= v_min) AS elegivel,
          GREATEST(v_min - COALESCE(u.unidades, 0), 0)::int AS falta_premio
        FROM public.profiles p
        LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
        LEFT JOIN LATERAL (
          SELECT COALESCE(SUM(GREATEST(COALESCE(si.quantity, 0), 1)), 0) AS unidades
          FROM public.sales s
          LEFT JOIN public.sale_items si ON si.sale_id = s.id
          WHERE s.seller_id = p.id AND s.status <> 'cancelled'
            AND s.estado_venda = 'pago'
            AND s.created_at >= v_ini::timestamptz
            AND s.created_at < (v_ini + interval '1 month')::timestamptz
        ) u ON true
        LEFT JOIN LATERAL (
          SELECT COUNT(*) AS vendas, COALESCE(SUM(s.total_amount), 0) AS valor
          FROM public.sales s
          WHERE s.seller_id = p.id AND s.status <> 'cancelled'
            AND s.estado_venda = 'pago'
            AND s.created_at >= v_ini::timestamptz
            AND s.created_at < (v_ini + interval '1 month')::timestamptz
        ) vl ON true
        LEFT JOIN LATERAL (
          SELECT COALESCE(SUM(c.amount), 0) AS comissao
          FROM public.sale_commissions c
          JOIN public.sales s ON s.id = c.sale_id
          WHERE c.seller_id = p.id AND c.status <> 'cancelled'
            AND s.estado_venda = 'pago'
            AND s.created_at >= v_ini::timestamptz
            AND s.created_at < (v_ini + interval '1 month')::timestamptz
        ) cm ON true
        WHERE p.role = 'seller' AND p.is_active
          AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ) t
    )
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 8. REVENDA: MÍNIMO DE 10 UNIDADES
-- -----------------------------------------------------------------------------
-- A regra antiga era 4. Passa a 10. Só afecta encomendas NOVAS: o mínimo é
-- lido no momento em que o pedido é registado, por isso nenhum pedido em curso
-- é reaberto nem recusado por causa disto.
INSERT INTO public.platform_settings (key, value)
VALUES ('revenda_minimo_unidades', '{"value": 10}'::jsonb)
ON CONFLICT (key) DO UPDATE
  SET value = jsonb_build_object('value', 10), updated_at = now();

-- O `revenda_minimo` antigo (5) continua a ser a última rede para bases que
-- ainda não tenham a chave nova. Alinha-o com a regra oficial.
INSERT INTO public.platform_settings (key, value)
VALUES ('revenda_minimo', '{"value": 10}'::jsonb)
ON CONFLICT (key) DO UPDATE
  SET value = jsonb_build_object('value', 10), updated_at = now();

ALTER TABLE public.revendedores ALTER COLUMN minimo_unidades SET DEFAULT 10;

-- Acordos individuais abaixo do novo mínimo sobem para 10. Quem já tinha um
-- acordo MAIOR mantém-no: é uma condição negociada, não um erro.
UPDATE public.revendedores
SET minimo_unidades = 10, updated_at = now()
WHERE minimo_unidades IS NULL OR minimo_unidades < 10;


-- -----------------------------------------------------------------------------
-- 9. PARCERIAS EMPRESARIAIS
-- -----------------------------------------------------------------------------
-- Um contrato com uma empresa não é uma venda de carteira: não tem stock
-- reservado por unidade, tem um valor de proposta e um pagamento. Por isso
-- vive em tabela própria, com o seu próprio ciclo de aprovação.
--
-- A comissão é 15% do valor EFECTIVAMENTE PAGO. Não é 15% da proposta — uma
-- proposta de 1.000.000 que paga 400.000 paga comissão sobre 400.000. É esta
-- regra que impede a INUKA de pagar comissão sobre dinheiro que não entrou.
CREATE TABLE IF NOT EXISTS public.solicitacoes_empresariais (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  referencia       text UNIQUE,
  seller_id        uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  provincia_id     uuid REFERENCES public.provincias(id) ON DELETE SET NULL,

  empresa_nome     text NOT NULL,
  empresa_nif      text,
  contacto_nome    text,
  contacto_telefone text,
  contacto_email   text,
  descricao        text NOT NULL,

  valor_proposta   numeric(14,2) NOT NULL DEFAULT 0 CHECK (valor_proposta >= 0),
  valor_pago       numeric(14,2) NOT NULL DEFAULT 0 CHECK (valor_pago >= 0),

  estado           text NOT NULL DEFAULT 'registada'
                   CHECK (estado IN ('registada', 'aprovada', 'rejeitada', 'paga', 'anulada')),

  comissao_taxa    numeric(5,4) NOT NULL DEFAULT 0.15
                   CHECK (comissao_taxa >= 0 AND comissao_taxa <= 1),
  comissao_valor   numeric(14,2) NOT NULL DEFAULT 0 CHECK (comissao_valor >= 0),
  comissao_estado  text NOT NULL DEFAULT 'sem_comissao'
                   CHECK (comissao_estado IN ('sem_comissao', 'pendente', 'paga', 'anulada')),

  registada_em     timestamptz NOT NULL DEFAULT now(),
  aprovada_em      timestamptz,
  aprovada_por     uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  rejeitada_em     timestamptz,
  rejeitada_por    uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  motivo_rejeicao  text,
  pago_em          timestamptz,
  pago_por         uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  payout_id        uuid REFERENCES public.commission_payouts(id) ON DELETE SET NULL,

  notas            text,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT solicitacao_empresa_preenchida CHECK (btrim(empresa_nome) <> ''),
  CONSTRAINT solicitacao_descricao_preenchida CHECK (btrim(descricao) <> ''),
  CONSTRAINT solicitacao_pago_ate_proposta CHECK (valor_pago <= valor_proposta),
  -- Só há comissão quando há pagamento. Uma solicitação paga sem valor pago
  -- seria uma comissão inventada.
  CONSTRAINT solicitacao_paga_tem_valor
    CHECK (estado <> 'paga' OR valor_pago > 0)
);

COMMENT ON TABLE public.solicitacoes_empresariais IS
  'Contratos e fornecimentos a empresas. A comissão de 15% nasce do valor pago, não da proposta.';

CREATE INDEX IF NOT EXISTS idx_solicitacoes_seller
  ON public.solicitacoes_empresariais (seller_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_solicitacoes_prov_estado
  ON public.solicitacoes_empresariais (provincia_id, estado);
CREATE INDEX IF NOT EXISTS idx_solicitacoes_comissao
  ON public.solicitacoes_empresariais (comissao_estado)
  WHERE comissao_estado = 'pendente';

CREATE SEQUENCE IF NOT EXISTS public.solicitacao_empresa_seq START 1;

CREATE OR REPLACE FUNCTION public.generate_solicitacao_reference()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ref text;
BEGIN
  LOOP
    v_ref := 'EMP-' || to_char(now(), 'YYYY') || '-' ||
             lpad(nextval('public.solicitacao_empresa_seq')::text, 5, '0');
    EXIT WHEN NOT EXISTS (
      SELECT 1 FROM public.solicitacoes_empresariais s WHERE s.referencia = v_ref
    );
  END LOOP;
  RETURN v_ref;
END;
$$;

ALTER TABLE public.solicitacoes_empresariais ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS solicitacoes_leitura ON public.solicitacoes_empresariais;
CREATE POLICY solicitacoes_leitura ON public.solicitacoes_empresariais
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );
-- Sem escrita directa: só as RPC abaixo.

/** O colaborador regista uma solicitação. Nasce «registada», sem comissão. */
CREATE OR REPLACE FUNCTION public.registar_solicitacao_empresarial(
  p_empresa    text,
  p_descricao  text,
  p_valor      numeric,
  p_nif        text DEFAULT NULL,
  p_contacto   text DEFAULT NULL,
  p_telefone   text DEFAULT NULL,
  p_email      text DEFAULT NULL,
  p_notas      text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_prov  uuid;
  v_ref   text;
  v_id    uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas colaboradores registam solicitações empresariais'
      USING ERRCODE = '42501';
  END IF;
  IF btrim(COALESCE(p_empresa, '')) = '' THEN
    RAISE EXCEPTION 'Indique o nome da empresa' USING ERRCODE = '22023';
  END IF;
  IF btrim(COALESCE(p_descricao, '')) = '' THEN
    RAISE EXCEPTION 'Descreva o fornecimento ou o contrato' USING ERRCODE = '22023';
  END IF;
  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'O valor da proposta tem de ser maior que zero' USING ERRCODE = '22023';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = v_uid;
  v_ref := public.generate_solicitacao_reference();

  INSERT INTO public.solicitacoes_empresariais (
    referencia, seller_id, provincia_id, empresa_nome, empresa_nif,
    contacto_nome, contacto_telefone, contacto_email, descricao,
    valor_proposta, notas
  )
  VALUES (
    v_ref, v_uid, v_prov, btrim(p_empresa), NULLIF(btrim(COALESCE(p_nif, '')), ''),
    NULLIF(btrim(COALESCE(p_contacto, '')), ''),
    NULLIF(btrim(COALESCE(p_telefone, '')), ''),
    NULLIF(btrim(COALESCE(p_email, '')), ''),
    btrim(p_descricao), round(p_valor, 2),
    NULLIF(btrim(COALESCE(p_notas, '')), '')
  )
  RETURNING id INTO v_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'registar_solicitacao_empresarial', 'solicitacoes_empresariais', v_id,
          jsonb_build_object('referencia', v_ref, 'valor', p_valor));

  RETURN jsonb_build_object(
    'id', v_id, 'referencia', v_ref, 'estado', 'registada',
    'valor_proposta', round(p_valor, 2)
  );
END;
$$;

/** A gestão aprova, rejeita ou anula. Só a partir de «registada». */
CREATE OR REPLACE FUNCTION public.decidir_solicitacao_empresarial(
  p_id     uuid,
  p_estado text,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s public.solicitacoes_empresariais;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão decide solicitações empresariais' USING ERRCODE = '42501';
  END IF;
  IF p_estado NOT IN ('aprovada', 'rejeitada', 'anulada') THEN
    RAISE EXCEPTION 'Estado inválido' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_s FROM public.solicitacoes_empresariais WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Solicitação inexistente';
  END IF;
  IF NOT public.can_manage_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta solicitação é de outra província' USING ERRCODE = '42501';
  END IF;
  IF v_s.estado <> 'registada' THEN
    RAISE EXCEPTION 'Só se decide uma solicitação por decidir (está «%»)', v_s.estado;
  END IF;

  UPDATE public.solicitacoes_empresariais
  SET estado = p_estado,
      aprovada_em     = CASE WHEN p_estado = 'aprovada' THEN now() END,
      aprovada_por    = CASE WHEN p_estado = 'aprovada' THEN auth.uid() END,
      rejeitada_em    = CASE WHEN p_estado <> 'aprovada' THEN now() END,
      rejeitada_por   = CASE WHEN p_estado <> 'aprovada' THEN auth.uid() END,
      motivo_rejeicao = CASE WHEN p_estado <> 'aprovada'
                             THEN NULLIF(btrim(COALESCE(p_motivo, '')), '') END,
      updated_at = now()
  WHERE id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'decidir_solicitacao_empresarial', 'solicitacoes_empresariais', p_id,
          jsonb_build_object('estado', p_estado, 'motivo', p_motivo));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_s.seller_id, 'venda',
    CASE WHEN p_estado = 'aprovada' THEN 'Solicitação empresarial aprovada'
         ELSE 'Solicitação empresarial não aprovada' END,
    'A solicitação ' || v_s.referencia || ' (' || v_s.empresa_nome || ') foi ' ||
      p_estado || '.',
    jsonb_build_object('solicitacao_id', p_id, 'estado', p_estado)
  );

  RETURN jsonb_build_object('id', p_id, 'estado', p_estado);
END;
$$;

/**
 * O dinheiro da empresa entrou. É AQUI que a comissão nasce.
 *
 * `p_valor` é o que foi efectivamente recebido. Pode ser menor do que a
 * proposta (pagamento parcial, retenção, desconto) — e a comissão acompanha o
 * que entrou, não o que se esperava.
 */
CREATE OR REPLACE FUNCTION public.confirmar_pagamento_solicitacao(
  p_id    uuid,
  p_valor numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s     public.solicitacoes_empresariais;
  v_com   numeric(14,2);
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão confirma pagamentos de empresas' USING ERRCODE = '42501';
  END IF;
  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'Indique o valor recebido (maior que zero)' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_s FROM public.solicitacoes_empresariais WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Solicitação inexistente';
  END IF;
  IF NOT public.can_manage_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta solicitação é de outra província' USING ERRCODE = '42501';
  END IF;
  IF v_s.estado <> 'aprovada' THEN
    RAISE EXCEPTION 'Só se recebe uma solicitação aprovada (está «%»)', v_s.estado;
  END IF;
  IF round(p_valor, 2) > v_s.valor_proposta THEN
    RAISE EXCEPTION 'O valor recebido não pode ser superior à proposta (%).',
      v_s.valor_proposta USING ERRCODE = '22023';
  END IF;

  v_com := round(round(p_valor, 2) * v_s.comissao_taxa, 2);

  UPDATE public.solicitacoes_empresariais
  SET valor_pago      = round(p_valor, 2),
      estado          = 'paga',
      pago_em         = now(),
      pago_por        = auth.uid(),
      comissao_valor  = v_com,
      comissao_estado = CASE WHEN v_com > 0 THEN 'pendente' ELSE 'sem_comissao' END,
      updated_at      = now()
  WHERE id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'confirmar_pagamento_solicitacao', 'solicitacoes_empresariais', p_id,
          jsonb_build_object('valor_pago', round(p_valor, 2),
                             'comissao', v_com, 'taxa', v_s.comissao_taxa));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_s.seller_id, 'comissao', 'Comissão de parceria libertada',
    'A empresa ' || v_s.empresa_nome || ' pagou ' || round(p_valor, 2) ||
      ' AOA. A sua comissão de ' || v_com || ' AOA está disponível para levantamento.',
    jsonb_build_object('solicitacao_id', p_id, 'comissao', v_com)
  );

  RETURN jsonb_build_object(
    'id', p_id, 'referencia', v_s.referencia,
    'valor_pago', round(p_valor, 2), 'comissao', v_com,
    'taxa', v_s.comissao_taxa, 'estado', 'paga'
  );
END;
$$;

/** O colaborador vê as suas parcerias e o que já valem. */
CREATE OR REPLACE FUNCTION public.minhas_parcerias()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'total', (
      SELECT COALESCE(SUM(s.comissao_valor), 0)
      FROM public.solicitacoes_empresariais s
      WHERE s.seller_id = v_uid AND s.comissao_estado IN ('pendente', 'paga')
    ),
    'por_receber', (
      SELECT COALESCE(SUM(s.comissao_valor), 0)
      FROM public.solicitacoes_empresariais s
      WHERE s.seller_id = v_uid AND s.comissao_estado = 'pendente'
    ),
    'linhas', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.created_at DESC), '[]'::jsonb)
      FROM (
        SELECT s.id, s.referencia, s.empresa_nome, s.descricao, s.estado,
               s.valor_proposta, s.valor_pago, s.comissao_taxa,
               s.comissao_valor, s.comissao_estado, s.motivo_rejeicao,
               s.created_at, s.pago_em
        FROM public.solicitacoes_empresariais s
        WHERE s.seller_id = v_uid
        LIMIT 50
      ) t
    )
  );
END;
$$;

/** A gestão vê a fila e decide. */
CREATE OR REPLACE FUNCTION public.solicitacoes_gestao(
  p_estado text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê as solicitações empresariais' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'registadas', (SELECT COUNT(*) FROM public.solicitacoes_empresariais s
                     WHERE s.estado = 'registada'
                       AND (v_prov IS NULL OR s.provincia_id = v_prov)),
      'aprovadas',  (SELECT COUNT(*) FROM public.solicitacoes_empresariais s
                     WHERE s.estado = 'aprovada'
                       AND (v_prov IS NULL OR s.provincia_id = v_prov)),
      'pagas',      (SELECT COUNT(*) FROM public.solicitacoes_empresariais s
                     WHERE s.estado = 'paga'
                       AND (v_prov IS NULL OR s.provincia_id = v_prov)),
      'valor_pago', (SELECT COALESCE(SUM(s.valor_pago), 0) FROM public.solicitacoes_empresariais s
                     WHERE s.estado = 'paga'
                       AND (v_prov IS NULL OR s.provincia_id = v_prov)),
      'comissao',   (SELECT COALESCE(SUM(s.comissao_valor), 0) FROM public.solicitacoes_empresariais s
                     WHERE s.comissao_estado IN ('pendente', 'paga')
                       AND (v_prov IS NULL OR s.provincia_id = v_prov))
    ),
    'linhas', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.created_at DESC), '[]'::jsonb)
      FROM (
        SELECT s.id, s.referencia, s.empresa_nome, s.empresa_nif, s.contacto_nome,
               s.contacto_telefone, s.contacto_email, s.descricao, s.estado,
               s.valor_proposta, s.valor_pago, s.comissao_taxa, s.comissao_valor,
               s.comissao_estado, s.motivo_rejeicao, s.created_at, s.pago_em,
               s.seller_id, p.full_name AS seller_nome, p.phone AS seller_telefone,
               pr.nome AS provincia
        FROM public.solicitacoes_empresariais s
        JOIN public.profiles p ON p.id = s.seller_id
        LEFT JOIN public.provincias pr ON pr.id = s.provincia_id
        WHERE (v_prov IS NULL OR s.provincia_id = v_prov)
          AND (p_estado IS NULL OR p_estado = '' OR s.estado = p_estado)
        LIMIT 200
      ) t
    )
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 10. O SALDO PASSA A INCLUIR AS PARCERIAS
-- -----------------------------------------------------------------------------
-- `pagar_comissoes` soma as duas origens num só pagamento. A pessoa recebe
-- uma transferência, não duas — e o recibo tem de dizer de onde veio.
CREATE OR REPLACE FUNCTION public.pagar_comissoes(
  p_seller_id uuid,
  p_method    text DEFAULT NULL,
  p_notes     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov      uuid;
  v_total     numeric(12,2);
  v_qtd       int;
  v_par_total numeric(12,2);
  v_par_qtd   int;
  v_payout    uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode pagar comissões' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;
  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode pagar comissões da província que gere' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(SUM(c.amount), 0), COUNT(*)
    INTO v_total, v_qtd
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller_id
    AND c.status = 'pending'
    AND c.amount > 0
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  -- Comissões de parceria já libertadas (a empresa pagou) e por pagar à pessoa.
  SELECT COALESCE(SUM(s.comissao_valor), 0), COUNT(*)
    INTO v_par_total, v_par_qtd
  FROM public.solicitacoes_empresariais s
  WHERE s.seller_id = p_seller_id
    AND s.comissao_estado = 'pendente'
    AND s.comissao_valor > 0;

  v_total := v_total + v_par_total;
  v_qtd   := v_qtd + v_par_qtd;

  IF v_total <= 0 THEN
    RAISE EXCEPTION 'Não há comissões pendentes';
  END IF;

  INSERT INTO public.commission_payouts (seller_id, provincia_id, amount, method, notes, paid_by)
  VALUES (p_seller_id, v_prov, v_total, p_method, p_notes, auth.uid())
  RETURNING id INTO v_payout;

  UPDATE public.sale_commissions c
  SET status = 'paid', paid_at = now(), payout_id = v_payout, updated_at = now()
  FROM public.sales s
  WHERE s.id = c.sale_id
    AND c.seller_id = p_seller_id
    AND c.status = 'pending'
    AND c.amount > 0
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  UPDATE public.solicitacoes_empresariais s
  SET comissao_estado = 'paga', payout_id = v_payout, updated_at = now()
  WHERE s.seller_id = p_seller_id
    AND s.comissao_estado = 'pendente'
    AND s.comissao_valor > 0;

  RETURN jsonb_build_object(
    'payout_id', v_payout, 'amount', v_total, 'comissoes', v_qtd,
    'vendas', (v_total - v_par_total), 'parcerias', v_par_total,
    'parcerias_qtd', v_par_qtd
  );
END;
$$;

-- `levantamento_resumo` soma a comissão das parcerias ao que já foi ganho.
-- Não entra em `comissoes_pendentes`: quando a empresa paga, a comissão já é
-- da pessoa — está é por transferir.
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo      int := 5;
  v_validas     int := 0;
  v_pagas       int := 0;
  v_operacoes   int := 0;
  v_pendentes   int := 0;
  v_valor_pend  numeric(12,2) := 0;
  v_por_validar int := 0;
  v_val_validar numeric(12,2) := 0;
  v_rejeitadas  int := 0;
  v_val_rejeit  numeric(12,2) := 0;
  v_ganho       numeric(12,2) := 0;
  v_por_pagar   numeric(12,2) := 0;
  v_pago        numeric(12,2) := 0;
  v_despesas    numeric(12,2) := 0;
  v_reservado   numeric(12,2) := 0;
  v_total       numeric(12,2) := 0;
  v_contab      numeric(12,2) := 0;
  v_disponivel  numeric(12,2) := 0;
  v_situacao    text;
  v_cfg         jsonb;
  v_ini         date := public.ciclo_inicio(CURRENT_DATE);
  v_fim         date := public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE));
  v_ciclo_qtd   int := 0;
  v_ciclo_val   numeric(12,2) := 0;
  v_ciclo_com   numeric(12,2) := 0;
  v_parc        numeric(12,2) := 0;
  v_parc_paga   numeric(12,2) := 0;
  v_parc_ciclo  numeric(12,2) := 0;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_validas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed' AND s.estado_venda = 'pago';

  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller AND s.status = 'completed';

  v_pendentes := GREATEST(v_validas - v_pagas, 0);

  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(12,2) INTO v_valor_pend
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller AND s.status = 'completed' AND s.estado_venda <> 'pago';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_por_validar, v_val_validar
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status <> 'cancelled'
    AND s.estado_venda = 'pendente_validacao';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_rejeitadas, v_val_rejeit
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.estado_venda = 'rejeitada';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.status = 'completed' AND s.estado_venda = 'pago';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_por_pagar
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.status = 'completed' AND s.estado_venda <> 'pago';

  -- Parcerias: comissão nascida de dinheiro que a empresa já pagou.
  SELECT COALESCE(SUM(s.comissao_valor), 0)::numeric(12,2)
    INTO v_parc
  FROM public.solicitacoes_empresariais s
  WHERE s.seller_id = p_seller
    AND s.comissao_estado IN ('pendente', 'paga');

  SELECT COALESCE(SUM(s.comissao_valor), 0)::numeric(12,2)
    INTO v_parc_paga
  FROM public.solicitacoes_empresariais s
  WHERE s.seller_id = p_seller AND s.comissao_estado = 'paga';

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_pago
  FROM public.commission_payouts p WHERE p.seller_id = p_seller;

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_despesas
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller AND p.method = 'despesa_empresa';

  SELECT COALESCE(SUM(l.valor), 0)::numeric(12,2) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_ciclo_qtd, v_ciclo_val
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed'
    AND s.created_at >= public.periodo_inicio() AND s.created_at < public.periodo_inicio() + interval '1 month';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ciclo_com
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.created_at >= public.periodo_inicio() AND s.created_at < public.periodo_inicio() + interval '1 month';

  SELECT COALESCE(SUM(s.comissao_valor), 0)::numeric(12,2) INTO v_parc_ciclo
  FROM public.solicitacoes_empresariais s
  WHERE s.seller_id = p_seller
    AND s.comissao_estado IN ('pendente', 'paga')
    AND s.pago_em >= public.periodo_inicio()
    AND s.pago_em < public.periodo_inicio() + interval '1 month';

  v_ganho      := v_ganho + v_parc;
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
    'seller_id', p_seller,
    'vendas_validas', v_validas, 'vendas_pagas', v_pagas,
    'vendas_pendentes', v_pendentes, 'vendas_registadas', v_operacoes,
    'vendas_minimas', v_minimo, 'vendas_faltam', GREATEST(v_minimo - v_validas, 0),
    'valor_pendente', v_valor_pend,
    'vendas_por_validar', v_por_validar, 'valor_por_validar', v_val_validar,
    'vendas_rejeitadas', v_rejeitadas, 'valor_rejeitado', v_val_rejeit,
    'habilitado', v_validas >= v_minimo,
    'pode_levantar', (v_validas >= v_minimo AND v_disponivel > 0),
    'situacao', v_situacao, 'tem_pendentes', (v_por_pagar > 0),
    'total_ganho', v_total, 'saldo_contabilistico', v_contab,
    'comissoes_ganhas', v_ganho, 'comissoes_pendentes', v_por_pagar,
    'total_pago', v_pago, 'pago_em_despesas', v_despesas,
    'reservado', v_reservado, 'disponivel', v_disponivel,
    'taxa', public.taxa_comissao_efetiva(p_seller),
    'comissoes_parcerias', v_parc,
    'comissoes_parcerias_pagas', v_parc_paga,
    'comissoes_parcerias_ciclo', v_parc_ciclo,
    'ciclo_inicio', public.periodo_inicio()::date,
    'ciclo_fim', public.periodo_fim(public.periodo_inicio()::date),
    'vendas_ciclo', v_ciclo_qtd, 'valor_ciclo', v_ciclo_val,
    'comissao_ciclo', v_ciclo_com + v_parc_ciclo,
    'ciclo_renovado', public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 11. A FILA DA GESTÃO MOSTRA O ESCALÃO DE CADA VENDA
-- -----------------------------------------------------------------------------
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
           s.taxa_comissao_manual,
           COALESCE(c.rate, public.taxa_comissao_efetiva_em(s.seller_id, s.created_at)) AS taxa,
           COALESCE(c.amount, 0) AS comissao,
           COALESCE(c.status::text, 'sem comissão') AS comissao_status,
           c.escalao, COALESCE(c.unidades, 0) AS unidades, c.detalhe,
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
    LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
    LEFT JOIN public.profiles cb ON cb.id = s.payment_confirmed_by
    LEFT JOIN public.profiles vb ON vb.id = s.validada_por
    LEFT JOIN public.profiles rj ON rj.id = s.rejeitada_por
    WHERE (v_prov IS NULL OR COALESCE(s.provincia_id, p.provincia_id) = v_prov)
      AND (p_seller IS NULL OR s.seller_id = p_seller)
  ),
  filtrado AS (
    SELECT * FROM base
    WHERE v_est IS NULL
       OR (v_est IN ('por_validar', 'pendente_validacao') AND estado_venda = 'pendente_validacao')
       OR (v_est = 'validada' AND estado_venda = 'validada')
       OR (v_est = 'pendente_pagamento' AND estado_venda = 'pendente_pagamento')
       OR (v_est IN ('pago', 'pagas') AND estado_venda = 'pago')
       OR (v_est = 'rejeitada' AND estado_venda = 'rejeitada')
       OR (v_est = 'pendente' AND estado_venda IN ('validada', 'pendente_pagamento'))
  )
  SELECT jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'vendas', (SELECT count(*) FROM base),
      'valor', (SELECT COALESCE(SUM(total_amount), 0) FROM base),
      'por_validar', (SELECT count(*) FROM base WHERE estado_venda = 'pendente_validacao'),
      'valor_por_validar', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'pendente_validacao'),
      'validadas', (SELECT count(*) FROM base WHERE estado_venda = 'validada'),
      'valor_validada', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'validada'),
      'pendentes', (SELECT count(*) FROM base WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'valor_pendente', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'pagas', (SELECT count(*) FROM base WHERE estado_venda = 'pago'),
      'valor_pago', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'pago'),
      'rejeitadas', (SELECT count(*) FROM base WHERE estado_venda = 'rejeitada')
    ),
    'linhas', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.created_at DESC)
      FROM (
        SELECT id, reference, total_amount, payment_status::text AS payment_status,
               status::text AS status, estado_venda, created_at, payment_method,
               payment_confirmed_at, validada_em, rejeitada_em, motivo_rejeicao,
               seller_id, seller_nome, seller_telefone,
               confirmado_por, validada_por, rejeitada_por, linhas, eventos,
               taxa_comissao_manual, taxa, comissao, comissao_status,
               escalao, unidades, detalhe
        FROM filtrado ORDER BY created_at DESC LIMIT v_lim
      ) t
    ), '[]'::jsonb)
  ) INTO v_out;

  RETURN v_out;
END;
$$;


-- -----------------------------------------------------------------------------
-- 12. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT SELECT ON public.comissao_escaloes            TO authenticated;
GRANT SELECT ON public.solicitacoes_empresariais    TO authenticated;

GRANT EXECUTE ON FUNCTION public.ciclo_dia_inicio(date)              TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_corte()                       TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.escalao_provincia(uuid)             TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.escaloes_comissao(uuid)             TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.taxa_escalao(uuid, int)             TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.escalao_de(uuid, int)               TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.comissao_marginal(uuid, int, jsonb) TO authenticated;
-- `recalcular_comissoes_ciclo` escreve comissões e não tem guarda de papel:
-- fica fechada ao cliente. Chamam-na o gatilho (dono) e
-- `recalcular_escaloes_do_ciclo`, que já exige gestão.
REVOKE ALL ON FUNCTION public.recalcular_comissoes_ciclo(uuid, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.definir_escaloes(uuid, jsonb)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.recalcular_escaloes_do_ciclo(uuid)  TO authenticated;
GRANT EXECUTE ON FUNCTION public.premio_unidades_min()               TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.definir_limiar_premio(int)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.minha_produtividade(uuid)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.produtividade_gestao(uuid)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.generate_solicitacao_reference()    TO authenticated;
GRANT EXECUTE ON FUNCTION public.registar_solicitacao_empresarial(text, text, numeric, text, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decidir_solicitacao_empresarial(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirmar_pagamento_solicitacao(uuid, numeric)    TO authenticated;
GRANT EXECUTE ON FUNCTION public.minhas_parcerias()                  TO authenticated;
GRANT EXECUTE ON FUNCTION public.solicitacoes_gestao(text)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.pagar_comissoes(uuid, text, text)   TO authenticated;


-- ###########################################################################
-- ##  DIAGNÓSTICO DE VISIBILIDADE (RLS)
-- ###########################################################################

-- =============================================================================
--  0045 — DIAGNÓSTICO DE VISIBILIDADE
-- =============================================================================
--  PORQUÊ
--  Uma tabela com RLS ligado e sem políticas devolve zero linhas a toda a
--  gente. Na interface isso é indistinguível de «não há dados»: a lista de
--  pedidos de revendedor apareceu a zero durante dias, com o pedido lá dentro.
--  Os dados nunca se perderam — estavam escondidos.
--
--  Esta função dá à gestão uma forma de saber, sem sair da aplicação, se há
--  alguma tabela nessa situação.
--
--  O QUE FAZ
--  Lista as tabelas com RLS ligado, quantas linhas têm de facto e quantas
--  políticas têm. `sem_politica` é a lista de alarme: tem linhas e não tem
--  política nenhuma, ou seja, ninguém a vê (só a `service_role`).
--
--  É só de leitura: não escreve, não apaga, não altera nada.
--
--  COMO APLICAR
--  SQL Editor do Supabase, colar este ficheiro. Se o RLS estiver partido,
--  correr primeiro `supabase/REPARAR_RLS.sql`.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.diagnostico_rls()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_linhas   jsonb := '[]'::jsonb;
  v_alarme   jsonb := '[]'::jsonb;
  v_total    int   := 0;
  v_r        record;
  v_n        bigint;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver o diagnóstico de visibilidade.';
  END IF;

  FOR v_r IN
    SELECT c.relname AS tabela
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relrowsecurity
      -- Tabelas trancadas de propósito: só a `service_role` e as funções
      -- SECURITY DEFINER lhes chegam. Não são alarme, são o desenho.
      --   · referencia_contadores — contadores de numeração (RV-…, EMP-…);
      --     a gestão recebe 403 e está certo ser assim.
      AND c.relname <> 'referencia_contadores'
    ORDER BY c.relname
  LOOP
    v_total := v_total + 1;

    -- A função é SECURITY DEFINER e corre como dona das tabelas, por isso vê
    -- as linhas todas: é a contagem real, não a que o RLS deixa passar.
    EXECUTE format('SELECT count(*) FROM public.%I', v_r.tabela) INTO v_n;

    v_linhas := v_linhas || jsonb_build_array(
      jsonb_build_object(
        'tabela',   v_r.tabela,
        'linhas',   v_n,
        'politicas', (
          SELECT count(*)::int
          FROM pg_policies p
          WHERE p.schemaname = 'public' AND p.tablename = v_r.tabela
        )
      )
    );

    -- Tem dados e não tem política: está tudo escondido.
    IF v_n > 0 AND NOT EXISTS (
      SELECT 1 FROM pg_policies p
      WHERE p.schemaname = 'public' AND p.tablename = v_r.tabela
    ) THEN
      v_alarme := v_alarme || jsonb_build_array(
        jsonb_build_object('tabela', v_r.tabela, 'linhas', v_n)
      );
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'tabelas_com_rls',  v_total,
    'tabelas',          v_linhas,
    'sem_politica',     v_alarme,
    'ocultas',          jsonb_array_length(v_alarme),
    'verificado_em',    now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.diagnostico_rls() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.diagnostico_rls() TO authenticated;

COMMENT ON FUNCTION public.diagnostico_rls() IS
  'Tabelas com RLS, linhas reais e nº de políticas. sem_politica = tem dados e ninguém as vê.';


-- ###########################################################################
-- ##  ESTADO DA VENDA: O COLABORADOR POR VALIDAR, A GESTÃO DECIDE
-- ###########################################################################

-- =============================================================================
-- 0046 — O ESTADO DA VENDA DEPENDE DE QUEM A REGISTA
-- =============================================================================
--  O QUE SE PEDIU
--    1. Colaborador: a venda nasce sempre «Pendente de validação». Não valida
--       a própria venda, não a marca como paga, e ela não conta para
--       estatísticas, metas nem comissões enquanto a gestão não a validar.
--    2. Gerente / gestão: ao registar a venda decide logo o estado — «Pago»
--       (valor recebido e confirmado) ou «Não pago» (valor por receber). A
--       venda registada pela gestão **não** fica pendente de validação.
--    3. O campo «Pago / Não pago» só existe no formulário de registo de vendas
--       da gestão. No do colaborador mostra-se o estado automático, sem o
--       deixar mudar.
--
--  A REGRA VIVE TODA NA BASE
--    Esconder um campo no ecrã não é uma regra: o colaborador pode chamar a
--    RPC por fora, escrever na tabela à mão (a política `sales_insert_seller`
--    deixa-o inserir a sua própria venda) ou usar a app do telemóvel. Por isso
--    a decisão é tomada aqui, em três sítios que não se podem contornar:
--
--    · `register_sale` / `register_sale_by_phone` / `registar_venda_loja`
--      calculam o estado a partir de `public.is_manager()` e **recusam** com
--      42501 quem não for gestão e tente indicar estado;
--    · o gatilho `trg_sale_estado` força «pendente_validacao» em qualquer
--      INSERT feito por alguém que não seja gestão (mesmo escrevendo a coluna
--      à mão) e mantém a proibição de mudar o estado em UPDATE;
--    · `validar_venda`, `confirmar_pagamento_venda`, `reabrir_*` continuam a
--      exigir gestão — o colaborador não valida nem paga, nem a própria venda.
--
--  O QUE MUDA EM RELAÇÃO À 0042
--    A 0042 punha **todas** as vendas por validar, incluindo as da gestão e as
--    do balcão. A partir daqui, quem é gestão já não passa pela fila: a venda
--    nasce validada por quem a registou (estado «validada» = não pago) ou já
--    paga, se assim o disser. Quem não é gestão continua exactamente como
--    estava — por validar, sem contar para nada.
--
--  `p_payment_status` CONTINUA A NÃO MANDAR
--    Existe desde a 0003 e continua a ser ignorado: é o `p_estado` (novo) que
--    decide, e só para a gestão. Se a gestão não disser nada, a venda nasce
--    validada e **não paga** — nunca se confirma dinheiro por omissão.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. O GATILHO DO ESTADO: A GUARDA PARA QUEM INSERE, O AUTOR PARA QUEM JÁ NASCE
--    VALIDADA
-- -----------------------------------------------------------------------------
-- A 0042 (e a 0043, que lhe acrescento a percentagem manual) só fechava a porta
-- do UPDATE. Faltava a do INSERT: um colaborador podia inserir a sua venda
-- directamente na tabela (a RLS deixa, desde que `seller_id` seja ele) e
-- escrever `estado_venda = 'pago'` na mesma linha. Aqui fecha-se: quem não é
-- gestão nunca decide o estado, nem ao criar a venda.
CREATE OR REPLACE FUNCTION public.sale_estado_sincroniza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  -- Sem sessão (service_role, migrações, scripts de manutenção) não há quem
  -- proteger: a regra é sobre o utilizador autenticado.
  IF auth.uid() IS NOT NULL AND NOT public.is_manager() THEN
    IF TG_OP = 'INSERT' THEN
      -- Não se recusa: força-se. Uma venda de colaborador nasce por validar
      -- seja o que for que venha escrito no INSERT.
      NEW.estado_venda := 'pendente_validacao';
    ELSIF NEW.estado_venda       IS DISTINCT FROM OLD.estado_venda
       OR NEW.payment_status    IS DISTINCT FROM OLD.payment_status
       OR NEW.status            IS DISTINCT FROM OLD.status
       OR NEW.taxa_comissao_manual IS DISTINCT FROM OLD.taxa_comissao_manual THEN
      RAISE EXCEPTION 'Só a gestão altera o estado ou a percentagem de uma venda.'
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

  IF TG_OP = 'INSERT' THEN
    -- Uma venda que já nasce validada (registada pela gestão) tem de ficar com
    -- quem a validou e quando — senão o histórico mostrava uma venda validada
    -- sem autor, e «quem validou» deixava de se poder responder.
    IF NEW.estado_venda IN ('validada', 'pendente_pagamento', 'pago') THEN
      NEW.validada_em  := COALESCE(NEW.validada_em, now());
      NEW.validada_por := COALESCE(NEW.validada_por, auth.uid());
    END IF;
    RETURN NEW;
  END IF;

  -- Quem validou, quem rejeitou, e quando.
  IF NEW.estado_venda IS DISTINCT FROM OLD.estado_venda THEN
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
-- 2. O HISTÓRICO CONTA O QUE A GESTÃO DECIDIU NO REGISTO
-- -----------------------------------------------------------------------------
-- Uma venda da gestão nasce logo validada (e às vezes paga). Sem isto, o
-- histórico tinha uma linha «registo → pago» e nenhuma validação pelo meio:
-- lia-se como se alguém tivesse aprovado e confirmado, quando quem o fez foi
-- quem a registou. Escrevem-se os acontecimentos que faltam, com o autor.
--
-- O resto da função é a da 0043 — incluindo o evento `taxa_alterada`, que não
-- pode desaparecer por se reescrever o gatilho.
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

    IF NEW.estado_venda IN ('validada', 'pendente_pagamento') THEN
      INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
      VALUES (NEW.id, 'validacao', 'pendente_validacao', NEW.estado_venda,
              'Validada ao registar pela gestão',
              COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);
    ELSIF NEW.estado_venda = 'pago' THEN
      INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
      VALUES (NEW.id, 'validacao', 'pendente_validacao', 'validada',
              'Validada ao registar pela gestão',
              COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);

      INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
      VALUES (NEW.id, 'pagamento_confirmado', 'validada', 'pago',
              'Pagamento confirmado ao registar pela gestão',
              COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);
    END IF;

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

  IF NEW.taxa_comissao_manual IS DISTINCT FROM OLD.taxa_comissao_manual THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id, 'taxa_alterada',
      COALESCE(OLD.taxa_comissao_manual::text, 'automática'),
      COALESCE(NEW.taxa_comissao_manual::text, 'automática'),
      -- O motivo vive na própria venda: não depende de uma variável de
      -- sessão que um gatilho AFTER pode não chegar a ver.
      COALESCE(NEW.taxa_manual_motivo, v_det), auth.uid(), now()
    );
  END IF;

  RETURN NEW;
END;
$$;


-- -----------------------------------------------------------------------------
-- 3. `register_sale` — A GESTÃO DECIDE O ESTADO, O COLABORADOR NÃO
-- -----------------------------------------------------------------------------
-- A assinatura ganha um oitavo argumento, por isso a versão de sete sai
-- primeiro (`CREATE OR REPLACE` com assinatura diferente criava uma segunda
-- função ao lado e o PostgREST deixava de saber qual chamar).
DROP FUNCTION IF EXISTS public.register_sale(
  jsonb, uuid, text, public.payment_status, text, text, uuid);

CREATE OR REPLACE FUNCTION public.register_sale(
  p_items          jsonb,
  p_customer_id    uuid DEFAULT NULL,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_seller_id      uuid DEFAULT NULL,
  p_estado         text DEFAULT NULL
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
  v_estado   text;
  v_existing public.sales;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem registar vendas' USING ERRCODE = '42501';
  END IF;

  -- ------------------------------------------------------------ o estado
  -- Só a gestão decide o estado no registo. Quem não for gestão e tentar
  -- indicá-lo leva com 42501 — é mais honesto do que aceitar o argumento e
  -- deitá-lo fora, porque o erro diz ao cliente o que aconteceu.
  IF p_estado IS NOT NULL AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define o estado da venda ao registá-la.'
      USING ERRCODE = '42501';
  END IF;

  IF p_estado IS NOT NULL AND p_estado NOT IN ('pago', 'nao_pago') THEN
    RAISE EXCEPTION 'Estado inválido: use «pago» ou «nao_pago».' USING ERRCODE = '22023';
  END IF;

  v_estado := CASE
    -- Colaborador (e balcão de loja): sempre por validar.
    WHEN NOT public.is_manager() THEN 'pendente_validacao'
    WHEN p_estado = 'pago'      THEN 'pago'
    -- «Não pago» — e a omissão — é uma venda validada a aguardar pagamento.
    -- Nunca se confirma dinheiro por omissão.
    ELSE 'validada'
  END;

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

  -- O `p_payment_status` continua sem mandar: o estado é `v_estado` e o
  -- gatilho escreve o `payment_status` a partir dele.
  INSERT INTO public.sales (
    reference, client_ref, seller_id, customer_id, payment_method,
    payment_status, notes, is_offline, sync_status, provincia_id, estado_venda
  )
  VALUES (
    v_ref, p_client_ref, v_seller, p_customer_id,
    NULLIF(btrim(p_payment_method), ''), 'pending',
    NULLIF(btrim(p_notes), ''), p_client_ref IS NOT NULL, 'synced', v_prov,
    v_estado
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
        v_ref,
        CASE WHEN v_estado = 'pendente_validacao'
             THEN 'Venda registada (por validar)'
             ELSE 'Venda registada pela gestão' END,
        v_uid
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
    'estado', v_estado,
    'duplicated', false,
    'seller_id', v_seller
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 4. `register_sale_by_phone` — O MESMO, COM O TELEFONE DO CLIENTE
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.register_sale_by_phone(
  jsonb, text, text, public.payment_status, text, text, text, uuid);

CREATE OR REPLACE FUNCTION public.register_sale_by_phone(
  p_items          jsonb,
  p_customer_phone text,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_customer_name  text DEFAULT NULL,
  p_seller_id      uuid DEFAULT NULL,
  p_estado         text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_seller      uuid := COALESCE(p_seller_id, auth.uid());
  v_phone       text;
  v_nome        text := NULLIF(btrim(COALESCE(p_customer_name, '')), '');
  v_cliente     uuid;
  v_carteira    jsonb;
  v_sale        jsonb;
  v_sale_id     uuid;
  v_reservado   boolean := false;
  v_conquistado boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem registar vendas' USING ERRCODE = '42501';
  END IF;

  -- Quem fica com o cliente é o colaborador da venda, não quem carregou no
  -- botão: a carteira, a reserva e a comissão têm de ser todas da mesma pessoa.
  IF v_seller <> v_uid AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão regista vendas em nome de outra pessoa'
      USING ERRCODE = '42501';
  END IF;

  -- O estado é decidido dentro do `register_sale`, com a mesma regra; aqui
  -- só se recusa cedo quem não tem direito a indicá-lo.
  IF p_estado IS NOT NULL AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define o estado da venda ao registá-la.'
      USING ERRCODE = '42501';
  END IF;

  v_phone := public.normalize_phone(p_customer_phone);
  IF v_phone IS NULL THEN
    RAISE EXCEPTION 'Telefone inválido. Use o formato +244 9xx xxx xxx'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id INTO v_cliente FROM public.profiles p WHERE p.phone = v_phone;

  IF v_cliente IS NOT NULL THEN
    -- O vínculo tem de existir **antes** da venda: `register_sale` recusa um
    -- `customer_id` que ainda não esteja na carteira de quem vende.
    v_carteira := public.garantir_cliente_na_carteira(v_cliente, v_seller);

    IF NOT (v_carteira->>'ok')::boolean THEN
      RAISE EXCEPTION '%', COALESCE(
        v_carteira->>'message',
        'Este cliente já está associado a outro colaborador.'
      ) USING ERRCODE = '42501';
    END IF;

    v_conquistado := true;
  END IF;

  v_sale := public.register_sale(
    p_items, v_cliente, p_payment_method, p_payment_status, p_notes,
    p_client_ref, v_seller, p_estado
  );

  v_sale_id := (v_sale->>'sale_id')::uuid;

  -- O telefone fica na venda nos dois casos: é o que liga a compra à pessoa
  -- mesmo que o `customer_id` falte por algum motivo.
  UPDATE public.sales s
  SET customer_phone = v_phone, updated_at = now()
  WHERE s.id = v_sale_id;

  IF v_cliente IS NOT NULL THEN
    -- Havia uma reserva antiga com este número (o cliente era uma promessa e
    -- já abriu conta)? Fecha-se aqui. O erro é engolido de propósito: a venda
    -- já está gravada e uma reserva que fique aberta resolve-se no próximo
    -- registo, ao passo que perder a venda não se resolve.
    BEGIN
      PERFORM public.ligar_reserva_ao_cliente(v_cliente);
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  ELSE
    -- Conta por abrir: reserva-se o número para o colaborador da venda, já com
    -- o nome que ele escreveu. Se o número já estiver reservado por outro, não
    -- se lhe toca — a exclusividade vale também para quem ainda não tem conta.
    INSERT INTO public.reserved_customers (
      seller_id, created_by, full_name, phone, provincia_id, status
    )
    VALUES (v_seller, v_uid, v_nome, v_phone, public.my_province(), 'reservado')
    ON CONFLICT (phone) DO UPDATE
      SET full_name = COALESCE(reserved_customers.full_name, EXCLUDED.full_name)
      WHERE reserved_customers.seller_id = v_seller;

    SELECT EXISTS (
      SELECT 1 FROM public.reserved_customers r
      WHERE r.phone = v_phone AND r.seller_id = v_seller AND r.status = 'reservado'
    ) INTO v_reservado;
  END IF;

  RETURN v_sale || jsonb_build_object(
    'customer_phone', v_phone,
    'customer_id', v_cliente,
    'customer_name', v_nome,
    'conquistado', v_conquistado,
    'reservado', v_reservado,
    'carteira', v_carteira
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. `registar_venda_loja` — O BALCÃO DA LOJA
-- -----------------------------------------------------------------------------
-- O balcão não tem campo de estado (a regra é do formulário de registo da
-- gestão), mas a regra de quem regista é a mesma em todo o lado: um
-- colaborador de loja continua a deixar a venda por validar; a gestão nunca
-- deixa uma venda sua pendente de validação. Como aqui não há escolha, a venda
-- da gestão nasce validada e **não paga** — o pagamento confirma-se depois,
-- na fila da gestão.
DROP FUNCTION IF EXISTS public.registar_venda_loja(
  jsonb, text, text, text, text, uuid, public.payment_status);

CREATE OR REPLACE FUNCTION public.registar_venda_loja(
  p_items          jsonb,
  p_payment_method text DEFAULT 'dinheiro',
  p_customer_phone text DEFAULT NULL,
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_provincia_id   uuid DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'paid',
  p_estado         text DEFAULT NULL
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
  v_estado    text;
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

  IF p_estado IS NOT NULL AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define o estado da venda ao registá-la.'
      USING ERRCODE = '42501';
  END IF;

  IF p_estado IS NOT NULL AND p_estado NOT IN ('pago', 'nao_pago') THEN
    RAISE EXCEPTION 'Estado inválido: use «pago» ou «nao_pago».' USING ERRCODE = '22023';
  END IF;

  v_estado := CASE
    WHEN NOT public.is_manager() THEN 'pendente_validacao'
    WHEN p_estado = 'pago'      THEN 'pago'
    ELSE 'validada'
  END;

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
    v_estado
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
        v_ref,
        CASE WHEN v_estado = 'pendente_validacao'
             THEN 'Venda ao balcão (por validar)'
             ELSE 'Venda ao balcão registada pela gestão' END,
        v_uid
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
    'estado', v_estado,
    'items', jsonb_array_length(p_items),
    'provincia_id', v_prov
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. PERMISSÕES
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.register_sale(
  jsonb, uuid, text, public.payment_status, text, text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.register_sale_by_phone(
  jsonb, text, text, public.payment_status, text, text, text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.registar_venda_loja(
  jsonb, text, text, text, text, uuid, public.payment_status, text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.register_sale(
  jsonb, uuid, text, public.payment_status, text, text, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_sale_by_phone(
  jsonb, text, text, public.payment_status, text, text, text, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registar_venda_loja(
  jsonb, text, text, text, text, uuid, public.payment_status, text) TO authenticated, service_role;


-- -----------------------------------------------------------------------------
-- 7. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   -- uma só assinatura de cada função (a antiga não pode ter ficado ao lado)
--   SELECT p.proname, pg_get_function_identity_arguments(p.oid)
--   FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
--   WHERE n.nspname = 'public'
--     AND p.proname IN ('register_sale', 'register_sale_by_phone', 'registar_venda_loja');
--
--   -- nenhuma venda por validar com comissão a contar
--   SELECT count(*) FROM public.sale_commissions c
--   JOIN public.sales s ON s.id = c.sale_id
--   WHERE s.estado_venda IN ('pendente_validacao', 'rejeitada')
--     AND c.status <> 'cancelled';
--
--   -- nenhuma venda paga sem quem a confirmou
--   SELECT count(*) FROM public.sales
--   WHERE estado_venda = 'pago' AND payment_confirmed_by IS NULL;
-- =============================================================================


-- ###########################################################################
-- ##  CONTROLO NACIONAL DO PROPRIETÁRIO E ISOLAMENTO PROVINCIAL
-- ###########################################################################

-- =============================================================================
-- 0047 — CONTROLO NACIONAL EXCLUSIVO E ISOLAMENTO PROVINCIAL
-- =============================================================================
-- Regra: só o proprietário (+244930800698) tem visão nacional. Cada gestor
-- provincial vê e gere apenas a sua província e as lojas dela.
--
-- Isto é uma correcção incremental: não apaga províncias, lojas, produtos,
-- vendas nem pessoas. Os produtos antigos sem província (a montra histórica)
-- continuam visíveis para leitura, mas só o Gestor Máximo os pode alterar.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. IDENTIDADE DO PROPRIETÁRIO
-- -----------------------------------------------------------------------------
-- O número é comparado pelos últimos 9 dígitos, para aceitar qualquer forma
-- em que o telefone esteja guardado (+244930800698, 930800698, espaços, ...).
CREATE OR REPLACE FUNCTION public.telefone_e_dono(p_telefone text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT regexp_replace(COALESCE(p_telefone, ''), '[^0-9]', '', 'g') LIKE '%930800698';
$$;

CREATE OR REPLACE FUNCTION public.is_owner()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM public.profiles p
       WHERE p.id = auth.uid()
         AND p.role = 'manager'::public.user_role
         AND public.telefone_e_dono(p.phone)
     );
$$;

-- -----------------------------------------------------------------------------
-- 2. NORMALIZAÇÃO DOS DADOS EXISTENTES (sem eliminações)
-- -----------------------------------------------------------------------------
-- O proprietário passa a ter a província de Luanda associada, mas mantém a
-- visão nacional. Os outros gestores perdem apenas o privilégio nacional;
-- continuam gestores das suas províncias, com as mesmas lojas e dados.
DO $$
DECLARE
  v_luanda uuid := (SELECT id FROM public.provincias WHERE codigo = 'LDA' LIMIT 1);
BEGIN
  IF v_luanda IS NULL THEN
    RAISE EXCEPTION 'Não existe a província LDA. A migração 0047 não pode continuar.';
  END IF;

  UPDATE public.profiles p
     SET provincia_id = v_luanda,
         is_national_admin = true
   WHERE p.role = 'manager'
     AND public.telefone_e_dono(p.phone)
     AND (p.provincia_id IS NULL OR p.is_national_admin = false);

  UPDATE public.profiles p
     SET is_national_admin = false
   WHERE p.role = 'manager'
     AND p.is_national_admin = true
     AND NOT public.telefone_e_dono(p.phone);
END $$;

-- -----------------------------------------------------------------------------
-- 3. FUNÇÕES DE ÂMBITO — passam a usar o proprietário como única visão nacional
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_national()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner();
$$;

-- Ver: nacional só para o dono. `NULL` continua a ser o catálogo/base antiga,
-- legível por todos (é o que evita quebrar vendas e catálogos já existentes).
CREATE OR REPLACE FUNCTION public.can_see_province(p_provincia_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR p_provincia_id IS NULL
      OR (auth.uid() IS NOT NULL AND p_provincia_id = public.my_province());
$$;

-- Gerir: exige província definida. Um registo sem província só é gerido pelo
-- Gestor Máximo — é o que impede um gestor provincial de se apropriar da base
-- antiga ou de escrever noutra província.
CREATE OR REPLACE FUNCTION public.can_manage_province(p_provincia_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR (
        auth.uid() IS NOT NULL
        AND public.is_manager()
        AND p_provincia_id IS NOT NULL
        AND p_provincia_id = public.my_province()
      );
$$;

-- Pode ver/utilizador: a própria pessoa, o dono, ou alguém da mesma província.
CREATE OR REPLACE FUNCTION public.pode_ver_utilizador(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT p_user_id = auth.uid()
      OR public.is_owner()
      OR (
        public.is_manager()
        AND EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = p_user_id AND p.provincia_id = public.my_province()
        )
      )
      OR public.is_my_customer(p_user_id)
      OR EXISTS (
        SELECT 1
        FROM public.conversation_members me
        JOIN public.conversation_members outro
          ON outro.conversation_id = me.conversation_id
        WHERE me.user_id = auth.uid() AND outro.user_id = p_user_id
      );
$$;

-- Gerir utilizadores: só o dono mexe em gestores. Um gestor provincial continua
-- a poder gerir colaboradores, vendedores de loja e clientes da sua província.
CREATE OR REPLACE FUNCTION public.pode_gerir_utilizador(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT p_user_id = auth.uid()
      OR public.is_owner()
      OR (
        public.is_manager()
        AND p_user_id IS DISTINCT FROM auth.uid()
        AND EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = p_user_id
            AND p.provincia_id IS NOT NULL
            AND p.provincia_id = public.my_province()
            AND p.role <> 'manager'::public.user_role
            AND NOT public.telefone_e_dono(p.phone)
        )
      );
$$;

-- -----------------------------------------------------------------------------
-- 4. PERMISSÕES POR GESTOR / LOJAS AUTORIZADAS
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.gestor_permissoes (
  gestor_id      uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  provincia_id   uuid NOT NULL REFERENCES public.provincias(id),
  -- Lista vazia = todas as lojas da província. Compatível com os gestores já
  -- existentes, que não tinham restrição de lojas.
  lojas          uuid[] NOT NULL DEFAULT '{}'::uuid[],
  permissoes     jsonb NOT NULL DEFAULT '{}'::jsonb,
  nota           text,
  criado_por     uuid REFERENCES public.profiles(id),
  criado_em      timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid REFERENCES public.profiles(id),
  atualizado_em  timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.gestor_permissoes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS gestor_permissoes_owner_read ON public.gestor_permissoes;
CREATE POLICY gestor_permissoes_owner_read ON public.gestor_permissoes
  FOR SELECT TO authenticated
  USING (public.is_owner() OR gestor_permissoes.gestor_id = auth.uid());

DROP POLICY IF EXISTS gestor_permissoes_owner_write ON public.gestor_permissoes;
CREATE POLICY gestor_permissoes_owner_write ON public.gestor_permissoes
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());

-- Um gestor com linha em `gestor_permissoes` e lojas indicadas só gere essas
-- lojas. Sem linha, vale a regra antiga: todas as lojas da sua província.
CREATE OR REPLACE FUNCTION public.gestor_pode_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR EXISTS (
        SELECT 1
        FROM public.lojas l
        WHERE l.id = p_loja_id
          AND public.is_manager()
          AND l.provincia_id = public.my_province()
          AND (
            NOT EXISTS (
              SELECT 1 FROM public.gestor_permissoes gp
              WHERE gp.gestor_id = auth.uid() AND cardinality(gp.lojas) > 0
            )
            OR EXISTS (
              SELECT 1 FROM public.gestor_permissoes gp
              WHERE gp.gestor_id = auth.uid()
                AND (cardinality(gp.lojas) = 0 OR p_loja_id = ANY(gp.lojas))
            )
          )
      );
$$;

CREATE OR REPLACE FUNCTION public.can_manage_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.gestor_pode_loja(p_loja_id);
$$;

-- A edição dos indicadores da loja: dono em todas, gestor da província nas
-- lojas que lhe estão autorizadas, e encarregado da loja na sua própria loja.
CREATE OR REPLACE FUNCTION public.pode_editar_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.gestor_pode_loja(p_loja_id)
      OR EXISTS (
        SELECT 1 FROM public.lojas l
        WHERE l.id = p_loja_id
          AND l.manager_id = auth.uid()
          AND l.provincia_id = public.my_province()
      );
$$;

-- -----------------------------------------------------------------------------
-- 5. PROTECÇÃO DO GESTOR MÁXIMO E DAS PERMISSÕES
-- -----------------------------------------------------------------------------
-- Nenhum gestor provincial altera ou remove a conta do proprietário. A conta
-- também não pode ser apagada por SQL com sessão (a manutenção com
-- service_role, sem JWT, continua possível).
CREATE OR REPLACE FUNCTION public.proteger_gestor_maximo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public.telefone_e_dono(OLD.phone) AND auth.uid() IS NOT NULL THEN
      RAISE EXCEPTION 'A conta do Gestor Máximo não pode ser eliminada.'
        USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  IF public.telefone_e_dono(OLD.phone) THEN
    IF auth.uid() IS NOT NULL AND NOT public.is_owner() THEN
      RAISE EXCEPTION 'Só o Gestor Máximo pode alterar a sua própria conta.'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.phone IS DISTINCT FROM OLD.phone
       OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.is_national_admin IS DISTINCT FROM OLD.is_national_admin
       OR NEW.is_active IS DISTINCT FROM OLD.is_active THEN
      RAISE EXCEPTION 'Os privilégios do Gestor Máximo não podem ser alterados.'
        USING ERRCODE = '42501';
    END IF;
    NEW.provincia_id := COALESCE(NEW.provincia_id, (SELECT id FROM public.provincias WHERE codigo = 'LDA' LIMIT 1));
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_proteger_gestor_maximo ON public.profiles;
CREATE TRIGGER trg_proteger_gestor_maximo
BEFORE UPDATE OR DELETE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.proteger_gestor_maximo();

-- Só o número oficial pode ter `is_national_admin = true`. Um gestor provincial
-- obrigatoriamente tem província. Isto fecha a porta mesmo a escrita directa.
CREATE OR REPLACE FUNCTION public.proteger_privilegio_nacional()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NEW.role = 'manager'::public.user_role THEN
    IF public.telefone_e_dono(NEW.phone) THEN
      NEW.is_national_admin := true;
      NEW.provincia_id := COALESCE(NEW.provincia_id, (SELECT id FROM public.provincias WHERE codigo = 'LDA' LIMIT 1));
    ELSE
      IF NEW.is_national_admin THEN
        RAISE EXCEPTION 'Só o Gestor Máximo pode ter visão nacional.'
          USING ERRCODE = '42501';
      END IF;
      NEW.provincia_id := COALESCE(NEW.provincia_id, public.default_province());
    END IF;
  ELSE
    NEW.is_national_admin := false;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_proteger_privilegio_nacional ON public.profiles;
CREATE TRIGGER trg_proteger_privilegio_nacional
BEFORE INSERT OR UPDATE OF role, phone, provincia_id, is_national_admin ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.proteger_privilegio_nacional();

-- A guarda antiga de escalada de província continua válida, mas agora quem
-- decide é o proprietário — não qualquer gestor sem província.
CREATE OR REPLACE FUNCTION public.prevent_province_escalation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_owner() THEN
    RETURN NEW;
  END IF;

  IF NEW.provincia_id IS DISTINCT FROM OLD.provincia_id
     OR NEW.is_national_admin IS DISTINCT FROM OLD.is_national_admin THEN
    RAISE EXCEPTION 'A província e a visão nacional só podem ser alteradas pelo Gestor Máximo'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. PRODUTOS: província obrigatória e automática
-- -----------------------------------------------------------------------------
-- Reescrita da `fill_province` a partir da versão mais recente (0005). Só a
-- ramificação de products muda: any INSERT de um gestor provincial é forçado
-- à sua província, mesmo que o formulário tente enviar outra. Um UPDATE não
-- pode mudar a província — a base antiga (NULL) fica intacta e só o dono a
-- move. As outras ramificações (stock, encomendas, vendas, reservas) ficam
-- iguais, para não alterar o que já funciona.
CREATE OR REPLACE FUNCTION public.fill_province()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_me uuid := public.my_province();
BEGIN
  IF TG_TABLE_NAME = 'products' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL AND NOT public.is_owner() THEN
        -- Quem regista é da província: o valor enviado é ignorado.
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      ELSIF auth.uid() IS NOT NULL AND NEW.provincia_id IS NULL THEN
        -- O dono pode deixar um produto sem província (catálogo base antigo).
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      END IF;
      -- Sem sessão (seed/service_role) respeita-se o valor indicado, incluindo
      -- NULL dos produtos históricos que a montra pública ainda mostra.
    ELSIF NOT public.is_owner()
          AND NEW.provincia_id IS DISTINCT FROM OLD.provincia_id THEN
      NEW.provincia_id := OLD.provincia_id;
    END IF;
  ELSIF TG_TABLE_NAME = 'inventory' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL AND NOT public.is_owner() THEN
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      END IF;
    END IF;
  ELSIF TG_TABLE_NAME = 'orders' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      END IF;
    END IF;
  ELSIF TG_TABLE_NAME = 'sales' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      END IF;
    END IF;
  ELSIF TG_TABLE_NAME = 'reservations' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          public.default_province()
        );
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          public.default_province()
        );
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- A loja também é obrigada a pertencer à província da operação. Um cliente ou
-- colaborador não pode escrever uma loja de outra província no seu pedido.
CREATE OR REPLACE FUNCTION public.fill_loja()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'INSERT' AND auth.uid() IS NOT NULL AND NOT public.is_owner()
     AND NEW.loja_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.lojas l
      WHERE l.id = NEW.loja_id
        AND l.provincia_id = NEW.provincia_id
        AND l.is_active
    ) THEN
      NEW.loja_id := public.loja_da_provincia(NEW.provincia_id);
    END IF;
  END IF;

  IF NEW.loja_id IS NULL THEN
    NEW.loja_id := public.loja_da_provincia(NEW.provincia_id);
  ELSIF TG_OP = 'UPDATE'
        AND NEW.provincia_id IS DISTINCT FROM OLD.provincia_id
        AND (SELECT l.provincia_id FROM public.lojas l WHERE l.id = NEW.loja_id)
            IS DISTINCT FROM NEW.provincia_id THEN
    NEW.loja_id := public.loja_da_provincia(NEW.provincia_id);
  END IF;
  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. CONVERSAS: âmbito provincial
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pode_ver_conversa(p_conversa_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR public.is_conversation_member(p_conversa_id)
      OR (
        public.is_manager()
        AND EXISTS (
          SELECT 1
          FROM public.conversation_members cm
          JOIN public.profiles p ON p.id = cm.user_id
          WHERE cm.conversation_id = p_conversa_id
            AND p.provincia_id = public.my_province()
        )
      );
$$;

CREATE OR REPLACE FUNCTION public.pode_gerir_conversa(p_conversa_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR (
        public.is_manager()
        AND EXISTS (
          SELECT 1
          FROM public.conversation_members cm
          JOIN public.profiles p ON p.id = cm.user_id
          WHERE cm.conversation_id = p_conversa_id
            AND p.provincia_id = public.my_province()
        )
      );
$$;

-- -----------------------------------------------------------------------------
-- 8. RLS — PERFIS, PAPEIS, CATÁLOGO
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS profiles_select ON public.profiles;
CREATE POLICY profiles_select ON public.profiles
  FOR SELECT TO authenticated
  USING (public.pode_ver_utilizador(profiles.id));

DROP POLICY IF EXISTS profiles_update_self ON public.profiles;
CREATE POLICY profiles_update_self ON public.profiles
  FOR UPDATE TO authenticated
  USING (public.pode_gerir_utilizador(profiles.id))
  WITH CHECK (public.pode_gerir_utilizador(profiles.id));

DROP POLICY IF EXISTS profiles_delete_manager ON public.profiles;
CREATE POLICY profiles_delete_manager ON public.profiles
  FOR DELETE TO authenticated
  USING (public.is_owner() AND NOT public.telefone_e_dono(profiles.phone));

DROP POLICY IF EXISTS user_roles_select ON public.user_roles;
CREATE POLICY user_roles_select ON public.user_roles
  FOR SELECT TO authenticated
  USING (
    user_roles.user_id = auth.uid()
    OR public.pode_gerir_utilizador(user_roles.user_id)
  );

DROP POLICY IF EXISTS user_roles_manager_write ON public.user_roles;
CREATE POLICY user_roles_manager_write ON public.user_roles
  FOR ALL TO authenticated
  USING (public.pode_gerir_utilizador(user_roles.user_id))
  WITH CHECK (public.pode_gerir_utilizador(user_roles.user_id));

-- Categorias e configurações são globais: só o proprietário as altera.
DROP POLICY IF EXISTS categories_manager_write ON public.categories;
CREATE POLICY categories_manager_write ON public.categories
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());

DROP POLICY IF EXISTS platform_settings_manager_write ON public.platform_settings;
CREATE POLICY platform_settings_manager_write ON public.platform_settings
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());

DROP POLICY IF EXISTS products_public_read ON public.products;
CREATE POLICY products_public_read ON public.products
  FOR SELECT TO anon, authenticated
  USING (
    public.is_owner()
    OR (
      (
        products.is_active = true
        OR public.is_manager()
        OR public.is_seller()
        OR public.is_store_seller()
      )
      AND (
        auth.uid() IS NULL
        OR products.provincia_id IS NULL
        OR products.provincia_id = public.my_province()
      )
    )
  );

DROP POLICY IF EXISTS products_manager_write ON public.products;
CREATE POLICY products_manager_write ON public.products
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(products.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(products.provincia_id));

DROP POLICY IF EXISTS product_images_public_read ON public.product_images;
CREATE POLICY product_images_public_read ON public.product_images
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id
        AND (
          public.is_owner()
          OR (
            p.is_active = true
            AND (auth.uid() IS NULL OR p.provincia_id IS NULL OR p.provincia_id = public.my_province())
          )
        )
    )
  );

DROP POLICY IF EXISTS product_images_manager_write ON public.product_images;
CREATE POLICY product_images_manager_write ON public.product_images
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id AND public.can_manage_province(p.provincia_id)
    )
  );

DROP POLICY IF EXISTS seller_products_select ON public.seller_products;
CREATE POLICY seller_products_select ON public.seller_products
  FOR SELECT TO authenticated
  USING (
    seller_products.seller_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = seller_products.seller_id))
  );

DROP POLICY IF EXISTS seller_products_manager_write ON public.seller_products;
CREATE POLICY seller_products_manager_write ON public.seller_products
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_products.seller_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_products.seller_id AND public.can_manage_province(p.provincia_id)
    )
  );

-- -----------------------------------------------------------------------------
-- 9. RLS — VENDAS, ENCOMENDAS, STOCK E RELAÇÕES
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS sales_insert_seller ON public.sales;
CREATE POLICY sales_insert_seller ON public.sales
  FOR INSERT TO authenticated
  WITH CHECK (
    sales.seller_id = auth.uid()
    AND public.is_seller()
    AND (sales.provincia_id IS NULL OR sales.provincia_id = public.my_province())
  );

DROP POLICY IF EXISTS sale_items_select ON public.sale_items;
CREATE POLICY sale_items_select ON public.sale_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id
        AND (s.seller_id = auth.uid() OR public.can_see_province(s.provincia_id))
    )
  );

DROP POLICY IF EXISTS sale_events_read ON public.sale_events;
CREATE POLICY sale_events_read ON public.sale_events
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_events.sale_id
        AND (s.seller_id = auth.uid() OR public.can_see_province(s.provincia_id))
    )
  );

DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
CREATE POLICY orders_update_manager_seller ON public.orders
  FOR UPDATE TO authenticated
  USING (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
      OR (orders.customer_id = auth.uid() AND orders.status = 'pending')
    )
    AND public.can_see_province(orders.provincia_id)
  )
  WITH CHECK (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
      OR orders.customer_id = auth.uid()
    )
    AND public.can_see_province(orders.provincia_id)
  );

DROP POLICY IF EXISTS order_items_select ON public.order_items;
CREATE POLICY order_items_select ON public.order_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_items.order_id
        AND public.can_see_province(o.provincia_id)
        AND (
          o.customer_id = auth.uid()
          OR o.seller_id = auth.uid()
          OR public.is_manager()
          OR (public.is_seller() AND public.is_my_customer(o.customer_id))
        )
    )
  );

DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
CREATE POLICY order_status_history_select ON public.order_status_history
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND public.can_see_province(o.provincia_id)
        AND (
          o.customer_id = auth.uid()
          OR o.seller_id = auth.uid()
          OR public.is_manager()
        )
    )
  );

DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
CREATE POLICY order_status_history_insert ON public.order_status_history
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND public.can_manage_province(o.provincia_id)
    )
    OR (
      public.is_seller()
      AND EXISTS (
        SELECT 1 FROM public.orders o
        WHERE o.id = order_status_history.order_id AND o.seller_id = auth.uid()
      )
    )
  );

DROP POLICY IF EXISTS reservations_select ON public.reservations;
CREATE POLICY reservations_select ON public.reservations
  FOR SELECT TO authenticated
  USING (
    public.can_see_province(reservations.provincia_id)
    AND (
      reservations.customer_id = auth.uid()
      OR reservations.seller_id = auth.uid()
      OR public.is_manager()
      OR (public.is_store_seller() AND reservations.loja_id = public.minha_loja())
      OR (public.is_seller() AND public.is_my_customer(reservations.customer_id))
    )
  );

DROP POLICY IF EXISTS reservations_update ON public.reservations;
CREATE POLICY reservations_update ON public.reservations
  FOR UPDATE TO authenticated
  USING (
    public.can_see_province(reservations.provincia_id)
    AND (
      public.can_manage_province(reservations.provincia_id)
      OR (public.is_store_seller() AND reservations.loja_id = public.minha_loja())
      OR reservations.seller_id = auth.uid()
      OR (reservations.customer_id = auth.uid() AND reservations.status = 'active')
    )
  );

DROP POLICY IF EXISTS reservation_items_select ON public.reservation_items;
CREATE POLICY reservation_items_select ON public.reservation_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.reservations r
      WHERE r.id = reservation_items.reservation_id
        AND public.can_see_province(r.provincia_id)
        AND (
          r.customer_id = auth.uid()
          OR r.seller_id = auth.uid()
          OR public.is_manager()
          OR (public.is_store_seller() AND r.loja_id = public.minha_loja())
        )
    )
  );

DROP POLICY IF EXISTS seller_customers_select ON public.seller_customers;
CREATE POLICY seller_customers_select ON public.seller_customers
  FOR SELECT TO authenticated
  USING (
    seller_customers.seller_id = auth.uid()
    OR seller_customers.customer_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = seller_customers.seller_id))
  );

DROP POLICY IF EXISTS seller_customers_manager_write ON public.seller_customers;
CREATE POLICY seller_customers_manager_write ON public.seller_customers
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_customers.seller_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_customers.seller_id AND public.can_manage_province(p.provincia_id)
    )
  );

DROP POLICY IF EXISTS discount_requests_select ON public.discount_requests;
CREATE POLICY discount_requests_select ON public.discount_requests
  FOR SELECT TO authenticated
  USING (
    discount_requests.customer_id = auth.uid()
    OR discount_requests.seller_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = discount_requests.seller_id))
  );

DROP POLICY IF EXISTS discount_requests_update_manager ON public.discount_requests;
CREATE POLICY discount_requests_update_manager ON public.discount_requests
  FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = discount_requests.seller_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = discount_requests.seller_id AND public.can_manage_province(p.provincia_id)
    )
  );

-- -----------------------------------------------------------------------------
-- 10. RLS — COMUNICAÇÃO, FEED E AUDITORIA
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS conversations_select ON public.conversations;
CREATE POLICY conversations_select ON public.conversations
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(conversations.id));

DROP POLICY IF EXISTS conversations_insert ON public.conversations;
CREATE POLICY conversations_insert ON public.conversations
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() AND conversations.created_by = auth.uid());

DROP POLICY IF EXISTS conversations_update ON public.conversations;
CREATE POLICY conversations_update ON public.conversations
  FOR UPDATE TO authenticated
  USING (public.pode_gerir_conversa(conversations.id));

DROP POLICY IF EXISTS conversation_members_select ON public.conversation_members;
CREATE POLICY conversation_members_select ON public.conversation_members
  FOR SELECT TO authenticated
  USING (
    conversation_members.user_id = auth.uid()
    OR public.pode_ver_conversa(conversation_members.conversation_id)
  );

DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
CREATE POLICY conversation_members_insert ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (public.pode_gerir_conversa(conversation_members.conversation_id));

DROP POLICY IF EXISTS conversation_members_manager_write ON public.conversation_members;
CREATE POLICY conversation_members_manager_write ON public.conversation_members
  FOR ALL TO authenticated
  USING (public.pode_gerir_conversa(conversation_members.conversation_id))
  WITH CHECK (public.pode_gerir_conversa(conversation_members.conversation_id));

DROP POLICY IF EXISTS messages_select ON public.messages;
CREATE POLICY messages_select ON public.messages
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(messages.conversation_id));

DROP POLICY IF EXISTS messages_delete_sender ON public.messages;
CREATE POLICY messages_delete_sender ON public.messages
  FOR DELETE TO authenticated
  USING (
    messages.sender_id = auth.uid()
    OR public.pode_gerir_conversa(messages.conversation_id)
  );

DROP POLICY IF EXISTS message_attachments_select ON public.message_attachments;
CREATE POLICY message_attachments_select ON public.message_attachments
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.messages m
      WHERE m.id = message_attachments.message_id
        AND public.pode_ver_conversa(m.conversation_id)
    )
  );

DROP POLICY IF EXISTS groups_select ON public.groups;
CREATE POLICY groups_select ON public.groups
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(groups.conversation_id));

DROP POLICY IF EXISTS groups_manager_write ON public.groups;
CREATE POLICY groups_manager_write ON public.groups
  FOR ALL TO authenticated
  USING (public.pode_gerir_conversa(groups.conversation_id))
  WITH CHECK (public.pode_gerir_conversa(groups.conversation_id));

DROP POLICY IF EXISTS posts_select ON public.posts;
CREATE POLICY posts_select ON public.posts
  FOR SELECT TO anon, authenticated
  USING (
    public.is_owner()
    OR posts.audience = 'all'
    OR (posts.audience = 'sellers' AND public.is_seller())
    OR (posts.audience = 'customers' AND public.is_customer())
    OR (posts.audience = 'managers' AND public.is_manager())
    OR (
      posts.audience = 'group'
      AND posts.group_id IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM public.groups g
        WHERE g.id = posts.group_id AND public.pode_ver_conversa(g.conversation_id)
      )
    )
    OR (
      auth.uid() IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = posts.author_id AND p.provincia_id = public.my_province()
      )
    )
  );

DROP POLICY IF EXISTS posts_manager_write ON public.posts;
CREATE POLICY posts_manager_write ON public.posts
  FOR ALL TO authenticated
  USING (
    public.is_owner()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = posts.author_id AND p.provincia_id = public.my_province()
    )
  )
  WITH CHECK (
    public.is_owner()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = posts.author_id AND p.provincia_id = public.my_province()
    )
  );

DROP POLICY IF EXISTS post_attachments_manager_write ON public.post_attachments;
CREATE POLICY post_attachments_manager_write ON public.post_attachments
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_attachments.post_id
        AND (
          public.is_owner()
          OR EXISTS (
            SELECT 1 FROM public.profiles pr
            WHERE pr.id = p.author_id AND pr.provincia_id = public.my_province()
          )
        )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_attachments.post_id
        AND (
          public.is_owner()
          OR EXISTS (
            SELECT 1 FROM public.profiles pr
            WHERE pr.id = p.author_id AND pr.provincia_id = public.my_province()
          )
        )
    )
  );

DROP POLICY IF EXISTS post_comments_select ON public.post_comments;
CREATE POLICY post_comments_select ON public.post_comments
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_comments.post_id AND p.allow_comments = true
    )
    OR public.is_owner()
    OR (
      auth.uid() IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM public.posts p
        JOIN public.profiles pr ON pr.id = p.author_id
        WHERE p.id = post_comments.post_id AND pr.provincia_id = public.my_province()
      )
    )
  );

DROP POLICY IF EXISTS post_comments_delete ON public.post_comments;
CREATE POLICY post_comments_delete ON public.post_comments
  FOR DELETE TO authenticated
  USING (
    post_comments.author_id = auth.uid()
    OR public.is_owner()
    OR (
      public.is_manager()
      AND EXISTS (
        SELECT 1 FROM public.posts p
        JOIN public.profiles pr ON pr.id = p.author_id
        WHERE p.id = post_comments.post_id AND pr.provincia_id = public.my_province()
      )
    )
  );

DROP POLICY IF EXISTS audit_logs_manager_read ON public.audit_logs;
CREATE POLICY audit_logs_manager_read ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    public.is_owner()
    OR (
      public.is_manager()
      AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = audit_logs.user_id AND p.provincia_id = public.my_province()
      )
    )
  );

-- -----------------------------------------------------------------------------
-- 11. RLS — COMISSÕES E CONFIGURAÇÃO DE ESCALÕES
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS comissao_ciclos_leitura ON public.comissao_ciclos;
CREATE POLICY comissao_ciclos_leitura ON public.comissao_ciclos
  FOR SELECT TO authenticated
  USING (
    comissao_ciclos.seller_id = auth.uid()
    OR public.is_owner()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = comissao_ciclos.seller_id AND p.provincia_id = public.my_province()
    )
  );

DROP POLICY IF EXISTS escaloes_leitura ON public.comissao_escaloes;
CREATE POLICY escaloes_leitura ON public.comissao_escaloes
  FOR SELECT TO authenticated
  USING (
    public.is_owner()
    OR comissao_escaloes.provincia_id IS NULL
    OR (public.is_manager() AND comissao_escaloes.provincia_id = public.my_province())
  );

-- -----------------------------------------------------------------------------
-- 12. RPCs DE ADMINISTRAÇÃO DE GESTORES — só o proprietário
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.criar_gestor_provincial(
  p_gestor_id uuid,
  p_provincia_id uuid,
  p_lojas uuid[] DEFAULT '{}'::uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_alvo public.profiles%ROWTYPE;
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo administra gestores provinciais.'
      USING ERRCODE = '42501';
  END IF;
  IF p_provincia_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.provincias WHERE id = p_provincia_id) THEN
    RAISE EXCEPTION 'Província inválida.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_alvo FROM public.profiles WHERE id = p_gestor_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Utilizador não encontrado.' USING ERRCODE = 'P0002';
  END IF;
  IF public.telefone_e_dono(v_alvo.phone) THEN
    RAISE EXCEPTION 'O Gestor Máximo não pode ser transformado em gestor provincial.'
      USING ERRCODE = '42501';
  END IF;
  IF v_alvo.role <> 'manager'::public.user_role THEN
    RAISE EXCEPTION 'O utilizador já tem outro perfil. Use a promoção de perfil.' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (SELECT 1 FROM unnest(p_lojas) l WHERE NOT EXISTS (
    SELECT 1 FROM public.lojas lo WHERE lo.id = l AND lo.provincia_id = p_provincia_id
  )) THEN
    RAISE EXCEPTION 'Uma das lojas não pertence à província indicada.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.profiles
     SET role = 'manager'::public.user_role,
         provincia_id = p_provincia_id,
         is_national_admin = false,
         is_active = true,
         loja_id = COALESCE(p_lojas[1], public.loja_da_provincia(p_provincia_id))
   WHERE id = p_gestor_id;

  INSERT INTO public.gestor_permissoes (gestor_id, provincia_id, lojas, criado_por, atualizado_por)
  VALUES (p_gestor_id, p_provincia_id, COALESCE(p_lojas, '{}'::uuid[]), auth.uid(), auth.uid())
  ON CONFLICT (gestor_id) DO UPDATE SET
    provincia_id = EXCLUDED.provincia_id,
    lojas = EXCLUDED.lojas,
    atualizado_por = auth.uid(),
    atualizado_em = now();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'criar_gestor_provincial', 'gestor', p_gestor_id,
          jsonb_build_object('provincia_id', p_provincia_id, 'lojas', p_lojas));
END;
$$;

CREATE OR REPLACE FUNCTION public.alterar_gestor_provincial(
  p_gestor_id uuid,
  p_provincia_id uuid,
  p_lojas uuid[] DEFAULT '{}'::uuid[],
  p_permissoes jsonb DEFAULT '{}'::jsonb,
  p_activo boolean DEFAULT true
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_alvo public.profiles%ROWTYPE;
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo administra gestores provinciais.'
      USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_alvo FROM public.profiles WHERE id = p_gestor_id;
  IF NOT FOUND OR public.telefone_e_dono(v_alvo.phone) OR v_alvo.role <> 'manager'::public.user_role THEN
    RAISE EXCEPTION 'Gestor provincial não encontrado.' USING ERRCODE = 'P0002';
  END IF;
  IF p_provincia_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.provincias WHERE id = p_provincia_id) THEN
    RAISE EXCEPTION 'Província inválida.' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_lojas) l WHERE NOT EXISTS (
    SELECT 1 FROM public.lojas lo WHERE lo.id = l AND lo.provincia_id = p_provincia_id
  )) THEN
    RAISE EXCEPTION 'Uma das lojas não pertence à província indicada.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.profiles
     SET provincia_id = p_provincia_id,
         is_active = p_activo,
         is_national_admin = false,
         loja_id = COALESCE(p_lojas[1], public.loja_da_provincia(p_provincia_id))
   WHERE id = p_gestor_id;

  INSERT INTO public.gestor_permissoes (gestor_id, provincia_id, lojas, permissoes, criado_por, atualizado_por)
  VALUES (p_gestor_id, p_provincia_id, COALESCE(p_lojas, '{}'::uuid[]), COALESCE(p_permissoes, '{}'::jsonb), auth.uid(), auth.uid())
  ON CONFLICT (gestor_id) DO UPDATE SET
    provincia_id = EXCLUDED.provincia_id,
    lojas = EXCLUDED.lojas,
    permissoes = EXCLUDED.permissoes,
    atualizado_por = auth.uid(),
    atualizado_em = now();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'alterar_gestor_provincial', 'gestor', p_gestor_id,
          jsonb_build_object('provincia_id', v_alvo.provincia_id, 'is_active', v_alvo.is_active),
          jsonb_build_object('provincia_id', p_provincia_id, 'lojas', p_lojas, 'permissoes', p_permissoes, 'is_active', p_activo));
END;
$$;

CREATE OR REPLACE FUNCTION public.revogar_gestor_provincial(p_gestor_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_alvo public.profiles%ROWTYPE;
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo administra gestores provinciais.'
      USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_alvo FROM public.profiles WHERE id = p_gestor_id;
  IF NOT FOUND OR public.telefone_e_dono(v_alvo.phone) OR v_alvo.role <> 'manager'::public.user_role THEN
    RAISE EXCEPTION 'Gestor provincial não encontrado.' USING ERRCODE = 'P0002';
  END IF;

  -- Revogar não apaga pessoas nem histórico: bloqueia o acesso e retira as
  -- permissões. O perfil e as lojas associadas ficam intactos.
  UPDATE public.profiles
     SET is_active = false, is_national_admin = false, loja_id = NULL
   WHERE id = p_gestor_id;

  UPDATE public.gestor_permissoes
     SET lojas = '{}'::uuid[], permissoes = '{}'::jsonb,
         atualizado_por = auth.uid(), atualizado_em = now()
   WHERE gestor_id = p_gestor_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'revogar_gestor_provincial', 'gestor', p_gestor_id,
          jsonb_build_object('is_active', v_alvo.is_active),
          jsonb_build_object('is_active', false, 'revogado', true));
END;
$$;

CREATE OR REPLACE FUNCTION public.historico_gestor_provincial(p_gestor_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo consulta o histórico dos gestores.'
      USING ERRCODE = '42501';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', a.id, 'action', a.action, 'entity', a.entity,
      'old_data', a.old_data, 'new_data', a.new_data, 'created_at', a.created_at
    ) ORDER BY a.created_at DESC)
    FROM public.audit_logs a
    WHERE a.entity = 'gestor' AND a.entity_id = p_gestor_id
  ), '[]'::jsonb);
END;
$$;

GRANT EXECUTE ON FUNCTION public.telefone_e_dono(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_owner() TO authenticated;
GRANT EXECUTE ON FUNCTION public.gestor_pode_loja(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_ver_utilizador(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_gerir_utilizador(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_ver_conversa(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_gerir_conversa(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.criar_gestor_provincial(uuid, uuid, uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.alterar_gestor_provincial(uuid, uuid, uuid[], jsonb, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revogar_gestor_provincial(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.historico_gestor_provincial(uuid) TO authenticated;

-- Fim da 0047.
