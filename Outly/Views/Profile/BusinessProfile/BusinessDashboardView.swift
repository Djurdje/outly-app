import SwiftUI
import Charts

/// Nadzorna plosca kluba, prenovljena 25. 9. 2026 (Martin): graf prodaje po Figmi/skici,
/// "Check activity" (kliki na profil/dogodke, sledilci, aktivnost ekipe na vratih) in
/// "Event performance". "Recent sales" je odstranjen (razlog: Martin, 25. 9.) — dekodiranje
/// recent_orders v BusinessSales ostane, ker ga backend se posilja in ne skodi.
@MainActor
struct BusinessDashboardView: View {
    var clubId: Int? = nil
    let clubName: String?
    /// Logo kluba za glavo (sredina zaslona). Privzeto prazen -> nadomestna ikona.
    var clubLogoUrl: String = ""
    /// Vloga klicatelja v tem klubu (owner / manager): odpre analizo dogodka in »Release« (EventTicketsView). Podaja klicatelj po klubu.
    var smeUrejati: Bool = false

    @EnvironmentObject private var session: SessionStore

    @State private var sales: BusinessSales?
    @State private var activity: BusinessActivity?
    @State private var isLoading = false
    @State private var isChartLoading = false
    @State private var errorText: String?
    @State private var range: SalesRange = .month

