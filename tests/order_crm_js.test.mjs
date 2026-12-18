import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..');

function makeEl(id, initialValue = '') {
  const classes = new Set();
  const children = [];
  const listeners = {};
  return {
    id,
    value: initialValue,
    innerHTML: '',
    textContent: '',
    disabled: false,
    style: {},
    options: [],
    selectedIndex: -1,
    dataset: {},
    classList: {
      add: (c) => classes.add(c),
      remove: (c) => classes.delete(c),
      toggle: (c, force) => {
        if (force === undefined) {
          if (classes.has(c)) classes.delete(c); else classes.add(c);
        } else if (force) classes.add(c); else classes.delete(c);
      },
      contains: (c) => classes.has(c)
    },
    addEventListener: (ev, fn) => { (listeners[ev] = listeners[ev] || []).push(fn); },
    querySelectorAll: () => [],
    querySelector: () => null,
    appendChild: (c) => children.push(c),
    removeChild: () => {},
    getAttribute: () => '',
    setAttribute: () => {},
    click: () => {}
  };
}

const elements = new Map();
function getEl(id) {
  if (!elements.has(id)) elements.set(id, makeEl(id));
  return elements.get(id);
}

[
  'crmOrderSearch', 'crmDateFrom', 'crmDateTo', 'crmStatusFilter', 'crmBookTypeFilter',
  'crmSourceFilter', 'crmCourierFilter', 'crmAnalyticsScope', 'crmCourierPresetList',
  'awaitingShipmentBadge', 'crmSchemaBanner', 'crmQuickSummaryGrid', 'crmOrdersTableBody',
  'crmOrdersPagination', 'crmAnalyticsKpiGrid', 'crmRevenueChart', 'crmProfitChart',
  'crmBookTypeChart', 'crmSourceChart', 'crmStatusChart', 'crmProfitableProductsChart',
  'crmRepeatCustomersChart', 'crmOrdersListView', 'crmOrdersAnalyticsView',
  'crmSubtabListBtn', 'crmSubtabAnalyticsBtn', 'crmOrderError', 'crmOrderSaveBtn',
  'crmOrderDate', 'crmOrderStatus', 'crmExpectedDeliveryDate', 'crmOrderNotes',
  'crmCustomerPrefill', 'crmCustomerName', 'crmCustomerMobile', 'crmCustomerEmail',
  'crmDeliveryAddress', 'crmDeliveryCity', 'crmDeliveryState', 'crmDeliveryPincode',
  'crmChildName', 'crmChildAge', 'crmBookTheme', 'crmPersonalizationDetails',
  'crmSellingPrice', 'crmManufacturingCost', 'crmStationeryCost', 'crmPackagingCost',
  'crmShippingCollected', 'crmActualShippingCost', 'crmBeePointsAwarded', 'crmTrafficSource',
  'crmShippingProvider', 'crmCourierCompany', 'crmShippingStatus', 'crmTrackingNumber',
  'crmTrackingUrl', 'crmShipmentDate', 'crmDeliveryDate', 'crmShippingNotes',
  'crmReviewRating', 'crmReviewDate', 'crmReviewFeedback', 'crmCalcOrderTotal',
  'crmCalcTotalCost', 'crmCalcNetProfit', 'hblToastContainer'
].forEach((id) => getEl(id));

getEl('crmStatusFilter').value = 'all';
getEl('crmBookTypeFilter').value = 'all';
getEl('crmSourceFilter').value = 'all';
getEl('crmCourierFilter').value = 'all';
getEl('crmAnalyticsScope').value = 'all';

let capturedCsv = '';
const capturedRpcCalls = [];

