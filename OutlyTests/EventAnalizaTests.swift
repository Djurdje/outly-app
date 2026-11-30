import XCTest
import Foundation
@testable import Outly

// Analiza dogodka (backend issue #444 D2/D3): model mora prebrati odgovor iz pogodbe, prenesti manjkajoca polja (backend jih sme
// izpustiti, star backend poti sploh nima) in nikoli vreci zaradi enega pokvarjenega dela.

@MainActor
final class EventAnalizaTests: XCTestCase {
    private func dekodiraj(_ json: String) throws -> EventAnalytics {
        try JSONDecoder().decode(EventAnalytics.self, from: Data(json.utf8))
    }

    private let polno = """
    {
      "event_id": 35,
      "generated_at": "2026-11-28T12:00:00Z",
      "entries_total": 130,
      "tickets":   { "sold": 120, "capacity": 200, "checked_in": 95, "not_arrived": 25 },
      "refunds":   { "orders": 4, "tickets": 3, "cents": 2000 },
      "revenue":   { "gross_cents": 150000, "tickets_gross_cents": 120000, "tables_gross_cents": 30000,
                     "refunded_cents": 2000, "fee_cents": 15000, "net_cents": 133000 },
      "orders":    { "count": 80, "buyers": 75, "avg_tickets_per_order": 1.5, "guest_checkout_orders": 20 },
      "sales_by_day":    [ { "day": "2026-11-20", "tickets": 10, "gross_cents": 10000 }, { "day": "2026-11-21", "tickets": 0, "gross_cents": 0 } ],
      "entries_by_slot": { "slot_minutes": 15, "slots": [ { "from": "2026-11-27T22:00:00Z", "count": 12 } ] },
      "peak_entry":      { "from": "2026-11-27T23:30:00Z", "count": 42 },
      "entries_by_staff":[ { "username": "vratar1", "count": 60 } ],
      "vip":        { "tables_total": 10, "booked_in_app": 4, "reserved": 2, "gross_cents": 30000 },
      "guest_list": { "tickets": 10, "checked_in": 8 },
      "interest":   { "interested": 300, "interested_bought": 40 },
      "promo":      { "orders": 10, "discount_cents": 5000 }
    }
    """

    func testPolniOdgovorIzPogodbe() throws {
        let a = try dekodiraj(polno)
        XCTAssertEqual(a.eventId, 35)
        XCTAssertEqual(a.tickets, EventAnalytics.Tickets(sold: 120, capacity: 200, checkedIn: 95, notArrived: 25))
        XCTAssertEqual(a.entriesTotal, 130)
        XCTAssertEqual(a.refunds, EventAnalytics.Refunds(orders: 4, tickets: 3, cents: 2000))
        XCTAssertEqual(a.revenue?.grossCents, 150000)
        XCTAssertEqual(a.revenue?.netCents, 133000)
        XCTAssertEqual(a.revenue?.feeCents, 15000)
        XCTAssertEqual(a.orders?.avgTicketsPerOrder, 1.5)
        XCTAssertEqual(a.orders?.guestCheckoutOrders, 20)
        XCTAssertEqual(a.salesByDay.count, 2)
        let dan = try XCTUnwrap(a.salesByDay.first)
        XCTAssertEqual(dan.grossCents, 10000)
        XCTAssertNotNil(dan.datum)
        XCTAssertEqual(a.entriesBySlot?.slotMinutes, 15)
        XCTAssertEqual(a.entriesBySlot?.slots.first?.count, 12)
        XCTAssertEqual(a.entriesBySlot?.slots.first?.cas, SkenCas.razcleni("2026-11-27T22:00:00Z"))
        XCTAssertEqual(a.peakEntry?.count, 42)
        XCTAssertEqual(a.entriesByStaff, [EventAnalytics.StaffEntries(username: "vratar1", count: 60)])
        XCTAssertEqual(a.vip, EventAnalytics.Vip(tablesTotal: 10, bookedInApp: 4, reserved: 2, grossCents: 30000))
        XCTAssertEqual(a.guestList, EventAnalytics.GuestList(tickets: 10, checkedIn: 8))
        XCTAssertEqual(a.interest, EventAnalytics.Interest(interested: 300, interestedBought: 40))
        XCTAssertEqual(a.promo?.orders, 10)
    }

