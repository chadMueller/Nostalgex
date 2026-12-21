import XCTest
@testable import Nostalgex

/// #382: every Plex stream asks for `subtitles=none`. With `auto` Plex burned in a forced or
/// previously picked ASS track, which turned the HEVC remux from a copy into a re-encode
/// (measured on two 1080p HEVC MKVs, 2026-12-21). Each variant is built from the base query,
/// so each must still say `none`, exactly once.
final class PlexSubtitlesNoneTests: XCTestCase {
    private func item(width: Int, height: Int, dovi: Int?, compat: Int?, bitrate: Int, audioStreamID: Int?) -> PlexMediaItem {
        PlexMediaItem(id: "1", title: "Synthetic", artist: nil, episodeTitle: nil, seTag: nil, summary: "", year: 2020,
          originallyAvailableAt: nil, contentRating: nil, duration: 100, ratingKey: "1", partKey: "/part",
          container: "mkv", videoCodec: "hevc", audioCodec: "eac3", videoProfile: "main 10", bitrate: bitrate,
          genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil, viewCount: 0, addedAt: 0,
          studio: nil, tmdbID: nil, imdbID: nil, librarySource: .movie,
          videoBitDepth: 10, doviProfile: dovi, videoWidth: width, videoHeight: height,
          audioChannelCount: 6, doviCompatibilityID: compat, audioStreamID: audioStreamID)
    }
    private var hd: PlexMediaItem { item(width: 1920, height: 960, dovi: nil, compat: nil, bitrate: 2184, audioStreamID: nil) }
    private var uhd: PlexMediaItem { item(width: 3840, height: 2160, dovi: 8, compat: 1, bitrate: 15000, audioStreamID: 22) }

    private func baseURL(_ i: PlexMediaItem) throws -> URL {
        var c = try XCTUnwrap(URLComponents(string: "http://192.0.2.79:32400/video/:/transcode/universal/start.m3u8"))
        c.queryItems = PlexAPIService.transcodeQueryItems(for: i, sessionID: "s", offsetSeconds: 600, isLocal: true,
                                                          quality: .auto, token: "t", clientID: "c", hevcCapable: true)
        return try XCTUnwrap(c.url)
    }
    private func assertSubtitlesNone(_ url: URL, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let values = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            .filter { $0.name == "subtitles" }.map(\.value)
        XCTAssertEqual(values, ["none"], label, file: file, line: line)
    }

    func testTheBaseRequestAsksForNoSubtitles() throws {
        for (i, label) in [(hd, "HD"), (uhd, "4K")] {
            try assertSubtitlesNone(try baseURL(i), "base \(label)")
            let q = PlexAPIService.transcodeQueryItems(for: i, sessionID: "s", offsetSeconds: 0, isLocal: false,
                                                       quality: .medium, token: "t", clientID: "c", hevcCapable: false)
            XCTAssertEqual(q.filter { $0.name == "subtitles" }.map(\.value), ["none"], "remote, no HEVC \(label)")
        }
    }

    func testTheHEVCRemuxAsksForNoSubtitles() throws {
        XCTAssertTrue(PlexAPIService.shouldRemuxHEVCOverFMP4(hd, quality: .auto, isLocal: true, hevcCapable: true))
        let base = try baseURL(hd)
        for convert in [false, true] {
            try assertSubtitlesNone(try XCTUnwrap(PlexAPIService.dolbyVisionRemuxURL(from: base, convertSurroundAudio: convert)),
                                    "remux convert=\(convert)")
        }
    }

    func testTheOriginalVideoRequestsAskForNoSubtitles() throws {
        let base = try baseURL(uhd)
        for originalLocal in [false, true] {
            let url = try XCTUnwrap(PlexAPIService.preferredOriginalVideoURL(from: base, item: uhd, quality: .auto,
                isLocal: true, hevcCapable: true, originalLocal: originalLocal))
            try assertSubtitlesNone(url, "original video originalLocal=\(originalLocal)")
        }
        try assertSubtitlesNone(try XCTUnwrap(PlexAPIService.automaticOriginalVideoURL(from: base, audioStreamID: 22)), "automatic original")
        try assertSubtitlesNone(try XCTUnwrap(PlexAPIService.preservationRetryURL(from: base, audioStreamID: 22)), "preservation retry")
        try assertSubtitlesNone(try XCTUnwrap(PlexAPIService.decisionURL(from: base)), "decision")
    }
}
