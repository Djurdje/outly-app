import Foundation

// Pravila ponovnega pojava kode na zaslonu skenerja (backend issue #444 A v2 + A v3; velja enako kot na spletu, sken/zadrzek.js).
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
//  - zadnjih 10 kod, ne starejsih od 10 min; zunaj spomina je koda navaden nov sken (motor -> ALREADY SCANNED);
//  - A v3: zelena je STROGO kratka (najpozneje 2,5 s, prej ob prvi vrzeli kode >= 0,3 s, a ne prej kot 1,5 s); dokler je ista koda potem se
//    prisotna, je to RUMENA »SAME TICKET STILL IN FRAME« (ne steje, brez motorja); vec kod: zelena takoj ugasne, rumena »One ticket at a
//    time«, ze spuscene (zelene) kode v kadru se ne stejejo; prisotna rdeca ustavi odlocanje drugih; prekinitev kamere = vse kode odsotne;
//    »SAME TICKET TWICE« kode ne zapise v spomin (ko je sama v kadru, gre v motor normalno).
//
// Razred NI @Published in ni v @State z vrednostnim tipom: okvirji prihajajo ~30x/s, zaslon se sme osvezevati samo ob spremembi kartice
// ali namiga (iOS trdo pravilo 5).

final class SkenPrisotnost {
    // MARK: Konstante (isti dogovor kot splet)
    /// Koda je odsotna, ko je ni bilo vsaj toliko; kamera javlja samo okvirje S kodo, zato zadosca cas.
    static let odsotnaPo: TimeInterval = 0.8
    /// Vrzel kode (A v3): kode ni bilo vsaj toliko. Zelena se ob prvi vrzeli konca ...
    static let vrzelPo: TimeInterval = 0.3
    /// ... a ne prej kot toliko po odlocitvi, in najpozneje toliko po odlocitvi (tudi z VIP ali guest list).
    static let zelenaNajmanj: TimeInterval = 1.5
    static let zelenaNajvec: TimeInterval = 2.5
    /// Rdeca (in rumena brez odlocitve) ostane vsaj toliko po odlocitvi in dokler je koda prisotna.
    static let rdecaNajmanj: TimeInterval = 6
    /// Po rdeci ali rumeni se toliko casa ne odloci nobena nova koda; toliko tudi najprej med dvema poskusoma rumene kode.
    static let blokada: TimeInterval = 2
    static let spominSekunde: TimeInterval = 600
    static let najvecKod = 10
    /// Obvestilo »One ticket at a time« ostane toliko po zadnjem okvirju z vec kodami.
    static let namigSekunde: TimeInterval = 0.8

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
        /// Zelena: po odlocitvi je bila vrzel kode (>= 0,3 s).
        var vrzel = false
        /// Zelena: obvestilo »SAME TICKET STILL IN FRAME« je ze bilo pokazano.
        var vKadruPokazano = false
        /// Seja kamere je bila prekinjena: koda je odsotna, dokler je kamera ne javi znova (zadnjiPojav ostane pravi, da spomin ne pozabi kode).
        var prekinjena = false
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

