import XCTest
import Foundation
@testable import Outly

// Pravila ponovnega pojava kode na zaslonu skenerja (backend issue #444 A v2, testne tocke T1-T8; T9 je spletna). Cista logika z vbrizganim
// casom: brez kamere, brez cakanja. »Motor« = ukrep .skeniraj (seja.skeniraj).

@MainActor
final class SkenPrisotnostTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private func t(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    private func jeSkeniraj(_ u: SkenPrisotnost.Ukrep, _ koda: String) -> Bool {
        if case let .skeniraj(k) = u { return k == koda }
        return false
    }

    private func pokazano(_ u: SkenPrisotnost.Ukrep) -> (prikaz: SkenPrikaz, zavrnitev: SkenPrisotnost.Zavrnitev?)? {
        if case let .pokazi(_, p, z) = u { return (p, z) }
        return nil
    }

    /// Koda X je dobila zeleno odlocitev ob `s` (motor poklican, rezultat zapisan).
    private func zelena(_ p: SkenPrisotnost, _ koda: String, ob s: Double, imetnik: String? = "ana") {
        XCTAssertTrue(jeSkeniraj(p.okvir([koda], zdaj: t(s)), koda), "koda \(koda) ob \(s) s bi morala v motor")
        p.zelena(koda, zdaj: t(s), imetnik: imetnik, serial: "serial-\(koda)", dogodekId: 42)
    }

    /// Okvirji s kodo vsakih 0,1 s od `od` do `do` (vkljucno): kamera jo vidi brez vrzeli.
    private func drzi(_ p: SkenPrisotnost, _ koda: String, od: Double, do konec: Double) {
        for i in Int((od * 10).rounded())...Int((konec * 10).rounded()) { _ = p.okvir([koda], zdaj: t(Double(i) / 10)) }
    }

    // MARK: T1

    /// T1: X ob 0 s zelena; X ob 0,2/0,4/0,6 s nic; X odsoten od 0,6 s; X ob 1,6 s -> RDECA »SAME TICKET AGAIN«, refused +1 (zavrnitev), motor ni klican.
    func testT1_VrnitevZeleneJeTakojRdeca() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        for s in [0.2, 0.4, 0.6] { XCTAssertEqual(p.okvir(["X"], zdaj: t(s)), .nic, "pojav ob \(s) s") }
        let u = p.okvir(["X"], zdaj: t(1.6))
        guard let r = pokazano(u) else { return XCTFail("pricakovana rdeca kartica, dobil \(u)") }
        XCTAssertEqual(r.prikaz.barva, .rdece)
        XCTAssertEqual(r.prikaz.naslov, "SAME TICKET AGAIN")
        XCTAssertTrue(r.prikaz.podnaslov.contains("ana"), r.prikaz.podnaslov)
        XCTAssertTrue(r.prikaz.podnaslov.contains(SkenPrikaz.casSekunde(t(0))), r.prikaz.podnaslov)
        XCTAssertEqual(r.zavrnitev, SkenPrisotnost.Zavrnitev(razlog: "same_again", serial: "serial-X", dogodekId: 42, imetnik: "ana", kdaj: t(0)))
        // Motor se ne poklice nikoli (niti pozneje, ko je koda spet prisotna).
        XCTAssertFalse(jeSkeniraj(p.okvir(["X"], zdaj: t(1.7)), "X"))
        XCTAssertFalse(jeSkeniraj(p.okvir(["X"], zdaj: t(5)), "X"))
    }

    // MARK: T2

    /// T2: Z rdeca ob 0 s; veljavna X v kadru od 0,3 s -> do 2,0 s brez odlocitve; po 2,0 s X gre v motor; rdeca je bila vidna >= 2 s.
    func testT2_PoRdeciDveSekundiBrezOdlocitve() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["Z"], zdaj: t(0)), "Z"))
        p.rdecaOdlocitev("Z", zdaj: t(0), prikaz: SkenPrikaz(barva: .rdece, naslov: "REFUNDED"))
        for i in 3..<20 {   // 0,3 s ... 1,9 s v korakih po 0,1 s (celostevilski korak: brez zdrsa plavajoce vejice)
            let s = Double(i) / 10
            XCTAssertEqual(p.okvir(["X"], zdaj: t(s)), .nic, "X ob \(s) s")
        }
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(2.0)), "X"))
        // Kartica rdece je vsaj 6 s (ne izgine v 2 s).
        let rdeca = SkenPrikaz(barva: .rdece, naslov: "REFUNDED")
        XCTAssertFalse(p.karticaPotekla(rdeca, koda: "Z", odlocenoOb: t(0), zdaj: t(2.0)))
        XCTAssertFalse(p.karticaPotekla(rdeca, koda: "Z", odlocenoOb: t(0), zdaj: t(5.9)))
    }

    // MARK: T3

    /// T3: X zelena ob 0 s, X odsoten od 0,5 s -> zelena skrita ob 1,5 s (ne prej).
    func testT3_ZelenaSeSkrijeKoJeKodaOdsotna() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        drzi(p, "X", od: 0.1, do: 0.5)   // zadnji pojav ob 0,5 s, potem odsotna
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN", podnaslov: "ana")
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.4)))
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.49)))
        XCTAssertTrue(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.5)))
    }

    /// Zelena ne izgine prej kot 1,5 s, tudi ce koda takoj izgine; ostane, dokler je koda brez vrzeli (do najvec 2,5 s).
    func testT3b_ZelenaOstaneDokJeKodaPrisotnaBrezVrzeli() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN")
        for i in 1...24 { XCTAssertEqual(p.okvir(["X"], zdaj: t(Double(i) / 10)), .nic, "okvir ob \(i) desetink") }   // brez vrzeli >= 0,3 s
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.6)))
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(2.4)))
    }

    // MARK: T4

    /// T4 (A v3): X zelena ob 0 s, v kadru neprekinjeno 10 s -> zelena skrita ob 2,5 s; nato RUMENA »SAME TICKET STILL IN FRAME« (enkrat), nobene
    /// rdece in nobenega motorja.
    func testT4_PrisotnaKodaNeSprozaRdeceZelenaTraja2_5s() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN", podnaslov: "ana")
        var rumenih = 0
        for i in 1...100 {
            let s = Double(i) / 10
            let u = p.okvir(["X"], zdaj: t(s))
            if let r = pokazano(u) {
                XCTAssertEqual(r.prikaz.barva, .rumeno, "ob \(s) s")
                XCTAssertEqual(r.prikaz.naslov, "SAME TICKET STILL IN FRAME")
                XCTAssertNil(r.zavrnitev, "ne steje")
                XCTAssertGreaterThanOrEqual(s, 2.5)
                rumenih += 1
            } else {
                XCTAssertEqual(u, .nic, "ob \(s) s")
            }
            XCTAssertEqual(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(s)), s >= 2.5, "kartica ob \(s) s")
        }
        XCTAssertEqual(rumenih, 1)
    }

    /// Z VIP ali guest list oznako je zelena tudi najvec 2,5 s (A v3).
    func testT4b_TudiZVipOznakoNajvec2_5s() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN", vip: "VIP · T1")
        for i in 1...24 { _ = p.okvir(["X"], zdaj: t(Double(i) / 10)) }
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(2.4)))
        XCTAssertTrue(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(2.5)))
    }

    // MARK: T5

    /// T5: Z rdeca (REFUNDED) ob 0 s, odsotna od 1 s, spet ob 3 s -> ista rdeca znova (»Shown again«), refused ostane +1 (nova zavrnitev je nil).
    func testT5_VrnitevRdeceJeIstaRdecaBrezStetja() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["Z"], zdaj: t(0)), "Z"))
        let refunded = SkenPrikaz(barva: .rdece, naslov: "REFUNDED", podnaslov: "This ticket was refunded.")
        p.rdecaOdlocitev("Z", zdaj: t(0), prikaz: refunded)
        XCTAssertEqual(p.okvir(["Z"], zdaj: t(1.0)), .nic)
        let u = p.okvir(["Z"], zdaj: t(3.0))
        guard let r = pokazano(u) else { return XCTFail("pricakovana ista rdeca, dobil \(u)") }
        XCTAssertEqual(r.prikaz.naslov, "REFUNDED")
        XCTAssertTrue(r.prikaz.podnaslov.hasSuffix(String(localized: "Shown again")), r.prikaz.podnaslov)
        XCTAssertNil(r.zavrnitev, "ponovitev rdece se ne steje znova")
        XCTAssertEqual(r.prikaz.barva, .rdece)
    }

    // MARK: T6

    /// T6: X in Y v istem okvirju -> brez odlocitve, namig; X dvakrat v istem okvirju -> RDECA »SAME TICKET TWICE«, steje, brez motorja.
    func testT6_VecKodVOkvirju() {
        let p = SkenPrisotnost()
        XCTAssertEqual(p.okvir(["X", "Y"], zdaj: t(0)), .namig)
        XCTAssertTrue(p.namigVeljaDo(t(0.5)))
        XCTAssertFalse(p.namigVeljaDo(t(1.0)))
        XCTAssertNil(p.zapisi["X"], "dve razlicni kodi: nobene odlocitve")
        let u = p.okvir(["X", "X"], zdaj: t(5))
        guard let r = pokazano(u) else { return XCTFail("pricakovana rdeca, dobil \(u)") }
        XCTAssertEqual(r.prikaz.naslov, "SAME TICKET TWICE")
        XCTAssertEqual(r.prikaz.barva, .rdece)
        XCTAssertEqual(r.zavrnitev?.razlog, "same_twice")
        // Dokler sta kopiji v kadru, se kartica ne ponavlja (tudi po blokadi).
        for i in 1...30 { XCTAssertEqual(p.okvir(["X", "X"], zdaj: t(5 + Double(i) / 10)), .nic, "okvir ob \(i)") }
    }

    // MARK: T7

    /// T7: X zelena; 10 drugih kod zapored; X spet -> normalen sken (motor).
    func testT7_PoIzrinjenjuJeKodaNormalenSken() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        for i in 1...10 { zelena(p, "K\(i)", ob: Double(i)) }
        XCTAssertNil(p.zapisi["X"], "izrinjena iz spomina")
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(12)), "X"))
    }

    /// Koda, starejsa od 10 min, je tudi navaden nov sken.
    func testT7b_PoDesetMinutahJeNovSken() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(601)), "X"))
    }

    // MARK: T8

    /// T8: rumena ob 0 s; ista koda po odsotnosti ob 1 s -> motor ni klican do 2 s; po 2 s -> motor.
    func testT8_RumenaSePonoviNajprej2sPoPrejsnjemPoskusu() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["R"], zdaj: t(0)), "R"))
        p.rumena("R", zdaj: t(0))
        XCTAssertEqual(p.okvir(["R"], zdaj: t(1.0)), .nic)    // vrnitev po odsotnosti, a se prezgodaj
        XCTAssertEqual(p.okvir(["R"], zdaj: t(1.5)), .nic)
        XCTAssertEqual(p.okvir(["R"], zdaj: t(1.9)), .nic)
        XCTAssertTrue(jeSkeniraj(p.okvir(["R"], zdaj: t(2.0)), "R"))
    }

    /// Prisotna rumena se ne ponavlja (brez vrnitve).
    func testT8b_PrisotnaRumenaSeNePonavlja() {
        let p = SkenPrisotnost()
        _ = p.okvir(["R"], zdaj: t(0))
        p.rumena("R", zdaj: t(0))
        var s = 0.3
        while s < 8 {
            XCTAssertEqual(p.okvir(["R"], zdaj: t(s)), .nic, "ob \(s) s")
            s += 0.3
        }
    }

    // MARK: Luknje iz pregleda

    /// qa N1: prisotnost se osvezuje tudi, ko odlocanje ni dovoljeno (Checking..., rumena kartica z »Let in«, list, dialog), sicer bi
    /// prisotna zelena koda izgledala odsotna in dobila lazni »SAME TICKET AGAIN«.
    func testN1_PrisotnostSeOsvezujeTudiMedPremorom() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        var s = 0.3
        while s <= 5.0 {
            XCTAssertEqual(p.okvir(["X"], zdaj: t(s), dovoli: false), .nic, "ob \(s) s")
            s += 0.3
        }
        // Premor mine, koda je ves cas v kadru: nobene rdece in nobenega motorja; po koncu zelene samo rumeno obvestilo (ne steje).
        let u = p.okvir(["X"], zdaj: t(5.2))
        XCTAssertFalse(jeSkeniraj(u, "X"))
        XCTAssertEqual(pokazano(u)?.prikaz.barva, .rumeno)
        XCTAssertNil(pokazano(u)?.zavrnitev)
    }

    /// Vrnitev med premorom (list odprt) se NE izgubi: ko je odlocanje spet dovoljeno in je koda v kadru, dobi rdeco.
    func testVrnitevMedPremoromSeIzvedePoPremoru() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        XCTAssertEqual(p.okvir(["X"], zdaj: t(2.0), dovoli: false), .nic)   // vrnitev med premorom
        XCTAssertEqual(p.okvir(["X"], zdaj: t(2.1), dovoli: false), .nic)
        let u = p.okvir(["X"], zdaj: t(3.0))
        XCTAssertEqual(pokazano(u)?.prikaz.naslov, "SAME TICKET AGAIN")
    }

    /// Vrnitev zelene med 2 s zascite po drugi rdeci se ne izgubi (napadalec ne more priti noter, ker je rdeca pravkar prepisala zaslon).
    func testVrnitevZeleneMedBlokadoSeIzvedePoBlokadi() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        XCTAssertTrue(jeSkeniraj(p.okvir(["Z"], zdaj: t(3)), "Z"))
        p.rdecaOdlocitev("Z", zdaj: t(3), prikaz: SkenPrikaz(barva: .rdece, naslov: "REFUNDED"))
        XCTAssertEqual(p.okvir(["X"], zdaj: t(3.5)), .nic)    // X se vrne med blokado
        XCTAssertEqual(p.okvir(["X"], zdaj: t(4.0)), .nic)
        XCTAssertEqual(pokazano(p.okvir(["X"], zdaj: t(5.0)))?.prikaz.naslov, "SAME TICKET AGAIN")
    }

    /// Rocni »Let in« je zelena odlocitev: vrnitev kode = SAME TICKET AGAIN.
    func testRocniLetInJeZeleno() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["V1"], zdaj: t(0)), "V1"))
        p.rumena("V1", zdaj: t(0))
        drzi(p, "V1", od: 0.1, do: 4.0)   // koda ves cas v kadru (gumb »Let in« deluje samo, dokler je koda prisotna)
        p.zelena("V1", zdaj: t(4), imetnik: nil, serial: "s1", dogodekId: 7)   // vratar potrdi »Let in«
        XCTAssertEqual(p.okvir(["V1"], zdaj: t(4.1)), .nic)
        XCTAssertEqual(p.okvir(["V1"], zdaj: t(4.2)), .nic)
        let u = p.okvir(["V1"], zdaj: t(6))
        XCTAssertEqual(pokazano(u)?.prikaz.naslov, "SAME TICKET AGAIN")
        XCTAssertEqual(pokazano(u)?.zavrnitev?.serial, "s1")
    }

    /// Rumena kartica z »Let in« ne poteče sama (A4); rdeca ne prej kot 6 s in ne, dokler je koda prisotna.
    func testPotekKarticeRdeceInRumene() {
        let p = SkenPrisotnost()
        _ = p.okvir(["Z"], zdaj: t(0))
        p.rdecaOdlocitev("Z", zdaj: t(0), prikaz: SkenPrikaz(barva: .rdece, naslov: "X"))
        let rdeca = SkenPrikaz(barva: .rdece, naslov: "X")
        _ = p.okvir(["Z"], zdaj: t(6.5))
        XCTAssertFalse(p.karticaPotekla(rdeca, koda: "Z", odlocenoOb: t(0), zdaj: t(7.0)), "koda je se prisotna")
        XCTAssertTrue(p.karticaPotekla(rdeca, koda: "Z", odlocenoOb: t(0), zdaj: t(7.4)), "koda odsotna > 0,8 s in > 6 s")
        let letIn = SkenPrikaz.iz(SkenSodba(razlog: .staraKoda), qr: "q")
        XCTAssertFalse(p.karticaPotekla(letIn, koda: "q", odlocenoOb: t(0), zdaj: t(600)))
    }

    // MARK: A v3

    /// T12: vrzel 0,5 s pri 1,0 s -> zelena se konca najpozneje ob 1,5 s; X je se v kadru -> rumena »SAME TICKET STILL IN FRAME« (ne rdeca, ne motor).
    func testT12_VrzelKonecZeleneInRumena() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN", podnaslov: "ana")
        for i in 1...10 { XCTAssertEqual(p.okvir(["X"], zdaj: t(Double(i) / 10)), .nic) }   // do 1,0 s
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.2)), "prej kot 1,5 s ne")
        let u = p.okvir(["X"], zdaj: t(1.5))   // po vrzeli 0,5 s (< 0,8 s: se ni »odsotna«)
        guard let r = pokazano(u) else { return XCTFail("pricakovana rumena, dobil \(u)") }
        XCTAssertEqual(r.prikaz.barva, .rumeno)
        XCTAssertEqual(r.prikaz.naslov, "SAME TICKET STILL IN FRAME")
        XCTAssertEqual(r.prikaz.vrsta, .vKadru)
        XCTAssertNil(r.zavrnitev)
        XCTAssertTrue(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.5)), "zelena se konca ob 1,5 s")
        // Obvestilo se ne ponavlja; izgine, ko je koda odsotna.
        XCTAssertEqual(p.okvir(["X"], zdaj: t(1.6)), .nic)
        XCTAssertFalse(p.karticaPotekla(r.prikaz, koda: "X", odlocenoOb: t(1.5), zdaj: t(1.7)))
        XCTAssertTrue(p.karticaPotekla(r.prikaz, koda: "X", odlocenoOb: t(1.5), zdaj: t(2.5)), "koda odsotna > 0,8 s")
    }

    /// T13: zastoj branja 1,0-3,0 s (prekinitev seje), B kaze X od 2,0 s -> zelena ugasne, ob prvem branju po zastoju RDECA »SAME TICKET AGAIN«.
    func testT13_ZastojInPrekinitevPoVrnitviJeRdeca() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        for i in 1...10 { _ = p.okvir(["X"], zdaj: t(Double(i) / 10)) }
        p.prekinitev()   // seja kamere prekinjena ob 1,0 s: vse odlocene kode so odsotne
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN")
        XCTAssertTrue(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.6)), "zelena je ugasnila")
        let u = p.okvir(["X"], zdaj: t(3.0))   // prvo branje po zastoju
        XCTAssertEqual(pokazano(u)?.prikaz.naslov, "SAME TICKET AGAIN")
        XCTAssertEqual(pokazano(u)?.prikaz.barva, .rdece)
        XCTAssertEqual(pokazano(u)?.zavrnitev?.razlog, "same_again")
    }

    /// Prekinitev ne spremeni kode, ki se obdeluje (motor se je pravkar poklical).
    func testPrekinitevNePokvariKodeVObdelavi() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(0)), "X"))
        p.prekinitev()
        XCTAssertEqual(p.okvir(["X"], zdaj: t(0.5)), .nic, "med obdelavo se koda ne odloci znova")
    }

    /// T14: A-jeva zelena X v kadru + nova Z1 -> Z1 se odloci normalno (X se ne steje); dve neodlocheni kodi -> »One ticket at a time«, zelena ugasne.
    func testT14_ZelenaVKadruNiOvira_DveNeodlocheniStaNamig() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        drzi(p, "X", od: 0.1, do: 0.3)
        XCTAssertTrue(jeSkeniraj(p.okvir(["X", "Z1"], zdaj: t(0.4)), "Z1"), "nova koda ob spuscenih se odloci")
        p.zelena("Z1", zdaj: t(0.5), imetnik: "bojan", serial: "z1", dogodekId: 42)
        // Dve neodlocheni kodi (+ zelena X v kadru brez vrzeli): namig, zelena ugasne takoj.
        XCTAssertEqual(p.okvir(["X", "Z2", "Z3"], zdaj: t(0.5)), .namig)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN")
        XCTAssertTrue(p.karticaPotekla(k, koda: "Z1", odlocenoOb: t(0.5), zdaj: t(0.6)), "zelena takoj ugasne")
        XCTAssertNil(p.zapisi["Z2"])
        // Namig izgine, ko ni vec kod.
        let namig = SkenPrikaz.enaVstopnicaNaenkrat()
        XCTAssertFalse(p.karticaPotekla(namig, koda: nil, odlocenoOb: t(0.5), zdaj: t(0.9)))
        XCTAssertTrue(p.karticaPotekla(namig, koda: nil, odlocenoOb: t(0.5), zdaj: t(1.4)))
    }

    /// Prisotna rdeca koda ustavi odlocanje drugih kod.
    func testPrisotnaRdecaUstaviDrugeKode() {
        let p = SkenPrisotnost()
        _ = p.okvir(["Z"], zdaj: t(0))
        p.rdecaOdlocitev("Z", zdaj: t(0), prikaz: SkenPrikaz(barva: .rdece, naslov: "REFUNDED"))
        // 3 s kasneje (blokade ni vec) je Z se v kadru in pride nova koda Y: namig, brez odlocitve o Y.
        for i in 1...30 { _ = p.okvir(["Z"], zdaj: t(Double(i) / 10)) }
        XCTAssertEqual(p.okvir(["Z", "Y"], zdaj: t(3.1)), .namig)
        XCTAssertNil(p.zapisi["Y"])
    }

    /// T15: zakonit gost drzi X 6 s brez vrzeli -> zelena 2,5 s, nato rumena »still in frame«, nikoli rdeca.
    func testT15_ZakonitGostBrezVrzeliNikoliRdeca() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        var rdecih = 0, rumenih = 0
        for i in 1...60 {
            let u = p.okvir(["X"], zdaj: t(Double(i) / 10))
            if let r = pokazano(u) { if r.prikaz.barva == .rdece { rdecih += 1 } else { rumenih += 1 } }
            XCTAssertFalse(jeSkeniraj(u, "X"))
        }
        XCTAssertEqual(rdecih, 0)
        XCTAssertEqual(rumenih, 1)
    }

    /// A v3 #7: »SAME TICKET TWICE« kode ne zapise v spomin kot rdeco; ko je koda sama v kadru, gre v motor normalno (po 2 s zascite). Kartica se
    /// sprozi enkrat, ne vsak okvir.
    func testTwiceNeZapisePrazneRdece() {
        let p = SkenPrisotnost()
        var kartic = 0
        for i in 0..<20 {
            let u = p.okvir(["X", "X"], zdaj: t(Double(i) / 10))
            if let r = pokazano(u) {
                kartic += 1
                XCTAssertEqual(r.prikaz.naslov, "SAME TICKET TWICE")
                XCTAssertEqual(r.zavrnitev?.razlog, "same_twice")
            }
        }
        XCTAssertEqual(kartic, 1, "kartica TWICE se sprozi enkrat")
        XCTAssertNil(p.zapisi["X"], "koda ni zapisana kot rdeca")
        // Ena kopija: po zasciti (2 s od odlocitve ob 0 s) gre koda v motor.
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(5.0)), "X"))
    }

    /// A v3 #3: vrstica pri stevcih po zeleni.
    func testZadnjiLetInVrstica() {
        XCTAssertEqual(SkenPrikaz.zadnjiLetIn(imetnik: "ana", vip: "VIP · T1", ob: t(0), zdaj: t(12)),
                       "Last let in: ana · VIP · T1 · \(SkenPrikaz.casSekunde(t(0))) (12 s ago)")
        XCTAssertEqual(SkenPrikaz.zadnjiLetIn(imetnik: "ana", vip: nil, guestList: "Guest list · @host", ob: t(0), zdaj: t(5)),
                       "Last let in: ana · Guest list · @host · \(SkenPrikaz.casSekunde(t(0))) (5 s ago)")
        XCTAssertEqual(SkenPrikaz.zadnjiLetIn(imetnik: nil, vip: nil, ob: t(0), zdaj: t(700)),
                       "Last let in: \(SkenPrikaz.casSekunde(t(0)))")
    }

    /// A v3 #8: kartica, ki v 6 s sledi rdeci, ima vrstico »Previous scan: REFUSED (razlog) N s ago«.
    func testPrejsnjiSkenPo6s() {
        XCTAssertEqual(SkenPrikaz.prejsnjiSken(razlog: "REFUNDED", ob: t(0), zdaj: t(3)), "Previous scan: REFUSED (REFUNDED) 3 s ago")
        XCTAssertNil(SkenPrikaz.prejsnjiSken(razlog: "REFUNDED", ob: t(0), zdaj: t(6)))
    }

    // MARK: A v3.1 (I2, I3, I4, I5, N-b)

    /// T16 (I3): X v motor ob 0 s (streznik 1,2 s), X odsoten od 0,3 s, zelena ob 1,2 s, X ob 1,3 s -> RDECA »SAME TICKET AGAIN«.
    /// Odlocitev ne sme osveziti prisotnosti (zadnji pojav ostane ob 0,3 s).
    func testT16_OdlocitevNeOsveziPrisotnosti() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(0)), "X"))
        drzi(p, "X", od: 0.1, do: 0.3)                 // med »Checking…« X izgine ob 0,3 s
        p.zelena("X", zdaj: t(1.2), imetnik: "ana", serial: "s", dogodekId: 1)   // odgovor streznika ob 1,2 s
        XCTAssertFalse(p.jePrisotna("X", zdaj: t(1.2)), "koda je ze odsotna (zadnji pojav 0,3 s)")
        let u = p.okvir(["X"], zdaj: t(1.3))
        XCTAssertEqual(pokazano(u)?.prikaz.naslov, "SAME TICKET AGAIN")
        XCTAssertEqual(pokazano(u)?.prikaz.barva, .rdece)
        XCTAssertEqual(pokazano(u)?.zavrnitev?.razlog, "same_again")
    }

    /// I3: tudi rdeca in rumena odlocitev ne osvezita prisotnosti (rdeca: vrnitev ostane vrnitev).
    func testI3_RdecaInRumenaNeOsvezitaPrisotnosti() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["Z"], zdaj: t(0)), "Z"))
        p.rdecaOdlocitev("Z", zdaj: t(1.0), prikaz: SkenPrikaz(barva: .rdece, naslov: "REFUNDED"))
        XCTAssertFalse(p.jePrisotna("Z", zdaj: t(1.0)))
        XCTAssertEqual(pokazano(p.okvir(["Z"], zdaj: t(3.1)))?.prikaz.naslov, "REFUNDED")   // vrnitev: ista rdeca
        XCTAssertTrue(jeSkeniraj(p.okvir(["R"], zdaj: t(10)), "R"))
        p.rumena("R", zdaj: t(11.0))
        XCTAssertFalse(p.jePrisotna("R", zdaj: t(11.0)))
    }

    /// T17 (I5, A4): OLD CODE z »Let in«: koda zadnjic vidna ob 0,5 s, potrditev ob 4,0 s -> koda ni prisotna (gumb onemogocen); ce se X spet
    /// pojavi ob 4,1 s po vsiljeni potrditvi -> RDECA (vrnitev).
    func testT17_LetInSamoDokJeKodaPrisotna() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(0)), "X"))
        p.rumena("X", zdaj: t(0))
        drzi(p, "X", od: 0.1, do: 0.5)
        XCTAssertTrue(p.jePrisotna("X", zdaj: t(0.9)), "gumb »Let in« deluje, dokler je koda prisotna")
        XCTAssertFalse(p.jePrisotna("X", zdaj: t(4.0)), "po 0,8 s brez kode je gumb onemogocen")
        p.zelena("X", zdaj: t(4.0), imetnik: nil, serial: "s", dogodekId: 1)   // ce bi bil Let in vseeno izveden
        XCTAssertEqual(pokazano(p.okvir(["X"], zdaj: t(4.1)))?.prikaz.naslov, "SAME TICKET AGAIN")
    }

    /// T18 (I2): brez povezave, A drzi X do 1,0 s, B pokaze X od 1,31 s (vrzel 0,31 s) -> takoj rumena, 0 s zelene za B.
    func testT18_VrzelPo0_3sTakojRumena() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        drzi(p, "X", od: 0.1, do: 1.0)
        let u = p.okvir(["X"], zdaj: t(1.31))
        XCTAssertEqual(pokazano(u)?.prikaz.naslov, "SAME TICKET STILL IN FRAME")
        XCTAssertEqual(pokazano(u)?.prikaz.barva, .rumeno)
        XCTAssertNil(pokazano(u)?.zavrnitev)
        XCTAssertFalse(jeSkeniraj(u, "X"))
    }

    /// I4: rumena ob VSAKI vrnitvi po vrzeli (ne samo enkrat na odlocitev).
    func testI4_RumenaObVsakiVrnitvi() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        drzi(p, "X", od: 0.1, do: 1.0)
        XCTAssertEqual(pokazano(p.okvir(["X"], zdaj: t(1.4)))?.prikaz.naslov, "SAME TICKET STILL IN FRAME")   // 1. vrnitev (vrzel 0,4 s)
        drzi(p, "X", od: 1.5, do: 2.0)
        XCTAssertEqual(p.okvir(["X"], zdaj: t(2.05)), .nic, "brez vrzeli se ne ponovi")
        XCTAssertEqual(pokazano(p.okvir(["X"], zdaj: t(2.5)))?.prikaz.naslov, "SAME TICKET STILL IN FRAME")   // 2. vrnitev (vrzel 0,45 s)
    }

    /// I4: v koraku »vec kod«, ko so v kadru same zelene kode (tuja zelena), vrnitev tudi daje rumeno.
    func testI4_VecZelenihKodVKadru() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        zelena(p, "Y", ob: 0.2)
        drzi(p, "X", od: 0.3, do: 0.4)
        let u = p.okvir(["X", "Y"], zdaj: t(0.9))   // X se vrne po vrzeli 0,5 s, Y je v kadru brez vrzeli od 0,2 s ... (Y: vrzel 0,7 s)
        XCTAssertNotNil(pokazano(u), "rumena ali rdeca, ne tiho")
    }

    /// T19 (I4): A drzi X 0-3,0 s (rumena), C pokaze Y ob 2,8 s (zelena), A umakne X ob 3,0 s, B pokaze X ob 3,3 s -> rumena STILL IN FRAME
    /// (vrzel 0,3 s), kar zamenja C-jevo zeleno.
    func testT19_ZamenjavaPodTujoZeleno() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        drzi(p, "X", od: 0.1, do: 2.7)
        XCTAssertEqual(pokazano(p.okvir(["X"], zdaj: t(2.7)))?.prikaz.naslov, nil, "obvestilo je ze bilo pokazano ob 2,5 s")
        XCTAssertTrue(jeSkeniraj(p.okvir(["X", "Y"], zdaj: t(2.8)), "Y"))
        p.zelena("Y", zdaj: t(2.85), imetnik: "bojan", serial: "y", dogodekId: 1)
        drzi(p, "X", od: 2.9, do: 3.0)
        let u = p.okvir(["X"], zdaj: t(3.3))
        XCTAssertEqual(pokazano(u)?.prikaz.naslov, "SAME TICKET STILL IN FRAME")
        XCTAssertEqual(pokazano(u)?.prikaz.barva, .rumeno)
    }

    /// N-b: po »SAME TICKET TWICE« gre koda v motor sele, ko 0,8 s ni bilo dvojnega okvirja.
    func testNb_PoTwiceKodaGreVMotorSeleSPremorom() {
        let p = SkenPrisotnost()
        XCTAssertNotNil(pokazano(p.okvir(["X", "X"], zdaj: t(0))))
        for i in 1...25 { _ = p.okvir(["X", "X"], zdaj: t(Double(i) / 10)) }   // dvojni okvir traja do 2,5 s (kartica enkrat)
        XCTAssertEqual(p.okvir(["X"], zdaj: t(2.7)), .nic, "dvojni okvir je bil pred 0,2 s")
        XCTAssertEqual(p.okvir(["X"], zdaj: t(3.2)), .nic, "dvojni okvir je bil pred 0,7 s")
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(3.4)), "X"))
    }

    /// A4: vrnitve / TWICE med odprto kartico (dovoli = false, obvestila = true) se izvedejo, nove odlocitve ne.
    func testObvestilaMedOdprtoKarticoLetIn() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        drzi(p, "X", od: 0.1, do: 0.5)
        let u = p.okvir(["X"], zdaj: t(1.5), dovoli: false, obvestila: true)   // vrnitev po 1,0 s
        XCTAssertEqual(pokazano(u)?.prikaz.naslov, "SAME TICKET AGAIN")
        XCTAssertEqual(p.okvir(["N"], zdaj: t(5), dovoli: false, obvestila: true), .nic, "nova koda se med kartico ne odloci")
        XCTAssertNotNil(pokazano(p.okvir(["Q", "Q"], zdaj: t(6), dovoli: false, obvestila: true)), "TWICE se pokaze")
    }

    // MARK: Zadnji krog (N1, N2, N3)

    /// N1: koda odsotna od 0,3 do 1,3 s med preverjanjem (odlocitev ob 2,0 s), spet vidna od 1,3 s -> ob odlocitvi je koda prisotna (< 0,3 s od zadnjega
    /// pojava): vrzeli iz casa obdelave se ne prenesejo; v istem okvirju ni rdece ali rumene.
    func testN1_VrzelMedObdelavoSeNePrenese() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(0)), "X"))
        drzi(p, "X", od: 0.1, do: 0.3)
        drzi(p, "X", od: 1.3, do: 2.0)   // spet vidna od 1,3 s do odlocitve ob 2,0 s
        p.zelena("X", zdaj: t(2.0), imetnik: "ana", serial: "s", dogodekId: 1)
        XCTAssertTrue(p.jePrisotna("X", zdaj: t(2.0)))
        let u = p.okvir(["X"], zdaj: t(2.05))
        XCTAssertEqual(u, .nic, "ista predstavitev: brez rdece in rumene, \(u)")
        XCTAssertEqual(p.okvir(["X"], zdaj: t(2.1)), .nic)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN")
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(2.0), zdaj: t(2.2)))
    }

    /// T16 ostane: zadnji pojav 0,3 s, odlocitev 1,2 s (0,9 s nazaj) -> naslednji pojav je RDECA (testT16_… zgoraj); tu se vrzel 0,5 s (0,3 s do 0,8 s):
    /// odlocitev po zadnjem pojavu 0,5 s nazaj -> naslednji pojav je rumena (vrzel), ne zelena brez obvestila.
    func testN1b_VrzelTikPredOdlocitvijoDaRumeno() {
        let p = SkenPrisotnost()
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(0)), "X"))
        drzi(p, "X", od: 0.1, do: 0.3)
        p.zelena("X", zdaj: t(0.8), imetnik: "ana", serial: "s", dogodekId: 1)   // zadnji pojav 0,5 s nazaj
        XCTAssertEqual(pokazano(p.okvir(["X"], zdaj: t(0.85)))?.prikaz.naslov, "SAME TICKET STILL IN FRAME")
    }

    /// N2: med »Checking…« (obvestila izklopljena) se vrnitev ne izvede; takoj po odlocitvi se.
    func testN2_MedObdelavoBrezObvestilVrnitevPocaka() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        drzi(p, "X", od: 0.1, do: 0.3)
        XCTAssertTrue(jeSkeniraj(p.okvir(["Y"], zdaj: t(2.0)), "Y"))      // Y se obdeluje
        XCTAssertEqual(p.okvir(["X"], zdaj: t(2.1), dovoli: false, obvestila: false), .nic, "vrnitev med obdelavo pocaka")
        XCTAssertEqual(p.okvir(["X"], zdaj: t(2.2), dovoli: false, obvestila: false), .nic)
        p.zelena("Y", zdaj: t(2.3), imetnik: nil, serial: "y", dogodekId: 1)
        XCTAssertEqual(pokazano(p.okvir(["X"], zdaj: t(2.4)))?.prikaz.naslov, "SAME TICKET AGAIN", "takoj po odlocitvi")
    }

    /// N3: »Let in« je zavrnjen, ce je bil v zadnjih 0,8 s okvir z dvema kopijama iste kode.
    func testN3_LetInPoDvojnemOkvirju() {
        let p = SkenPrisotnost()
        XCTAssertNotNil(pokazano(p.okvir(["X", "X"], zdaj: t(0))))
        XCTAssertTrue(p.jeBilDvojniOkvir("X", zdaj: t(0.5)))
        XCTAssertFalse(p.jeBilDvojniOkvir("X", zdaj: t(0.9)))
        XCTAssertFalse(p.jeBilDvojniOkvir("Y", zdaj: t(0.1)))
        XCTAssertFalse(p.jeBilDvojniOkvir(nil, zdaj: t(0.1)))
    }

    func testPocisti() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        p.pocisti()
        XCTAssertTrue(jeSkeniraj(p.okvir(["X"], zdaj: t(0.1)), "X"))
    }

    // MARK: Kartice

    func testIstaVstopnicaZnovaPodnaslov() {
        let p = SkenPrikaz.istaVstopnicaZnova(spusceno: t(0), imetnik: "ana", zdaj: t(12.4))
        XCTAssertEqual(p.naslov, "SAME TICKET AGAIN")
        XCTAssertEqual(p.podnaslov, "Let in 12 s ago · \(SkenPrikaz.casSekunde(t(0))) · ana")
        let m = SkenPrikaz.istaVstopnicaZnova(spusceno: t(0), imetnik: nil, zdaj: t(185))
        XCTAssertEqual(m.podnaslov, "Let in 3 min ago · \(SkenPrikaz.casSekunde(t(0)))")
    }

    func testStaroPred() {
        XCTAssertEqual(SkenPrikaz.staroPred(t(0), zdaj: t(5)), "5 s ago")
        XCTAssertEqual(SkenPrikaz.staroPred(t(0), zdaj: t(59.9)), "59 s ago")
        XCTAssertEqual(SkenPrikaz.staroPred(t(0), zdaj: t(125)), "2 min ago")
        XCTAssertNil(SkenPrikaz.staroPred(t(0), zdaj: t(600)))
        XCTAssertNil(SkenPrikaz.staroPred(t(10), zdaj: t(0)))
    }

    /// »Dodatek«: ALREADY SCANNED ima poleg ure »N s ago«, ce je sken mlajsi od 10 min.
    func testAlreadyScannedImaStarostSkena() {
        let mlad = SkenPrikaz.iz(SkenSodba(razlog: .zeUporabljenaLokalno, serial: "s", kdaj: t(0)), qr: "q", zdaj: t(30))
        XCTAssertTrue(mlad.podnaslov.hasSuffix(" · 30 s ago"), mlad.podnaslov)
        let star = SkenPrikaz.iz(SkenSodba(razlog: .zeUporabljena, serial: "s", kdaj: t(0)), qr: "q", zdaj: t(700))
        XCTAssertFalse(star.podnaslov.contains("ago"), star.podnaslov)
        XCTAssertFalse(mlad.podnaslov.contains(". · "), "brez pike pred » · «: \(mlad.podnaslov)")
    }

    func testPokazanoZnova() {
        let p = SkenPrikaz(barva: .rdece, naslov: "X", podnaslov: "a").pokazanoZnova()
        XCTAssertEqual(p.podnaslov, "a · Shown again")
        XCTAssertEqual(SkenPrikaz(barva: .rdece, naslov: "X").pokazanoZnova().podnaslov, "Shown again")
    }
}
