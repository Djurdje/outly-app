import Foundation

// Gost, ki je dobil odlocitev, ostane z vstopnico se nekaj trenutkov v kadru. Brez zadrzka bi jo skener takoj prebral znova in pokazal
// rdece »ALREADY SCANNED« za gosta, ki je pravkar vstopil.
//
// Zadrzek je PO KODI in DRSEC (gumba »Next« ni vec, backend issue #444 A2): koda, ki je dobila odlocitev, se spregleda, dokler jo
// kamera se vidi, in `trajanje` sekund po ZADNJEM pojavu (vsak pojav v kadru podaljsa zadrzek). Pomni se zadnjih `najvecKod` kod, da
// gost A, ki se za gostom B vrne v kader, ne dobi rdecega. Koda, ki je `trajanje` sekund ni bilo v kadru, je navaden nov sken
// (-> ALREADY SCANNED, kar je pravilno). Druga koda gre takoj. Surove kode so samo v pomnilniku (nikoli na disk).
//
// Izjema (enako kot splet, outly_webpage#129): rumena brez odlocitve vratarja (telefon kode ne more preveriti) ni »gost je noter«, zato
// dobi FIKSEN zadrzek 2 s (`zabeleziFiksno`, ne drsi): vratar lahko kmalu poskusi znova.

struct SkenZadrzek {
    static let trajanje: TimeInterval = 3
    static let najvecKod = 10
    static let trajanjeRumene: TimeInterval = 2

    /// koda -> cas zadnjega pojava v kadru.
    private(set) var pojavi: [String: Date] = [:]
    /// koda -> do kdaj velja fiksen zadrzek (rumena brez odlocitve); pojav ga ne podaljsa.
    private(set) var fiksni: [String: Date] = [:]

    /// Koda je dobila odlocitev (ali jo zdaj odlocamo): od tu naprej jo spregledamo, dokler jo kamera vidi.
    mutating func zabelezi(_ koda: String, zdaj: Date = Date()) {
        guard !koda.isEmpty else { return }
        fiksni.removeValue(forKey: koda)
        pojavi[koda] = zdaj
        if pojavi.count > Self.najvecKod {
            // Najstarejsi pojav gre ven (po zadnjem pojavu, ne po vrstnem redu odlocitev).
            if let najstarejsa = pojavi.min(by: { $0.value < $1.value })?.key { pojavi.removeValue(forKey: najstarejsa) }
        }
    }

    /// Rumena brez odlocitve vratarja: fiksen zadrzek `trajanjeRumene` od zdaj, ki ga pojavi ne podaljsajo.
    mutating func zabeleziFiksno(_ koda: String, zdaj: Date = Date()) {
        guard !koda.isEmpty else { return }
        pojavi.removeValue(forKey: koda)
        fiksni[koda] = zdaj.addingTimeInterval(Self.trajanjeRumene)
    }

    /// true: to kodo zdaj spreglej. Spregledan pojav podaljsa zadrzek. Koda, ki je bila predolgo ven iz kadra, se pozabi in je nov sken.
    mutating func ignoriraj(_ koda: String, zdaj: Date = Date()) -> Bool {
        guard !koda.isEmpty else { return false }
        if let doCasa = fiksni[koda] {
            if zdaj < doCasa { return true }
            fiksni.removeValue(forKey: koda)
            return false
        }
        guard let zadnji = pojavi[koda] else { return false }
        if zdaj.timeIntervalSince(zadnji) < Self.trajanje {
            pojavi[koda] = zdaj
            return true
        }
        pojavi.removeValue(forKey: koda)
        return false
    }

    mutating func pocisti() {
        pojavi.removeAll()
        fiksni.removeAll()
    }
}
