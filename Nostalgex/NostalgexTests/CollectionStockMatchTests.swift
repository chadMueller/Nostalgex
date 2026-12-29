import XCTest
@testable import Nostalgex

/// The "Exists: CH N NAME" name match on a server collection. The same cases run on the web
/// tuner (scripts/nostalgex-collections-smoke.mjs) and, through the vectors the web engine
/// writes (roku/tests/gen-collections.mjs), on Roku and Android.
final class CollectionStockMatchTests: XCTestCase {

    private func item(_ key: String, source: LibrarySource) -> PlexMediaItem {
        PlexMediaItem(
            id: key, title: key, artist: nil, episodeTitle: nil, seTag: nil,
            summary: "", year: 1985, originallyAvailableAt: nil, contentRating: nil,
            duration: 4, ratingKey: key, partKey: nil, container: nil,
            videoCodec: nil, audioCodec: nil, videoProfile: nil, bitrate: nil,
            genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: nil, imdbID: nil, librarySource: source
        )
    }

    private func videos(_ n: Int) -> [PlexMediaItem] { (1...n).map { item("v\($0)", source: .musicVideo) } }
    private func films(_ n: Int) -> [PlexMediaItem] { (1...n).map { item("m\($0)", source: .movie) } }

    // Names as in channels.json, in its order.
    private let lineup: [CollectionStockMatch.Entry] = [
        .init(name: "90s sitcoms", label: "CH 5 90S SITCOMS"),
        .init(name: "80s sitcoms", label: "CH 20 80S SITCOMS"),
        .init(name: "the 80s", label: "CH 132 THE 80S"),
        .init(name: "the 90s", label: "CH 133 THE 90S"),
    ]

    func testMusicVideosNamedForADecadeDoNotMatchAFilmOrTVChannel() {
        XCTAssertNil(CollectionStockMatch.label(title: "80's", items: videos(3), in: lineup))
        XCTAssertNil(CollectionStockMatch.label(title: "90's", items: videos(3), in: lineup))
    }

    func testAFilmCollectionWithTheSameNameStillMatches() {
        XCTAssertEqual(CollectionStockMatch.label(title: "80's Films", items: films(3), in: lineup),
                       "CH 20 80S SITCOMS")
    }

    func testASetThatIsOnlyPartlyMusicVideosStillMatches() {
        XCTAssertEqual(CollectionStockMatch.label(title: "80's Mix", items: videos(2) + films(1), in: lineup),
                       "CH 20 80S SITCOMS")
    }
}
