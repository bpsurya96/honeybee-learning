-- ═══════════════════════════════════════════════════════════════════════════
-- HoneyBee Learning — Forward-Only Audit Remediation Migration
-- Target: Supabase PostgreSQL (https://hoxeqhzremcmgwcdatdf.supabase.co)
-- Safe, idempotent corrective migration preserving all existing data.
-- ═══════════════════════════════════════════════════════════════════════════

-- 1. Harden record_analytics_event:
--    - Event name allowlist
--    - Input length & JSONB metadata size bounds
--    - Per-session event flood limit (200 events/session)
--    - Cap duration_seconds to 0..86400
--    - Fix 2A/2B: Atomic order-independent deduplication; only count 'page_view'
--      and only increment page_count / append pages_visited if event actually inserted.
CREATE OR REPLACE FUNCTION public.record_analytics_event(
  p_event_id TEXT,
  p_session_id TEXT,
  p_visitor_id TEXT,
  p_event_name TEXT,
  p_is_returning BOOLEAN DEFAULT false,
  p_page_path TEXT DEFAULT NULL,
  p_page_title TEXT DEFAULT NULL,
  p_landing_page TEXT DEFAULT NULL,
  p_referrer TEXT DEFAULT NULL,
  p_referrer_domain TEXT DEFAULT NULL,
  p_traffic_source TEXT DEFAULT 'Direct',
  p_utm_source TEXT DEFAULT NULL,
  p_utm_medium TEXT DEFAULT NULL,
  p_utm_campaign TEXT DEFAULT NULL,
  p_utm_content TEXT DEFAULT NULL,
  p_utm_term TEXT DEFAULT NULL,
  p_device_type TEXT DEFAULT 'Desktop',
  p_browser TEXT DEFAULT NULL,
  p_os TEXT DEFAULT NULL,
  p_timezone TEXT DEFAULT NULL,
  p_region_hint TEXT DEFAULT NULL,
  p_duration_seconds INTEGER DEFAULT 0,
  p_product_id TEXT DEFAULT NULL,
  p_product_name TEXT DEFAULT NULL,
  p_product_category TEXT DEFAULT NULL,
  p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_event_id TEXT := left(trim(coalesce(p_event_id, '')), 128);
  v_session_id TEXT := left(trim(coalesce(p_session_id, '')), 64);
  v_visitor_id TEXT := left(trim(coalesce(p_visitor_id, '')), 64);
  v_event_name TEXT := trim(coalesce(p_event_name, ''));
  v_clean_path TEXT := nullif(left(trim(coalesce(p_page_path, '')), 250), '');
  v_is_pv BOOLEAN := (v_event_name = 'page_view');
  v_dur INTEGER := least(86400, greatest(0, coalesce(p_duration_seconds, 0)));
  v_meta JSONB := coalesce(p_metadata, '{}'::jsonb);
  v_inserted_id UUID;
  v_session_ev_count INTEGER;
BEGIN
  IF v_event_id = '' OR v_session_id = '' OR v_visitor_id = '' OR v_event_name = '' THEN
    RETURN;
  END IF;

  -- Strict event allowlist
  IF v_event_name NOT IN (
    'website_opened',
    'page_view',
    'home_page_viewed',
    'product_category_viewed',
    'product_details_viewed',
    'personalisation_started',
    'personalisation_completed',
    'whatsapp_order_clicked',
    'review_page_visited',
    'review_submitted',
    'bee_points_page_visited',
    'bee_points_lookup_performed'
  ) THEN
    RAISE EXCEPTION 'Invalid analytics event name' USING ERRCODE = '22023';
  END IF;

  -- Validate metadata object & size (max 2 KB)
  IF jsonb_typeof(v_meta) <> 'object' OR pg_column_size(v_meta) > 2048 THEN
    RAISE EXCEPTION 'Invalid or oversized metadata payload' USING ERRCODE = '22023';
  END IF;

  -- Ensure session row exists without prematurely incrementing page_count
  INSERT INTO public.analytics_sessions (
    session_id, visitor_id, is_returning, started_at, last_seen_at, duration_seconds,
    landing_page, exit_page, pages_visited, page_count,
    referrer, referrer_domain, traffic_source,
    utm_source, utm_medium, utm_campaign, utm_content, utm_term,
    device_type, browser, os, timezone, region_hint
  )
  VALUES (
    v_session_id,
    v_visitor_id,
    coalesce(p_is_returning, false),
    now(),
    now(),
    v_dur,
    coalesce(nullif(left(trim(coalesce(p_landing_page, '')), 250), ''), v_clean_path, '/'),
    coalesce(v_clean_path, nullif(left(trim(coalesce(p_landing_page, '')), 250), ''), '/'),
    '[]'::jsonb,
    0,
    nullif(left(p_referrer, 300), ''),
    nullif(left(p_referrer_domain, 120), ''),
    coalesce(nullif(left(p_traffic_source, 60), ''), 'Direct'),
    nullif(left(p_utm_source, 100), ''),
    nullif(left(p_utm_medium, 100), ''),
    nullif(left(p_utm_campaign, 120), ''),
    nullif(left(p_utm_content, 120), ''),
    nullif(left(p_utm_term, 120), ''),
    CASE WHEN p_device_type IN ('Mobile', 'Tablet', 'Desktop') THEN p_device_type ELSE 'Desktop' END,
    nullif(left(p_browser, 60), ''),
    nullif(left(p_os, 60), ''),
    nullif(left(p_timezone, 80), ''),
    nullif(left(p_region_hint, 80), '')
  )
  ON CONFLICT (session_id) DO NOTHING;

  -- Per-session flood guard (max 200 events per session)
  SELECT count(*) INTO v_session_ev_count
  FROM public.analytics_events
  WHERE session_id = v_session_id;

  IF v_session_ev_count >= 200 THEN
    RETURN;
  END IF;

  -- Deduplicated insert FIRST; only update session counters if insert succeeded
  INSERT INTO public.analytics_events (
    event_id, session_id, visitor_id, event_name,
    page_path, page_title, product_id, product_name, product_category,
    traffic_source, utm_source, utm_medium, utm_campaign, metadata
  )
  VALUES (
    v_event_id,
    v_session_id,
    v_visitor_id,
    v_event_name,
    v_clean_path,
    nullif(left(p_page_title, 160), ''),
    nullif(left(p_product_id, 80), ''),
    nullif(left(p_product_name, 160), ''),
    nullif(left(p_product_category, 80), ''),
    coalesce(nullif(left(p_traffic_source, 60), ''), 'Direct'),
    nullif(left(p_utm_source, 100), ''),
    nullif(left(p_utm_medium, 100), ''),
    nullif(left(p_utm_campaign, 120), ''),
    v_meta
  )
  ON CONFLICT (event_id) DO NOTHING
  RETURNING id INTO v_inserted_id;

  IF v_inserted_id IS NULL THEN
    -- Duplicate/retried event: do NOT increment session counters or append page history
    RETURN;
  END IF;

  UPDATE public.analytics_sessions
  SET
    last_seen_at = now(),
    duration_seconds = greatest(duration_seconds, v_dur),
    exit_page = coalesce(v_clean_path, exit_page),
    page_count = CASE
      WHEN v_is_pv THEN page_count + 1
      ELSE page_count
    END,
    pages_visited = CASE
      WHEN v_is_pv AND v_clean_path IS NOT NULL AND jsonb_array_length(pages_visited) < 50
        THEN pages_visited || jsonb_build_array(v_clean_path)
      ELSE pages_visited
    END
  WHERE session_id = v_session_id;
END;
$$;

-- 2. Harden update_analytics_heartbeat
CREATE OR REPLACE FUNCTION public.update_analytics_heartbeat(
  p_session_id TEXT,
  p_exit_page TEXT DEFAULT NULL,
  p_duration_seconds INTEGER DEFAULT 0
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_session_id TEXT := left(trim(coalesce(p_session_id, '')), 64);
  v_exit_page TEXT := nullif(left(trim(coalesce(p_exit_page, '')), 250), '');
BEGIN
  IF v_session_id = '' THEN
    RETURN;
  END IF;
  UPDATE public.analytics_sessions
  SET
    last_seen_at = now(),
    exit_page = coalesce(v_exit_page, exit_page),
    duration_seconds = greatest(duration_seconds, least(86400, greatest(0, coalesce(p_duration_seconds, 0))))
  WHERE session_id = v_session_id;
END;
$$;

-- 3. Expand bee_points_transactions tx_type to support refunds, reversals & expirations
DO $$
DECLARE
  v_conname TEXT;
BEGIN
  SELECT conname INTO v_conname
  FROM pg_constraint
  WHERE conrelid = 'public.bee_points_transactions'::regclass
    AND contype = 'c'
    AND pg_get_constraintdef(oid) LIKE '%tx_type%';
  IF v_conname IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.bee_points_transactions DROP CONSTRAINT %I', v_conname);
  END IF;
  ALTER TABLE public.bee_points_transactions
    ADD CONSTRAINT bee_points_transactions_tx_type_check
    CHECK (tx_type IN ('earn', 'redeem', 'adjust', 'refund', 'reversal', 'expired'));
END $$;

-- 4. Add bounds validation on public customer_reviews inserts
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.customer_reviews'::regclass AND conname = 'chk_reviews_rating_range') THEN
    ALTER TABLE public.customer_reviews
      ADD CONSTRAINT chk_reviews_rating_range CHECK (overall_rating >= 1 AND overall_rating <= 5);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.customer_reviews'::regclass AND conname = 'chk_reviews_text_lengths') THEN
    ALTER TABLE public.customer_reviews
      ADD CONSTRAINT chk_reviews_text_lengths CHECK (
        char_length(trim(name)) BETWEEN 1 AND 120
        AND char_length(trim(location)) BETWEEN 1 AND 120
        AND char_length(trim(parent_quote)) BETWEEN 1 AND 2500
        AND pg_column_size(ratings_json) <= 4096
        AND pg_column_size(choices_json) <= 4096
      );
  END IF;
END $$;

-- 5. Fix timezone-aware daily series + update overview & pagination ordering
DROP FUNCTION IF EXISTS public.get_admin_daily_series(TIMESTAMPTZ, TIMESTAMPTZ);
CREATE OR REPLACE FUNCTION public.get_admin_daily_series(
  p_start TIMESTAMPTZ,
  p_end TIMESTAMPTZ,
  p_tz TEXT DEFAULT 'Asia/Kolkata'
)
RETURNS TABLE (
  day DATE,
  sessions BIGINT,
  unique_visitors BIGINT,
  page_views BIGINT,
  product_views BIGINT,
  whatsapp_enquiries BIGINT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tz TEXT := coalesce(nullif(trim(p_tz), ''), 'Asia/Kolkata');
  v_start_d DATE;
  v_end_d DATE;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  BEGIN
    v_start_d := (p_start AT TIME ZONE v_tz)::date;
    v_end_d := ((p_end - interval '1 second') AT TIME ZONE v_tz)::date;
  EXCEPTION WHEN OTHERS THEN
    v_tz := 'Asia/Kolkata';
    v_start_d := (p_start AT TIME ZONE v_tz)::date;
    v_end_d := ((p_end - interval '1 second') AT TIME ZONE v_tz)::date;
  END;

  IF v_end_d < v_start_d THEN
    v_end_d := v_start_d;
  END IF;

  RETURN QUERY
  WITH days AS (
    SELECT generate_series(v_start_d, v_end_d, interval '1 day')::date AS d
  ),
  s AS (
    SELECT (started_at AT TIME ZONE v_tz)::date AS d, count(*) AS cnt, count(DISTINCT visitor_id) AS uniq
    FROM public.analytics_sessions
    WHERE started_at >= p_start AND started_at < p_end
    GROUP BY 1
  ),
  e AS (
    SELECT
      (created_at AT TIME ZONE v_tz)::date AS d,
      count(*) FILTER (WHERE event_name = 'page_view') AS pv,
      count(*) FILTER (WHERE event_name = 'product_details_viewed') AS prod_v,
      count(*) FILTER (WHERE event_name = 'whatsapp_order_clicked') AS wa
    FROM public.analytics_events
    WHERE created_at >= p_start AND created_at < p_end
    GROUP BY 1
  )
  SELECT
    days.d AS day,
    coalesce(s.cnt, 0) AS sessions,
    coalesce(s.uniq, 0) AS unique_visitors,
    coalesce(e.pv, 0) AS page_views,
    coalesce(e.prod_v, 0) AS product_views,
    coalesce(e.wa, 0) AS whatsapp_enquiries
  FROM days
  LEFT JOIN s ON s.d = days.d
  LEFT JOIN e ON e.d = days.d
  ORDER BY days.d ASC;
END;
$$;

-- Fix ordering guarantees inside jsonb_agg for sessions & events pages
CREATE OR REPLACE FUNCTION public.get_admin_sessions_page(
  p_start TIMESTAMPTZ,
  p_end TIMESTAMPTZ,
  p_search TEXT DEFAULT '',
  p_device TEXT DEFAULT 'all',
  p_source TEXT DEFAULT 'all',
  p_visitor_type TEXT DEFAULT 'all',
  p_limit INTEGER DEFAULT 25,
  p_offset INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_total BIGINT;
  v_rows JSONB;
  v_q TEXT := lower(trim(coalesce(p_search, '')));
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT count(*) INTO v_total
  FROM public.analytics_sessions s
  WHERE s.started_at >= p_start AND s.started_at < p_end
    AND (p_device = 'all' OR s.device_type = p_device)
    AND (p_source = 'all' OR s.traffic_source = p_source)
    AND (p_visitor_type = 'all' OR (p_visitor_type = 'new' AND s.is_returning = false) OR (p_visitor_type = 'returning' AND s.is_returning = true))
    AND (v_q = '' OR lower(coalesce(s.landing_page, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(s.traffic_source, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(s.utm_campaign, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(s.referrer_domain, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(s.browser, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(s.os, '')) LIKE '%' || v_q || '%');

  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.started_at DESC), '[]'::jsonb) INTO v_rows
  FROM (
    SELECT s.*
    FROM public.analytics_sessions s
    WHERE s.started_at >= p_start AND s.started_at < p_end
      AND (p_device = 'all' OR s.device_type = p_device)
      AND (p_source = 'all' OR s.traffic_source = p_source)
      AND (p_visitor_type = 'all' OR (p_visitor_type = 'new' AND s.is_returning = false) OR (p_visitor_type = 'returning' AND s.is_returning = true))
      AND (v_q = '' OR lower(coalesce(s.landing_page, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(s.traffic_source, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(s.utm_campaign, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(s.referrer_domain, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(s.browser, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(s.os, '')) LIKE '%' || v_q || '%')
    ORDER BY s.started_at DESC
    LIMIT least(100, greatest(1, coalesce(p_limit, 25)))
    OFFSET greatest(0, coalesce(p_offset, 0))
  ) t;

  RETURN jsonb_build_object('total', v_total, 'rows', v_rows);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_admin_events_page(
  p_start TIMESTAMPTZ,
  p_end TIMESTAMPTZ,
  p_event_name TEXT DEFAULT 'all',
  p_search TEXT DEFAULT '',
  p_limit INTEGER DEFAULT 30,
  p_offset INTEGER DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_total BIGINT;
  v_rows JSONB;
  v_q TEXT := lower(trim(coalesce(p_search, '')));
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT count(*) INTO v_total
  FROM public.analytics_events e
  WHERE e.created_at >= p_start AND e.created_at < p_end
    AND (p_event_name = 'all' OR e.event_name = p_event_name)
    AND (v_q = '' OR lower(coalesce(e.event_name, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(e.page_path, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(e.product_name, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(e.traffic_source, '')) LIKE '%' || v_q || '%');

  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.created_at DESC), '[]'::jsonb) INTO v_rows
  FROM (
    SELECT e.*
    FROM public.analytics_events e
    WHERE e.created_at >= p_start AND e.created_at < p_end
      AND (p_event_name = 'all' OR e.event_name = p_event_name)
      AND (v_q = '' OR lower(coalesce(e.event_name, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(e.page_path, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(e.product_name, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(e.traffic_source, '')) LIKE '%' || v_q || '%')
    ORDER BY e.created_at DESC
    LIMIT least(100, greatest(1, coalesce(p_limit, 30)))
    OFFSET greatest(0, coalesce(p_offset, 0))
  ) t;

  RETURN jsonb_build_object('total', v_total, 'rows', v_rows);
END;
$$;

-- 6. Database-side Bee Points Aggregation, Pagination, Customer Profile & Atomic Transaction RPCs (2E)
CREATE OR REPLACE FUNCTION public.get_bee_points_summary()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  RETURN jsonb_build_object(
    'total_customers', (SELECT count(*) FROM public.bee_points_customers),
    'total_outstanding_points', (SELECT coalesce(sum(points), 0) FROM public.bee_points_customers),
    'total_legacy_orders', (SELECT coalesce(sum(total_orders), 0) FROM public.bee_points_customers),
    'total_legacy_spent', (SELECT coalesce(sum(total_spent), 0) FROM public.bee_points_customers),
    'total_transactions', (SELECT count(*) FROM public.bee_points_transactions),
    'total_points_issued', (SELECT coalesce(sum(points_delta), 0) FROM public.bee_points_transactions WHERE tx_type = 'earn'),
    'total_points_redeemed', (SELECT coalesce(sum(abs(points_delta)), 0) FROM public.bee_points_transactions WHERE tx_type = 'redeem'),
    'total_points_reversed', (SELECT coalesce(sum(abs(points_delta)), 0) FROM public.bee_points_transactions WHERE tx_type IN ('refund', 'reversal')),
    'total_points_expired', (SELECT coalesce(sum(abs(points_delta)), 0) FROM public.bee_points_transactions WHERE tx_type = 'expired'),
    'earn_tx_count', (SELECT count(*) FROM public.bee_points_transactions WHERE tx_type = 'earn'),
    'redeem_tx_count', (SELECT count(*) FROM public.bee_points_transactions WHERE tx_type = 'redeem'),
    'avg_points_per_order', (
      SELECT CASE
        WHEN count(*) FILTER (WHERE tx_type = 'earn') > 0
          THEN round(avg(points_delta) FILTER (WHERE tx_type = 'earn'))
        ELSE NULL
      END
      FROM public.bee_points_transactions
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_bee_points_transactions_page(
  p_start TIMESTAMPTZ,
  p_end TIMESTAMPTZ,
  p_tx_type TEXT DEFAULT 'all',
  p_search TEXT DEFAULT '',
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
  v_total BIGINT;
  v_rows JSONB;
  v_q TEXT := lower(trim(coalesce(p_search, '')));
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT count(*) INTO v_total
  FROM public.bee_points_transactions t
  LEFT JOIN public.bee_points_customers c ON c.id = t.customer_id
  WHERE t.created_at >= p_start AND t.created_at < p_end
    AND (p_tx_type = 'all' OR t.tx_type = p_tx_type)
    AND (v_q = '' OR lower(coalesce(c.name, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(t.order_ref, '')) LIKE '%' || v_q || '%'
         OR lower(coalesce(t.notes, '')) LIKE '%' || v_q || '%');

  SELECT coalesce(jsonb_agg(row_to_json(x) ORDER BY x.created_at DESC), '[]'::jsonb) INTO v_rows
  FROM (
    SELECT
      t.*,
      coalesce(c.name, 'Unknown') AS customer_name
    FROM public.bee_points_transactions t
    LEFT JOIN public.bee_points_customers c ON c.id = t.customer_id
    WHERE t.created_at >= p_start AND t.created_at < p_end
      AND (p_tx_type = 'all' OR t.tx_type = p_tx_type)
      AND (v_q = '' OR lower(coalesce(c.name, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(t.order_ref, '')) LIKE '%' || v_q || '%'
           OR lower(coalesce(t.notes, '')) LIKE '%' || v_q || '%')
    ORDER BY t.created_at DESC
    LIMIT least(100, greatest(1, coalesce(p_limit, 15)))
    OFFSET greatest(0, coalesce(p_offset, 0))
  ) x;

  RETURN jsonb_build_object('total', v_total, 'rows', v_rows);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_customer_profile_details(p_customer_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_orders JSONB;
  v_txs JSONB;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT coalesce(jsonb_agg(row_to_json(o) ORDER BY o.ordered_at DESC), '[]'::jsonb) INTO v_orders
  FROM (
    SELECT * FROM public.customer_orders
    WHERE customer_id = p_customer_id
    ORDER BY ordered_at DESC
    LIMIT 100
  ) o;

  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.created_at DESC), '[]'::jsonb) INTO v_txs
  FROM (
    SELECT * FROM public.bee_points_transactions
    WHERE customer_id = p_customer_id
    ORDER BY created_at DESC
    LIMIT 100
  ) t;

  RETURN jsonb_build_object('orders', v_orders, 'transactions', v_txs);
END;
$$;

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
      product_id, product_name, product_category, quantity,
      order_amount, points_earned, traffic_source, notes
    )
    VALUES (
      v_order_ref, v_cust.id, v_cust.name, v_cust.mobile,
      nullif(p_product_id, ''), coalesce(nullif(p_product_name, ''), 'Custom / General Order'),
      coalesce(nullif(p_product_category, ''), 'Custom Order'),
      greatest(1, coalesce(p_quantity, 1)),
      v_amt, greatest(0, v_delta), nullif(p_traffic_source, ''), nullif(p_notes, '')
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

-- 7. Least-Privilege Function Grants:
--    Revoke PUBLIC & anon execute from ALL admin-only functions!
REVOKE ALL ON FUNCTION public.is_hbl_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_hbl_admin() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_admin_overview_metrics(TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_overview_metrics(TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_admin_daily_series(TIMESTAMPTZ, TIMESTAMPTZ, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_daily_series(TIMESTAMPTZ, TIMESTAMPTZ, TEXT) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_admin_product_stats(TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_product_stats(TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_admin_marketing_stats(TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_marketing_stats(TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_admin_sessions_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_sessions_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_admin_events_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_events_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, INTEGER) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_bee_points_summary() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_bee_points_summary() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_bee_points_transactions_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_bee_points_transactions_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, INTEGER) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_customer_profile_details(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_customer_profile_details(UUID) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.record_bee_points_transaction(UUID, TEXT, INTEGER, NUMERIC, TEXT, TEXT, TEXT, INTEGER, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_bee_points_transaction(UUID, TEXT, INTEGER, NUMERIC, TEXT, TEXT, TEXT, INTEGER, TEXT, TEXT) TO authenticated, service_role;

-- Keep ONLY intentional public RPCs executable by anon + authenticated:
REVOKE ALL ON FUNCTION public.record_analytics_event(TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.record_analytics_event(TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER, TEXT, TEXT, TEXT, JSONB) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.update_analytics_heartbeat(TEXT, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_analytics_heartbeat(TEXT, TEXT, INTEGER) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_bee_points_leaderboard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_bee_points_leaderboard() TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.lookup_bee_points(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.lookup_bee_points(TEXT) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_approved_reviews(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_approved_reviews(INTEGER) TO anon, authenticated, service_role;

-- 8. Scope Admin RLS Policies to TO authenticated
--    Because is_hbl_admin() execute was revoked from anon/PUBLIC above,
--    policies defaulting to PUBLIC would raise "42501 permission denied for function is_hbl_admin"
--    even on public anonymous operations such as customer_reviews pending INSERTs.
DROP POLICY IF EXISTS "Admin read analytics_sessions" ON public.analytics_sessions;
CREATE POLICY "Admin read analytics_sessions"
  ON public.analytics_sessions
  FOR SELECT
  TO authenticated
  USING (public.is_hbl_admin());

DROP POLICY IF EXISTS "Admin read analytics_events" ON public.analytics_events;
CREATE POLICY "Admin read analytics_events"
  ON public.analytics_events
  FOR SELECT
  TO authenticated
  USING (public.is_hbl_admin());

DROP POLICY IF EXISTS "Admin full access analytics_settings" ON public.analytics_settings;
CREATE POLICY "Admin full access analytics_settings"
  ON public.analytics_settings
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

DROP POLICY IF EXISTS "Admin full access bee_points_customers" ON public.bee_points_customers;
CREATE POLICY "Admin full access bee_points_customers"
  ON public.bee_points_customers
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

DROP POLICY IF EXISTS "Admin full access bp_transactions" ON public.bee_points_transactions;
CREATE POLICY "Admin full access bp_transactions"
  ON public.bee_points_transactions
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

DROP POLICY IF EXISTS "Admin full access customer_orders" ON public.customer_orders;
CREATE POLICY "Admin full access customer_orders"
  ON public.customer_orders
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

DROP POLICY IF EXISTS "Admin full access customer_reviews" ON public.customer_reviews;
CREATE POLICY "Admin full access customer_reviews"
  ON public.customer_reviews
  FOR ALL
  TO authenticated
  USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

DROP POLICY IF EXISTS "Public insert pending review" ON public.customer_reviews;
CREATE POLICY "Public insert pending review"
  ON public.customer_reviews
  FOR INSERT
  TO anon, authenticated
  WITH CHECK (status = 'pending');
