import Foundation

// Poslovni racun: lasten klub. fetchMyBusinessClub je v APIClient+Events.swift.

extension APIClient {

    /// POST /clubs — lastnik (vloga business) ustvari svoj klub (ob prvi prijavi po odobritvi).
    /// Kljuci so camelCase, kot jih pot pricakuje (name, logoUrl, address, city, lat, lng, minAge, genres,
    /// isOrganizer — organizator brez lastnega prizorisca: naslov in mesto neobvezna).
    func createClub(token: String, fields: [String: Any]) async throws -> APIClub {
        let data = try await send(path: "clubs", method: "POST", token: token, json: fields)
        return try decode(APIClub.self, from: data)
    }

    /// PATCH /business/clubs/me. Posljemo samo podane kljuce (snake_case, kot jih backend pricakuje).
    /// Vrne posodobljen klub.
    func updateMyBusinessClub(token: String, fields: [String: Any]) async throws -> APIClub {
        let data = try await send(path: "business/clubs/me", method: "PATCH", token: token, json: fields)
        return try decode(APIClub.self, from: data)
    }

    /// PATCH /business/clubs/me samo s `is_organizer` (stikalo "I organize events without my own venue").
    /// Vrne posodobljen klub.
    func setMyClubOrganizer(token: String, isOrganizer: Bool) async throws -> APIClub {
        try await updateMyBusinessClub(token: token, fields: ["is_organizer": isOrganizer])
    }
}

// MARK: - Analiza dogodka (backend issue #444 D1-D3)

extension APIClient {
    /// GET /business/events/:id/analytics — samo agregati (owner, manager). Na starem backendu poti ni (404) in drugi vlogi dobijo 403:
    /// klicatelj napako obravnava kot »razdelka ni« (analiza je dodatek, seznam vstopnic ne sme zaradi nje odpovedati).
    /// 503 `analytics_timeout` (Retry-After 30) in `analytics_busy` (Retry-After 5) ne podreta zaslona: klicatelj kaze sporocilo in »Try again«.
    func fetchEventAnalytics(eventId: Int, token: String) async throws -> EventAnalytics {
        let data = try await send(path: "business/events/\(eventId)/analytics", method: "GET", token: token)
        return try decode(EventAnalytics.self, from: data)
    }
}

/// Odgovor GET /business/events/:id/analytics. Vsako polje ima privzeto vrednost (trdo pravilo 2); polje, ki ga backend ne more zanesljivo
/// izracunati, pusti ven in odjemalec skrije tisti del (zato so razdelki opcijski, ne ničle). Zneski v centih (I9).
struct EventAnalytics: Decodable, Equatable {
    struct Tickets: Decodable, Equatable {
        var sold = 0
        /// nil = kapaciteta ni dolocena.
        var capacity: Int?
        var checkedIn = 0
        var notArrived = 0

        enum CodingKeys: String, CodingKey {
            case sold, capacity
            case checkedIn = "checked_in"
            case notArrived = "not_arrived"
        }

        init(sold: Int = 0, capacity: Int? = nil, checkedIn: Int = 0, notArrived: Int = 0) {
            self.sold = sold; self.capacity = capacity; self.checkedIn = checkedIn; self.notArrived = notArrived
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sold = c.lenientInt(.sold)
            capacity = c.lenientIntOrNil(.capacity)
            checkedIn = c.lenientInt(.checkedIn)
            notArrived = c.lenientInt(.notArrived)
        }
    }

    /// Vracila (backend #445): `orders` = prava narocila z vrnjenim zneskom, `cents` = vsota vracil, `tickets` = razveljavljene NEUPORABLJENE
    /// vstopnice (zaslon `tickets` ne kaze). Blok je vedno prisoten (lahko same nicle).
    struct Refunds: Decodable, Equatable {
        var orders = 0
        var tickets = 0
        var cents = 0

        enum CodingKeys: String, CodingKey { case orders, tickets, cents }

