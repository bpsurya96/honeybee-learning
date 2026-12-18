-- ═══════════════════════════════════════════════════════════════════════════
-- HoneyBee Learning — Order Management CRM Schema Migration
-- Target: Supabase PostgreSQL (https://hoxeqhzremcmgwcdatdf.supabase.co)
-- Extends existing customer_orders, bee_points_customers & customer_reviews
-- without creating redundant order/customer tables.
-- ═══════════════════════════════════════════════════════════════════════════

-- 1. Extend bee_points_customers with optional CRM contact/delivery fields
ALTER TABLE public.bee_points_customers
  ADD COLUMN IF NOT EXISTS email TEXT,
  ADD COLUMN IF NOT EXISTS delivery_address TEXT,
  ADD COLUMN IF NOT EXISTS city TEXT,
  ADD COLUMN IF NOT EXISTS state TEXT,
  ADD COLUMN IF NOT EXISTS pincode TEXT;

-- 2. Extend existing customer_orders as the unified operational CRM order header
DO $$
DECLARE
  v_conname TEXT;
BEGIN
  SELECT conname INTO v_conname
  FROM pg_constraint
  WHERE conrelid = 'public.customer_orders'::regclass
    AND contype = 'c'
    AND pg_get_constraintdef(oid) LIKE '%status%';

  IF v_conname IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.customer_orders DROP CONSTRAINT %I', v_conname);
  END IF;
END $$;

ALTER TABLE public.customer_orders
  ADD CONSTRAINT customer_orders_status_check
  CHECK (status IN (
    'pending',
    'confirmed',
    'in_progress',
    'ready_to_ship',
    'dispatched',
    'shipped',
    'delivered',
    'cancelled',
    'returned'
  ));

ALTER TABLE public.customer_orders
  ADD COLUMN IF NOT EXISTS customer_email TEXT,
  ADD COLUMN IF NOT EXISTS delivery_address TEXT,
  ADD COLUMN IF NOT EXISTS delivery_city TEXT,
  ADD COLUMN IF NOT EXISTS delivery_state TEXT,
  ADD COLUMN IF NOT EXISTS delivery_pincode TEXT,
  ADD COLUMN IF NOT EXISTS child_name TEXT,
  ADD COLUMN IF NOT EXISTS child_age TEXT,
  ADD COLUMN IF NOT EXISTS book_theme TEXT,
  ADD COLUMN IF NOT EXISTS personalization_details TEXT,
  ADD COLUMN IF NOT EXISTS book_type TEXT,
  ADD COLUMN IF NOT EXISTS pages_count INTEGER,
  ADD COLUMN IF NOT EXISTS product_description TEXT,
  ADD COLUMN IF NOT EXISTS selling_price NUMERIC(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS manufacturing_cost NUMERIC(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS stationery_cost NUMERIC(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS packaging_cost NUMERIC(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shipping_collected NUMERIC(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS actual_shipping_cost NUMERIC(10,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS expected_delivery_date DATE,
  ADD COLUMN IF NOT EXISTS points_credited BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS created_by TEXT,
  ADD COLUMN IF NOT EXISTS updated_by TEXT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- Backfill selling_price and points_credited for pre-CRM Bee Points orders
UPDATE public.customer_orders
SET
  selling_price = coalesce(order_amount, 0),
  points_credited = CASE WHEN coalesce(points_earned, 0) > 0 THEN true ELSE points_credited END,
  book_type = coalesce(nullif(book_type, ''), nullif(product_category, ''))
WHERE selling_price = 0 AND coalesce(order_amount, 0) > 0;

-- Generated net profit column:
-- Net Profit = Selling Price + Shipping Collected - Manufacturing Cost - Stationery Cost - Packaging Cost - Actual Shipping Cost
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'customer_orders' AND column_name = 'net_profit'
  ) THEN
    ALTER TABLE public.customer_orders
      ADD COLUMN net_profit NUMERIC(10,2) GENERATED ALWAYS AS (
        selling_price + shipping_collected - manufacturing_cost - stationery_cost - packaging_cost - actual_shipping_cost
      ) STORED;
  END IF;
END $$;

-- Non-negative financial & quantity constraints
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.customer_orders'::regclass AND conname = 'chk_orders_nonneg_money') THEN
    ALTER TABLE public.customer_orders
      ADD CONSTRAINT chk_orders_nonneg_money CHECK (
        order_amount >= 0
        AND selling_price >= 0
        AND manufacturing_cost >= 0
        AND stationery_cost >= 0
        AND packaging_cost >= 0
        AND shipping_collected >= 0
        AND actual_shipping_cost >= 0
        AND quantity >= 1
        AND (pages_count IS NULL OR pages_count >= 0)
      );
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_orders_status ON public.customer_orders (status);
CREATE INDEX IF NOT EXISTS idx_orders_mobile ON public.customer_orders (customer_mobile);
CREATE INDEX IF NOT EXISTS idx_orders_child_name ON public.customer_orders (lower(child_name));
CREATE INDEX IF NOT EXISTS idx_orders_book_type ON public.customer_orders (book_type);
CREATE INDEX IF NOT EXISTS idx_orders_traffic_source ON public.customer_orders (traffic_source);

-- 3. Order Items Table (supports multiple products / personalized books per order)
CREATE TABLE IF NOT EXISTS public.hbl_order_items (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  order_id UUID NOT NULL REFERENCES public.customer_orders(id) ON DELETE CASCADE,
  product_id TEXT,
  book_type TEXT NOT NULL DEFAULT 'Activity Books',
  product_name TEXT NOT NULL,
  product_category TEXT,
  pages_count INTEGER CHECK (pages_count IS NULL OR pages_count >= 0),
  quantity INTEGER NOT NULL DEFAULT 1 CHECK (quantity >= 1),
  unit_selling_price NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (unit_selling_price >= 0),
  line_total NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (line_total >= 0),
  product_description TEXT,
  child_name TEXT,
  child_age TEXT,
  book_theme TEXT,
  personalization_details TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_hbl_order_items_order_id ON public.hbl_order_items (order_id);
CREATE INDEX IF NOT EXISTS idx_hbl_order_items_book_type ON public.hbl_order_items (book_type);

ALTER TABLE public.hbl_order_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin full access hbl_order_items" ON public.hbl_order_items;
CREATE POLICY "Admin full access hbl_order_items"
  ON public.hbl_order_items
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- 4. Order Shipping Table (provider-independent courier & tracking layer)
CREATE TABLE IF NOT EXISTS public.hbl_order_shipping (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  order_id UUID UNIQUE NOT NULL REFERENCES public.customer_orders(id) ON DELETE CASCADE,
  provider_code TEXT NOT NULL DEFAULT 'manual' CHECK (provider_code IN ('manual', 'shiprocket', 'nimbuspost', 'shippo', 'other')),
  provider_shipment_id TEXT,
  courier_company TEXT,
  tracking_number TEXT,
  tracking_url TEXT,
  shipment_date DATE,
  expected_delivery_date DATE,
  delivery_date DATE,
  shipping_status TEXT NOT NULL DEFAULT 'Not Shipped' CHECK (shipping_status IN (
    'Not Shipped',
    'Ready to Ship',
    'Shipped',
    'In Transit',
    'Out for Delivery',
    'Delivered',
    'Delivery Failed',
    'Returned'
  )),
  shipping_notes TEXT,
  provider_metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_by TEXT
);

CREATE INDEX IF NOT EXISTS idx_hbl_order_shipping_order_id ON public.hbl_order_shipping (order_id);
CREATE INDEX IF NOT EXISTS idx_hbl_order_shipping_tracking ON public.hbl_order_shipping (tracking_number);
CREATE INDEX IF NOT EXISTS idx_hbl_order_shipping_courier ON public.hbl_order_shipping (courier_company);
CREATE INDEX IF NOT EXISTS idx_hbl_order_shipping_status ON public.hbl_order_shipping (shipping_status);

ALTER TABLE public.hbl_order_shipping ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin full access hbl_order_shipping" ON public.hbl_order_shipping;
CREATE POLICY "Admin full access hbl_order_shipping"
  ON public.hbl_order_shipping
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- 5. Order & Shipping Status Audit History
CREATE TABLE IF NOT EXISTS public.hbl_order_status_history (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  order_id UUID NOT NULL REFERENCES public.customer_orders(id) ON DELETE CASCADE,
  status_type TEXT NOT NULL CHECK (status_type IN ('order', 'shipping')),
  old_status TEXT,
  new_status TEXT NOT NULL,
  note TEXT,
  changed_by TEXT,
  changed_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_hbl_order_history_order ON public.hbl_order_status_history (order_id, changed_at DESC);

ALTER TABLE public.hbl_order_status_history ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin full access hbl_order_status_history" ON public.hbl_order_status_history;
CREATE POLICY "Admin full access hbl_order_status_history"
  ON public.hbl_order_status_history
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- 6. Connect customer_reviews with customer_orders and bee_points_customers
ALTER TABLE public.customer_reviews
  ADD COLUMN IF NOT EXISTS order_id UUID REFERENCES public.customer_orders(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS customer_id UUID REFERENCES public.bee_points_customers(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_customer_reviews_order_id ON public.customer_reviews (order_id);
CREATE INDEX IF NOT EXISTS idx_customer_reviews_customer_id ON public.customer_reviews (customer_id);

-- 7. Keep existing record_bee_points_transaction aligned with CRM financial fields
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
      traffic_source, notes, created_by, updated_by
    )
    VALUES (
      v_order_ref, v_cust.id, v_cust.name, v_cust.mobile,
      nullif(p_product_id, ''), coalesce(nullif(p_product_name, ''), 'Custom / General Order'),
      coalesce(nullif(p_product_category, ''), 'Custom Order'),
      coalesce(nullif(p_product_category, ''), 'Custom Order'),
      greatest(1, coalesce(p_quantity, 1)),
      v_amt, v_amt, greatest(0, v_delta), (greatest(0, v_delta) > 0),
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

-- 8. CRM Order List RPC (returns enriched orders with items, shipping, history & linked review)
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

  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.ordered_at DESC, t.created_at DESC), '[]'::jsonb)
  INTO v_rows
  FROM (
    SELECT
      o.*,
      coalesce((
        SELECT jsonb_agg(row_to_json(i) ORDER BY i.created_at ASC)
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
    ORDER BY o.ordered_at DESC, o.created_at DESC
    LIMIT 1000
  ) t;

  RETURN v_rows;
END;
$$;

-- 9. Atomic Create / Update CRM Order RPC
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

  -- Shipping fields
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

  v_old_active BOOLEAN := false;
  v_new_active BOOLEAN := false;
  v_old_amount NUMERIC(10,2) := 0;
  v_points_credited BOOLEAN := false;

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

  -- Summarize multi-item payload if supplied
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

  -- Match or create bee_points_customers record when customer_id or 10-digit mobile provided
  IF v_cust_id IS NULL AND length(v_cust_mobile) = 10 THEN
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

  IF v_order_id IS NOT NULL THEN
    SELECT * INTO v_existing FROM public.customer_orders WHERE id = v_order_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Order not found';
    END IF;
    v_is_edit := true;
    v_order_ref := v_existing.order_ref;
    v_old_active := (v_existing.status <> 'cancelled');
    v_old_amount := coalesce(v_existing.order_amount, 0);
    v_points_credited := coalesce(v_existing.points_credited, false);
  ELSE
    v_order_ref := nullif(trim(coalesce(p_order->>'order_ref', '')), '');
    IF v_order_ref IS NULL THEN
      v_order_ref := 'HBL-' || to_char(v_ordered_at AT TIME ZONE 'Asia/Kolkata', 'YYYYMMDD') || '-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 4));
    END IF;
  END IF;

  v_new_active := (v_status <> 'cancelled');

  IF v_is_edit THEN
    UPDATE public.customer_orders
    SET
      customer_id = coalesce(v_cust_id, customer_id),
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

  -- Sync Bee Points customer totals & points safely without double-counting
  IF v_cust_id IS NOT NULL THEN
    IF NOT v_is_edit AND v_new_active THEN
      UPDATE public.bee_points_customers
      SET
        total_orders = total_orders + 1,
        total_spent = total_spent + v_order_total,
        points = points + v_points_awarded,
        updated_at = now()
      WHERE id = v_cust_id;

      IF v_points_awarded > 0 THEN
        INSERT INTO public.bee_points_transactions (
          customer_id, tx_type, points_delta, order_amount, order_ref,
          product_category, traffic_source, notes
        )
        VALUES (
          v_cust_id, 'earn', v_points_awarded, v_order_total, v_order_ref,
          v_prod_cat, v_traffic_source, coalesce(v_prod_name, 'CRM Order')
        );
        UPDATE public.customer_orders SET points_credited = true WHERE id = v_order_id;
      END IF;
    ELSIF v_is_edit THEN
      IF v_old_active AND NOT v_new_active THEN
        UPDATE public.bee_points_customers
        SET
          total_orders = greatest(0, total_orders - 1),
          total_spent = greatest(0, total_spent - v_old_amount),
          points = CASE
            WHEN v_points_credited AND coalesce(v_existing.points_earned, 0) > 0
              THEN greatest(0, points - v_existing.points_earned)
            ELSE points
          END,
          updated_at = now()
        WHERE id = v_cust_id;

        IF v_points_credited AND coalesce(v_existing.points_earned, 0) > 0 THEN
          INSERT INTO public.bee_points_transactions (
            customer_id, tx_type, points_delta, order_amount, order_ref,
            product_category, traffic_source, notes
          )
          VALUES (
            v_cust_id, 'reversal', -v_existing.points_earned, v_old_amount, v_order_ref,
            v_prod_cat, v_traffic_source, 'Order cancelled in CRM'
          );
          UPDATE public.customer_orders SET points_credited = false WHERE id = v_order_id;
        END IF;
      ELSIF NOT v_old_active AND v_new_active THEN
        UPDATE public.bee_points_customers
        SET
          total_orders = total_orders + 1,
          total_spent = total_spent + v_order_total,
          points = points + CASE WHEN NOT v_points_credited THEN v_points_awarded ELSE 0 END,
          updated_at = now()
        WHERE id = v_cust_id;

        IF NOT v_points_credited AND v_points_awarded > 0 THEN
          INSERT INTO public.bee_points_transactions (
            customer_id, tx_type, points_delta, order_amount, order_ref,
            product_category, traffic_source, notes
          )
          VALUES (
            v_cust_id, 'earn', v_points_awarded, v_order_total, v_order_ref,
            v_prod_cat, v_traffic_source, 'Order restored in CRM'
          );
          UPDATE public.customer_orders SET points_credited = true WHERE id = v_order_id;
        END IF;
      ELSIF v_old_active AND v_new_active THEN
        UPDATE public.bee_points_customers
        SET
          total_spent = greatest(0, total_spent + (v_order_total - v_old_amount)),
          points = points + CASE WHEN NOT v_points_credited AND v_points_awarded > 0 THEN v_points_awarded ELSE 0 END,
          updated_at = now()
        WHERE id = v_cust_id;

        IF NOT v_points_credited AND v_points_awarded > 0 THEN
          INSERT INTO public.bee_points_transactions (
            customer_id, tx_type, points_delta, order_amount, order_ref,
            product_category, traffic_source, notes
          )
          VALUES (
            v_cust_id, 'earn', v_points_awarded, v_order_total, v_order_ref,
            v_prod_cat, v_traffic_source, 'Points credited on order update'
          );
          UPDATE public.customer_orders SET points_credited = true WHERE id = v_order_id;
        END IF;
      END IF;
    END IF;
  END IF;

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

-- 10. Quick Status / Shipping Update RPC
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
  v_old_active BOOLEAN;
  v_new_active BOOLEAN;
  v_track_url TEXT;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT * INTO v_existing FROM public.customer_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found';
  END IF;

  v_next_order_status := coalesce(nullif(trim(coalesce(p_order_status, '')), ''), v_existing.status);
  v_old_active := (v_existing.status <> 'cancelled');
  v_new_active := (v_next_order_status <> 'cancelled');

  IF v_next_order_status IS DISTINCT FROM v_existing.status THEN
    UPDATE public.customer_orders
    SET
      status = v_next_order_status,
      updated_by = v_admin_email,
      updated_at = now()
    WHERE id = p_order_id;

    INSERT INTO public.hbl_order_status_history (order_id, status_type, old_status, new_status, note, changed_by)
    VALUES (p_order_id, 'order', v_existing.status, v_next_order_status, nullif(trim(coalesce(p_note, '')), ''), v_admin_email);

    IF v_existing.customer_id IS NOT NULL THEN
      IF v_old_active AND NOT v_new_active THEN
        UPDATE public.bee_points_customers
        SET
          total_orders = greatest(0, total_orders - 1),
          total_spent = greatest(0, total_spent - coalesce(v_existing.order_amount, 0)),
          updated_at = now()
        WHERE id = v_existing.customer_id;
      ELSIF NOT v_old_active AND v_new_active THEN
        UPDATE public.bee_points_customers
        SET
          total_orders = total_orders + 1,
          total_spent = total_spent + coalesce(v_existing.order_amount, 0),
          updated_at = now()
        WHERE id = v_existing.customer_id;
      END IF;
    END IF;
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

-- 11. Delete CRM Order RPC (with customer aggregate cleanup)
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

  IF v_existing.customer_id IS NOT NULL AND v_existing.status <> 'cancelled' THEN
    UPDATE public.bee_points_customers
    SET
      total_orders = greatest(0, total_orders - 1),
      total_spent = greatest(0, total_spent - coalesce(v_existing.order_amount, 0)),
      updated_at = now()
    WHERE id = v_existing.customer_id;
  END IF;

  DELETE FROM public.customer_orders WHERE id = p_order_id;
END;
$$;

-- 12. Least-Privilege Function Grants for new CRM RPCs
REVOKE ALL ON FUNCTION public.get_crm_orders() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_crm_orders() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.save_crm_order(JSONB, JSONB, JSONB, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_crm_order(JSONB, JSONB, JSONB, JSONB) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.update_crm_order_status(UUID, TEXT, TEXT, JSONB, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_crm_order_status(UUID, TEXT, TEXT, JSONB, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.delete_crm_order(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_crm_order(UUID) TO authenticated, service_role;

-- 13. Defense-in-depth table grants for new CRM tables
REVOKE ALL ON TABLE public.hbl_order_items, public.hbl_order_shipping, public.hbl_order_status_history FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.hbl_order_items, public.hbl_order_shipping, public.hbl_order_status_history TO authenticated, service_role;
