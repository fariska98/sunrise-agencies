# FUNCTIONAL REQUIREMENTS DOCUMENT (FRD)
# SUNRISE AGENCIES
## Hardware Distribution – Sales & Billing Management System

<p align="center"><img src="../assets/brand/logo-horizontal.svg" alt="Sunrise Agencies" width="420"></p>

**Version:** 1.2  
**Date:** 09 December 2026  
**Application:** Responsive Web Application  
**Frontend:** Flutter Web  
**Database:** Firebase Cloud Firestore  
**Authentication:** Firebase Authentication  
**State Management:** Provider  
**Design:** Modern, Minimal & Responsive

> **Change log – v1.2:** Business name changed from "Sunray Agencies" to "Sunrise Agencies". Brand logo added (see Section 6.1).

---

# 1. Project Overview

Sunrise Agencies is a hardware distribution business supplying hardware products to retail shops through a sales team.

The proposed application is a centralized Sales & Billing Management System designed to manage products, shops, orders, invoices, payments and sales statistics.

The system will have two user roles:

1. Admin
2. Salesman

The application will initially be developed as a web application, accessible from desktop computers, laptops, tablets and mobile browsers.

There will be no separate Android or iOS application in the initial release.

# 2. Project Objectives

- Centralized product management.
- Manage hardware product prices and categories.
- Manage all customer shops.
- Allow salesmen to create and manage orders.
- Generate professional invoices.
- Track customer payments and outstanding amounts.
- Provide daily sales information to salesmen.
- Provide complete business statistics to Admin.
- Simplify billing and reduce manual calculations.
- Support mobile-responsive sales operations.

# 3. User Roles & Permissions

## 3.1 Admin

Admin has complete access to the application.

Permissions:
- View Admin Dashboard.
- Add, edit and deactivate products.
- Manage product categories and brands.
- Manage product prices.
- Add, edit and deactivate shops.
- Add and manage salesmen.
- View all orders.
- Create and edit orders.
- View, create and edit all invoices.
- Cancel invoices with audit tracking.
- View all payments.
- Manage customer outstanding balances.
- View daily, weekly, monthly and yearly statistics.
- View salesman-wise performance.
- View product-wise sales.
- View customer-wise sales.
- Export reports.
- Manage company settings.
- View audit logs.

## 3.2 Salesman

Salesman can access the sales-related functionalities.

Permissions:
- Login with individual credentials.
- View ALL available shops.
- Search and select any shop.
- View all active products.
- View product rates.
- Create orders.
- Edit eligible orders.
- Generate invoices.
- Edit invoices.
- View own orders and invoices.
- View own daily sales statistics.
- Record customer payments.
- View payment history.
- View customer outstanding balances.
- Download and share invoices.
- View own sales history.

Restrictions:
- Cannot access Admin Dashboard.
- Cannot access weekly, monthly or yearly company statistics.
- Cannot view other salesmen's performance.
- Cannot add or modify master product prices.
- Cannot manage users.
- Cannot change application settings.
- Cannot access Admin-only reports.

**Invoice Editing Rule:** Salesmen can edit invoices they have created, while Admin can edit all invoices. Every edit must be recorded in the audit log, including previous and updated values.

# 4. Application Modules

## 4.1 Authentication

- Admin login.
- Salesman login.
- Username/email and password.
- Forgot password.
- Role-based access.
- Secure logout.
- Account activation/deactivation.

## 4.2 Admin Dashboard

The Admin Dashboard provides a complete business overview.

Statistics:
- Today's Total Sales.
- Weekly Sales.
- Monthly Sales.
- Yearly Sales.
- Total Orders.
- Total Invoices.
- Total Shops.
- Total Products.
- Total Payments Received.
- Total Outstanding.
- Top-Selling Products.
- Best Performing Salesmen.
- Recent Orders.
- Recent Invoices.

Dashboard filters:
- Today.
- Yesterday.
- This Week.
- This Month.
- Last Month.
- This Year.
- Custom Date Range.

## 4.3 Salesman Dashboard

The Salesman Dashboard will show only personal sales information.

- Today's Sales Amount.
- Today's Order Count.
- Today's Invoice Count.
- Today's Payment Collection.
- Today's Outstanding Amount.
- Recent Orders.
- Recent Invoices.
- Total Available Shops.

No weekly, monthly or yearly company statistics will be available.

