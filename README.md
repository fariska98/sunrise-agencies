# Sunrise Agencies – Sales & Billing Management

Responsive Flutter Web + Firebase app for Sunrise Agencies (hardware distribution).
Requirements: [docs/FRD.md](docs/FRD.md). Brand assets: [assets/brand/](assets/brand/).

| | |
|---|---|
| Firebase project | `sunrise-agencies-app` (Firestore in `asia-south1`, Mumbai) |
| State management | Provider |
| Routing | go_router (role-guarded) |
| Money | stored and calculated as **integer paise** – never floating point |

## Status

**Phase 1 – Core Development: done**

- Firebase integration (Auth + Firestore), light/dark theme, responsive shell
  (sidebar → icon rail → mobile drawer).
- Authentication: sign in with email **or username**, forgot password, change password,
  sign out, deactivated accounts are blocked, one-time first-admin setup.
- Roles: Admin / Salesman navigation per FRD §5; routes guarded in the app **and**
  every rule enforced server-side in [firestore.rules](firestore.rules).
- Products: add/edit/deactivate, search, category/brand/status filters, CSV import
  (with template download), bulk % price update with rounding. Purchase rates live in
  the admin-only `product_costs` collection, so salesmen never receive them.
- Categories & brands management.
- Shops: add/edit/deactivate (admin), search by name/owner/phone/place/code,
  sequential codes (`SHP-0001`), credit limit, payment terms, opening balance,
  shop detail page, tap-to-call. Salesmen can view all shops.
- Salesmen: create logins (admin stays signed in), edit, activate/deactivate,
  send password-reset email.
- Audit log written for every create/update/price change (append-only; viewer added in Phase 4).

**Phase 2 – Sales & Billing: done**. A test build is live at
https://sunrise-agencies-app.web.app on the free Spark plan, awaiting client approval.

- Two billing engines, switched in **Settings → Billing engine** (`settings/system.serverBilling`):
  - **Test mode** (default, free plan): the app writes billing data itself in Firestore
    transactions, with the same maths, numbering and balance updates. Security rules allow
    it only while `serverBilling` is not true.
  - **Server-verified** (needs Blaze): all billing writes go through **Cloud Functions**
    ([functions/](functions/)), which check permissions, re-price every line from the
    product list, assign the number and update the shop balance in one transaction. The
    app can then only read billing data. Switching is refused, with an "Available with
    the Blaze plan" message, while the functions are not deployed.
- Numbering per Indian financial year, restarting 1 April: `ORD/26-27/0001`,
  `INV/26-27/0001`, `RCT/26-27/0001` (prefixes in Settings).
- Pricing: rate comes from the shop's price list (retail or wholesale). A salesman may
  give a line discount up to the limit in Settings, never below a product's minimum
  selling rate. Admins may change rates, give a bill discount and back-date bills.
- **Billing counter** ([lib/ui/pos/](lib/ui/pos/)): the home screen for everyone after sign-in (the
  admin overview moved to Dashboard, /dashboard). It works like a restaurant POS. The shop is picked at the top
  and every active product sits in a tappable grid with category chips and search (Enter adds
  the only match). The bill builds up beside the grid, or in a bottom sheet on phones. Tap a
  line to change its quantity or discount. **Save order** places an order. **Create bill**
  asks for any payment received, saves the invoice, then offers Share / Print / View. "More
  options" opens the full invoice editor with the cart for charges, notes or a bill discount.
  The cart survives moving between screens and is emptied when another user signs in.
- Orders: create (draft / place), edit, status changes, duplicate, cancel, convert to invoice.
- Invoices: create directly or from an order, additional charges, amount received at
  billing, edit (each earlier version kept under Revisions), duplicate, cancel (admin,
  only when no payments). A4 PDF with amount in words, print, download, share
  (phone share sheet, or PDF + WhatsApp link on desktop).
- Payments: against an invoice or on account, cash/UPI/bank/cheque, receipt PDF,
  void (admin, with reason). Shop outstanding = opening balance + invoices − payments.
