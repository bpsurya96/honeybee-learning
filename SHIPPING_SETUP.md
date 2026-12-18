# Shipping Integration Configuration Guide

HoneyBee Learning's Order Management CRM uses a modular, provider-independent shipping layer in [`js/shipping-provider.js`](js/shipping-provider.js).

## Current Mode: Manual Courier Tracking (Default)
- Administrators enter `courier_company`, `tracking_number`, `tracking_url`, `shipment_date`, `expected_delivery_date`, `delivery_date`, and `shipping_status` directly inside the Order CRM.
- No third-party API keys or credentials are stored in frontend JavaScript.
- Live API tracking checks honestly report that manual mode is active until a backend proxy is configured.

## Enabling a Live Courier Aggregator (Shiprocket / NimbusPost / Shippo)
Because the storefront is hosted statically on GitHub Pages, provider credentials **must never** be added to `js/supabase-config.js` or `js/shipping-provider.js`. Use a **Supabase Edge Function** as a secure proxy:

1. **Create a Supabase Edge Function** (e.g. `shipping-proxy`):
   - Verify the caller's Supabase JWT and confirm `public.is_hbl_admin()` before invoking any courier API.
   - Route `action: "create_shipment"` and `action: "track_shipment"` based on `provider` (`shiprocket`, `nimbuspost`, or `shippo`).
   - Return normalized `{ ok, provider_shipment_id, courier_company, tracking_number, tracking_url, shipping_status, message }`.

2. **Store Provider Credentials as Supabase Secrets (Server-Side Only):**
   - For **Shiprocket**: `SHIPROCKET_EMAIL`, `SHIPROCKET_PASSWORD` (or API user credentials)
   - For **NimbusPost**: `NIMBUSPOST_EMAIL`, `NIMBUSPOST_PASSWORD` / `NIMBUSPOST_API_KEY`
   - For **Shippo**: `SHIPPO_API_TOKEN`
   Set them via `supabase secrets set ...` (never commit them to Git).

3. **Enable the Proxy URL in `js/supabase-config.js`:**
   ```js
   SHIPPING_PROXY_URL: 'https://hoxeqhzremcmgwcdatdf.supabase.co/functions/v1/shipping-proxy',
   ENABLED_SHIPPING_PROVIDERS: ['shiprocket']
   ```

4. **Test End-to-End:**
   - Sign in as an authorized administrator in `admin.html`.
   - Open an order's **Update Shipping** modal, select the configured provider, and verify **Check Live Provider Status** returns live tracking data.
