<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>QAPDA</strong></p>
<p>Hyperlocal Commerce Platform</p>
<p><em>Product Requirements &amp; App Flow Document</em></p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

<table>
<colgroup>
<col style="width: 35%" />
<col style="width: 64%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Prepared by</strong></p>
<p>Skipper / QAPDA Team</p></th>
<th><p><strong>Document Type</strong></p>
<p>Technical Product Specification</p></th>
</tr>
</thead>
<tbody>
<tr class="odd">
<td><p><strong>Category</strong></p>
<p>Innerwear &amp; Garments</p></td>
<td><p><strong>Geography</strong></p>
<p>Bangalore/Hyderabad (Phase 1) → Pan India</p></td>
</tr>
</tbody>
</table>

*CONFIDENTIAL — FOR TECHNOLOGY PARTNER USE ONLY*

| **01** | **Executive Summary** |
|--------|-----------------------|

QAPDA is a full-stack hyperlocal commerce system for the innerwear and garments category, built on a three-tier model: Brand → Retailer (B2B), Retailer → Customer (B2C), and a Hyperlocal Delivery Engine connecting both. The platform is anchored in Bangalore/Hyderabad for Phase 1, with a product catalog powered by Skipper brands inventory.

The system consists of the following interconnected modules:

- B2B Platform — Retailers purchase in bulk from the brand with deposit-linked credit limits

- Vendor System — Retailers become local vendors, list inventory, fulfill customer orders

- B2C / Hyperlocal App — Customers discover and order products from nearby vendors

- Fleet App — Delivery partner management for last-mile logistics

- Admin Panel — Central command for Skipper Brands to manage retailers, orders, settlements, and campaigns

- WhatsApp Commerce — Hybrid catalog-driven conversational commerce via WhatsApp

- Retailer Store OS — The franchisee's shop system: multi-brand SOR buying, POS billing, own products, online selling and delivery (Section 19)

- Settlement Engine — All money through the QAPDA account; weekly settlement for retailers, brands and riders (Section 20)

- Brand Panel — Brands list products with AI, pack with box and piece QR, and receive settlements (Section 14)

- AI Assistant — Voice and chat assistant inside every app and panel (Section 21)

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Revenue Model Summary</strong></p>
<p>Revenue flows from three sources: (1) Product margin on B2B sales to retailers (brand rate capped at 50% of MRP; franchisee earns his margin on refill — see Section 17); (2) Commission on B2C vendor settlements (monthly); (3) WhatsApp campaign monetization via controlled push to retail network.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **02** | **System Architecture Overview** |
|--------|----------------------------------|

The platform is structured as an interconnected ecosystem. Each layer feeds the next:

| **Platform / App**              | **Role & Users**                                                                                             |
|---------------------------------|--------------------------------------------------------------------------------------------------------------|
| B2B Website (Web + Admin Panel) | Skipper Brands admin manages retailer onboarding, orders, deposits, dispatch. Retailers place bulk orders.   |
| Vendor Panel (Web)              | Retailer switches role to vendor. Lists products, manages B2C inventory, sees customer orders.               |
| Retailer Mobile App             | Retailers browse Skipper catalog, place B2B orders, scan QR codes for received goods.                        |
| Customer App (B2C)              | End-customers discover nearby products, place orders, track delivery.                                        |
| Fleet / Delivery App            | Delivery partners see assigned orders, update pickup/delivery status in real time.                           |
| Admin Super Panel               | Skipper Brand team: full view of retailers, vendors, inventory, payments, settlements, campaigns.            |
| Brand Panel (Web)               | Each brand lists products with AI, packs with box and piece QR, manages B2B orders, returns and settlements. |
| WhatsApp                        | Automated order-taking, catalog sharing, and campaigns via WhatsApp API.                                     |

**Data Flow Summary:**

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>End-to-End Flow</strong></p>
<p>Retailer registers on B2B → Passes KYC &amp; admin approval → Pays mandatory deposit → Places first order at MRP → Receives goods with QR-coded parcels → Scans QR to update inventory → Switches to Vendor role → Lists products on B2C platform → Customers place orders → Fleet delivers → Admin settles monthly commissions.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **03** | **B2B Platform — Brand to Retailer** |
|--------|--------------------------------------|

This is the core revenue engine of the business. Retailers purchase Skipper brands innerwear and garments in bulk. The platform enforces a deposit-linked credit model to ensure financial security for the brand.

## 3.1 Registration & KYC Flow

All retailers must register and pass automated government API verification before they can transact.

### Registration Form Fields

- GST Number

- PAN Number

- Authorised Person ID (Aadhaar / Mobile / Other)

- Company Name (auto-fetched if GST is valid)

- Contact Details: Email, Phone, Address

### Verification Logic

- GST, PAN, and Aadhaar are validated via third-party government APIs (e.g., SignDesk, Karza, Digilocker)

- On successful API response: company legal name, address, and status are auto-populated

- On failure: registration maybe rejected with a specific error message

- Post API verification, the brand admin reviews the application and approves or rejects onboarding

- Only admin-approved retailers gain access to the deposit flow

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Tech Requirement</strong></p>
<p>Integrate third-party APIs: GST verification, PAN verification, Aadhaar/Digilocker. Admin approval queue with approve/reject/notes functionality.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 

## 

## 

## 

## 3.2 Onboarding Deposit & Purchase Limit Model

This is the central financial model of the B2B platform. The current franchisee fee model is in Section 18, which takes priority where the two differ. Retailers must make a mandatory advance deposit to unlock purchasing power.

| **Deposit Tier** | **Deposit Amount** | **Purchase Limit (2x)** | **First Order Requirement**                             |
|------------------|--------------------|-------------------------|---------------------------------------------------------|
| Option A         | ₹10,000            | ₹20,000                 | Mandatory first order of ₹20,000 at MRP (no discount)   |
| Option B         | ₹50,000            | ₹1,00,000               | Mandatory first order of ₹1,00,000 at MRP (no discount) |

### Deposit Rules

- The advance deposit is held as credit balance in the system

- Retailers can purchase up to 2x their deposit amount using this credit

- First order is always at MRP — no franchise discount applies

- Subsequent orders: retailer pays directly and receives the configured retailer margin on MRP (Section 17)

### Limit Increase (Top-Up Flow)

- Retailer can top up deposit to increase purchase limit

- New deposit must be \>= previous deposit amount

- New purchase limit = 2x the new deposit amount

- Example: Old deposit ₹10,000 → new deposit ₹10,000 → total deposit ₹20,000 → new limit ₹40,000

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Revenue Note</strong></p>
<p>First-order MRP pricing captures full retail margin. Repeat order configurable discount is the retailer's ongoing incentive. Deposit model de-risks credit exposure for the brand.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 3.3 Purchase Flow (Post-Onboarding)

| **Purchase Mode** | **Description**                                                                                                               |
|-------------------|-------------------------------------------------------------------------------------------------------------------------------|
| Direct Payment    | Retailer pays the exact order value directly. Receives the configured retailer margin (Section 17). Capped at purchase limit. |
| Deposit Top-Up    | Retailer adds new advance to increase limit. New limit = 2x new deposit. Replaces old limit.                                  |

### 

### Cart Features

- Size-wise selection: Each SKU selectable by size (S/M/L/XL/XXL etc.) with quantity per size in the same form.

- WhatsApp pending cart: Incomplete cart can be sent to retailer via WhatsApp reminder

- Order summary with itemised pricing, discount applied, and net payable amount

- Minimum order value enforced per deposit tier

## 3.4 QR-Based Dispatch & Inventory Sync

See Section 16 for the full box-and-piece QR flow, which extends and replaces this section. Each product piece dispatched from Skipper brands is assigned a unique QR code. This enables end-to-end product traceability and automatic inventory updates.

### Dispatch Process (Brand Side)

- On order confirmation, system generates a unique QR code per product unit

- QR encodes: Product ID, SKU, Size, Colour, Batch Number, Retailer ID, Order ID, Warehouse dispatch location, All Buyer details (Other details can be discusses)

- QR labels are printed and affixed to parcels before dispatch

### Receiving Process (Retailer Side)

- Retailer (or staff) scans QR code on each received parcel using the Retailer Mobile App

- Scan verification confirms items received match items dispatched

- Scanned items are automatically added to the retailer's inventory in the Vendor Panel

- Discrepancies (short delivery, wrong item) are flagged to admin immediately

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Tech Requirement</strong></p>
<p>QR code generation engine (per unit). Mobile QR scanner in Retailer App. Real-time inventory sync between scan event and Vendor Panel. Discrepancy reporting module.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 3.5 Return Flow

## 

## 

## 

## 

## 

## 

## 

| **04** | **Vendor System — Retailer as Local Vendor** |
|--------|----------------------------------------------|

Once a retailer receives their B2B order and scans inventory in, they automatically become a local vendor on the B2C platform. This is the bridge between the brand's B2B supply chain and the hyperlocal consumer market.

## 4.1 Vendor Onboarding

- Retailer logs into the Vendor Panel (same credentials as B2B)

- Adds shop address and selects location via GPS or map pin

- Admin sets delivery radius for that vendor (configurable: default 3–5 km)

- Vendor profile goes live — products now visible to customers within radius

## 4.2 Product Listing — Two Methods

### Method 1: QR Code Scan (Recommended)

- Vendor scans QR code on a received product

- Product details (name, image, size, price) auto-populate from Skipper master catalog

- Vendor confirms listing and sets available quantity

- Product is now live on their store within minutes

### Method 2: Manual Entry

- Vendor manually adds non-Skipper products (local inventory)

- Fields: Product name, category, price, size, images (multi-photo upload) or AI Suggested fields

- AI Image Generation: Vendor uploads front + back photos of garment → AI generates a clean product image with various angels (Videos in the future)

- QR code is generated Unit wise for each SKU and manually placed on the products

- Admin approval required for manually listed products before they go live

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>AI Feature — Smart Product Image Generation</strong></p>
<p>Vendor photographs garment front, back, and any side detailing using the mobile app. AI processes these into a professional product listing image (removing backgrounds, standardising layout). This removes the need for a photography studio for local retailer listings.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 

## 4.3 Hybrid Catalog Structure (QAPDA + Retailer)

The platform operates a two-layer catalog model:

