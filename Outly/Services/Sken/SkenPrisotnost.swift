import Foundation

// Pravila ponovnega pojava kode na zaslonu skenerja (backend issue #444 A v2; velja enako kot na spletu, sken/zadrzek.js).
// Cista logika BREZ kamere in brez SwiftUI: cas se vbrizga (`zdaj`), zato jo testi preverijo brez cakanja.
//
// Zakaj: zadrzek »isto kodo spreglej 3 s po zadnjem pojavu« je pustil luknjo. Z enim posnetkom zaslona sta sla noter dve osebi, brez sledi
// (»in« +1, »refused« 0), rdeco kartico pa je lahko v 0,5 s prepisala naslednja zelena. Zato:
//  - za vsako odlocitev se pomni (samo v pomnilniku, nikoli na disk) cas, barva, imetnik in cas zadnjega pojava kode;
//  - PRISOTNA koda (kamera jo vidi, presledek < 0,8 s) se ne obdela znova (brez motorja, steje, vibracije), samo osvezi zadnji pojav;
//  - VRNITEV (pojav po odsotnosti >= 0,8 s): prej zelena -> takoj RDECA »SAME TICKET AGAIN« (steje kot refused, motor se ne klice, »in«
//    se ne poveca); prej rdeca -> ista rdeca znova (»Shown again«, ne steje); prej rumena/napaka -> nov poskus, najprej 2 s po prejsnjem;
//  - vec kod v istem okvirju: dve RAZLICNI -> namig »One ticket at a time«; ISTA dvakrat -> rdeca »SAME TICKET TWICE«;
//  - po rdeci ali rumeni se 2 s ne odloci nobena nova koda (kamera bere naprej, kode ne cakajo v vrsti);
//  - zadnjih 10 kod, ne starejsih od 10 min; zunaj spomina je koda navaden nov sken (motor -> ALREADY SCANNED).
//
// Razred NI @Published in ni v @State z vrednostnim tipom: okvirji prihajajo ~30x/s, zaslon se sme osvezevati samo ob spremembi kartice
// ali namiga (iOS trdo pravilo 5).

final class SkenPrisotnost {
    // MARK: Konstante (isti dogovor kot splet)
    /// Koda je odsotna, ko je ni bilo vsaj toliko; kamera javlja samo okvirje S kodo, zato zadosca cas.
    static let odsotnaPo: TimeInterval = 0.8
    /// Zelena kartica se skrije, ko je koda odsotna toliko ...
    static let zelenaOdsotna: TimeInterval = 1.0
    /// ... a ne prej kot toliko po odlocitvi.
    static let zelenaNajmanj: TimeInterval = 1.5
    /// Rdeca (in rumena brez odlocitve) ostane vsaj toliko po odlocitvi in dokler je koda prisotna.
    static let rdecaNajmanj: TimeInterval = 6
    /// Po rdeci ali rumeni se toliko casa ne odloci nobena nova koda; toliko tudi najprej med dvema poskusoma rumene kode.
    static let blokada: TimeInterval = 2
    static let spominSekunde: TimeInterval = 600
    static let najvecKod = 10
    /// Namig »One ticket at a time« ostane toliko po zadnjem okvirju z vec kodami.
    static let namigSekunde: TimeInterval = 1.5

    enum Barva: Equatable { case vObdelavi, zelena, rdeca, rumena }

    /// Kar se pomni o odlocitvi.
    struct Zapis {
        var odlocenoOb: Date
        var barva: Barva
        var zadnjiPojav: Date
        var imetnik: String?
        var serial: String?
        var dogodekId: Int?
        /// Rdeca: kartica, ki se ob vrnitvi pokaze znova.
        var prikaz: SkenPrikaz?
        /// Rdeca »SAME TICKET TWICE«: kopije v okvirju ne sprozijo nove odlocitve, dokler je koda prisotna.
        var dvakrat = false
        /// Rumena: cas zadnjega poskusa.
        var zadnjiPoskus: Date
        /// Koda se je vrnila, a odlocitev se ni bila dovoljena (blokada, odprt list, obdelava): izvede se, ko bo dovoljeno.
        var cakaVrnitev = false
    }

    /// Zavrnitev, ki jo mora zaslon vpisati med »refused« (brez motorja).
    struct Zavrnitev: Equatable {
        var razlog: String
        var serial: String?
        var dogodekId: Int?
        var imetnik: String?
        var kdaj: Date?
    }

    enum Ukrep: Equatable {
        /// Nic (prisotna koda, blokada, premor, nova koda, ki je ne smemo odlociti zdaj).
        case nic
        /// Pokazi namig »One ticket at a time«; brez odlocitve.
        case namig
        /// Koda gre v motor (`seja.skeniraj`); v spominu je ze oznacena kot »v obdelavi«.
        case skeniraj(String)
        /// Takoj pokazi to RDECO kartico (haptika, napoved); `zavrnitev` != nil: vpisi med »refused«.
        case pokazi(koda: String, prikaz: SkenPrikaz, zavrnitev: Zavrnitev?)
    }

