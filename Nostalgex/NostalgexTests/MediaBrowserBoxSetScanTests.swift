import XCTest
@testable import Nostalgex

/// I-148: with Jellyfin's "group movies into collections" on, the library scan got each
/// collection back as one BoxSet instead of its films, and dropped them all. The scan query
/// (Jellyfin and Emby both use it) must ask the server not to collapse.
final class MediaBrowserBoxSetScanTests: XCTestCase {
    func testTheScanAsksTheServerNotToCollapseCollections() {
        let items = MediaBrowserPaging.scanQuery(userId: "u", parentId: "lib", includeItemTypes: "Movie", start: 400, limit: 200)
        let q = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["CollapseBoxSetItems"], "false")
        XCTAssertEqual(q["Recursive"], "true")
        XCTAssertEqual(q["ParentId"], "lib")
        XCTAssertEqual(q["IncludeItemTypes"], "Movie")
        XCTAssertEqual(q["StartIndex"], "400")
        XCTAssertEqual(q["Limit"], "200")
        XCTAssertEqual(q["Fields"], JellyfinAPIService.scanFields)
    }
}