| **Catalog Layer**                 | **Controlled By** | **Purpose**                                                                                      |
|-----------------------------------|-------------------|--------------------------------------------------------------------------------------------------|
| Central Catalog (Skipper / QAPDA) | Brand Admin       | Core innerwear packs, high-margin SKUs, liquidation inventory. Standard pricing locked by admin. |
| Retailer Catalog                  | Individual Vendor | Local products, store-specific inventory. Pricing flexible only for retailer's own SKUs.         |

- Each product carries: Product ID, Owner (QAPDA / Retailer), Retailer Mapping, Price, Inventory Source etc

- Central catalog products cannot be re-priced by retailers

- Own products are unlimited in the retailer's POS (Section 19.4); this cap applies to online listing only. Retailers can list a maximum of 20–30 (Flexible) local SKUs to maintain catalog quality

## 4.4 Vendor Admin Panel Features

- View all B2C customer orders received

- Process all received orders with QR scanner and move to ready for Pickup

- View own inventory (QR-scanned + manually listed)

- List and manage shop products

- Accept or reject incoming customer orders

- View monthly settlement statements and commission deductions

- Assign orders to the fleet

- Return Management

- Try and Buy management

- Whatsapp Commerce (Actively Considering)

| **05** | **B2C Platform — Customer App (Hyperlocal)** |
|--------|----------------------------------------------|

The customer-facing app enables consumers to discover and purchase innerwear and garments from nearby vendors with fast hyperlocal delivery. Product availability is entirely location-driven.

## 5.1 Location-Based Product Discovery

- App detects customer's GPS location on launch

- Displays only products stocked by vendors within the configured delivery radius

- Availability logic per product:

  - In Stock (nearby vendor has units) → Show with 'In Stock' badge

  - No local stock (vendor exists but 0 units) → Show as 'Out of Stock'

  - No vendor nearby → Product not shown at all

## 5.2 Customer Order Flow

1.  Customer opens app → Location detected automatically

2.  Browses available products within delivery radius and browses nearby store-wise

3.  Selects product → Chooses size and quantity → Adds to cart

4.  Few Products added to cart may have Try and Buy feature and can be returned as the delivery agent waits with a minimum cart value (Debatable)

5.  Checkout: selects delivery address, payment method

6.  Order placed → Nearest vendor is auto-assigned

7.  Vendor accepts order → Prepares product

8.  Delivery partner assigned → Picks up from vendor or uses own Delivery boy

9.  Product delivered to customer → Order marked complete

## 5.3 Payment Flow

| **Payment Type**                     | **Flow**                                                                                    |
|--------------------------------------|---------------------------------------------------------------------------------------------|
| Online Payment (UPI / Card / Wallet) | Customer pays at checkout → Payment routed to Admin account. Vendor settled monthly.        |
| Cash on Delivery (COD)               | Not applicable. COD replaced with QR-based UPI at doorstep → Payment goes to Admin account. |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>No Cash Policy</strong></p>
<p>All transactions — including doorstep payments — go through UPI QR code. This ensures complete payment traceability and prevents vendor-level cash leakage.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **06** | **Fleet App — Delivery Partner System** |
|--------|-----------------------------------------|

The Fleet App enables hyperlocal delivery partners to manage their assigned orders, track pickups, and update delivery status in real time.

## 6.1 Delivery Partner Features

- View all assigned orders with pickup and drop-off locations

- Accept or reject delivery assignments

- Real-time GPS tracking visible to customer and admin

- Mark order as: Picked Up → In Transit → Delivered

- Handle COD QR payment confirmation at doorstep

- Earnings dashboard: per-delivery payout, weekly totals

## 6.2 Order Assignment Logic

- System auto-assigns delivery partner based on proximity to vendor location

- If declined, order is reassigned to next nearest available partner

- Admin can manually reassign orders if needed

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Tech Requirement</strong></p>
<p>Real-time location tracking (Google Maps / MapmyIndia API). Push notifications for new assignments. Order status webhook to update customer app and admin panel in real time.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **07** | **WhatsApp Commerce** |
|--------|-----------------------|

QAPDA's WhatsApp-powered commerce layer

It enables customers and retailers to browse products, place orders, and receive updates via WhatsApp, without installing a separate app.

## 7.1 Architecture: Hybrid Catalog Model

The WhatsApp bot operates on a hybrid catalog — QAPDA's central products appear first, followed by the specific retailer's local inventory.

### Bot Retailer Identification

- Customer's phone number is mapped to their nearest retailer automatically

- Optionally: geo-location shared by customer to find nearest retailer

- Last purchase history used as fallback for repeat customers

### Catalog Display to Customer

- QAPDA products (central catalog) shown first — these are the primary revenue items

- Retailer's own local SKUs shown second — adds depth and engagement

- Maximum 20–30 SKUs per retailer to keep catalog manageable

## 7.2 Campaign Control Rules

- Only QAPDA / brand admin can send WhatsApp broadcast campaigns

- Retailers cannot send mass messages — they can only fulfill orders

- This ensures demand control and prevents spam or pricing conflicts

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Strategic Rule — Push vs Pull</strong></p>
<p>Push = Skipper Brands sends QAPDA products (drives core revenue). Pull = Customer requests → retailer products shown. Skipper Brands retains full demand control.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 7.3 Order Routing via WhatsApp

| **Order Type**         | **Routing Logic**                                                                   |
|------------------------|-------------------------------------------------------------------------------------|
| QAPDA Product Order    | Routed to nearest inventory location or assigned retailer based on delivery radius. |
| Retailer's Own Product | Routed directly to that specific retailer for fulfillment.                          |

## 7.4 Catalog Quality Control

- Retailers submit products for admin approval before listing on WhatsApp catalog

- Template-based uploads enforce consistent product format

- Admin can disable, edit, or remove any retailer listing

- Out-of-stock items are auto-disabled from the WhatsApp catalog

| **08** | **Admin Super Panel — Brand Command Centre** |
|--------|----------------------------------------------|

The Admin Panel is the central control system for Skipper brands. It provides full visibility and control over all retailers, vendors, orders, inventory, payments, and campaigns.

## 8.1 Core Admin Modules

| **Module**             | **Key Functions**                                                                                      |
|------------------------|--------------------------------------------------------------------------------------------------------|
| Retailer Management    | View, approve, reject, and manage all registered retailers. Track deposit amounts and purchase limits. |
| Order Management (B2B) | View all bulk orders, dispatch status, QR code generation, delivery confirmation.                      |
| Vendor Management      | View all active vendors, their inventory, listed products, and B2C sales performance.                  |
| Order Management (B2C) | Live view of all customer orders, vendor assignments, delivery status.                                 |
| Inventory Dashboard    | Real-time stock per vendor per location. Low-stock alerts. Inventory movement history.                 |
| Payment & Settlement   | Collect all payments centrally. Monthly settlement runs per vendor with commission deduction.          |
| Fleet Management       | Assign, monitor, and manage delivery partners. Real-time map view of active deliveries.                |
| Campaign Manager       | Create and send WhatsApp broadcast campaigns to retailer segments.                                     |
| Product Catalog        | Manage master catalog. Add/edit Skipper products. Approve retailer-listed items.                       |
| Analytics & Reports    | Sales by retailer, product, region. Revenue vs. commission. Deposit utilisation reports.               |

## 8.2 Settlement Model

- This section is replaced by the Settlement Engine (Section 20). All B2C payments (online + UPI doorstep) flow into the Admin's master account

- At end of each settlement cycle (monthly), system calculates:

  - Total sales fulfilled by each vendor

  - Platform commission (% to be configured per tier or category)

  - Net payable to vendor after deduction

- Vendor receives settlement via bank transfer / UPI

- Settlement statement available in both Admin Panel and Vendor Panel

| **09** | **Product Catalog & Menu Structure** |
|--------|--------------------------------------|

The master product catalog covers all segments of innerwear and garments. This forms the basis of both the B2B purchase catalog and the B2C customer-facing product listing.

| **Category**                 | **Sub-Categories**                                                          |
|------------------------------|-----------------------------------------------------------------------------|
| Men — Innerwear              | Vest, Briefs, Trunks, Boxers, Value Packs                                   |
| Men — Topwear                | T-Shirts, Polos, Shirts, Oversized T-Shirts, Sweatshirts, Jackets & Hoodies |
| Men — Bottomwear             | Track Pants, Joggers, Shorts, Chinos, Jeans                                 |
| Men — Thermals               | Thermal Tops, Thermal Bottoms                                               |
| Women — Innerwear            | Bras, Panties, Camisoles, Slips                                             |
| Women — Topwear              | Tank Tops, T-Shirts, Polos, Jackets & Hoodies                               |
| Women — Bottomwear           | Trousers, Joggers, Jeans, Shorts                                            |
| Women — Sleepwear            | Night Suit Sets, Full Sleeve Nightwear, Night Dresses                       |
| Women — Shapewear & Thermals | Shapewear, Thermal Tops, Thermal Bottoms                                    |
| Boys / Girls                 | Innerwear, Topwear, Bottomwear, Thermals (same structure as Men/Women)      |
| Infants                      | Onesies, Rompers, Top & Bottom Sets, Vests, Briefs, Boxers                  |
| Accessories                  | Socks, Towels, Caps, Raincoats, Sunglasses                                  |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Catalog Mapping Note</strong></p>
<p>Qapda product listings are mapped to Skipper brand's master SKUs. Each retailer-listed product must be mapped to a parent Skipper category to maintain catalog structure integrity.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **10** | **Revenue Model** |
|--------|-------------------|

QAPDA generates revenue across three primary streams. The model is designed to be self-reinforcing — as the retailer network grows, both B2B and B2C revenue scale proportionally.

| **Revenue Stream**             | **Mechanism**                                                                                                                                                                                         | **Margin Profile**                   |
|--------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------|
| B2B Product Sales              | First order sold at MRP (full margin). Brands list at up to 50% of MRP; the franchisee earns his margin on refill; QAPDA keeps refill price minus brand rate plus a cut on online sales (Section 17). | High (first order) / Medium (repeat) |
| B2C Platform Commission        | Monthly % commission on all B2C sales fulfilled by vendors. Rate configurable per tier.                                                                                                               | Recurring, scales with GMV           |
| WhatsApp Campaign Monetization | Brand controls all push campaigns. Retailer network acts as a captive audience for Skipper product promotions.                                                                                        | Low marginal cost, high reach        |
| Deposit Float                  | Advance deposits from retailers held in system. Acts as working capital buffer before goods are dispatched.                                                                                           | Financial leverage                   |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Growth Flywheel</strong></p>
<p>More retailers onboarded → More B2B orders → More vendor listings → More B2C coverage → Higher customer demand → Brand sends targeted WhatsApp campaigns → More repeat purchases → Retailers top up deposits → Purchase limits grow → Revenue scales.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **11** | **Technology Requirements Summary** |
|--------|-------------------------------------|

