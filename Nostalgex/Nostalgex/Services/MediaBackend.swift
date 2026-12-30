import Foundation
import VideoToolbox

/// Which media server the user authenticated with. Persisted; defaults to `.plex`
/// so existing installs keep working without re-auth.
enum MediaBackendKind: String, Codable, Sendable {
    case plex
    case jellyfin
    case emby

    /// How the server is named back to the user. Error copy says "Emby returned 404",
    /// not "Plex returned 404", which is what a Jellyfin or Emby user used to be told
    /// because every message was written for the one backend that shipped first.
    var displayName: String {
        switch self {
        case .plex:     return "Plex"
        case .jellyfin: return "Jellyfin"
        case .emby:     return "Emby"
        }
    }
}

/// Abstraction over a media server the app can tune into (Plex, Jellyfin, …).
///
/// Everything downstream of this boundary — channel building, enrichment, scheduling,
/// snapshots, playback — operates on the generic `PlexMediaItem` and `channels.json`
/// rules, so adding a backend means implementing only this protocol. The naming keeps
/// the `Plex`-prefixed model types for back-compat with persisted snapshots.
protocol MediaBackend: Sendable {
    /// Machine identifier of this server. Stamped onto every parsed item so playback,
    /// images, and lookups route back to the right server when several are connected.
    var serverID: String { get }

    /// HTTP headers carrying auth — used by `AVURLAsset` for direct play (token not in URL).
    var authHeaders: [String: String] { get }

    /// Validates connectivity + auth; returns the server's friendly name.
    func testConnection() async throws -> String

    /// Loads every playable item across all libraries on this server.
    ///
    /// `excludedSectionKeys` (I-054, library selection) is read BEFORE any items are
    /// fetched: a section whose key is in this set is skipped entirely, never
    /// requested, not requested and discarded, so a viewer who leaves a huge library
    /// out of the scan never pays for reading it. Keys are raw `PlexSection.key`
    /// values, scoped to this one server (the caller does any cross-server key
    /// composition). An empty set (the default via the convenience overloads below)
    /// scans every section, which is every existing call site's behavior unchanged.
    ///
    /// `checkpoint` (I-076, #146) keeps each section's items on disk as the section finishes and
    /// hands finished ones back after a relaunch, so a first setup that was killed does not start
    /// over. Nil (every call but a foreground load) reads and writes nothing.
    func loadLibrary(excludedSectionKeys: Set<String>, progress: LoadProgress?) async throws -> [PlexMediaItem]

    /// The same scan with a checkpoint. The three servers implement it; a backend that only
    /// implements the one above (a test double) gets the default, which ignores the checkpoint.
    func loadLibrary(excludedSectionKeys: Set<String>, checkpoint: LibraryScanProgressStore.Checkpoint?, progress: LoadProgress?) async throws -> [PlexMediaItem]

    /// Library sections/views on this server.
    func loadSections() async throws -> [PlexSection]

    /// Collections within a library section.
    func loadCollections(sectionKey: String) async throws -> [PlexCollection]

    /// Item identifiers belonging to a collection.
    func loadCollectionItems(collectionKey: String) async throws -> [String]

    /// How many movies and episodes the last `loadLibrary` read from the server and then
    /// dropped because their runtime was under one minute (or missing): the loader cannot
    /// schedule an item with no length. Shown under RESCAN LIBRARY as "N SKIPPED (NO RUNTIME)".
    var skippedNoRuntime: Int { get }

    /// What the last `loadLibrary` could not read (I-162): shows whose episodes failed even on the second try, libraries
    /// that failed or came back short. Empty when it read everything.
    var scanGaps: ScanGaps { get }

    /// Direct-play URL (raw file) when the container/codecs are AVPlayer-native; else nil.
    func buildDirectPlayURL(for item: PlexMediaItem) -> URL?

    /// HLS transcode URL for when direct play isn't possible.
    func buildTranscodeURL(for item: PlexMediaItem) -> URL?

    /// Tries direct play first, falls back to transcode.
    func buildStreamURL(for item: PlexMediaItem) -> URL?

    /// Resolves the playback URL for an item that needs transcoding (direct play wasn't
    /// possible). Backends that have a playback-negotiation handshake (Jellyfin's
    /// PlaybackInfo) override this to get a valid session + server-chosen remux/transcode;
    /// others fall back to the synchronous `buildTranscodeURL`. Returns nil when the server
    /// cannot produce any playable stream (e.g. transcoding disabled).
    func resolveTranscodePlayback(for item: PlexMediaItem) async -> PlaybackResolution?