## 4.4 Product Management

Admin can add, edit and manage hardware products.

**Product Fields:**

| Field | Description |
|---|---|
| Product ID | Auto-generated |
| Product Name | Product name |
| Product Code | Unique code |
| SKU | Optional |
| Category | Product category |
| Brand | Product brand |
| Description | Product description |
| Unit | Piece, Box, Packet, Kg, Meter etc. |
| Purchase Rate | Purchase price |
| Selling Rate | Standard selling price |
| Wholesale Rate | Wholesale price |
| Minimum Selling Rate | Optional restriction |
| Product Image | Optional |
| Stock Quantity | Optional |
| Status | Active / Inactive |

Features:
- Add products.
- Edit products.
- Delete or deactivate products.
- Search products.
- Filter by category.
- Filter by brand.
- Bulk product import through Excel/CSV.
- Bulk price updates.
- Product category management.

Salesmen can view products and applicable selling rates.

## 4.5 Shop / Customer Management

All shops will be accessible to both Admin and Salesmen.

**Customer Fields:**

- Customer ID.
- Shop Name.
- Owner Name.
- Contact Number.
- Alternative Number.
- Address.
- Place.
- GSTIN: Not required.
- Opening Balance.
- Credit Limit.
- Payment Terms.
- Status.

Features:
- Add shop.
- Edit shop details.
- Search all shops.
- View customer details.
- View customer purchase history.
- View invoices.
- View payment history.
- View outstanding balance.

Admin can manage all shops. Salesmen can view and select all shops.

## 4.6 Order Management

Salesmen can create orders for any shop.

**Order Workflow:**

1. Select shop.
2. Search products.
3. Add products.
4. Enter quantity.
5. Automatically fetch product rate.
6. Apply discount if permitted.
7. Calculate item total.
8. Calculate final order total.
9. Save order.

**Order Fields:**

- Order Number.
- Order Date.
- Customer Name.
- Salesman Name.
- Product List.
- Quantity.
- Unit.
- Rate.
- Discount.
- Total Amount.
- Notes.
- Order Status.

Order Status:
- Draft.
- Pending.
- Confirmed.
- Processing.
- Completed.
- Cancelled.

Features:
- Create order.
- Edit order.
- Duplicate order.
- View order.
- Search orders.
- Filter by date.
- Filter by shop.
- Filter by salesman (Admin).
- Convert order into invoice.
- Cancel order.

## 4.7 Billing & Invoice Management

This is the primary module of the application.

**GST IS NOT REQUIRED.**

The application will use simple billing without GST calculations, GST fields or tax breakup.

**Invoice Workflow:**

1. Select shop.
2. Select products.
3. Enter quantity.
4. Fetch product selling rate.
5. Apply discount if applicable.
6. Calculate subtotal.
7. Add optional additional charges.
8. Calculate grand total.
9. Enter amount received.
10. Generate invoice.

**Invoice Fields:**

- Company Logo: Sunrise Agencies logo.
- Company Name: Sunrise Agencies.
- Company Address.
- Contact Number.
- Invoice Number.
- Invoice Date.
- Customer Name.
- Customer Address.
- Product Name.
- Product Code.
- Quantity.
- Unit.
- Rate.
- Discount.
- Line Total.
- Additional Charges.
- Grand Total.
- Amount Paid.
- Balance Due.
- Payment Status.

**Invoice Formula:**

Subtotal = Sum of product quantity × product rate.

Grand Total = Subtotal − Discount + Additional Charges.

Balance Due = Grand Total − Amount Paid.

**Payment Status:**
- Paid.
- Partially Paid.
- Unpaid.

Features:
- Generate invoice.
- Edit invoice.
- Download PDF.
- Print invoice.
- Share through WhatsApp.
- View previous invoices.
- Search invoices.
- Filter by date.
- Duplicate invoice.
- Record partial payments.
- Credit sales.
- Cash sales.

**Invoice Editing Permissions:**

- Admin can edit all invoices.
- Salesman can edit invoices created by that salesman.
- Invoice edits must be recorded in audit history.
- The system must retain the original invoice information.
- Invoice numbers must remain unique.
- Cancelled invoices must not be permanently deleted.

## 4.8 Payment Management