The following summarises the key technical components required to build the QAPDA platform end-to-end.

| **Component**              | **Requirement**                                                                                      |
|----------------------------|------------------------------------------------------------------------------------------------------|
| B2B Web Platform           | Custom-developed web application. Retailer-facing order portal + Brand admin panel.                  |
| Vendor Panel               | Web-based. Dual-mode panel (vendor view + customer order view). Accessible via browser.              |
| Retailer Mobile App        | iOS + Android. QR scanner, B2B order placement, cart with size-wise selection, WhatsApp cart nudge.  |
| Customer App (B2C)         | iOS + Android. Location-based product feed, cart, UPI/online payments, order tracking.               |
| Fleet / Delivery App       | iOS + Android. Order assignment, real-time GPS, delivery status update, COD QR confirmation.         |
| Admin Super Panel          | Web. Multi-module: retailers, vendors, orders, inventory, payments, fleet, campaigns, reports.       |
| QR Code Engine             | Per-unit QR generation at order dispatch. Encodes product + retailer + order metadata.               |
| Government API Integration | GST verification, PAN verification, Aadhaar / Digilocker KYC.                                        |
| WhatsApp Commerce          | WhatsApp Business API (Meta). Bot with hybrid catalog, order intake, campaign management.            |
| AI Image Generation        | Garment photo → clean product image. Front, back, and detail shots processed by AI model.            |
| Location / Maps            | Google Maps or MapmyIndia for vendor geo-tagging, delivery radius, real-time fleet tracking.         |
| Payment Gateway            | Razorpay / Cashfree Online/ PayU + UPI QR doorstep payment. All collections routed to admin account. |
| Inventory Sync Engine      | Real-time sync between QR scans, vendor listings, B2C stock levels, and admin dashboard.             |
| Notification System        | Push (mobile), WhatsApp, and SMS for order updates, cart reminders, and campaign broadcasts.         |

| **12** | **Suggested Phase-wise Delivery Plan** |
|--------|----------------------------------------|

| **Phase**                       | **Deliverables**                                                                                                   | **Timeline (Suggested)** |
|---------------------------------|--------------------------------------------------------------------------------------------------------------------|--------------------------|
| Phase 1 — Vendor & B2C          | Vendor Panel. Retailer Mobile App. Customer App (B2C). Location-based product feed. Payment gateway.               | Months 1-3               |
| Phase 1 — Delivery & Operations | Fleet App. Real-time GPS tracking. Settlement engine. Full Admin Panel with analytics.                             |                          |
| Phase 1 — Commerce & AI         | WhatsApp integration. AI image generation for listings. Campaign manager. Qapda-Skipper catalog mapping.           |                          |
| Phase 2 — B2B Foundation        | B2B Web Platform (retailer registration, KYC, deposit model, order flow). Admin Panel (basic). QR dispatch system. | Months 3-5               |

| **13** | **Return Management System (RMS)** |
|--------|------------------------------------|

QAPDA operates two distinct return management flows: one for B2B (brand to retailer) and one for B2C (customer to vendor). Both flows are time-bound, evidence-based, and resolved case-by-case with defined resolution outcomes to protect both the brand and the retailer network.

**13.1 B2B Return Management — Retailer Returns to Brand**

Retailers may raise a return request for goods received from the brand within the permitted return window. The brand admin reviews each case and resolves it through one of three outcomes: partial return, replacement, or full refund.

**Return Eligibility Window**

- Retailer can raise a return request only for pieces within 30 days of receipt, measured by piece QR age. Pieces with a missing or damaged QR are not accepted (Sections 16 and 18)

- Exact window (20 or 30 days) is configurable by admin per retailer tier or product category

- Return requests raised after the window are automatically rejected by the system with a notification to the retailer

**Return Request Flow (Retailer Side)**

- Retailer logs into the Retailer App or B2B portal and navigates to Return Requests

- Selects the relevant invoice and marks specific products and quantities for return

- Selects reason for return: defect, wrong item dispatched, overstock, transit damage, or other

- Uploads clear photo evidence of the items being returned

- Submits the request — it enters the Admin review queue immediately

**Resolution Options — Handled Case-by-Case by Admin**

| **Resolution Type**                     | **Description**                                                                                                                                                | **When Applicable**                                                                                                  |
|-----------------------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------|
| Partial Return                          | Retailer returns a subset of items from the invoice. Credit note or refund issued for returned quantity only. Remaining items are retained.                    | Wrong size in part of order, some defective units within a larger shipment                                           |
| Replacement (Franchisee-Style Exchange) | Returned products are swapped for correct or non-defective items of the same SKU and equivalent value. Replacement is dispatched as a priority outbound order. | Defective product received, wrong colour or size dispatched by brand or wants to replace with faster selling SKU’s   |
| Full Return and Immediate Refund        | Entire order is returned. Refund is processed immediately upon admin approval to the retailer's registered account or adjusted against deposit balance.        | Complete order mismatch, transit damage to entire shipment, product quality failure or doesn’t want the goods at all |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>B2B RMS — Key Financial Rules</strong></p>
<p>Full return refunds are processed immediately on admin approval. Partial return credits are adjusted against the retailer's next order value or deposited to their account within the settlement cycle. Replacement orders are dispatched on priority and do not consume the retailer's active purchase limit for that billing cycle.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

**Admin Actions in B2B RMS**

- Admin panel shows all open return requests with invoice details, item list, reason, and photo evidence

- Admin reviews and approves or rejects the return with a written reason note

- Admin selects resolution type: partial return, replacement, or full refund

- Refund to retailer account or deposit credit is triggered directly from the admin panel

- Replacement dispatch is auto-created as a new outbound order in the B2B order management system

- All return events are permanently logged in the retailer account history for audit and dispute resolution

**13.2 B2C Return Management — Customer Returns to Vendor**

Customers can return eligible products through two channels: at the point of delivery (Try and Buy), or within 12 hours of delivery for standard returns. Certain product categories are non-returnable by policy for hygiene reasons.

**Return Option 1 — Try and Buy (At the Door)**

- Available only on products explicitly marked as Try and Buy eligible by the vendor or admin

- Delivery partner waits at the customer's door while the customer inspects the product

- Customer may return the product on the spot — delivery partner takes it back immediately

- No payment is collected if the product is returned at doorstep

- If the customer keeps the product, they confirm acceptance and payment is captured in-app or via UPI QR

- Returned item is handed back to the vendor; inventory is automatically restocked in the Vendor Panel

**Return Option 2 — Standard Return (Within 12 Hours of Delivery)**

- If Try and Buy is not available, the customer can raise a return request within 12 hours of the delivery timestamp

- Customer opens the Customer App, goes to My Orders, selects the order and taps Return

- Customer selects reason and uploads a photo of the product

- Admin reviews and approves the return request

- A reverse pickup is scheduled — delivery partner collects the item from the customer's address

- Once the item is received and physically verified by the vendor, refund is processed

- Refund is credited back to the original payment method (UPI, card, or wallet) within the configured SLA

**Non-Returnable Product Policy**

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Non-Returnable Category — Policy</strong></p>
<p>All innerwear items (briefs, trunks, vests, boxers, bras, panties, camisoles, slips) are strictly non-returnable for hygiene and safety reasons. These items are clearly marked as Non-Returnable on the product listing page, on the cart screen, and again at checkout. The Try and Buy option is automatically disabled for all non-returnable SKUs. Socks and similar accessories also fall under the non-returnable category.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **Product Category**                                           | **Try and Buy**  | **12-Hr Return** | **Notes**                                                           |
|----------------------------------------------------------------|------------------|------------------|---------------------------------------------------------------------|
| Innerwear (Briefs, Trunks, Vests, Boxers, Bras, Panties, etc.) | No               | No               | Non-returnable. Hygiene policy. Marked clearly on listing.          |
| Topwear (T-Shirts, Polos, Shirts, Sweatshirts)                 | Yes (if enabled) | Yes              | Tags must be intact. Item must be unused and in original packaging. |
| Bottomwear (Track Pants, Jeans, Joggers, Shorts)               | Yes (if enabled) | Yes              | Tags must be intact. Item must be unused and in original packaging. |
| Thermals                                                       | Yes (if enabled) | Yes              | Tags must be intact. Unused condition required.                     |
| Sleepwear                                                      | Yes (if enabled) | Yes              | Tags must be intact. Unused condition required.                     |
| Accessories (Socks, Towels, Caps)                              | No               | No               | Non-returnable by default for hygiene reasons.                      |
| Infants Clothing                                               | Case-by-case     | Case-by-case     | Admin discretion. Accepted only for manufacturing defects.          |

**Vendor and Admin Actions in B2C RMS**

- Vendor sees all incoming B2C return requests in the Vendor Panel with product details and reason

- Vendor confirms physical receipt of the returned item after reverse pickup is completed

- Admin triggers the refund once vendor confirms item condition is acceptable

- Items in resalable condition are automatically restocked to vendor inventory

- Damaged or unsaleable returned items are flagged and excluded from active vendor stock

- Commission is not charged on returned orders — settlement reports reflect net fulfilled orders only

- All return and refund events are captured in the Admin settlement dashboard for monthly reconciliation

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Tech Requirements — RMS Module</strong></p>
<p>Return request form in Retailer App (B2B) and Customer App (B2C) with photo upload and reason selection. Admin return queue with approve or reject action, resolution type selection, and reason notes. Automated refund trigger integrated with payment gateway (Razorpay, Cashfree, or PayU). Reverse pickup scheduling via the Fleet App. Inventory auto-restock on return confirmation by vendor. Non-returnable SKU flag in product master catalog with UI enforcement at listing, cart, and checkout. Return status push notifications and WhatsApp updates for both retailer and customer. Return event log in retailer account history for audit trail.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **14** | **Brand Panel — Multi-Brand Marketplace** |
|--------|-------------------------------------------|

QAPDA opens beyond Skipper. Any garment brand can be onboarded and given its own Brand Panel, where it lists products with AI support, sells B2B to the QAPDA retailer network, packs and QR-codes its goods, handles returns and receives settlements. Skipper becomes one brand on the platform. The Admin Super Panel (Section 8) stays with QAPDA and controls every brand.

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Target Scale</strong></p>
<p>The Brand Panel is designed for <strong>500 brands</strong>, each uploading roughly <strong>1,000 SKUs per season</strong> (a season is about 60 days). Section 24 sets the load targets that follow from this.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 14.1 Brand Onboarding

