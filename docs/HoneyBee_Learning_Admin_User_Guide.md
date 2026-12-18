# HoneyBee Learning — Admin Panel User Guide

**Version:** 1.0  
**Prepared for:** HoneyBee Learning Business Owner & Store Team  
**Applies to:** HoneyBee Learning Admin Dashboard (`admin.html`)

---

## Table of Contents

- [A. Introduction](#a-introduction)
- [B. Admin Dashboard Overview](#b-admin-dashboard-overview)
- [C. Customer Management](#c-customer-management)
- [D. Customer Orders & Order CRM](#d-customer-orders--order-crm)
- [E. Bee Points Management](#e-bee-points-management)
- [F. Customer Reviews and Feedback](#f-customer-reviews-and-feedback)
- [G. Website Visitors, Customer Journey & Marketing Analytics](#g-website-visitors-customer-journey--marketing-analytics)
- [H. Other Admin Features (Recent Activity & Settings)](#h-other-admin-features-recent-activity--settings)
- [I. Common Daily Workflows](#i-common-daily-workflows)
- [J. Important Things to Remember](#j-important-things-to-remember)
- [K. Frequently Asked Questions (FAQ)](#k-frequently-asked-questions-faq)

---

## A. Introduction

### What is the HoneyBee Learning Admin Panel?
The **HoneyBee Learning Admin Panel** is your private, password-protected control centre for running daily store operations and reviewing website performance. It brings together your customer orders, shipping details, product costs and profits, Bee Points loyalty balances, customer reviews, and website visitor analytics in one place.

### Who Should Use It?
- **Business Owner:** To monitor revenue, profits, marketing results, customer growth, and overall business health.
- **Authorized Store Staff / Administrators:** To enter new orders, update courier and tracking details, manage Bee Points, and approve customer reviews.

Only pre-authorized administrator email accounts can sign in. Public visitors cannot register or view this panel.

### How to Access & Sign In
1. Open your browser and go to **`https://honeybeelearning.co.in/admin.html`** (or `/admin`).
2. On the **Sign In to Dashboard** screen:
   - Enter your authorized **Admin Email or Username** (using your full authorized email address is recommended).
   - Enter your **Password**.
3. Click **Sign In 🔑**.

![HoneyBee Learning Admin Sign-In Screen](images/admin-guide/01-admin-login.png)
*Figure 1: The HoneyBee Learning Admin Sign-In screen.*

### How to Sign Out
When you finish working—especially on a shared computer:
1. Look at the bottom-left corner of the dark brown sidebar.
2. Click **Sign Out 🚪**.
3. You will be returned to the Sign-In screen immediately.

### Recommended Browsers
For the best layout and smooth CSV exports, use an up-to-date version of:
- **Google Chrome** or **Microsoft Edge** (Desktop / Laptop recommended for entering detailed orders)
- **Apple Safari** or **Mozilla Firefox**
- Mobile browsers work for quick order checks and status updates; tap the **☰** menu button in the top-left corner to open the sidebar.

### Important Precautions
- **Never share your login password** or save it on public/shared devices.
- **Protect customer phone numbers:** Mobile numbers are hidden by default (for example, `98••••3210`) when browsing tables so you can safely work without exposing full phone numbers on screen. Only reveal full numbers when needed.
- **Use Exported CSV files carefully:** Exported files contain customer names, addresses, and phone numbers. Store them privately and do not share them publicly.
- **Double-check before deleting:** Deleting an order or a Bee Points customer permanently removes that record.

---

## B. Admin Dashboard Overview

After signing in, you land on **Business Overview** (`Overview` in the sidebar).

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/02-business-overview.png`  
> *Capture the full Business Overview screen showing the top filter bar, the 12 KPI summary cards, and the trend charts.*

### 1. Top Control Bar (Available Across the Panel)
At the top of every screen, you will see:

| Control | What It Does | Which Sections Use It |
|---|---|---|
| **Date Range** (`Today`, `Yesterday`, `Last 7 Days`, `Last 30 Days`, `Custom Range`) | Picks the time window you want to examine. Choosing **Custom Range** reveals **Start Date → End Date** boxes and an **Apply** button. | Overview, Customer Visits, Customer Journey, Product Analytics, Marketing Analytics, Bee Points transaction history, Recent Activity *(optional on CRM Analytics)*. |
| **Comparison Period** (`vs Previous Period`, `vs Previous Day`, `vs Previous 7 Days`, `vs Previous 30 Days`, `vs Previous Month`) | Compares the selected period against an earlier period and shows green/red percentage arrows on Overview cards. | Overview. |
| **Status Pill** (`Synced · HH:MM:SS` or `Partial`) | Shows when data was last loaded from the server. | All sections. |
| **🔄 Refresh** | Reloads fresh numbers across all tabs without refreshing the entire browser page. | All sections. |

### 2. Overview Summary Cards (KPIs)

| Card | What It Represents & Means | Why Monitor It | What To Do If Unusual |
|---|---|---|---|
| **Website Visits (Sessions)** | Total visits to your storefront in the selected dates, plus average time spent per visit. | Shows overall store traffic volume and interest. | If visits drop sharply, check whether Instagram/WhatsApp links or ads are running properly. |
| **Unique Visitors** | Number of distinct browsers/people who visited, plus average pages viewed per visit. | Tells you how many individual people—not just repeat clicks—saw your store. | If pages per visit is near `1.0`, visitors may be leaving after one page; check your landing page links. |
| **New Visitors** | First-time visitors who have not visited before. | Measures how well your reels, ads, and search results bring in fresh parents. | If low, boost social sharing, reels, or referral campaigns. |
| **Returning Visitors** | People coming back for a second or later visit. | Parents often compare books before messaging on WhatsApp; returning visits indicate strong buying intent. | If high, ensure WhatsApp support and product details are clear so they convert into orders. |
| **Total Page Views** | Total number of pages opened across the website. | Shows overall browsing depth. | Compare against Unique Visitors to see if people explore multiple pages. |
| **Product Views** | How many times visitors opened individual product details. | Shows which visitors are seriously considering specific books or return gifts. | If visits are high but Product Views are low, feature popular products higher on the homepage. |
| **WhatsApp Enquiries** | Number of times visitors clicked a WhatsApp order/enquiry button. *(Important: This counts clicks/enquiries, not confirmed sales.)* | Measures how many leads your website generates for your team. | Follow up quickly on WhatsApp; check if visitors have pricing or customisation questions. |
| **Confirmed Orders** | Verified orders recorded in your Order CRM / Bee Points Ledger for the period (excluding Cancelled orders), plus your all-time Bee Points order count below. | Tracks real completed sales, not just clicks. | If WhatsApp Enquiries are high but Confirmed Orders are low, review follow-up speed or make sure all WhatsApp orders are entered into Order Management. |
| **Confirmed Revenue** | Total order value (`Selling Price + Shipping Collected`) from non-cancelled orders in the selected dates. | Measures actual sales income. | Cross-check if all confirmed orders from WhatsApp/Instagram were entered in Order Management. |
| **Average Order Value** | `Confirmed Revenue ÷ Confirmed Orders` for the period. | Shows how much a typical customer spends per order. | If AOV drops, suggest combo packs, stationery add-ons, or gift sets during WhatsApp conversations. |
| **Reviews Received** | New customer reviews submitted in the selected period, plus the total published reviews in your store archive. | Tracks customer satisfaction and fresh social proof. | Open the **Reviews** tab to approve pending parent feedback, or send the review link after delivery. |
| **Bee Points (Period / Outst.)** | `+Points Issued / -Points Redeemed` in the period, plus total active points held by all customers below. | Helps you monitor loyalty engagement and upcoming reward redemptions. | Remind repeat parents about their Bee Points balance to encourage reorders. |

*Example:* Suppose in **Last 7 Days**, you see **1,200 Website Visits**, **85 WhatsApp Enquiries**, **18 Confirmed Orders**, and **₹14,400 Confirmed Revenue**. Your Average Order Value is `₹14,400 ÷ 18 = ₹800`. Around 1 in 5 WhatsApp enquiries became a confirmed order—if enquiries rise to 150 next week without orders rising, it signals a follow-up or pricing bottleneck.

### 3. Overview Charts & Snapshots
1. **Daily Traffic & Enquiries Trend:** A line graph comparing **Visits** (amber), **Product Views** (blue), and **WhatsApp Enquiries** (green) day by day. Spikes show which days your posts or ads drove action.
2. **Conversion Funnel Snapshot:** Shows how many visitors moved from **Website Visitors → Product Views → Personalisation Started → WhatsApp Enquiries → Confirmed Orders**. Click **Full Journey →** for all 11 milestones.
3. **Top Products (Views & Enquiries):** Top 5 books/packs attracting the most interest. Click **All Products →** for the full product table.
4. **Traffic Sources:** Top 6 channels (Direct, Instagram, WhatsApp, Google Search, etc.) bringing visitors and enquiries. Click **Marketing →** for campaign breakdowns.

---

## C. Customer Management

Click **Customers** in the **Operations** section of the sidebar to open the **Customer Directory**.

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/03-customers-directory.png`  
> *Capture the Customers table and an open Customer Profile popup.*

### Privacy Design
Customer profiles are created **only from real business records**—Bee Points accounts, Confirmed Orders in Order Management, and submitted Reviews. Anonymous website browsers are never identified or merged into customer profiles.

### What Information Is Displayed

| Column | Meaning |
|---|---|
| **Customer** | Customer's full name and short internal ID. |
| **Mobile** | 10-digit mobile number (masked by default, e.g., `98••••3210`). |
| **First Activity** | Earliest recorded customer/order date. |
| **Last Activity** | Most recent update or order date. |
| **Confirmed Orders** | Total active (non-cancelled) orders recorded for this customer. |
| **Total Spent** | Total order value spent across active orders. |
| **Bee Points** | Current active Bee Points balance (`🐝`). |
| **Reviews** | Number of reviews matched to this customer. |
| **Profile** | **View Profile** button to open full history. |

### How to Find a Customer & View Details
1. Type a customer's **name**, **mobile number**, or **notes** into the search bar (`Search customer name, mobile, or notes...`).
2. To see full phone numbers instead of masked digits, click **Show Full Mobiles** at the top right of the card. Click **🙈 Mask Mobiles** to hide them again. *(Note: This toggle also applies to the Bee Points and Order Management tables.)*
3. Click **View Profile** on any customer row to see:
   - Mobile number, Bee Points balance, and Orders / Spent totals.
   - Notes saved on their account.
   - **Confirmed Orders** list (order number, product, amount, date).
   - **Bee Points Ledger** (every earn, redeem, adjustment, and reversal entry).
   - **Reviews** submitted by or linked to that customer.
4. Click **⬇ Export CSV** to download the customer list. *(Tip: Toggle **Show Full Mobiles** first if you want unmasked numbers in the CSV.)*

### View-Only vs Editable Information
- The **Customers** screen itself is **view-only**—you cannot edit fields directly on this tab.
- To **add or edit** a customer's name, mobile, Bee Points balance, or notes manually, go to **Bee Points → ➕ Add Customer** or **✏️ Edit**.
- To update a customer's **email or delivery address**, create or edit an order for them in **Order Management** (saving an order with a 10-digit mobile number automatically links or creates their customer record and saves their latest delivery address).

---

## D. Customer Orders & Order CRM

Click **Order Management** in the **Operations** section of the sidebar. The orange badge next to **Order Management** shows how many active orders are currently **awaiting shipment**.

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/04-order-crm-list.png`  
> *Capture the Order Management screen showing the quick summary cards, filter bar, and orders table.*

At the top of Order Management, you have two sub-tabs and two action buttons:
- **📋 Orders & Entry** (default view: summary cards, search/filters, and orders table)
- **📈 CRM Analytics** (detailed financial KPIs and 7 business charts)
- **➕ Create New Order** (opens the order entry form)
- **⬇ Export CRM CSV** (downloads all orders matching your current search/filters)

---

### 1. Creating a New Order

Click **➕ Create New Order** to open the 8-part order form. Required fields are marked with `*`.

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/05-create-order-modal.png`  
> *Capture the Create New Order form showing Sections A–D and the Financial Summary box in Section E.*

#### Section A: Order Information
- **Order ID (Auto-generated):** Automatically created when you save (format `HBL-YYYYMMDD-XXXX`, e.g., `HBL-20261218-A4F2`). You do not need to type this.
- **Order Date** *(required)*: Defaults to today; change if entering a past order.
- **Order Status** *(required)*: Select the current stage (default: `Confirmed`). See the full status table below.
- **Expected Delivery Date:** Target delivery date (also synced to the Shipping section).
- **Order Notes:** Any internal packing or gift instructions.

#### Section B: Customer Information
- **Quick-fill Existing Customer:** For repeat buyers, pick their name from this dropdown at the top-right of Section B to automatically fill in their Name, Mobile, Email, and saved Delivery Address.
- **Customer Name** *(required)*: Full name of the buyer.
- **Mobile Number:** 10-digit mobile number (used to link/create the customer's Bee Points profile).
- **Email:** Optional customer email.
- **Full Delivery Address, City, State, PIN Code:** Full shipping address (PIN Code must be 6 digits if entered).

#### Section C: Child & Personalisation Information
- **Child Name:** Name printed on the book/gift (also searchable from the Orders table).
- **Child Age:** e.g., `4 years`.
- **Book Theme:** e.g., `Unicorn`, `Dinosaur`, `Space`, `Ocean`.
- **Personalisation Details:** Spelling notes, cover photo status, birthday message, or special custom requests.

#### Section D: Product Information (Single or Multiple Products)
Each order starts with **Book / Product #1**. To add more books or return-gift items under the same order, click **➕ Add Another Book / Product**.
- **Catalog Quick-Pick (Optional):** Choose a product from your catalog to automatically fill **Product / Book Name**, **Book Type**, and **Item Selling Price (₹)**.
- **Book Type** *(required)*: `Activity Books`, `Reusable Books`, `Story Books`, `Ocean Learning Kits`, `Return Gifts`, `Other Learning`, or `Custom Order`.
- **Product / Book Name** *(required)*: Product title (or enter a custom name).
- **Number of Pages:** Optional page count (e.g., `40`).
- **Quantity** *(required)*: Number of units/sets (minimum `1`).
- **Item Selling Price (₹):** Unit price per item. Changing quantity or item price automatically recalculates the **Selling Price (₹)** in Section E.
- **Product Description / Notes:** Size, lamination, or item-specific details.
- Click **✕ Remove** on any extra row if added by mistake (at least one item is required).

#### Section E: Financial Information & Profit Calculation
Enter all revenue and cost figures (negative numbers are not allowed):
- **Selling Price (₹)** *(required)*: Final product price charged to the customer. *(Note: There is no separate "Discount" box—if you give a discount, enter the final discounted amount in **Selling Price**.)*
- **Manufacturing Cost (₹):** Printing / book production cost.
- **Stationery Cost (₹):** Cost of included pencils, crayons, markers, erasers, etc.
- **Packaging Cost (₹):** Box, envelope, thank-you card, and wrapping cost.
- **Shipping Collected from Customer (₹):** Shipping fee paid by the customer. Click **🎁 Free Shipping (₹0 Collected)** to set this to `₹0`.
- **Actual Courier / Shipping Expense (₹):** Actual postage/courier charge you paid. **Always enter this even when giving Free Shipping**, so your net profit stays accurate!
- **Bee Points Awarded:** Points to award for this order. Click **Auto (10/₹100)** to calculate `10 points per ₹100` of Selling Price, or enter a custom whole number.
- *(Limitation: There is no separate payment status, UPI/Cash method, or partial-payment ledger in this screen.)*

**Automatic Calculation Box (Bottom of Section E):**
- **Order Total** = `Selling Price + Shipping Collected`
- **Total Expenses** = `Manufacturing Cost + Stationery Cost + Packaging Cost + Actual Courier Expense`
- **Estimated Net Profit** = `Order Total − Total Expenses` (shown in green when profitable, red if a loss, alongside profit margin `%`).

#### Simple Numerical Examples (Order Value vs Cost vs Profit)

**Example 1 — Customer Pays Shipping:**
- Selling Price: `₹500`
- Shipping Collected from Customer: `₹50` → **Order Total = `₹550`**
- Costs: Manufacturing `₹150` + Stationery `₹20` + Packaging `₹30` + Actual Courier Paid `₹60` → **Total Expenses = `₹260`**
- **Estimated Net Profit** = `₹550 − ₹260 = ₹290` (`52.7%` margin)

**Example 2 — Free Shipping Order:**
- Selling Price: `₹390`
- Shipping Collected from Customer: `₹0` (Free Shipping) → **Order Total = `₹390`**
- Costs: Manufacturing `₹180` + Stationery `₹40` + Packaging `₹25` + Actual Courier Paid `₹85` → **Total Expenses = `₹330`**
- **Estimated Net Profit** = `₹390 − ₹330 = ₹60` (`15.4%` margin)  
*(Notice how entering `₹85` as Actual Courier Expense prevents overstating your profit!)*

#### Section F: Marketing Attribution Source
Choose where the customer came from: `Website`, `Instagram`, `WhatsApp`, `Facebook`, `Google Search`, `Referral`, `Direct`, or `Other`.

#### Section G: Shipping & Courier Tracking
- **Integration Provider:** Keep **Manual Entry (Active)** selected. *(Note: `Shiprocket`, `NimbusPost`, and `Shippo` appear as API-ready placeholders, but live courier integration is not connected yet.)*
- **Courier Company:** Type or pick from presets (`India Post`, `DTDC`, `Delhivery`, `Blue Dart`, `Professional Couriers`, `Xpressbees`, `ST Courier`, `Shiprocket`, `NimbusPost`, `Local / Hand Delivery`, `Other`).
- **Shipping Status:** Choose from the 8 shipping statuses below.
- **Tracking Number / AWB:** Consignment or AWB number.
- **Tracking URL:** Full tracking web link starting with `https://` or `http://`. Click **Auto-fill** to prefill standard courier links (for couriers like Delhivery, Xpressbees, Shiprocket, NimbusPost, the tracking number is inserted automatically once entered).
- **Shipment Date, Actual Delivery Date, Shipping Notes:** Optional dispatch dates and parcel remarks.

#### Section H: Customer Review & Feedback (Optional)
If a parent has already shared feedback for this order:
- Select **Rating (1–5)**, **Review Date**, and enter **Customer Feedback**.
- Saving the order automatically saves this feedback as an **Approved** review linked to the order and customer, so it appears on your Reviews dashboard and storefront.

Click **Save Order ✓** to create the order.

---

### 2. Understanding Order & Shipping Statuses

#### Order Statuses (Business Meaning & Bee Points Effect)

| Order Status | When to Use It | Included in Revenue / Profit? | Effect on Bee Points |
|---|---|---|---|
| **Pending** | Order inquiry received or awaiting customer confirmation/payment before printing. | Yes (included in active totals; counted in Pending KPI) | **No points credited yet.** Target points are saved and awarded only when moved to an eligible status. *(Moving a credited order back to Pending reverses points.)* |
| **Confirmed** | Order confirmed and ready for personalisation/printing. | Yes | **Eligible:** Credits Bee Points once (if > 0 and linked to a 10-digit mobile). |
| **In Progress** | Book is currently being personalised, printed, or packed. | Yes | **Eligible:** Credits Bee Points once (if not already credited). |
| **Ready to Ship** | Packed and waiting for courier pickup. | Yes | **Eligible:** Credits Bee Points once (if not already credited). |
| **Shipped** / **Dispatched** | Handed over to courier (`Dispatched` is kept for compatibility with earlier orders). | Yes | **Eligible:** Credits Bee Points once (if not already credited). |
| **Delivered** | Parcel reached the customer. | Yes (counted in Delivered KPI) | **Eligible:** Credits Bee Points once (if not already credited). |
| **Cancelled** | Order cancelled before completion/delivery. | **No — Excluded** from all revenue, cost, profit, and AOV metrics | **Reverses** any previously credited Bee Points and removes the order from the customer's spend/order count. |
| **Returned** | Delivered parcel was returned by customer/courier. | **Important Limitation:** Still included in revenue/profit totals unless changed to Cancelled or costs/prices are adjusted | **Reverses** any previously credited Bee Points (same as Cancelled for points). |

#### Shipping Statuses
`Not Shipped` → `Ready to Ship` → `Shipped` → `In Transit` → `Out for Delivery` → `Delivered` (or `Delivery Failed` / `Returned`).  
*(Orders with Order Status not Cancelled/Delivered/Returned and Shipping Status `Not Shipped` or `Ready to Ship` are counted in the **Awaiting Shipment** badge.)*

---

### 3. Managing Existing Orders

#### Searching & Filtering
- **Search Box:** Matches **Order ID**, **Customer Name**, **Mobile Number**, **Child Name**, **Product Name**, or **Tracking Number**.
- **Filters:** Narrow the list by **From Date**, **To Date**, **Order Status**, **Book Type**, **Marketing Source**, or **Courier** (including `No Courier Assigned`).
- Click **↺ Reset Filters** to clear all search and filter controls.

#### Row Actions (Rightmost Column)
1. **View:** Opens the complete **Order Details** popup showing customer & delivery address, child details, itemized products, financial breakdown, clickable tracking link, linked review, and full **Status History** audit trail.
2. **✏️ Edit:** Opens the full order form prefilled with the latest saved order details.
   - *Editing Points:* If points were already credited and you change **Bee Points Awarded** (for example, `50 → 80` or `80 → 35`), the system applies **only the difference** (`+30` or `-45`) and logs an adjustment transaction.
   - *Reassigning Customer:* If you pick a different customer or change the 10-digit mobile number to a different customer, the system automatically removes the order amount, order count, and credited points from the old customer and applies them to the new customer.
3. **🔄 Status:** Opens a quick popup to change **Order Status** with an optional note (for example, `Printing finished`).
4. **🚚 Ship:** Opens a quick popup to update **Courier Company**, **Tracking Number**, **Tracking URL**, **Shipment/Expected/Delivery Dates**, **Shipping Status**, and **Shipping Notes**.
   - **Using Tracking Links:** Whenever a valid Tracking URL (`https://...`) is saved, the **Tracking No.** in the Orders table and inside **View** becomes a clickable blue link (`AWB123 ↗`) that opens the courier's tracking page in a new tab.
   - **📡 Check Live Provider Status:** Because live courier APIs are not connected yet, clicking this button confirms that manual mode is active and does not pull live courier updates.
5. **🗑️ Delete:** Opens a confirmation popup (`Delete Order?`). Confirming **permanently deletes** the order, its items, shipping record, and status history. Any Bee Points credited for that order are automatically reversed from the customer's balance, and a reversal entry is kept in Bee Points Transaction History.

> **⚠️ Check Before Cancelling or Deleting an Order:**  
> Cancelling or deleting an order that already awarded Bee Points will automatically deduct those points from the customer's Bee Points balance. If the customer has already redeemed some of those points, their balance stops at `0` (never goes negative) and the unrecovered points are logged in their transaction history.

---

### 4. Order Reports & CRM Analytics

Switch to **📈 CRM Analytics** inside Order Management to see full business performance.

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/06-crm-analytics.png`  
> *Capture the CRM Analytics sub-tab showing the 10 KPI cards and the Revenue/Profit/Book Type/Source/Repeat Customer charts.*

#### Analytics Scope Selector
Choose which orders are included in the analytics:
- **All Time CRM Orders** (default — counts every order in your database, even if you have more than 1,000 orders)
- **Match Top Date Filter** (uses the global Date Range at the very top of the admin panel)
- **Match Current Table Filters** (matches whatever search/filters you currently set in the Orders table)

#### The 10 CRM KPI Cards (All Financial Metrics Exclude Cancelled Orders)
1. **Total Orders (Excl. Cancelled)** (shows cancelled count in footer)
2. **Total Revenue** (`Selling Price + Shipping Collected`)
3. **Total Manufacturing Cost** (shows total Stationery Cost in footer)
4. **Total Packaging Cost**
5. **Total Shipping Expense** (actual courier expense paid)
6. **Total Estimated Profit** (with overall profit margin `%`)
7. **Average Order Value**
8. **Delivered Orders**
9. **Pending Orders** (`Pending`, `Confirmed`, `In Progress`, `Ready to Ship`)
10. **Awaiting Shipment** (`Not Shipped` / `Ready to Ship` among active orders)

#### The 7 CRM Charts
1. **Revenue Over Time** — Daily revenue trend line.
2. **Net Profit Over Time** — Daily profit trend line (with dashed zero line if any day had a net loss).
3. **Orders by Book Type** — Order count and revenue by book category.
4. **Orders by Marketing Source** — Order count and revenue by channel (`WhatsApp`, `Instagram`, `Website`, etc.).
5. **Order Status Distribution** — Count and percentage of orders in each status.
6. **Most Profitable Products** — Top products ranked by net profit, margin `%`, and order count.
7. **Repeat vs New Customers** — Compares 1-order customers against 2+ order repeat customers (counts, share `%`, and revenue).

#### Exporting Orders to CSV
1. Apply any search or filters you want in **Orders & Entry** (or reset filters to export everything).
2. Click **⬇ Export CRM CSV** (top right of Order Management, or inside **Settings**).
3. A `.csv` file (`honeybee-crm-orders-YYYY-MM-DD.csv`) downloads containing **all** matching orders (even beyond 1,000 records), including:
   - Order ID, Order Date, Order Status, Customer Name, Mobile *(unmasked in CRM export)*, Email, Full Address, City, State, PIN Code
   - Child Name, Child Age, Book Theme, Personalisation Details
   - Book Type, Product Name, Pages, Quantity
   - Selling Price, Shipping Collected, Order Total, Manufacturing Cost, Stationery Cost, Packaging Cost, Actual Shipping Cost, Net Profit
   - Bee Points Awarded, Traffic Source, Courier Company, Tracking Number, Tracking URL, Shipping Status, Shipment Date, Expected Delivery Date, Delivery Date, Order Notes

---

## E. Bee Points Management

Click **Bee Points** in the **Operations** section of the sidebar.

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/07-bee-points.png`  
> *Capture the Bee Points screen showing the 5 KPI cards, customer table, and Points & Redemption History.*

### What Are Bee Points & How Do Customers Earn Them?
**Bee Points** is HoneyBee Learning's customer loyalty rewards program. As a standard rule, customers earn **10 points per ₹100 spent** (for example, a `₹350` order earns `30` points; a `₹500` order earns `50` points), though admins can adjust the points awarded when entering an order. Customers can check their own balance using their 10-digit mobile number on the public **Bee Points** page of your website.

### What Is Displayed on the Bee Points Screen
- **5 Summary Cards:** `Registered Customers`, `Current Outstanding Points`, `Points Issued (All-Time)`, `Points Redeemed (All-Time)`, `Avg Points / Ledger Order`.
- **Bee Points Customers Table:** Search by name, mobile, or notes; sort by Highest Points, Highest Spend, Most Orders, or Recently Added. Shows Balance (`🐝`), Orders, Total Spent, Member Since, and **✏️ Edit** / **🗑️ Delete** buttons.
- **Most Active Customers:** Top 6 customers ranked by order count and points.
- **Points & Redemption History:** Detailed transaction log (filtered by the **top global Date Range**!). You can search by customer/order ref/notes or filter by type (`Earned`, `Redeemed`, `Adjusted`, `Refund`, `Reversal`, `Expired`).

### Managing Customers & Points Transactions

#### Adding or Editing a Bee Points Customer
- Click **➕ Add Customer** (or **✏️ Edit** on a row) to enter or update **Customer Name** *(required)*, **Mobile Number** *(required, 10 digits)*, **Bee Points**, **Total Orders**, **Total Spent (₹)**, and **Notes**.

#### Recording a Quick Order or Points Transaction (`📦 Record Order / Points`)
Use this button for quick loyalty updates or when redeeming rewards:

| Transaction Type | What It Does | When to Use |
|---|---|---|
| **Confirmed Order + Earn Bee Points** | Adds points (`10 pts per ₹100` suggested), increments customer's Orders & Total Spent, and creates a Confirmed order record. | Quick loyalty order entry when you do not need full cost/child/shipping CRM fields. *(For full cost, profit & shipping tracking, use **Order Management → ➕ Create New Order** instead—never record the same order in both places!)* |
| **Redeem Bee Points** | Subtracts the entered points from the customer's balance. Blocked if the customer does not have enough points. | When a customer claims a reward (for example, `100 pts` for ₹45 OFF). |
| **Manual Points Adjustment** | Adds (`+`) or subtracts (`-`) points without changing order totals. | Bonus goodwill points or manual corrections. |
| **Order Refund (Deduct Points & Order)** | Deducts points and, if Order Amount > 0, reduces Total Orders (`-1`) and Total Spent. | Recording a refund directly in the Bee Points ledger. |
| **Points Reversal** | Deducts reversed points (and order count/spend if Order Amount > 0). | Reversing mistakenly issued points. |
| **Points Expired** | Deducts expired points without changing order totals. | Expiring old points per policy. |

### Simple Examples of Points Changes
1. **Standard Order Completion:** Priya places a `₹500` order marked **Pending** with `50` Bee Points → her balance is still `0`. Once you change the order status to **Confirmed** (or **Delivered**), `50` points are added once.
2. **Order Cancelled Before Redemption:** Priya's `₹500` order (`50` pts) is **Cancelled** → `50` points are reversed (`0` balance), and her Orders/Spent counts decrease back by `1` / `₹500`.
3. **Order Cancelled After Customer Already Redeemed Points:**
   - Priya earned `100` points on a `₹1,000` order.
   - She redeemed `80` points on a reward, leaving `20` points in her account.
   - Later, that `₹1,000` order is cancelled.
   - Her balance drops from `20` to **`0`** (it never goes negative), the original `+100` earn record stays preserved, and the reversal note clearly records: **`reversed 20 of 100 pts (80 pts already redeemed / unrecovered)`**.

---

## F. Customer Reviews and Feedback

Click **Reviews** in the **Operations** section of the sidebar. The red badge shows how many new website reviews are waiting for your approval.

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/08-reviews-moderation.png`  
> *Capture the Reviews tab showing the 4 rating KPIs, rating distribution chart, and moderation table.*

### What Is Displayed
- **4 KPI Cards:** `Total Reviews`, `Average Rating`, `Awaiting Approval`, `5-Star Share`.
- **2 Charts:** `Rating Distribution` (`5 Stars` down to `1 Star`) and `Category-Wise Ratings`.
- **Moderation Table:** Filter by **Status** (`Pending Moderation`, `Approved (Dynamic)`, `Rejected`, `Published (reviews.json)`) and **Category** (`Activity Books`, `Reusable Books`, `Divine Series`, `Return Gifts`), or search by reviewer name, city, or quote.

### Understanding Review Statuses & Actions

| Status | Meaning | Actions Available |
|---|---|---|
| **Pending** | Submitted by a parent on the website (`Write a Review` page); **not yet visible publicly**. | Click **✓ Approve** to publish it to the website, or **✕ Reject** to hide it. |
| **Approved** | Approved by an admin (or captured inside an Order CRM entry); **visible on the live website**. | You can click **✕ Reject** later if you want to unpublish it. |
| **Rejected** | Hidden from the live website. | You can click **✓ Approve** later to publish it. |
| **Published** (`Static JSON`) | Built-in reviews stored in your website's static review file. | **View-only** inside the admin panel (cannot be edited or rejected here). |

---

## G. Website Visitors, Customer Journey & Marketing Analytics

These three sections under **Analytics** in the sidebar help you understand how parents find and browse your website. All three follow the **Date Range** at the top of the screen.

> **[Screenshot Pending — Capture after signing in]:** `docs/images/admin-guide/09-visits-and-marketing.png`  
> *Capture Customer Visits and Marketing Analytics showing the breakdown charts, UTM builder, and source table.*

### 1. Customer Visits (`Customer Visits`)
- **5 KPI Cards:** `Total Visits`, `Unique Visitors`, `First-Time vs Returning`, `Avg Session Duration`, `Pages / Session`.
- **3 Breakdown Charts:**
  - **Device Breakdown:** Mobile vs Desktop vs Tablet. *(Most parents browse on Mobile—keep mobile product descriptions short and clear!)*
  - **Browsers & OS:** Shows Chrome, Safari, Instagram In-App Browser, WhatsApp In-App Browser, Android, iOS, Windows, etc.
  - **Timezone / Region Estimate:** Estimated from the visitor's browser timezone (for example, `India (IST)`). *Note: This is only a timezone estimate, not exact GPS or city location.*
- **Visitor Sessions Log:** Search by landing page, referrer, campaign, or browser; filter by New/Returning, Device, or Traffic Source; click **⬇ Export CSV** to download the current log page.

### 2. Customer Journey (`Customer Journey`)
- **Enquiry vs Confirmed Order Notice:** Clicking a WhatsApp button counts as a **WhatsApp Enquiry** (a lead), **not** an automatic sale. Confirmed Orders are counted strictly from your verified orders in Order Management / Bee Points.
- **5-Stage Conversion Funnel:** Shows how many sessions progressed through:
  1. `Website Visitors`
  2. `Product Views`
  3. `Personalisation Started` (such as opening a Return Gift customisation modal)
  4. `WhatsApp Enquiries`
  5. `Confirmed Orders`
- **All 11 Tracked Journey Milestones Table:** Shows exact counts and `%` of opened sessions for actions including `Website opened`, `Home page viewed`, `Product category viewed`, `Product details viewed`, `Product personalisation started`, `Product personalisation completed`, `WhatsApp order button clicked`, `Review page visited`, `Review submitted`, `Bee Points page visited`, and `Bee Points lookup performed`.

### 3. Product Analytics (`Product Analytics`)
- **Category-Level Performance Cards:** Views, WhatsApp enquiries, confirmed orders, and enquiry conversion `%` across all 6 product categories.
- **🔥 Most Popular Products:** Top 5 products getting the highest views + WhatsApp enquiries.
- **💡 High Views, Low Enquiries:** Products with `3+` views but under `15%` WhatsApp enquiry rate—good candidates to improve photos, pricing clarity, or call-to-action text.
- **Product-Level Performance Table:** Search, filter by category, sort (`Most Views`, `Most Enquiries`, `Most Orders`, `Enquiry Conversion %`, `Name A–Z`), view category star ratings, and click **⬇ Export CSV**.

### 4. Marketing Analytics (`Marketing Analytics`)
- **Visitors & Enquiries by Source Chart & Table:** Compares `Direct`, `Instagram`, `WhatsApp`, `Facebook`, `Google Search`, `Referral`, and `Campaign` across Visits, Unique Visitors, Product Views, WhatsApp Enquiries, Confirmed Orders, and Confirmed Revenue.
- **UTM Campaign Link Builder:**
  1. Choose a **Landing Page** (`Homepage`, `All Products`, `Ocean Kits`, `Divine Stories`, `Return Gifts`).
  2. Fill in **utm_source** (e.g., `instagram`), **utm_medium** (e.g., `reel` or `status`), and **utm_campaign** (e.g., `summer_launch`).
  3. Click **📋 Copy Link** and paste that link into your Instagram bio, reel caption, WhatsApp broadcast, or Meta Ad.
- **UTM Campaign Performance Table:** Automatically tracks visits, visitors, product views, and WhatsApp enquiries for every tagged campaign link you shared.

---

## H. Other Admin Features (Recent Activity & Settings)

### 1. Recent Activity (`Recent Activity`)
- **Purpose:** A chronological feed of customer actions on your website for the selected top Date Range.
- **What It Displays:** Timestamp, Event badge (for example, `whatsapp_order_clicked`, `review_submitted`, `product_details_viewed`), Page / Product, Traffic Source / Campaign, short anonymous Visitor ID, and extra details.
- **Actions:** Search, filter by **Event Type**, click **🔄 Refresh Log**, or tick **Auto-refresh (30s)** to poll automatically every 30 seconds while you monitor a campaign launch.

### 2. Settings (`Settings`)
- **Purpose:** Check system health, view connected tools, and access quick CSV downloads.
- **Database & Tracking Health:** Shows green **Ready** (or amber **Setup Needed**) status pills for your connection, Bee Points, analytics, Order CRM, and reviews. Click **Re-check** to refresh diagnostics.
- **Connected Integrations:** Displays read-only status cards for **Google Analytics 4**, **Meta Pixel**, **Shipping Integration Layer** (`Manual Active`), and **Privacy & Opt-Out** (visitors who opt out via the storefront footer are respected automatically, and admin visits are excluded from visitor counts).
- **Setup Guide & Quick CSV Exports:** Lists database setup steps and provides one-click buttons for **Export Sessions CSV**, **Export Product Stats CSV**, **Export Customers CSV**, and **Export Order CRM CSV**.

---

## I. Common Daily Workflows

### Workflow 1: Morning Business Check (2 Minutes)
1. Sign in at `admin.html`.
2. Check the top Date Range (keep **Last 7 Days** or switch to **Today** / **Yesterday**).
3. Review **Overview** KPIs: **Website Visits**, **WhatsApp Enquiries**, **Confirmed Orders**, and **Confirmed Revenue**.
4. Check the sidebar badges:
   - Orange badge on **Order Management** = orders waiting to be packed/shipped.
   - Red badge on **Reviews** = new parent reviews waiting for approval.

### Workflow 2: Finding a Customer
1. Click **Customers** in the sidebar.
2. Type the customer's name or 10-digit mobile number in the search box.
3. Click **View Profile** to review their order history, Bee Points balance, transaction ledger, and reviews.

### Workflow 3: Creating a New Customer Order (Full CRM)
1. Click **Order Management → ➕ Create New Order**.
2. In **Section A**, verify **Order Date** and choose **Order Status** (e.g., `Confirmed` or `Pending`).
3. In **Section B**, either pick an existing buyer from **Quick-fill Existing Customer** or enter **Customer Name**, 10-digit **Mobile Number**, and **Delivery Address / PIN**.
4. In **Section C**, enter **Child Name**, **Age**, **Book Theme**, and **Personalisation Details**.
5. In **Section D**, choose a product via **Catalog Quick-Pick** (or enter custom details), set **Book Type**, **Pages**, **Quantity**, and **Item Price**. Click **➕ Add Another Book / Product** if the customer ordered multiple books.
6. In **Section E**, review **Selling Price**, enter **Manufacturing**, **Stationery**, **Packaging**, and **Actual Courier Expense** (click **🎁 Free Shipping** if shipping collected is `₹0`), and click **Auto (10/₹100)** to set Bee Points.
7. In **Section F**, select the **Marketing Attribution Source** (e.g., `WhatsApp` or `Instagram`).
8. In **Section G** & **H**, add shipping details or review feedback if already available, then click **Save Order ✓**.

### Workflow 4: Editing an Existing Order
1. Go to **Order Management**, find the order using the search box, and click **✏️** (Edit) on that row.
2. Update any field (address, child notes, item quantities, costs, points, or review).
3. Click **Save Order ✓**.

### Workflow 5: Marking an Order as Completed / Delivered
1. In **Order Management**, locate the order.
2. Click **🔄** (Update Status), select **Delivered**, optionally add a note, and click **Update Status ✓**.
3. If the order was previously **Pending**, moving it to an eligible status (**Confirmed** through **Delivered**) automatically awards its Bee Points once.

### Workflow 6: Updating Courier & Tracking Details
1. In **Order Management**, click **🚚** (Update Shipping) on the order row.
2. Select/type the **Courier Company** (e.g., `India Post`, `Delhivery`, `DTDC`).
3. Enter the **Tracking Number** and **Tracking URL** (or click **Auto-fill**).
4. Set **Shipping Status** (e.g., `Shipped` or `In Transit`) and **Shipment Date**.
5. Click **Save Shipping ✓**. The tracking number becomes a clickable link in the table.

### Workflow 7: Cancelling an Order
1. In **Order Management**, click **🔄** (or **✏️**) on the order.
2. Change **Order Status** to **Cancelled** and add a short note (e.g., `Customer requested cancellation`).
3. Save. The order is automatically excluded from revenue/profit totals, and any credited Bee Points are reversed once.

### Workflow 8: Checking & Adjusting Bee Points
1. Click **Bee Points** in the sidebar and search for the customer.
2. Check their **Balance 🐝** in the table.
3. To redeem points or make a manual adjustment, click **📦 Record Order / Points**, choose the customer, pick **Redeem Bee Points** or **Manual Points Adjustment**, enter the points and note, and click **Save Transaction ✓**.

### Workflow 9: Moderating Customer Feedback
1. Click **Reviews** in the sidebar.
2. Set the status filter to **Pending Moderation**.
3. Read each parent quote and rating, then click **✓ Approve** (to show it on the website) or **✕ Reject** (to keep it hidden).

### Workflow 10: Exporting Order Information
1. Go to **Order Management → 📋 Orders & Entry**.
2. Filter by date, status, book type, source, or courier (or click **↺ Reset Filters** to export all orders).
3. Click **⬇ Export CRM CSV** to download the full spreadsheet.

### Workflow 11: Checking Visitor & Marketing Performance
1. Set the top **Date Range** (e.g., `Last 7 Days` or `Last 30 Days`).
2. Open **Marketing Analytics** to compare **Instagram**, **WhatsApp**, **Google Search**, and **Direct** across Visits, Enquiries, Confirmed Orders, and Revenue.
3. Use the **UTM Campaign Link Builder** before posting new promotions so campaign clicks are tracked separately.

---

## J. Important Things to Remember

- **Customer Records:** Entering a 10-digit mobile number in **Order Management** automatically links to an existing Bee Points customer or creates a new one and updates their saved delivery address.
- **Bee Points Safety:**
  - Do **not** enter the same order in both **Order Management** and **Bee Points → Record Order / Points**—doing so creates two orders and credits points twice.
  - Changing an order from **Pending** to **Confirmed/Delivered** credits points once; changing to **Cancelled** or **Returned** reverses them.
- **Order Status vs Financial Accuracy:**
  - **Cancelled** orders are excluded from revenue, cost, and profit metrics.
  - **Returned** orders still appear in revenue/profit totals unless changed to Cancelled or adjusted manually.
  - Always enter **Actual Courier / Shipping Expense** even on **Free Shipping (`₹0`)** orders so Net Profit is never overstated.
- **Irreversible Actions:**
  - **Delete Customer** (in Bee Points) and **Delete Order** (in Order Management) are permanent. Prefer marking an order **Cancelled** instead of deleting it whenever you want to keep business history.
- **Privacy & Exports:**
  - Keep **Mask Mobiles** enabled when sharing your screen.
  - Treat exported CSV files as confidential customer data.

---

## K. Frequently Asked Questions (FAQ)

**1. How do I find a specific order quickly?**  
Go to **Order Management** and type the Order ID (e.g., `HBL-20261218`), customer name, mobile number, child's name, or tracking number in the search box.

**2. Can one order contain multiple books or products?**  
Yes. Inside **➕ Create New Order** (or **✏️ Edit**), click **➕ Add Another Book / Product** in Section D to add as many products/books as needed under a single Order ID.

**3. What happens to Bee Points if I cancel an order?**  
Any Bee Points credited for that order are automatically reversed from the customer's balance once, the order is removed from their order count and total spend, and a reversal record is added to Points & Redemption History.

**4. What if a customer already spent their Bee Points before their order was cancelled?**  
Their Bee Points balance stops at `0` (it never becomes negative). The original earn record stays preserved, and the reversal transaction clearly records how many points were actually reversed and how many remained unrecovered.

**5. How do I add or open a courier tracking link?**  
Open **🚚 Update Shipping** (or **✏️ Edit**) on the order, enter the **Courier Company** and **Tracking Number**, then paste the courier link in **Tracking URL** (or click **Auto-fill**). Once saved, click the blue **Tracking No. ↗** link directly in the Orders table or inside **View**.

**6. Does clicking "Check Live Provider Status" track parcels automatically?**  
Not yet. Shipping currently runs in **Manual Entry** mode. Live tracking via Shiprocket, NimbusPost, or Shippo requires a separate backend setup by your technical team.

**7. How do I check a customer's Bee Points balance and history?**  
You can view balances in **Bee Points** or **Customers**, or click **View Profile** in **Customers** to see their full order and Bee Points transaction history.

**8. How do I export order details to Excel / Google Sheets?**  
Go to **Order Management**, optionally apply filters, and click **⬇ Export CRM CSV**. The downloaded `.csv` file opens directly in Excel or Google Sheets and includes all matching orders (even over 1,000 orders).

**9. What should I do if I entered the wrong selling price, cost, or Bee Points?**  
Click **✏️ Edit** on the order in **Order Management**, correct the numbers, and click **Save Order ✓**. Customer spend and Bee Points differences adjust automatically without duplicating credits.

**10. How do I record a discount given to a customer?**  
There is no separate discount field—simply enter the final discounted amount in **Selling Price (₹)** (or per-item price).

**11. Why do WhatsApp Enquiries look much higher than Confirmed Orders?**  
**WhatsApp Enquiries** counts every time a visitor clicks a WhatsApp button on your website (a lead). **Confirmed Orders** counts only verified orders you save in Order Management or Bee Points.

**12. Why did a customer review not appear on the website immediately?**  
Reviews submitted on the website start with status **Pending** for safety. Go to **Reviews**, filter by **Pending Moderation**, and click **✓ Approve** to publish it.
