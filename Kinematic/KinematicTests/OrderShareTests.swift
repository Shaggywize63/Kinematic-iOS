//
//  OrderShareTests.swift
//  KinematicTests
//
//  The figures on the shareable order image: discount per line, quantity text, IST dates, tax split, totals.
//

import XCTest
@testable import Kinematic

final class OrderShareTests: XCTestCase {

    private func line(name: String? = "Royal Stag 750ml", qty: Int = 2, uom: String = "case", price: Double = 900,
                      mrp: Double = 1000, free: Bool? = nil, total: Double = 1800,
                      cgst: Double = 0, sgst: Double = 0, igst: Double = 0,
                      packLabel: String? = nil, qtyKg: Double? = nil, ratePerKg: Double? = nil) -> PricedLine {
        PricedLine(sku_id: "sku-1", sku_name: name, sku_code: nil, hsn_code: nil, qty: qty, uom: uom,
                   unit_price: price, mrp: mrp, taxable_value: total, gst_rate: 18, cgst: cgst, sgst: sgst,
                   igst: igst, cess: 0, total: total, is_free_good: free,
                   pack_label: packLabel, pack_grams: nil, pack_ml: nil,
                   qty_kg: qtyKg, rate_per_kg: ratePerKg)
    }

    private func order(_ lines: [PricedLine], taxable: Double? = 1800, status: String = "approved") -> DistOrder {
        DistOrder(id: "o1", order_no: "ORD-1", outlet_id: "out-1", outlet_name: " Mapusa Super Bazaar ",
                  distributor_id: "d1", salesman_id: nil, status: status, placed_at: "2026-10-17T10:30:00+00:00",
                  grand_total: 2124, taxable_value: taxable, geofence_passed: nil, geofence_distance_m: nil,
                  order_items: lines, distributor: nil, order_copy_url: nil)
    }

    func testDiscountIsMrpMinusRateTimesQty() {
        XCTAssertEqual(OrderShare.lineDiscount(line()), 200, accuracy: 0.001)
    }

    func testNoDiscountAtOrAboveMrpOrOnFreeGoods() {
        XCTAssertEqual(OrderShare.lineDiscount(line(price: 1000)), 0)
        XCTAssertEqual(OrderShare.lineDiscount(line(price: 1200)), 0)
        XCTAssertEqual(OrderShare.lineDiscount(line(price: 0, free: true)), 0)
    }

    func testQuantityKeepsTheServersUnitAndDefaultsWhenBlank() {
        XCTAssertEqual(OrderShare.qtyLabel(12, "case"), "12 case")
        XCTAssertEqual(OrderShare.qtyLabel(3, " "), "3 pcs")
    }

    func testDatesShowInIndianTimeAndFallBackToTheRawText() {
        XCTAssertEqual(OrderShare.placedLabel("2026-10-17T10:30:00+00:00"), "17 Oct 2026, 04:00 PM")
        XCTAssertEqual(OrderShare.placedLabel("2026-10-17T10:30:00.123Z"), "17 Oct 2026, 04:00 PM")
        XCTAssertEqual(OrderShare.placedLabel("yesterday"), "yesterday")
        XCTAssertNil(OrderShare.placedLabel("  "))
    }

    func testModelCarriesTotalsAndTrimsText() {
        let m = OrderShare.build(order: order([line(), line(name: nil, qty: 1, price: 1000, total: 1000)]),
                                 company: " Royal Spirits North ")
        XCTAssertEqual(m.company, "Royal Spirits North")
        XCTAssertEqual(m.outlet, "Mapusa Super Bazaar")
        XCTAssertEqual(m.status, "Approved")
        XCTAssertEqual(m.rows.count, 2)
        XCTAssertEqual(m.rows[1].name, "sku-1")
        XCTAssertEqual(m.totalDiscount, 200, accuracy: 0.001)
        XCTAssertEqual(m.grandTotal, 2124)
        XCTAssertTrue(m.hasDiscount)
    }

    func testTaxSplitIsTheSumOfTheLinesAndZeroLinesAreLeftOut() {
        let m = OrderShare.build(order: order([line(cgst: 81, sgst: 81), line(cgst: 81, sgst: 81)]), company: nil)
        XCTAssertEqual(m.taxLines.map { $0.label }, ["CGST", "SGST"])
        XCTAssertEqual(m.taxLines.first?.amount ?? 0, 162, accuracy: 0.001)
        XCTAssertNil(m.company)
    }