- Brand registers with GST, PAN, bank account and authorised signatory, using the same verification APIs as retailer KYC (Section 3.1)

- **Brand audit before onboarding:** QAPDA audits every brand against competing brands in its categories and **sets the MRP** for each product with the brand. A brand is added to the portfolio only after its MRPs are agreed

- Brand profile: brand name, logo, sub-brands (for example Skipper → Colin, Loria, Just Joey), dispatch warehouses and pickup addresses

- Brand accepts the QAPDA brand agreement in-app: 50% of MRP rate cap, return policy, settlement cycle and QR sticker standard

- Admin reviews and approves the brand. Only approved brands can list products or receive orders

- Free AI trial credits are added to the brand wallet on approval (amount configurable by admin)

## 14.2 Brand Team & Roles

A brand can have many users working at the same time, each with their own login. No shared logins.

| **Role**           | **Can Do**                                                                                                       |
|--------------------|------------------------------------------------------------------------------------------------------------------|
| Brand Owner        | Everything, including bank details, team users, wallet recharge and settlement view. Two-factor login mandatory. |
| Catalog Manager    | Create and edit products, SKUs, selling units and images. Use AI listing. Cannot see settlements.                |
| Packing / Dispatch | Print piece QR stickers, pack boxes, scan pieces into boxes, print box QR labels, mark dispatch.                 |
| Accounts           | Invoices, credit notes, settlements, wallet recharge and usage ledger. Cannot edit catalog.                      |
| Returns Desk       | Receive and inspect B2B returns, scan returned pieces, approve or dispute return condition.                      |

## 14.3 Brand Panel Modules

| **Module**             | **Key Functions**                                                                                                                 |
|------------------------|-----------------------------------------------------------------------------------------------------------------------------------|
| Dashboard              | Orders today, pending packing, dispatched, returns open, top-selling SKUs, stock by SKU, wallet balance.                          |
| Product Listing (AI)   | Guided five-step product creation with AI assistance. Single product or bulk upload. Full detail in Section 15.                   |
| Catalog & Inventory    | All products, child SKUs and selling units. Stock and rate per SKU. Activate, deactivate or archive.                              |
| B2B Orders             | Orders from retailers, broken down into boxes and child SKUs to pack. Order status from received to delivered.                    |
| Packing & QR           | Generate print-ready MRP + piece QR sticker files. Scan pieces into boxes. Print box master QR labels. Full detail in Section 16. |
| Returns                | B2B return requests with piece-level scan record, condition check, credit note generation.                                        |
| Settlements & Invoices | Brand invoices, payout statements, GST reports.                                                                                   |
| AI Wallet              | Credit balance, recharge, usage ledger per AI action, invoices for recharges.                                                     |
| Team & Roles           | Add users, assign roles, see active sessions, remove access.                                                                      |
| Reports                | Sales by SKU, colour, size, region, retailer. Return rate by SKU. AI usage.                                                       |

## 14.4 AI Wallet & Credits

Every AI action in the Brand Panel uses credits from a prepaid wallet. The wallet is recharged through the platform's central payment collection system (same gateway as the rest of QAPDA), so all money lands in the QAPDA account.

| **AI Action**                | **What It Does**                                                                    | **Credit Use**                |
|------------------------------|-------------------------------------------------------------------------------------|-------------------------------|
| Flat-lay → model image       | Converts a flat product photo into an on-model image                                | Per image generated           |
| Background clean-up & angles | Clean white background, standard crop, extra angles                                 | Per image                     |
| Product description          | Writes title, description, bullet features and tags from images and answers         | Per product                   |
| Attribute detection          | Reads colours, category and fabric cues from photos and suggests them               | Per product                   |
| Video (future)               | Short product video from images                                                     | Per video                     |
| WhatsApp messages            | Brand campaign and catalogue messages to retailers and customers via QAPDA WhatsApp | Per message                   |
| In-app ads                   | Sponsored placement of brand products in the Retailer Store OS and Customer App     | Per campaign / per impression |

- Credit rate card per action is set by admin and can differ by brand plan

- Credit cost is shown before every action; nothing is charged without the user confirming

- Failed or rejected generations are refunded to the wallet automatically

- Low-balance alert on WhatsApp and in-panel; optional auto-recharge

- GST invoice issued on every recharge; full usage ledger downloadable

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Revenue Note</strong></p>
<p>Wallet credits (AI images, WhatsApp messages, in-app ads) are QAPDA revenue streams alongside the refill share and online cut on brand goods, service charges on retailers' own products and delivery fees (Section 17.4). For the brand, AI listing replaces a studio shoot for most SKUs.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 14.5 Brand Settlement

- Goods sit with retailers on SOR for a **30-day return window** from receipt (piece QR age). The brand is paid its full rate for every piece **not returned within that window**. All money moves through the QAPDA account (Settlement Engine, Section 20)

- The brand receives its **full listed rate** (no more than 50% of MRP). QAPDA earns from the refill price and online sales, never by cutting the brand rate (Section 17)

- Settlement is weekly by default; fortnightly or monthly configurable per brand

- Returns and credit notes are netted off in the next settlement

- **QAPDA is the principal seller in B2B** (Brand → QAPDA → Retailer); **the retailer / franchisee is the seller in B2C** (Retailer → Customer). Structure to be confirmed with the legal team

| **15** | **Product Listing & Master SKU Structure** |
|--------|--------------------------------------------|

Every product on QAPDA follows one structure, whether listed by a brand, by Skipper or by a vendor. The listing flow is modelled on the reference product-creation screen (Setup → Images → SKUs → Selling units → Buyer view). The brand can fill it by hand, or the AI assistant can take the brand through it by chat or voice.

## 15.1 Three-Level Product Hierarchy

| **Level**                        | **What It Is**                       | **Example**                                              | **Holds**                                                                                                                      |
|----------------------------------|--------------------------------------|----------------------------------------------------------|--------------------------------------------------------------------------------------------------------------------------------|
| **Product** (Master SKU / Style) | One style of garment                 | Colin Classic Trunk — base code CLN-TRK                  | Name, brand, sub-brand, collection, tags, category mapping, HSN, GST %, images, description, returnable flag, Try and Buy flag |
| **SKU** (Child SKU)              | One colour × one size of that style  | CLN-TRK-WHT-M                                            | SKU code, B2B rate, MRP, stock. Every piece QR maps to exactly one child SKU                                                   |
| **Selling Unit** (Box / Pack)    | How the product is sold to retailers | CLN-TRK-AP — Assorted pack, 4 colours × 5 sizes = 20 pcs | Colour rule, size rule, pieces per box, pack discount, pack image. Price and availability are calculated                       |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Mixed-Colour Boxes</strong></p>
<p>A box can hold several colours. <strong>Every colour in the box is its own child SKU under the master product.</strong> A box with 5 colours across 4 sizes carries 20 child SKUs, and every piece inside is tracked to its own child SKU.</p>
<p>Rate and stock are entered <strong>once, at child-SKU level</strong>. Box price and box availability are always calculated from the SKU grid — never typed twice.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 15.2 Product Creation Flow — Five Steps

| **Step**          | **What the Brand Does**                                                                                                                                                                                                                                                                                                                                                     | **System Behaviour**                                                                                                             |
|-------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------------------------------|
| 1\. Setup         | Picks brand / sub-brand, collection and tags (can add new ones inline). Chooses SKU code style: Initials, Short words or Custom. Optional brand prefix on codes. Says whether the style comes in colours. Picks sizes carried (can add custom sizes such as Free Size, 6XL, 85 cm) and colours carried (swatch + 3-letter code; can add new colours). Enters HSN and GST %. | Shows a live preview of the SKU code format (e.g. CLN-TRK-WHT-S). HSN and GST sit on the product and flow to every invoice line. |
| 2\. Images        | Uploads product images and tags each to a colour. First image is the primary. Can run AI flat-lay → model conversion.                                                                                                                                                                                                                                                       | Warns about colours with no tagged image (they fall back to primary). Shows credit cost before AI runs.                          |
| 3\. SKUs          | Per colour, enters rate, MRP and stock for each size. Can edit any SKU code. Can apply a size-band uplift (e.g. 2XL and above +₹12) and copy rates from one colour to all.                                                                                                                                                                                                  | Auto-generates child SKU codes; blocks duplicates. Shows stock on hand and stock value.                                          |
| 4\. Selling Units | Creates one or more boxes for the product: chooses colour rule and size rule, pieces per box, pack discount, pack image. Name and pack code auto-fill.                                                                                                                                                                                                                      | Calculates pieces per box, box price and how many boxes can ship from current stock. Live buyer preview beside the form.         |
| 5\. Buyer View    | Checks exactly what a retailer will see and tries adding to an order.                                                                                                                                                                                                                                                                                                       | Runs the same validations a retailer will hit (colour chosen, sizes allocated, stock available).                                 |

## 15.3 Box Configuration — Colour Rule × Size Rule

Each selling unit is defined by two choices. **Colour rule** (who decides the colours): Buyer picks one · Brand locks the set · Buyer picks several (minimum N colours). **Size rule** (who decides the sizes): Brand locks the ratio · Buyer splits a fixed total per colour · Any size, MOQ only. Products without colours use the size rule alone. Pieces per box are fully configurable — 3, 5, 6, 12 or any number.

| **Colour Rule**             | **Brand Locks Size Ratio** | **Buyer Splits a Total**        | **Any Size, MOQ Only** |
|-----------------------------|----------------------------|---------------------------------|------------------------|
| Buyer picks one colour      | Solid pack (SP)            | Solid pack, open sizes (SO)     | Solid loose (SL)       |
| Brand locks colour set      | Assorted pack (AP)         | Assorted, open sizes (AO)       | Assorted loose (AL)    |
| Buyer picks several colours | Buyer-assorted pack (BP)   | Buyer-assorted, open sizes (BO) | Fully loose (BL)       |
| No colour                   | Size set (SS)              | Open size set (SZ)              | Loose, MOQ (LS)        |

- **Box price** = sum of (pieces × child-SKU rate) for the pieces in that box, minus pack discount

- **Box availability** = how many complete boxes current child-SKU stock can fill under the box's rules

- For buyer-decided boxes (BP, BO, SO etc.) the exact colour/size contents are fixed when the retailer orders, and become the packing instruction for the brand

## 15.4 AI-Assisted Listing