        init(orders: Int = 0, tickets: Int = 0, cents: Int = 0) { self.orders = orders; self.tickets = tickets; self.cents = cents }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            orders = c.lenientInt(.orders)
            tickets = c.lenientInt(.tickets)
            cents = c.lenientInt(.cents)
        }
    }

    struct Revenue: Decodable, Equatable {
        var grossCents = 0
        var ticketsGrossCents = 0
        var tablesGrossCents = 0
        var refundedCents = 0
        var feeCents = 0
        var netCents = 0

        enum CodingKeys: String, CodingKey {
            case grossCents = "gross_cents"
            case ticketsGrossCents = "tickets_gross_cents"
            case tablesGrossCents = "tables_gross_cents"
            case refundedCents = "refunded_cents"
            case feeCents = "fee_cents"
            case netCents = "net_cents"
        }

        init(grossCents: Int = 0, ticketsGrossCents: Int = 0, tablesGrossCents: Int = 0, refundedCents: Int = 0, feeCents: Int = 0, netCents: Int = 0) {
            self.grossCents = grossCents; self.ticketsGrossCents = ticketsGrossCents; self.tablesGrossCents = tablesGrossCents
            self.refundedCents = refundedCents; self.feeCents = feeCents; self.netCents = netCents
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            grossCents = c.lenientInt(.grossCents)
            ticketsGrossCents = c.lenientInt(.ticketsGrossCents)
            tablesGrossCents = c.lenientInt(.tablesGrossCents)
            refundedCents = c.lenientInt(.refundedCents)
            feeCents = c.lenientInt(.feeCents)
            netCents = c.lenientInt(.netCents)
        }
    }

    struct Orders: Decodable, Equatable {
        var count = 0
        var buyers = 0
        var avgTicketsPerOrder = 0.0
        var guestCheckoutOrders = 0

        enum CodingKeys: String, CodingKey {
            case count, buyers
            case avgTicketsPerOrder = "avg_tickets_per_order"
            case guestCheckoutOrders = "guest_checkout_orders"
        }

        init(count: Int = 0, buyers: Int = 0, avgTicketsPerOrder: Double = 0, guestCheckoutOrders: Int = 0) {
            self.count = count; self.buyers = buyers; self.avgTicketsPerOrder = avgTicketsPerOrder; self.guestCheckoutOrders = guestCheckoutOrders
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            count = c.lenientInt(.count)
            buyers = c.lenientInt(.buyers)
            avgTicketsPerOrder = c.lenientDouble(.avgTicketsPerOrder)
            guestCheckoutOrders = c.lenientInt(.guestCheckoutOrders)
        }
    }

    /// Prodaja enega dne (`day` = »YYYY-MM-DD«).
    struct SalesDay: Decodable, Equatable, Identifiable {
        var day = ""
        var tickets = 0
        var grossCents = 0
        var id: String { day }

        enum CodingKeys: String, CodingKey {
            case day, tickets
            case grossCents = "gross_cents"
        }

        init(day: String = "", tickets: Int = 0, grossCents: Int = 0) {
            self.day = day; self.tickets = tickets; self.grossCents = grossCents
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            day = (try? c.decodeIfPresent(String.self, forKey: .day)) ?? ""
            tickets = c.lenientInt(.tickets)
            grossCents = c.lenientInt(.grossCents)
        }

        /// Poldne tega dne v pasu naprave (da se dan ne premakne ob pretvorbi pasu).
        var datum: Date? {
            let d = day.split(separator: "-").compactMap { Int($0) }
            guard d.count == 3 else { return nil }
            return Calendar.current.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: 12))
        }
    }

    /// Vstopi v eni 15-minutni reziji (`from` = zacetek, ISO 8601).
    struct EntrySlot: Decodable, Equatable, Identifiable {
        var from = ""
        var count = 0
        var id: String { from }

        enum CodingKeys: String, CodingKey { case from, count }

        init(from: String = "", count: Int = 0) { self.from = from; self.count = count }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            from = (try? c.decodeIfPresent(String.self, forKey: .from)) ?? ""
            count = c.lenientInt(.count)
        }

        var cas: Date? { SkenCas.razcleni(from) }
    }

    struct Entries: Decodable, Equatable {
        var slotMinutes = 15
        var slots: [EntrySlot] = []

        enum CodingKeys: String, CodingKey {
            case slots
            case slotMinutes = "slot_minutes"
        }

        init(slotMinutes: Int = 15, slots: [EntrySlot] = []) { self.slotMinutes = slotMinutes; self.slots = slots }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let m = c.lenientInt(.slotMinutes)
            slotMinutes = m > 0 ? m : 15
            slots = (try? c.decodeIfPresent([EntrySlot].self, forKey: .slots)) ?? []
        }
    }

    struct Peak: Decodable, Equatable {
        var from = ""
        var count = 0

        enum CodingKeys: String, CodingKey { case from, count }

        init(from: String = "", count: Int = 0) { self.from = from; self.count = count }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            from = (try? c.decodeIfPresent(String.self, forKey: .from)) ?? ""
            count = c.lenientInt(.count)
        }

        var cas: Date? { SkenCas.razcleni(from) }
    }

    struct StaffEntries: Decodable, Equatable, Identifiable {
        var username = ""
        var count = 0
        var id: String { username }

        enum CodingKeys: String, CodingKey { case username, count }

        init(username: String = "", count: Int = 0) { self.username = username; self.count = count }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            username = (try? c.decodeIfPresent(String.self, forKey: .username)) ?? ""
            count = c.lenientInt(.count)
        }
    }

    struct Vip: Decodable, Equatable {
        var tablesTotal = 0
        var bookedInApp = 0
        var reserved = 0
        var grossCents = 0

        enum CodingKeys: String, CodingKey {
            case reserved
            case tablesTotal = "tables_total"
            case bookedInApp = "booked_in_app"
            case grossCents = "gross_cents"
        }

        init(tablesTotal: Int = 0, bookedInApp: Int = 0, reserved: Int = 0, grossCents: Int = 0) {
            self.tablesTotal = tablesTotal; self.bookedInApp = bookedInApp; self.reserved = reserved; self.grossCents = grossCents
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tablesTotal = c.lenientInt(.tablesTotal)
            bookedInApp = c.lenientInt(.bookedInApp)
            reserved = c.lenientInt(.reserved)
            grossCents = c.lenientInt(.grossCents)
        }
    }

    struct GuestList: Decodable, Equatable {
        var tickets = 0
        var checkedIn = 0

        enum CodingKeys: String, CodingKey {
            case tickets
            case checkedIn = "checked_in"
        }

        init(tickets: Int = 0, checkedIn: Int = 0) { self.tickets = tickets; self.checkedIn = checkedIn }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tickets = c.lenientInt(.tickets)
            checkedIn = c.lenientInt(.checkedIn)
        }
    }

    struct Interest: Decodable, Equatable {
        var interested = 0
        var interestedBought = 0

        enum CodingKeys: String, CodingKey {
            case interested
            case interestedBought = "interested_bought"
        }

        init(interested: Int = 0, interestedBought: Int = 0) { self.interested = interested; self.interestedBought = interestedBought }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            interested = c.lenientInt(.interested)
            interestedBought = c.lenientInt(.interestedBought)
        }
    }

    /// Backend (#445) vrne samo `orders`; `discount_cents` ni v pogodbi, zato ga zaslon ne kaze (polje ostane za morebitno poznejso razsiritev).
    struct Promo: Decodable, Equatable {
        var orders = 0
        var discountCents = 0

        enum CodingKeys: String, CodingKey {
            case orders
            case discountCents = "discount_cents"
        }

        init(orders: Int = 0, discountCents: Int = 0) { self.orders = orders; self.discountCents = discountCents }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            orders = c.lenientInt(.orders)
            discountCents = c.lenientInt(.discountCents)
        }
    }

    var eventId = 0
    var generatedAt = ""
    /// Razdelki, ki jih backend lahko izpusti (ne more jih zanesljivo izracunati): nil = tistega dela ni.
    var tickets: Tickets?
    /// Vsi vstopi pravih narocil (tudi mize in guest lista); nil = polja ni (kartica »In« pade nazaj na `tickets.checkedIn`).
    var entriesTotal: Int?
    var refunds: Refunds?
    var revenue: Revenue?
    var orders: Orders?
    var salesByDay: [SalesDay] = []
    var entriesBySlot: Entries?
    var peakEntry: Peak?
    var entriesByStaff: [StaffEntries] = []
    var vip: Vip?
    var guestList: GuestList?
    var interest: Interest?
    var promo: Promo?

    enum CodingKeys: String, CodingKey {
        case tickets, revenue, orders, vip, interest, promo
        case refunds
        case eventId = "event_id"
        case generatedAt = "generated_at"
        case entriesTotal = "entries_total"
        case salesByDay = "sales_by_day"
        case entriesBySlot = "entries_by_slot"
        case peakEntry = "peak_entry"
        case entriesByStaff = "entries_by_staff"
        case guestList = "guest_list"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventId = c.lenientInt(.eventId)
        generatedAt = (try? c.decodeIfPresent(String.self, forKey: .generatedAt)) ?? ""
        tickets = (try? c.decodeIfPresent(Tickets.self, forKey: .tickets)) ?? nil
        entriesTotal = c.lenientIntOrNil(.entriesTotal)
        refunds = (try? c.decodeIfPresent(Refunds.self, forKey: .refunds)) ?? nil
        revenue = (try? c.decodeIfPresent(Revenue.self, forKey: .revenue)) ?? nil
        orders = (try? c.decodeIfPresent(Orders.self, forKey: .orders)) ?? nil
        salesByDay = (try? c.decodeIfPresent([SalesDay].self, forKey: .salesByDay)) ?? []
        entriesBySlot = (try? c.decodeIfPresent(Entries.self, forKey: .entriesBySlot)) ?? nil
        peakEntry = (try? c.decodeIfPresent(Peak.self, forKey: .peakEntry)) ?? nil
        entriesByStaff = (try? c.decodeIfPresent([StaffEntries].self, forKey: .entriesByStaff)) ?? []
        vip = (try? c.decodeIfPresent(Vip.self, forKey: .vip)) ?? nil
        guestList = (try? c.decodeIfPresent(GuestList.self, forKey: .guestList)) ?? nil
        interest = (try? c.decodeIfPresent(Interest.self, forKey: .interest)) ?? nil
        promo = (try? c.decodeIfPresent(Promo.self, forKey: .promo)) ?? nil
    }

    /// Delez v odstotkih (zaokrozen) ali nil, ce imenovalca ni ali je 0.
    static func odstotek(_ del: Int, od celota: Int?) -> Int? {
        guard let celota, celota > 0 else { return nil }
        return Int((Double(del) / Double(celota) * 100).rounded())
    }
}

/// Stevila iz backenda: celo stevilo, decimalno ali niz (pg BIGINT pride kot niz); manjkajoce ali neberljivo = 0.
private extension KeyedDecodingContainer {
    func lenientIntOrNil(_ key: Key) -> Int? {
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return Self.cel(v) }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int(s) ?? Double(s).flatMap { Self.cel($0) } }
        return nil
    }

    func lenientInt(_ key: Key) -> Int { lenientIntOrNil(key) ?? 0 }

    private static func cel(_ v: Double) -> Int? { v.isFinite && abs(v) < 1e15 ? Int(v) : nil }

    func lenientDouble(_ key: Key) -> Double {
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return v }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Double(s) ?? 0 }
        return 0
    }
}