    private(set) var zapisi: [String: Zapis] = [:]
    /// Do kdaj se ne odloci nobena nova koda (po rdeci ali rumeni).
    private(set) var blokadaDo = Date.distantPast
    /// Do kdaj velja namig »One ticket at a time«.
    private(set) var namigDo = Date.distantPast

    // MARK: Okvir

    /// Obdela VSE kode, ki jih je kamera javila v enem okvirju. `dovoli` = false: odlocanje je ustavljeno (obdelava tece, odprta rumena
    /// kartica z »Let in«, potrditev, list ali dialog), prisotnost se vseeno osvezuje (sicer bi prisotna koda izgledala odsotna).
    func okvir(_ kode: [String], zdaj: Date, dovoli: Bool = true) -> Ukrep {
        pozabiStare(zdaj)
        guard !kode.isEmpty else { return .nic }
        // 1) Prisotnost se osvezi VEDNO, najprej (pred kakrsnimkoli varovalom).
        var razlicne: [String] = []
        for k in kode where !razlicne.contains(k) { razlicne.append(k) }
        for k in razlicne {
            guard var z = zapisi[k] else { continue }
            if z.barva != .vObdelavi, zdaj.timeIntervalSince(z.zadnjiPojav) >= Self.odsotnaPo { z.cakaVrnitev = true }
            z.zadnjiPojav = zdaj
            zapisi[k] = z
        }
        // 2) Vec kod v okvirju.
        if razlicne.count >= 2 {
            namigDo = zdaj.addingTimeInterval(Self.namigSekunde)
            return .namig
        }
        let koda = razlicne[0]
        let dvakrat = kode.count >= 2   // ista koda dvakrat
        let mozno = dovoli && zdaj >= blokadaDo
        if dvakrat {
            guard mozno else { return .nic }
            if let z = zapisi[koda], z.dvakrat, z.barva == .rdeca { return .nic }
            return rdeca(koda, prikaz: SkenPrikaz.istaVstopnicaDvakrat(), razlog: "same_twice", dvakrat: true, serial: zapisi[koda]?.serial,
                         dogodekId: zapisi[koda]?.dogodekId, imetnik: zapisi[koda]?.imetnik, kdaj: nil, zdaj: zdaj, steje: true)
        }
        // 3) Ena koda.
        guard let z = zapisi[koda] else {
            guard mozno else { return .nic }
            zacni(koda, zdaj: zdaj)
            return .skeniraj(koda)
        }
        guard z.cakaVrnitev, z.barva != .vObdelavi, mozno else { return .nic }
        switch z.barva {
        case .vObdelavi:
            return .nic
        case .zelena:
            let p = SkenPrikaz.istaVstopnicaZnova(spusceno: z.odlocenoOb, imetnik: z.imetnik, zdaj: zdaj)
            return rdeca(koda, prikaz: p, razlog: "same_again", dvakrat: false, serial: z.serial, dogodekId: z.dogodekId, imetnik: z.imetnik,
                         kdaj: z.odlocenoOb, zdaj: zdaj, steje: true)
        case .rdeca:
            var n = z
            n.cakaVrnitev = false
            zapisi[koda] = n
            blokadaDo = zdaj.addingTimeInterval(Self.blokada)
            return .pokazi(koda: koda, prikaz: (z.prikaz ?? SkenPrikaz.istaVstopnicaDvakrat()).pokazanoZnova(), zavrnitev: nil)
        case .rumena:
            guard zdaj.timeIntervalSince(z.zadnjiPoskus) >= Self.blokada else { return .nic }
            zacni(koda, zdaj: zdaj)
            return .skeniraj(koda)
        }
    }

    private func rdeca(_ koda: String, prikaz: SkenPrikaz, razlog: String, dvakrat: Bool, serial: String?, dogodekId: Int?, imetnik: String?,
                       kdaj: Date?, zdaj: Date, steje: Bool) -> Ukrep {
        var z = zapisi[koda] ?? Zapis(odlocenoOb: zdaj, barva: .rdeca, zadnjiPojav: zdaj, zadnjiPoskus: zdaj)
        z.odlocenoOb = zdaj
        z.barva = .rdeca
        z.zadnjiPojav = zdaj
        z.prikaz = prikaz
        z.dvakrat = dvakrat
        z.cakaVrnitev = false
        zapisi[koda] = z
        blokadaDo = zdaj.addingTimeInterval(Self.blokada)
        pospravi()
        let zav = steje ? Zavrnitev(razlog: razlog, serial: serial, dogodekId: dogodekId, imetnik: imetnik, kdaj: kdaj) : nil
        return .pokazi(koda: koda, prikaz: prikaz, zavrnitev: zav)
    }

    // MARK: Zapis odlocitev (klice zaslon, ko ima motor rezultat)

    /// Koda gre v motor: do odlocitve jo ignoriramo, ne glede na prisotnost.
    func zacni(_ koda: String, zdaj: Date) {
        var z = zapisi[koda] ?? Zapis(odlocenoOb: zdaj, barva: .vObdelavi, zadnjiPojav: zdaj, zadnjiPoskus: zdaj)
        z.barva = .vObdelavi
        z.zadnjiPojav = zdaj
        z.zadnjiPoskus = zdaj
        z.cakaVrnitev = false
        zapisi[koda] = z
        pospravi()
    }

