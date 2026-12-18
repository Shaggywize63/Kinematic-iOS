// Distribution module — DTOs.
// Mirrors backend /api/v1/distribution + /api/v1/salesman.
// All snake_case decoded via convertFromSnakeCase on the JSONDecoder.

import Foundation

struct GeoPoint: Codable {
    let lat: Double
    let lng: Double
}

struct CartLineInput: Codable, Identifiable {
    var id: String { sku_id }
    let sku_id: String
    let qty: Int
    let uom: String?
}

/// An ad-hoc / custom order line: a typed product name + manual price + qty +
/// GST%, not resolved from the catalogue. Sent only for custom-order-enabled
/// clients (Vanrakshak). Mirrors the backend `custom_items[]` contract.
struct CustomLineInput: Codable {
    let product_name: String
    let qty: Int
    let unit_price: Double
    let gst_rate: Double
}

struct OrderInput: Codable {
    // Dealer-direct orders (the distributor is the customer) carry no outlet, so
    // outlet_id is nil and distributor_id is set. Swift's synthesized encoder omits
    // a nil optional (encodeIfPresent), so the POST simply has no outlet_id and the
    // backend resolves the order from distributor_id. The backend requires one of them.
    let outlet_id: String?
    let distributor_id: String?
    let visit_id: String?
    let items: [CartLineInput]
    let gps: GeoPoint?
    let notes: String?
    let client_total: Double?
    // Custom-order extensions (Vanrakshak). Nil → omitted from the POST, so the
    // catalogue-only flow is byte-for-byte unchanged for every other tenant.
    //  • custom_items: ad-hoc typed lines alongside (or instead of) `items`.
    //  • dealer_name: a dealer typed by name instead of a picked distributor_id;
    //    the backend resolves/creates it.
    var custom_items: [CustomLineInput]? = nil
    var dealer_name: String? = nil
    /// The photo of the paper order slip the rep keyed this order in from, as a
    /// public URL from our own signed-upload flow. Nil → omitted from the POST,
    /// so an order placed without a photo is byte-for-byte what it always was.
    var order_copy_url: String? = nil
}

struct OrderTotals: Codable {
    let subtotal: Double
    let discount_total: Double
    let taxable_value: Double
    let cgst: Double
    let sgst: Double
    let igst: Double
    let cess: Double
    let round_off: Double
    let grand_total: Double
}

struct PricedLine: Codable, Identifiable {
    var id: String { sku_id }
    let sku_id: String
    let sku_name: String?
    let sku_code: String?
    let hsn_code: String?
    let qty: Int
    let uom: String
    let unit_price: Double
    let mrp: Double
    let taxable_value: Double
    let gst_rate: Double
    let cgst: Double
    let sgst: Double
    let igst: Double
    let cess: Double
    let total: Double
    let is_free_good: Bool?

    // ── Order-slip columns ──────────────────────────────────────────────────
    // VARIETY / PKG / QTY (kg) / RATE per kg, the columns of the order slip a
    // dealer signs. Derived by the API from this line's own snapshotted
    // `sku_name`, never computed here, so the three clients cannot drift apart
    // on what "10 gm" means. Declared `var` optionals so the memberwise init
    // keeps its old shape and an older API that omits them still decodes.
    var pack_label: String?
    var pack_grams: Double?
    var pack_ml: Double?
    var qty_kg: Double?
    var rate_per_kg: Double?
}

/// Order-time credit snapshot returned by /salesman/orders/preview.
/// Every field is optional so older previews (no `credit` object) — and any
/// partial payload — still decode. `status` ∈ "na" | "ok" | "warning" |
/// "exceeded"; use `statusValue` for a normalized, lowercased default of "na".
struct Credit: Codable {
    let credit_limit: Double?
    let current_balance: Double?
    let order_value: Double?
    let projected_balance: Double?
    let available: Double?
    let utilization_pct: Int?
    let status: String?

    var statusValue: String { (status ?? "na").lowercased() }
}