    /// Backend sme polje izpustiti (ne more ga zanesljivo izracunati): odjemalec ga skrije, ne podre dekodiranja.
    func testPraznTelesoIzpustiVseRazdelke() throws {
        let a = try dekodiraj("{}")
        XCTAssertNil(a.tickets)
        XCTAssertNil(a.revenue)
        XCTAssertNil(a.orders)
        XCTAssertNil(a.entriesBySlot)
        XCTAssertNil(a.peakEntry)
        XCTAssertNil(a.vip)
        XCTAssertNil(a.guestList)
        XCTAssertNil(a.interest)
        XCTAssertNil(a.promo)
        XCTAssertNil(a.entriesTotal)
        XCTAssertNil(a.refunds)
        XCTAssertTrue(a.salesByDay.isEmpty)
        XCTAssertTrue(a.entriesByStaff.isEmpty)
    }

    func testManjkajocaPoljaImajoPrivzetoVrednost() throws {
        let a = try dekodiraj(#"{"tickets":{"sold":5},"revenue":{},"peak_entry":null,"entries_by_slot":{"slots":[{"count":3}]}}"#)
        XCTAssertEqual(a.tickets?.sold, 5)
        XCTAssertNil(a.tickets?.capacity)
        XCTAssertEqual(a.tickets?.checkedIn, 0)
        XCTAssertEqual(a.revenue, EventAnalytics.Revenue())
        XCTAssertNil(a.peakEntry)
        XCTAssertEqual(a.entriesBySlot?.slotMinutes, 15)
        XCTAssertNil(a.entriesBySlot?.slots.first?.cas)   // brez casa vrstice ni mogoce narisati
    }

    /// pg BIGINT pride kot niz; decimalka namesto celega ne sme podreti ostalega.
    func testStevilaKotNizInDecimalke() throws {
        let a = try dekodiraj(#"{"tickets":{"sold":"120","capacity":"200","checked_in":95.0},"revenue":{"gross_cents":"150000","net_cents":1000.0}}"#)
        XCTAssertEqual(a.tickets?.sold, 120)
        XCTAssertEqual(a.tickets?.capacity, 200)
        XCTAssertEqual(a.tickets?.checkedIn, 95)
        XCTAssertEqual(a.revenue?.grossCents, 150000)
        XCTAssertEqual(a.revenue?.netCents, 1000)
    }

    func testKapacitetaNullJeNil() throws {
        let a = try dekodiraj(#"{"tickets":{"sold":4,"capacity":null}}"#)
        XCTAssertNil(a.tickets?.capacity)
    }

    /// Pokvarjen del (napacen tip) ne podre celega odgovora.
    func testPokvarjenDelNePodreOstalega() throws {
        let a = try dekodiraj(#"{"vip":"ni objekt","guest_list":[1,2],"tickets":{"sold":7},"sales_by_day":"x"}"#)
        XCTAssertNil(a.vip)
        XCTAssertNil(a.guestList)
        XCTAssertEqual(a.tickets?.sold, 7)
        XCTAssertTrue(a.salesByDay.isEmpty)
    }

    func testDanVPoldneVPasuNaprave() throws {
        let d = EventAnalytics.SalesDay(day: "2026-11-20").datum
        let k = Calendar.current.dateComponents([.year, .month, .day, .hour], from: try XCTUnwrap(d))
        XCTAssertEqual([k.year, k.month, k.day, k.hour], [2026, 11, 20, 12])
        XCTAssertNil(EventAnalytics.SalesDay(day: "ni-datum").datum)
    }

    /// `entries_total` je lahko vecji od `tickets.checked_in` (mize, guest lista): ne zamenjata se, % se racuna iz `tickets`.
    func testVstopiVsiInVracila() throws {
        let a = try dekodiraj(#"{"entries_total":"41","tickets":{"sold":30,"checked_in":25,"not_arrived":5},"refunds":{"orders":0,"tickets":2,"cents":0}}"#)
        XCTAssertEqual(a.entriesTotal, 41)
        XCTAssertEqual(a.tickets?.checkedIn, 25)
        XCTAssertEqual(EventAnalytics.odstotek(25, od: 30), 83)
        XCTAssertEqual(a.refunds?.tickets, 2)
    }

    func testOdstotek() {
        XCTAssertEqual(EventAnalytics.odstotek(95, od: 120), 79)
        XCTAssertEqual(EventAnalytics.odstotek(120, od: 200), 60)
        XCTAssertNil(EventAnalytics.odstotek(5, od: 0))
        XCTAssertNil(EventAnalytics.odstotek(5, od: nil))
        XCTAssertEqual(EventAnalytics.odstotek(0, od: 10), 0)
    }
}