    /// Zelena (tudi rocni »Let in«): gost je noter.
    func zelena(_ koda: String, zdaj: Date, imetnik: String?, serial: String?, dogodekId: Int?) {
        var z = zapisi[koda] ?? Zapis(odlocenoOb: zdaj, barva: .zelena, zadnjiPojav: zdaj, zadnjiPoskus: zdaj)
        z.odlocenoOb = zdaj
        z.barva = .zelena
        z.zadnjiPojav = max(z.zadnjiPojav, zdaj)
        z.imetnik = imetnik
        z.serial = serial
        z.dogodekId = dogodekId
        z.prikaz = nil
        z.dvakrat = false
        z.cakaVrnitev = false
        zapisi[koda] = z
        pospravi()
    }

    /// Rdeca odlocitev motorja: 2 s nobene nove odlocitve; vrnitev pokaze isto kartico (ne steje znova).
    func rdecaOdlocitev(_ koda: String, zdaj: Date, prikaz: SkenPrikaz) {
        var z = zapisi[koda] ?? Zapis(odlocenoOb: zdaj, barva: .rdeca, zadnjiPojav: zdaj, zadnjiPoskus: zdaj)
        z.odlocenoOb = zdaj
        z.barva = .rdeca
        z.zadnjiPojav = max(z.zadnjiPojav, zdaj)
        z.imetnik = prikaz.imetnik
        z.serial = prikaz.serial
        z.dogodekId = prikaz.dogodekId
        z.prikaz = prikaz
        z.dvakrat = false
        z.cakaVrnitev = false
        zapisi[koda] = z
        blokadaDo = zdaj.addingTimeInterval(Self.blokada)
        pospravi()
    }

    /// Rumena ali napaka preverjanja: ponoven poskus ob vrnitvi, najprej 2 s po tem; 2 s blokade za druge kode.
    func rumena(_ koda: String, zdaj: Date) {
        var z = zapisi[koda] ?? Zapis(odlocenoOb: zdaj, barva: .rumena, zadnjiPojav: zdaj, zadnjiPoskus: zdaj)
        z.odlocenoOb = zdaj
        z.barva = .rumena
        z.zadnjiPojav = max(z.zadnjiPojav, zdaj)
        z.zadnjiPoskus = zdaj
        z.prikaz = nil
        z.dvakrat = false
        z.cakaVrnitev = false
        zapisi[koda] = z
        blokadaDo = zdaj.addingTimeInterval(Self.blokada)
        pospravi()
    }

    func pocisti() {
        zapisi.removeAll()
        blokadaDo = .distantPast
        namigDo = .distantPast
    }

    // MARK: Kartica

    /// Koda je prisotna (zadnji pojav < 0,8 s nazaj).
    func jePrisotna(_ koda: String?, zdaj: Date) -> Bool {
        guard let koda, let z = zapisi[koda] else { return false }
        return zdaj.timeIntervalSince(z.zadnjiPojav) < Self.odsotnaPo
    }

    /// Ali kartica izgine zdaj. Zelena: odsotna koda >= 1,0 s in vsaj 1,5 s po odlocitvi, NAJPOZNEJE 4 s (VIP, guest list 6 s).
    /// Rdeca in rumena: vsaj 6 s po odlocitvi in dokler je koda prisotna. Kartica z odlocitvijo vratarja (»Let in« / »Skip«) ne poteče sama.
    func karticaPotekla(_ prikaz: SkenPrikaz, koda: String?, odlocenoOb: Date, zdaj: Date) -> Bool {
        guard let najvec = prikaz.trajanjeKartice else { return false }
        let starost = zdaj.timeIntervalSince(odlocenoOb)
        switch prikaz.barva {
        case .zeleno:
            if starost >= najvec { return true }
            guard starost >= Self.zelenaNajmanj else { return false }
            guard let koda, let z = zapisi[koda] else { return true }
            return zdaj.timeIntervalSince(z.zadnjiPojav) >= Self.zelenaOdsotna
        case .rdece, .rumeno:
            guard starost >= Self.rdecaNajmanj else { return false }
            return !jePrisotna(koda, zdaj: zdaj)
        }
    }

    func namigVeljaDo(_ zdaj: Date) -> Bool { zdaj < namigDo }

    // MARK: Spomin

    private func pozabiStare(_ zdaj: Date) {
        let meja = zdaj.addingTimeInterval(-Self.spominSekunde)
        if zapisi.contains(where: { $0.value.zadnjiPojav < meja && $0.value.barva != .vObdelavi }) {
            zapisi = zapisi.filter { $0.value.zadnjiPojav >= meja || $0.value.barva == .vObdelavi }
        }
    }

    /// Najvec `najvecKod` kod: najstarejsi zadnji pojav gre ven.
    private func pospravi() {
        while zapisi.count > Self.najvecKod {
            guard let najstarejsa = zapisi.min(by: { $0.value.zadnjiPojav < $1.value.zadnjiPojav })?.key else { return }
            zapisi.removeValue(forKey: najstarejsa)
        }
    }
}