const sampleOrders = [
  {
    id: 'ord-1',
    order_ref: 'HBL-20261201-AAAA',
    ordered_at: '2026-12-01T10:00:00Z',
    status: 'delivered',
    customer_id: 'cust-1',
    customer_name: 'Priya Kumar',
    customer_mobile: '9876543210',
    child_name: 'Aarav',
    book_type: 'Activity Books',
    product_name: 'Dino Activity Book',
    product_category: 'Activity Books',
    quantity: 1,
    selling_price: 500,
    shipping_collected: 50,
    order_amount: 550,
    manufacturing_cost: 150,
    stationery_cost: 20,
    packaging_cost: 30,
    actual_shipping_cost: 60,
    points_earned: 50,
    traffic_source: 'Instagram',
    items: [{ book_type: 'Activity Books', product_name: 'Dino Activity Book', quantity: 1, line_total: 500 }],
    shipping: { courier_company: 'Delhivery', tracking_number: 'DLV1001', tracking_url: 'https://www.delhivery.com/track/package/DLV1001', shipping_status: 'Delivered' }
  },
  {
    id: 'ord-2',
    order_ref: 'HBL-20261202-BBBB',
    ordered_at: '2026-12-02T10:00:00Z',
    status: 'confirmed',
    customer_id: 'cust-1',
    customer_name: 'Priya Kumar',
    customer_mobile: '9876543210',
    child_name: 'Diya',
    book_type: 'Return Gifts',
    product_name: 'Mini Fun Pack',
    product_category: 'Return Gifts',
    quantity: 10,
    selling_price: 390,
    shipping_collected: 0,
    order_amount: 390,
    manufacturing_cost: 180,
    stationery_cost: 40,
    packaging_cost: 25,
    actual_shipping_cost: 85,
    points_earned: 30,
    traffic_source: 'WhatsApp',
    items: [{ book_type: 'Return Gifts', product_name: 'Mini Fun Pack', quantity: 10, line_total: 390 }],
    shipping: { courier_company: 'India Post', tracking_number: '', tracking_url: '', shipping_status: 'Not Shipped' }
  },
  {
    id: 'ord-3',
    order_ref: 'HBL-20261203-CCCC',
    ordered_at: '2026-12-03T10:00:00Z',
    status: 'cancelled',
    customer_id: 'cust-2',
    customer_name: '=EvilFormulaName',
    customer_mobile: '9123456789',
    child_name: 'Kavin',
    book_type: 'Story Books',
    product_name: 'Ganesha Tale',
    product_category: 'Story Books',
    quantity: 1,
    selling_price: 999,
    shipping_collected: 100,
    order_amount: 1099,
    manufacturing_cost: 200,
    stationery_cost: 0,
    packaging_cost: 50,
    actual_shipping_cost: 90,
    points_earned: 0,
    traffic_source: 'Website',
    items: [{ book_type: 'Story Books', product_name: 'Ganesha Tale', quantity: 1, line_total: 999 }],
    shipping: { courier_company: '', tracking_number: '', tracking_url: '', shipping_status: 'Not Shipped' }
  }
];

const fakeItemRows = [
  {
    querySelector: (sel) => {
      if (sel === '.crm-item-catalog') return { value: '101' };
      if (sel === '.crm-item-booktype') return { value: 'Activity Books' };
      if (sel === '.crm-item-name') return { value: 'Space Activity Book' };
      if (sel === '.crm-item-pages') return { value: '40' };
      if (sel === '.crm-item-qty') return { value: '2' };
      if (sel === '.crm-item-price') return { value: '350' };
      if (sel === '.crm-item-desc') return { value: 'A4 laminated' };
      return null;
    }
  }
];

const sandbox = {
  window: null,
  document: {
    readyState: 'complete',
    getElementById: (id) => getEl(id),
    querySelectorAll: (sel) => (sel.includes('.hbl-crm-item-row') ? fakeItemRows : []),
    createElement: (tag) => (tag === 'a' ? { href: '', download: '', click: () => {} } : makeEl('dyn-' + tag)),
    body: { appendChild: () => {}, removeChild: () => {} },
    addEventListener: () => {}
  },
  Blob: class FakeBlob { constructor(parts) { capturedCsv = parts.join(''); } },
  URL: class extends URL {
    static createObjectURL() { return 'blob:test'; }
    static revokeObjectURL() {}
  },
  URLSearchParams,
  Intl,
  Date,
  Math,
  Number,
  String,
  Array,
  Object,
  JSON,
  Set,
  Promise,
  console,
  setTimeout,
  clearTimeout
};

sandbox.window = sandbox;
sandbox.window.HBL_CONFIG = {
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_ANON_KEY: 'anon-key',
  ADMIN_EMAIL: 'bpsurya96@gmail.com',
  ADMIN_EMAILS: ['bpsurya96@gmail.com', 'honeybeelearning@gmail.com']
};

sandbox.window.supabase = {
  createClient: () => ({
    auth: { getSession: async () => ({ data: { session: null } }), onAuthStateChange: () => {} },
    rpc: async (name, params) => {
      capturedRpcCalls.push({ name, params });
      if (name === 'get_crm_orders_page') {
        const q = String((params && params.p_search) || '').toLowerCase();
        const st = (params && params.p_status) || 'all';
        const limit = (params && params.p_limit) || 15;
        const offset = (params && params.p_offset) || 0;
        const sourceList = (params && params.p_search === '__BULK_1050__')
          ? Array.from({ length: 1050 }, (_, idx) => ({ ...sampleOrders[0], id: 'bulk-' + idx, order_ref: 'HBL-BULK-' + idx }))
          : sampleOrders.filter((o) => {
              if (st !== 'all' && o.status !== st) return false;
              if (q) {
                const hay = [o.order_ref, o.customer_name, o.customer_mobile, o.child_name, o.shipping && o.shipping.tracking_number].join(' ').toLowerCase();
                if (!hay.includes(q)) return false;
              }
              return true;
            });
        return {
          data: {
            total: sourceList.length,
            rows: sourceList.slice(offset, offset + limit),
            couriers: ['Delhivery', 'India Post'],
            summary: { active_orders: 2, cancelled_orders: 1, total_revenue: 940, total_profit: 350, awaiting_shipment: 1 }
          },
          error: null
        };
      }
      if (name === 'get_crm_analytics') {
        return {
          data: {
            kpis: {
              total_orders: 2, cancelled_orders: 1, total_revenue: 940,
              total_manufacturing_cost: 330, total_stationery_cost: 60,
              total_packaging_cost: 55, total_shipping_expense: 145,
              total_estimated_profit: 350, average_order_value: 470,
              delivered_orders: 1, pending_orders: 1, awaiting_shipment: 1
            },
            daily_series: [{ day: '2026-12-01', revenue: 550, profit: 290 }, { day: '2026-12-02', revenue: 390, profit: 60 }],
            by_book_type: [{ label: 'Activity Books', count: 1, revenue: 550 }],
            by_source: [{ label: 'Instagram', count: 1, revenue: 550 }],
            by_status: [{ status: 'delivered', count: 1 }, { status: 'confirmed', count: 1 }, { status: 'cancelled', count: 1 }],
            top_profitable_products: [{ label: 'Dino Activity Book', count: 1, revenue: 550, profit: 290 }],
            customer_repeat_stats: { new_customers: 0, new_revenue: 0, repeat_customers: 1, repeat_revenue: 940 }
          },
          error: null
        };
      }
      if (name === 'get_crm_order_by_id') return { data: sampleOrders.find((o) => o.id === params.p_order_id) || null, error: null };
      if (name === 'save_crm_order') return { data: { id: 'ord-new', order_ref: 'HBL-20261218-TEST' }, error: null };
      return { data: null, error: null };
    }
  })
};