Features:
- Record customer payments.
- Partial payments.
- Full payments.
- Multiple payments against an invoice.
- Customer-wise payment history.
- Invoice-wise payment history.
- Outstanding balance calculation.
- Payment receipt generation.

**Payment Methods:**
- Cash.
- UPI.
- Bank Transfer.
- Cheque.
- Other.

Payment fields:
- Payment ID.
- Customer.
- Invoice Number.
- Date.
- Amount.
- Payment Method.
- Transaction Reference.
- Collected By.
- Remarks.

## 4.9 Salesman Management

Admin can create and manage salesmen.

Fields:
- Name.
- Employee ID.
- Phone Number.
- Email.
- Username.
- Account Credentials.
- Status.

Features:
- Add salesman.
- Edit salesman.
- Activate/deactivate salesman.
- View salesman sales.
- View salesman payment collection.
- View salesman order history.
- View individual performance.

## 4.10 Reports & Statistics

**Admin Only**

Reports:
- Daily Sales Report.
- Weekly Sales Report.
- Monthly Sales Report.
- Yearly Sales Report.
- Custom Date Range.
- Salesman-wise Sales.
- Shop-wise Sales.
- Product-wise Sales.
- Payment Collection Report.
- Outstanding Report.
- Unpaid Invoice Report.
- Partial Payment Report.
- Top Customers.
- Top-Selling Products.

Export formats:
- PDF.
- Excel.
- CSV.

Salesmen will have access only to their own daily sales summary and transaction history.

## 4.11 Customer Ledger

Each shop will have a financial ledger.

Information:
- Opening Balance.
- Invoice Amounts.
- Payments Received.
- Credit Adjustments.
- Returns / Credit Notes.
- Current Outstanding.

## 4.12 Product Returns & Credit Notes

Optional but recommended.

- Product return.
- Return quantity.
- Return reason.
- Return amount.
- Customer credit adjustment.
- Credit note generation.
- Inventory adjustment if stock management is enabled.

## 4.13 Inventory Management

Optional module for future expansion.

- Opening Stock.
- Stock In.
- Stock Out.
- Current Stock.
- Stock Adjustment.
- Low Stock Alerts.
- Stock History.

Inventory can be activated when Sunrise Agencies wants to track warehouse stock.

## 4.14 Audit Logs

Track important actions.

- Product creation and editing.
- Product price changes.
- Order creation and editing.
- Invoice creation and editing.
- Invoice cancellation.
- Payment creation and correction.
- User activities.

# 5. Application Navigation

## Admin Sidebar

1. Dashboard
2. Products
3. Categories
4. Shops / Customers
5. Orders
6. Invoices
7. Payments
8. Salesmen
9. Customer Ledger
10. Inventory (optional)
11. Reports & Statistics
12. Audit Logs
13. Settings

## Salesman Navigation

1. Dashboard
2. All Shops
3. Products
4. Create Order
5. Orders
6. Invoices
7. Payments
8. Daily Sales
9. Profile

# 6. Responsive UI/UX Design

The application must be developed as a responsive web application.

## 6.1 Brand Identity

**Logo concept:** A hex nut (hardware) whose bore is a rising sun over a horizon, with the lines beneath suggesting the road / distribution network.

| Asset | File | Use |
|---|---|---|
| Logo mark | `assets/brand/logo-mark.svg` / `logo-mark-512.png` | App icon, favicon, collapsed sidebar, mobile app bar |
| Logo mark (dark) | `assets/brand/logo-mark-dark.svg` | Mark on navy/dark backgrounds (sidebar, dark theme) |
| Horizontal logo (light) | `assets/brand/logo-horizontal.svg` / `.png` | Login screen, expanded sidebar, invoice / report header |
| Horizontal logo (dark) | `assets/brand/logo-horizontal-dark.svg` / `.png` | Dark theme |

**Brand colours:**

| Name | Hex | Use |
|---|---|---|
| Sunrise Navy | `#0F2A44` | Primary – app bar, sidebar, headings |
| Sunrise Orange | `#FF7A1A` | Accent – primary buttons, highlights |
| Sun Gold | `#FFC23D` | Secondary accent – charts, badges |
| Horizon Cream | `#FFF4E0` | Light surfaces |
| Slate | `#5B6B7C` | Secondary text |
| Dark-theme Navy | `#1E4470` | Primary on dark backgrounds |

