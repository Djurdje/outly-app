import XCTest
import Foundation
@testable import Outly

// Shramba zavrnjenih skenov (backend issue #444 B), cista logika brez SkenSeja: zapis z diska, brisanje po oknu / 24 h / odjavi, brez surove kode.

@MainActor
final class SkenZavrnjeniShrambaTests: XCTestCase {
    private var mapa: URL!
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    override func setUp() async throws {
        mapa = FileManager.default.temporaryDirectory.appendingPathComponent("outly-zav-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: mapa, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: mapa) }

    func testShrambaObrezePo24hInPoOknu() async {
        let disk = SkenDisk(mapa: mapa)
        let sh = SkenZavrnjeniShramba(disk: disk, klub: 1, zdaj: t0)
        sh.dodaj(SkenZavrnjen(ob: t0.addingTimeInterval(-25 * 3600), razlog: "invalid", dogodekId: 42))      // starejsi od 24 h
        sh.dodaj(SkenZavrnjen(ob: t0.addingTimeInterval(-3600), razlog: "already_used", dogodekId: 42))
        sh.dodaj(SkenZavrnjen(ob: t0.addingTimeInterval(-3600), razlog: "already_used", dogodekId: 43))      // dogodek 43 je zapustil okno
        sh.dodaj(SkenZavrnjen(ob: t0.addingTimeInterval(-7200), razlog: "invalid"))                          // brez dogodka, pred oknom
        sh.dodaj(SkenZavrnjen(ob: t0.addingTimeInterval(-600), razlog: "invalid"))                           // brez dogodka, v oknu
        XCTAssertEqual(sh.zapisi.count, 5)

        // Seznam dogodkov se ni znan: samo 24 h.
        sh.obrezi(zdaj: t0, aktivni: [], odKdaj: nil, poznaDogodke: false)
        XCTAssertEqual(sh.zapisi.count, 4)

        let odKdaj = t0.addingTimeInterval(-3600 - 1800)   // okno najzgodnejsega aktivnega dogodka se je odprlo pred 1,5 h
        XCTAssertEqual(sh.stevilo(aktivni: [42], odKdaj: odKdaj), 2)                  // 42 + brez dogodka v oknu
        sh.obrezi(zdaj: t0, aktivni: [42], odKdaj: odKdaj, poznaDogodke: true)
        XCTAssertEqual(sh.zapisi.count, 2)
        XCTAssertEqual(Set(sh.zapisi.map { $0.dogodekId ?? -1 }), [42, -1])

        // Noben dogodek ni vec aktiven: pobrise se tudi zapis brez dogodka.
        sh.obrezi(zdaj: t0, aktivni: [], odKdaj: nil, poznaDogodke: true)
        XCTAssertTrue(sh.zapisi.isEmpty)
        await sh.pocakajZapis()
        XCTAssertNil(disk.surovo(SkenDisk.imeZavrnjenih(klub: 1)))
    }

    func testShrambaPrebereZDiskaInPrikazeNajnovejseZgoraj() async throws {
        let disk = SkenDisk(mapa: mapa)
        let sh = SkenZavrnjeniShramba(disk: disk, klub: 1, zdaj: t0)
        for i in 0..<250 { sh.dodaj(SkenZavrnjen(ob: t0.addingTimeInterval(Double(i)), razlog: "invalid", dogodekId: 42)) }
        await sh.pocakajZapis()
        let nova = SkenZavrnjeniShramba(disk: disk, klub: 1, zdaj: t0.addingTimeInterval(300))
        XCTAssertEqual(nova.zapisi.count, 250)
        XCTAssertEqual(nova.stevilo(aktivni: [42], odKdaj: nil), 250)
        let prikaz = nova.zaPrikaz(aktivni: [42], odKdaj: nil)
        XCTAssertEqual(prikaz.count, 200)                                       // najvec 200
        XCTAssertEqual(try XCTUnwrap(prikaz.first).ob, t0.addingTimeInterval(249))            // najnovejsi zgoraj
        XCTAssertEqual(try XCTUnwrap(prikaz.last).ob, t0.addingTimeInterval(50))
        // Drug klub ima svojo datoteko.
        XCTAssertTrue(SkenZavrnjeniShramba(disk: disk, klub: 2, zdaj: t0).zapisi.isEmpty)
    }

    /// Zadnji zmaga: veliko zaporednih dodajanj se zapise v locenem opravilu in na disku je koncno stanje.
    func testZapisJeLocenInZadnjiZmaga() async throws {
        let disk = SkenDisk(mapa: mapa)
        let sh = SkenZavrnjeniShramba(disk: disk, klub: 1, zdaj: t0)
        for i in 0..<30 { sh.dodaj(SkenZavrnjen(ob: t0.addingTimeInterval(Double(i)), razlog: "invalid")) }
        await sh.pocakajZapis()
        XCTAssertEqual(SkenZavrnjeniShramba(disk: disk, klub: 1, zdaj: t0.addingTimeInterval(60)).zapisi.count, 30)
        XCTAssertTrue(sh.zapisUspel)
    }

    func testPokvarjenZapisNePodreBranja() throws {
        let disk = SkenDisk(mapa: mapa)
        disk.zapisiSurovo(Data(#"[{"id":"x","razlog":"void"},{"ob":"ni-datum"}]"#.utf8), SkenDisk.imeZavrnjenih(klub: 1))
        let sh = SkenZavrnjeniShramba(disk: disk, klub: 1)
        XCTAssertEqual(try XCTUnwrap(sh.zapisi.first).razlog, "void")
    }

    /// Odjava / odvzem dostopa: shramba je prazna in datoteke ni.
    func testPobrisiVse() async {
        let disk = SkenDisk(mapa: mapa)
        let sh = SkenZavrnjeniShramba.deljena(disk: disk, klub: 1)
        sh.dodaj(SkenZavrnjen(ob: Date(), razlog: "invalid", imetnik: "ana"))
        await sh.pocakajZapis()
        XCTAssertNotNil(disk.surovo(SkenDisk.imeZavrnjenih(klub: 1)))
        SkenZavrnjeniShramba.pocistiVse(disk: disk)
        await sh.pocakajZapis()
        XCTAssertTrue(sh.zapisi.isEmpty)
        XCTAssertNil(disk.surovo(SkenDisk.imeZavrnjenih(klub: 1)))
    }

    /// S3: cistilo na disku brez seje (SkenPredpriprava.pocistiStare ga poklice): datoteka, nespremenjena > 24 h, gre stran; sicer
    /// se obrezejo zapisi, starejsi od 24 h; prazna datoteka gre stran.
    func testPocistiStareDatoteke() throws {
        let disk = SkenDisk(mapa: mapa)
        let zdaj = Date()
        // 1) stara datoteka (mtime > 24 h)
        let a = SkenZavrnjen(ob: zdaj.addingTimeInterval(-3600), razlog: "invalid", imetnik: "ana")
        disk.zapisi([a], SkenDisk.imeZavrnjenih(klub: 1))
        try FileManager.default.setAttributes([.modificationDate: zdaj.addingTimeInterval(-25 * 3600)],
                                              ofItemAtPath: mapa.appendingPathComponent(SkenDisk.imeZavrnjenih(klub: 1)).path)
        // 2) sveza datoteka s starim in svezim zapisom
        let star = SkenZavrnjen(ob: zdaj.addingTimeInterval(-30 * 3600), razlog: "invalid", imetnik: "ana")
        let sveze = SkenZavrnjen(ob: zdaj.addingTimeInterval(-600), razlog: "void", imetnik: "bojan")
        disk.zapisi([star, sveze], SkenDisk.imeZavrnjenih(klub: 2))
        // 3) sveza datoteka samo s starimi zapisi
        disk.zapisi([star], SkenDisk.imeZavrnjenih(klub: 3))
        // 4) sveza datoteka brez starih zapisov: ostane
        disk.zapisi([sveze], SkenDisk.imeZavrnjenih(klub: 4))

        SkenZavrnjeniShramba.pocistiStareDatoteke(disk: disk, zdaj: zdaj)

        XCTAssertNil(disk.surovo(SkenDisk.imeZavrnjenih(klub: 1)), "datoteka starejsa od 24 h")
        XCTAssertEqual(disk.preberi([SkenZavrnjen].self, SkenDisk.imeZavrnjenih(klub: 2))?.map { $0.imetnik }, ["bojan"])
        XCTAssertNil(disk.surovo(SkenDisk.imeZavrnjenih(klub: 3)), "same stari zapisi")
        XCTAssertEqual(disk.preberi([SkenZavrnjen].self, SkenDisk.imeZavrnjenih(klub: 4))?.count, 1)
    }

    /// S3: SkenPredpriprava.pocistiStare (ob zagonu aplikacije, brez seje) obreze tudi zavrnjene skene.
    func testPredpripravaPocistiStareObrezeZavrnjene() throws {
        let disk = SkenDisk(mapa: mapa)
        let zdaj = Date()
        disk.zapisi([SkenZavrnjen(ob: zdaj.addingTimeInterval(-30 * 3600), razlog: "invalid", imetnik: "ana"),
                     SkenZavrnjen(ob: zdaj.addingTimeInterval(-60), razlog: "void", imetnik: "bojan")], SkenDisk.imeZavrnjenih(klub: 7))
        SkenPredpriprava.pocistiStare(disk: disk, neposlani: [], zdaj: zdaj)
        XCTAssertEqual(disk.preberi([SkenZavrnjen].self, SkenDisk.imeZavrnjenih(klub: 7))?.map { $0.imetnik }, ["bojan"])
        SkenPredpriprava.pocistiStare(disk: disk, neposlani: [], zdaj: zdaj.addingTimeInterval(25 * 3600))
        XCTAssertNil(disk.surovo(SkenDisk.imeZavrnjenih(klub: 7)), "ob naslednjem cistilu (> 24 h) gre stran")
    }

    func testNaslovi() {
        XCTAssertEqual(SkenRazlogZavrnitve.iz(.zeUporabljena), "already_used")
        XCTAssertEqual(SkenRazlogZavrnitve.iz(.neveljavna), "invalid")
        XCTAssertEqual(SkenRazlogZavrnitve.izStreznika("nekaj_novega", privzeto: "refused"), "refused")
        XCTAssertEqual(SkenRazlogZavrnitve.izStreznika("wrong_club", privzeto: "refused"), "wrong_club")
        XCTAssertEqual(SkenRazlogZavrnitve.naslov("wrong_club"), String(localized: "WRONG CLUB"))
        XCTAssertEqual(SkenRazlogZavrnitve.naslov("karkoli"), String(localized: "REFUSED"))
    }
}
