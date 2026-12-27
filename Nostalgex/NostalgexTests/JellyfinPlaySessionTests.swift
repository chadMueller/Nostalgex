import XCTest
@testable import Nostalgex

/// The hand-built Jellyfin HLS stream carries a real `PlaySessionId`, as Emby's does.
///
/// GitHub #396: Silo, a server that copies Jellyfin's API, refuses a master playlist with no
/// `PlaySessionId` (HTTP 400), so every HEVC title there, which goes through this fallback,
/// failed with "Jellyfin answered HTTP 400". Jellyfin itself plays with or without one; its
/// own TranscodingUrl always has one. Everything else on the URL is unchanged: fMP4 segments
/// only (HEVC copied into TS plays sound over a black picture), so no second profile.
final class JellyfinPlaySessionTests: XCTestCase {

    private let jellyfin = JellyfinAPIService(serverURL: "http://jelly.local:8096", accessToken: "TKN", userId: "u1")

    private func item(codec: String = "hevc") -> PlexMediaItem {
        PlexMediaItem(
            id: "4242", title: "Test", artist: nil, episodeTitle: nil, seTag: nil,
            summary: "", year: 2001, originallyAvailableAt: nil, contentRating: nil,
            duration: 100, ratingKey: "4242", partKey: "mediasource_4242", container: "mkv",
            videoCodec: codec, audioCodec: "aac", videoProfile: nil, bitrate: 3_200,
            genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil,
            viewCount: 0, addedAt: 0, studio: nil, tmdbID: nil, imdbID: nil,
            librarySource: .movie
        )
    }

    private func query(_ url: URL) -> [URLQueryItem] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    private func sessions(in url: URL) -> [String?] {
        query(url).filter { $0.name == "PlaySessionId" }.map(\.value)
    }

    func testTheHandBuiltStreamCarriesTheSessionItWasGiven() throws {
        let url = try XCTUnwrap(jellyfin.buildTranscodeURL(for: item(), sessionID: "sess-1"))
        let c = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(c.path, "/Videos/4242/master.m3u8")
        XCTAssertEqual(sessions(in: url), ["sess-1"], "exactly one, with the value the caller will stop")
        let names = query(url).map(\.name)
        XCTAssertEqual(names, ["MediaSourceId", "api_key", "DeviceId", "PlaySessionId", "VideoCodec", "AudioCodec",
                               "VideoBitrate", "MaxWidth", "TranscodingMaxAudioChannels", "SegmentContainer", "ApiKey"],
                       "the same request as before, with the session added and nothing else")
        let q = Dictionary(query(url).map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(q["MediaSourceId"], "mediasource_4242")
        XCTAssertEqual(q["api_key"], "TKN")
        XCTAssertEqual(q["ApiKey"], "TKN")
        XCTAssertEqual(q["SegmentContainer"], "mp4", "fMP4 only: HEVC in TS is sound over black")
        XCTAssertEqual(q["AudioCodec"], "aac,ac3,eac3,mp3")
        XCTAssertNil(q["StartTimeTicks"], "the player seeks")
    }

    /// The protocol entry point is what any caller without its own id reaches.
    func testTheProtocolEntryPointNeverSendsAnEmptySession() throws {
        let backend: any MediaBackend = jellyfin
        let a = try XCTUnwrap(backend.buildTranscodeURL(for: item()))
        let b = try XCTUnwrap(backend.buildTranscodeURL(for: item()))
        let first = try XCTUnwrap(sessions(in: a).first ?? nil)
        XCTAssertFalse(first.isEmpty)
        XCTAssertNotEqual(sessions(in: a), sessions(in: b), "each stream is its own session")
    }

    /// Loopback port 9 refuses the PlaybackInfo POST at once, which sends the resolver down
    /// the hand-built fallback. The id it reports must be the one on the URL, so the channel
    /// change that follows stops this encode.
    func testThePlaybackInfoFallbackReportsTheSessionOnItsURL() async throws {
        let offline = JellyfinAPIService(serverURL: "http://127.0.0.1:9", accessToken: "k", userId: "u")
        let resolved = await offline.resolveTranscodePlayback(for: item())
        let resolution = try XCTUnwrap(resolved)
        XCTAssertFalse(resolution.isDirectPlay)
        let reported = try XCTUnwrap(resolution.playSessionId)
        XCTAssertFalse(reported.isEmpty)
        XCTAssertEqual(sessions(in: resolution.url), [reported])
    }
}