**Desktop Design:**
- Modern sidebar navigation.
- Dashboard statistic cards.
- Product data tables.
- Advanced filters.
- Professional invoice preview.
- Multi-column layouts.

**Mobile Browser Design:**
- Collapsible navigation or mobile drawer.
- Responsive dashboard cards.
- Mobile-friendly product listing.
- Easy shop selection.
- Large quantity controls.
- Simple order creation.
- Mobile-friendly billing screen.
- Responsive invoice preview.
- Touch-friendly buttons.

**Design Guidelines:**
- Minimal and modern interface.
- Professional business theme based on the Sunrise Agencies brand colours.
- Clean typography.
- Consistent icons.
- Attractive cards.
- Proper spacing.
- Light and dark themes.
- Smooth navigation.

The same web application must work on desktop and mobile browsers without requiring a separate mobile app.

# 7. Technology Architecture

| Component | Technology |
|---|---|
| Frontend | Flutter Web |
| UI Framework | Flutter |
| State Management | Provider |
| Database | Firebase Firestore |
| Authentication | Firebase Authentication |
| Storage | Firebase Storage |
| Notifications | Firebase Cloud Messaging |
| PDF | Flutter PDF packages |
| Charts | Flutter chart packages |
| Backend Functions | Firebase Cloud Functions |
| Security | Firebase Security Rules |

# 8. Firebase Database Structure

Recommended Firestore collections:

| Collection | Purpose |
|---|---|
| users | Admin and Salesman |
| products | Product master |
| categories | Product categories |
| brands | Product brands |
| customers | All shops |
| orders | Sales orders |
| invoices | Billing records |
| payments | Payment records |
| inventory | Stock information |
| returns | Product returns |
| credit_notes | Credit adjustments |
| settings | Company configuration |
| notifications | Notifications |
| audit_logs | Activity history |

GST-related collections and fields are not required.

# 9. Security Requirements

- Firebase Authentication.
- Role-based access.
- Admin-only statistics.
- Salesman-specific daily statistics.
- All-shop read access for Salesmen.
- Restrict product master price changes to Admin.
- Salesman invoice editing permissions.
- Secure payment records.
- Audit logs.
- Firestore Security Rules.
- Firebase App Check.
- Secure invoice numbering.
- Trusted backend validation for financial transactions.

# 10. Development Phases

**Phase 1 – Core Development**
- Project setup.
- Firebase integration.
- Authentication.
- Admin and Salesman roles.
- Product management.
- Shop management.

**Phase 2 – Sales & Billing**
- Order creation.
- Order editing.
- Invoice generation.
- Invoice editing.
- PDF invoices.
- Payment management.

**Phase 3 – Dashboard & Reports**
- Admin dashboard.
- Salesman daily dashboard.
- Daily sales.
- Weekly, monthly and yearly statistics.
- Customer ledger.
- Outstanding reports.

**Phase 4 – Advanced Features**
- Inventory.
- Returns and credit notes.
- Audit logs.
- Notifications.
- Excel and CSV exports.

**Phase 5 – Testing & Deployment**
- Desktop testing.
- Mobile browser testing.
- Billing calculations.
- Security testing.
- Performance optimization.
- Production deployment.

# 11. Acceptance Criteria

1. Admin and Salesman can log in securely.
2. Admin can manage all products.
3. Both roles can view all shops.
4. Salesmen can create and edit orders.
5. Salesmen can generate and edit their invoices.
6. Admin can edit all invoices.
7. GST is completely excluded.
8. Invoice calculations are accurate.
9. Payments and outstanding balances are correctly updated.
10. Salesmen can view their own daily sales.
11. Admin can view all business statistics.
12. The application works on desktop and mobile browsers.
13. All data is synchronized through Firebase.
14. Important financial changes are recorded in audit logs.

# 12. Final Project Scope

Sunrise Agencies will initially receive a single responsive web application built using Flutter Web and Firebase.

It will support:
- Admin account.
- Multiple Salesman accounts.
- Centralized product catalogue.
- All-shop access.
- Order management.
- Billing and invoice management.
- Invoice editing.
- Payment tracking.
- Customer ledger.
- Daily salesman statistics.
- Admin business analytics.

**GST is excluded. Separate Android and iOS applications are excluded from Version 1.**

The architecture should allow future expansion into inventory management, dedicated mobile applications and advanced distribution management without rebuilding the core system.