    func testTaxableFallsBackToTheSumOfTheLines() {
        let m = OrderShare.build(order: order([line(total: 1000), line(total: 800)], taxable: nil), company: nil)
        XCTAssertEqual(m.taxable, 1800, accuracy: 0.001)
    }

    // MARK: - Order-slip columns (PKG / QTY in kg / RATE per kg)

    func testSlipDetailJoinsThePackTheKilogramsAndTheRate() {
        // Line 1 of the client's own slip: Ash Gourd Pooja, 10 gm, 1 Kg, 4900.
        let l = line(packLabel: "10 g", qtyKg: 1, ratePerKg: 4900)
        XCTAssertEqual(OrderShare.slipDetail(l), "10 g · 1 kg · ₹4,900.00/kg")
    }

    func testSlipDetailDropsTheRateOnAFreeGood() {
        // "Bhendi Salar 600 | 500 gm | 20 kg | F.G.O Scheme" — a free line has no
        // rate, and the API sends none, so only the pack and the weight show.
        let l = line(free: true, packLabel: "500 g", qtyKg: 20, ratePerKg: nil)
        XCTAssertEqual(OrderShare.slipDetail(l), "500 g · 20 kg")
    }

    func testSlipDetailIsNilWhenTheNameStatesNoPack() {
        // A kilogram-level stock item, or a pack counted in seeds: nothing to
        // show, and nothing invented.
        XCTAssertNil(OrderShare.slipDetail(line()))
    }

    func testSlipDetailSurvivesAnOlderApiThatSendsNoneOfIt() {
        // Decoded from a payload without the slip keys, every one is nil.
        XCTAssertNil(OrderShare.slipDetail(line(packLabel: nil, qtyKg: nil, ratePerKg: nil)))
    }

    func testSlipDetailTrimsWeightsRatherThanPaddingThem() {
        XCTAssertEqual(OrderShare.slipDetail(line(packLabel: "100 g", qtyKg: 0.5, ratePerKg: 600)),
                       "100 g · 0.5 kg · ₹600.00/kg")
    }

    func testSlipDetailIgnoresABlankPackLabel() {
        XCTAssertEqual(OrderShare.slipDetail(line(packLabel: "  ", qtyKg: 2, ratePerKg: 100)),
                       "2 kg · ₹100.00/kg")
    }

    func testCatalogueSlipShowsThePackAndWhatAKilogramCosts() {
        // SS Kesari: a 500 g pouch at Rs 300 is the Rs 600/kg on the offer card.
        let item = CatalogueItem(sku_id: "s1", sku_name: "SS Kesari CARROT 500g", sku_code: nil,
                                 category: nil, uom: "PKTS", pack_size: 1, mrp: 320, base_price: 300,
                                 min_qty: nil, max_qty: nil, gst_rate: 0,
                                 pack_label: "500 g", pack_grams: 500, pack_ml: nil, rate_per_kg: 600)
        XCTAssertEqual(OrderShare.catalogueSlip(item), "500 g · ₹600.00/kg")
    }

    func testCatalogueSlipIsNilForASkuWithNoPackInItsName() {
        let item = CatalogueItem(sku_id: "s2", sku_name: "Amaranthus - Deep Red", sku_code: nil,
                                 category: nil, uom: "KG", pack_size: 1, mrp: 0, base_price: 1200,
                                 min_qty: nil, max_qty: nil, gst_rate: 0)
        XCTAssertNil(OrderShare.catalogueSlip(item))
    }

    func testTheSharedRowCarriesTheSlipLine() {
        // What the dealer receives on WhatsApp should read like the paper slip:
        // the item, then its pack, kilograms and rate per kilogram.
        let r = OrderShare.row(for: line(packLabel: "10 g", qtyKg: 1, ratePerKg: 4900))
        XCTAssertEqual(r.slip, "10 g · 1 kg · ₹4,900.00/kg")
    }

    func testTheSharedRowHasNoSlipLineWhenThereIsNothingToShow() {
        XCTAssertNil(OrderShare.row(for: line()).slip)
    }
}