/// One trade offer the pricing engine applied to this order.
///
/// The engine already decided and priced it — this is only what the rep is told
/// it did, so the discount on the total has a name against it instead of
/// appearing from nowhere. Every field is optional because an older server
/// returns the list without the name.
struct AppliedSchemeRef: Codable, Identifiable {
    let scheme_id: String?
    let scheme_code: String?
    let scheme_name: String?
    let scheme_type: String?

    var id: String { scheme_id ?? scheme_code ?? UUID().uuidString }

    /// What to put in front of the rep: the name, falling back to the office's
    /// code, and never an empty line.
    var label: String? {
        for candidate in [scheme_name, scheme_code] {
            if let t = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        }
        return nil
    }
}

struct OrderPreview: Codable {
    let lines: [PricedLine]
    let totals: OrderTotals
    let price_list_version: Int
    let intra_state: Bool?
    let credit: Credit?
    /// The offers the engine applied, in the order it applied them. Absent on a
    /// server that predates the field — the totals are still right, the rep is
    /// just not told the name.
    let applied_schemes: [AppliedSchemeRef]?
}

struct OrderDistributorAddress: Codable {
    let line1: String?
    let city: String?
    let state: String?
    let pincode: String?
}

struct OrderDistributor: Codable {
    let name: String?
    let gstin: String?
    let address: OrderDistributorAddress?
    let state_code: String?
    let place_of_supply: String?
}

struct DistOrder: Codable, Identifiable {
    let id: String
    let order_no: String
    // Nil for a dealer-direct order (no outlet). Must be optional or strict Codable
    // throws when the key is null and the whole order list fails to decode.
    let outlet_id: String?
    let outlet_name: String?
    let distributor_id: String
    let salesman_id: String?
    let status: String
    let placed_at: String
    let grand_total: Double
    let taxable_value: Double?
    let geofence_passed: Bool?
    let geofence_distance_m: Int?
    let order_items: [PricedLine]?
    let distributor: OrderDistributor?
    /// The photographed order slip, when the rep took one. Optional so an order
    /// placed before the column existed still decodes.
    let order_copy_url: String?
}

struct OutletSummary: Codable {
    let id: String
    let name: String
    let current_balance: Double
    let credit_limit: Double
}

struct Recommendation: Codable, Identifiable {
    var id: String { sku_id }
    let sku_id: String
    let sku_name: String?
    let mrp: Double
    let suggested_qty: Int
    let reason: String?
}

struct CartSuggest: Codable {
    let outlet: OutletSummary
    let last_orders: [DistOrder]?
    let recommendations: [Recommendation]
}

struct RouteOutletDist: Codable, Identifiable {
    let id: String
    let name: String
    let address: String?
    let lat: Double?
    let lng: Double?
    let geofence_radius_m: Int?
    let current_balance: Double?
    let credit_limit: Double?
    let last_order_at: String?
    let route_visit_id: String?
}

struct RouteToday: Codable {
    let date: String
    let outlets: [RouteOutletDist]
}

struct GeofenceCheck: Codable {
    let geofence_passed: Bool?
    let distance_m: Int?
    let radius_m: Int?
}

struct SignedUpload: Codable {
    let upload_url: String
    let token: String
    let bucket: String
    let path: String
    let public_url: String
    let expires_in: Int
}

struct AppliedInvoice: Codable, Equatable {
    let invoice_id: String
    let amount: Double
    /// Display only — the server stamps the invoice's real number on the stored entry whatever is sent here.
    var invoice_no: String? = nil
}

struct PaymentInput: Codable {
    /// Nil for a dealer-direct collection (Solar Seeds: the dealer pays, there is no outlet — see `distributor_id`).
    let outlet_id: String?
    let mode: String
    let amount: Double
    let reference: String?
    let cheque_bank: String?
    let cheque_date: String?
    let cheque_image_url: String?
    let applied_to_invoices: [AppliedInvoice]?
    let gps: GeoPoint?
    /// true = the server allocates the amount to the outlet's open invoices, oldest first (the remainder stays on
    /// account); false = keep the whole amount on account; nil = key not sent (the behaviour before this existed).
    /// Ignored by the server when `applied_to_invoices` is sent. See `PaymentAllocation`.
    var auto_allocate: Bool? = nil
    /// The dealer, for a dealer-direct collection; nil on outlet collections (the server resolves the outlet's
    /// distributor itself). Optional, so payments queued by older builds still decode.
    var distributor_id: String? = nil
}

