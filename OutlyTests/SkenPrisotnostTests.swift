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
        XCTAssertEqual(p.okvir(["X"], zdaj: t(0.5)), .nic)   // zadnji pojav
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN", podnaslov: "ana")
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.4)))
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.49)))
        XCTAssertTrue(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.5)))
    }

    /// Zelena ne izgine prej kot 1,5 s, tudi ce koda takoj izgine; in ne, dokler je koda prisotna (do najvec 4 s).
    func testT3b_ZelenaOstaneDokJeKodaPrisotna() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN")
        XCTAssertEqual(p.okvir(["X"], zdaj: t(0.5)), .nic)
        XCTAssertEqual(p.okvir(["X"], zdaj: t(1.2)), .nic)   // presledek 0,7 s < 0,8 s: koda je se prisotna
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(1.6)))   // pojav pred 0,4 s
        XCTAssertTrue(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(2.3)))    // odsotna 1,1 s
    }

    // MARK: T4

    /// T4: X zelena ob 0 s, v kadru neprekinjeno 10 s -> zelena skrita ob 4 s, nobene nove odlocitve, nobene rdece.
    func testT4_PrisotnaKodaNeSprozaNicJeZelenaSkritaPo4s() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN", podnaslov: "ana")
        for i in 1...100 {
            let s = Double(i) / 10
            XCTAssertEqual(p.okvir(["X"], zdaj: t(s)), .nic, "okvir ob \(s) s")
            XCTAssertEqual(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(s)), s >= 4.0, "kartica ob \(s) s")
        }
    }

    /// Z VIP ali guest list oznako najpozneje 6 s.
    func testT4b_ZVipOznakoNajpozneje6s() {
        let p = SkenPrisotnost()
        zelena(p, "X", ob: 0)
        let k = SkenPrikaz(barva: .zeleno, naslov: "WELCOME IN", vip: "VIP · T1")
        _ = p.okvir(["X"], zdaj: t(5.9))
        XCTAssertFalse(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(5.9)))
        XCTAssertTrue(p.karticaPotekla(k, koda: "X", odlocenoOb: t(0), zdaj: t(6.0)))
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
        XCTAssertTrue(p.namigVeljaDo(t(1.0)))
        XCTAssertFalse(p.namigVeljaDo(t(1.6)))
        XCTAssertNil(p.zapisi["X"], "dve razlicni kodi: nobene odlocitve")
        let u = p.okvir(["X", "X"], zdaj: t(5))
        guard let r = pokazano(u) else { return XCTFail("pricakovana rdeca, dobil \(u)") }
        XCTAssertEqual(r.prikaz.naslov, "SAME TICKET TWICE")
        XCTAssertEqual(r.prikaz.barva, .rdece)
        XCTAssertEqual(r.zavrnitev?.razlog, "same_twice")
        // Dokler sta kopiji v kadru, se kartica ne ponavlja (tudi po blokadi).
        XCTAssertEqual(p.okvir(["X", "X"], zdaj: t(5.03)), .nic)
        XCTAssertEqual(p.okvir(["X", "X"], zdaj: t(8)), .nic)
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
        // Premor mine, koda je ves cas v kadru: nobene rdece.
        XCTAssertEqual(p.okvir(["X"], zdaj: t(5.2)), .nic)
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
        p.zelena("V1", zdaj: t(4), imetnik: nil, serial: "s1", dogodekId: 7)   // vratar potrdi »Let in«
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
    }

    func testPokazanoZnova() {
        let p = SkenPrikaz(barva: .rdece, naslov: "X", podnaslov: "a").pokazanoZnova()
        XCTAssertEqual(p.podnaslov, "a · Shown again")
        XCTAssertEqual(SkenPrikaz(barva: .rdece, naslov: "X").pokazanoZnova().podnaslov, "Shown again")
    }
}