The AI assistant can run the whole five-step flow as a conversation, by chat or voice. It asks only what it cannot work out from the photos.

- Reads uploaded photos and suggests category, colours and product type; brand confirms or corrects

- Asks for: product name, sizes, colours, rate and MRP per size (or a base rate plus size uplift), stock, how the product is sold (box type and pieces per box)

- Suggests HSN code and GST % from category; brand must confirm

- Writes title, description, features and tags; brand can edit

- Runs flat-lay → model image conversion, showing the credit cost first

- Flags problems before publish: colour with no image, duplicate SKU code, MRP below rate, box that current stock cannot fill

- Shows a final summary card. **Nothing is published until the brand confirms**

## 15.5 Bulk Listing

At 1,000 SKUs per brand per season, one-by-one entry is not enough. Brands must also be able to list in bulk.

- Excel / CSV template: one row per child SKU, with product-level columns repeated

- Image upload as a zip, mapped to products and colours by file name

- Upload is processed in the background with a progress bar; the brand can keep working

- Validation report lists every row with an error; correct rows go live, wrong rows wait for fixes

- AI can fill missing descriptions and tags across the whole upload in one job (credits shown first)

## 15.6 Listing Validation Rules

- Every child SKU code must be unique across the brand

- Brand rate must not exceed **50% of MRP**; the system blocks a higher rate

- HSN and GST % are mandatory before a product can go live

- A product needs at least one image; a colour with no image falls back to the primary and is flagged

- A selling unit cannot go live if current stock cannot fill even one box

- Products in non-returnable categories (Section 13.2) are auto-flagged non-returnable with Try and Buy disabled

| **16** | **Box & Piece QR Traceability** |
|--------|---------------------------------|

QR tracking starts at the brand, at the moment the MRP sticker goes on the garment, and continues through every handover until the piece is sold or returned. There are two QR levels: a **piece QR** on every garment and a **box master QR** on every box. This section extends and replaces the dispatch-time QR process in Section 3.4.

## 16.1 Piece QR — Printed on the MRP Sticker by the Brand

- The brand sticks the piece QR itself, as part of the MRP sticker it already applies. No extra labour step is added

- The Brand Panel generates print-ready sticker files: MRP sticker layout + unique piece QR + human-readable serial number, for any child SKU and quantity

- Brand prints on its own label printer (QAPDA publishes one sticker size and format standard for all brands)

- Each piece QR carries only a **unique serial number**. The system maps that serial to child SKU (product, colour, size), brand, MRP, batch / lot and print date

- Buyer and order details are **not** printed in the QR. They are looked up in the system. This keeps customer data off the garment and lets brands print stickers before any order exists

- A serial is never reused. Reprinting a damaged sticker voids the old serial and logs the reprint

## 16.2 Box Master QR — Created at Packing

- When a B2B order is packed, the packer opens it in the Brand Panel and starts a box

- Packer scans every piece going into the box. The system checks each piece against the selling unit rules and the order line (right child SKUs, right count per colour and size)

- The box cannot be closed while it is short, over or holds a wrong piece

- On close, the system prints the **box master QR label**: unique box ID, Order ID, box number (e.g. 2 of 5), brand, retailer, and the list of piece serials inside

- Every piece is now linked to that box, and the box to the order

## 16.3 B2B Receiving — Box-Wise

- Retailer (or staff) scans the box master QR in the Retailer App or Vendor Panel

- One scan marks every piece in that box as received into the retailer's inventory

- Received stock goes live in the retailer's B2C store automatically (Section 4.2, Method 1)

- Optional spot-check: retailer opens the box and scans a few pieces to confirm contents

- Box not on this retailer's order → rejected. Box missing from a multi-box order → discrepancy flagged to admin and brand

## 16.4 B2C Forward Flow — Piece-Wise

- Customer order comes in for a child SKU (e.g. Colin Classic Trunk, White, M)

- Retailer opens the box, picks a piece and scans its piece QR. System confirms it is the right child SKU and belongs to this retailer's stock

- Delivery partner scans the same piece at pickup. The piece is now linked to the customer order

- On delivery confirmation (OTP), piece status becomes Delivered / Sold

- The first piece taken out of a box changes the box status to Opened; remaining pieces are tracked individually from then on

## 16.5 Return Flow — Piece-Wise

- **B2C Try and Buy / reverse pickup:** delivery partner scans the returned piece. It must match a piece serial on that customer order — a different piece is rejected, which stops swap fraud

- Accepted piece returns to the retailer's stock as resalable or is flagged damaged (Section 13.2)

- **B2B return to brand:** only pieces **within 30 days of receipt** (from piece QR age) and with the **QR sticker intact** are accepted. Retailer scans each piece into a return box; the system checks every serial belongs to this retailer and is still inside its return window. Reverse freight is paid by the franchisee

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Re-Boxing Rule — The Piece QR Is the Truth, the Box Is a Container</strong></p>
<p>A returned product does <strong>not</strong> need to come back in its original box. If the piece QRs are valid and match the product being returned, the return is accepted even though the box is different.</p>
<p>On a B2B return, the retailer scans pieces into any box; the system creates a <strong>new return box QR</strong>. The original box record is closed as Unpacked. Pieces from several original boxes can be combined into one return box.</p>
<p>A box QR is never reused. Every piece always knows which box it is currently in, and its full box history.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 16.6 QR Status Lifecycle

| **QR Level** | **Status Sequence**                                                                                                                                                         |
|--------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Piece        | Printed → Packed (in box) → Dispatched → Received by retailer → Listed for B2C → Picked for order → Out for delivery → Delivered / Sold → (Returned → Restocked or Damaged) |
| Box          | Created → Sealed → Dispatched → Received → Opened → Emptied. Return boxes: Created → Sealed → In transit → Received by brand → Inspected                                    |

## 16.7 Exceptions

| **Situation**                        | **System Response**                                                                                                                     |
|--------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------|
| Sticker torn or unreadable           | At brand packing or retailer receiving: reprint from the panel (old serial voided, reprint logged). **For returns: not accepted.**      |
| Same piece scanned twice             | Second scan rejected with a clear message.                                                                                              |
| Piece belongs to another retailer    | Rejected; event logged and flagged to admin.                                                                                            |
| Piece with no QR                     | Cannot be received or sold until a sticker is printed and assigned to the correct child SKU. **Never accepted for return**, B2B or B2C. |
| Box QR scanned at the wrong retailer | Rejected; brand and admin alerted (possible misdelivery).                                                                               |
| Poor network in godown or shop       | Scans are queued on the phone and synced when the network returns; no scan is lost.                                                     |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Tech Requirement</strong></p>
<p>Collision-free serial generator at crore scale. Sticker file generator (PDF / printer formats) with MRP layout. Phone-camera scanning in every app, plus USB / Bluetooth scanner support at brand packing stations. Offline scan queue. Full scan event log per piece and per box for audit and dispute resolution.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **17** | **Price Structure & Margins** |
|--------|-------------------------------|

Brand goods are priced from MRP. **The franchisee earns his margin when he refills**; QAPDA keeps the gap between the refill price and the brand rate, plus an agreed cut on the online sales it collects (17.3). Wherever this document mentions a 30% discount or margin, read it as set by this section.

## 17.1 The Price Layers

| **Layer**         | **Rule**                                                                                                                                                | **Example — MRP ₹200, brand at the cap, 40% refill margin** |
|-------------------|---------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------|
| **Brand rate**    | Set by the brand when listing. **Cannot exceed 50% of MRP** — the system blocks a higher rate. Paid to the brand at day 30 for every piece not returned | ₹100 (50%) → brand, in full                                 |
| **Refill margin** | The franchisee's margin, configurable (e.g. 30% or 40%), never below 20%                                                                                | ₹80 (40%) → franchisee                                      |
| **Refill price**  | MRP minus the refill margin — what the franchisee pays when he refills                                                                                  | ₹120 (60%)                                                  |
| **QAPDA share**   | Refill price minus brand rate                                                                                                                           | ₹20 (10%) → QAPDA                                           |

- At a 30% refill margin the same piece refills at ₹140 and QAPDA keeps ₹40

- **First stock is valued at MRP** against the franchisee fee (₹10,000 fee → ₹20,000 of goods). Brands are paid for it out of the fee, so QAPDA's money is covered from day one

- The refill price can never fall below the brand rate; a margin that would do that is refused

- No piece is ever sold above MRP. **The brand rate is never cut by any discount**

- **On goods bought from QAPDA, QAPDA fixes everything: MRP, selling price, discounts and the retailer's margin** — for quick-commerce (online) sales and shop cash sales alike. The POS shows QAPDA's price and the retailer cannot change it or discount it

- **The retailer controls price only on his own products** (listed with AI in the Store OS), online and in his shop

- Retailer sees his refill price and margin per SKU before ordering

## 17.2 Who Can Change What

The 50% brand cap and a 40% refill margin are the defaults. Admin can set the refill margin; when several settings exist, the most specific one wins:

| **Priority** | **Setting Level**   | **Example**                         |
|--------------|---------------------|-------------------------------------|
| 1 (highest)  | Individual retailer | Launch-offer retailer R-1042 at 35% |
| 2            | Fee tier            | ₹1,00,000-tier retailers at 40%     |
| 3            | Brand / category    | Accessories at 30%                  |
| 4 (default)  | Global default      | 40%                                 |

- Rates are **locked on each order** when it is placed. Later changes apply only to new orders

- Every rate change is logged: who changed it, old value, new value, when

- The same rule engine drives refill prices (Section 18), online cuts (17.3) and the Settlement Engine (Section 20)

## 17.3 Online Pricing, Discounts & Retailer Negotiation

All online money comes to the QAPDA account, so **QAPDA fixes the MRP, selling price, discounts and the retailer's margin on all goods bought from QAPDA**, online and in the shop. **The retailer controls price only on his own products.**