    /// Like the above, but the backend may start the stream at `offsetSeconds` itself.
    /// `startsAtOffset` true means the client must NOT seek: seeking into a Plex HLS transcode
    /// that began at zero fails (finished=false) and nothing ever renders. Only Plex does
    /// this. Jellyfin and Emby return false (`JellyfinPlaybackResolver.offsetPlayback`): their
    /// HLS playlist covers the whole runtime and the server transcodes from whichever segment
    /// is requested, so the client seeks, and an offset on the URL breaks the segment requests.
    func resolveTranscodePlayback(for item: PlexMediaItem, offsetSeconds: Int) async -> (resolution: PlaybackResolution, startsAtOffset: Bool)?

    /// The server stream for a file that was played directly and gave no picture or
    /// starved. Must not hand back that same file. Plex's transcode request is always a
    /// server stream, so the default is `resolveTranscodePlayback(for:offsetSeconds:)`.
    /// Jellyfin and Emby override it: asked the first-attempt question about a file they
    /// can direct play, they answer with the file itself.
    func resolveServerStream(for item: PlexMediaItem, offsetSeconds: Int) async -> (resolution: PlaybackResolution, startsAtOffset: Bool)?

    /// Stops an active server-side transcode session so it doesn't linger (matters on a
    /// 24/7 channel-flipping app). `playSessionId` is the backend's session token when it
    /// has one (Jellyfin); backends keyed off a stable client id (Plex) may ignore it.
    func stopTranscode(playSessionId: String?) async

    /// A second HLS attempt with video forced down to 1080p. Used when the server copied a
    /// stream the device turned out not to decode (4K H.264 on an older Apple TV, say): a
    /// re-encode the device can play beats a skipped program. Nil means no such option.
    func cappedTranscodeURL(for item: PlexMediaItem, offsetSeconds: Int, sessionID: String) -> URL?

    /// Whether the URL from `cappedTranscodeURL` already begins at the requested offset.
    /// Plex builds the offset into the transcode request. Jellyfin and Emby reject a start
    /// time on segment requests, so their capped stream starts at zero and the client seeks,
    /// the same split `resolveTranscodePlayback(for:offsetSeconds:)` already reports.
    var cappedStreamStartsAtOffset: Bool { get }

    /// Registers a hand-built HLS start URL with the server before the player opens it.
    /// Plex needs its `decision` call first or it rejects `start.m3u8`; other backends
    /// have nothing to do.
    func prepareTranscodeSession(startURL: URL) async

    /// Server-side thumbnail URL for an item.
    func thumbnailURL(for item: PlexMediaItem, width: Int) -> URL?
}

/// Play count the rewatch channels use. A server that only says "played", with no
/// count, still counts as one watch, so watched and unwatched channels keep working.
enum ServerWatchCount {
    static func viewCount(playCount: Int?, played: Bool?) -> Int {
        let count = max(0, playCount ?? 0)
        if count > 0 { return count }
        return (played == true) ? 1 : 0
    }
}

/// Jellyfin and Emby session reports. Both servers increment PlayCount themselves
/// when a stop lands near the end of the item, so the tracker sends the real
/// position and only calls `markPlayed` when a watch crossed Plex's 75% gate
/// without reaching that completion zone.
enum MediaServerPlaybackReport {
    enum Event {
        case started
        case progress
        case stopped

        var path: String {
            switch self {
            case .started: return "/Sessions/Playing"
            case .progress: return "/Sessions/Playing/Progress"
            case .stopped: return "/Sessions/Playing/Stopped"
            }
        }
    }

    private struct Body: Encodable {
        let ItemId: String
        let PlaySessionId: String
        let MediaSourceId: String
        let PositionTicks: Int
        let IsPaused: Bool
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        return URLSession(configuration: config)
    }()

    @discardableResult
    static func post(
        serverURL: String,
        authorization: String,
        event: Event,
        itemId: String,
        mediaSourceId: String,
        playSessionId: String,
        positionTicks: Int
    ) async -> Bool {
        guard let url = URL(string: "\(serverURL)\(event.path)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(authorization, forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONEncoder().encode(Body(
            ItemId: itemId,
            PlaySessionId: playSessionId,
            MediaSourceId: mediaSourceId,
            PositionTicks: positionTicks,
            IsPaused: false
        ))
        guard let (_, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    /// One increment, matching a Plex scrobble. Used when the watch cleared the
    /// 75% gate but the stop position is still short of the server's own
    /// "finished" threshold, which would otherwise not count it.
    static func markPlayed(serverURL: String, authorization: String, userId: String, itemId: String) async {
        guard let itemPath = itemId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let userPath = userId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(serverURL)/Users/\(userPath)/PlayedItems/\(itemPath)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(authorization, forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: req)
    }
}

protocol WatchActivityReporting: Sendable {
    /// True when the server answered 2xx. Only feeds `PulseBackoff`.
    @discardableResult
    func reportWatchActivity(
        itemId: String,
        mediaSourceId: String,
        playSessionId: String,
        positionTicks: Int,
        event: MediaServerPlaybackReport.Event
    ) async -> Bool

