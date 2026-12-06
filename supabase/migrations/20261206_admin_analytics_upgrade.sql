-- ═══════════════════════════════════════════════════════════════════════════
-- HoneyBee Learning — Admin Dashboard & Customer Analytics Schema Migration
-- Target: Supabase PostgreSQL (https://hoxeqhzremcmgwcdatdf.supabase.co)
-- Run once in Supabase Dashboard → SQL Editor
-- ═══════════════════════════════════════════════════════════════════════════

-- 1. Admin Allowlist & Authorization Helper
CREATE TABLE IF NOT EXISTS public.admin_allowlist (
  email TEXT PRIMARY KEY,
  role TEXT NOT NULL DEFAULT 'owner',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.admin_allowlist (email, role)
VALUES
  ('bpsurya96@gmail.com', 'owner'),
  ('honeybeelearning@gmail.com', 'admin'),
  ('natcha@honeybeelearning.co', 'admin')
ON CONFLICT (email) DO NOTHING;

ALTER TABLE public.admin_allowlist ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin read allowlist" ON public.admin_allowlist;
CREATE POLICY "Admin read allowlist" ON public.admin_allowlist
  FOR SELECT USING (
    auth.role() = 'authenticated'
    AND lower(email) = lower(coalesce(auth.jwt()->>'email', ''))
  );

CREATE OR REPLACE FUNCTION public.is_hbl_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT auth.role() = 'authenticated'
    AND EXISTS (
      SELECT 1
      FROM public.admin_allowlist a
      WHERE lower(a.email) = lower(coalesce(auth.jwt()->>'email', ''))
    );
$$;

-- 2. Existing Bee Points Table (ensure present + tighten RLS with safe public RPCs)
CREATE TABLE IF NOT EXISTS public.bee_points_customers (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  name TEXT NOT NULL,
  mobile TEXT UNIQUE NOT NULL,
  points INTEGER NOT NULL DEFAULT 0,
  total_orders INTEGER NOT NULL DEFAULT 0,
  total_spent NUMERIC(10,2) NOT NULL DEFAULT 0,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.bee_points_customers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public read" ON public.bee_points_customers;
DROP POLICY IF EXISTS "Auth users can write" ON public.bee_points_customers;
DROP POLICY IF EXISTS "Admin full access bee_points_customers" ON public.bee_points_customers;

CREATE POLICY "Admin full access bee_points_customers" ON public.bee_points_customers
  FOR ALL USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- Safe public RPC for Bee Points Leaderboard (no mobile numbers exposed)
CREATE OR REPLACE FUNCTION public.get_bee_points_leaderboard()
RETURNS TABLE (
  masked_name TEXT,
  points INTEGER,
  total_orders INTEGER
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    CASE
      WHEN position(' ' in trim(name)) > 0 THEN
        split_part(trim(name), ' ', 1) || ' ' || left(split_part(trim(name), ' ', 2), 1) || '.'
      ELSE trim(name)
    END AS masked_name,
    points,
    total_orders
  FROM public.bee_points_customers
  ORDER BY points DESC
  LIMIT 5;
$$;

-- Safe public RPC for single-customer Bee Points lookup by 10-digit mobile
CREATE OR REPLACE FUNCTION public.lookup_bee_points(p_mobile TEXT)
RETURNS TABLE (
  name TEXT,
  points INTEGER,
  total_orders INTEGER,
  total_spent NUMERIC
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT name, points, total_orders, total_spent
  FROM public.bee_points_customers
  WHERE mobile = regexp_replace(coalesce(p_mobile, ''), '[^0-9]', '', 'g')
    AND length(regexp_replace(coalesce(p_mobile, ''), '[^0-9]', '', 'g')) = 10
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.get_bee_points_leaderboard() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lookup_bee_points(TEXT) TO anon, authenticated;

-- 3. Analytics Sessions Table
CREATE TABLE IF NOT EXISTS public.analytics_sessions (
  session_id TEXT PRIMARY KEY,
  visitor_id TEXT NOT NULL,
  is_returning BOOLEAN NOT NULL DEFAULT false,
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  duration_seconds INTEGER NOT NULL DEFAULT 0,
  landing_page TEXT,
  exit_page TEXT,
  pages_visited JSONB NOT NULL DEFAULT '[]'::jsonb,
  page_count INTEGER NOT NULL DEFAULT 1,
  referrer TEXT,
  referrer_domain TEXT,
  traffic_source TEXT NOT NULL DEFAULT 'Direct',
  utm_source TEXT,
  utm_medium TEXT,
  utm_campaign TEXT,
  utm_content TEXT,
  utm_term TEXT,
  device_type TEXT NOT NULL DEFAULT 'Desktop',
  browser TEXT,
  os TEXT,
  timezone TEXT,
  region_hint TEXT
);

CREATE INDEX IF NOT EXISTS idx_analytics_sessions_started_at ON public.analytics_sessions (started_at DESC);
CREATE INDEX IF NOT EXISTS idx_analytics_sessions_visitor_id ON public.analytics_sessions (visitor_id);
CREATE INDEX IF NOT EXISTS idx_analytics_sessions_source ON public.analytics_sessions (traffic_source);
CREATE INDEX IF NOT EXISTS idx_analytics_sessions_device ON public.analytics_sessions (device_type);

ALTER TABLE public.analytics_sessions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin read analytics_sessions" ON public.analytics_sessions;
CREATE POLICY "Admin read analytics_sessions" ON public.analytics_sessions
  FOR SELECT USING (public.is_hbl_admin());

-- 4. Analytics Events Table (preserve any incompatible legacy table if present)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'analytics_events'
  ) AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'analytics_events' AND column_name = 'visitor_id'
  ) THEN
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = 'analytics_events_legacy'
    ) THEN
      ALTER TABLE public.analytics_events RENAME TO analytics_events_legacy;
    ELSE
      DROP TABLE public.analytics_events;
    END IF;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.analytics_events (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  event_id TEXT UNIQUE NOT NULL,
  session_id TEXT NOT NULL REFERENCES public.analytics_sessions(session_id) ON DELETE CASCADE,
  visitor_id TEXT NOT NULL,
  event_name TEXT NOT NULL,
  page_path TEXT,
  page_title TEXT,
  product_id TEXT,
  product_name TEXT,
  product_category TEXT,
  traffic_source TEXT,
  utm_source TEXT,
  utm_medium TEXT,
  utm_campaign TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_analytics_events_created_at ON public.analytics_events (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_analytics_events_name ON public.analytics_events (event_name);
CREATE INDEX IF NOT EXISTS idx_analytics_events_product ON public.analytics_events (product_id);
CREATE INDEX IF NOT EXISTS idx_analytics_events_session ON public.analytics_events (session_id);
CREATE INDEX IF NOT EXISTS idx_analytics_events_visitor ON public.analytics_events (visitor_id);

ALTER TABLE public.analytics_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin read analytics_events" ON public.analytics_events;
CREATE POLICY "Admin read analytics_events" ON public.analytics_events
  FOR SELECT USING (public.is_hbl_admin());

-- 5. Atomic Deduplicated Tracking RPC (public write-only without giving anon SELECT)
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
  v_clean_path TEXT := nullif(trim(coalesce(p_page_path, '')), '');
  v_is_pv BOOLEAN := (p_event_name = 'page_view');
BEGIN
  IF coalesce(trim(p_event_id), '') = ''
     OR coalesce(trim(p_session_id), '') = ''
     OR coalesce(trim(p_visitor_id), '') = ''
     OR coalesce(trim(p_event_name), '') = '' THEN
    RETURN;
  END IF;

  INSERT INTO public.analytics_sessions (
    session_id, visitor_id, is_returning, started_at, last_seen_at, duration_seconds,
    landing_page, exit_page, pages_visited, page_count,
    referrer, referrer_domain, traffic_source,
    utm_source, utm_medium, utm_campaign, utm_content, utm_term,
    device_type, browser, os, timezone, region_hint
  )
  VALUES (
    p_session_id,
    p_visitor_id,
    coalesce(p_is_returning, false),
    now(),
    now(),
    greatest(0, coalesce(p_duration_seconds, 0)),
    coalesce(p_landing_page, v_clean_path, '/'),
    coalesce(v_clean_path, p_landing_page, '/'),
    CASE WHEN v_clean_path IS NOT NULL THEN jsonb_build_array(v_clean_path) ELSE '[]'::jsonb END,
    1,
    nullif(p_referrer, ''),
    nullif(p_referrer_domain, ''),
    coalesce(nullif(p_traffic_source, ''), 'Direct'),
    nullif(p_utm_source, ''),
    nullif(p_utm_medium, ''),
    nullif(p_utm_campaign, ''),
    nullif(p_utm_content, ''),
    nullif(p_utm_term, ''),
    coalesce(nullif(p_device_type, ''), 'Desktop'),
    nullif(p_browser, ''),
    nullif(p_os, ''),
    nullif(p_timezone, ''),
    nullif(p_region_hint, '')
  )
  ON CONFLICT (session_id) DO UPDATE SET
    last_seen_at = now(),
    duration_seconds = greatest(public.analytics_sessions.duration_seconds, greatest(0, coalesce(p_duration_seconds, 0))),
    exit_page = coalesce(v_clean_path, public.analytics_sessions.exit_page),
    page_count = CASE
      WHEN v_is_pv THEN public.analytics_sessions.page_count + 1
      ELSE public.analytics_sessions.page_count
    END,
    pages_visited = CASE
      WHEN v_is_pv AND v_clean_path IS NOT NULL AND jsonb_array_length(public.analytics_sessions.pages_visited) < 50
        THEN public.analytics_sessions.pages_visited || jsonb_build_array(v_clean_path)
      ELSE public.analytics_sessions.pages_visited
    END;

  INSERT INTO public.analytics_events (
    event_id, session_id, visitor_id, event_name,
    page_path, page_title, product_id, product_name, product_category,
    traffic_source, utm_source, utm_medium, utm_campaign, metadata
  )
  VALUES (
    p_event_id,
    p_session_id,
    p_visitor_id,
    p_event_name,
    v_clean_path,
    nullif(p_page_title, ''),
    nullif(p_product_id, ''),
    nullif(p_product_name, ''),
    nullif(p_product_category, ''),
    coalesce(nullif(p_traffic_source, ''), 'Direct'),
    nullif(p_utm_source, ''),
    nullif(p_utm_medium, ''),
    nullif(p_utm_campaign, ''),
    coalesce(p_metadata, '{}'::jsonb)
  )
  ON CONFLICT (event_id) DO NOTHING;
END;
$$;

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
BEGIN
  IF coalesce(trim(p_session_id), '') = '' THEN
    RETURN;
  END IF;
  UPDATE public.analytics_sessions
  SET
    last_seen_at = now(),
    exit_page = coalesce(nullif(trim(coalesce(p_exit_page, '')), ''), exit_page),
    duration_seconds = greatest(duration_seconds, least(86400, greatest(0, coalesce(p_duration_seconds, 0))))
  WHERE session_id = p_session_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.record_analytics_event(
  TEXT, TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT,
  TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, INTEGER,
  TEXT, TEXT, TEXT, JSONB
) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_analytics_heartbeat(TEXT, TEXT, INTEGER) TO anon, authenticated;

-- 6. Bee Points Transactions Ledger
CREATE TABLE IF NOT EXISTS public.bee_points_transactions (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  customer_id UUID NOT NULL REFERENCES public.bee_points_customers(id) ON DELETE CASCADE,
  tx_type TEXT NOT NULL CHECK (tx_type IN ('earn', 'redeem', 'adjust')),
  points_delta INTEGER NOT NULL,
  order_amount NUMERIC(10,2) NOT NULL DEFAULT 0,
  order_ref TEXT,
  product_category TEXT,
  traffic_source TEXT,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_bp_tx_customer ON public.bee_points_transactions (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_bp_tx_created ON public.bee_points_transactions (created_at DESC);

ALTER TABLE public.bee_points_transactions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin full access bp_transactions" ON public.bee_points_transactions;
CREATE POLICY "Admin full access bp_transactions" ON public.bee_points_transactions
  FOR ALL USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- 7. Confirmed Customer Orders Ledger (separate from WhatsApp enquiries!)
CREATE TABLE IF NOT EXISTS public.customer_orders (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  order_ref TEXT UNIQUE NOT NULL,
  customer_id UUID REFERENCES public.bee_points_customers(id) ON DELETE SET NULL,
  customer_name TEXT NOT NULL,
  customer_mobile TEXT,
  product_id TEXT,
  product_name TEXT,
  product_category TEXT,
  quantity INTEGER NOT NULL DEFAULT 1,
  order_amount NUMERIC(10,2) NOT NULL DEFAULT 0,
  points_earned INTEGER NOT NULL DEFAULT 0,
  points_redeemed INTEGER NOT NULL DEFAULT 0,
  traffic_source TEXT,
  utm_campaign TEXT,
  status TEXT NOT NULL DEFAULT 'confirmed' CHECK (status IN ('confirmed', 'in_progress', 'dispatched', 'delivered', 'cancelled')),
  notes TEXT,
  ordered_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_orders_ordered_at ON public.customer_orders (ordered_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_customer_id ON public.customer_orders (customer_id);
CREATE INDEX IF NOT EXISTS idx_orders_product_id ON public.customer_orders (product_id);

ALTER TABLE public.customer_orders ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin full access customer_orders" ON public.customer_orders;
CREATE POLICY "Admin full access customer_orders" ON public.customer_orders
  FOR ALL USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- 8. Customer Reviews Table (persists write-review.astro submissions with moderation)
CREATE TABLE IF NOT EXISTS public.customer_reviews (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  name TEXT NOT NULL,
  location TEXT NOT NULL,
  phone TEXT,
  child_info TEXT,
  category TEXT NOT NULL,
  product_id TEXT,
  product_name TEXT,
  overall_rating NUMERIC(3,2) NOT NULL DEFAULT 5,
  ratings_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  choices_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  open_feedback TEXT,
  parent_quote TEXT NOT NULL,
  media_link TEXT,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_reviews_created_at ON public.customer_reviews (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reviews_status ON public.customer_reviews (status);

ALTER TABLE public.customer_reviews ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public insert pending review" ON public.customer_reviews;
CREATE POLICY "Public insert pending review" ON public.customer_reviews
  FOR INSERT WITH CHECK (status = 'pending');

DROP POLICY IF EXISTS "Admin full access customer_reviews" ON public.customer_reviews;
CREATE POLICY "Admin full access customer_reviews" ON public.customer_reviews
  FOR ALL USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- Safe public RPC for approved reviews (excludes phone number!)
CREATE OR REPLACE FUNCTION public.get_approved_reviews(p_limit INTEGER DEFAULT 50)
RETURNS TABLE (
  id UUID,
  name TEXT,
  location TEXT,
  category TEXT,
  product_name TEXT,
  overall_rating NUMERIC,
  parent_quote TEXT,
  created_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT id, name, location, category, product_name, overall_rating, parent_quote, created_at
  FROM public.customer_reviews
  WHERE status = 'approved'
  ORDER BY created_at DESC
  LIMIT least(100, greatest(1, coalesce(p_limit, 50)));
$$;

GRANT EXECUTE ON FUNCTION public.get_approved_reviews(INTEGER) TO anon, authenticated;

-- 9. Admin Settings Table
CREATE TABLE IF NOT EXISTS public.analytics_settings (
  key TEXT PRIMARY KEY,
  value JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.analytics_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admin full access analytics_settings" ON public.analytics_settings;
CREATE POLICY "Admin full access analytics_settings" ON public.analytics_settings
  FOR ALL USING (public.is_hbl_admin())
  WITH CHECK (public.is_hbl_admin());

-- 10. Server-side Aggregated Dashboard RPCs (Admin Only)
CREATE OR REPLACE FUNCTION public.get_admin_overview_metrics(
  p_start TIMESTAMPTZ,
  p_end TIMESTAMPTZ,
  p_prev_start TIMESTAMPTZ,
  p_prev_end TIMESTAMPTZ
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cur JSONB;
  v_prev JSONB;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT jsonb_build_object(
    'sessions', (SELECT count(*) FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end),
    'unique_visitors', (SELECT count(DISTINCT visitor_id) FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end),
    'new_visitors', (SELECT count(DISTINCT visitor_id) FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end AND is_returning = false),
    'returning_visitors', (SELECT count(DISTINCT visitor_id) FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end AND is_returning = true),
    'avg_duration_sec', (SELECT coalesce(round(avg(duration_seconds)), 0) FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end),
    'avg_pages_per_session', (SELECT coalesce(round(avg(page_count)::numeric, 2), 0) FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end),
    'page_views', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'page_view'),
    'website_opened', (SELECT count(DISTINCT session_id) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'website_opened'),
    'home_page_viewed', (SELECT count(DISTINCT session_id) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'home_page_viewed'),
    'category_viewed', (SELECT count(DISTINCT session_id) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'product_category_viewed'),
    'product_views', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'product_details_viewed'),
    'product_view_sessions', (SELECT count(DISTINCT session_id) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'product_details_viewed'),
    'personalisation_started', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'personalisation_started'),
    'personalisation_sessions', (SELECT count(DISTINCT session_id) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'personalisation_started'),
    'personalisation_completed', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'personalisation_completed'),
    'whatsapp_enquiries', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'whatsapp_order_clicked'),
    'whatsapp_sessions', (SELECT count(DISTINCT session_id) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'whatsapp_order_clicked'),
    'review_page_visited', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'review_page_visited'),
    'review_submitted_events', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'review_submitted'),
    'bee_points_page_visited', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'bee_points_page_visited'),
    'bee_points_lookup_performed', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_start AND created_at < p_end AND event_name = 'bee_points_lookup_performed'),
    'reviews_received', (SELECT count(*) FROM public.customer_reviews WHERE created_at >= p_start AND created_at < p_end),
    'confirmed_orders', (SELECT count(*) FROM public.customer_orders WHERE ordered_at >= p_start AND ordered_at < p_end AND status <> 'cancelled'),
    'confirmed_order_sessions', (SELECT count(DISTINCT coalesce(customer_mobile, id::text)) FROM public.customer_orders WHERE ordered_at >= p_start AND ordered_at < p_end AND status <> 'cancelled'),
    'confirmed_revenue', (SELECT coalesce(sum(order_amount), 0) FROM public.customer_orders WHERE ordered_at >= p_start AND ordered_at < p_end AND status <> 'cancelled'),
    'points_issued', (SELECT coalesce(sum(points_delta), 0) FROM public.bee_points_transactions WHERE created_at >= p_start AND created_at < p_end AND tx_type = 'earn'),
    'points_redeemed', (SELECT coalesce(sum(abs(points_delta)), 0) FROM public.bee_points_transactions WHERE created_at >= p_start AND created_at < p_end AND tx_type = 'redeem')
  ) INTO v_cur;

  SELECT jsonb_build_object(
    'sessions', (SELECT count(*) FROM public.analytics_sessions WHERE started_at >= p_prev_start AND started_at < p_prev_end),
    'unique_visitors', (SELECT count(DISTINCT visitor_id) FROM public.analytics_sessions WHERE started_at >= p_prev_start AND started_at < p_prev_end),
    'new_visitors', (SELECT count(DISTINCT visitor_id) FROM public.analytics_sessions WHERE started_at >= p_prev_start AND started_at < p_prev_end AND is_returning = false),
    'returning_visitors', (SELECT count(DISTINCT visitor_id) FROM public.analytics_sessions WHERE started_at >= p_prev_start AND started_at < p_prev_end AND is_returning = true),
    'page_views', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_prev_start AND created_at < p_prev_end AND event_name = 'page_view'),
    'product_views', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_prev_start AND created_at < p_prev_end AND event_name = 'product_details_viewed'),
    'whatsapp_enquiries', (SELECT count(*) FROM public.analytics_events WHERE created_at >= p_prev_start AND created_at < p_prev_end AND event_name = 'whatsapp_order_clicked'),
    'reviews_received', (SELECT count(*) FROM public.customer_reviews WHERE created_at >= p_prev_start AND created_at < p_prev_end),
    'confirmed_orders', (SELECT count(*) FROM public.customer_orders WHERE ordered_at >= p_prev_start AND ordered_at < p_prev_end AND status <> 'cancelled'),
    'confirmed_revenue', (SELECT coalesce(sum(order_amount), 0) FROM public.customer_orders WHERE ordered_at >= p_prev_start AND ordered_at < p_prev_end AND status <> 'cancelled'),
    'points_issued', (SELECT coalesce(sum(points_delta), 0) FROM public.bee_points_transactions WHERE created_at >= p_prev_start AND created_at < p_prev_end AND tx_type = 'earn'),
    'points_redeemed', (SELECT coalesce(sum(abs(points_delta)), 0) FROM public.bee_points_transactions WHERE created_at >= p_prev_start AND created_at < p_prev_end AND tx_type = 'redeem')
  ) INTO v_prev;

  RETURN jsonb_build_object('current', v_cur, 'previous', v_prev);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_admin_daily_series(p_start TIMESTAMPTZ, p_end TIMESTAMPTZ)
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
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  RETURN QUERY
  WITH days AS (
    SELECT generate_series(p_start::date, (p_end - interval '1 second')::date, interval '1 day')::date AS d
  ),
  s AS (
    SELECT started_at::date AS d, count(*) AS cnt, count(DISTINCT visitor_id) AS uniq
    FROM public.analytics_sessions
    WHERE started_at >= p_start AND started_at < p_end
    GROUP BY 1
  ),
  e AS (
    SELECT
      created_at::date AS d,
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

CREATE OR REPLACE FUNCTION public.get_admin_product_stats(p_start TIMESTAMPTZ, p_end TIMESTAMPTZ)
RETURNS TABLE (
  product_id TEXT,
  product_name TEXT,
  product_category TEXT,
  views BIGINT,
  unique_visitors BIGINT,
  personalisation_attempts BIGINT,
  whatsapp_enquiries BIGINT,
  confirmed_orders BIGINT,
  confirmed_revenue NUMERIC
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  RETURN QUERY
  WITH ev AS (
    SELECT
      coalesce(nullif(e.product_id, ''), 'unknown') AS pid,
      max(nullif(e.product_name, '')) AS pname,
      max(nullif(e.product_category, '')) AS pcat,
      count(*) FILTER (WHERE e.event_name = 'product_details_viewed') AS v_cnt,
      count(DISTINCT e.visitor_id) FILTER (WHERE e.event_name = 'product_details_viewed') AS uniq_cnt,
      count(*) FILTER (WHERE e.event_name = 'personalisation_started') AS pers_cnt,
      count(*) FILTER (WHERE e.event_name = 'whatsapp_order_clicked') AS wa_cnt
    FROM public.analytics_events e
    WHERE e.created_at >= p_start AND e.created_at < p_end
      AND e.product_id IS NOT NULL AND e.product_id <> ''
    GROUP BY 1
  ),
  ord AS (
    SELECT
      coalesce(nullif(o.product_id, ''), 'unknown') AS pid,
      max(nullif(o.product_name, '')) AS pname,
      max(nullif(o.product_category, '')) AS pcat,
      count(*) AS ord_cnt,
      coalesce(sum(o.order_amount), 0) AS rev
    FROM public.customer_orders o
    WHERE o.ordered_at >= p_start AND o.ordered_at < p_end
      AND o.status <> 'cancelled'
      AND o.product_id IS NOT NULL AND o.product_id <> ''
    GROUP BY 1
  )
  SELECT
    coalesce(ev.pid, ord.pid) AS product_id,
    coalesce(ev.pname, ord.pname) AS product_name,
    coalesce(ev.pcat, ord.pcat) AS product_category,
    coalesce(ev.v_cnt, 0) AS views,
    coalesce(ev.uniq_cnt, 0) AS unique_visitors,
    coalesce(ev.pers_cnt, 0) AS personalisation_attempts,
    coalesce(ev.wa_cnt, 0) AS whatsapp_enquiries,
    coalesce(ord.ord_cnt, 0) AS confirmed_orders,
    coalesce(ord.rev, 0) AS confirmed_revenue
  FROM ev
  FULL OUTER JOIN ord ON ev.pid = ord.pid;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_admin_marketing_stats(p_start TIMESTAMPTZ, p_end TIMESTAMPTZ)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_sources JSONB;
  v_campaigns JSONB;
  v_devices JSONB;
  v_browsers JSONB;
  v_os JSONB;
  v_regions JSONB;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_sources
  FROM (
    WITH s AS (
      SELECT coalesce(nullif(traffic_source, ''), 'Direct') AS source,
             count(*) AS visits,
             count(DISTINCT visitor_id) AS visitors
      FROM public.analytics_sessions
      WHERE started_at >= p_start AND started_at < p_end
      GROUP BY 1
    ),
    e AS (
      SELECT coalesce(nullif(traffic_source, ''), 'Direct') AS source,
             count(*) FILTER (WHERE event_name = 'product_details_viewed') AS product_views,
             count(*) FILTER (WHERE event_name = 'whatsapp_order_clicked') AS whatsapp_enquiries
      FROM public.analytics_events
      WHERE created_at >= p_start AND created_at < p_end
      GROUP BY 1
    ),
    o AS (
      SELECT coalesce(nullif(traffic_source, ''), 'Direct') AS source,
             count(*) AS confirmed_orders,
             coalesce(sum(order_amount), 0) AS revenue
      FROM public.customer_orders
      WHERE ordered_at >= p_start AND ordered_at < p_end AND status <> 'cancelled'
      GROUP BY 1
    )
    SELECT
      coalesce(s.source, e.source, o.source) AS source,
      coalesce(s.visits, 0) AS visits,
      coalesce(s.visitors, 0) AS visitors,
      coalesce(e.product_views, 0) AS product_views,
      coalesce(e.whatsapp_enquiries, 0) AS whatsapp_enquiries,
      coalesce(o.confirmed_orders, 0) AS confirmed_orders,
      coalesce(o.revenue, 0) AS revenue
    FROM s
    FULL OUTER JOIN e ON s.source = e.source
    FULL OUTER JOIN o ON coalesce(s.source, e.source) = o.source
    ORDER BY visitors DESC, visits DESC
  ) t;

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_campaigns
  FROM (
    WITH cs AS (
      SELECT
        coalesce(utm_source, '(none)') AS utm_source,
        coalesce(utm_medium, '(none)') AS utm_medium,
        coalesce(utm_campaign, '(none)') AS utm_campaign,
        count(*) AS visits,
        count(DISTINCT visitor_id) AS visitors
      FROM public.analytics_sessions
      WHERE started_at >= p_start AND started_at < p_end
        AND (utm_source IS NOT NULL OR utm_medium IS NOT NULL OR utm_campaign IS NOT NULL)
      GROUP BY 1, 2, 3
    ),
    ce AS (
      SELECT
        coalesce(utm_source, '(none)') AS utm_source,
        coalesce(utm_medium, '(none)') AS utm_medium,
        coalesce(utm_campaign, '(none)') AS utm_campaign,
        count(*) FILTER (WHERE event_name = 'product_details_viewed') AS product_views,
        count(*) FILTER (WHERE event_name = 'whatsapp_order_clicked') AS whatsapp_enquiries
      FROM public.analytics_events
      WHERE created_at >= p_start AND created_at < p_end
        AND (utm_source IS NOT NULL OR utm_medium IS NOT NULL OR utm_campaign IS NOT NULL)
      GROUP BY 1, 2, 3
    )
    SELECT
      cs.utm_source, cs.utm_medium, cs.utm_campaign,
      cs.visits, cs.visitors,
      coalesce(ce.product_views, 0) AS product_views,
      coalesce(ce.whatsapp_enquiries, 0) AS whatsapp_enquiries
    FROM cs
    LEFT JOIN ce USING (utm_source, utm_medium, utm_campaign)
    ORDER BY cs.visitors DESC
    LIMIT 50
  ) t;

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_devices FROM (
    SELECT coalesce(device_type, 'Unknown') AS label, count(*) AS count
    FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end
    GROUP BY 1 ORDER BY 2 DESC
  ) t;

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_browsers FROM (
    SELECT coalesce(browser, 'Unknown') AS label, count(*) AS count
    FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end
    GROUP BY 1 ORDER BY 2 DESC LIMIT 8
  ) t;

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_os FROM (
    SELECT coalesce(os, 'Unknown') AS label, count(*) AS count
    FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end
    GROUP BY 1 ORDER BY 2 DESC LIMIT 8
  ) t;

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_regions FROM (
    SELECT coalesce(region_hint, timezone, 'Unknown') AS label, count(*) AS count
    FROM public.analytics_sessions WHERE started_at >= p_start AND started_at < p_end
    GROUP BY 1 ORDER BY 2 DESC LIMIT 10
  ) t;

  RETURN jsonb_build_object(
    'sources', v_sources,
    'campaigns', v_campaigns,
    'devices', v_devices,
    'browsers', v_browsers,
    'os', v_os,
    'regions', v_regions
  );
END;
$$;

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

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_rows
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

  SELECT coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) INTO v_rows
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

GRANT EXECUTE ON FUNCTION public.get_admin_overview_metrics(TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_admin_daily_series(TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_admin_product_stats(TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_admin_marketing_stats(TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_admin_sessions_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, TEXT, TEXT, INTEGER, INTEGER) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_admin_events_page(TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT, INTEGER, INTEGER) TO authenticated;