| **Item**                                         | **Who Decides**                 | **Rule**                                                                                                                                                                                                                                         |
|--------------------------------------------------|---------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Selling price — brand goods (online and POS)     | QAPDA                           | Up to MRP. Default is MRP; QAPDA can lower it for a city, category, campaign or retailer. The POS shows the QAPDA price and the retailer cannot change it                                                                                        |
| Customer discounts & offers                      | QAPDA                           | Low prices and campaign offers to attract customers (first order, festive, clearance), funded from the online cut. Brand rate is never touched                                                                                                   |
| QAPDA cut on online sales                        | QAPDA, agreed with the retailer | QAPDA collects every online payment, keeps an **agreed cut** (configurable per retailer, category or campaign), and pays the retailer the balance weekly. QAPDA pays the gateway fee out of its cut (Param, 27 Nov 2026). A higher cut lets QAPDA sell aggressively at low prices or offers |
| MRP — goods bought from QAPDA                    | QAPDA                           | Set by QAPDA after the brand audit (Section 14.1); the brand cannot list a different MRP                                                                                                                                                         |
| Price — retailer's own products (online and POS) | Retailer                        | Retailer sets his own price and discounts. QAPDA can suggest a different online price; the retailer decides                                                                                                                                      |
| Service charge & delivery fee                    | QAPDA                           | Service charge on online sales of own products. B2C delivery fee is **paid by the customer**, set by product price slabs (Section 20.6). Rates configurable                                                                                      |

### Negotiation Flow

- On brand goods, the retailer can ask for a lower online cut or a better refill margin in the Store OS; QAPDA admin accepts, rejects or sends a counter-offer. QAPDA has the final say

- On his own goods, QAPDA can send the retailer a suggested online price; the retailer accepts or keeps his own

- The agreed price or margin is locked with a start date and shown on the retailer's statement lines

- Before a QAPDA campaign starts, every affected retailer sees the discount and how much comes from his margin . **Brand goods cannot be opted out**; the retailer can opt his own goods in or out of campaigns

- Every price, margin and discount change is logged

## 17.4 QAPDA Revenue Streams

| **Stream**       | **How QAPDA Earns**                                                                                     |
|------------------|---------------------------------------------------------------------------------------------------------|
| Refill share     | Refill price minus brand rate on every refill, as principal seller in B2B                               |
| Online cut       | Agreed cut on every online sale QAPDA collects; QAPDA also sets online prices and offers on brand goods |
| Service charge   | On retailers' own products sold online                                                                  |
| Delivery fees    | Customer-paid delivery fee when the QAPDA fleet delivers; delivery for retailers' own phone orders      |
| AI credits       | Image generation, descriptions and listing support (brands and retailers)                               |
| WhatsApp credits | Campaign and catalogue messages sent through QAPDA                                                      |
| In-app ads       | Sponsored brand placements in the Store OS and Customer App                                             |

Unit economics across these streams are being re-planned separately and will feed the final rate settings.

| **18** | **Franchisee Fee Model** |
|--------|--------------------------|

Every QAPDA retailer is a franchisee. The retailer pays a **franchisee fee** and receives goods against it on a **sale-or-return (SOR)** basis, as any franchise model does. The fee is not a security deposit. Where this section differs from Sections 3.2 and 3.3, **this section is the one to build**.

## 18.1 Fee Tiers & Purchase Power

- Tiered franchisee fee from ₹10,000 up to ₹10,00,000. Each tier gives **2× purchase power** in goods (₹10,000 fee → ₹20,000 MRP of goods)

- Tier list and amounts are configurable by admin

- One fee and one purchase limit per retailer, usable **across all brands** on QAPDA

- **Compulsory first buy:** the retailer's first order must fill the full purchase limit

- First stock is valued **at MRP**. Brands are paid their rate (at most 50% of MRP, so at most ₹10,000 on ₹20,000 of goods) out of the fee, at day 30 for pieces not returned — **QAPDA's money is covered from day one**

- Goods can be returned or replaced for **30 days** from receipt, measured by each piece's QR age

- Higher tiers double the same way: ₹20,000 → ₹40,000, ₹50,000 → ₹1,00,000, ₹1,00,000 → ₹2,00,000 for Refill, Replace and Refund

- The fee is paid into and held in the QAPDA bank account and tracked per retailer in the Settlement Engine (Section 20)

## 18.2 The Three Functions — Replace, Refill, Refund

| **Function** | **What It Does**                               | **Rule**                                                                                                                                                                                                                                                                                                                                                                                                                                   |
|--------------|------------------------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Replace      | Swap slow-selling stock for fast-selling stock | Pieces **within 30 days of receipt** with QR intact can be swapped for fast sellers of equal value. No money moves; reverse freight paid by the franchisee.                                                                                                                                                                                                                                                                                |
| Refill       | Restock what has sold, up to his limit         | He pays **MRP minus his refill margin** when he places the refill order — refilling ₹8,000 MRP at 40% costs ₹4,800. Paid by UPI or from his online-sales balance. **His margin is earned only on refill.** Margin set per Section 17, locked per order.                                                                                                                                                                                    |
| Refund       | Exit the programme within 30 days              | Retailer returns goods (within 30 days of receipt, QR intact) and gets back **half the MRP of goods returned**. Returning the full ₹20,000 of goods returns the full ₹10,000 fee; returning ₹5,000 returns ₹2,500. The rest of the fee settles goods not returned. Dues become zero. **After 30 days, goods cannot be returned**: an exiting franchisee keeps his remaining stock and the fee is adjusted against it, with no cash refund. |

## 18.3 Tier Upgrade = Re-Onboarding

- Retailer pays only the balance between tiers (₹10,000 → ₹50,000 tier = ₹40,000 top-up)

- A compulsory upgrade order of **2× the top-up** is required (₹40,000 top-up → ₹80,000 order). Existing stock counts toward the new limit

- Replace, Refill and Refund are paused during an upgrade and reactivate only after the upgrade order is placed

## 18.4 Multi-Brand Cover

Because one fee covers stock from several brands, the PRD sets a default rule for a retailer who exits or defaults with goods missing: the fee is shared among the brands **in proportion to each brand's unreturned stock value** at that retailer. Admin can override case by case.

| **19** | **Retailer Store OS — The Franchisee's Shop System** |
|--------|------------------------------------------------------|

QAPDA is a franchise operating system for small retailers. From one panel the retailer buys from many brands on SOR, bills his walk-in customers, sells his own products alongside, sells online to his locality, and delivers with his own delivery boy or the QAPDA fleet. The Store OS brings together what Sections 3 and 4 describe as the Retailer App and Vendor Panel into one product.

## 19.1 Five Parts of the Store OS

| **Part**        | **What the Retailer Does**                                                                                                                                                                                                                                                                                      |
|-----------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| **Buy**         | Multi-brand B2B cart, one checkout, goods against his franchisee fee limit on SOR. Receives box-wise by QR scan (Section 16.3).                                                                                                                                                                                 |
| **Stock**       | One inventory for the whole shop, holding two clearly marked stock types: consignment (brand) stock and own stock.                                                                                                                                                                                              |
| **POS**         | Bills walk-in customers by scanning pieces. GST invoice generated in his name. Every sale updates stock instantly.                                                                                                                                                                                              |
| **Sell Online** | Consignment and own stock go live in his local B2C store and on WhatsApp (Sections 5 and 7).                                                                                                                                                                                                                    |
| **Deliver**     | Online orders delivered by his own delivery boy (using the Fleet App under his store) or by the QAPDA fleet. The customer pays the delivery fee by price slab: it goes to the retailer if his own boy delivers, to QAPDA if the QAPDA fleet delivers. He can also book QAPDA delivery for his own phone orders. |

## 19.2 Two Stock Types

|                  | **Consignment Stock**                                                                             | **Own Stock**                                                                                              |
|------------------|---------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------|
| Owner            | Brand, until sold and return window closed                                                        | Retailer                                                                                                   |
| Comes from       | QAPDA B2B purchase against franchisee fee                                                         | Retailer's own buying, outside QAPDA                                                                       |
| Label            | Brand-printed piece QR on MRP sticker                                                             | QR / barcode labels generated by the Store OS and printed by the retailer; existing barcodes can be mapped |
| Settlement       | Paid for when he refills (MRP minus his refill margin); online sales paid to him less QAPDA's cut | None for offline sales; QAPDA service charge on online sales                                               |
| Return / Replace | Yes, under Section 18                                                                             | No                                                                                                         |

## 19.3 POS — Walk-In Sales

- **Compulsory scan:** every consignment piece sold in the shop must be scanned through the POS. This keeps stock exact for refills, returns and the brand's stock view

