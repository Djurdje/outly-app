import XCTest
import Foundation
@testable import Outly

// Napake klica analize dogodka (backend #445, issue #444 D3v2): 404 / 403 = ni na voljo, 503 `analytics_busy` / `analytics_timeout` =
// zasedeno z odmikom (Retry-After 5 / 30 s), vse drugo sporocilo; zaslon ne odpove in ob napaki po uspehu obdrzi prejsnje podatke.

@MainActor
final class EventAnalizaNapakeTests: XCTestCase {
    private func razvrsti(_ e: Error) -> EventTicketsView.AnalizaNapaka { EventTicketsView.razvrstiNapakoAnalize(e) }

    func testNedostopna() {
        XCTAssertEqual(razvrsti(APIError.requestFailed(404, #"{"error":"Event not found."}"#)), .nedostopna)
        XCTAssertEqual(razvrsti(APIError.requestFailed(403, "Forbidden.")), .nedostopna)
    }

    func testZasedenoImaOdmik() {
        XCTAssertEqual(razvrsti(APIError.requestFailed(503, #"{"error":"analytics_timeout"}"#)), .zasedeno(cakaj: 30))
        XCTAssertEqual(razvrsti(APIError.requestFailed(503, #"{"error":"analytics_busy"}"#)), .zasedeno(cakaj: 5))
        XCTAssertEqual(razvrsti(APIError.requestFailed(503, "")), .zasedeno(cakaj: 30))
    }

    func testDrugeNapakeImajoSporocilo() {
        if case .druga(let s) = razvrsti(URLError(.notConnectedToInternet)) { XCTAssertFalse(s.isEmpty) } else { XCTFail("pricakovana napaka s sporocilom") }
        if case .druga = razvrsti(APIError.requestFailed(500, "")) {} else { XCTFail("500 je navadna napaka") }
    }
}
