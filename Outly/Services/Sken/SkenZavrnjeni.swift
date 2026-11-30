import Foundation

// Zavrnjene (rdece) odlocitve skenerja NA TEM TELEFONU (backend issue #444 B2-B4). Shranjene na disku po klubu (kot vrsta skenov),
// zato rdeca stevilka ne izgine ob zaprtju skenerja ali aplikacije. Nic se ne poslje na streznik.
//
// Zasebnost (B4): surove vsebine QR NE hranimo (tuj QR je lahko karkoli). Samo razlog (stabilna oznaka, ne preveden naslov),
// cas, id dogodka, serial (ce je vstopnica Outly) in ime imetnika iz seznama. Ob odjavi gre datoteka z ostalo shrambo skenerja
// (SkenDisk.pocistiVsePoOdjavi).

/// Ena zavrnjena odlocitev.
struct SkenZavrnjen: Codable, Equatable, Identifiable {
    let id: String
    let ob: Date
    /// Stabilna oznaka razloga (SkenRazlogZavrnitve), ne preveden naslov: jezik se lahko spremeni, zapis ostane.
    let razlog: String
    /// Dogodek, ki je v casu skena aktiven; nil = koda brez (aktivnega) dogodka (tuj QR, neveljaven podpis, brez dostopa, drug dan).
    let dogodekId: Int?
    /// Serial vstopnice Outly (male crke), ce je znan.
    let serial: String?
    let imetnik: String?
    /// Kdaj je bila vstopnica ze skenirana (samo ALREADY SCANNED, ce je znano).
    let kdaj: Date?

    init(id: String = UUID().uuidString.lowercased(), ob: Date, razlog: String, dogodekId: Int? = nil,
         serial: String? = nil, imetnik: String? = nil, kdaj: Date? = nil) {
        self.id = id
        self.ob = ob
        self.razlog = razlog
        self.dogodekId = dogodekId
        self.serial = serial
        self.imetnik = imetnik
        self.kdaj = kdaj
    }

    // Vsako polje s privzeto vrednostjo: pokvarjen ali starejsi zapis ne sme podreti branja ostalih.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString.lowercased()
        ob = (try? c.decodeIfPresent(Date.self, forKey: .ob)) ?? Date()
        razlog = (try? c.decodeIfPresent(String.self, forKey: .razlog)) ?? "refused"
        dogodekId = (try? c.decodeIfPresent(Int.self, forKey: .dogodekId)) ?? nil
        serial = (try? c.decodeIfPresent(String.self, forKey: .serial)) ?? nil
        imetnik = (try? c.decodeIfPresent(String.self, forKey: .imetnik)) ?? nil
        kdaj = (try? c.decodeIfPresent(Date.self, forKey: .kdaj)) ?? nil
    }

    /// Prvih 8 znakov serial-a z velikimi crkami (kot pri Konfliktih).
    var kratkaKoda: String? {
        guard let serial, !serial.isEmpty else { return nil }
        return String(serial.prefix(8)).uppercased()
    }
}

/// Razlogi zavrnitve: stabilne oznake in naslovi, ISTI kot na kartici rezultata (SkenPrikaz).
enum SkenRazlogZavrnitve {
    /// Oznake, ki jih pozna naslov(); vse drugo je »refused«.
    static let znani: Set<String> = [
        "already_used", "transferred", "refunded", "void", "unpaid", "payment_disputed", "wrong_event", "not_today",
        "invalid", "no_access", "wrong_club", "unknown", "event_cancelled", "refused", "same_again", "same_twice",
    ]

    /// Odgovor spletnega POST /business/tickets/scan (stara koda v1): ISTA preslikava kot SkenPrikaz.iz(_ r: ScanResult) - kartica za
    /// void / refunded / invalid / transferred pokaze »REFUSED«, zato tudi seznam (ne »CANCELLED« itd.), da je naslov enak.
    static func izSpletnega(_ rezultat: String) -> String {
        switch rezultat {
        case "already_used", "wrong_club", "unknown", "unpaid", "not_today", "event_cancelled", "payment_disputed": return rezultat
        default: return "refused"
        }
    }

    /// Lokalna rdeca sodba. Rumeni razlogi tu ne nastopajo (niso zavrnitev); ce kdaj, so »refused«.
    static func iz(_ r: SkenSodba.Razlog) -> String {
        switch r {
        case .zeUporabljenaLokalno, .zeUporabljena: return "already_used"
        case .prenesena: return "transferred"
        case .vrnjena: return "refunded"
        case .preklicana: return "void"
        case .neplacana: return "unpaid"
        case .placiloVSporu: return "payment_disputed"
        case .napacenDogodek: return "wrong_event"
        case .nijeZaDanes: return "not_today"
        case .neveljavna: return "invalid"
        case .veljavna, .veljavnaNiNaSeznamu, .staraKoda, .manjkaPodatkov, .kljucNeujema: return "refused"
        }
    }

