-- ═══════════════════════════════════════════════════════════════════════════
-- HoneyBee Learning — Forward-Only Order CRM Reconciliation & Scaling Migration
-- Target: Supabase PostgreSQL (https://hoxeqhzremcmgwcdatdf.supabase.co)
-- Fixes:
--   1. Atomic Bee Points reconciliation (completion, cancellation, reactivation,
--      post-credit points increase/decrease, customer reassignment, order deletion).
--   2. Concurrency protection with FOR UPDATE locking in deterministic UUID order.
--   3. Removes 1,000-order cap via server-side paginated listing & DB-side analytics.
--   4. Preserves all existing data, constraints, RLS, and Bee Points workflows.
-- ═══════════════════════════════════════════════════════════════════════════

-- 1. Add authoritative reconciliation state columns to customer_orders
ALTER TABLE public.customer_orders
  ADD COLUMN IF NOT EXISTS credited_points INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS credited_customer_id UUID REFERENCES public.bee_points_customers(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS counted_order_amount NUMERIC(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS counted_customer_id UUID REFERENCES public.bee_points_customers(id) ON DELETE SET NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.customer_orders'::regclass AND conname = 'chk_orders_nonneg_reconcile'
  ) THEN
    ALTER TABLE public.customer_orders
      ADD CONSTRAINT chk_orders_nonneg_reconcile CHECK (
        credited_points >= 0
        AND counted_order_amount >= 0
      );
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_orders_ordered_created ON public.customer_orders (ordered_at DESC, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_credited_cust ON public.customer_orders (credited_customer_id);
CREATE INDEX IF NOT EXISTS idx_orders_counted_cust ON public.customer_orders (counted_customer_id);

-- Backfill reconciliation state cleanly for all existing orders without double-counting
UPDATE public.customer_orders
SET
  counted_customer_id = CASE WHEN status <> 'cancelled' THEN customer_id ELSE NULL END,
  counted_order_amount = CASE WHEN status <> 'cancelled' AND customer_id IS NOT NULL THEN coalesce(order_amount, 0) ELSE 0 END,
  credited_customer_id = CASE WHEN coalesce(points_credited, false) AND coalesce(points_earned, 0) > 0 THEN customer_id ELSE NULL END,
  credited_points = CASE WHEN coalesce(points_credited, false) AND coalesce(points_earned, 0) > 0 AND customer_id IS NOT NULL THEN coalesce(points_earned, 0) ELSE 0 END
WHERE counted_customer_id IS NULL
  AND credited_customer_id IS NULL
  AND (customer_id IS NOT NULL OR coalesce(points_credited, false));

-- 2. Authoritative Bee Points Eligibility Helper
CREATE OR REPLACE FUNCTION public.is_crm_order_points_eligible(p_status TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT coalesce(p_status, '') IN (
    'confirmed',
    'in_progress',
    'ready_to_ship',
    'dispatched',
    'shipped',
    'delivered'
  );
$$;

-- 3. Atomic Customer Aggregate & Bee Points Reconciliation Helper
--    Must be called while holding FOR UPDATE lock on the customer_orders row.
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
  v_new_cust public.bee_points_customers%ROWTYPE;
  v_cust public.bee_points_customers%ROWTYPE;

  v_amt NUMERIC(10,2) := greatest(0, coalesce(p_new_order_amount, 0));
  v_pts INTEGER := greatest(0, coalesce(p_new_points_target, 0));
  v_eligible BOOLEAN := public.is_crm_order_points_eligible(p_new_status);
  v_reason TEXT := coalesce(nullif(trim(coalesce(p_reason, '')), ''), 'Order CRM update');

  v_rev_delta INTEGER;
  v_diff INTEGER;
  v_applied INTEGER;
BEGIN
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

  -- B. Reconcile Bee Points balance & transaction ledger
  IF v_old_credited_cust IS NULL AND v_target_credited_cust IS NULL THEN
    NULL;
  ELSIF v_old_credited_cust IS NOT NULL AND (v_target_credited_cust IS NULL OR v_old_credited_cust <> v_target_credited_cust) THEN
    -- Reverse previously credited points from old customer (only once)
    IF v_old_credited_pts > 0 THEN
      SELECT * INTO v_old_cust FROM public.bee_points_customers WHERE id = v_old_credited_cust;
      IF FOUND THEN
        v_rev_delta := -least(v_old_cust.points, v_old_credited_pts);
        UPDATE public.bee_points_customers
        SET
          points = greatest(0, points + v_rev_delta),
          updated_at = now()
        WHERE id = v_old_cust.id;

        INSERT INTO public.bee_points_transactions (
          customer_id, tx_type, points_delta, order_amount, order_ref,
          product_category, traffic_source, notes
        )
        VALUES (
          v_old_cust.id, 'reversal', v_rev_delta, v_old_counted_amt, p_order_ref,
          nullif(p_product_category, ''), nullif(p_traffic_source, ''),
          v_reason || CASE WHEN abs(v_rev_delta) < v_old_credited_pts THEN ' (clamped to available balance)' ELSE '' END
        );
      END IF;
    END IF;

    -- Credit new customer if eligible
    IF v_target_credited_cust IS NOT NULL AND v_target_credited_pts > 0 THEN
      UPDATE public.bee_points_customers
      SET
        points = points + v_target_credited_pts,
        updated_at = now()
      WHERE id = v_target_credited_cust;

      INSERT INTO public.bee_points_transactions (
        customer_id, tx_type, points_delta, order_amount, order_ref,
        product_category, traffic_source, notes
      )
      VALUES (
        v_target_credited_cust, 'earn', v_target_credited_pts, v_amt, p_order_ref,
        nullif(p_product_category, ''), nullif(p_traffic_source, ''),
        v_reason
      );
    END IF;
  ELSIF v_old_credited_cust IS NULL AND v_target_credited_cust IS NOT NULL THEN
    -- First-time credit or reactivation credit
    IF v_target_credited_pts > 0 THEN
      UPDATE public.bee_points_customers
      SET
        points = points + v_target_credited_pts,
        updated_at = now()
      WHERE id = v_target_credited_cust;

      INSERT INTO public.bee_points_transactions (
        customer_id, tx_type, points_delta, order_amount, order_ref,
        product_category, traffic_source, notes
      )
      VALUES (
        v_target_credited_cust, 'earn', v_target_credited_pts, v_amt, p_order_ref,
        nullif(p_product_category, ''), nullif(p_traffic_source, ''),
        v_reason
      );
    END IF;
  ELSE
    -- Same customer, both credited: apply only the delta if points changed
    v_diff := v_target_credited_pts - v_old_credited_pts;
    IF v_diff <> 0 THEN
      SELECT * INTO v_cust FROM public.bee_points_customers WHERE id = v_target_credited_cust;
      IF FOUND THEN
        IF v_diff > 0 THEN
          v_applied := v_diff;
        ELSE
          v_applied := -least(v_cust.points, abs(v_diff));
        END IF;

        UPDATE public.bee_points_customers
        SET
          points = greatest(0, points + v_applied),
          updated_at = now()
        WHERE id = v_cust.id;

        INSERT INTO public.bee_points_transactions (
          customer_id, tx_type, points_delta, order_amount, order_ref,
          product_category, traffic_source, notes
        )
        VALUES (
          v_cust.id, 'adjust', v_applied, 0, p_order_ref,
          nullif(p_product_category, ''), nullif(p_traffic_source, ''),
          CASE
            WHEN v_diff > 0 THEN 'Order points increased (' || v_old_credited_pts || ' → ' || v_target_credited_pts || ')'
            ELSE 'Order points decreased (' || v_old_credited_pts || ' → ' || v_target_credited_pts || ')'
          END
        );
      END IF;
    END IF;
  END IF;

  -- Persist authoritative reconciliation snapshot on the order row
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

-- 4. Keep record_bee_points_transaction populated with reconciliation snapshot fields
CREATE OR REPLACE FUNCTION public.record_bee_points_transaction(
  p_customer_id UUID,
  p_tx_type TEXT,
  p_points_delta INTEGER,
  p_order_amount NUMERIC DEFAULT 0,
  p_product_id TEXT DEFAULT NULL,
  p_product_name TEXT DEFAULT NULL,
  p_product_category TEXT DEFAULT NULL,
  p_quantity INTEGER DEFAULT 1,
  p_traffic_source TEXT DEFAULT NULL,
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cust public.bee_points_customers%ROWTYPE;
  v_delta INTEGER;
  v_new_points INTEGER;
  v_new_orders INTEGER;
  v_new_spent NUMERIC(10,2);
  v_order_ref TEXT;
  v_amt NUMERIC(10,2) := greatest(0, coalesce(p_order_amount, 0));
  v_admin_email TEXT := lower(coalesce(auth.jwt()->>'email', ''));
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_tx_type NOT IN ('earn', 'redeem', 'adjust', 'refund', 'reversal', 'expired') THEN
    RAISE EXCEPTION 'Invalid transaction type';
  END IF;

  SELECT * INTO v_cust
  FROM public.bee_points_customers
  WHERE id = p_customer_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Customer not found';
  END IF;

  IF p_tx_type IN ('redeem', 'refund', 'reversal', 'expired') THEN
    v_delta := -abs(coalesce(p_points_delta, 0));
  ELSE
    v_delta := coalesce(p_points_delta, 0);
  END IF;

  IF v_cust.points + v_delta < 0 THEN
    RAISE EXCEPTION 'Insufficient Bee Points balance';
  END IF;

  v_new_points := greatest(0, v_cust.points + v_delta);
  v_new_orders := CASE
    WHEN p_tx_type = 'earn' THEN v_cust.total_orders + 1
    WHEN p_tx_type IN ('refund', 'reversal') AND v_amt > 0 THEN greatest(0, v_cust.total_orders - 1)
    ELSE v_cust.total_orders
  END;
  v_new_spent := CASE
    WHEN p_tx_type = 'earn' THEN v_cust.total_spent + v_amt
    WHEN p_tx_type IN ('refund', 'reversal') AND v_amt > 0 THEN greatest(0, v_cust.total_spent - v_amt)
    ELSE v_cust.total_spent
  END;

  v_order_ref := CASE
    WHEN p_tx_type IN ('earn', 'refund', 'reversal') THEN 'HBL-' || to_char(now(), 'YYMMDDHH24MISS') || '-' || substr(md5(random()::text), 1, 4)
    ELSE NULL
  END;

  UPDATE public.bee_points_customers
  SET
    points = v_new_points,
    total_orders = v_new_orders,
    total_spent = v_new_spent,
    updated_at = now()
  WHERE id = v_cust.id;

  INSERT INTO public.bee_points_transactions (
    customer_id, tx_type, points_delta, order_amount, order_ref,
    product_category, traffic_source, notes
  )
  VALUES (
    v_cust.id, p_tx_type, v_delta,
    CASE WHEN p_tx_type IN ('earn', 'refund', 'reversal') THEN v_amt ELSE 0 END,
    v_order_ref,
    nullif(p_product_category, ''),
    nullif(p_traffic_source, ''),
    nullif(p_notes, '')
  );

  IF p_tx_type = 'earn' THEN
    INSERT INTO public.customer_orders (
      order_ref, customer_id, customer_name, customer_mobile,
      product_id, product_name, product_category, book_type, quantity,
      order_amount, selling_price, points_earned, points_credited,
      counted_customer_id, counted_order_amount,
      credited_customer_id, credited_points,
      traffic_source, notes, created_by, updated_by
    )
    VALUES (
      v_order_ref, v_cust.id, v_cust.name, v_cust.mobile,
      nullif(p_product_id, ''), coalesce(nullif(p_product_name, ''), 'Custom / General Order'),
      coalesce(nullif(p_product_category, ''), 'Custom Order'),
      coalesce(nullif(p_product_category, ''), 'Custom Order'),
      greatest(1, coalesce(p_quantity, 1)),
      v_amt, v_amt, greatest(0, v_delta), (greatest(0, v_delta) > 0),
      v_cust.id, v_amt,
      CASE WHEN greatest(0, v_delta) > 0 THEN v_cust.id ELSE NULL END,
      greatest(0, v_delta),
      nullif(p_traffic_source, ''), nullif(p_notes, ''),
      nullif(v_admin_email, ''), nullif(v_admin_email, '')
    );
  END IF;

  RETURN jsonb_build_object(
    'order_ref', v_order_ref,
    'new_points', v_new_points,
    'new_orders', v_new_orders,
    'new_spent', v_new_spent
  );
END;
$$;

-- 5. Rewrite save_crm_order with atomic reconciliation & customer reassignment support
CREATE OR REPLACE FUNCTION public.save_crm_order(
  p_order JSONB,
  p_items JSONB DEFAULT '[]'::jsonb,
  p_shipping JSONB DEFAULT '{}'::jsonb,
  p_review JSONB DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_email TEXT := nullif(lower(trim(coalesce(auth.jwt()->>'email', ''))), '');
  v_order_id UUID := nullif(trim(coalesce(p_order->>'id', '')), '')::uuid;
  v_existing public.customer_orders%ROWTYPE;
  v_existing_ship public.hbl_order_shipping%ROWTYPE;
  v_is_edit BOOLEAN := false;

  v_order_ref TEXT;
  v_ordered_at TIMESTAMPTZ := coalesce(nullif(trim(coalesce(p_order->>'ordered_at', '')), '')::timestamptz, now());
  v_status TEXT := coalesce(nullif(trim(coalesce(p_order->>'status', '')), ''), 'confirmed');
  v_expected_delivery DATE := nullif(trim(coalesce(p_order->>'expected_delivery_date', '')), '')::date;
  v_notes TEXT := nullif(trim(coalesce(p_order->>'notes', '')), '');

  v_cust_id UUID := nullif(trim(coalesce(p_order->>'customer_id', '')), '')::uuid;
  v_cust_name TEXT := trim(coalesce(p_order->>'customer_name', ''));
  v_cust_mobile TEXT := regexp_replace(coalesce(p_order->>'customer_mobile', ''), '[^0-9]', '', 'g');
  v_cust_email TEXT := nullif(trim(coalesce(p_order->>'customer_email', '')), '');
  v_addr TEXT := nullif(trim(coalesce(p_order->>'delivery_address', '')), '');
  v_city TEXT := nullif(trim(coalesce(p_order->>'delivery_city', '')), '');
  v_state TEXT := nullif(trim(coalesce(p_order->>'delivery_state', '')), '');
  v_pincode TEXT := nullif(trim(coalesce(p_order->>'delivery_pincode', '')), '');

  v_child_name TEXT := nullif(trim(coalesce(p_order->>'child_name', '')), '');
  v_child_age TEXT := nullif(trim(coalesce(p_order->>'child_age', '')), '');
  v_book_theme TEXT := nullif(trim(coalesce(p_order->>'book_theme', '')), '');
  v_pers_details TEXT := nullif(trim(coalesce(p_order->>'personalization_details', '')), '');

  v_prod_id TEXT := nullif(trim(coalesce(p_order->>'product_id', '')), '');
  v_book_type TEXT := nullif(trim(coalesce(p_order->>'book_type', '')), '');
  v_prod_name TEXT := nullif(trim(coalesce(p_order->>'product_name', '')), '');
  v_prod_cat TEXT := nullif(trim(coalesce(p_order->>'product_category', '')), '');
  v_pages_count INTEGER := nullif(trim(coalesce(p_order->>'pages_count', '')), '')::integer;
  v_qty INTEGER := greatest(1, coalesce(nullif(trim(coalesce(p_order->>'quantity', '')), '')::integer, 1));
  v_prod_desc TEXT := nullif(trim(coalesce(p_order->>'product_description', '')), '');

  v_selling NUMERIC(10,2) := coalesce(nullif(trim(coalesce(p_order->>'selling_price', '')), '')::numeric, 0);
  v_mfg NUMERIC(10,2) := coalesce(nullif(trim(coalesce(p_order->>'manufacturing_cost', '')), '')::numeric, 0);
  v_stat NUMERIC(10,2) := coalesce(nullif(trim(coalesce(p_order->>'stationery_cost', '')), '')::numeric, 0);
  v_pack NUMERIC(10,2) := coalesce(nullif(trim(coalesce(p_order->>'packaging_cost', '')), '')::numeric, 0);
  v_ship_coll NUMERIC(10,2) := coalesce(nullif(trim(coalesce(p_order->>'shipping_collected', '')), '')::numeric, 0);
  v_ship_actual NUMERIC(10,2) := coalesce(nullif(trim(coalesce(p_order->>'actual_shipping_cost', '')), '')::numeric, 0);
  v_order_total NUMERIC(10,2);
  v_points_awarded INTEGER := greatest(0, coalesce(nullif(trim(coalesce(p_order->>'points_earned', '')), '')::integer, 0));

  v_traffic_source TEXT := coalesce(nullif(trim(coalesce(p_order->>'traffic_source', '')), ''), 'Direct');

  v_provider TEXT := coalesce(nullif(trim(coalesce(p_shipping->>'provider_code', '')), ''), 'manual');
  v_courier TEXT := nullif(trim(coalesce(p_shipping->>'courier_company', '')), '');
  v_tracking_num TEXT := nullif(trim(coalesce(p_shipping->>'tracking_number', '')), '');
  v_tracking_url TEXT := nullif(trim(coalesce(p_shipping->>'tracking_url', '')), '');
  v_ship_date DATE := nullif(trim(coalesce(p_shipping->>'shipment_date', '')), '')::date;
  v_ship_exp_date DATE := coalesce(nullif(trim(coalesce(p_shipping->>'expected_delivery_date', '')), '')::date, v_expected_delivery);
  v_deliv_date DATE := nullif(trim(coalesce(p_shipping->>'delivery_date', '')), '')::date;
  v_ship_status TEXT := coalesce(nullif(trim(coalesce(p_shipping->>'shipping_status', '')), ''), 'Not Shipped');
  v_ship_notes TEXT := nullif(trim(coalesce(p_shipping->>'shipping_notes', '')), '');

  v_item JSONB;
  v_first_item JSONB;
  v_sum_qty INTEGER := 0;

  v_reconcile_reason TEXT;
  v_rev_rating NUMERIC(3,2);
  v_rev_feedback TEXT;
  v_rev_date TIMESTAMPTZ;
  v_rev_cat TEXT;
  v_rev_id UUID;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF v_cust_name = '' THEN
    RAISE EXCEPTION 'Customer name is required';
  END IF;

  IF v_cust_mobile <> '' AND length(v_cust_mobile) <> 10 THEN
    RAISE EXCEPTION 'Mobile number must be 10 digits';
  END IF;

  IF v_selling < 0 OR v_mfg < 0 OR v_stat < 0 OR v_pack < 0 OR v_ship_coll < 0 OR v_ship_actual < 0 THEN
    RAISE EXCEPTION 'Prices and costs cannot be negative';
  END IF;

  IF v_tracking_url IS NOT NULL AND v_tracking_url !~* '^https?://' THEN
    RAISE EXCEPTION 'Tracking URL must start with http:// or https://';
  END IF;

  v_order_total := v_selling + v_ship_coll;

  -- Summarize multi-item payload
  IF jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
    v_first_item := p_items->0;
    SELECT coalesce(sum(greatest(1, coalesce((elem->>'quantity')::integer, 1))), 1)
    INTO v_sum_qty
    FROM jsonb_array_elements(p_items) elem;

    v_qty := v_sum_qty;
    v_prod_id := coalesce(v_prod_id, nullif(trim(coalesce(v_first_item->>'product_id', '')), ''));
    v_book_type := coalesce(v_book_type, nullif(trim(coalesce(v_first_item->>'book_type', '')), ''));
    v_prod_name := coalesce(v_prod_name, nullif(trim(coalesce(v_first_item->>'product_name', '')), ''));
    v_prod_cat := coalesce(v_prod_cat, nullif(trim(coalesce(v_first_item->>'product_category', '')), ''), v_book_type);
    v_pages_count := coalesce(v_pages_count, nullif(trim(coalesce(v_first_item->>'pages_count', '')), '')::integer);
    v_prod_desc := coalesce(v_prod_desc, nullif(trim(coalesce(v_first_item->>'product_description', '')), ''));
    v_child_name := coalesce(v_child_name, nullif(trim(coalesce(v_first_item->>'child_name', '')), ''));
    v_child_age := coalesce(v_child_age, nullif(trim(coalesce(v_first_item->>'child_age', '')), ''));
    v_book_theme := coalesce(v_book_theme, nullif(trim(coalesce(v_first_item->>'book_theme', '')), ''));
    v_pers_details := coalesce(v_pers_details, nullif(trim(coalesce(v_first_item->>'personalization_details', '')), ''));
  END IF;

  v_prod_cat := coalesce(v_prod_cat, v_book_type, 'Custom Order');
  v_prod_name := coalesce(v_prod_name, v_book_type, 'Custom Personalised Book');

  -- Lock existing order first if editing
  IF v_order_id IS NOT NULL THEN
    SELECT * INTO v_existing FROM public.customer_orders WHERE id = v_order_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Order not found';
    END IF;
    v_is_edit := true;
    v_order_ref := v_existing.order_ref;
  END IF;

  -- Resolve target customer cleanly (supports explicit customer_id, mobile lookup, auto-create, or unassign)
  IF v_cust_id IS NOT NULL THEN
    -- Verify customer exists; if mobile was changed to another existing customer's mobile, follow mobile
    IF length(v_cust_mobile) = 10 THEN
      PERFORM 1 FROM public.bee_points_customers WHERE id = v_cust_id AND mobile = v_cust_mobile;
      IF NOT FOUND THEN
        SELECT id INTO v_cust_id FROM public.bee_points_customers WHERE mobile = v_cust_mobile LIMIT 1;
      END IF;
    END IF;
  ELSIF length(v_cust_mobile) = 10 THEN
    SELECT id INTO v_cust_id
    FROM public.bee_points_customers
    WHERE mobile = v_cust_mobile
    LIMIT 1;
  END IF;

  IF v_cust_id IS NULL AND length(v_cust_mobile) = 10 THEN
    INSERT INTO public.bee_points_customers (
      name, mobile, email, delivery_address, city, state, pincode,
      points, total_orders, total_spent, notes
    )
    VALUES (
      v_cust_name, v_cust_mobile, v_cust_email, v_addr, v_city, v_state, v_pincode,
      0, 0, 0, 'Created from Order CRM'
    )
    ON CONFLICT (mobile) DO UPDATE SET
      email = coalesce(EXCLUDED.email, public.bee_points_customers.email),
      delivery_address = coalesce(EXCLUDED.delivery_address, public.bee_points_customers.delivery_address),
      city = coalesce(EXCLUDED.city, public.bee_points_customers.city),
      state = coalesce(EXCLUDED.state, public.bee_points_customers.state),
      pincode = coalesce(EXCLUDED.pincode, public.bee_points_customers.pincode),
      updated_at = now()
    RETURNING id INTO v_cust_id;
  ELSIF v_cust_id IS NOT NULL THEN
    UPDATE public.bee_points_customers
    SET
      email = coalesce(v_cust_email, email),
      delivery_address = coalesce(v_addr, delivery_address),
      city = coalesce(v_city, city),
      state = coalesce(v_state, state),
      pincode = coalesce(v_pincode, pincode),
      updated_at = now()
    WHERE id = v_cust_id;
  END IF;

  IF NOT v_is_edit THEN
    v_order_ref := nullif(trim(coalesce(p_order->>'order_ref', '')), '');
    IF v_order_ref IS NULL THEN
      v_order_ref := 'HBL-' || to_char(v_ordered_at AT TIME ZONE 'Asia/Kolkata', 'YYYYMMDD') || '-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 4));
    END IF;
  END IF;

  IF v_is_edit THEN
    UPDATE public.customer_orders
    SET
      customer_id = v_cust_id,
      customer_name = v_cust_name,
      customer_mobile = nullif(v_cust_mobile, ''),
      customer_email = v_cust_email,
      delivery_address = v_addr,
      delivery_city = v_city,
      delivery_state = v_state,
      delivery_pincode = v_pincode,
      child_name = v_child_name,
      child_age = v_child_age,
      book_theme = v_book_theme,
      personalization_details = v_pers_details,
      product_id = v_prod_id,
      book_type = v_book_type,
      product_name = v_prod_name,
      product_category = v_prod_cat,
      pages_count = v_pages_count,
      quantity = v_qty,
      product_description = v_prod_desc,
      order_amount = v_order_total,
      selling_price = v_selling,
      manufacturing_cost = v_mfg,
      stationery_cost = v_stat,
      packaging_cost = v_pack,
      shipping_collected = v_ship_coll,
      actual_shipping_cost = v_ship_actual,
      points_earned = v_points_awarded,
      traffic_source = v_traffic_source,
      status = v_status,
      expected_delivery_date = v_ship_exp_date,
      ordered_at = v_ordered_at,
      notes = v_notes,
      updated_by = v_admin_email,
      updated_at = now()
    WHERE id = v_order_id;

    IF v_existing.status IS DISTINCT FROM v_status THEN
      INSERT INTO public.hbl_order_status_history (order_id, status_type, old_status, new_status, note, changed_by)
      VALUES (v_order_id, 'order', v_existing.status, v_status, 'Updated from Order CRM', v_admin_email);
    END IF;
  ELSE
    INSERT INTO public.customer_orders (
      order_ref, customer_id, customer_name, customer_mobile, customer_email,
      delivery_address, delivery_city, delivery_state, delivery_pincode,
      child_name, child_age, book_theme, personalization_details,
      product_id, book_type, product_name, product_category, pages_count, quantity, product_description,
      order_amount, selling_price, manufacturing_cost, stationery_cost, packaging_cost,
      shipping_collected, actual_shipping_cost, points_earned, points_credited,
      traffic_source, status, expected_delivery_date, notes, ordered_at,
      created_by, updated_by
    )
    VALUES (
      v_order_ref, v_cust_id, v_cust_name, nullif(v_cust_mobile, ''), v_cust_email,
      v_addr, v_city, v_state, v_pincode,
      v_child_name, v_child_age, v_book_theme, v_pers_details,
      v_prod_id, v_book_type, v_prod_name, v_prod_cat, v_pages_count, v_qty, v_prod_desc,
      v_order_total, v_selling, v_mfg, v_stat, v_pack,
      v_ship_coll, v_ship_actual, v_points_awarded, false,
      v_traffic_source, v_status, v_ship_exp_date, v_notes, v_ordered_at,
      v_admin_email, v_admin_email
    )
    RETURNING id INTO v_order_id;

    INSERT INTO public.hbl_order_status_history (order_id, status_type, old_status, new_status, note, changed_by)
    VALUES (v_order_id, 'order', NULL, v_status, 'Order created in CRM', v_admin_email);
  END IF;

  -- Replace order items
  DELETE FROM public.hbl_order_items WHERE order_id = v_order_id;

  IF jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
    LOOP
      INSERT INTO public.hbl_order_items (
        order_id, product_id, book_type, product_name, product_category,
        pages_count, quantity, unit_selling_price, line_total, product_description,
        child_name, child_age, book_theme, personalization_details
      )
      VALUES (
        v_order_id,
        nullif(trim(coalesce(v_item->>'product_id', '')), ''),
        coalesce(nullif(trim(coalesce(v_item->>'book_type', '')), ''), v_book_type, 'Activity Books'),
        coalesce(nullif(trim(coalesce(v_item->>'product_name', '')), ''), v_prod_name),
        coalesce(nullif(trim(coalesce(v_item->>'product_category', '')), ''), v_prod_cat),
        nullif(trim(coalesce(v_item->>'pages_count', '')), '')::integer,
        greatest(1, coalesce(nullif(trim(coalesce(v_item->>'quantity', '')), '')::integer, 1)),
        greatest(0, coalesce(nullif(trim(coalesce(v_item->>'unit_selling_price', '')), '')::numeric, v_selling)),
        greatest(0, coalesce(nullif(trim(coalesce(v_item->>'line_total', '')), '')::numeric, v_selling)),
        nullif(trim(coalesce(v_item->>'product_description', '')), ''),
        coalesce(nullif(trim(coalesce(v_item->>'child_name', '')), ''), v_child_name),
        coalesce(nullif(trim(coalesce(v_item->>'child_age', '')), ''), v_child_age),
        coalesce(nullif(trim(coalesce(v_item->>'book_theme', '')), ''), v_book_theme),
        coalesce(nullif(trim(coalesce(v_item->>'personalization_details', '')), ''), v_pers_details)
      );
    END LOOP;
  ELSE
    INSERT INTO public.hbl_order_items (
      order_id, product_id, book_type, product_name, product_category,
      pages_count, quantity, unit_selling_price, line_total, product_description,
      child_name, child_age, book_theme, personalization_details
    )
    VALUES (
      v_order_id, v_prod_id, coalesce(v_book_type, 'Activity Books'), v_prod_name, v_prod_cat,
      v_pages_count, v_qty, v_selling, v_selling, v_prod_desc,
      v_child_name, v_child_age, v_book_theme, v_pers_details
    );
  END IF;

  -- Upsert shipping info
  SELECT * INTO v_existing_ship FROM public.hbl_order_shipping WHERE order_id = v_order_id;

  INSERT INTO public.hbl_order_shipping (
    order_id, provider_code, courier_company, tracking_number, tracking_url,
    shipment_date, expected_delivery_date, delivery_date, shipping_status,
    shipping_notes, updated_by, updated_at
  )
  VALUES (
    v_order_id, v_provider, v_courier, v_tracking_num, v_tracking_url,
    v_ship_date, v_ship_exp_date, v_deliv_date, v_ship_status,
    v_ship_notes, v_admin_email, now()
  )
  ON CONFLICT (order_id) DO UPDATE SET
    provider_code = EXCLUDED.provider_code,
    courier_company = EXCLUDED.courier_company,
    tracking_number = EXCLUDED.tracking_number,
    tracking_url = EXCLUDED.tracking_url,
    shipment_date = EXCLUDED.shipment_date,
    expected_delivery_date = EXCLUDED.expected_delivery_date,
    delivery_date = EXCLUDED.delivery_date,
    shipping_status = EXCLUDED.shipping_status,
    shipping_notes = EXCLUDED.shipping_notes,
    updated_by = EXCLUDED.updated_by,
    updated_at = now();

  IF v_existing_ship.id IS NULL THEN
    INSERT INTO public.hbl_order_status_history (order_id, status_type, old_status, new_status, note, changed_by)
    VALUES (v_order_id, 'shipping', NULL, v_ship_status, coalesce(v_courier, 'Shipping initialized'), v_admin_email);
  ELSIF v_existing_ship.shipping_status IS DISTINCT FROM v_ship_status THEN
    INSERT INTO public.hbl_order_status_history (order_id, status_type, old_status, new_status, note, changed_by)
    VALUES (v_order_id, 'shipping', v_existing_ship.shipping_status, v_ship_status, coalesce(v_courier, 'Shipping status updated'), v_admin_email);
  END IF;

  -- Determine clear audit reason for Bee Points / aggregate reconciliation
  v_reconcile_reason := CASE
    WHEN NOT v_is_edit THEN coalesce(v_prod_name, 'CRM Order created')
    WHEN v_existing.customer_id IS DISTINCT FROM v_cust_id THEN 'Customer reassigned on order edit'
    WHEN v_status IN ('cancelled', 'returned') THEN 'Order ' || v_status || ' in CRM'
    WHEN v_existing.status IN ('cancelled', 'returned', 'pending') AND public.is_crm_order_points_eligible(v_status) THEN 'Order activated / completed in CRM'
    WHEN v_status = 'pending' THEN 'Order moved to pending in CRM'
    ELSE coalesce(v_prod_name, 'Order updated in CRM')
  END;

  PERFORM public.reconcile_crm_order_state(
    v_order_id,
    v_cust_id,
    v_status,
    v_order_total,
    v_points_awarded,
    v_order_ref,
    v_prod_cat,
    v_traffic_source,
    v_reconcile_reason
  );

  -- Optional linked review capture
  IF p_review IS NOT NULL AND trim(coalesce(p_review->>'feedback', '')) <> '' THEN
    v_rev_rating := least(5, greatest(1, coalesce(nullif(trim(coalesce(p_review->>'rating', '')), '')::numeric, 5)));
    v_rev_feedback := left(trim(p_review->>'feedback'), 2500);
    v_rev_date := coalesce(nullif(trim(coalesce(p_review->>'review_date', '')), '')::timestamptz, now());
    v_rev_cat := CASE
      WHEN lower(coalesce(v_book_type, v_prod_cat, '')) LIKE '%reusable%' THEN 'reusable'
      WHEN lower(coalesce(v_book_type, v_prod_cat, '')) LIKE '%story%' OR lower(coalesce(v_book_type, v_prod_cat, '')) LIKE '%divine%' THEN 'divine'
      WHEN lower(coalesce(v_book_type, v_prod_cat, '')) LIKE '%return%' THEN 'return-gift'
      ELSE 'activity'
    END;

    SELECT id INTO v_rev_id FROM public.customer_reviews WHERE order_id = v_order_id LIMIT 1;

    IF v_rev_id IS NOT NULL THEN
      UPDATE public.customer_reviews
      SET
        name = left(v_cust_name, 120),
        location = left(coalesce(v_city, v_state, 'India'), 120),
        phone = nullif(v_cust_mobile, ''),
        child_info = nullif(trim(coalesce(v_child_name, '') || CASE WHEN v_child_age IS NOT NULL THEN ' (' || v_child_age || ')' ELSE '' END), ''),
        category = v_rev_cat,
        product_id = v_prod_id,
        product_name = v_prod_name,
        overall_rating = v_rev_rating,
        open_feedback = v_rev_feedback,
        parent_quote = v_rev_feedback,
        customer_id = v_cust_id,
        created_at = v_rev_date
      WHERE id = v_rev_id;
    ELSE
      INSERT INTO public.customer_reviews (
        name, location, phone, child_info, category, product_id, product_name,
        overall_rating, open_feedback, parent_quote, status, order_id, customer_id, created_at
      )
      VALUES (
        left(v_cust_name, 120),
        left(coalesce(v_city, v_state, 'India'), 120),
        nullif(v_cust_mobile, ''),
        nullif(trim(coalesce(v_child_name, '') || CASE WHEN v_child_age IS NOT NULL THEN ' (' || v_child_age || ')' ELSE '' END), ''),
        v_rev_cat,
        v_prod_id,
        v_prod_name,
        v_rev_rating,
        v_rev_feedback,
        v_rev_feedback,
        'approved',
        v_order_id,
        v_cust_id,
        v_rev_date
      );
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'id', v_order_id,
    'order_ref', v_order_ref,
    'customer_id', v_cust_id,
    'order_total', v_order_total
  );
END;
$$;

-- 6. Rewrite update_crm_order_status with atomic Bee Points & aggregate reconciliation
CREATE OR REPLACE FUNCTION public.update_crm_order_status(
  p_order_id UUID,
  p_order_status TEXT DEFAULT NULL,
  p_shipping_status TEXT DEFAULT NULL,
  p_shipping_data JSONB DEFAULT NULL,
  p_note TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_email TEXT := nullif(lower(trim(coalesce(auth.jwt()->>'email', ''))), '');
  v_existing public.customer_orders%ROWTYPE;
  v_ship public.hbl_order_shipping%ROWTYPE;
  v_next_order_status TEXT;
  v_track_url TEXT;
  v_reconcile_reason TEXT;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT * INTO v_existing FROM public.customer_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found';
  END IF;

  v_next_order_status := coalesce(nullif(trim(coalesce(p_order_status, '')), ''), v_existing.status);

  IF v_next_order_status IS DISTINCT FROM v_existing.status THEN
    UPDATE public.customer_orders
    SET
      status = v_next_order_status,
      updated_by = v_admin_email,
      updated_at = now()
    WHERE id = p_order_id;

    INSERT INTO public.hbl_order_status_history (order_id, status_type, old_status, new_status, note, changed_by)
    VALUES (p_order_id, 'order', v_existing.status, v_next_order_status, nullif(trim(coalesce(p_note, '')), ''), v_admin_email);

    v_reconcile_reason := CASE
      WHEN v_next_order_status IN ('cancelled', 'returned') THEN 'Order ' || v_next_order_status
      WHEN v_existing.status IN ('cancelled', 'returned', 'pending') AND public.is_crm_order_points_eligible(v_next_order_status) THEN 'Order activated / completed'
      WHEN v_next_order_status = 'pending' THEN 'Order moved to pending'
      ELSE 'Order status updated'
    END;

    PERFORM public.reconcile_crm_order_state(
      p_order_id,
      v_existing.customer_id,
      v_next_order_status,
      coalesce(v_existing.order_amount, 0),
      coalesce(v_existing.points_earned, 0),
      v_existing.order_ref,
      v_existing.product_category,
      v_existing.traffic_source,
      v_reconcile_reason
    );
  END IF;

  IF p_shipping_status IS NOT NULL OR p_shipping_data IS NOT NULL THEN
    v_track_url := nullif(trim(coalesce(p_shipping_data->>'tracking_url', '')), '');
    IF v_track_url IS NOT NULL AND v_track_url !~* '^https?://' THEN
      RAISE EXCEPTION 'Tracking URL must start with http:// or https://';
    END IF;

    SELECT * INTO v_ship FROM public.hbl_order_shipping WHERE order_id = p_order_id;

    INSERT INTO public.hbl_order_shipping (
      order_id, provider_code, courier_company, tracking_number, tracking_url,
      shipment_date, expected_delivery_date, delivery_date, shipping_status,
      shipping_notes, updated_by, updated_at
    )
    VALUES (
      p_order_id,
      coalesce(nullif(trim(coalesce(p_shipping_data->>'provider_code', '')), ''), v_ship.provider_code, 'manual'),
      coalesce(nullif(trim(coalesce(p_shipping_data->>'courier_company', '')), ''), v_ship.courier_company),
      coalesce(nullif(trim(coalesce(p_shipping_data->>'tracking_number', '')), ''), v_ship.tracking_number),
      coalesce(v_track_url, v_ship.tracking_url),
      coalesce(nullif(trim(coalesce(p_shipping_data->>'shipment_date', '')), '')::date, v_ship.shipment_date),
      coalesce(nullif(trim(coalesce(p_shipping_data->>'expected_delivery_date', '')), '')::date, v_ship.expected_delivery_date, v_existing.expected_delivery_date),
      coalesce(nullif(trim(coalesce(p_shipping_data->>'delivery_date', '')), '')::date, v_ship.delivery_date),
      coalesce(nullif(trim(coalesce(p_shipping_status, p_shipping_data->>'shipping_status', '')), ''), v_ship.shipping_status, 'Not Shipped'),
      coalesce(nullif(trim(coalesce(p_shipping_data->>'shipping_notes', '')), ''), v_ship.shipping_notes),
      v_admin_email,
      now()
    )
    ON CONFLICT (order_id) DO UPDATE SET
      provider_code = EXCLUDED.provider_code,
      courier_company = EXCLUDED.courier_company,
      tracking_number = EXCLUDED.tracking_number,
      tracking_url = EXCLUDED.tracking_url,
      shipment_date = EXCLUDED.shipment_date,
      expected_delivery_date = EXCLUDED.expected_delivery_date,
      delivery_date = EXCLUDED.delivery_date,
      shipping_status = EXCLUDED.shipping_status,
      shipping_notes = EXCLUDED.shipping_notes,
      updated_by = EXCLUDED.updated_by,
      updated_at = now();

    IF p_shipping_status IS NOT NULL AND (v_ship.id IS NULL OR v_ship.shipping_status IS DISTINCT FROM p_shipping_status) THEN
      INSERT INTO public.hbl_order_status_history (order_id, status_type, old_status, new_status, note, changed_by)
      VALUES (p_order_id, 'shipping', v_ship.shipping_status, p_shipping_status, nullif(trim(coalesce(p_note, '')), ''), v_admin_email);
    END IF;

    IF p_shipping_data IS NOT NULL AND nullif(trim(coalesce(p_shipping_data->>'expected_delivery_date', '')), '') IS NOT NULL THEN
      UPDATE public.customer_orders
      SET expected_delivery_date = (p_shipping_data->>'expected_delivery_date')::date,
          updated_by = v_admin_email,
          updated_at = now()
      WHERE id = p_order_id;
    END IF;
  END IF;

  RETURN jsonb_build_object('ok', true, 'order_id', p_order_id, 'status', v_next_order_status);
END;
$$;

-- 7. Rewrite delete_crm_order to atomically reverse Bee Points & aggregates with audit trail
CREATE OR REPLACE FUNCTION public.delete_crm_order(p_order_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing public.customer_orders%ROWTYPE;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT * INTO v_existing FROM public.customer_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found';
  END IF;

  PERFORM public.reconcile_crm_order_state(
    p_order_id,
    NULL,
    'cancelled',
    0,
    0,
    v_existing.order_ref,
    v_existing.product_category,
    v_existing.traffic_source,
    'Order deleted in CRM'
  );

  DELETE FROM public.customer_orders WHERE id = p_order_id;
END;
$$;

-- 8. Server-Side Paginated Order Listing & Unbounded Summary RPC (Removes 1,000-order cap)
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

  -- Global summary across ALL orders (never truncated)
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

  -- Distinct couriers across ALL orders
  SELECT coalesce(jsonb_agg(c ORDER BY c), '[]'::jsonb) INTO v_couriers
  FROM (
    SELECT DISTINCT trim(courier_company) AS c
    FROM public.hbl_order_shipping
    WHERE nullif(trim(coalesce(courier_company, '')), '') IS NOT NULL
  ) sub;

  -- Total filtered count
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

  -- Paginated rows
  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.ordered_at DESC, t.created_at DESC), '[]'::jsonb) INTO v_rows
  FROM (
    SELECT
      o.*,
      coalesce((
        SELECT jsonb_agg(row_to_json(i) ORDER BY i.created_at ASC)
        FROM public.hbl_order_items i
        WHERE i.order_id = o.id
      ), '[]'::jsonb) AS items,
      row_to_json(s) AS shipping,
      coalesce((
        SELECT jsonb_agg(row_to_json(h) ORDER BY h.changed_at DESC)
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
    ORDER BY o.ordered_at DESC, o.created_at DESC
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

-- 9. Single Order Detail Fetch RPC (authoritative fresh load for View/Edit)
CREATE OR REPLACE FUNCTION public.get_crm_order_by_id(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row JSONB;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT row_to_json(t)::jsonb INTO v_row
  FROM (
    SELECT
      o.*,
      coalesce((
        SELECT jsonb_agg(row_to_json(i) ORDER BY i.created_at ASC)
        FROM public.hbl_order_items i
        WHERE i.order_id = o.id
      ), '[]'::jsonb) AS items,
      row_to_json(s) AS shipping,
      coalesce((
        SELECT jsonb_agg(row_to_json(h) ORDER BY h.changed_at DESC)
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
    WHERE o.id = p_order_id
    LIMIT 1
  ) t;

  RETURN v_row;
END;
$$;

-- 10. Database-Side Unbounded CRM Analytics RPC (Removes 1,000-order cap)
CREATE OR REPLACE FUNCTION public.get_crm_analytics(
  p_start TIMESTAMPTZ DEFAULT NULL,
  p_end TIMESTAMPTZ DEFAULT NULL,
  p_search TEXT DEFAULT '',
  p_date_from DATE DEFAULT NULL,
  p_date_to DATE DEFAULT NULL,
  p_status TEXT DEFAULT 'all',
  p_book_type TEXT DEFAULT 'all',
  p_source TEXT DEFAULT 'all',
  p_courier TEXT DEFAULT 'all'
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_q TEXT := lower(trim(coalesce(p_search, '')));
  v_kpis JSONB;
  v_daily JSONB;
  v_by_book JSONB;
  v_by_source JSONB;
  v_by_status JSONB;
  v_top_products JSONB;
  v_repeat JSONB;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  WITH scoped AS (
    SELECT
      o.*,
      coalesce(s.shipping_status, 'Not Shipped') AS shipping_status,
      coalesce(o.book_type, o.product_category, 'Custom Order') AS eff_book_type,
      coalesce(nullif(o.traffic_source, ''), 'Direct') AS eff_source,
      coalesce(nullif(o.product_name, ''), coalesce(o.book_type, o.product_category, 'Custom Order')) AS eff_product_name,
      (coalesce(o.ordered_at, o.created_at) AT TIME ZONE 'Asia/Kolkata')::date AS order_day,
      coalesce(o.customer_id::text, nullif(o.customer_mobile, ''), 'name:' || lower(trim(coalesce(o.customer_name, '')))) AS cust_key
    FROM public.customer_orders o
    LEFT JOIN public.hbl_order_shipping s ON s.order_id = o.id
    WHERE (p_start IS NULL OR coalesce(o.ordered_at, o.created_at) >= p_start)
      AND (p_end IS NULL OR coalesce(o.ordered_at, o.created_at) < p_end)
      AND (p_date_from IS NULL OR (coalesce(o.ordered_at, o.created_at) AT TIME ZONE 'Asia/Kolkata')::date >= p_date_from)
      AND (p_date_to IS NULL OR (coalesce(o.ordered_at, o.created_at) AT TIME ZONE 'Asia/Kolkata')::date <= p_date_to)
      AND (p_status = 'all' OR o.status = p_status)
      AND (
        p_book_type = 'all'
        OR coalesce(o.book_type, o.product_category, '') = p_book_type
        OR EXISTS (SELECT 1 FROM public.hbl_order_items i WHERE i.order_id = o.id AND i.book_type = p_book_type)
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
  )
  SELECT
    jsonb_build_object(
      'total_orders', count(*) FILTER (WHERE status <> 'cancelled'),
      'cancelled_orders', count(*) FILTER (WHERE status = 'cancelled'),
      'total_revenue', coalesce(sum(order_amount) FILTER (WHERE status <> 'cancelled'), 0),
      'total_manufacturing_cost', coalesce(sum(manufacturing_cost) FILTER (WHERE status <> 'cancelled'), 0),
      'total_stationery_cost', coalesce(sum(stationery_cost) FILTER (WHERE status <> 'cancelled'), 0),
      'total_packaging_cost', coalesce(sum(packaging_cost) FILTER (WHERE status <> 'cancelled'), 0),
      'total_shipping_expense', coalesce(sum(actual_shipping_cost) FILTER (WHERE status <> 'cancelled'), 0),
      'total_estimated_profit', coalesce(sum(net_profit) FILTER (WHERE status <> 'cancelled'), 0),
      'average_order_value', CASE
        WHEN count(*) FILTER (WHERE status <> 'cancelled') > 0
          THEN round((sum(order_amount) FILTER (WHERE status <> 'cancelled')) / (count(*) FILTER (WHERE status <> 'cancelled')), 2)
        ELSE 0
      END,
      'delivered_orders', count(*) FILTER (WHERE status = 'delivered'),
      'pending_orders', count(*) FILTER (WHERE status IN ('pending', 'confirmed', 'in_progress', 'ready_to_ship')),
      'awaiting_shipment', count(*) FILTER (
        WHERE status NOT IN ('cancelled', 'delivered', 'returned')
          AND shipping_status IN ('Not Shipped', 'Ready to Ship')
      )
    ),
    (
      SELECT coalesce(jsonb_agg(row_to_json(d) ORDER BY d.day ASC), '[]'::jsonb)
      FROM (
        SELECT
          order_day AS day,
          coalesce(sum(order_amount), 0) AS revenue,
          coalesce(sum(net_profit), 0) AS profit
        FROM scoped
        WHERE status <> 'cancelled'
        GROUP BY order_day
      ) d
    ),
    (
      SELECT coalesce(jsonb_agg(row_to_json(bt) ORDER BY bt.count DESC), '[]'::jsonb)
      FROM (
        SELECT eff_book_type AS label, count(*) AS count, coalesce(sum(order_amount), 0) AS revenue
        FROM scoped WHERE status <> 'cancelled' GROUP BY eff_book_type
      ) bt
    ),
    (
      SELECT coalesce(jsonb_agg(row_to_json(sr) ORDER BY sr.count DESC), '[]'::jsonb)
      FROM (
        SELECT eff_source AS label, count(*) AS count, coalesce(sum(order_amount), 0) AS revenue
        FROM scoped WHERE status <> 'cancelled' GROUP BY eff_source
      ) sr
    ),
    (
      SELECT coalesce(jsonb_agg(row_to_json(st) ORDER BY st.count DESC), '[]'::jsonb)
      FROM (
        SELECT status, count(*) AS count
        FROM scoped GROUP BY status
      ) st
    ),
    (
      SELECT coalesce(jsonb_agg(row_to_json(pr) ORDER BY pr.profit DESC), '[]'::jsonb)
      FROM (
        SELECT eff_product_name AS label, count(*) AS count, coalesce(sum(order_amount), 0) AS revenue, coalesce(sum(net_profit), 0) AS profit
        FROM scoped WHERE status <> 'cancelled' GROUP BY eff_product_name ORDER BY profit DESC LIMIT 8
      ) pr
    ),
    (
      SELECT jsonb_build_object(
        'new_customers', count(*) FILTER (WHERE ord_cnt = 1),
        'new_revenue', coalesce(sum(cust_rev) FILTER (WHERE ord_cnt = 1), 0),
        'repeat_customers', count(*) FILTER (WHERE ord_cnt > 1),
        'repeat_revenue', coalesce(sum(cust_rev) FILTER (WHERE ord_cnt > 1), 0)
      )
      FROM (
        SELECT cust_key, count(*) AS ord_cnt, coalesce(sum(order_amount), 0) AS cust_rev
        FROM scoped WHERE status <> 'cancelled' GROUP BY cust_key
      ) cc
    )
  INTO v_kpis, v_daily, v_by_book, v_by_source, v_by_status, v_top_products, v_repeat
  FROM scoped;

  RETURN jsonb_build_object(
    'kpis', v_kpis,
    'daily_series', v_daily,
    'by_book_type', v_by_book,
    'by_source', v_by_source,
    'by_status', v_by_status,
    'top_profitable_products', v_top_products,
    'customer_repeat_stats', v_repeat
  );
END;
$$;

-- 11. Least-Privilege Grants (Admin Only)
REVOKE ALL ON FUNCTION public.is_crm_order_points_eligible(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_crm_order_points_eligible(TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.reconcile_crm_order_state(UUID, UUID, TEXT, NUMERIC, INTEGER, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reconcile_crm_order_state(UUID, UUID, TEXT, NUMERIC, INTEGER, TEXT, TEXT, TEXT, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_crm_orders_page(TEXT, DATE, DATE, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_crm_orders_page(TEXT, DATE, DATE, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_crm_order_by_id(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_crm_order_by_id(UUID) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_crm_analytics(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, DATE, DATE, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_crm_analytics(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, DATE, DATE, TEXT, TEXT, TEXT, TEXT) TO authenticated, service_role;