    func markWatched(itemId: String) async

    /// Restores Resume after a session so reporting never leaves a program there.
    var watchStateGuard: any WatchStateGuarding { get }
}

extension MediaBackend {
    /// Default convenience: try direct play, fall back to transcode.
    func buildStreamURL(for item: PlexMediaItem) -> URL? {
        buildDirectPlayURL(for: item) ?? buildTranscodeURL(for: item)
    }

    /// Default convenience matching the legacy `width: Int = 400` call sites.
    func thumbnailURL(for item: PlexMediaItem) -> URL? {
        thumbnailURL(for: item, width: 400)
    }

    /// Default convenience matching the legacy `progress: nil` call sites: every
    /// section included.
    func loadLibrary() async throws -> [PlexMediaItem] {
        try await loadLibrary(excludedSectionKeys: [], progress: nil)
    }

    /// Default for a backend with no checkpoint support: nothing is kept or resumed.
    func loadLibrary(excludedSectionKeys: Set<String>, checkpoint: LibraryScanProgressStore.Checkpoint?, progress: LoadProgress?) async throws -> [PlexMediaItem] {
        try await loadLibrary(excludedSectionKeys: excludedSectionKeys, progress: progress)
    }

    /// Default convenience for callers that only care about progress reporting
    /// (every existing call site before library selection), every section included.
    func loadLibrary(progress: LoadProgress?) async throws -> [PlexMediaItem] {
        try await loadLibrary(excludedSectionKeys: [], progress: progress)
    }

    /// Default: no playback handshake — use the synchronous hand-built transcode URL with
    /// no session to track. Plex inherits this (its server-side decision logic already emits
    /// an AVPlayer-playable stream); Jellyfin overrides it with the PlaybackInfo flow.
    func resolveTranscodePlayback(for item: PlexMediaItem) async -> PlaybackResolution? {
        guard let url = buildTranscodeURL(for: item) else { return nil }
        return PlaybackResolution(url: url, playSessionId: nil, isDirectPlay: false)
    }

    /// Default: backend has no stoppable session.
    func stopTranscode(playSessionId: String?) async {}

    func resolveTranscodePlayback(for item: PlexMediaItem, offsetSeconds: Int) async -> (resolution: PlaybackResolution, startsAtOffset: Bool)? {
        guard let r = await resolveTranscodePlayback(for: item) else { return nil }
        return (r, false)
    }

    func resolveServerStream(for item: PlexMediaItem, offsetSeconds: Int) async -> (resolution: PlaybackResolution, startsAtOffset: Bool)? {
        await resolveTranscodePlayback(for: item, offsetSeconds: offsetSeconds)
    }

    func cappedTranscodeURL(for item: PlexMediaItem, offsetSeconds: Int, sessionID: String) -> URL? { nil }

    var cappedStreamStartsAtOffset: Bool { true }

    func prepareTranscodeSession(startURL: URL) async {}
}

// MARK: - Shared library-load progress reporting

/// Progress event from a library load. `showsCompleted`/`totalShows` are populated
/// only during a TV section's per-show batch updates, so the loading view can show
/// `60/130 shows` granularity instead of waiting for the whole section.
struct LoadProgressEvent: Sendable {
    let sectionIndex: Int
    let totalSections: Int
    let sectionTitle: String
    let sectionType: String
    let itemsLoadedSoFar: Int
    let showsCompleted: Int?
    let totalShows: Int?
}

typealias LoadProgress = @Sendable (LoadProgressEvent) -> Void

/// Thrown when a scan is cancelled mid-flight after whole sections had already been read.
///
/// Carrying those items out is what lets a stalled load still land the user in a working
/// guide: an abandoned scan that threw a bare `CancellationError` would discard minutes of
/// fetched library for nothing. Every backend keeps the pages it had read of the section
/// that was in flight, too.
extension MediaBackend {
    /// A backend that never drops an item for its runtime reports none.
    var skippedNoRuntime: Int { 0 }
    /// A backend that does not track gaps reports none.
    var scanGaps: ScanGaps { ScanGaps() }
}

/// Counts what a scan drops for having no runtime. One per service value, shared by every
/// copy of it (a class), safe to add to from the concurrent episode fetches.
final class ScanSkipCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0

    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    func add() { lock.lock(); n += 1; lock.unlock() }
    func add(_ count: Int) { lock.lock(); n += max(0, count); lock.unlock() }
    func reset() { lock.lock(); n = 0; lock.unlock() }
    /// Takes back what was added after `mark`, for a section that is read a second way.
    func rewind(to mark: Int) { lock.lock(); n = min(n, mark); lock.unlock() }
}

