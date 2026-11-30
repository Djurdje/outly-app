import Foundation

// Kaj vratar vidi po skenu: barva, naslov, podnaslov, VIP vrstica. Cisto besedilo (brez SwiftUI), da ga testi preverijo.

struct SkenPrikaz: Equatable {
    var barva: SkenSodba.Barva
    /// Ze preveden naslov (velike crke).
    var naslov: String
    var podnaslov: String = ""
    /// "VIP · Table T1 · paket" ali nil.
    var vip: String? = nil
    /// "Guest list · @host" ali nil (backend 8. 10. 2026): vstopnica gostitelja ali povabljenega prijatelja.
    var guestList: String? = nil
    /// Pojasnilo pod naslovom (npr. "ni na seznamu"), ki ne sme zginiti.
    var opomba: String? = nil
    /// Rumeno: vratar sme gosta spustiti sam (sken gre v vrsto in ga streznik preveri naknadno).
    var ponudiVstop: Bool = false
    /// Surova koda, za gumb »Let in«.
    var qr: String? = nil
    /// Za pravila ponovnega pojava (SkenPrisotnost, backend issue #444 A v2): serial vstopnice, dogodek in ime imetnika, ce so znani.
    var serial: String? = nil
    var dogodekId: Int? = nil
    var imetnik: String? = nil
    /// Navadna kartica (odlocitev) ali obvestilo brez odlocitve (A v3): »SAME TICKET STILL IN FRAME« in »One ticket at a time« ne stejeta,
    /// nimata haptike in ne gresta v motor.
    enum Vrsta: Equatable { case navadna, vKadru, enaVstopnica }
    var vrsta: Vrsta = .navadna

    /// »Guest list · @host« (brez gostitelja samo »Guest list«); nil, ce vstopnica ni z guest liste.
    static func guestListOznaka(isGuestList: Bool, host: String?) -> String? {
        guard isGuestList else { return nil }
        if let host, !host.isEmpty { return String(localized: "Guest list · @\(host)") }
        return String(localized: "Guest list")
    }

    /// »N s ago« / »N min ago« (brez ure), ce je dogodek mlajsi od 10 min; sicer nil.
    static func staroPred(_ d: Date, zdaj: Date) -> String? {
        let razlika = zdaj.timeIntervalSince(d)
        guard razlika.isFinite, razlika >= 0, razlika < 600 else { return nil }
        let s = Int(razlika.rounded(.down))
        return s < 60 ? String(localized: "\(s) s ago") : String(localized: "\(s / 60) min ago")
    }

    private static func spojiStaro(_ osnova: String, _ kdaj: Date?, zdaj: Date) -> String {
        guard let kdaj, let staro = staroPred(kdaj, zdaj: zdaj) else { return osnova }
        // Brez pike pred » · «: »Already used at 21:03 · 3 s ago«.
        let brezPike = osnova.hasSuffix(".") ? String(osnova.dropLast()) : osnova
        return brezPike + " · " + staro
    }

    /// »HH:MM:SS« (ura s sekundami na karticah in v »Previous«; vratar opazi zamenjavo zelena -> zelena).
    static func casSekunde(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }

    /// Rdeca kartica: ista vstopnica se je vrnila v kader, potem ko je bila spuscena (zelena ali rocni »Let in«): lahko je posnetek zaslona.
    /// »Let in N s ago · HH:MM:SS · imetnik«.
    static func istaVstopnicaZnova(spusceno: Date, imetnik: String?, zdaj: Date) -> SkenPrikaz {
        let razlika = zdaj.timeIntervalSince(spusceno)
        let s = razlika.isFinite ? Int(min(max(razlika, 0), 86_400).rounded(.down)) : 0
        let pred = s < 60 ? String(localized: "Let in \(s) s ago") : String(localized: "Let in \(s / 60) min ago")
        var deli = [pred, casSekunde(spusceno)]
        if let imetnik, !imetnik.isEmpty { deli.append(imetnik) }
        return SkenPrikaz(barva: .rdece, naslov: String(localized: "SAME TICKET AGAIN"), podnaslov: deli.joined(separator: " · "))
    }