    /// Ista koda dvakrat v kadru: kartica se sproži enkrat, dokler kopiji ostaneta (ne vsak okvir).
    private var dvakratKoda: String?
    private var dvakratZadnji = Date.distantPast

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
            if z.barva != .vObdelavi {
                z.prekinjena = false
                let presledek = zdaj.timeIntervalSince(z.zadnjiPojav)
                if presledek >= Self.odsotnaPo { z.cakaVrnitev = true }
                if presledek >= Self.vrzelPo { z.vrzel = true }
            }
            z.zadnjiPojav = zdaj
            zapisi[k] = z
        }
        let dvakrat = kode.count > razlicne.count   // ista koda dvakrat v okvirju
        let mozno = dovoli && zdaj >= blokadaDo

        // 2) Vrnitev ze spuscene (zelene) kode: RDECA, tudi ce je v kadru se druga koda (zelene kode se pri stetju ne stejejo).
        if mozno {
            for k in razlicne {
                if let z = zapisi[k], z.barva == .zelena, z.cakaVrnitev { return vrnitevZelene(k, z, zdaj: zdaj) }
            }
        }

        // 3) Vec kod v okvirju: ze spuscene (zelene) kode se ne stejejo (nova koda ob njih se odloci normalno); dve neodlocheni = namig.
        if razlicne.count >= 2 {
            let kandidati = razlicne.filter { zapisi[$0]?.barva != .zelena }
            if kandidati.count >= 2 {
                namigDo = zdaj.addingTimeInterval(Self.namigSekunde)
                return .namig
            }
            guard let koda = kandidati.first else { return .nic }
            return odlociEno(koda, zdaj: zdaj, mozno: mozno)
        }

        // 4) Ista koda dvakrat (samo ta koda v kadru): rdeca kartica, kode NE zapisemo v spomin kot rdeco; ko je kopija sama, gre v motor.
        let koda = razlicne[0]
        if dvakrat {
            // Kopiji ostaneta v kadru: kartica se sprozi enkrat (naslednji okvirji osvezijo samo cas), ne vsak okvir.
            if dvakratKoda == koda, zdaj.timeIntervalSince(dvakratZadnji) < Self.odsotnaPo { dvakratZadnji = zdaj; return .nic }
            guard mozno else { return .nic }
            dvakratKoda = koda
            dvakratZadnji = zdaj
            blokadaDo = zdaj.addingTimeInterval(Self.blokada)
            let z = zapisi[koda]
            return .pokazi(koda: koda, prikaz: SkenPrikaz.istaVstopnicaDvakrat(),
                           zavrnitev: Zavrnitev(razlog: "same_twice", serial: z?.serial, dogodekId: z?.dogodekId, imetnik: z?.imetnik, kdaj: nil))
        }
        return odlociEno(koda, zdaj: zdaj, mozno: mozno)
    }

    /// Ena koda v okvirju (ali edina, ki jo je treba odlociti).
    private func odlociEno(_ koda: String, zdaj: Date, mozno: Bool) -> Ukrep {
        guard let z = zapisi[koda] else {
            guard mozno else { return .nic }
            zacni(koda, zdaj: zdaj)
            return .skeniraj(koda)
        }
        guard z.barva != .vObdelavi else { return .nic }
        switch z.barva {
        case .vObdelavi:
            return .nic
        case .zelena:
            // Vrnitev se je izvedla zgoraj. Prisotna zelena po koncu: rumeno obvestilo (enkrat), ne odlocitev.
            guard mozno, !z.vKadruPokazano, zelenaKonec(z, zdaj: zdaj) else { return .nic }
            var n = z
            n.vKadruPokazano = true
            zapisi[koda] = n
            return .pokazi(koda: koda, prikaz: SkenPrikaz.istaVstopnicaSeVKadru(spusceno: z.odlocenoOb, imetnik: z.imetnik, zdaj: zdaj),
                           zavrnitev: nil)
        case .rdeca:
            guard z.cakaVrnitev, mozno else { return .nic }
            var n = z
            n.cakaVrnitev = false
            zapisi[koda] = n
            blokadaDo = zdaj.addingTimeInterval(Self.blokada)
            return .pokazi(koda: koda, prikaz: (z.prikaz ?? SkenPrikaz.istaVstopnicaDvakrat()).pokazanoZnova(), zavrnitev: nil)
        case .rumena:
            guard z.cakaVrnitev, mozno, zdaj.timeIntervalSince(z.zadnjiPoskus) >= Self.blokada else { return .nic }
            zacni(koda, zdaj: zdaj)
            return .skeniraj(koda)
        }
    }

    private func vrnitevZelene(_ koda: String, _ z: Zapis, zdaj: Date) -> Ukrep {
        let p = SkenPrikaz.istaVstopnicaZnova(spusceno: z.odlocenoOb, imetnik: z.imetnik, zdaj: zdaj)
        return rdeca(koda, prikaz: p, razlog: "same_again", dvakrat: false, serial: z.serial, dogodekId: z.dogodekId, imetnik: z.imetnik,
                     kdaj: z.odlocenoOb, zdaj: zdaj, steje: true)
    }

    /// Zelena odlocitev je potekla: 2,5 s po odlocitvi ali (>= 1,5 s po odlocitvi in) po prvi vrzeli kode.
    private func zelenaKonec(_ z: Zapis, zdaj: Date) -> Bool {
        let starost = zdaj.timeIntervalSince(z.odlocenoOb)
        if starost >= Self.zelenaNajvec { return true }
        guard starost >= Self.zelenaNajmanj else { return false }
        return z.vrzel || zdaj.timeIntervalSince(z.zadnjiPojav) >= Self.vrzelPo
    }

    /// Prekinitev seje kamere / odhod v ozadje / ponoven zagon kamere (A v3 #6): vse odlocene kode so odsotne (naslednji pojav je vrnitev),
    /// zelena ugasne.
    func prekinitev() {
        for k in Array(zapisi.keys) where zapisi[k]?.barva != .vObdelavi {
            zapisi[k]?.prekinjena = true
            zapisi[k]?.vrzel = true
            zapisi[k]?.cakaVrnitev = true
        }
        dvakratKoda = nil
        namigDo = .distantPast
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
        z.vrzel = false
        z.vKadruPokazano = false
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
        dvakratKoda = nil
    }

    // MARK: Kartica

    /// Koda je prisotna (zadnji pojav < 0,8 s nazaj).
    func jePrisotna(_ koda: String?, zdaj: Date) -> Bool {
        guard let koda, let z = zapisi[koda], !z.prekinjena else { return false }
        return zdaj.timeIntervalSince(z.zadnjiPojav) < Self.odsotnaPo
    }

    /// Ali kartica izgine zdaj. Zelena (A v3): ob vec kodah takoj; sicer najpozneje 2,5 s po odlocitvi, prej ob prvi vrzeli kode (>= 0,3 s), a ne
    /// prej kot 1,5 s. Rdeca in rumena: vsaj 6 s po odlocitvi in dokler je koda prisotna. »SAME TICKET STILL IN FRAME«: ko je koda odsotna.
    /// »One ticket at a time«: ko ni vec kod. Kartica z odlocitvijo vratarja (»Let in« / »Skip«) ne poteče sama.
    func karticaPotekla(_ prikaz: SkenPrikaz, koda: String?, odlocenoOb: Date, zdaj: Date) -> Bool {
        switch prikaz.vrsta {
        case .vKadru: return !jePrisotna(koda, zdaj: zdaj)
        case .enaVstopnica: return !namigVeljaDo(zdaj)
        case .navadna: break
        }
        guard prikaz.trajanjeKartice != nil else { return false }
        let starost = zdaj.timeIntervalSince(odlocenoOb)
        switch prikaz.barva {
        case .zeleno:
            if namigVeljaDo(zdaj) { return true }   // vec kod v kadru: zelena takoj ugasne
            if starost >= Self.zelenaNajvec { return true }
            guard starost >= Self.zelenaNajmanj else { return false }
            guard let koda, let z = zapisi[koda] else { return true }
            return z.vrzel || z.prekinjena || zdaj.timeIntervalSince(z.zadnjiPojav) >= Self.vrzelPo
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