///
/// `userInitiated` starts `false` because the backend that throws this only knows it was cancelled, not why.
/// `withLibraryLoadStallWatch` fills it in afterward from its own watchdog verdict (#146): a viewer's STOP
/// WAITING on a section that had read some pages is not recorded, or treated, like an automatic stall.
struct LibraryScanInterrupted: Error {
    let partialItems: [PlexMediaItem]
    /// Sections that failed for good while the others were read (a connection that dropped
    /// until the retries ran out, a server error). Empty for a cancel.
    var failedSections: [String] = []
    /// True when the viewer pressed STOP WAITING (stamped by `withLibraryLoadStallWatch`).
    var userInitiated: Bool = false
}

/// What a scan does about a section whose requests fail for good: carry on without that
/// section and keep the rest. Before this a dropped connection in the fifth section threw
/// away the four already read, and the viewer was told to move to their own network (#146,
/// Trello N-039 for Jellyfin and Emby). A cancel keeps the pages read as before; a failure
/// that says something is wrong with the whole server (401/403, an unexpected payload) still
/// ends the scan; and a scan that read nothing at all is still a failure.
struct SectionFailures {
    let backend: String
    private(set) var titles: [String] = []
    private var first: Error?

    init(backend: String) { self.backend = backend }

    /// A transport error (the connection dropped or timed out) or an HTTP error status.
    static func isSkippable(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError { return false }
        if let api = error as? PlexAPIService.APIError {
            if case .httpFailure = api { return true }
            return false
        }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code != NSURLErrorCancelled
    }

    /// True when the scan should go on without this section.
    mutating func absorb(_ error: Error, section: String) -> Bool {
        guard Self.isSkippable(error) else { return false }
        print("[\(backend)] LOAD: section '\(section)' failed after its retries (\(error)), carrying on without it")
        titles.append(section)
        if first == nil { first = error }
        return true
    }

    /// Ends the scan: fine when nothing failed; the first error when nothing was read; else
    /// the sections that were read, with the ones that were lost named.
    func finish(items: [PlexMediaItem]) throws {
        guard !titles.isEmpty else { return }
        if items.isEmpty, let first { throw first }
        throw LibraryScanInterrupted(partialItems: items, failedSections: titles)
    }
}


/// Which video codecs this DEVICE can direct-play. HEVC is hardware-dependent: every
/// Apple TV 4K decodes it, the Apple TV HD (A1625) does not — and handing an HEVC file
/// to AVPlayer there produces a silent black screen rather than an error. Gating the
/// direct-play list routes those files to the server transcoder instead, and because the
/// same list feeds the transcode codec advertisement, an incapable device also stops
/// asking the server for HEVC output.
enum CodecSupport {
    static let deviceSupportsHEVC: Bool = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)

    static func directPlayVideoCodecs(hevcCapable: Bool) -> Set<String> {
        hevcCapable ? ["h264", "hevc", "mpeg4"] : ["h264", "mpeg4"]
    }

    static let directPlayAudioCodecs: Set<String> = ["aac", "ac3", "eac3", "mp3", "alac", "flac"]

    /// What the server may produce for HLS. Lossless targets are excluded on purpose.
    static let transcodeAudioCodecs: Set<String> = ["aac", "ac3", "eac3", "mp3"]

    /// Containers AVPlayer opens as a raw file. MKV and AVI are not, whatever their codecs.
    static let directPlayContainers: Set<String> = ["mp4", "mov", "m4v"]

    /// Codec and bit depth together. 10-bit H.264 (endemic in anime releases) has no
    /// hardware decoder on any Apple device and no software fallback: it direct plays as
    /// audio over a black picture with no error to catch. HEVC Main 10 is fine.
    static func canDecodeVideo(codec: String?, bitDepth: Int?, hevcCapable: Bool) -> Bool {
        guard let codec, !codec.isEmpty else { return true }
        guard directPlayVideoCodecs(hevcCapable: hevcCapable).contains(codec) else { return false }
        if codec == "h264", let bitDepth, bitDepth > 8 { return false }
        return true
    }

    /// Whether HEVC may be offered to the server for THIS file. A device with an HEVC
    /// decoder still cannot render Dolby Vision profile 7; telling the server we take HEVC
    /// invites it to copy the stream through, and the player then fails with a CoreMedia
    /// error. Saying no makes the server produce H.264, which plays.
    static func offersHEVC(doviProfile: Int?, deviceCapable: Bool = deviceSupportsHEVC) -> Bool {
        deviceCapable && doviProfile != 7
    }
}
