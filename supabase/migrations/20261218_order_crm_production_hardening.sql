-- ═══════════════════════════════════════════════════════════════════════════
-- HoneyBee Learning — Forward-Only Order CRM Production Hardening Migration
-- Target: Supabase PostgreSQL (https://hoxeqhzremcmgwcdatdf.supabase.co)
-- Fixes:
--   1. Revoke authenticated & anon EXECUTE from internal reconcile_crm_order_state.
--   2. Deterministic, pre-validated status constraint management.
--   3. Auditable unrecovered_points & requested_points_delta on bee_points_transactions.
--   4. Deterministic pagination tie-breaker (o.id DESC) in get_crm_orders_page & get_crm_orders.
--   5. Index hygiene: add idx_customer_orders_status & composite pagination index;
--      drop redundant/superseded indexes.
-- ═══════════════════════════════════════════════════════════════════════════

-- 1. Deterministic, pre-validated status constraint on customer_orders
DO $$
DECLARE
  v_bad_statuses TEXT;
  v_status_attnum SMALLINT;
  v_con RECORD;
  v_expected_def TEXT := 'CHECK ((status = ANY (ARRAY[''pending''::text, ''confirmed''::text, ''in_progress''::text, ''ready_to_ship''::text, ''dispatched''::text, ''shipped''::text, ''delivered''::text, ''cancelled''::text, ''returned''::text])))';
  v_has_exact BOOLEAN := false;
BEGIN
  SELECT string_agg(DISTINCT coalesce(status, '<NULL>'), ', ' ORDER BY coalesce(status, '<NULL>'))
  INTO v_bad_statuses
  FROM public.customer_orders
  WHERE status IS NULL
     OR status NOT IN (
       'pending', 'confirmed', 'in_progress', 'ready_to_ship',
       'dispatched', 'shipped', 'delivered', 'cancelled', 'returned'
     );

  IF v_bad_statuses IS NOT NULL THEN
    RAISE EXCEPTION 'Cannot enforce customer_orders_status_check: unsupported status values exist: %', v_bad_statuses;
  END IF;

  SELECT attnum INTO v_status_attnum
  FROM pg_attribute
  WHERE attrelid = 'public.customer_orders'::regclass
    AND attname = 'status'
    AND NOT attisdropped;

  FOR v_con IN
    SELECT oid, conname, pg_get_constraintdef(oid) AS condef
    FROM pg_constraint
    WHERE conrelid = 'public.customer_orders'::regclass
      AND contype = 'c'
      AND conkey = ARRAY[v_status_attnum]
  LOOP
    IF v_con.conname = 'customer_orders_status_check' AND v_con.condef = v_expected_def THEN
      v_has_exact := true;
    ELSE
      EXECUTE format('ALTER TABLE public.customer_orders DROP CONSTRAINT %I', v_con.conname);
    END IF;
  END LOOP;

  IF NOT v_has_exact THEN
    ALTER TABLE public.customer_orders
      ADD CONSTRAINT customer_orders_status_check
      CHECK (status IN (
        'pending', 'confirmed', 'in_progress', 'ready_to_ship',
        'dispatched', 'shipped', 'delivered', 'cancelled', 'returned'
      ));
  END IF;
END $$;

-- 2. Add structured reversal audit columns on bee_points_transactions
ALTER TABLE public.bee_points_transactions
  ADD COLUMN IF NOT EXISTS requested_points_delta INTEGER,
  ADD COLUMN IF NOT EXISTS unrecovered_points INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS order_id UUID;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.bee_points_transactions'::regclass
      AND conname = 'chk_bp_tx_unrecovered_nonneg'
  ) THEN
    ALTER TABLE public.bee_points_transactions
      ADD CONSTRAINT chk_bp_tx_unrecovered_nonneg CHECK (unrecovered_points >= 0);
  END IF;
END $$;

