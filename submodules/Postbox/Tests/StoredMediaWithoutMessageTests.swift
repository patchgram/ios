import Foundation
import XCTest
@testable import Postbox

/// `storeMediaIfNotPresent` keeps a media no message carries (a custom emoji chosen for a setting), for `getMedia`.
final class StoredMediaWithoutMessageTests: XCTestCase {
    func testItIsFoundByIdAlsoAfterAReopen() {
        let fixture = PostboxFixture(name: "StoredMediaWithoutMessageTests")
        defer {
            fixture.close()
        }
        let media = FixtureMedia(id: MediaId(namespace: 1, id: 42), label: "emoji")
        let before = fixture.transaction { transaction -> Bool in
            return transaction.getMedia(media.id!) != nil
        }
        XCTAssertEqual(before, false)
        fixture.transaction { transaction in
            transaction.storeMediaIfNotPresent(media: media)
        }
        fixture.reopen()
        let stored = fixture.transaction { transaction -> String? in
            return (transaction.getMedia(media.id!) as? FixtureMedia)?.label
        }
        XCTAssertEqual(stored, "emoji")
    }
}
