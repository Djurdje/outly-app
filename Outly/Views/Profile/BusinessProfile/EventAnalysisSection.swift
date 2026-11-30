import SwiftUI
import Charts

/// »Event analysis« na vrhu zaslona dogodka (Dashboard > Event performance > dogodek; backend issue #444 D3). Samo agregati iz
/// GET /business/events/:id/analytics (lastnik, manager). Prazni deli se skrijejo; ce backend dela ne vrne, ga ni.
/// Slog kot Dashboard: crn zaslon, kartice bela 6 %, modra samo na grafu prodaje (kot v Dashboardu), vstopi zeleno.
/// Pisave so fiksne kot v okolici (EventTicketsView.stevilka in VIP vrstice), da ob vecji pisavi ne raste samo ta razdelek.
struct EventAnalysisSection: View {
    let analiza: EventAnalytics

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Event analysis")
                .font(.title3.bold())
                .foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)

            kljucneStevilke

            if let g = grafProdaje { g }
            if let g = grafVstopov { g }

            vrstice
            vipOdsek
            ekipa
        }
    }

    // MARK: Stiri kljucne stevilke

    private struct Stevilka: Identifiable {
        let id: String
        let oznaka: LocalizedStringKey
        let vrednost: String
        let podnapis: String?
    }

    private var stevilke: [Stevilka] {
        var s: [Stevilka] = []
        if let t = analiza.tickets {
            let vrednost = t.capacity.map { "\(t.sold)/\($0)" } ?? "\(t.sold)"
            let zasedenost = EventAnalytics.odstotek(t.sold, od: t.capacity).map { "\($0) %" }
            s.append(Stevilka(id: "sold", oznaka: "Sold", vrednost: vrednost, podnapis: zasedenost))
        }
        // »In« = VSI vstopi pravih narocil (tudi mize in guest lista); brez polja `entries_total` samo vstopnice (checked_in). Podvrstica:
        // imetniki vstopnic, ki so prisli (% iz `tickets`, NE iz vsote slotov, ki zajema tudi mize in guest listo).
        if analiza.entriesTotal != nil || analiza.tickets != nil {
            let vstopi = analiza.entriesTotal ?? analiza.tickets?.checkedIn ?? 0
            var podnapis: String?
            if let t = analiza.tickets {
                podnapis = String(localized: "Ticket holders: \(t.checkedIn) of \(t.sold)")
                if let p = EventAnalytics.odstotek(t.checkedIn, od: t.sold) { podnapis = (podnapis ?? "") + " · \(p) %" }
            }
            s.append(Stevilka(id: "in", oznaka: "In", vrednost: "\(vstopi)", podnapis: podnapis))
        }
        if let r = analiza.revenue {
            s.append(Stevilka(id: "gross", oznaka: "Gross", vrednost: Denar.evri(r.grossCents), podnapis: nil))
            s.append(Stevilka(id: "net", oznaka: "Net", vrednost: Denar.evri(r.netCents), podnapis: nil))
        }
        return s
    }

    @ViewBuilder
    private var kljucneStevilke: some View {
        let s = stevilke
        if !s.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(s) { x in
                    VStack(spacing: 2) {
                        Text(verbatim: x.vrednost)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text(x.oznaka)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.55))
                        // Prazna vrstica ohrani enako visino kartic (stevilke brez podnapisa).
                        Text(verbatim: x.podnapis ?? " ")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.55))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Grafi

    private func naslovGrafa(_ k: LocalizedStringKey) -> some View {
        Text(k)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.white.opacity(0.7))
    }

    /// Prodaja po dnevih (dnevi z 0 so v seriji); skrito, ce ni nobene prodaje.
    private var grafProdaje: AnyView? {
        let dnevi = analiza.salesByDay.compactMap { d in d.datum.map { (datum: $0, evri: Double(d.grossCents) / 100.0) } }
        guard !dnevi.isEmpty, dnevi.contains(where: { $0.evri > 0 }) else { return nil }
        let vrh = max(dnevi.map(\.evri).max() ?? 1, 1)
        return AnyView(
            VStack(alignment: .leading, spacing: 8) {
                naslovGrafa("Sales by day")
                Chart {
                    ForEach(Array(dnevi.enumerated()), id: \.offset) { _, d in
                        BarMark(x: .value("Day", d.datum, unit: .day), y: .value("Gross", d.evri))
                            .foregroundStyle(Color.outlyBlue)
                    }
                }
                .chartYScale(domain: 0...(vrh * 1.1))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let d = value.as(Date.self) {
                                Text(verbatim: Self.oznakaDneva(d))
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(verbatim: v == 0 ? "0 €" : "\(Int(v)) €")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .frame(height: 150)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
    }

    /// Vstopi po 15 minut z oznako vrhunca; skrito, ce vstopov ni.
    private var grafVstopov: AnyView? {
        guard let e = analiza.entriesBySlot else { return nil }
        let reze = e.slots.compactMap { r in r.cas.map { (cas: $0, stevilo: r.count) } }
        guard !reze.isEmpty, reze.contains(where: { $0.stevilo > 0 }) else { return nil }
        let vrh = max(reze.map(\.stevilo).max() ?? 1, 1)
        let vrhCas = analiza.peakEntry?.cas
        // Sirina stolpca: do 10 pt, ob veliko rezah ožje (ni prekrivanja).
        let sirina = CGFloat(max(2, min(10, 260 / reze.count)))
        return AnyView(
            VStack(alignment: .leading, spacing: 8) {
                naslovGrafa("Entries by time")
                Chart {
                    ForEach(Array(reze.enumerated()), id: \.offset) { _, r in
                        let jeVrh = vrhCas == r.cas
                        BarMark(x: .value("Time", r.cas), y: .value("Entries", r.stevilo), width: .fixed(sirina))
                            .foregroundStyle(jeVrh ? Color.green : Color.white.opacity(0.55))
                            .annotation(position: .top, spacing: 2) {
                                if jeVrh {
                                    Text(verbatim: "\(r.stevilo)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(.green)
                                }
                            }
                    }
                }
                .chartYScale(domain: 0...Int((Double(vrh) * 1.3).rounded(.up)))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let d = value.as(Date.self) {
                                Text(verbatim: Self.oznakaUre(d))
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisValueLabel {
                            if let v = value.as(Int.self) {
                                Text(verbatim: "\(v)")
                                    .font(.system(size: 11))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .frame(height: 150)

                if let p = analiza.peakEntry, let cas = p.cas {
                    HStack {
                        Text("Peak entry")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.75))
                        Spacer(minLength: 8)
                        Text(verbatim: "\(Self.oznakaUre(cas)) · \(p.count)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
    }

    private static func oznakaDneva(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Jezik.shared.locale
        f.dateFormat = "d. M."
        return f.string(from: d)
    }

    private static func oznakaUre(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Jezik.shared.locale
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    // MARK: Vrstice (narocila, vracila, promo, »I'm in«, guest lista)

    private struct Vrstica: Identifiable {
        let id: String
        let oznaka: LocalizedStringKey
        let vrednost: String
    }

    private var podrobnosti: [Vrstica] {
        var v: [Vrstica] = []
        if let t = analiza.tickets, t.sold > 0 {
            v.append(Vrstica(id: "notArrived", oznaka: "Not arrived", vrednost: "\(t.notArrived)"))
        }
        if let o = analiza.orders, o.count > 0 {
            v.append(Vrstica(id: "orders", oznaka: "Orders", vrednost: "\(o.count)"))
            v.append(Vrstica(id: "buyers", oznaka: "Buyers", vrednost: "\(o.buyers)"))
            v.append(Vrstica(id: "avg", oznaka: "Avg. tickets per order", vrednost: Self.decimalka(o.avgTicketsPerOrder)))
            if o.guestCheckoutOrders > 0 {
                v.append(Vrstica(id: "guest", oznaka: "Guest checkout orders", vrednost: "\(o.guestCheckoutOrders)"))
            }
        }
        // Vracila: samo ce je kaj vrnjeno (`refunds.tickets` se ne kaze).
        if let f = analiza.refunds, f.orders > 0 || f.cents > 0 {
            v.append(Vrstica(id: "refunds", oznaka: "Refunded orders", vrednost: "\(f.orders) · \(Denar.evri(f.cents))"))
        }
        if let r = analiza.revenue, r.feeCents > 0 {
            v.append(Vrstica(id: "fees", oznaka: "Fees", vrednost: Denar.evri(r.feeCents)))
        }
        if let p = analiza.promo, p.orders > 0 {
            v.append(Vrstica(id: "promoOrders", oznaka: "Promo code orders", vrednost: "\(p.orders)"))
        }
        if let g = analiza.guestList, g.tickets > 0 {
            v.append(Vrstica(id: "guestList", oznaka: "Guest list", vrednost: "\(g.checkedIn)/\(g.tickets)"))
        }
        if let i = analiza.interest, i.interested > 0 {
            v.append(Vrstica(id: "interested", oznaka: "I'm in", vrednost: "\(i.interested)"))
            v.append(Vrstica(id: "interestedBought", oznaka: "Bought after I'm in", vrednost: "\(i.interestedBought)"))
        }
        return v
    }

    private static func decimalka(_ x: Double) -> String {
        let f = NumberFormatter()
        f.locale = Jezik.shared.locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = 1
        f.maximumFractionDigits = 1
        return f.string(from: NSNumber(value: x)) ?? String(format: "%.1f", x)
    }

    @ViewBuilder
    private var vrstice: some View {
        let v = podrobnosti
        if !v.isEmpty {
            kartica(v)
        }
    }

    private func kartica(_ v: [Vrstica]) -> some View {
        VStack(spacing: 10) {
            ForEach(v) { r in
                HStack(alignment: .firstTextBaseline) {
                    Text(r.oznaka)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.75))
                    Spacer(minLength: 8)
                    Text(verbatim: r.vrednost)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: VIP in ekipa

    @ViewBuilder
    private var vipOdsek: some View {
        if let v = analiza.vip, v.tablesTotal > 0 {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.vipZlata)
                        .accessibilityHidden(true)
                    naslovGrafa("VIP reservations")
                }
                kartica([
                    Vrstica(id: "vipTotal", oznaka: "Total tables", vrednost: "\(v.tablesTotal)"),
                    Vrstica(id: "vipApp", oznaka: "Booked in the app", vrednost: "\(v.bookedInApp)"),
                    Vrstica(id: "vipPhone", oznaka: "Reserved by phone", vrednost: "\(v.reserved)"),
                ] + (v.grossCents > 0 ? [Vrstica(id: "vipGross", oznaka: "VIP table sales", vrednost: Denar.evri(v.grossCents))] : []))
            }
        }
    }

    @ViewBuilder
    private var ekipa: some View {
        let e = analiza.entriesByStaff.filter { $0.count > 0 && !$0.username.isEmpty }
        if !e.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                naslovGrafa("Entries by team member")
                VStack(spacing: 10) {
                    ForEach(e) { m in
                        HStack {
                            Text(verbatim: m.username)
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.75))
                            Spacer(minLength: 8)
                            Text(verbatim: "\(m.count)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}