    /// RUMENA kartica (obvestilo, ne odlocitev): zelena je potekla, koda istega gosta pa je se v kadru (npr. zamenjava telefona brez vrzeli).
    /// Ne steje, brez haptike, brez motorja; izgine, ko je koda odsotna.
    static func istaVstopnicaSeVKadru(spusceno: Date, imetnik: String?, zdaj: Date) -> SkenPrikaz {
        var p = istaVstopnicaZnova(spusceno: spusceno, imetnik: imetnik, zdaj: zdaj)
        p.barva = .rumeno
        p.naslov = String(localized: "SAME TICKET STILL IN FRAME")
        p.vrsta = .vKadru
        return p
    }

    /// RUMENA kartica na mestu rezultata, dokler je v kadru vec kod, ki jih ne moremo odlociti naenkrat.
    static func enaVstopnicaNaenkrat() -> SkenPrikaz {
        SkenPrikaz(barva: .rumeno, naslov: String(localized: "One ticket at a time"),
                   podnaslov: String(localized: "Show one QR code at a time."), vrsta: .enaVstopnica)
    }

    /// Vrstica pri stevcih po zeleni odlocitvi (brez besede sodbe, brez velikih crk): »Last let in: imetnik · VIP/miza · HH:MM:SS (N s ago)«.
    static func zadnjiLetIn(imetnik: String?, vip: String?, guestList: String? = nil, ob: Date, zdaj: Date) -> String {
        var deli: [String] = []
        if let imetnik, !imetnik.isEmpty { deli.append(imetnik) }
        if let vip, !vip.isEmpty { deli.append(vip) }
        if let guestList, !guestList.isEmpty { deli.append(guestList) }
        deli.append(casSekunde(ob))
        let osnova = deli.joined(separator: " · ")
        if let staro = staroPred(ob, zdaj: zdaj) { return String(localized: "Last let in: \(osnova) (\(staro))") }
        return String(localized: "Last let in: \(osnova)")
    }

    /// Kartica, ki v 6 s sledi rdeci, ima vrstico »Previous scan: REFUSED (razlog) N s ago«; po 6 s nil.
    static func prejsnjiSken(razlog naslov: String, ob: Date, zdaj: Date) -> String? {
        guard zdaj.timeIntervalSince(ob) < trajanjeRdeceInRumeno, let staro = staroPred(ob, zdaj: zdaj) else { return nil }
        return String(localized: "Previous scan: REFUSED (\(naslov)) \(staro)")
    }

    /// Rdeca kartica: ista koda dvakrat v istem okvirju (zaslon na zaslonu).
    static func istaVstopnicaDvakrat() -> SkenPrikaz {
        SkenPrikaz(barva: .rdece, naslov: String(localized: "SAME TICKET TWICE"),
                   podnaslov: String(localized: "The same ticket is shown twice."))
    }

    /// Ista rdeca kartica ob vrnitvi kode (ne steje znova): podnaslovu se doda »Shown again«.
    func pokazanoZnova() -> SkenPrikaz {
        var p = self
        let dodatek = String(localized: "Shown again")
        p.podnaslov = podnaslov.isEmpty ? dodatek : podnaslov + " · " + dodatek
        return p
    }

    /// Za zvok/haptiko.
    var uspesen: Bool { barva == .zeleno }