- Scan piece → cart → optional customer mobile number (builds the retailer's own customer list) → payment → GST invoice printed or sent on WhatsApp

- Goods bought from QAPDA ring up at **QAPDA's price and discount**; the retailer cannot change or discount them at the counter. He prices his own products freely (Section 17.3)

- Invoice is issued from the retailer's GSTIN to the customer — **the retailer is the seller in B2C**. QAPDA's B2B invoice to the retailer is generated in the background

- Payment options: QAPDA UPI QR, card, or cash. **QAPDA UPI and card payments land in the QAPDA account** and are paid to the retailer weekly in full; QAPDA pays the gateway fee (Param, 27 Nov 2026). Cash stays with the retailer; he pays for the goods when he refills

- POS returns and exchanges within the shop's own policy, scanned back into stock

- Works offline: sales are queued on the device and synced when the network returns

- Daily sales summary on WhatsApp: sales, cash vs digital, refill suggestions, top sellers

## 19.4 Own Products

- Retailer can add **unlimited own products** to his POS and inventory — the whole shop runs on the Store OS

- Online visibility of own products is capped (default 20–30 SKUs, configurable, raised for well-performing retailers) and needs admin approval, to keep catalogue quality (Section 4.3)

- Own products use the same listing flow as brands (Section 15), including AI listing with wallet credits

- The retailer sets the price of his own products, online and in the shop; QAPDA can suggest a different online price, but the retailer decides (Section 17.3). QAPDA earns a **service charge** and / or **delivery fee** on each online sale

- **Quality watch:** ratings, complaints and return rates on own products are monitored; QAPDA advises the retailer on quality and catalogue, and admin can pause an online listing after repeated serious complaints

## 19.5 Stock Control

- **Stock audit scan:** retailer scans every consignment piece on his shelf on a set cycle (default monthly). Any piece not found, not sold through POS or online, and not returned is **treated as sold**: it can no longer be returned or replaced and counts toward his next refill

- **30-day return clock:** every consignment piece shows its days since receipt. At day 25 the retailer is alerted that return / Replace closes in 5 days; at day 30 the piece is no longer returnable and is settled to the brand

- Brand Panel shows a **consignment stock view**: pieces, value and age of its stock at every retailer, plus sold, paid and pending amounts

## 19.6 Territory Protection & Order Routing

Each franchisee gets a **protected territory**, as is standard in franchise models: a mapped catchment in which QAPDA will not appoint another franchisee, held as long as the franchisee meets agreed performance levels.

| **City Type**                | **Protected Catchment (default)** | **How It Is Set**                                                                  |
|------------------------------|-----------------------------------|------------------------------------------------------------------------------------|
| Metro (Bangalore, Hyderabad) | 1.5–2 km radius                   | Drawn on the map as a polygon or set of pincodes; fixed in the franchise agreement |
| Tier 2 city                  | 3 km radius                       | Same                                                                               |
| Tier 3 town                  | 5 km radius or whole pincode      | Same                                                                               |

### Conditions for Keeping the Territory

- Order acceptance of at least 90% and delivery within the promised time

- Minimum monthly sell-through / refill value, set per fee tier

- Stock audit and compulsory POS scanning followed

- Reviewed every 6 months. First miss: warning and a 90-day improvement window. Second miss: territory reduced or opened to another franchisee

### Order Routing — Brand Goods

| **Step** | **Rule**                                                                                                                                                                                                                                              |
|----------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| 1        | Customer's delivery address is matched to the **home franchisee** whose territory contains it                                                                                                                                                         |
| 2        | If the home franchisee has the piece in stock and is open, the order goes to him. He must accept within 5 minutes (configurable)                                                                                                                      |
| 3        | If he has no stock, does not accept in time, or is closed, the order goes to the **nearest franchisee with stock** within delivery range                                                                                                              |
| 4        | The home franchisee earns a **territory referral share** (default 3% of selling price, configurable) on orders from his territory fulfilled by another franchisee — paid from the fulfilling franchisee's margin, never taking it below the 20% floor |
| 5        | Repeated stock-outs in a territory trigger a refill suggestion to the home franchisee                                                                                                                                                                 |

- If a customer deliberately picks a specific store from "nearby stores", that choice is respected; the referral share still applies when the store is outside the customer's territory

- **Own goods** are routed only to the retailer who owns them and are shown only within his delivery radius; no referral share

- WhatsApp orders follow the same routing

- QAPDA publishes the territory map to franchisees; overlapping catchments are not sold

| **20** | **Settlement Engine** |
|--------|-----------------------|

Every rupee in QAPDA flows through the **QAPDA bank account**. Customers, retailers and riders pay into it; brands, retailers and riders are paid out of it. No stakeholder collects money from another directly. This section replaces the monthly vendor settlement in Section 8.2 and extends the brand settlement in Section 14.5.

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Money-Flow Principle</strong></p>
<p>Online B2C payments, doorstep payments collected by the rider (QAPDA UPI QR only), POS digital payments, franchisee fees and AI wallet recharges all land in the QAPDA account.</p>
<p>The only money outside QAPDA is POS cash, which the retailer keeps; he pays for those goods when he refills.</p>
<p>Collections and payouts run through the payment gateway's escrow / nodal arrangement (e.g. Razorpay Route or Cashfree Split), which keeps every rupee in QAPDA's control while staying within RBI payment-aggregator rules. To confirm with CA / legal.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

## 20.1 Accounts

The engine keeps one running account per party. Every money event posts a line to the accounts it affects; settlement pays out the balance.

| **Account** | **Credited With**                                                                                                                                    | **Debited With**                                                                                        |
|-------------|------------------------------------------------------------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------------------|
| Retailer    | Online sales (balance after QAPDA cut; QAPDA pays the gateway fee), shop UPI sales on the QAPDA QR, delivery fees for his own boy, fee refund on exit            | Refill orders paid from his balance, reverse freight and B2C reverse pickups, territory referral shares |
| Brand       | Full brand rate on every piece not returned within its 30-day window                                                                                 | AI / WhatsApp / ad credits (if not prepaid), return reversals                                           |
| Rider       | Per-delivery earnings, incentives                                                                                                                    | Cash shortfalls (should be none under the UPI-only rule)                                                |
| QAPDA       | Refill share (refill price − brand rate), online cut, service charge on own products, delivery fees, franchisee fee held, AI / WhatsApp / ad credits | Rider payouts, gateway costs, refunds                                                                   |

## 20.2 Event-by-Event Posting

| **Event**                         | **What Posts**                                                                                                                                 |
|-----------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| Franchisee fee paid               | Fee recorded against the retailer, held in QAPDA account; purchase limit unlocked.                                                             |
| Refill order                      | Retailer pays MRP minus his refill margin (UPI or from his balance). QAPDA keeps refill price − brand rate; the brand is paid at day 30.       |
| Piece passes day 30 at retailer   | Brand credited its full rate for that piece (paid in the next weekly cycle). The piece is no longer returnable.                                |
| Online B2C sale — brand goods     | After the customer return window: QAPDA keeps its agreed cut and pays the gateway fee from it; retailer credited the balance.                               |
| Online B2C sale — own product     | After the customer return window: retailer credited the agreed price less QAPDA service charge; QAPDA pays the gateway fee.                                |
| POS sale paid by QAPDA UPI / card | Paid to the retailer in full; QAPDA pays the gateway fee (Param, 27 Nov 2026).                                                                 |
| POS sale — cash                   | Nothing posts; the retailer keeps the cash and pays for the goods when he refills.                                                             |
| POS sale — own product            | No settlement; stock and sales reports only.                                                                                                   |
| Customer return within window     | Sale reversed; nothing settles.                                                                                                                |
| B2C delivery fee                  | Paid by the customer (price slab). QAPDA fleet delivery: fee to QAPDA, rider credited per-delivery earning. Own delivery boy: fee to retailer. |
| B2C reverse pickup                | Reverse logistics cost debited to the franchisee.                                                                                              |
| Stock audit — piece missing       | No money; treated as sold, no longer returnable.                                                                                               |
| Replace / B2B return to brand     | Stock movement only; reverse freight debited to the franchisee.                                                                                |
| Exit refund                       | Retailer credited half the MRP of goods returned, from his franchisee fee; any balance settles unreturned goods.                               |

## 20.3 Worked Example — One Piece, Refilled and Sold

Illustrative only. Every rate is configurable (Section 17); GST is shown separately on invoices.

| **Line**                                  | **Amount**                       | **Goes To**                                    |
|-------------------------------------------|----------------------------------|------------------------------------------------|
| Refill: retailer pays (40% margin)        | ₹120                             | ₹100 to the brand at day 30, ₹20 to QAPDA      |
| Sold online at ₹200 — QAPDA cut at 15%    | ₹30                              | QAPDA                                          |
| Gateway fee at 2%                         | ₹4                               | Payment gateway                                |
| Paid to the retailer from the online sale | ₹166                             | Retailer, weekly                               |
| Delivery fee (paid by the customer)       | By slab                          | QAPDA fleet or the retailer's own delivery boy |
| **Retailer earns on the piece**           | **₹46 online · ₹80 in his shop** | After paying ₹120 for the refill               |

## 20.4 Weekly Cycle

- A sale becomes payable only after its return window closes (Try and Buy: at the door; standard return: 12 hours after delivery)

- Settlement runs **weekly by default** on a fixed day; fortnightly or monthly configurable per party

- Retailer's week = credits minus debits. **Positive:** QAPDA pays him. **Negative:** he pays by UPI within 3 days; if not, the amount is recovered from his franchisee fee and Refill is blocked until he is back in credit

- Brands and riders are paid weekly on the same day

## 20.5 Statements, Tax & Controls

- Statement per party, line by line, each line linked to the order and **piece serial** — disputes are settled from the scan log

- Statement sent on WhatsApp and downloadable; **7-day dispute window**, then locked

- GST invoices for QAPDA margin, commissions and delivery fees generated automatically

- TCS under GST and TDS under Section 194-O shown as statement lines with certificates (applicability and rates to confirm with CA)

- Holds on disputed orders; optional rolling reserve for new or high-return retailers

- **Brand–retailer disputes** (missing pieces, wrong counts, damage): raised in-app with photos, decided by QAPDA admin from the piece scan log within 7 days; decision posts to both accounts

- Daily reconciliation of gateway settlements, rider UPI collections, POS digital payments and orders; mismatches flagged next morning

- Payouts above a set threshold need a second approver in the Admin Panel

## 20.6 Logistics Cost Ownership

| **Movement**                                   | **Who Pays**                                                         |
|------------------------------------------------|----------------------------------------------------------------------|
| B2B forward (brand → retailer)                 | **QAPDA**                                                            |
| B2B reverse (returns, Replace, exit)           | **Franchisee** — debited in settlement                               |
| B2C forward (retailer → customer)              | **Customer** — delivery fee added to the order by product price slab |
| B2C reverse (customer returns, reverse pickup) | **Franchisee** — debited in settlement                               |

| **21** | **AI Assistant Layer** |
|--------|------------------------|

Every app and panel on QAPDA has a built-in AI assistant that users can talk to by **voice or chat**. It understands what screen the user is on and can carry out tasks inside the app on their behalf, so that a retailer or packer who is not comfortable with software can still use the platform fully.

## 21.1 Where It Lives & What It Does

| **App / Panel**   | **Example Requests**                                                                                                                                                                         |
|-------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Brand Panel       | "List this new trunk in 4 colours, S to 2XL, assorted box of 20." "How many Loria boxes are pending packing?" "Print stickers for 500 white M."                                              |
| Retailer Store OS | "Reorder last week's fast sellers." "What is my remaining purchase limit?" "Bill this customer: two white trunks, size M." "Replace my slow Colin stock." "Which orders are waiting for me?" |
| Customer App      | "Show me cotton trunks near me in size M." "Where is my order?" "I want to return this."                                                                                                     |
| Fleet App         | "Next pickup?" "Navigate to the customer." "Customer is not answering — what do I do?"                                                                                                       |
| Admin Super Panel | "Which retailers are below 50% limit use?" "Show today's discrepancies." "Pause campaigns in Hyderabad."                                                                                     |
| WhatsApp          | Same assistant behind the WhatsApp bot for retailers and customers.                                                                                                                          |

## 21.2 Requirements

- Voice input and output in English, Hindi, Tamil, Telugu and Kannada at launch; more languages configurable

- Works on mobile with poor network: voice is captured and processed in short turns

- The assistant acts **only with the logged-in user's permissions** and sees only that user's data (a brand never sees another brand's data, a retailer never sees another retailer's)

- Any action that changes money, stock or orders shows a summary card and needs an explicit confirm. No silent actions

- Never reads out or stores passwords, OTPs or payment details

- Every assistant action is logged: user, request, action taken, time. Undo where the action allows it

- Hand-off to human support when the assistant cannot help

- AI usage that costs money (image generation etc.) draws from the AI wallet (Section 14.4) with cost shown first

| **22** | **Modular, Change-Ready Build** |
|--------|---------------------------------|

Each app and panel must be upgradable **on its own**, by giving Claude a prompt such as "Retailer App v1.4: add bulk reorder from past invoices" or "Brand Panel: move image generation to a new AI model". A change to one app must not break the others. The architecture that delivers this is proposed separately, after this PRD is approved; this section lists what that architecture must achieve.

## 22.1 Requirements

- **Separate modules:** Brand Panel, Retailer Store OS, Customer App, Fleet App, Admin Super Panel, WhatsApp layer and AI Assistant are each a separate module with its own version number

- **Shared core services** (login, catalog, orders, payments, QR, inventory, notifications, AI) are used by all apps through documented connections only. No app reaches directly into another app's data

- **One spec document per app,** kept current, so that Claude reads the spec before changing that app

- **Version and rollback:** each app can be released independently and rolled back to its previous version within minutes

- **Feature switches:** a new feature can be turned on for one brand, one city or a few retailers first

- **Safe database changes:** every change to stored data is versioned and backward compatible, so the old app version still works during rollout

- **Change log per app:** what changed, when, which prompt, who approved

- **Every change runs through the testing pipeline** in Section 25 before it reaches live users

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>How a Change Request Works</strong></p>
<p>Param writes the prompt naming the app and the change → Claude reads that app's spec and connections → builds the change separately from live code → automated tests run for that app and every shared connection it touches → change goes through local, manual and QA testing → Param approves → released to live (optionally behind a feature switch) → spec and change log updated.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **23** | **Security & Account Protection** |
|--------|-----------------------------------|

| **Area**                | **Requirement**                                                                                                                                                                                                                                                                      |
|-------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Password protection     | Minimum strength rules; passwords stored only in hashed form, never readable; OTP login for retailers, customers and fleet; password reset only via verified mobile / email.                                                                                                         |
| Account protection      | Two-factor login mandatory for Brand Owner, Accounts, Admin and any role that touches money. Lock after 5 failed attempts. Session timeout. Alert on login from a new device. Users can see active sessions and log out other devices.                                               |
| Money-change protection | Changing bank details needs two-factor re-login plus a 24-hour cooling period before payouts go to the new account. Large refunds and settlements need a second approver (configurable thresholds).                                                                                  |
| Data isolation          | Each brand, retailer and customer sees only their own data. Enforced at the database level, not just on screen. Tested in every release by trying to open another account's records.                                                                                                 |
| Hacking protection      | HTTPS everywhere; web application firewall; rate limits on login and APIs; bot and DDoS protection; input validation; no secrets in code; automatic scanning of software libraries for known holes; OWASP Top 10 testing; external penetration test before go-live and yearly after. |
| Database protection     | Encryption at rest and in transit; automated daily backups plus point-in-time recovery; restore tested monthly; least-privilege access (no one uses an all-powerful login day to day); KYC documents in private storage with time-limited links; tamper-proof audit log.             |
| Payments                | No card data stored by QAPDA (handled by the payment gateway); payment webhooks verified by signature; daily reconciliation of gateway vs system.                                                                                                                                    |
| Multiple users at once  | Many users from the same brand or shop can work at the same time, each with their own login. Stock and order changes are protected so two people cannot oversell or double-pack the same pieces.                                                                                     |
| Compliance              | India DPDP Act 2023: consent capture, data use limited to stated purpose, user data access and deletion requests, breach notification process. GST and KYC record retention as per law.                                                                                              |
| Monitoring              | Real-time alerts on errors, unusual login patterns, unusual refund or payout activity, and scan anomalies.                                                                                                                                                                           |

| **24** | **Scale & Performance Targets** |
|--------|---------------------------------|

Base load: **500 brands × 1,000 SKUs per season (~60 days) = 5,00,000 new child SKUs per season**, about 8,300 per day on average. Season launches will bunch up, so the platform is designed for at least 3× the average. Figures marked "assumed" are planning assumptions to confirm.

| **Measure**                                               | **Target**                                                                     |
|-----------------------------------------------------------|--------------------------------------------------------------------------------|
| New SKUs listed                                           | 5 lakh per season; peak 25,000 per day                                         |
| Product images (assumed ~4 per colour per product)        | About 4–5 lakh per season, plus AI-generated variants                          |
| Piece QR serials (assumed ~300 pieces per SKU per season) | About 15 crore per season; system designed for 100 crore+ lifetime records     |
| Users online at the same time                             | 5,000 at launch scale; designed to grow to 50,000 without rebuild              |
| Bulk upload                                               | 1,000-SKU file validated and live within 15 minutes                            |
| QR scan response                                          | Under 1 second per scan; 200+ scans per second platform-wide at peak           |
| Page / screen response                                    | Under 2 seconds for 95% of requests                                            |
| AI image jobs                                             | Queued and processed in the background; 99% completed within 10 minutes        |
| Uptime                                                    | 99.9% (under ~45 minutes of downtime per month)                                |
| Data safety                                               | Maximum 5 minutes of data at risk in a failure; service restored within 1 hour |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Stress-Test Acceptance</strong></p>
<p>Before go-live, the platform must run at <strong>2× these targets</strong> in the QA environment without errors, data loss or slow-downs beyond the limits above (Section 25, Stage 3).</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **25** | **Testing & Release Pipeline** |
|--------|--------------------------------|

No feature or change reaches live users without passing through five stages. Each stage has an exit gate; failing a gate sends the work back to the previous stage.

| **Stage**                | **Where**                                                                             | **Tests Run**                                                                                                                                                                                                                     | **Exit Gate**                                                                        |
|--------------------------|---------------------------------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------------------------------------|
| 1\. Local Testing        | Build machine (local)                                                                 | **Bug & feature testing:** automated tests for every feature. **User testing:** scripted journeys for every role (brand, retailer, customer, rider, admin). **Stress testing:** load scripts at target volumes on test data.      | All automated tests pass. No critical or high bugs open.                             |
| 2\. Manual Testing       | Local, by Param                                                                       | Param runs plain-English test scripts for each feature, checks money maths by hand on sample orders, and tries to break the system on purpose (over-limit orders, double returns, opening another account's data).                | Param signs off.                                                                     |
| 3\. QA Testing           | Online QA URL with its own database and dummy data (no real money, no real customers) | Three rounds: **3a — bug & feature testing** online. **3b — user testing** with pilot brand staff and retailers, plus **stress testing** at 2× Section 24 targets. **3c — use case testing:** full business scenarios end to end. | All use cases pass. Stress targets met. Security scan clean. Param approves release. |
| 4\. Live                 | Production                                                                            | Staged rollout: one pincode / a few brands and retailers first, then wider. Live monitoring and alerts. Instant rollback if error rates rise.                                                                                     | Stable for an agreed period before full rollout.                                     |
| 5\. AI Assistant Testing | QA mirror (actions) and Live (read-only checks)                                       | The AI assistant travels across every app as each role, performs the use cases, and reports broken flows, confusing screens, slow pages and data mismatches between apps (e.g. stock in Vendor Panel vs Admin).                   | Report delivered to Param; issues become tickets. Runs on a recurring schedule.      |

## 25.1 Core Use-Case Library (Stage 3c)

- Brand onboards → recharges AI wallet → lists a product with AI → creates an assorted box

- Retailer onboards → pays franchisee fee → places compulsory first buy filling the limit → brand packs boxes with piece scans → retailer receives box-wise

- Received stock goes live on B2C → customer orders → retailer piece-scans → rider delivers → payment collected → settlement calculated correctly

- Try and Buy: customer returns at door → piece scan matches → stock restored

- B2B return in a different box → re-boxing accepted → credit note → next settlement netted

- Replace, Refill and Refund functions with the worked examples in Section 18

- Tier upgrade with compulsory 2× upgrade order

- Margin override at retailer, tier and global levels applied and locked per order

- Security cases: wrong-account access attempts, brute-force login, bank-detail change cooling period

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Every Change Repeats the Pipeline</strong></p>
<p>Each change made through Section 22 goes through Stages 1–4 again, scaled to the size of the change. Stage 5 runs on a schedule across the whole platform.</p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

| **26** | **Open Decisions** |
|--------|--------------------|

These need a decision before or during the build. They do not block the architecture proposal.

| **Decision**                    | **Options / Notes**                                                                                                                                                      |
|---------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| QR sticker standard             | Sticker size, printer type and MRP + QR layout to publish to all brands.                                                                                                 |
| Return box mixing               | Can one B2B return box hold different products, or only pieces of the same product? (Re-boxing itself is decided: allowed.)                                              |
| Own-product service charge      | Service charge (% or flat per order) and delivery fee QAPDA charges on retailers' own products sold online; default rates per category.                                  |
| Delivery fee slabs              | Customer delivery fee per product price slab, and free-delivery threshold.                                                                                               |
| Insurance on consignment stock  | Who insures brand stock at the retailer against fire and theft: compulsory shop insurance for franchisees, brand cover, or QAPDA group policy.                           |
| Legal structure                 | QAPDA as B2B principal seller and franchisee as B2C seller; holding of franchisee fees; pricing control. To review with legal team.                                      |
| AI credit rate card             | Price per AI action, free trial credits, plan tiers.                                                                                                                     |
| Franchisee fee accounting & GST | Fee is refundable against returned goods. Confirm GST treatment on the fee and on refunds (credit notes), and how the fee is shown in QAPDA's books. To confirm with CA. |
| Gateway escrow setup            | Razorpay Route / Cashfree Split (or equivalent) for collections and payouts on behalf of brands, retailers and riders.                                                   |
| First-order rule                | Section 3.2 says first order at MRP and a deposit; Section 18 uses a franchisee fee and a compulsory full-limit first buy. Confirm Section 18 replaces 3.2 fully.        |
| AI assistant launch languages   | Confirm English, Hindi, Tamil, Telugu, Kannada for launch.                                                                                                               |
| Phase plan                      | Section 12 timelines to be redone with the architecture proposal.                                                                                                        |

<table>
<colgroup>
<col style="width: 100%" />
</colgroup>
<thead>
<tr class="header">
<th><p><strong>Ready to Build QAPDA?</strong></p>
<p>This document covers the complete product specification.</p>
<p><em>For technical queries, partnership, or proposal submission — reach out to the QAPDA team.</em></p></th>
</tr>
</thead>
<tbody>
</tbody>
</table>

QAPDA \| Hyperlocal Commerce for Innerwear & Garments \| Bangalore, India