struct ReturnLineInput: Codable {
    let sku_id: String
    let qty: Int
    let condition: String
    let original_invoice_item_id: String?
}

struct ReturnInput: Codable {
    let outlet_id: String
    let original_invoice_id: String
    let reason_code: String
    let reason_notes: String?
    let photo_urls: [String]
    let items: [ReturnLineInput]
    let gps: GeoPoint?
}

struct DistributionPayment: Codable, Identifiable {
    let id: String
    let payment_no: String
    let outlet_id: String?   // nil on a dealer-direct payment
    let mode: String
    let amount: Double
    let received_at: String
    let status: String
}

struct DistributionReturn: Codable, Identifiable {
    let id: String
    let return_no: String
    let outlet_id: String
    let total_value: Double
    let status: String
    let requires_supervisor: Bool?
}

// ── Catalogue (browse full orderable SKU list) ────────────────────────────
// Backs GET /salesman/outlets/{outletId}/catalogue. Decoded by property name
// (the DistributionAPI decoder is a plain JSONDecoder — no snake_case strategy),
// so keys stay snake_case to match the payload. Optional fields tolerate a
// sparse row (missing name/code/category/min/max).

struct CatalogueItem: Codable, Identifiable {
    var id: String { sku_id }
    let sku_id: String
    let sku_name: String?
    let sku_code: String?
    let category: String?
    let uom: String
    let pack_size: Double
    let mrp: Double
    let base_price: Double
    let min_qty: Double?
    let max_qty: Double?
    let gst_rate: Double
    // The pack written into the SKU name, and what a kilogram of it costs at
    // `base_price` — the rep picks from a slip priced per kg while the pouch on
    // the shelf is 10 g, and that division in the head is the mistake the
    // handwritten slips kept making. Supplied by the API; nil when the name
    // states no pack.
    var pack_label: String?
    var pack_grams: Double?
    var pack_ml: Double?
    var rate_per_kg: Double?
}

struct OrderCatalogue: Codable {
    let items: [CatalogueItem]
    let price_list_version: Int?
    let customer_class: String?
    let credit: Credit?
}

// ── Invoice (GST tax-invoice document) ────────────────────────────────────
// Backs GET /salesman/orders/{orderId}/invoice, which 404s until the order is
// invoiced. EVERY field is optional on purpose: the exact invoice_items schema
// isn't pinned down here, so optional-tolerant decoding avoids a strict-Codable
// failure on any field the backend omits or renames a sibling of.

struct InvoiceParty: Codable {
    let name: String?
    let gstin: String?
    let address: String?
    let state_code: String?
    let place_of_supply: String?
}

struct InvoiceItem: Codable {
    let sku_name: String?
    let hsn_code: String?
    let qty: Double?
    let uom: String?
    let unit_price: Double?
    let taxable_value: Double?
    let gst_rate: Double?
    let cgst: Double?
    let sgst: Double?
    let igst: Double?
    let cess: Double?
    let total: Double?
}

struct Invoice: Codable {
    let id: String?
    let invoice_no: String?
    let status: String?
    let irn: String?
    let qr_code_url: String?
    let place_of_supply: String?
    let subtotal: Double?
    let discount_total: Double?
    let taxable_value: Double?
    let cgst: Double?
    let sgst: Double?
    let igst: Double?
    let cess: Double?
    let round_off: Double?
    let grand_total: Double?
    let bill_type: String?
    let issued_at: String?
    let invoice_items: [InvoiceItem]?
    let distributor: InvoiceParty?
    let outlet: InvoiceParty?
    let buyer_gstin: String?
    let buyer_state_code: String?
}