    /// Casi kartice (gumba »Next« ni vec, backend issue #444 A v3). nil = ostane, dokler vratar ne odloci: rumeno z »Let in« je njegova
    /// odlocitev (A4: »Let in« ali »Skip«). Zeleno je STROGO kratka: najpozneje 2,5 s po odlocitvi (tudi z VIP ali guest list), prej ob prvi
    /// vrzeli kode (SkenPrisotnost.karticaPotekla); njene podatke ima potem vrstica »Last let in« pri stevcih. Rdece: NAJMANJ 6 s in dokler je
    /// koda prisotna. Obvestili (`vrsta` != navadna) potekata po prisotnosti kode oziroma namiga.
    static let trajanjeZeleno: TimeInterval = 2.5
    static let trajanjeRdeceInRumeno: TimeInterval = 6

    var trajanjeKartice: TimeInterval? {
        if ponudiVstop { return nil }
        if vrsta != .navadna { return Self.trajanjeRdeceInRumeno }
        switch barva {
        case .zeleno: return Self.trajanjeZeleno
        case .rdece, .rumeno: return Self.trajanjeRdeceInRumeno
        }
    }

    static func cas(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    /// Cas prenosa seznama: samo ura, ce je danes, sicer datum in ura (M11).
    static func casPrenosa(_ d: Date, zdaj: Date = Date(), koledar: Calendar = .current) -> String {
        if koledar.isDate(d, inSameDayAs: zdaj) { return cas(d) }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    /// Iz lokalne odlocitve.
    static func iz(_ s: SkenSodba, qr: String, zdaj: Date = Date()) -> SkenPrikaz {
        let ime = s.vstopnica?.holderUsername ?? ""
        var vip: String? = nil
        if let v = s.vstopnica, v.isVip {
            vip = VipOznaka.vrstica(tableLabel: v.tableLabel, packageName: v.packageName)
        }
        let gl = s.vstopnica.flatMap { guestListOznaka(isGuestList: $0.isGuestList, host: $0.guestListHostUsername) }
        var p = brezOznak(s, qr: qr, ime: ime, vip: vip, gl: gl, zdaj: zdaj)
        p.serial = s.serial
        p.dogodekId = s.dogodekId
        p.imetnik = ime.isEmpty ? nil : ime
        return p
    }

    private static func brezOznak(_ s: SkenSodba, qr: String, ime: String, vip: String?, gl: String?, zdaj: Date) -> SkenPrikaz {
        switch s.razlog {
        case .veljavna:
            return SkenPrikaz(barva: .zeleno, naslov: String(localized: "WELCOME IN"), podnaslov: ime, vip: vip, guestList: gl)
        case .veljavnaNiNaSeznamu:
            return SkenPrikaz(barva: .zeleno, naslov: String(localized: "WELCOME IN"),
                              opomba: String(localized: "Not on the list: bought after the last download. The server checks it when you are back online."))
        case .zeUporabljenaLokalno:
            let t = s.kdaj.map { cas($0) } ?? ""
            let osnova = t.isEmpty ? String(localized: "Scanned on this phone.") : String(localized: "Scanned on this phone at \(t).")
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "ALREADY SCANNED"),
                              podnaslov: spojiStaro(osnova, s.kdaj, zdaj: zdaj), vip: vip, guestList: gl)
        case .zeUporabljena:
            let t = s.kdaj.map { cas($0) } ?? ""
            let osnova = t.isEmpty ? String(localized: "This ticket was already used.") : String(localized: "Already used at \(t).")
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "ALREADY SCANNED"),
                              podnaslov: spojiStaro(osnova, s.kdaj, zdaj: zdaj), vip: vip, guestList: gl)
        case .prenesena:
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "TICKET TRANSFERRED"),
                              podnaslov: String(localized: "This code is no longer valid: the ticket was sent to someone else."))
        case .vrnjena:
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "REFUNDED"),
                              podnaslov: String(localized: "This ticket was refunded."))
        case .preklicana:
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "CANCELLED"),
                              podnaslov: String(localized: "This ticket was cancelled."))
        case .neplacana:
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "NOT PAID"),
                              podnaslov: String(localized: "The order for this ticket is not paid."))
        case .placiloVSporu:
            return placiloVSporu(vip: vip, guestList: gl)
        case .napacenDogodek:
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "WRONG EVENT"),
                              podnaslov: String(localized: "This ticket is for a different event."))
        case .nijeZaDanes:
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "NOT TODAY'S EVENT"),
                              podnaslov: String(localized: "This ticket is not for today's event."))
        case .neveljavna:
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "INVALID CODE"),
                              podnaslov: String(localized: "This is not a valid Outly ticket."))
        case .staraKoda:
            return SkenPrikaz(barva: .rumeno, naslov: String(localized: "OLD CODE"),
                              podnaslov: String(localized: "This ticket has an old code. It can only be checked with a connection."),
                              ponudiVstop: true, qr: qr)
        case .manjkaPodatkov:
            return SkenPrikaz(barva: .rumeno, naslov: String(localized: "NO DATA YET"),
                              podnaslov: String(localized: "The scanner key is not downloaded yet. This ticket can only be checked with a connection."))
        case .kljucNeujema:
            return SkenPrikaz(barva: .rumeno, naslov: String(localized: "KEY OUTDATED"),
                              podnaslov: String(localized: "The scanner key is out of date. Connect to the internet to update it."))
        }
    }

    /// Iz odgovora POST /business/tickets/scan (spletni sken: stara koda ali ni podatkov, a je povezava).
    static func iz(_ r: ScanResult) -> SkenPrikaz {
        var vip: String? = nil
        if let t = r.ticket, t.isVip {
            vip = VipOznaka.vrstica(tableLabel: t.tableLabel, packageName: t.packageName)
        }
        let gl = r.ticket.flatMap { guestListOznaka(isGuestList: $0.isGuestList, host: $0.guestListHostUsername) }
        if r.result == "ok" {
            return SkenPrikaz(barva: .zeleno, naslov: String(localized: "WELCOME IN"), podnaslov: r.message, vip: vip, guestList: gl)
        }
        if r.result == "event_cancelled" { return odpovedanDogodek(vip: vip, guestList: gl) }
        // Namenoma NE uporabimo `r.message`: strezniku besedilo (angleski stavek, enak za vse odjemalce) zavrzemo in pokazemo
        // svoj prevedeni prikaz, da vratar jasno vidi, kaj storiti (gosta napotiti k vodji kluba).
        if r.result == "payment_disputed" { return placiloVSporu(vip: vip, guestList: gl) }
        let naslov: String
        switch r.result {
        case "already_used": naslov = String(localized: "ALREADY SCANNED")
        case "wrong_club": naslov = String(localized: "WRONG CLUB")
        case "unknown": naslov = String(localized: "UNKNOWN TICKET")
        case "unpaid": naslov = String(localized: "NOT PAID")
        case "not_today": naslov = String(localized: "NOT TODAY'S EVENT")
        default: naslov = String(localized: "REFUSED")
        }
        return SkenPrikaz(barva: .rdece, naslov: naslov, podnaslov: r.message, vip: vip, guestList: gl)
    }

    /// Dokoncen odgovor streznika na sken, ki je bil na telefonu zelen (K2: z povezavo odloci streznik).
    /// `sodba` je lokalna sodba (za VIP in ime imetnika pri `ok`).
    static func iz(streznik rezultat: String, usedAt: String?, sodba: SkenSodba) -> SkenPrikaz {
        if rezultat == "ok" { return iz(sodba, qr: "") }
        let t = SkenCas.razcleni(usedAt).map { cas($0) } ?? ""
        switch rezultat {
        case "already_used":
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "ALREADY SCANNED"),
                              podnaslov: t.isEmpty ? String(localized: "This ticket was already used.") : String(localized: "Already used at \(t)."))
        case "transferred": return iz(SkenSodba(razlog: .prenesena, serial: sodba.serial), qr: "")
        case "refunded": return iz(SkenSodba(razlog: .vrnjena, serial: sodba.serial), qr: "")
        case "void": return iz(SkenSodba(razlog: .preklicana, serial: sodba.serial), qr: "")
        case "unpaid": return iz(SkenSodba(razlog: .neplacana, serial: sodba.serial), qr: "")
        // Streznik (okno -12 h ... +6 h, backend #170): dogodek ni danes. Isti prikaz kot lokalni razlog.
        case "not_today": return iz(SkenSodba(razlog: .nijeZaDanes, serial: sodba.serial), qr: "")
        case "event_cancelled": return odpovedanDogodek(vip: nil)
        case "payment_disputed": return placiloVSporu(vip: nil)
        case "wrong_club":
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "WRONG CLUB"), podnaslov: String(localized: "This ticket is for another club."))
        case "unknown":
            return SkenPrikaz(barva: .rdece, naslov: String(localized: "UNKNOWN TICKET"), podnaslov: String(localized: "The server does not know this ticket."))
        default:
            return iz(SkenSodba(razlog: .neveljavna, serial: sodba.serial), qr: "")
        }
    }

    /// Dogodek je odpovedan (backend od 5. 10. 2026, I21): vstopnica ostane placana, a na vratih ne velja vec.
    /// Telefon brez povezave odpovedi ne pozna (seznam nima statusa dogodka), zato pride samo od streznika.
    static func odpovedanDogodek(vip: String?, guestList: String? = nil) -> SkenPrikaz {
        SkenPrikaz(barva: .rdece, naslov: String(localized: "EVENT CANCELLED"),
                   podnaslov: String(localized: "This event was cancelled."), vip: vip, guestList: guestList)
    }

    /// Placilo vstopnice je v sporu pri banki (backend 13. 10. 2026, #232): vstopnica ne velja, gosta napoti k vodji kluba.
    /// Rdece (nikoli rumeno, brez gumba »Let in«): vratar tega gosta ne sme spustiti sam.
    static func placiloVSporu(vip: String?, guestList: String? = nil) -> SkenPrikaz {
        SkenPrikaz(barva: .rdece, naslov: String(localized: "PAYMENT DISPUTED"),
                   podnaslov: String(localized: "Ticket not valid. Send the guest to the club manager."), vip: vip, guestList: guestList)
    }

    /// Streznik je povedal, da uporabnik ni vec v ekipi kluba (404 »Club not found.« / 403 »Forbidden.«).
    static func brezDostopa() -> SkenPrikaz {
        SkenPrikaz(barva: .rdece, naslov: String(localized: "NO ACCESS"),
                   podnaslov: String(localized: "You are no longer on this club's team. Nobody is let in from this phone."))
    }

    /// Vratar je gosta spustil sam (stara koda brez povezave).
    static func spusceniRocno() -> SkenPrikaz {
        SkenPrikaz(barva: .zeleno, naslov: String(localized: "LET IN"),
                   opomba: String(localized: "Not checked yet. The server checks this ticket when you are back online."))
    }

    /// Zakaj streznik sken, ki je bil na telefonu zelen, ni potrdil.
    static func razlogKonflikta(_ result: String) -> String {
        switch result {
        case "already_used": return String(localized: "Already used: the server had this ticket scanned first.")
        case "transferred": return String(localized: "The ticket was transferred to someone else.")
        case "wrong_club": return String(localized: "The ticket is for another club.")
        case "unknown": return String(localized: "The server does not know this ticket.")
        case "unpaid": return String(localized: "The order is not paid.")
        case "refunded": return String(localized: "The ticket was refunded.")
        case "void": return String(localized: "The ticket was cancelled.")
        case "event_cancelled": return String(localized: "This event was cancelled.")
        case "not_today": return String(localized: "This ticket is not for today's event.")
        case "payment_disputed": return String(localized: "The payment is disputed: this guest was let in, but the ticket is not valid.")
        case "invalid": return String(localized: "The server rejected the code.")
        default: return String(localized: "The server did not confirm this entry.")
        }
    }
}