- Settings: company details printed on bills, prefixes, salesman discount limit,
  bank/UPI details, footer and terms.
**Phase 3 – Dashboard & Reports: done** (all on the free plan; read-only, no new collections or rules)

- Period filter everywhere: Today, Yesterday, This week (from Monday), This month, Last month,
  This year (financial year, April–March) and Custom range. Phones get a dropdown.
- **Admin dashboard** (`/dashboard`): sales, payments received and orders for the chosen
  period. It also shows total outstanding, top-selling products, best salesmen, master-data
  counts, recent orders and recent invoices.
- **Salesman "My Summary"** (`/dashboard`): their own figures for today only (sales, invoice
  and order counts, collections, outstanding on their bills) plus recent orders and invoices.
  It never shows company totals.
- **Daily Sales** (salesman, `/daily-sales`): any day's own invoices, payments collected
  (by method), items sold and orders, with previous/next day.
- **Reports & Statistics** (admin, `/reports`):
  - summary cards and a sales-by-day/month column chart;
  - tables: day by day, salesman-wise, shop-wise (top customers), product-wise
    (top sellers), payment collection (by method and every receipt), outstanding by shop
    (over-limit highlighted), and unpaid & partly paid invoices with age in days;
  - every table exports to Excel (.xlsx) or CSV.
