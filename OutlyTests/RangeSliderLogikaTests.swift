import XCTest
@testable import Outly

/// Drsnik z dvema rocajema: izbira rocaja, meje, korak za VoiceOver (cista logika, brez SwiftUI).
@MainActor
final class RangeSliderLogikaTests: XCTestCase {
    private typealias L = RangeSliderLogika

    func testRocajaNarazenIzberemoPoBliznini() {
        XCTAssertEqual(L.izberi(dotikX: 20, xSpodnji: 10, xZgornji: 200, premik: 0), .spodnji)
        XCTAssertEqual(L.izberi(dotikX: 190, xSpodnji: 10, xZgornji: 200, premik: 0), .zgornji)
    }

    func testPrekritaRocajaOdlocaSmerPoteza() {
        // Oba na desnem robu: poteg v levo premakne spodnjega, v desno zgornjega, brez premika nic.
        XCTAssertEqual(L.izberi(dotikX: 300, xSpodnji: 300, xZgornji: 300, premik: -10), .spodnji)
        XCTAssertEqual(L.izberi(dotikX: 300, xSpodnji: 300, xZgornji: 300, premik: 10), .zgornji)
        XCTAssertNil(L.izberi(dotikX: 300, xSpodnji: 300, xZgornji: 300, premik: 1))
    }

    func testNastaviNikoliNePrestopiDrugegaRocaja() {
        let a = L.nastavi(.spodnji, nova: 80, spodnji: 10, zgornji: 50)
        XCTAssertEqual(a.spodnji, 50); XCTAssertEqual(a.zgornji, 50)
        let b = L.nastavi(.zgornji, nova: 5, spodnji: 10, zgornji: 50)
        XCTAssertEqual(b.spodnji, 10); XCTAssertEqual(b.zgornji, 10)
    }

    func testVrednostJeVMejahInNaKoraku() {
        XCTAssertEqual(L.vrednost(zaX: -50, usable: 100, range: 0...100, step: 1), 0)
        XCTAssertEqual(L.vrednost(zaX: 500, usable: 100, range: 0...100, step: 1), 100)
        XCTAssertEqual(L.vrednost(zaX: 50.4, usable: 100, range: 16...60, step: 1), 38)
    }

    func testKorakZaVoiceOver() {
        let r = 0.0...100.0
        var v = L.korak(.zgornji, smer: 1, spodnji: 10, zgornji: 100, range: r, step: 1)
        XCTAssertEqual(v.zgornji, 100)                       // ne cez zgornjo mejo
        v = L.korak(.spodnji, smer: -1, spodnji: 0, zgornji: 100, range: r, step: 1)
        XCTAssertEqual(v.spodnji, 0)                         // ne pod spodnjo mejo
        v = L.korak(.spodnji, smer: 1, spodnji: 49, zgornji: 49, range: r, step: 1)
        XCTAssertEqual(v.spodnji, 49)                        // ne preko zgornjega rocaja
        v = L.korak(.zgornji, smer: -1, spodnji: 20, zgornji: 20, range: r, step: 1)
        XCTAssertEqual(v.zgornji, 20)
        v = L.korak(.zgornji, smer: -1, spodnji: 20, zgornji: 40, range: r, step: 5)
        XCTAssertEqual(v.zgornji, 35)
    }
}
