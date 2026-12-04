import XCTest
import Foundation
@testable import Outly

/// Strezba VIP miz in vloga bartender sta odstranjeni (4. 12. 2026): stari backend / star shranjen Me / star push
/// ne smejo podreti aplikacije.
@MainActor
final class StrezbaTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    func testMeSStarimPoljemStrezbeSeDekodiraInPrezivi() throws {
        let me = try decode(Me.self, #"{"id": 1, "email": "a@b.si", "username": "u", "pending_table_service": 3, "club_role": "bartender"}"#)
        let nazaj = try JSONDecoder().decode(Me.self, from: JSONEncoder().encode(me))
        XCTAssertEqual(nazaj, me)
        XCTAssertFalse(me.canManageClub)
    }

    func testObstojecClanBartenderSeIzpisePrikazano() throws {
        let clan = try decode(TeamMember.self, #"{"user_id": 1, "role": "bartender"}"#)
        XCTAssertEqual(clan.roleLabel, String(localized: "Bartender"))
        let vabilo = try decode(MyInvite.self, #"{"id": 1, "role": "bartender"}"#)
        XCTAssertEqual(vabilo.roleLabel, String(localized: "Bartender"))
    }

    func testStarPushStrezbeNimaCilja() {
        let info: [AnyHashable: Any] = ["outly": ["type": "table_service", "id": 4]]
        XCTAssertNil(PushCilj(userInfo: info))
    }
}