- **Customer Ledger** (admin, `/ledger`, also "Ledger" on a shop's page): opening or
  brought-forward balance, invoices (debit), payments (credit) and the running balance
  (Dr/Cr), for any period. It exports to CSV, and a PDF account statement can be printed,
  downloaded or shared on WhatsApp. It warns if the computed closing balance differs from
  the shop's stored balance.
- The calculations live in [lib/core/reports.dart](lib/core/reports.dart) and are unit
  tested. Cancelled invoices and voided payments never count. Live date-range queries are
  in [lib/services/report_service.dart](lib/services/report_service.dart), scoped like the
  security rules: a salesman only ever queries their own bills and collections.

**Phase 4 – Inventory, Returns, Audit Logs, Alerts: built, NOT deployed.** It runs on
the free plan and is tested on the emulators only. Do not deploy it until the client
approves the Phase 2–3 test build (see Deploy).

- **Inventory** (admin, `/inventory`). It is off until an admin presses **Turn on
  inventory** (`settings/system.inventoryEnabled`).
  - Each product's stock is in `products.stockQty`; `null` means not tracked, and those
    products are never blocked or deducted.
  - Opening stock is set when a product is added or imported, or later from the
    product's menu. Stock in, stock out and adjustments (a reason is required) are also on
    that menu, along with full history per product.
  - The **History** tab lists every movement for a period and exports it.
  - Low-stock level: a global default in the screen's settings menu, which a product's
    own "Low-stock alert at" field overrides.
  - Billing deducts stock on each invoice. Editing an invoice applies only the
    difference, and cancelling puts the stock back. Each invoice stores what it actually
    deducted (`invoices.stockOut`), so turning inventory on or off later never
    double-counts.
  - Every change writes an append-only `stock_moves` record.
  - The billing counter shows "26 in stock", "Only 2 in stock" or "Out of stock" on
    each product tile. A sale is never blocked: stock may go negative and is flagged.
- **Returns & credit notes** (admin; "Return items" on an invoice, list at
  `/credit-notes`). These are numbered `CN/26-27/0001` (prefix set in Settings).
  - Pick the lines and quantities to return. The credit is each line's net value: the
    line total less its share of any bill discount. Charges are not refunded. A line can
    never be credited beyond what was sold.
  - The credit lowers the shop's balance and the invoice's balance due. It can optionally
    put the goods back into stock.
  - Each credit note has a PDF and a WhatsApp share. It appears in the Customer Ledger and
    the account statement, and in a **Returns** table in Reports.
  - Cancelling a credit note (a reason is required) reverses all of it.
  - An invoice with returns cannot be edited or cancelled until its credit notes are
    cancelled.
- **Audit Logs** (admin, `/audit-logs`). This page shows every logged change, with
  filters for period, area and user, and search. Expand a row to see the before → after
  values. It exports to Excel or CSV.
- **Alerts** (bell in the header or sidebar). The alerts are worked out live from data
  already on screen, so they need no extra storage and no push:
  - out of stock;
  - low stock (admin only);
  - shops over their credit limit;
  - bills past the shop's payment terms;
  - orders waiting to be billed (admin), or the salesman's own drafts.
- **Excel export**. Every report table, the ledger, stock history and audit logs export
  to real `.xlsx` files as well as CSV. The writer is
  [lib/core/xlsx.dart](lib/core/xlsx.dart) and needs no extra service.
- The same stock and credit-note logic exists in both engines:
  - test mode: [lib/services/client_billing.dart](lib/services/client_billing.dart);
  - server: [functions/src/credits.ts](functions/src/credits.ts) and
    [functions/src/stock.ts](functions/src/stock.ts).

  The shared maths is in [lib/core/stock_calc.dart](lib/core/stock_calc.dart) and
  `functions/src/calc.ts`, and is unit tested on both sides.
- **Security-rule fix that must ship with Phase 4.** `clientBilling()` used to fail with a
  "permission denied" error when `settings/system` existed without a `serverBilling`
  field. Turning on inventory creates that document. The rule now reads the field with a
  default (`.get('serverBilling', false)`), and a rules test covers it.

## Run

```bash
flutter pub get
flutter run -d chrome          # uses the live Firebase project
```

First run: open the app → **"First time here? Set up the admin account"**. This only
works once; Firestore rules lock it after the first admin exists.

### Against local emulators (no production data touched)

Needs Java 21+ (Android Studio's bundled JBR works).

```bash
cd functions && npm install && npm run build && cd ..
firebase emulators:start --only auth,firestore,functions
flutter run -d chrome --dart-define=USE_EMULATORS=true
```

## Test

```bash
flutter analyze
flutter test                                  # money, billing maths, CSV import, validators, route access
cd tool/rules-test && npm install && npm test # Firestore security rules (emulator)
cd functions && npm run test:unit             # billing maths (same vectors as the Dart tests)
cd functions && npm test                      # full order → invoice → payment flow on the emulators
```

## Deploy

```bash
firebase deploy --only firestore   # security rules + indexes
firebase deploy --only functions   # billing functions – requires the Blaze (pay-as-you-go) plan
flutter build web --release
firebase deploy --only hosting     # serves build/web
```

After the client approves:

1. Deploy Phase 4 on the free plan: `firebase deploy --only firestore`, which sends the
   rules (including the `clientBilling()` fix) and the new indexes for `stock_moves` and
   `credit_notes`. Then run `flutter build web --release` and
   `firebase deploy --only hosting`. Wait until the indexes show as *Enabled* in the
   console before using Returns and stock history.
2. Upgrade the project to Blaze and run `firebase deploy --only functions`. This now
   includes `createCreditNote` and `cancelCreditNote`.
3. Sign in as admin and press **Settings → Switch to server-verified billing**.

Bills made in test mode stay valid, and numbering continues from the same counters.

## Project layout

```
lib/
  core/        theme, money (paise), billing maths, amount in words, validators, env
  models/      AppUser, Product, Customer, CatalogItem, billing (orders, invoices, payments, settings)
  services/    Firestore repositories, auth, audit log, CSV parser, billing (Cloud Functions), PDFs
  providers/   session, theme, live collection providers
  ui/          app shell, navigation, screens per module, shared widgets
functions/                 Cloud Functions (TypeScript): orders, invoices, payments, credit notes, stock
test/billing_vectors.json  shared billing test cases (Dart + TypeScript)
firestore.rules            role-based security rules (the real enforcement)
tool/rules-test/           security rules tests
```