// ── SKU catalogue lite (van load-in picker) ───────────────────────────────
// Backs GET /skus. The DistributionAPI decoder is a plain JSONDecoder (no
// snake_case strategy), so keys stay snake_case. Optional fields tolerate a
// sparse row; `is_active` defaults to true at the call site when absent.

struct SkuLite: Codable, Identifiable {
    let id: String
    let name: String?
    let sku_code: String?
    let category: String?
    let is_active: Bool?
}

// ── Van load (rep day-start load-in + end-of-day reconcile) ───────────────
// Backs GET /salesman/van-load/today, POST /salesman/van-load and
// POST /salesman/van-load/{id}/reconcile. Quantities are decoded as Double so
// a numeric column that comes back fractional (or as `5.0`) never fails.

struct VanLoadItemSku: Codable {
    let name: String?
    let sku_code: String?
}

struct VanLoadItem: Codable, Identifiable {
    let id: String
    let sku_id: String
    let loaded_qty: Double
    let sold_qty: Double
    let returned_qty: Double
    let damaged_qty: Double
    let skus: VanLoadItemSku?
}

struct VanLoadTotals: Codable {
    let loaded: Double
    let sold: Double
    let returned: Double
    let damaged: Double
}

struct VanLoad: Codable, Identifiable {
    let id: String
    let user_id: String?
    let distributor_id: String?
    let route_plan_id: String?
    let load_date: String
    let status: String
    let opened_at: String?
    let closed_at: String?
    let notes: String?
    let items: [VanLoadItem]
    let totals: VanLoadTotals?
}

struct VanLoadItemInput: Codable {
    let sku_id: String
    let loaded_qty: Double
}

struct VanLoadCreateInput: Codable {
    let distributor_id: String?
    let route_plan_id: String?
    let load_date: String?
    let notes: String?
    let items: [VanLoadItemInput]
}

struct VanReconcileItemInput: Codable {
    let sku_id: String
    let returned_qty: Double?
    let damaged_qty: Double?
}

struct VanReconcileInput: Codable {
    let items: [VanReconcileItemInput]
    let notes: String?
}

// ── Distributor stock (read-only on-hand view) ────────────────────────────
// Backs GET /distribution/distributors (picker) + GET /distribution/stock.

struct DistributorLite: Codable, Identifiable {
    let id: String
    let name: String?
    let code: String?
}

struct DistributorStockRow: Codable, Identifiable {
    let id: String
    let distributor_id: String?
    let sku_id: String
    let qty: Double
    let reserved: Double
    let available: Double
    let updated_at: String?
    let sku_name: String?
    let sku_code: String?
    let category: String?
}

// ── Damage / expiry register (distributor damaged-stock log) ──────────────
// Backs POST /distribution/damage and GET /distribution/damage. The
// DistributionAPI decoder is a plain JSONDecoder (no snake_case strategy), so
// keys stay snake_case to match the payload. The optional joins + detail
// fields tolerate a sparse row (a fresh POST response may omit the sku /
// distributor names the GET list joins in).

struct DamageEntry: Codable, Identifiable {
    let id: String
    let distributor_id: String?
    let sku_id: String
    let qty: Int
    let reason: String
    let status: String
    let batch_no: String?
    let expiry_date: String?
    let unit_value: Double?
    let note: String?
    let created_at: String?
    let sku_name: String?
    let sku_code: String?
    let distributor_name: String?
}

// Encodable-only input for POST /distribution/damage. Optional fields are
// synthesized with encodeIfPresent, so nil batch/expiry/unit_value/note are
// omitted from the body entirely (matching the backend's optional contract).
struct DamageEntryInput: Encodable {
    let distributor_id: String
    let sku_id: String
    let qty: Int
    let reason: String
    let batch_no: String?
    let expiry_date: String?
    let unit_value: Double?
    let note: String?
}