    /// Opozorilo, ko kupci ne morejo kupovati. Pri nepopolnih podatkih prodajalca (samo lastnik jih lahko izpolni, backend#94)
    /// kartica vodi v Club info, kjer je razdelek »Seller details«; sicer samo besedilo.
    @ViewBuilder
    private func prodajaNedosegljivaNapotek(_ razlog: RazlogNedosegljivosti) -> some View {
        let jeLastnik = session.me?.isClubOwner == true
        if razlog == .prodajalecNepopoln, jeLastnik {
            NavigationLink { ClubInfoView(clubId: clubId) } label: {
                NapotekKartica(besedilo: razlog.besedilo(jeLastnik: true))
            }
            .buttonStyle(.plain)
        } else {
            NapotekKartica(besedilo: razlog.besedilo(jeLastnik: jeLastnik))
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 26) {
                glava

                if let sales, sales.nacinPlacila.prodajaNedosegljiva {
                    prodajaNedosegljivaNapotek(sales.razlogNedosegljivosti)
                }

                if isLoading && sales == nil {
                    HStack { Spacer(); ProgressView().tint(.white); Spacer() }.padding(.vertical, 40)
                } else if let errorText {
                    VStack(spacing: 10) {
                        Text(errorText).foregroundColor(.red).font(.subheadline)
                        Button("Try again") { Task { await load() } }.foregroundColor(.outlyBlue)
                    }
                    .frame(maxWidth: .infinity)
                } else if let sales {
                    // Vrstni red (Martin, 26. 9.): stirje okvirji na vrhu, gumbi obdobja nad grafom, graf.
                    povzetek(sales)
                    periodPills
                    graf(sales)

                    if let activity {
                        checkActivity(activity)
                    }

                    dogodki(sales)
                }

                Spacer(minLength: 20)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
        .outlyOzadje()
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
        // Samostojna naloga: SwiftUI sicer prekine osvezitev ob spremembi stanja (glej HomeView).
        .refreshable { await Task { await load() }.value }
        .onAppear { Task { await load() } }
    }

    // MARK: - Glava: logo in ime kluba na sredini

    private var glava: some View {
        VStack(spacing: 12) {
            klubLogo
            if let clubName, !clubName.isEmpty {
                Text(clubName)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private var klubLogo: some View {
        Group {
            if !clubLogoUrl.isEmpty, let u = URL(string: clubLogoUrl) {
                OutlyAsyncImage(url: u) { img in
                    Color.clear.overlay(img.resizable().scaledToFill()).clipped()
                } placeholder: {
                    Rectangle().fill(Color.white.opacity(0.1))
                }
            } else {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.outlyBlue.opacity(0.2))
                    .overlay(Image(systemName: "building.2").font(.system(size: 28)).foregroundColor(.outlyBlue))
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 1) Graf prodaje (kartica, identicna skici Martina 25. 9. 2026)

    private var periodSumCents: Int {
        sales?.series.reduce(0) { $0 + $1.grossCents } ?? 0
    }

    private func graf(_ s: BusinessSales) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sales")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                if isChartLoading {
                    // Preklop obdobja: majhen indikator namesto vsote, dokler nov graf ne pride.
                    ProgressView().tint(.outlyBlue).scaleEffect(0.7)
                } else {
                    Text(Denar.evri(periodSumCents))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.outlyBlue)
                }
            }
            .padding(.bottom, 14)

            ZStack {
                if s.series.isEmpty || periodSumCents == 0 {
                    Text("No sales in this period")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.5))
                } else {
                    salesChart(s.series)
                        .animation(.snappy, value: s.series.map(\.grossCents))
                }
            }
            .frame(height: 200)
        }
        .padding(.vertical, 8)
        // Brez modre kartice (Martin, 26. 9.: "barva ni povsod, ampak od modre crte dol"): graf lezi
        // na crnem ozadju kot na sliki, modra je samo krivulja in preliv pod njo.
    }

    private func salesChart(_ series: [BusinessSales.SeriesPoint]) -> some View {
        let maxEuros = Double(series.map(\.grossCents).max() ?? 0) / 100.0
        let yValues = yAxisValues(maxEuros: maxEuros)
        let domainTop = yValues.last ?? 1

        return Chart(series) { p in
            let y = Double(p.grossCents) / 100.0

            // Preliv SAMO pod krivuljo: mocnejsi tik pod crto, izgine proti dnu (Martin, 26. 9., slika).
            AreaMark(x: .value("Date", p.date), y: .value("Gross", y))
                .interpolationMethod(.catmullRom)
                .foregroundStyle(
                    LinearGradient(
                        stops: [
                            .init(color: Color.outlyBlue.opacity(0.55), location: 0),
                            .init(color: Color.outlyBlue.opacity(0.18), location: 0.45),
                            .init(color: Color.outlyBlue.opacity(0.0), location: 1)
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )

            // Sij okoli krivulje (Chart nima .shadow na LineMark): dve sirsi, prosojni kopiji iste poti.
            LineMark(x: .value("Date", p.date), y: .value("Gross", y))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Color.outlyBlue.opacity(0.14))
            LineMark(x: .value("Date", p.date), y: .value("Gross", y))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Color.outlyBlue.opacity(0.35))

            LineMark(x: .value("Date", p.date), y: .value("Gross", y))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Color.outlyBlue)
        }
        .chartYScale(domain: 0...max(domainTop, 1))
        .chartXAxis {
            AxisMarks(values: xAxisDates(series)) { value in
                AxisValueLabel {
                    if let d = value.as(Date.self) {
                        Text(xAxisLabel(d))
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: yValues) { value in
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(v == 0 ? "0 €" : "\(Int(v)) €")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
            }
        }
    }

    /// Sest "lepih" vrednosti Y-osi (0, ~max/12, ~max/6, ~max/3, ~max/2, max), zaokrozenih
    /// na 10/50/100, kot na Martinovi skici (0 €, 300 €, 750 €, 1500 €, 3000 €, 7000 €).
    private func yAxisValues(maxEuros: Double) -> [Double] {
        guard maxEuros > 0 else { return [0] }
        let fractions: [Double] = [0, 1.0 / 12, 1.0 / 6, 1.0 / 3, 1.0 / 2, 1.0]
        var values = fractions.map { niceRoundUp(maxEuros * $0) }
        for i in 1..<values.count where values[i] <= values[i - 1] {
            values[i] = values[i - 1] + (values[i - 1] < 100 ? 10 : (values[i - 1] < 1000 ? 50 : 100))
        }
        return values
    }

    private func niceRoundUp(_ v: Double) -> Double {
        guard v > 0 else { return 0 }
        let step: Double = v < 100 ? 10 : (v < 1000 ? 50 : 100)
        return (v / step).rounded(.up) * step
    }

    /// Kateri datumi dobijo oznako na osi X, glede na izbrano obdobje.
    private func xAxisDates(_ series: [BusinessSales.SeriesPoint]) -> [Date] {
        switch range {
        case .year, .week:
            return series.map(\.date)
        case .month:
            return series.enumerated().compactMap { i, p in i % 5 == 0 ? p.date : nil }
        }
    }

    private func xAxisLabel(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Jezik.shared.locale
        switch range {
        case .year:
            f.dateFormat = "MMM"
            return f.string(from: d).lowercased()
        case .month:
            f.dateFormat = "d. M."
            return f.string(from: d)
        case .week:
            f.dateFormat = "EEE"
            return f.string(from: d).lowercased()
        }
    }

    // MARK: - 2) Gumbi obdobja

    private var periodPills: some View {
        HStack(spacing: 10) {
            ForEach(SalesRange.allCases, id: \.self) { r in
                periodPill(r)
            }
            Spacer()
        }
        .padding(.top, 2)
    }

    private func periodPill(_ r: SalesRange) -> some View {
        let izbran = r == range
        return Button {
            guard r != range else { return }
            range = r
            Task { await loadSales() }
        } label: {
            Text(r.label)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(izbran ? Color.outlyBlue : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(izbran ? Color.clear : Color.outlyBlue.opacity(0.7), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Povzetek (Martin, 25. 9. 2026: vrni te stevilke — odstranjen je bil samo "Recent sales")

    private func povzetek(_ s: BusinessSales) -> some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                summaryCard("Total revenue", Denar.evri(s.summary.grossCents), "gross, all events")
                summaryCard("Tickets sold", stevilka(s.summary.ticketsSold), "\(s.summary.orders) orders · \(s.summary.buyers) buyers")
                summaryCard("Outly fee", Denar.evri(s.summary.feeCents), "\(Int(s.feePercent)) % of gross")
                summaryCard("Your payout", Denar.evri(s.summary.netCents), "after fee and refunds", modra: true)
            }
        }
    }

    /// Ista kartica kot "Check activity" (radij 16, bela podlaga ~5-6 %); "Your payout" je edina
    /// modra stevilka v tej mrezi (poudarek, kot je narocil Martin).
    private func summaryCard(_ naslov: LocalizedStringKey, _ vrednost: String, _ opis: LocalizedStringKey, modra: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(naslov)
                .font(.footnote)
                .foregroundColor(.white.opacity(0.65))
            Text(vrednost)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(modra ? .outlyBlue : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(opis)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.6))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .frame(minHeight: 78, alignment: .topLeading)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 3) Check activity

    private let leftColumnHeight: CGFloat = 224

    private func checkActivity(_ a: BusinessActivity) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Check activity")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.white)

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 10) {
                    statCard("Clicks on profile", a.clicksProfile, a.clicksProfile7d)
                    statCard("Clicks on events", a.clicksEvents, a.clicksEvents7d)
                    statCard("Followers", a.followersCount, a.followersNew7d)
                }
                .frame(maxWidth: .infinity)

                staffCard(a.staff)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func statCard(_ naslov: LocalizedStringKey, _ vrednost: Int, _ delta7d: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(naslov)
                .font(.footnote)
                .foregroundColor(.white.opacity(0.65))
            Text(stevilka(vrednost))
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("+\(stevilka(delta7d)) this week")
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .frame(height: (leftColumnHeight - 20) / 3)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func staffCard(_ staff: [BusinessActivity.StaffActivity]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Staff activity")
                .font(.footnote)
                .foregroundColor(.white.opacity(0.65))
                .padding(.horizontal, 12)
                .padding(.top, 12)

            if staff.isEmpty {
                Spacer()
                Text("No staff yet")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 10) {
                        ForEach(staff) { m in
                            NavigationLink {
                                StaffScansView(member: m)
                            } label: {
                                staffRow(m)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(height: leftColumnHeight, alignment: .top)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func staffRow(_ m: BusinessActivity.StaffActivity) -> some View {
        HStack(spacing: 8) {
            OutlyAvatarView(avatarUrlString: m.avatarUrl, size: 28)
            Text(m.username)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
            Spacer()
            Text(stevilka(m.scans))
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.outlyBlue)
        }
    }

    private func stevilka(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Jezik.shared.locale
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    // MARK: - 4) Event performance (drsljiv seznam, max ~4 vrstice vidne)

    private let eventListHeight: CGFloat = 340

    private func dogodki(_ s: BusinessSales) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Event performance")
                    .font(.title3.bold())
                    .foregroundColor(.white)
                Spacer()
                NavigationLink {
                    BusinessEventsView(clubId: clubId, clubName: clubName)
                } label: {
                    Text("View all")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
            }

            if s.events.isEmpty {
                Text("No events yet. Add one under Events.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.6))
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 10) {
                        ForEach(s.events) { e in
                            NavigationLink {
                                EventTicketsView(event: e, smeUrejati: smeUrejati)
                            } label: {
                                vrsticaDogodka(e)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: eventListHeight)
            }
        }
    }

    private func vrsticaDogodka(_ e: BusinessSales.EventSales) -> some View {
        HStack(spacing: 12) {
            if !e.posterSmallUrl.isEmpty, let url = URL(string: e.posterSmallUrl) {
                PlakatDogodkaSlika(url: url, mirenPlaceholder: true)
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.outlyBlue.opacity(0.25))
                    .frame(width: 54, height: 54)
                    .overlay(Image(systemName: "calendar").foregroundColor(.outlyBlue))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(e.title)
                    .font(.headline).foregroundColor(.white).lineLimit(1)
                Text(datum(e.startDate) + (e.status != "published" ? " · \(eventStatusLabel(e.status))" : ""))
                    .font(.caption).foregroundColor(.white.opacity(0.55))
                HStack(spacing: 8) {
                    if let cap = e.capacity {
                        Text("\(e.ticketsSold)/\(cap) sold")
                    } else {
                        Text("\(e.ticketsSold) sold")
                    }
                    Text("·")
                    Text("\(e.checkedIn) in")
                    if e.interestedCount > 0 {
                        Text("·")
                        Label("\(e.interestedCount) interested", systemImage: "hand.thumbsup")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(Denar.evri(e.grossCents))
                    .font(.headline).foregroundColor(.outlyBlue)
                if let cap = e.capacity, cap > 0 {
                    ProgressView(value: Double(min(e.soldCount, cap)), total: Double(cap))
                        .tint(.outlyBlue)
                        .frame(width: 70)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Napis statusa dogodka za prikaz (vrednost "published"/"draft"/"cancelled" ostane za API).
    private func eventStatusLabel(_ status: String) -> String {
        switch status {
        case "cancelled": return String(localized: "cancelled")
        case "draft": return String(localized: "draft")
        default: return status
        }
    }

    private func datum(_ d: Date?) -> String {
        guard let d else { return "" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Nalaganje

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            sales = try await APIClient.shared.fetchBusinessSales(token: session.token, range: range.apiValue)
            errorText = nil
        } catch {
            errorText = error.userMessage
            return
        }
        // Ce streznik (se) nima /business/activity (star backend), zaslon vseeno pokaze
        // graf in dogodke — samo "Check activity" izgine namesto da podre cel zaslon.
        activity = try? await APIClient.shared.fetchBusinessActivity(token: session.token)
    }

    /// Ob preklopu obdobja osvezimo samo graf (aktivnost in dogodki ostanejo).
    private func loadSales() async {
        isChartLoading = true
        defer { isChartLoading = false }
        do {
            sales = try await APIClient.shared.fetchBusinessSales(token: session.token, range: range.apiValue)
        } catch {
            errorText = error.userMessage
        }
    }
}

/// Obdobje grafa prodaje (GET /business/sales?range=). Vrstni red je isti kot na Martinovi
/// skici: By year, By month, By week — privzeto By month (najbolj uporabno za lastnika).
enum SalesRange: String, CaseIterable {
    case year, month, week

    var apiValue: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .year: return "By year"
        case .month: return "By month"
        case .week: return "By week"
        }
    }
}

/// Vrata: seznam vstopnic dogodka in "Check in" (POST /business/tickets/scan).
/// Kamera za branje QR pride pozneje; tu je isti klic, sprozen z gumbom, da se tok
/// vstopa vidi od konca do konca.
///
/// Seznam po pogodbi #277 N1 (backend ARCHITECTURE »Seznam vstopnic dogodka za vrata«): strani po 200 (`?limit=200`), stevci iz
/// `counts` (vse vstopnice dogodka, ne samo nalozene), iskanje `q` na strezniku (koda, serijska, ime; lastnik in manager tudi
/// e-naslov), »Load more« po `has_more` / `next_offset`. 503 `search_timeout` = seznam je zaseden, poskusi znova.
@MainActor
struct EventTicketsView: View {
    let event: BusinessSales.EventSales
    /// Vloga klicatelja v TEM klubu (owner / manager): analiza, »Mark as reserved« za Release. Podaja klicatelj po klubu (kot
    /// RezervacijeDogodkaView), ne globalni `session.me.canManageClub`, ki pri vec klubih ne pove vloge v tem klubu.
    var smeUrejati: Bool = false

    /// Zavihek pod naslovom (backend issue #444 D3v2): analiza (privzeto) ali vrata (vse, kar je bilo doslej).
    enum Zavihek: Hashable { case analiza, vrata }
    @State private var zavihek: Zavihek = .analiza
    /// Fokus iskalnega polja (zavihek »Door check-in«): ob preklopu na »Analysis« se sprosti (tipkovnica ne ostane odprta nad analizo).
    @FocusState private var iskanjeFokus: Bool

    @EnvironmentObject private var session: SessionStore

    /// Vrstice, stevci, zadetki in odmik za »Load more« (VrataSeznam: velja za iskanje, za katero je bil nalozen).
    @State private var seznam = VrataSeznam()
    private var tickets: [APITicket] { seznam.vrstice }
    private var stevci: SeznamVstopnicDogodka.Stevci? { seznam.stevci }
    /// Iskanje (ime, koda, serijska; strezniku gre kot `q`). Seznam se po kratkem premoru nalozi znova.
    @State private var iskanje = ""
    @State private var nalagamVec = false
    /// Kaj ponovi »Try again«: pri napaki »Load more« isto stran, po napaki osvezitve (po »Check in«) osvezitev nalozenih vrstic
    /// (mesto na seznamu ostane), sicer prvo stran. Dejanski klic doloci `VrataSeznam.ponovitev` (iskanje se je lahko vmes spremenilo).
    @State private var ponovitev: VrataPonovitev = .prvaStran
    /// Osvezitev seznama po »Check in« in po »Try again« za osvezitev (v ozadju: vrata ne cakajo nanjo); novejsa nadomesti starejso.
    @State private var osvezitevPoVpisu: Task<Void, Never>?
    /// Stevec nalaganj: odgovor starejsega nalaganja (iskanje, osvezitev, »Try again«) ne prepise novejsega stanja.
    @State private var nalaganja = VrataNalaganje()
    /// Zaslon je na ekranu: vpis, ki se konca po odhodu z zaslona, ne zacne nove osvezitve.
    @State private var vidno = false
    /// Visina vrstice s kodo/napako vstopnice: ista za oba, da se seznam ob napaki nikoli ne premakne (raste z velikostjo pisave).
    @ScaledMetric(relativeTo: .caption) private var visinaVrsticeBesedila: CGFloat = 16
    /// Prvo nalaganje zaslona gre brez premora (premor je samo med tipkanjem).
    @State private var nalozeno = false
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var zadnjiRezultat: ScanResult?
    /// Opozorilo v pasu (oranzno) namesto rezultata: `already_used` po vpisu z negotovim izidom (glej `jeOpozoriloPoNepotrjenem`).
    @State private var pasOpozorilo: String?
    @State private var delujoc: Int?
    /// VIP rezervacije (backend 025). nil = se ni naloženo ali star streznik brez poti -> razdelka ni.
    @State private var vip: BusinessEventVip?
    /// Miza za potrditev "Release", napaka zadnjega dejanja. (Dodajanje rezervacije po telefonu je pod Reservations, #444 C2.)
    @State private var sprostiMizo: VipBusinessTable?
    @State private var delujocaMiza: Int?
    @State private var vipNapaka: String?
    /// Analiza dogodka (#444 D3v2): zadnji uspesno prebrani podatki (ob napaki po uspehu ostanejo), nalaganje in napaka.
    @State private var analiza: EventAnalytics?
    @State private var analizaNalaga = false
    @State private var analizaNapaka: AnalizaNapaka?
    /// »Try again« je po 503 (zasedeno, timeout) za nekaj sekund onemogocen (Retry-After 5 / 30 s).
    @State private var analizaPonovi = true

    enum AnalizaNapaka: Equatable {
        /// 404 / 403: dogodka ali pravice ni (ali starejsi streznik poti nima).
        case nedostopna
        /// 503 `analytics_busy` / `analytics_timeout`: poskusi znova cez `cakaj` sekund.
        case zasedeno(cakaj: Double)
        case druga(String)
    }

    /// Rezervacijo po telefonu sme dodati/sprostiti samo lastnik in manager; vratar vidi, spreminjati ne more.
    private var smeUrejatiRezervacije: Bool { smeUrejati }

    private var iskanjeAktivno: Bool { !APIClient.ocistiIskanjeVstopnic(iskanje).isEmpty }

    /// Naslov in preklop »Analysis« | »Door check-in« (v obeh zavihkih na istem mestu).
    private var glava: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(event.title)
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(.white)
                .padding(.top, 6)
            Picker("Section", selection: $zavihek) {
                Text("Analysis").tag(Zavihek.analiza)
                Text("Door check-in").tag(Zavihek.vrata)
            }
            .pickerStyle(.segmented)
        }
    }

    /// Zavihek »Door check-in«: vse, kar je bilo doslej (tri stevilke, VIP rezervacije, seznam z iskanjem), nespremenjeno.
    private var vrataZavihek: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                glava

                HStack(spacing: 14) {
                    stevilka(stevci.map { "\($0.sold)" } ?? "–", "sold")
                    stevilka(stevci.map { "\($0.checkedIn)" } ?? "–", "checked in")
                    stevilka(stevci.map { "\($0.expected)" } ?? "–", "expected")
                }

                if let opozorilo = pasOpozorilo {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(opozorilo)
                            .font(.subheadline)
                            .foregroundColor(.white)
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if let r = zadnjiRezultat {
                    HStack(spacing: 10) {
                        Image(systemName: r.result == "ok" ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundColor(r.result == "ok" ? .green : .red)
                        Text(r.message)
                            .font(.subheadline)
                            .foregroundColor(.white)
                        Spacer()
                    }
                    .padding(12)
                    .background((r.result == "ok" ? Color.green : Color.red).opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                vipRezervacije

                Text("Door check-in")
                    .font(.title3.bold())
                    .foregroundColor(.white)

                poljeIskanja

                if isLoading && tickets.isEmpty {
                    HStack { Spacer(); ProgressView().tint(.white); Spacer() }
                } else if tickets.isEmpty {
                    if errorText == nil {
                        Text(LocalizedStringKey(iskanjeAktivno ? "No tickets match your search." : "No tickets sold for this event yet."))
                            .font(.subheadline).foregroundColor(.white.opacity(0.6))
                    }
                } else {
                    VStack(spacing: 8) {
                        ForEach(tickets) { t in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: t.serialKratek.isEmpty ? t.publicRef : t.serialKratek)
                                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                        .foregroundColor(.white)
                                    // Napaka vpisa NA vrstici (vratar jo vidi, kjer koli je seznam): ista vrstica besedila in ista pisava
                                    // kot koda, zato se visina vrstice ne spremeni.
                                    Group {
                                        if let napaka = napakaZaPrikaz(t) {
                                            vrsticaNapake(napaka)
                                        } else {
                                            Text(t.publicRef)
                                                .font(.caption).foregroundColor(.white.opacity(0.5))
                                        }
                                    }
                                    .frame(height: visinaVrsticeBesedila, alignment: .leading)
                                    if t.isVip {
                                        HStack(spacing: 6) {
                                            VipZnacka(kompakten: true)
                                            if let l = t.tableLabel, !l.isEmpty {
                                                Text(verbatim: VipOznaka.miza(l))
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(.vipZlata)
                                            }
                                        }
                                    }
                                }
                                Spacer()
                                if delujoc == t.id {
                                    // Vpis v teku: VEDNO vrtavka, pred vsakim »IN« (osvezitev med POST-om ne sme pokazati zelenega »IN«).
                                    ProgressView().tint(.white)
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                        .background(Color.outlyBlue)
                                        .clipShape(Capsule())
                                } else if seznam.napakaVrstice(t)?.jeVpisanaMedNapako == true {
                                    // Vpisana med napako (morda jo je vpisal drug vratar): ORANZEN gumb, opozorilo gre stran samo z njim,
                                    // ne z nehotenim dotikom vrstice. Gumb ne poslje POST-a.
                                    Button {
                                        seznam.potrdiPregled(t.id)
                                    } label: {
                                        Text("Checked guest")
                                            .font(.caption.weight(.bold))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Color.orange)
                                    .clipShape(Capsule())
                                } else if seznam.jeVpisana(t) {
                                    // Zelen »IN« samo za vstopnico brez napake na tej vrstici (po strezniku used ali ok iz POST-a te naprave).
                                    Text("IN")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.green)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(Color.green.opacity(0.15))
                                        .clipShape(Capsule())
                                } else if t.paymentDisputed && t.status == "valid" {
                                    // Spor pri banki: polje `payment_disputed` na tej poti doda locen backend PR (#233); na starem backendu je
                                    // vedno false in gumb ostane, rocni vpis pa zavrne streznik (409 payment_disputed, sporocilo v checkIn).
                                    Text("PAYMENT DISPUTED")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.red)
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(Color.red.opacity(0.15))
                                        .clipShape(Capsule())
                                } else {
                                    Button {
                                        Task { await checkIn(t) }
                                    } label: {
                                        if delujoc == t.id {
                                            ProgressView().tint(.white)
                                        } else {
                                            Text("Check in")
                                                .font(.caption.weight(.bold))
                                        }
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(napakaZaPrikaz(t).map(barvaNapake) ?? Color.outlyBlue)
                                    .clipShape(Capsule())
                                    .disabled(delujoc != nil)
                                }
                            }
                            .padding(12)
                            .background(napakaZaPrikaz(t).map { barvaNapake($0).opacity(0.14) } ?? Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .onTapGesture {
                                // Izpad povezave: dotik kjer koli na vrstici ponovi vpis. Vpisana med napako in zavrnitev streznika: nic
                                // (opozorilo gre stran samo z gumbom »Checked guest«).
                                guard delujoc == nil, let n = seznam.napakaVrstice(t) else { return }
                                if VrataSeznam.dotik(n) == .ponoviVpis { Task { await checkIn(t) } }
                            }
                        }

                        if iskanjeAktivno {
                            Text("\(seznam.zadetkov) results")
                                .font(.caption).foregroundColor(.white.opacity(0.5))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if seznam.odmikNaprej(iskanje: iskanje) != nil {
                            Button {
                                Task { await naloziVec() }
                            } label: {
                                HStack(spacing: 8) {
                                    if nalagamVec { ProgressView().tint(.white) }
                                    Text("Load more")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.white)
                            .disabled(nalagamVec || isLoading)
                        }
                    }
                }

                // Napaka in »Try again« POD seznamom: ob vpisu se pojavita/izgineta brez premika vrstic pod prstom vratarja.
                if let errorText {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorText).foregroundColor(.red).font(.subheadline)
                        Button("Try again") { Task { await poskusiZnova() } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .disabled(isLoading)
                    }
                }

                Text("The QR on each ticket is signed by the server; scanning it twice is refused. Use Scan tickets in your profile for the camera scanner.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 20)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
    }

    /// Zavihek »Analysis«: skelet med nalaganjem, ob napaki sporocilo + »Try again« (prejsnji podatki ostanejo), 404/403 sporocilo.
    private var analizaZavihek: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                glava
                analizaVsebina
                Spacer(minLength: 20)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
    }

    @ViewBuilder
    private var analizaVsebina: some View {
        if analizaNapaka == .nedostopna || !smeUrejati {
            Text("Analysis is not available for this event.")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.6))
        } else {
            if let napaka = analizaNapaka {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: sporociloAnalize(napaka))
                        .font(.subheadline)
                        .foregroundColor(.red)
                    Button("Try again") { Task { await naloziAnalizo() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .disabled(analizaNalaga || !analizaPonovi)
                }
            }
            if let analiza {
                EventAnalysisSection(analiza: analiza)
            } else if analizaNapaka == nil {
                analizaSkelet
            }
        }
    }

    /// Mirujoc skelet (brez animacije): kljucne stevilke in graf.
    private var analizaSkelet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Event analysis")
                .font(.title3.bold())
                .foregroundColor(.white)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 78)
                }
            }
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .frame(height: 190)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Loading"))
    }

    private func sporociloAnalize(_ n: AnalizaNapaka) -> String {
        switch n {
        case .nedostopna: return String(localized: "Analysis is not available for this event.")
        case .zasedeno: return String(localized: "The analysis is busy. Try again in a few seconds.")
        case .druga(let s): return s
        }
    }

    var body: some View {
        ZStack {
            // Oba zavihka sta v hierarhiji, da se pomik in stanje drugega ne spremenita ob preklopu.
            analizaZavihek
                .opacity(zavihek == .analiza ? 1 : 0)
                .allowsHitTesting(zavihek == .analiza)
                .accessibilityHidden(zavihek != .analiza)
            vrataZavihek
                .opacity(zavihek == .vrata ? 1 : 0)
                .allowsHitTesting(zavihek == .vrata)
                .accessibilityHidden(zavihek != .vrata)
        }
        .outlyOzadje()
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
        .onChange(of: zavihek) { _, novi in
            if novi == .analiza { iskanjeFokus = false }
        }
        .onAppear { vidno = true }
        // Analiza (samo owner, manager): enkrat ob prikazu, ne ob vsakem iskanju po seznamu. Tiho: 404 (star backend), 403 in omrezne
        // napake pomenijo »razdelka ni«; seznam vstopnic zaradi tega ne sme odpovedati. Backend jo predpomni ~60 s.
        .task { await naloziAnalizo() }
        .onDisappear {
            vidno = false
            osvezitevPoVpisu?.cancel()
        }
        // Ob vsakem prikazu in ob spremembi iskanja (s kratkim premorom med tipkanjem; prvo nalaganje takoj).
        .task(id: iskanje) {
            if nalozeno {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            nalozeno = true
            await load()
        }
        // presenting: akcija dobi svojo kopijo mize - ne zanasa se na @State, ki ga SwiftUI ob zaprtju lahko pobrise prej.
        .confirmationDialog(
            "Release this reservation?",
            isPresented: Binding(get: { sprostiMizo != nil }, set: { if !$0 { sprostiMizo = nil } }),
            titleVisibility: .visible,
            presenting: sprostiMizo
        ) { m in
            Button("Release", role: .destructive) {
                Task { await sprosti(m) }
            }
            Button("Cancel", role: .cancel) { sprostiMizo = nil }
        } message: { m in
            Text(verbatim: "\(VipOznaka.miza(m.label)) · \(m.hold?.guestName ?? "")")
        }
    }

    private func stevilka(_ v: String, _ n: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.system(size: 22, weight: .bold)).foregroundColor(.white)
            Text(n).font(.caption).foregroundColor(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - VIP rezervacije (tloris in cene se urejajo na outly.si/app; rezervacijo po telefonu klub doda pod Reservations, #444 C)

    @ViewBuilder
    private var vipRezervacije: some View {
        if let vip {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.vipZlata)
                    Text("VIP reservations")
                        .font(.title3.bold())
                        .foregroundColor(.white)
                }
                if let vipNapaka {
                    Text(vipNapaka)
                        .font(.system(size: 13))
                        .foregroundColor(.red)
                }
                if !vip.rezervirane.isEmpty {
                    // Rezervacije so resnica tudi, ce je VIP medtem izklopljen ali tloris odstranjen.
                    VStack(spacing: 8) {
                        ForEach(vip.rezervirane) { m in
                            if m.booking != nil {
                                vrsticaRezervacije(m)
                            } else {
                                vrsticaTelefon(m)
                            }
                        }
                    }
                } else if !vip.isSetUp {
                    Text("Set up VIP tables at outly.si/app")
                        .font(.subheadline).foregroundColor(.white.opacity(0.6))
                } else {
                    Text("No reservations yet")
                        .font(.subheadline).foregroundColor(.white.opacity(0.6))
                }
            }
        }
    }

    /// Miza, ki jo je klub rezerviral po telefonu: ime gosta, opomba, "Release" (lastnik, manager).
    @ViewBuilder
    private func vrsticaTelefon(_ m: VipBusinessTable) -> some View {
        if let h = m.hold {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: h.jeIzAplikacije ? "banknote" : "phone.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.vipZlata)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: VipOznaka.miza(m.label))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                    // Rezervacija v aplikaciji (backend 23. 10. 2026): gost placa z gotovino na VIP vratih.
                    Text(LocalizedStringKey(h.jeIzAplikacije ? "Reserved in the app, pays at the door" : "Reserved by phone"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.vipZlata)
                    Text(verbatim: h.guestName + (h.prikazanoUporabniskoIme.map { " (\($0))" } ?? ""))
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.75))
                    if !h.packageName.isEmpty {
                        Text(verbatim: h.packageName)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    if let opomba = h.prikazanaOpomba {
                        Text(verbatim: opomba)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.55))
                    }
                }
                Spacer(minLength: 8)
                if smeUrejatiRezervacije {
                    Button {
                        vipNapaka = nil
                        sprostiMizo = m
                    } label: {
                        if delujocaMiza == m.id {
                            ProgressView().tint(.white)
                        } else {
                            Text("Release")
                                .font(.caption.weight(.bold))
                        }
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Capsule())
                    .disabled(delujocaMiza != nil)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.vipZlata.opacity(0.35), lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private func vrsticaRezervacije(_ m: VipBusinessTable) -> some View {
        if let b = m.booking {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: VipOznaka.miza(m.label))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                    Text(verbatim: b.buyerUsername)
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.75))
                    if !b.packageName.isEmpty {
                        Text(verbatim: b.packageName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.vipZlata)
                    }
                    if !b.packageDescription.isEmpty {
                        Text(verbatim: b.packageDescription)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.55))
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: "\(b.checkedIn)/\(b.guests)")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(b.guests > 0 && b.checkedIn >= b.guests ? .green : .white)
                    Text("Checked in")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.vipZlata.opacity(0.35), lineWidth: 1)
            )
        }
    }

    /// Iskalno polje (`q` na strezniku). Brez samodejnega popravljanja: kode in serijske so tocne.
    private var poljeIskanja: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.5))
            TextField("Search by name, code or serial", text: $iskanje)
                .focused($iskanjeFokus)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .submitLabel(.search)
                .foregroundColor(.white)
            if !iskanje.isEmpty {
                Button { iskanje = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.45))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Prva stran za trenutno iskanje, stevci in VIP. `obdrziNalozene` (po »Check in»): vse ze nalozene vrstice v kosih po najvec 1000
    /// (VrataSeznam.kosiOsvezitve), da vratar ne izgubi mesta na seznamu.
    private func load(obdrziNalozene: Bool = false) async {
        let moje = nalaganja.zacni()
        isLoading = true
        // Preklicano ali nadomescena nalaganja ne sprosti `isLoading`, ce tece novejse.
        defer { if nalaganja.jeZadnje(moje) { isLoading = false } }
        let q = iskanje
        do {
            if obdrziNalozene {
                var strani: [SeznamVstopnicDogodka] = []
                for kos in VrataSeznam.kosiOsvezitve(nalozenih: seznam.vrstice.count) {
                    let stran = try await APIClient.shared.fetchEventTicketsStran(token: session.token, eventId: event.id,
                                                                                  offset: kos.offset, q: q, limit: kos.limit)
                    strani.append(stran)
                    if !stran.hasMore { break }
                }
                // Preklicana osvezitev (nov vpis ali zapusceno okno) ne prepise novejsega stanja.
                guard !Task.isCancelled, nalaganja.jeZadnje(moje), q == iskanje else { return }
                seznam.zamenjajKose(strani, iskanje: q)
                opozoriNaVpisaneMedNapako()
            } else {
                let stran = try await APIClient.shared.fetchEventTicketsStran(token: session.token, eventId: event.id, q: q)
                // Medtem spremenjeno iskanje: odgovor je za star niz, nov klic je ze na poti.
                guard nalaganja.jeZadnje(moje), q == iskanje else { return }
                seznam.zamenjaj(stran, iskanje: q)
                opozoriNaVpisaneMedNapako()
            }
            errorText = nil
            ponovitev = .prvaStran
        } catch let napaka where VrataSeznam.jePreklic(napaka) {
            return
        } catch {
            // Napaka starejsega nalaganja ne prepise novejsega stanja.
            guard nalaganja.jeZadnje(moje) else { return }
            // 503 search_timeout: »The ticket list is busy. Try again in a few seconds.« (APIErrorMessages) + Try again.
            errorText = error.userMessage
            // Padla osvezitev po vpisu: »Try again« osvezi nalozene vrstice, ne nalozi spet od zacetka (vratar ne izgubi mesta).
            ponovitev = obdrziNalozene ? .osvezitev : .prvaStran
        }
        guard nalaganja.jeZadnje(moje) else { return }
        await naloziVip()
    }

    /// Naslednja stran (`next_offset`) za iskanje, za katero je seznam nalozen; med premorom tipkanja gumba ni (odmikNaprej nil).
    private func naloziVec() async {
        guard let odmik = seznam.odmikNaprej(iskanje: iskanje), !nalagamVec else { return }
        nalagamVec = true
        defer { nalagamVec = false }
        let q = iskanje
        do {
            let stran = try await APIClient.shared.fetchEventTicketsStran(token: session.token, eventId: event.id, offset: odmik, q: q)
            // pripni zavrne stran, ce je medtem drugo iskanje ali drug odmik.
            if seznam.pripni(stran, iskanje: iskanje, odmik: odmik) {
                opozoriNaVpisaneMedNapako()
                errorText = nil
                ponovitev = .prvaStran
            }
        } catch {
            errorText = error.userMessage
            ponovitev = .naslednjaStran
        }
    }

    /// »Try again«: ponovi tisto, kar je padlo. Ce seznam ne velja vec za trenutno iskanje (tipkanje med napako), nalozi prvo stran
    /// (nikoli mrtev gumb).
    private func poskusiZnova() async {
        switch seznam.ponovitev(ponovitev, iskanje: iskanje) {
        case .naslednjaStran: await naloziVec()
        case .osvezitev:
            // Isti preklicni Task kot po vpisu: nov vpis ali odhod z zaslona ga preklice.
            osvezitevPoVpisu?.cancel()
            osvezitevPoVpisu = Task { await load(obdrziNalozene: true) }
        case .prvaStran: await load()
        }
    }

    /// Tiho: starejsi streznik poti nima (404) in VIP je dodatek - seznam vstopnic ne sme zaradi tega odpovedati.
    private func naloziVip() async {
        do {
            vip = try await APIClient.shared.fetchBusinessEventVip(eventId: event.id, token: session.token)
        } catch {
            // Preklic (nova osvezitev po vpisu) ni napaka: razdelek VIP nad seznamom ne sme izginiti, sicer vrstice skocijo pod prstom.
            vip = VrataSeznam.vipPoNapaki(error, prejsnji: vip)
        }
    }

    private func naloziAnalizo() async {
        guard smeUrejati, !analizaNalaga else { return }
        analizaNalaga = true
        defer { analizaNalaga = false }
        do {
            analiza = try await APIClient.shared.fetchEventAnalytics(eventId: event.id, token: session.token)
            analizaNapaka = nil
        } catch {
            // Preklic ni napaka (ostane, kar je ze nalozeno).
            if error is CancellationError || VrataSeznam.jePreklic(error) { return }
            let napaka = Self.razvrstiNapakoAnalize(error)
            analizaNapaka = napaka
            switch napaka {
            case .nedostopna:
                analiza = nil   // 404 / 403: dogodka ni ali pravice ni vec
            case .zasedeno(let cakaj):
                analizaPonovi = false
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(cakaj))
                    analizaPonovi = true
                }
            case .druga:
                break
            }
        }
    }

    /// Napaka klica analize: 404 / 403 = ni na voljo; 503 `analytics_busy` (5 s) in `analytics_timeout` (30 s) = zasedeno (Retry-After
    /// iz `send()` ni dostopen, zato iz kode v telesu); vse drugo sporocilo.
    nonisolated static func razvrstiNapakoAnalize(_ napaka: Error) -> AnalizaNapaka {
        if let a = napaka as? APIError, case let .requestFailed(koda, telo) = a {
            if koda == 404 || koda == 403 { return .nedostopna }
            if koda == 503 { return .zasedeno(cakaj: telo.contains("analytics_busy") ? 5 : 30) }
        }
        return .druga(napaka.userMessage)
    }

    private func sprosti(_ m: VipBusinessTable) async {
        sprostiMizo = nil
        delujocaMiza = m.id
        defer { delujocaMiza = nil }
        do {
            vip = try await APIClient.shared.releaseVipTableHold(eventId: event.id, tableId: m.id, token: session.token)
            vipNapaka = nil
        } catch {
            vipNapaka = error.userMessage
            await naloziVip()
        }
    }

    /// Barva napake na vrstici: oranzna = vpis je morda uspel (ni potrjeno), rdeca = ni uspel ali ga je streznik zavrnil.
    /// Napaka za prikaz na vrstici: med vpisom v teku vrstica ni obarvana (vrtavka), prejsnja napaka ostane v stanju do izida.
    private func napakaZaPrikaz(_ t: APITicket) -> VrataVrsticaNapaka? {
        delujoc == t.id ? nil : seznam.napakaVrstice(t)
    }

    private func barvaNapake(_ n: VrataVrsticaNapaka) -> Color {
        switch n {
        case .nepotrjeno, .vpisanaMedNapako: return .orange
        case .neuspelo, .zavrnjeno: return .red
        }
    }

    /// Osvezitev je vstopnico z napako vrnila kot `used` (morda jo je vpisal drug vratar ali kamera): vrstica je oranzna, napravo enkrat
    /// opozori haptika .warning.
    private func opozoriNaVpisaneMedNapako() {
        if !seznam.prevzemiNovaOpozorila().isEmpty { haptika(.warning) }
    }

    /// Vrstica besedila z napako NA vrstici vstopnice (ena vrstica, ista pisava kot koda vstopnice).
    @ViewBuilder
    private func vrsticaNapake(_ n: VrataVrsticaNapaka) -> some View {
        Group {
            switch n {
            case .neuspelo:
                Label("Not checked in – tap to retry", systemImage: "exclamationmark.triangle.fill")
            case .nepotrjeno:
                Label("Not confirmed – tap to retry", systemImage: "questionmark.circle.fill")
            case .zavrnjeno(let sporocilo):
                Label { Text(verbatim: sporocilo) } icon: { Image(systemName: "xmark.octagon.fill") }
            case .vpisanaMedNapako(let usedAt):
                if let ura = VrataSeznam.uraVpisa(usedAt) {
                    Label("Checked in at \(ura) – check the guest", systemImage: "exclamationmark.triangle.fill")
                } else {
                    Label("Checked in – check the guest", systemImage: "exclamationmark.triangle.fill")
                }
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(barvaNapake(n))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    /// Besedilo opozorila v pasu: kratka koda vstopnice (kot na vrstici), da je jasno, za katero gre, in ura vpisa iz `used_at` v
    /// casovnem pasu naprave (ce je znana).
    private func opozorilo(_ r: ScanResult, _ t: APITicket) -> String {
        let koda = t.serialKratek.isEmpty ? t.publicRef : t.serialKratek
        let sporocilo: String
        if let ura = VrataSeznam.uraVpisa(r.usedAt) {
            sporocilo = String(localized: "Already checked in at \(ura) – was this your earlier attempt? Check the guest.")
        } else {
            sporocilo = String(localized: "Already checked in – was this your earlier attempt? Check the guest.")
        }
        return koda + " · " + sporocilo
    }

    /// Haptika samo, ko je zaslon na ekranu (vpis, ki se konca po odhodu z zaslona, naprave ne trese).
    private func haptika(_ vrsta: UINotificationFeedbackGenerator.FeedbackType) {
        guard vidno else { return }
        UINotificationFeedbackGenerator().notificationOccurred(vrsta)
    }

    /// Rocni vpis. Vrata ne cakajo na osvezitev seznama: `delujoc` se sprosti takoj po odgovoru strezniga, vrstica takoj pokaze »IN«
    /// (`seznam.oznaciVpisano`), osvezitev (stevci, vse nalozene vrstice) tece v ozadju in jo novejsi vpis nadomesti.
    /// Kratek rok (10 s): vrata ne cakajo 30 s. Izid, ki ni »IN«, ostane NA vrstici (`napakeVpisa`), ne samo v pasu na vrhu.
    /// Pravilo: zelen uspeh in haptika .success SAMO ob `result == "ok"` iz POST-a te naprave; noben prehod iz neuspeha v »IN« ni zelen
    /// ali brez opozorila.
    private func checkIn(_ t: APITicket) async {
        delujoc = t.id
        defer { delujoc = nil }
        // Kaj je padlo prej: po timeoutu je prvi vpis morda uspel, zato `already_used` pri ponovitvi dobi opozorilo z uro (ne uspeh).
        // Prejsnja napaka se NE brise, dokler izid ni znan; vpis je »v teku«, zato osvezitev med POST-om ne naredi tihega zelenega »IN«.
        let prejsnja = seznam.zacniVpis(t.id)
        defer { seznam.koncajVpis(t.id) }
        do {
            let rezultat = try await APIClient.shared.scanTicket(token: session.token, qr: t.qr, timeout: 10)
            zadnjiRezultat = rezultat
            if rezultat.result == "ok" {
                pasOpozorilo = nil
                haptika(.success)
                seznam.oznaciVpisano(t.id)
            } else if VrataSeznam.jeOpozoriloPoNepotrjenem(rezultat, prejsnja: prejsnja) {
                // `already_used` po timeoutu NI potrditev nasega vpisa (vmes je lahko vstopnico vpisal kdo drug): vrstica je »IN« v
                // oranzni, pas je opozorilo z uro in kodo, haptika .warning; vratar preveri gosta.
                pasOpozorilo = opozorilo(rezultat, t)
                haptika(.warning)
                seznam.oznaciVpisanoMedNapako(t.id, usedAt: rezultat.usedAt)
            } else {
                // Vsak drug izid (tudi navaden `already_used`) je zavrnitev NA vrstici; po osvezitvi, ki vrne `used`, postane oranzna.
                pasOpozorilo = nil
                haptika(.error)
                if let zavrnitev = VrataSeznam.zavrnitev(rezultat) { seznam.oznaciNapakoVpisa(t.id, zavrnitev) }
            }
            osvezitevPoVpisu?.cancel()
            // Vratar je medtem zapustil zaslon: osvezitve ne zacnemo (oznaka »IN« ostane, ko se vrne, nalozi seznam .task).
            if vidno { osvezitevPoVpisu = Task { await load(obdrziNalozene: true) } }
        } catch {
            // Napaka vpisa je NA vrstici te vstopnice (ne pod seznamom: tam je vratar ne vidi), z opozorilno haptiko. Preklic
            // (zapustitev zaslona) ni napaka omrezja, a je negotov izid (POST je morda prisel do streznika): vrstica dobi
            // `.nepotrjeno`, da `used` iz poznejse osvezitve postane oranzno opozorilo, ne tihi zeleni »IN« (#116). Brez haptike in pasu.
            guard !VrataSeznam.jePreklic(error) else {
                seznam.oznaciNapakoVpisa(t.id, VrataSeznam.napakaIzIzjeme(error))
                return
            }
            pasOpozorilo = nil
            seznam.oznaciNapakoVpisa(t.id, VrataSeznam.napakaIzIzjeme(error))
            haptika(.error)
            // Strezniku vpis morda je prisel do konca: osvezitev seznama sama pokaze vstopnico, ki je `used`, kot ORANZNO vpisano med
            // napako (opozorilo, ne tihi »IN«), brez novega POST-a.
            osvezitevPoVpisu?.cancel()
            if vidno { osvezitevPoVpisu = Task { await load(obdrziNalozene: true) } }
        }
    }
}