const ctx = vm.createContext(sandbox);
for (const file of ['js/shipping-provider.js', 'js/admin-dashboard.js', 'js/admin-orders.js']) {
  vm.runInContext(fs.readFileSync(path.join(repoRoot, file), 'utf8'), ctx, { filename: file });
}

const state = ctx.window.HBLAdmin.getState();
state.customers = [{ id: 'cust-1', name: 'Priya Kumar', mobile: '9876543210', points: 80 }];
state.schemaReady.crm = true;
ctx.window.HBLAdmin.refreshAll = async () => {};

const finPaid = ctx.window.HBLOrderCRM.computeOrderFinancials(sampleOrders[0]);
assert.equal(finPaid.orderTotal, 550);
assert.equal(finPaid.netProfit, 290);

const finFree = ctx.window.HBLOrderCRM.computeOrderFinancials(sampleOrders[1]);
assert.equal(finFree.shippingCollected, 0);
assert.equal(finFree.orderTotal, 390);
assert.equal(finFree.netProfit, 60);

assert.equal(ctx.window.HBLShipping.validateTrackingUrl('https://track.example.com/123').valid, true);
assert.equal(ctx.window.HBLShipping.validateTrackingUrl('javascript:alert(1)').valid, false);
const unconf = await ctx.window.HBLShipping.getProvider('shiprocket').fetchTrackingStatus({ tracking_number: 'X1' });
assert.equal(unconf.ok, false);
assert.equal(unconf.live, false);

await ctx.window.HBLOrderCRM.loadOrders();
ctx.window.HBLOrderCRM.renderAll();
await ctx.window.HBLOrderCRM.renderAnalytics();
assert.ok(getEl('crmAnalyticsKpiGrid').innerHTML.includes('₹940'));
assert.ok(getEl('crmAnalyticsKpiGrid').innerHTML.includes('₹350'));

await ctx.window.HBLOrderCRM.exportOrdersCsv();
assert.ok(capturedCsv.includes('"\'=EvilFormulaName"'));

getEl('crmOrderSearch').value = '__BULK_1050__';
await ctx.window.HBLOrderCRM.exportOrdersCsv();
assert.equal(capturedCsv.trim().split('\n').length, 1051);
getEl('crmOrderSearch').value = '';

getEl('crmCustomerName').value = 'Anita Rao';
getEl('crmCustomerMobile').value = '9876543210';
getEl('crmDeliveryPincode').value = '600100';
getEl('crmOrderDate').value = '2026-12-18';
getEl('crmOrderStatus').value = 'confirmed';
getEl('crmSellingPrice').value = '700';
getEl('crmManufacturingCost').value = '200';
getEl('crmStationeryCost').value = '30';
getEl('crmPackagingCost').value = '20';
getEl('crmShippingCollected').value = '0';
getEl('crmActualShippingCost').value = '75';
getEl('crmBeePointsAwarded').value = '70';
getEl('crmTrafficSource').value = 'Instagram';
getEl('crmTrackingUrl').value = 'javascript:alert(1)';
await ctx.window.HBLOrderCRM.saveOrder();
assert.ok(getEl('crmOrderError').textContent.includes('http:// or https://'));

getEl('crmTrackingUrl').value = 'https://www.indiapost.gov.in/';
await ctx.window.HBLOrderCRM.saveOrder();
const saveCall = capturedRpcCalls.find((c) => c.name === 'save_crm_order');
assert.ok(saveCall);
assert.equal(saveCall.params.p_order.customer_name, 'Anita Rao');

console.log('ORDER CRM JS REGRESSION TESTS PASSED');