// ── Supply Chain — batch & expiry (FEFO stock batches + receiving/GRN) ─────
// Backs GET /distribution/batches, GET /distribution/batches/alerts and
// POST /distribution/receiving. The DistributionAPI decoder is a plain
// JSONDecoder (no snake_case strategy), so keys stay snake_case to match the
// payload — same convention as DamageEntry / DistributorStockRow above.
// Quantities are decoded as Double so a numeric column that comes back
// fractional (or as `100.0`) never fails; the join/detail fields are optional
// to tolerate a sparse row (a fresh POST response may omit the sku join or the
// dates the GET list carries). `days_to_expiry` is negative once expired.

struct StockBatch: Codable, Identifiable {
    let id: String
    let batch_no: String?
    let sku_id: String
    let sku_name: String?
    let sku_code: String?
    let distributor_id: String?
    let expiry_date: String?
    let mfg_date: String?
    let received_at: String?
    let qty_received: Double
    let qty_remaining: Double
    let unit_cost: Double?
    let status: String          // "active" | "near_expiry" | "expired"
    let days_to_expiry: Int?
}

struct BatchAlertCounts: Codable {
    let near_expiry: Int
    let expired: Int
    let total: Int
}

struct BatchAlerts: Codable {
    let near_expiry: [StockBatch]
    let expired: [StockBatch]
    let counts: BatchAlertCounts
}

// POST /distribution/receiving returns `{ batch, balance }`. We only need the
// created batch to confirm success + refresh; `balance` is ignored (extra keys
// are dropped by Codable). `decode()` transparently unwraps a `{success,data}`
// envelope or takes the bare object.
struct ReceiveBatchResult: Codable {
    let batch: StockBatch
}

// Encodable-only input for POST /distribution/receiving. Optional fields are
// synthesized with encodeIfPresent, so nil batch/expiry/mfg/unit_cost/reference
// are omitted from the body entirely (matching the backend's optional contract).
struct ReceiveBatchInput: Encodable {
    let distributor_id: String
    let sku_id: String
    let qty: Double
    let batch_no: String?
    let expiry_date: String?
    let mfg_date: String?
    let unit_cost: Double?
    let reference: String?
}

/// One company (client) a salesman may sell for.
struct Company: Codable, Identifiable, Equatable {
    let id: String
    let name: String
}

/// `GET /companies/mine`. `pick_required` is true only when the rep has more than one company.
struct MyCompanies: Codable {
    let companies: [Company]
    let active: String?
    let pick_required: Bool?
}

/// What a rep sends to propose a new outlet (`POST /salesman/outlets`). Nil fields are left out of the JSON.
struct NewOutletInput: Encodable {
    let name: String
    let owner_name: String?
    let phone: String?
    let address: String?
    /// `on_trade` or `off_trade`.
    let trade_type: String?
    let lat: Double?
    let lng: Double?
}

/// An outlet the rep proposed. `approval_status` is `pending` until a manager decides; a refusal carries a reason.
struct ProposedOutlet: Codable, Identifiable {
    let id: String
    let name: String?
    let store_code: String?
    let approval_status: String?
    let rejection_reason: String?
}

/// What came of proposing an outlet. It needs a connection: the server makes the outlet code.
enum OutletCreateResult {
    case created(ProposedOutlet)
    case offline
    case failed(String)
}

// MARK: - Incentives (rep-facing "My Incentives")

/// The signed-in salesman's own earnings for a window, from
/// GET /distribution/incentives/me. The backend force-scopes it to the caller,
/// so these are always the rep's own figures. snake_case matches the JSON keys
/// directly (the decoder sets no key strategy). The summary amounts are summed
/// server-side (JSON numbers); the per-row amounts come straight from Postgres
/// `numeric`, which Supabase may quote, so IncentiveEntry decodes those leniently.
struct MyIncentives: Codable {
    let period: String
    let earned_amount: Double
    let paid_amount: Double
    let reversed_amount: Double
    let payable_amount: Double
    let order_count: Int
    let entries: [IncentiveEntry]
}

struct IncentiveEntry: Codable, Identifiable {
    let id: String
    let order_id: String?
    let basis: String
    let basis_amount: Double
    let rate_pct: Double
    let amount: Double
    let status: String
    let earned_at: String
    let reversal_reason: String?