    /// Rezultat streznika (scan-batch ali POST /scan). Neznan rezultat dobi `privzeto` (kot kartica: INVALID CODE oziroma REFUSED).
    static func izStreznika(_ rezultat: String, privzeto: String) -> String {
        znani.contains(rezultat) ? rezultat : privzeto
    }

    static func naslov(_ razlog: String) -> String {
        switch razlog {
        case "already_used": return String(localized: "ALREADY SCANNED")
        case "transferred": return String(localized: "TICKET TRANSFERRED")
        case "refunded": return String(localized: "REFUNDED")
        case "void": return String(localized: "CANCELLED")
        case "unpaid": return String(localized: "NOT PAID")
        case "payment_disputed": return String(localized: "PAYMENT DISPUTED")
        case "wrong_event": return String(localized: "WRONG EVENT")
        case "not_today": return String(localized: "NOT TODAY'S EVENT")
        case "invalid": return String(localized: "INVALID CODE")
        case "no_access": return String(localized: "NO ACCESS")
        case "wrong_club": return String(localized: "WRONG CLUB")
        case "unknown": return String(localized: "UNKNOWN TICKET")
        case "event_cancelled": return String(localized: "EVENT CANCELLED")
        case "same_again": return String(localized: "SAME TICKET AGAIN")
        case "same_twice": return String(localized: "SAME TICKET TWICE")
        default: return String(localized: "REFUSED")
        }
    }
}

/// Trajna shramba zavrnjenih skenov enega kluba (ena JSON datoteka; zavrnitev je malo, ne ena na sken).
@MainActor
final class SkenZavrnjeniShramba {
    /// Zapis ne ostane dlje (tudi ce dogodek ostane v oknu).
    nonisolated static let najdaljeSekunde: TimeInterval = 24 * 3600
    /// Zgornja meja na disku (najstarejsi gredo ven).
    nonisolated static let najvecZapisov = 500
    /// Koliko jih kaze list (najnovejsi zgoraj).
    nonisolated static let najvecVPrikazu = 200

    fileprivate let disk: SkenDisk
    fileprivate let ime: String
    /// Od najstarejsega do najnovejsega.
    private(set) var zapisi: [SkenZavrnjen] = []
    /// false: zadnji zapis na disk ni uspel (zapisi so samo v pomnilniku). Ne vpliva na napis »Scans could not be saved« (ta velja za
    /// vrsto skenov).
    private(set) var zapisUspel = true
    /// Zapis na disk tece LOCENO od odlocitve (pred prikazom rezultata ne caka na disk); novejse stanje nadomesti starejse (zadnji zmaga).
    private var zapisVTeku: Task<Void, Never>?
    private var zapisPotreben = false

    /// Ena shramba na klub in mapo v procesu (kot SkenVrsta.deljena): dve seji (skener in priprava v ozadju) si ne prepisujeta datoteke.
    private static var skupne: [String: SkenZavrnjeniShramba] = [:]

    static func deljena(disk: SkenDisk, klub: Int) -> SkenZavrnjeniShramba {
        let kljuc = disk.mapa.path + "#" + String(klub)
        if let s = skupne[kljuc] { return s }
        let nova = SkenZavrnjeniShramba(disk: disk, klub: klub)
        skupne[kljuc] = nova
        return nova
    }

    /// Odjava: pomnilnik in datoteke vseh klubov v mapi gredo stran (ime imetnika je podatek kluba).
    /// Vrne opravilo, ki pocaka na zapis v teku in sele nato (se enkrat) izbrise datoteke: zapis, ki je tekel ob brisanju mape, datoteke ne
    /// sme obuditi z imeni imetnikov.
    @discardableResult
    static func pocistiVse(disk: SkenDisk) -> Task<Void, Never> {
        let predpona = disk.mapa.path + "#"
        let shrambe = skupne.filter { $0.key.hasPrefix(predpona) }.map { $0.value }
        for s in shrambe { s.pobrisiVse() }
        return Task { @MainActor in
            for s in shrambe {
                await s.pocakajZapis()
                s.disk.izbrisi(s.ime)
            }
        }
    }

    init(disk: SkenDisk, klub: Int, zdaj: Date = Date()) {
        self.disk = disk
        self.ime = SkenDisk.imeZavrnjenih(klub: klub)
        zapisi = disk.preberi([SkenZavrnjen].self, ime) ?? []
        obrezi(zdaj: zdaj, aktivni: [], odKdaj: nil, poznaDogodke: false)
    }

    /// Ali zapis steje v rdeci stevilki: zapis z dogodkom, dokler je dogodek aktiven; zapis brez dogodka, dokler je mlajsi od zacetka
    /// okna najzgodnejsega aktivnega dogodka (`odKdaj`).
    nonisolated static func steje(_ z: SkenZavrnjen, aktivni: Set<Int>, odKdaj: Date?) -> Bool {
        if let id = z.dogodekId { return aktivni.contains(id) }
        guard let odKdaj else { return false }
        return z.ob >= odKdaj
    }

