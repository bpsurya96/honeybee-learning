-- ═══════════════════════════════════════════════════════════════════════════
-- HoneyBee Learning Order CRM — Automated SQL Regression & Security Test Suite
-- Runs inside BEGIN ... ROLLBACK so zero test records persist in the database.
-- Execute via:
--   supabase db query --linked --project-ref <ref> --file supabase/tests/order_crm_regression.sql
-- ═══════════════════════════════════════════════════════════════════════════
BEGIN;

-- ───────────────────────────────────────────────────────────────────────────
-- PART 1: Privilege & Authorization Security Checks
-- ───────────────────────────────────────────────────────────────────────────
DO $$
DECLARE
  v_err TEXT;
BEGIN
  -- 1.1 Internal helper reconcile_crm_order_state must NOT be executable by PUBLIC, anon, or authenticated
  IF has_function_privilege('anon', 'public.reconcile_crm_order_state(uuid,uuid,text,numeric,integer,text,text,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'SECURITY FAIL: anon has EXECUTE on reconcile_crm_order_state';
  END IF;
  IF has_function_privilege('authenticated', 'public.reconcile_crm_order_state(uuid,uuid,text,numeric,integer,text,text,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'SECURITY FAIL: authenticated has EXECUTE on reconcile_crm_order_state';
  END IF;

  -- 1.2 Admin RPCs must NOT be executable by anon
  IF has_function_privilege('anon', 'public.get_crm_orders_page(text,date,date,text,text,text,text,integer,integer)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.get_crm_analytics(timestamptz,timestamptz,text,date,date,text,text,text,text)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.save_crm_order(jsonb,jsonb,jsonb,jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.update_crm_order_status(uuid,text,text,jsonb,text)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.delete_crm_order(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'SECURITY FAIL: anon has EXECUTE on admin CRM RPC';
  END IF;
END $$;

-- 1.3 Non-admin authenticated user cannot call admin RPCs or reconcile helper
SELECT set_config('request.jwt.claims', '{"email":"ordinary.user@example.com","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_blocked BOOLEAN;
BEGIN
  IF public.is_hbl_admin() THEN
    RAISE EXCEPTION 'SECURITY FAIL: ordinary user treated as admin';
  END IF;

  v_blocked := false;
  BEGIN
    PERFORM public.reconcile_crm_order_state(gen_random_uuid(), NULL, 'cancelled', 0, 0, 'X', NULL, NULL, NULL);
  EXCEPTION WHEN insufficient_privilege OR OTHERS THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN
    RAISE EXCEPTION 'SECURITY FAIL: authenticated non-admin executed reconcile_crm_order_state';
  END IF;

  v_blocked := false;
  BEGIN
    PERFORM public.get_crm_orders_page();
  EXCEPTION WHEN OTHERS THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN
    RAISE EXCEPTION 'SECURITY FAIL: authenticated non-admin executed get_crm_orders_page';
  END IF;

  v_blocked := false;
  BEGIN
    PERFORM public.save_crm_order('{"customer_name":"Hacker"}'::jsonb);
  EXCEPTION WHEN OTHERS THEN
    v_blocked := true;
  END;
  IF NOT v_blocked THEN
    RAISE EXCEPTION 'SECURITY FAIL: authenticated non-admin executed save_crm_order';
  END IF;
END $$;

-- Reset role before switching to authorized admins
RESET ROLE;

-- ───────────────────────────────────────────────────────────────────────────
-- PART 2: Second Authorized Admin (honeybeelearning@gmail.com) Workflow Check
-- ───────────────────────────────────────────────────────────────────────────
SELECT set_config('request.jwt.claims', '{"email":"honeybeelearning@gmail.com","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_ord JSONB;
  v_id UUID;
BEGIN
  IF NOT public.is_hbl_admin() THEN
    RAISE EXCEPTION 'AUTH FAIL: second admin honeybeelearning@gmail.com rejected by is_hbl_admin()';
  END IF;

  v_ord := public.save_crm_order(
    '{"customer_name":"Second Admin Test","customer_mobile":"9000000099","status":"confirmed","selling_price":250,"shipping_collected":0,"points_earned":20,"traffic_source":"WhatsApp"}'::jsonb,
    '[{"book_type":"Activity Books","product_name":"Admin 2 Book","quantity":1,"unit_selling_price":250,"line_total":250}]'::jsonb,
    '{"provider_code":"manual","shipping_status":"Not Shipped"}'::jsonb,
    NULL
  );
  v_id := (v_ord->>'id')::uuid;
  PERFORM public.update_crm_order_status(v_id, 'delivered', 'Delivered', NULL, 'Delivered by admin 2');
  PERFORM public.delete_crm_order(v_id);
END $$;

RESET ROLE;

-- ───────────────────────────────────────────────────────────────────────────
-- PART 3: Primary Admin Lifecycle, Reversal Policy, Pagination & Regression
-- ───────────────────────────────────────────────────────────────────────────
SELECT set_config('request.jwt.claims', '{"email":"bpsurya96@gmail.com","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_cust_a UUID;
  v_cust_b UUID;
  v_cust_redeem UUID;
  v_ord_1 JSONB;
  v_ord_1_id UUID;
  v_ord_1_ref TEXT;
  v_ord_r JSONB;
  v_ord_r_id UUID;
  v_ord_r_ref TEXT;
  v_ord_2 JSONB;
  v_ord_2_id UUID;

  v_pts INTEGER;
  v_orders INTEGER;
  v_spent NUMERIC(10,2);
  v_tx_cnt INTEGER;
  v_unrec INTEGER;
  v_req_delta INTEGER;
  v_act_delta INTEGER;
  v_credited BOOLEAN;
  v_credited_pts INTEGER;

  v_bp_res JSONB;
  v_lookup_pts INTEGER;
  v_rev_cnt INTEGER;
  v_ov_res JSONB;
  v_mkt_res JSONB;

  v_fixed_ts TIMESTAMPTZ := '2026-12-10T10:00:00Z'::timestamptz;
  v_p1 JSONB;
  v_p2 JSONB;
  v_p3 JSONB;
  v_p_last JSONB;
  v_p_empty JSONB;
  v_analytics JSONB;
  v_all_ids TEXT[];
  v_distinct_cnt INTEGER;
  v_csv_batch JSONB;
  v_off INTEGER;
  v_f_res JSONB;
BEGIN
  -- Setup synthetic customers
  INSERT INTO public.bee_points_customers (name, mobile, points, total_orders, total_spent)
  VALUES ('Reg Test A', '9000000011', 0, 0, 0)
  RETURNING id INTO v_cust_a;

  INSERT INTO public.bee_points_customers (name, mobile, points, total_orders, total_spent)
  VALUES ('Reg Test B', '9000000012', 100, 1, 500)
  RETURNING id INTO v_cust_b;

  INSERT INTO public.bee_points_customers (name, mobile, points, total_orders, total_spent)
  VALUES ('Reg Test Redeemer', '9000000013', 0, 0, 0)
  RETURNING id INTO v_cust_redeem;

  -- 3.1 Pending -> Eligible Completion (credited once) -> Repeat Completion (no duplicate)
  v_ord_1 := public.save_crm_order(
    jsonb_build_object(
      'customer_id', v_cust_a, 'customer_name', 'Reg Test A', 'customer_mobile', '9000000011',
      'status', 'pending', 'selling_price', 500, 'shipping_collected', 0, 'actual_shipping_cost', 60,
      'points_earned', 50, 'traffic_source', 'WhatsApp'
    ),
    '[{"book_type":"Activity Books","product_name":"Test Book A","quantity":1,"unit_selling_price":500,"line_total":500}]'::jsonb,
    '{"provider_code":"manual","shipping_status":"Not Shipped"}'::jsonb,
    NULL
  );
  v_ord_1_id := (v_ord_1->>'id')::uuid;
  v_ord_1_ref := v_ord_1->>'order_ref';

  SELECT points INTO v_pts FROM public.bee_points_customers WHERE id = v_cust_a;
  IF v_pts <> 0 THEN RAISE EXCEPTION 'Pending order credited points early: %', v_pts; END IF;

  PERFORM public.update_crm_order_status(v_ord_1_id, 'confirmed', NULL, NULL, 'Eligible');
  PERFORM public.update_crm_order_status(v_ord_1_id, 'delivered', 'Delivered', NULL, 'Delivered');
  PERFORM public.update_crm_order_status(v_ord_1_id, 'delivered', NULL, NULL, 'Repeat');

  SELECT points INTO v_pts FROM public.bee_points_customers WHERE id = v_cust_a;
  SELECT count(*) INTO v_tx_cnt FROM public.bee_points_transactions WHERE customer_id = v_cust_a AND order_ref = v_ord_1_ref AND tx_type = 'earn';
  IF v_pts <> 50 OR v_tx_cnt <> 1 THEN
    RAISE EXCEPTION 'Completion/idempotency failed: pts=%, earn_tx=%', v_pts, v_tx_cnt;
  END IF;

  -- 3.2 Cancel -> Repeat Cancel -> Reactivate
  PERFORM public.update_crm_order_status(v_ord_1_id, 'cancelled', NULL, NULL, 'Cancel 1');
  PERFORM public.update_crm_order_status(v_ord_1_id, 'cancelled', NULL, NULL, 'Cancel 2');
  SELECT points, total_orders, total_spent INTO v_pts, v_orders, v_spent FROM public.bee_points_customers WHERE id = v_cust_a;
  SELECT count(*) INTO v_tx_cnt FROM public.bee_points_transactions WHERE customer_id = v_cust_a AND order_ref = v_ord_1_ref AND tx_type = 'reversal';
  IF v_pts <> 0 OR v_orders <> 0 OR v_spent <> 0 OR v_tx_cnt <> 1 THEN
    RAISE EXCEPTION 'Cancel/idempotency failed: pts=%, ord=%, sp=%, rev_tx=%', v_pts, v_orders, v_spent, v_tx_cnt;
  END IF;

  PERFORM public.update_crm_order_status(v_ord_1_id, 'confirmed', NULL, NULL, 'Reactivate');
  SELECT points, total_orders, total_spent INTO v_pts, v_orders, v_spent FROM public.bee_points_customers WHERE id = v_cust_a;
  IF v_pts <> 50 OR v_orders <> 1 OR v_spent <> 500 THEN
    RAISE EXCEPTION 'Reactivation failed: pts=%, ord=%, sp=%', v_pts, v_orders, v_spent;
  END IF;

  -- 3.3 Increase (50 -> 80) and Decrease (80 -> 35)
  PERFORM public.save_crm_order(
    jsonb_build_object(
      'id', v_ord_1_id, 'customer_id', v_cust_a, 'customer_name', 'Reg Test A', 'customer_mobile', '9000000011',
      'status', 'confirmed', 'selling_price', 800, 'shipping_collected', 0, 'points_earned', 80, 'traffic_source', 'WhatsApp'
    ),
    '[{"book_type":"Activity Books","product_name":"Test Book A","quantity":1,"unit_selling_price":800,"line_total":800}]'::jsonb,
    '{"provider_code":"manual","shipping_status":"Not Shipped"}'::jsonb, NULL
  );
  PERFORM public.save_crm_order(
    jsonb_build_object(
      'id', v_ord_1_id, 'customer_id', v_cust_a, 'customer_name', 'Reg Test A', 'customer_mobile', '9000000011',
      'status', 'confirmed', 'selling_price', 800, 'shipping_collected', 0, 'points_earned', 35, 'traffic_source', 'WhatsApp'
    ),
    '[{"book_type":"Activity Books","product_name":"Test Book A","quantity":1,"unit_selling_price":800,"line_total":800}]'::jsonb,
    '{"provider_code":"manual","shipping_status":"Not Shipped"}'::jsonb, NULL
  );
  SELECT points INTO v_pts FROM public.bee_points_customers WHERE id = v_cust_a;
  IF v_pts <> 35 THEN RAISE EXCEPTION 'Post-credit increase/decrease failed: pts=%', v_pts; END IF;

  -- 3.4 Customer Reassignment (A -> B) & Deletion
  PERFORM public.save_crm_order(
    jsonb_build_object(
      'id', v_ord_1_id, 'customer_id', v_cust_b, 'customer_name', 'Reg Test B', 'customer_mobile', '9000000012',
      'status', 'confirmed', 'selling_price', 800, 'shipping_collected', 0, 'points_earned', 35, 'traffic_source', 'WhatsApp'
    ),
    '[{"book_type":"Activity Books","product_name":"Test Book A","quantity":1,"unit_selling_price":800,"line_total":800}]'::jsonb,
    '{"provider_code":"manual","shipping_status":"Not Shipped"}'::jsonb, NULL
  );
  SELECT points, total_orders, total_spent INTO v_pts, v_orders, v_spent FROM public.bee_points_customers WHERE id = v_cust_a;
  IF v_pts <> 0 OR v_orders <> 0 OR v_spent <> 0 THEN RAISE EXCEPTION 'Reassignment old customer A not reversed'; END IF;
  SELECT points, total_orders, total_spent INTO v_pts, v_orders, v_spent FROM public.bee_points_customers WHERE id = v_cust_b;
  IF v_pts <> 135 OR v_orders <> 2 OR v_spent <> 1300 THEN RAISE EXCEPTION 'Reassignment new customer B mismatch'; END IF;

  PERFORM public.delete_crm_order(v_ord_1_id);
  SELECT points, total_orders, total_spent INTO v_pts, v_orders, v_spent FROM public.bee_points_customers WHERE id = v_cust_b;
  SELECT count(*) INTO v_tx_cnt FROM public.bee_points_transactions WHERE customer_id = v_cust_b AND order_ref = v_ord_1_ref AND tx_type = 'reversal';
  IF v_pts <> 100 OR v_orders <> 1 OR v_spent <> 500 OR v_tx_cnt <> 1 THEN
    RAISE EXCEPTION 'Delete reconciliation/audit failed: pts=%, ord=%, sp=%, rev_tx=%', v_pts, v_orders, v_spent, v_tx_cnt;
  END IF;

  -- 3.5 Reversal Policy: Customer has already redeemed part of credited points (earn 100, redeem 80 -> 20 left, cancel order)
  v_ord_r := public.save_crm_order(
    jsonb_build_object(
      'customer_id', v_cust_redeem, 'customer_name', 'Reg Test Redeemer', 'customer_mobile', '9000000013',
      'status', 'confirmed', 'selling_price', 1000, 'shipping_collected', 0, 'points_earned', 100, 'traffic_source', 'Instagram'
    ),
    '[{"book_type":"Reusable Books","product_name":"Redeemer Book","quantity":1,"unit_selling_price":1000,"line_total":1000}]'::jsonb,
    '{"provider_code":"manual","shipping_status":"Not Shipped"}'::jsonb, NULL
  );
  v_ord_r_id := (v_ord_r->>'id')::uuid;
  v_ord_r_ref := v_ord_r->>'order_ref';

  PERFORM public.record_bee_points_transaction(v_cust_redeem, 'redeem', 80, 0, NULL, NULL, NULL, 1, NULL, 'Redeemed 80 pts');
  PERFORM public.update_crm_order_status(v_ord_r_id, 'cancelled', NULL, NULL, 'Cancelled after redemption');

  SELECT points INTO v_pts FROM public.bee_points_customers WHERE id = v_cust_redeem;
  SELECT points_delta, requested_points_delta, unrecovered_points
  INTO v_act_delta, v_req_delta, v_unrec
  FROM public.bee_points_transactions
  WHERE customer_id = v_cust_redeem AND order_ref = v_ord_r_ref AND tx_type = 'reversal';

  IF v_pts <> 0 OR v_act_delta <> -20 OR v_req_delta <> -100 OR v_unrec <> 80 THEN
    RAISE EXCEPTION 'Redemption reversal policy failed: pts=%, act=%, req=%, unrec=%', v_pts, v_act_delta, v_req_delta, v_unrec;
  END IF;

  -- Idempotent repeat cancel must not create another reversal
  PERFORM public.update_crm_order_status(v_ord_r_id, 'cancelled', NULL, NULL, 'Repeat cancel after redemption');
  SELECT count(*) INTO v_tx_cnt FROM public.bee_points_transactions WHERE customer_id = v_cust_redeem AND order_ref = v_ord_r_ref AND tx_type = 'reversal';
  IF v_tx_cnt <> 1 THEN RAISE EXCEPTION 'Repeat cancel created duplicate reversal after redemption'; END IF;

  -- 3.6 Pagination, Identical Timestamps, >1,000 Orders, Filters, and Analytics
  INSERT INTO public.customer_orders (
    order_ref, customer_name, customer_mobile, book_type, product_name, product_category,
    quantity, order_amount, selling_price, manufacturing_cost, packaging_cost,
    shipping_collected, actual_shipping_cost, traffic_source, status, ordered_at, created_at
  )
  SELECT
    'HBL-REGTEST-' || lpad(g::text, 4, '0'),
    'Pagination Customer ' || g,
    '9800000000',
    CASE WHEN g % 2 = 0 THEN 'Activity Books' ELSE 'Story Books' END,
    'Pagination Book',
    CASE WHEN g % 2 = 0 THEN 'Activity Books' ELSE 'Story Books' END,
    1,
    100, 100, 30, 10, 0, 20,
    CASE WHEN g % 3 = 0 THEN 'Instagram' ELSE 'Website' END,
    'delivered',
    CASE WHEN g <= 30 THEN v_fixed_ts ELSE v_fixed_ts - (g || ' minutes')::interval END,
    CASE WHEN g <= 30 THEN v_fixed_ts ELSE v_fixed_ts - (g || ' minutes')::interval END
  FROM generate_series(1, 1050) AS g;

  -- Verify no skipped or duplicated rows across identical-timestamp pages (30 identical rows split across page 1 & 2 of size 15)
  v_p1 := public.get_crm_orders_page('HBL-REGTEST-', NULL, NULL, 'all', 'all', 'all', 'all', 15, 0);
  v_p2 := public.get_crm_orders_page('HBL-REGTEST-', NULL, NULL, 'all', 'all', 'all', 'all', 15, 15);
  SELECT array_agg(val), count(DISTINCT val)
  INTO v_all_ids, v_distinct_cnt
  FROM (
    SELECT elem->>'id' AS val FROM jsonb_array_elements(v_p1->'rows') elem
    UNION ALL
    SELECT elem->>'id' AS val FROM jsonb_array_elements(v_p2->'rows') elem
  ) sub;
  IF array_length(v_all_ids, 1) <> 30 OR v_distinct_cnt <> 30 THEN
    RAISE EXCEPTION 'Identical timestamp pagination overlap/skip: total=%, distinct=%', array_length(v_all_ids, 1), v_distinct_cnt;
  END IF;

  -- Verify final partial page (1050 rows at limit 400, offset 800 -> 250 rows) and empty result page
  v_p_last := public.get_crm_orders_page('HBL-REGTEST-', NULL, NULL, 'all', 'all', 'all', 'all', 400, 800);
  IF jsonb_array_length(v_p_last->'rows') <> 250 THEN
    RAISE EXCEPTION 'Final partial page count mismatch: %', jsonb_array_length(v_p_last->'rows');
  END IF;
  v_p_empty := public.get_crm_orders_page('HBL-DOES-NOT-EXIST-XYZ', NULL, NULL, 'all', 'all', 'all', 'all', 15, 0);
  IF (v_p_empty->>'total')::integer <> 0 OR jsonb_array_length(v_p_empty->'rows') <> 0 THEN
    RAISE EXCEPTION 'Empty result check failed';
  END IF;

  -- Verify chunked CSV export batches collect all 1050 distinct records
  v_all_ids := ARRAY[]::TEXT[];
  v_off := 0;
  WHILE v_off < 1050 LOOP
    v_csv_batch := public.get_crm_orders_page('HBL-REGTEST-', NULL, NULL, 'all', 'all', 'all', 'all', 500, v_off);
    SELECT v_all_ids || array_agg(elem->>'id') INTO v_all_ids FROM jsonb_array_elements(v_csv_batch->'rows') elem;
    v_off := v_off + 500;
  END LOOP;
  SELECT count(DISTINCT x) INTO v_distinct_cnt FROM unnest(v_all_ids) x;
  IF v_distinct_cnt <> 1050 THEN
    RAISE EXCEPTION 'Chunked CSV batch export missed rows: %', v_distinct_cnt;
  END IF;

  -- Verify filters (book_type & source)
  v_f_res := public.get_crm_orders_page('HBL-REGTEST-', NULL, NULL, 'delivered', 'Story Books', 'Instagram', 'all', 15, 0);
  IF (v_f_res->>'total')::integer <> 175 THEN -- 1050 / 6 (odd & divisible by 3 -> g % 6 = 3 -> 175 rows)
    RAISE EXCEPTION 'Filter count mismatch (expected 175): %', v_f_res->>'total';
  END IF;

  -- Verify unbounded DB analytics across all 1050 rows
  v_analytics := public.get_crm_analytics(NULL, NULL, 'HBL-REGTEST-', NULL, NULL, 'all', 'all', 'all', 'all');
  IF (v_analytics->'kpis'->>'total_orders')::integer <> 1050
     OR (v_analytics->'kpis'->>'total_revenue')::numeric <> 105000
     OR (v_analytics->'kpis'->>'total_estimated_profit')::numeric <> 42000 THEN
    RAISE EXCEPTION 'Analytics >1000 mismatch: %', v_analytics->'kpis';
  END IF;

  -- 3.7 Regression: Existing Bee Points, Lookup, Reviews, Overview & Marketing RPCs
  v_bp_res := public.record_bee_points_transaction(v_cust_a, 'earn', 25, 250, NULL, 'BP Book', 'Activity Books', 1, 'Direct', 'Reg BP earn');
  SELECT points INTO v_lookup_pts FROM public.lookup_bee_points('9000000011');
  IF v_lookup_pts <> 25 THEN RAISE EXCEPTION 'Bee Points lookup regression failed: %', v_lookup_pts; END IF;

  v_ord_2 := public.save_crm_order(
    jsonb_build_object(
      'customer_id', v_cust_a, 'customer_name', 'Reg Test A', 'customer_mobile', '9000000011',
      'status', 'delivered', 'selling_price', 300, 'shipping_collected', 0, 'points_earned', 30, 'traffic_source', 'Instagram'
    ),
    '[{"book_type":"Story Books","product_name":"Reg Review Book","quantity":1,"unit_selling_price":300,"line_total":300}]'::jsonb,
    '{"provider_code":"manual","shipping_status":"Delivered"}'::jsonb,
    '{"rating":5,"feedback":"Great book regression test"}'::jsonb
  );
  v_ord_2_id := (v_ord_2->>'id')::uuid;
  SELECT count(*) INTO v_rev_cnt FROM public.get_approved_reviews(50) WHERE product_name = 'Reg Review Book';
  IF v_rev_cnt < 1 THEN RAISE EXCEPTION 'Approved reviews regression failed'; END IF;

  v_ov_res := public.get_admin_overview_metrics(now() - interval '7 days', now() + interval '1 day', now() - interval '14 days', now() - interval '7 days');
  v_mkt_res := public.get_admin_marketing_stats(now() - interval '7 days', now() + interval '1 day');
  IF v_ov_res IS NULL OR v_mkt_res IS NULL THEN
    RAISE EXCEPTION 'Existing overview/marketing RPC regression failed';
  END IF;
END $$;

ROLLBACK;