    enum CodingKeys: String, CodingKey {
        case id, order_id, basis, basis_amount, rate_pct, amount, status, earned_at, reversal_reason
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        order_id = try? c.decodeIfPresent(String.self, forKey: .order_id)
        basis = (try? c.decode(String.self, forKey: .basis)) ?? "taxable_value"
        status = (try? c.decode(String.self, forKey: .status)) ?? "earned"
        earned_at = (try? c.decode(String.self, forKey: .earned_at)) ?? ""
        reversal_reason = try? c.decodeIfPresent(String.self, forKey: .reversal_reason)
        basis_amount = IncentiveEntry.flexDouble(c, .basis_amount)
        rate_pct = IncentiveEntry.flexDouble(c, .rate_pct)
        amount = IncentiveEntry.flexDouble(c, .amount)
    }

    /// Postgres `numeric` may arrive as a JSON number or a quoted string; read either.
    private static func flexDouble(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double {
        if let d = try? c.decode(Double.self, forKey: key) { return d }
        if let s = try? c.decode(String.self, forKey: key), let d = Double(s) { return d }
        return 0
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// Offers — the trade schemes running today.
//
// GET /distribution/schemes/active. Client feedback item 4: a field executive
// standing in front of a dealer had no way to say what is on. The rules are
// type-specific jsonb that only the pricing engine and the web builder parse,
// so the SERVER builds the sentence — `summary` and `audience` arrive ready to
// read, and iOS, Android and the web dashboard therefore quote a scheme
// identically rather than each re-deriving it from the raw rule.
//
// Only live schemes come back, so `status` is always "live" here; it is decoded
// anyway so the same model can render an admin list later without a second type.
// ─────────────────────────────────────────────────────────────────────────────
struct DistScheme: Codable, Identifiable {
    let id: String
    let code: String
    let name: String
    let type: String
    let summary: String
    let audience: String
    let status: String
    let valid_from: String?
    let valid_to: String?
    /// Whole days until the offer ends; nil when it has no end date.
    let days_left: Int?
    let ending_soon: Bool
    let stackable: Bool
    /// The offer artwork, as a public URL. Clients circulate a scheme as a card
    /// (variety, pack, rate, "Stock Available"), and a rep shows the dealer that
    /// card — so the picture is part of the offer, not decoration. Nil when the
    /// office has not uploaded one.
    let image_url: String?

    enum CodingKeys: String, CodingKey {
        case id, code, name, type, summary, audience, status
        case valid_from, valid_to, days_left, ending_soon, stackable, image_url
    }

    /// Lenient on purpose: a server that has not shipped the derived fields yet
    /// still yields a readable row rather than failing the whole list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        code = (try? c.decode(String.self, forKey: .code)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        audience = (try? c.decode(String.self, forKey: .audience)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)) ?? "live"
        valid_from = try? c.decodeIfPresent(String.self, forKey: .valid_from)
        valid_to = try? c.decodeIfPresent(String.self, forKey: .valid_to)
        days_left = try? c.decodeIfPresent(Int.self, forKey: .days_left)
        ending_soon = (try? c.decode(Bool.self, forKey: .ending_soon)) ?? false
        stackable = (try? c.decode(Bool.self, forKey: .stackable)) ?? false
        image_url = try? c.decodeIfPresent(String.self, forKey: .image_url)
    }

    init(id: String, code: String, name: String, type: String, summary: String, audience: String,
         status: String = "live", valid_from: String? = nil, valid_to: String? = nil,
         days_left: Int? = nil, ending_soon: Bool = false, stackable: Bool = false,
         image_url: String? = nil) {
        self.id = id; self.code = code; self.name = name; self.type = type
        self.summary = summary; self.audience = audience; self.status = status
        self.valid_from = valid_from; self.valid_to = valid_to
        self.days_left = days_left; self.ending_soon = ending_soon; self.stackable = stackable
        self.image_url = image_url
    }
}