    @discardableResult
    func dodaj(_ z: SkenZavrnjen) -> Bool {
        zapisi.append(z)
        if zapisi.count > Self.najvecZapisov { zapisi.removeFirst(zapisi.count - Self.najvecZapisov) }
        shrani()
        return true
    }

    /// Pobrise zapise, ki ne smejo ostati: starejsi od 24 h; zapis z dogodkom, ki ni vec aktiven; zapis brez dogodka, ko ni aktivnega
    /// dogodka ali je starejsi od zacetka njegovega okna. `poznaDogodke` = false (seznam dogodkov se ni prebran): samo pravilo 24 h,
    /// da hladen zagon ne pobrise zapisov.
    func obrezi(zdaj: Date, aktivni: Set<Int>, odKdaj: Date?, poznaDogodke: Bool) {
        let meja = zdaj.addingTimeInterval(-Self.najdaljeSekunde)
        let ostali = zapisi.filter { z in
            if z.ob < meja { return false }
            if poznaDogodke && !Self.steje(z, aktivni: aktivni, odKdaj: odKdaj) { return false }
            return true
        }
        if ostali.count != zapisi.count {
            zapisi = ostali
            shrani()
        }
    }

    /// Odvzem dostopa (403): imena imetnikov ne smejo ostati.
    func pobrisiVse() {
        zapisi = []
        shrani()
    }

    func stevilo(aktivni: Set<Int>, odKdaj: Date?) -> Int {
        zapisi.reduce(0) { $0 + (Self.steje($1, aktivni: aktivni, odKdaj: odKdaj) ? 1 : 0) }
    }

    /// Za list »Refused scans«: najnovejsi zgoraj, najvec 200; samo tisti, ki se stejejo.
    func zaPrikaz(aktivni: Set<Int>, odKdaj: Date?) -> [SkenZavrnjen] {
        // Najnovejsi zgoraj; pri istem casu kasneje dodan zapis nad starejsim (red dodajanja).
        let sezn = zapisi.enumerated().filter { Self.steje($0.element, aktivni: aktivni, odKdaj: odKdaj) }
        let urejeni = sezn.sorted { $0.element.ob != $1.element.ob ? $0.element.ob > $1.element.ob : $0.offset > $1.offset }
        return urejeni.prefix(Self.najvecVPrikazu).map { $0.element }
    }

    /// Nacrtuje zapis stanja na disk v locenem opravilu (izven glavne niti); vec zahtev se zdruzi, zapise se zadnje stanje.
    private func shrani() {
        zapisPotreben = true
        guard zapisVTeku == nil else { return }
        let disk = self.disk, ime = self.ime
        zapisVTeku = Task { @MainActor [weak self] in
            while let s = self, s.zapisPotreben {
                s.zapisPotreben = false
                let kopija = s.zapisi
                let ok = await Task.detached { () -> Bool in
                    if kopija.isEmpty { disk.izbrisi(ime); return true }
                    return disk.zapisi(kopija, ime)
                }.value
                s.zapisUspel = ok
            }
            self?.zapisVTeku = nil
        }
    }

    /// Pocaka, da je zadnje stanje na disku (testi, odjava).
    func pocakajZapis() async {
        while let t = zapisVTeku { await t.value }
    }
}

extension SkenDisk {
    static func imeZavrnjenih(klub: Int) -> String { "zavrnjeni-\(klub).json" }
    static let predponaZavrnjenih = "zavrnjeni-"
}

extension SkenZavrnjeniShramba {
    /// Cistilo na disku brez seje (SkenPredpriprava.pocistiStare, ob zagonu): datoteka zavrnjenih, ki ni bila spremenjena > 24 h, se
    /// pobrise; sicer se iz nje odstranijo zapisi, starejsi od 24 h (prazna datoteka se pobrise). Koristno, ce skener po dogodku ni
    /// bil odprt (shramba sama obreze zapise samo, ko tece seja).
    nonisolated static func pocistiStareDatoteke(disk: SkenDisk, zdaj: Date = Date()) {
        let meja = zdaj.addingTimeInterval(-najdaljeSekunde)
        for ime in disk.imena() where ime.hasPrefix(SkenDisk.predponaZavrnjenih) && ime.hasSuffix(".json") {
            if let m = disk.spremenjeno(ime), m < meja { disk.izbrisi(ime); continue }
            guard let zapisi = disk.preberi([SkenZavrnjen].self, ime) else { continue }
            let ostali = zapisi.filter { $0.ob >= meja }
            if ostali.count == zapisi.count { continue }
            if ostali.isEmpty { disk.izbrisi(ime) } else { disk.zapisi(ostali, ime) }
        }
    }
}
