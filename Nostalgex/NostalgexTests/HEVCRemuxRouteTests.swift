import XCTest
@testable import Nostalgex

/// #344: HD HEVC in an MKV goes to Plex as the Generic hls/mp4 request, which copies the picture, instead of the
/// everyday tvOS request, which re-encodes it to H.264 (both measured against a real Plex on 2026-12-01).
final class HEVCRemuxRouteTests: XCTestCase {
    private func item(width: Int = 1920, height: Int = 1080, codec: String = "hevc", container: String = "mkv",
                      bitDepth: Int? = 10, dovi: Int? = nil, bitrate: Int? = 4490, audio: String = "eac3") -> PlexMediaItem {
        PlexMediaItem(id: "1", title: "Synthetic", artist: nil, episodeTitle: nil, seTag: nil, summary: "", year: 2020,
          originallyAvailableAt: nil, contentRating: nil, duration: 100, ratingKey: "1", partKey: "/part",
          container: container, videoCodec: codec, audioCodec: audio, videoProfile: "main 10", bitrate: bitrate,
          genres: [], rating: 0, userRating: 0, type: .movie, thumb: nil, art: nil, viewCount: 0, addedAt: 0,
          studio: nil, tmdbID: nil, imdbID: nil, librarySource: .movie,
          videoBitDepth: bitDepth, doviProfile: dovi, videoWidth: width, videoHeight: height,
          audioChannelCount: 6, doviCompatibilityID: nil, audioStreamID: nil)
    }
    private func routed(_ i: PlexMediaItem, quality: StreamQuality = .auto, local: Bool = true, hevc: Bool = true) -> Bool {
        PlexAPIService.shouldRemuxHEVCOverFMP4(i, quality: quality, isLocal: local, hevcCapable: hevc)
    }

    func testHDHEVCInAnMKVIsRemuxed() {
        XCTAssertTrue(routed(item()))                                   // the reporter's file: 1080p Main 10, E-AC-3
        XCTAssertTrue(routed(item(bitDepth: 8, audio: "aac")))          // Main, AAC
        XCTAssertTrue(routed(item(width: 1920, height: 804)))           // scope
        XCTAssertTrue(routed(item(width: 1280, height: 720)))
        XCTAssertTrue(routed(item(bitDepth: nil)))                      // bit depth not in the listing
        XCTAssertTrue(routed(item(), quality: .high))                   // 1080p, 12 Mbps fits
        XCTAssertTrue(routed(item(dovi: 8)))                            // profile 8 copies as the 4K files do
    }

    func testEverythingElseKeepsTheEverydayRequest() {
        XCTAssertFalse(routed(item(), hevc: false))                     // Apple TV HD: no HEVC decoder
        XCTAssertFalse(routed(item(), local: false))
        XCTAssertFalse(routed(item(codec: "h264")))                     // already remuxes
        XCTAssertFalse(routed(item(container: "mp4")))
        XCTAssertFalse(routed(item(width: 3840, height: 2160)))         // 4K has its own rules
        XCTAssertFalse(routed(item(dovi: 7)))
        XCTAssertFalse(routed(item(bitDepth: 12)))
        XCTAssertFalse(routed(item(bitrate: nil)))
        XCTAssertFalse(routed(item(bitrate: 13_000), quality: .high))  // over the selected quality
        XCTAssertFalse(routed(item(), quality: .medium))                // 720p cap
    }

    private func decision(_ code: String, copiesVideo: Bool) -> PlexAPIService.TranscodeDecision {
        PlexAPIService.TranscodeDecision(code: code, text: "", preservesOriginalVideo: copiesVideo)
    }

    func testTheRemuxIsTakenOnlyWhenTheServerCopiesThePicture() async throws {
        let url = try XCTUnwrap(URL(string: "http://example.test/start.m3u8?session=s1"))
        let fallbackURL = try XCTUnwrap(URL(string: "http://example.test/fallback.m3u8"))
        for (d, takesRemux) in [(decision("1001", copiesVideo: true), true),
                                (decision("1001", copiesVideo: false), false),
                                (decision("2000", copiesVideo: true), false),
                                (decision("?", copiesVideo: false), false)] {
            var stopped: [String] = []
            var fellBack = false
            let result = await PlexAPIService.resolveHEVCRemuxCandidate(
                url: url, sessionID: "s1", offsetSeconds: 600,
                prepare: { _ in d },
                stop: { stopped.append($0) },
                fallback: {
                    fellBack = true
                    return (PlaybackResolution(url: fallbackURL, playSessionId: "s2", isDirectPlay: false), true)
                })
            XCTAssertEqual(result?.resolution.url, takesRemux ? url : fallbackURL, "\(d.code) copy=\(d.preservesOriginalVideo)")
            XCTAssertEqual(result?.startsAtOffset, true)
            XCTAssertEqual(fellBack, !takesRemux)
            XCTAssertEqual(stopped, takesRemux ? [] : ["s1"], "a refused remux session is stopped before the fallback")
        }
    }

    func testTheRemuxRequestIsTheGenericFMP4One() throws {
        let start = try XCTUnwrap(URL(string: "http://example.test/video/:/transcode/universal/start.m3u8?session=s1&X-Plex-Platform=tvOS&X-Plex-Client-Profile-Extra=x&offset=600"))
        let remux = try XCTUnwrap(PlexAPIService.dolbyVisionRemuxURL(from: start))
        let q = Dictionary(uniqueKeysWithValues: try XCTUnwrap(URLComponents(url: remux, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["X-Plex-Platform"], "Generic")
        XCTAssertTrue(q["X-Plex-Client-Profile-Extra"]!.contains("container=mp4&videoCodec=h264,hevc"))
        XCTAssertEqual(q["session"], "s1")
        XCTAssertEqual(q["offset"], "600")
    }

    func testAudioThePlayerCannotTakeIsAskedForAsDolby() {
        for codec in ["truehd", "dca", "dts", "opus", "flac"] {
            XCTAssertTrue(PlexAPIService.hevcRemuxConvertsAudioToDolby(item(audio: codec)), codec)
        }
        for codec in ["aac", "ac3", "eac3", "mp3", ""] {
            XCTAssertFalse(PlexAPIService.hevcRemuxConvertsAudioToDolby(item(audio: codec)), codec)
        }
    }
}