-- 3. Index hygiene (unique names in public schema, remove redundant/superseded indexes)
CREATE INDEX IF NOT EXISTS idx_customer_orders_status ON public.customer_orders (status);
CREATE INDEX IF NOT EXISTS idx_customer_orders_ordered_created_id ON public.customer_orders (ordered_at DESC, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_bp_tx_order_ref ON public.bee_points_transactions (order_ref);
CREATE INDEX IF NOT EXISTS idx_bp_tx_order_id ON public.bee_points_transactions (order_id);

DROP INDEX IF EXISTS public.idx_orders_ordered_created;
DROP INDEX IF EXISTS public.idx_hbl_order_shipping_order_id;

-- 4. Update reconcile_crm_order_state with structured unrecovered_points audit & internal-only guard
CREATE OR REPLACE FUNCTION public.reconcile_crm_order_state(
  p_order_id UUID,
  p_new_customer_id UUID,
  p_new_status TEXT,
  p_new_order_amount NUMERIC,
  p_new_points_target INTEGER,
  p_order_ref TEXT,
  p_product_category TEXT,
  p_traffic_source TEXT,
  p_reason TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ord public.customer_orders%ROWTYPE;
  v_old_counted_cust UUID;
  v_old_counted_amt NUMERIC(10,2);
  v_target_counted_cust UUID;
  v_target_counted_amt NUMERIC(10,2);

  v_old_credited_cust UUID;
  v_old_credited_pts INTEGER;
  v_target_credited_cust UUID;
  v_target_credited_pts INTEGER;

  v_lock_ids UUID[];
  v_lock_id UUID;
  v_old_cust public.bee_points_customers%ROWTYPE;
  v_cust public.bee_points_customers%ROWTYPE;

  v_amt NUMERIC(10,2) := greatest(0, coalesce(p_new_order_amount, 0));
  v_pts INTEGER := greatest(0, coalesce(p_new_points_target, 0));
  v_eligible BOOLEAN := public.is_crm_order_points_eligible(p_new_status);
  v_reason TEXT := coalesce(nullif(trim(coalesce(p_reason, '')), ''), 'Order CRM update');

  v_rev_delta INTEGER;
  v_unrecovered INTEGER;
  v_diff INTEGER;
  v_applied INTEGER;
BEGIN
  IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin') AND NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT * INTO v_ord
  FROM public.customer_orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found';
  END IF;

  v_old_counted_cust := v_ord.counted_customer_id;
  v_old_counted_amt := coalesce(v_ord.counted_order_amount, 0);
  v_old_credited_cust := v_ord.credited_customer_id;
  v_old_credited_pts := coalesce(v_ord.credited_points, 0);

  IF p_new_customer_id IS NOT NULL AND coalesce(p_new_status, '') <> 'cancelled' THEN
    v_target_counted_cust := p_new_customer_id;
    v_target_counted_amt := v_amt;
  ELSE
    v_target_counted_cust := NULL;
    v_target_counted_amt := 0;
  END IF;

  IF p_new_customer_id IS NOT NULL AND v_eligible AND v_pts > 0 THEN
    v_target_credited_cust := p_new_customer_id;
    v_target_credited_pts := v_pts;
  ELSE
    v_target_credited_cust := NULL;
    v_target_credited_pts := 0;
  END IF;

  -- Lock all involved customer rows in deterministic UUID order to prevent deadlocks
  SELECT coalesce(array_agg(DISTINCT x ORDER BY x), ARRAY[]::UUID[])
  INTO v_lock_ids
  FROM unnest(ARRAY[v_old_counted_cust, v_target_counted_cust, v_old_credited_cust, v_target_credited_cust]) AS x
  WHERE x IS NOT NULL;

  FOREACH v_lock_id IN ARRAY v_lock_ids
  LOOP
    PERFORM 1 FROM public.bee_points_customers WHERE id = v_lock_id FOR UPDATE;
  END LOOP;

  -- A. Reconcile customer order count & spend aggregates
  IF v_old_counted_cust IS NOT DISTINCT FROM v_target_counted_cust THEN
    IF v_target_counted_cust IS NOT NULL AND v_target_counted_amt <> v_old_counted_amt THEN
      UPDATE public.bee_points_customers
      SET
        total_spent = greatest(0, total_spent + (v_target_counted_amt - v_old_counted_amt)),
        updated_at = now()
      WHERE id = v_target_counted_cust;
    END IF;
  ELSE
    IF v_old_counted_cust IS NOT NULL THEN
      UPDATE public.bee_points_customers
      SET
        total_orders = greatest(0, total_orders - 1),
        total_spent = greatest(0, total_spent - v_old_counted_amt),
        updated_at = now()
      WHERE id = v_old_counted_cust;
    END IF;

    IF v_target_counted_cust IS NOT NULL THEN
      UPDATE public.bee_points_customers
      SET
        total_orders = total_orders + 1,
        total_spent = total_spent + v_target_counted_amt,
        updated_at = now()
      WHERE id = v_target_counted_cust;
    END IF;
  END IF;

  -- B. Reconcile Bee Points balance & transaction ledger (preserving original earn & recording unrecovered shortfall)
  IF v_old_credited_cust IS NULL AND v_target_credited_cust IS NULL THEN
    NULL;
  ELSIF v_old_credited_cust IS NOT NULL AND (v_target_credited_cust IS NULL OR v_old_credited_cust <> v_target_credited_cust) THEN
    IF v_old_credited_pts > 0 THEN
      SELECT * INTO v_old_cust FROM public.bee_points_customers WHERE id = v_old_credited_cust;
      IF FOUND THEN
        v_rev_delta := -least(v_old_cust.points, v_old_credited_pts);
        v_unrecovered := greatest(0, v_old_credited_pts - abs(v_rev_delta));

        UPDATE public.bee_points_customers
        SET
          points = greatest(0, points + v_rev_delta),
          updated_at = now()
        WHERE id = v_old_cust.id;

        INSERT INTO public.bee_points_transactions (
          customer_id, tx_type, points_delta, requested_points_delta, unrecovered_points,
          order_amount, order_ref, order_id, product_category, traffic_source, notes
        )
        VALUES (
          v_old_cust.id, 'reversal', v_rev_delta, -v_old_credited_pts, v_unrecovered,
          v_old_counted_amt, p_order_ref, p_order_id,
          nullif(p_product_category, ''), nullif(p_traffic_source, ''),
          v_reason || CASE
            WHEN v_unrecovered > 0
              THEN ' — reversed ' || abs(v_rev_delta) || ' of ' || v_old_credited_pts || ' pts (' || v_unrecovered || ' pts already redeemed / unrecovered)'
            ELSE ''
          END
        );
      END IF;
    END IF;

    IF v_target_credited_cust IS NOT NULL AND v_target_credited_pts > 0 THEN
      UPDATE public.bee_points_customers
      SET
        points = points + v_target_credited_pts,
        updated_at = now()
      WHERE id = v_target_credited_cust;

      INSERT INTO public.bee_points_transactions (
        customer_id, tx_type, points_delta, requested_points_delta, unrecovered_points,
        order_amount, order_ref, order_id, product_category, traffic_source, notes
      )
      VALUES (
        v_target_credited_cust, 'earn', v_target_credited_pts, v_target_credited_pts, 0,
        v_amt, p_order_ref, p_order_id,
        nullif(p_product_category, ''), nullif(p_traffic_source, ''),
        v_reason
      );
    END IF;
  ELSIF v_old_credited_cust IS NULL AND v_target_credited_cust IS NOT NULL THEN
    IF v_target_credited_pts > 0 THEN
      UPDATE public.bee_points_customers
      SET
        points = points + v_target_credited_pts,
        updated_at = now()
      WHERE id = v_target_credited_cust;

      INSERT INTO public.bee_points_transactions (
        customer_id, tx_type, points_delta, requested_points_delta, unrecovered_points,
        order_amount, order_ref, order_id, product_category, traffic_source, notes
      )
      VALUES (
        v_target_credited_cust, 'earn', v_target_credited_pts, v_target_credited_pts, 0,
        v_amt, p_order_ref, p_order_id,
        nullif(p_product_category, ''), nullif(p_traffic_source, ''),
        v_reason
      );
    END IF;
  ELSE
    v_diff := v_target_credited_pts - v_old_credited_pts;
    IF v_diff <> 0 THEN
      SELECT * INTO v_cust FROM public.bee_points_customers WHERE id = v_target_credited_cust;
      IF FOUND THEN
        IF v_diff > 0 THEN
          v_applied := v_diff;
          v_unrecovered := 0;
        ELSE
          v_applied := -least(v_cust.points, abs(v_diff));
          v_unrecovered := greatest(0, abs(v_diff) - abs(v_applied));
        END IF;

        UPDATE public.bee_points_customers
        SET
          points = greatest(0, points + v_applied),
          updated_at = now()
        WHERE id = v_cust.id;

        INSERT INTO public.bee_points_transactions (
          customer_id, tx_type, points_delta, requested_points_delta, unrecovered_points,
          order_amount, order_ref, order_id, product_category, traffic_source, notes
        )
        VALUES (
          v_cust.id, 'adjust', v_applied, v_diff, v_unrecovered,
          0, p_order_ref, p_order_id,
          nullif(p_product_category, ''), nullif(p_traffic_source, ''),
          CASE
            WHEN v_diff > 0 THEN 'Order points increased (' || v_old_credited_pts || ' → ' || v_target_credited_pts || ')'
            WHEN v_unrecovered > 0 THEN 'Order points decreased (' || v_old_credited_pts || ' → ' || v_target_credited_pts || ') — reversed ' || abs(v_applied) || ' of ' || abs(v_diff) || ' pts (' || v_unrecovered || ' pts already redeemed / unrecovered)'
            ELSE 'Order points decreased (' || v_old_credited_pts || ' → ' || v_target_credited_pts || ')'
          END
        );
      END IF;
    END IF;
  END IF;

  UPDATE public.customer_orders
  SET
    counted_customer_id = v_target_counted_cust,
    counted_order_amount = v_target_counted_amt,
    credited_customer_id = v_target_credited_cust,
    credited_points = v_target_credited_pts,
    points_credited = (v_target_credited_cust IS NOT NULL AND v_target_credited_pts > 0)
  WHERE id = p_order_id;
END;
$$;

-- 5. Update get_crm_orders_page with deterministic tie-breaker (o.id DESC)
CREATE OR REPLACE FUNCTION public.get_crm_orders_page(
  p_search TEXT DEFAULT '',
  p_date_from DATE DEFAULT NULL,
  p_date_to DATE DEFAULT NULL,
  p_status TEXT DEFAULT 'all',
  p_book_type TEXT DEFAULT 'all',
  p_source TEXT DEFAULT 'all',
  p_courier TEXT DEFAULT 'all',
  p_limit INTEGER DEFAULT 15,
  p_offset INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_q TEXT := lower(trim(coalesce(p_search, '')));
  v_limit INTEGER := least(500, greatest(1, coalesce(p_limit, 15)));
  v_offset INTEGER := greatest(0, coalesce(p_offset, 0));
  v_total BIGINT;
  v_rows JSONB;
  v_couriers JSONB;
  v_summary JSONB;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT jsonb_build_object(
    'total_orders', count(*),
    'active_orders', count(*) FILTER (WHERE o.status <> 'cancelled'),
    'cancelled_orders', count(*) FILTER (WHERE o.status = 'cancelled'),
    'total_revenue', coalesce(sum(o.order_amount) FILTER (WHERE o.status <> 'cancelled'), 0),
    'total_profit', coalesce(sum(o.net_profit) FILTER (WHERE o.status <> 'cancelled'), 0),
    'awaiting_shipment', count(*) FILTER (
      WHERE o.status NOT IN ('cancelled', 'delivered', 'returned')
        AND coalesce(s.shipping_status, 'Not Shipped') IN ('Not Shipped', 'Ready to Ship')
    )
  ) INTO v_summary
  FROM public.customer_orders o
  LEFT JOIN public.hbl_order_shipping s ON s.order_id = o.id;

  SELECT coalesce(jsonb_agg(c ORDER BY c), '[]'::jsonb) INTO v_couriers
  FROM (
    SELECT DISTINCT trim(courier_company) AS c
    FROM public.hbl_order_shipping
    WHERE nullif(trim(coalesce(courier_company, '')), '') IS NOT NULL
  ) sub;

  SELECT count(*) INTO v_total
  FROM public.customer_orders o
  LEFT JOIN public.hbl_order_shipping s ON s.order_id = o.id
  WHERE (p_date_from IS NULL OR (coalesce(o.ordered_at, o.created_at) AT TIME ZONE 'Asia/Kolkata')::date >= p_date_from)
    AND (p_date_to IS NULL OR (coalesce(o.ordered_at, o.created_at) AT TIME ZONE 'Asia/Kolkata')::date <= p_date_to)
    AND (p_status = 'all' OR o.status = p_status)
    AND (
      p_book_type = 'all'
      OR coalesce(o.book_type, o.product_category, '') = p_book_type
      OR EXISTS (
        SELECT 1 FROM public.hbl_order_items i
        WHERE i.order_id = o.id AND i.book_type = p_book_type
      )
    )
    AND (p_source = 'all' OR coalesce(nullif(o.traffic_source, ''), 'Direct') = p_source)
    AND (
      p_courier = 'all'
      OR (p_courier = '__none__' AND nullif(trim(coalesce(s.courier_company, '')), '') IS NULL)
      OR (p_courier <> '__none__' AND trim(coalesce(s.courier_company, '')) = p_courier)
    )
    AND (
      v_q = ''
      OR lower(coalesce(o.order_ref, '')) LIKE '%' || v_q || '%'
      OR lower(coalesce(o.customer_name, '')) LIKE '%' || v_q || '%'
      OR lower(coalesce(o.customer_mobile, '')) LIKE '%' || v_q || '%'
      OR lower(coalesce(o.child_name, '')) LIKE '%' || v_q || '%'
      OR lower(coalesce(o.product_name, '')) LIKE '%' || v_q || '%'
      OR lower(coalesce(s.tracking_number, '')) LIKE '%' || v_q || '%'
      OR EXISTS (
        SELECT 1 FROM public.hbl_order_items i
        WHERE i.order_id = o.id
          AND (
            lower(coalesce(i.child_name, '')) LIKE '%' || v_q || '%'
            OR lower(coalesce(i.product_name, '')) LIKE '%' || v_q || '%'
          )
      )
    );

  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.ordered_at DESC, t.created_at DESC, t.id DESC), '[]'::jsonb) INTO v_rows
  FROM (
    SELECT
      o.*,
      coalesce((
        SELECT jsonb_agg(row_to_json(i) ORDER BY i.created_at ASC, i.id ASC)
        FROM public.hbl_order_items i
        WHERE i.order_id = o.id
      ), '[]'::jsonb) AS items,
      row_to_json(s) AS shipping,
      coalesce((
        SELECT jsonb_agg(row_to_json(h) ORDER BY h.changed_at DESC, h.id DESC)
        FROM public.hbl_order_status_history h
        WHERE h.order_id = o.id
      ), '[]'::jsonb) AS status_history,
      (
        SELECT row_to_json(r)
        FROM public.customer_reviews r
        WHERE r.order_id = o.id
        ORDER BY r.created_at DESC
        LIMIT 1
      ) AS review
    FROM public.customer_orders o
    LEFT JOIN public.hbl_order_shipping s ON s.order_id = o.id
    WHERE (p_date_from IS NULL OR (coalesce(o.ordered_at, o.created_at) AT TIME ZONE 'Asia/Kolkata')::date >= p_date_from)
      AND (p_date_to IS NULL OR (coalesce(o.ordered_at, o.created_at) AT TIME ZONE 'Asia/Kolkata')::date <= p_date_to)
      AND (p_status = 'all' OR o.status = p_status)
      AND (
        p_book_type = 'all'
        OR coalesce(o.book_type, o.product_category, '') = p_book_type
        OR EXISTS (
          SELECT 1 FROM public.hbl_order_items i
          WHERE i.order_id = o.id AND i.book_type = p_book_type
        )
      )
      AND (p_source = 'all' OR coalesce(nullif(o.traffic_source, ''), 'Direct') = p_source)
      AND (
        p_courier = 'all'
        OR (p_courier = '__none__' AND nullif(trim(coalesce(s.courier_company, '')), '') IS NULL)
        OR (p_courier <> '__none__' AND trim(coalesce(s.courier_company, '')) = p_courier)
      )
      AND (
        v_q = ''
        OR lower(coalesce(o.order_ref, '')) LIKE '%' || v_q || '%'
        OR lower(coalesce(o.customer_name, '')) LIKE '%' || v_q || '%'
        OR lower(coalesce(o.customer_mobile, '')) LIKE '%' || v_q || '%'
        OR lower(coalesce(o.child_name, '')) LIKE '%' || v_q || '%'
        OR lower(coalesce(o.product_name, '')) LIKE '%' || v_q || '%'
        OR lower(coalesce(s.tracking_number, '')) LIKE '%' || v_q || '%'
        OR EXISTS (
          SELECT 1 FROM public.hbl_order_items i
          WHERE i.order_id = o.id
            AND (
              lower(coalesce(i.child_name, '')) LIKE '%' || v_q || '%'
              OR lower(coalesce(i.product_name, '')) LIKE '%' || v_q || '%'
            )
        )
      )
    ORDER BY o.ordered_at DESC, o.created_at DESC, o.id DESC
    LIMIT v_limit
    OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'total', v_total,
    'rows', v_rows,
    'couriers', v_couriers,
    'summary', v_summary
  );
END;
$$;

-- 6. Update legacy get_crm_orders ordering with deterministic tie-breaker too
CREATE OR REPLACE FUNCTION public.get_crm_orders()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rows JSONB;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.ordered_at DESC, t.created_at DESC, t.id DESC), '[]'::jsonb)
  INTO v_rows
  FROM (
    SELECT
      o.*,
      coalesce((
        SELECT jsonb_agg(row_to_json(i) ORDER BY i.created_at ASC, i.id ASC)
        FROM public.hbl_order_items i
        WHERE i.order_id = o.id
      ), '[]'::jsonb) AS items,
      (
        SELECT row_to_json(s)
        FROM public.hbl_order_shipping s
        WHERE s.order_id = o.id
        LIMIT 1
      ) AS shipping,
      coalesce((
        SELECT jsonb_agg(row_to_json(h) ORDER BY h.changed_at DESC, h.id DESC)
        FROM public.hbl_order_status_history h
        WHERE h.order_id = o.id
      ), '[]'::jsonb) AS status_history,
      (
        SELECT row_to_json(r)
        FROM public.customer_reviews r
        WHERE r.order_id = o.id
        ORDER BY r.created_at DESC
        LIMIT 1
      ) AS review
    FROM public.customer_orders o
    ORDER BY o.ordered_at DESC, o.created_at DESC, o.id DESC
    LIMIT 1000
  ) t;

  RETURN v_rows;
END;
$$;

-- 7. CRITICAL: Revoke authenticated & anon EXECUTE from internal reconcile_crm_order_state
REVOKE ALL ON FUNCTION public.reconcile_crm_order_state(UUID, UUID, TEXT, NUMERIC, INTEGER, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_crm_order_state(UUID, UUID, TEXT, NUMERIC, INTEGER, TEXT, TEXT, TEXT, TEXT) TO service_role;

-- Re-assert intended permissions on all public-facing Admin CRM RPCs
REVOKE ALL ON FUNCTION public.get_crm_orders_page(TEXT, DATE, DATE, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_crm_orders_page(TEXT, DATE, DATE, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_crm_orders() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_crm_orders() TO authenticated, service_role;
