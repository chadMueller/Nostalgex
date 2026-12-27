import Foundation
import VideoToolbox

/// Jellyfin backend. Hand-rolled REST (matches the Plex service pattern) over the
/// `MediaBackend` protocol. Jellyfin has no central account: the user points us at a
/// server URL and authenticates locally, yielding an `AccessToken` + `userId` we send
/// on every request via the `MediaBrowser` Authorization header.
///
/// The big reuse win is `ProviderIds`: Jellyfin items carry `{"Tmdb":"…","Imdb":"…"}`
/// natively, so mapping those into `PlexMediaItem.tmdbID/imdbID` lets Jellyfin content
/// flow through the exact same channel-building + enrichment pipeline as Plex.
struct JellyfinAPIService: MediaBackend, WatchActivityReporting {
    let serverURL: String
    let accessToken: String
    let userId: String
    var serverID: String = ""
    /// Libraries the user hides from the Jellyfin home screen that the viewer switched ON, by raw
    /// section key. A hidden library is listed in LIBRARIES either way; it is only scanned when it
    /// is in here, unless `hiddenSectionsOnByDefault` is true.
    var includedHiddenSectionKeys: Set<String> = []
    /// `LibrarySectionSelectionStore.hiddenSectionsOnByDefault`; a property so a test can set it.
    var hiddenSectionsOnByDefault: Bool = LibrarySectionSelectionStore.hiddenSectionsOnByDefault
    /// What the last scan dropped for having no runtime (`MediaBackend.skippedNoRuntime`).
    let scanSkips = ScanSkipCounter()
    /// Reads that came back short without failing the section: a show whose episodes could not
    /// be read, or a page list that ended before the server's own total. A section whose scan
    /// moved this is not kept by `LibraryScanProgressStore` (I-076): kept sections must be whole.
    let incompleteReads = ScanSkipCounter()
    /// What the last scan could not read (I-162): shows that failed on the second try too, libraries that failed or came
    /// back short.
    let gapRecorder = ScanGapRecorder()
    var scanGaps: ScanGaps { gapRecorder.current }
    /// Lists that ended before the server's own total: the library they were for came back short.
    let shortReads = ShortReadLog()
    var skippedNoRuntime: Int { scanSkips.count }

    /// Stable per-install device id. Reuses the same UUID Plex uses so the value is
    /// consistent across backends on a device.
    private var deviceID: String { PlexAPIService.clientID }

    /// How long one request waits for an answer. Tried once, so a server that never answers fails well before the
    /// library load's stall watch gives up, and is "1 SERVER MISSING" (checked by ScanGapTests).
    static let requestTimeout: TimeInterval = 60

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = JellyfinAPIService.requestTimeout
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config)
    }()

    // MARK: - Auth header

    /// `MediaBrowser` authorization scheme. `Token` is omitted when empty (initial auth).
    static func authorizationHeader(deviceID: String, token: String) -> String {
        var fields = [
            "Client=\"Nostalgex\"",
            "Device=\"Apple TV\"",
            "DeviceId=\"\(deviceID)\"",
            "Version=\"1.0\"",
        ]
        if !token.isEmpty { fields.append("Token=\"\(token)\"") }
        return "MediaBrowser " + fields.joined(separator: ", ")
    }

    private var baseHeaders: [String: String] {
        [
            "Accept": "application/json",
            "Authorization": Self.authorizationHeader(deviceID: deviceID, token: accessToken),
        ]
    }

    /// Direct play streams the raw file; AVPlayer needs the token, but the Jellyfin
    /// stream URL already carries `api_key`, so headers are just the Accept/auth pair.
    var authHeaders: [String: String] { baseHeaders }

    private func request(path: String, queryItems: [URLQueryItem] = []) -> URLRequest? {
        guard var components = URLComponents(string: "\(serverURL)\(path)") else { return nil }
        if !queryItems.isEmpty { components.queryItems = queryItems }
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        baseHeaders.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        return req
    }

    private static func decode<T: Decodable>(_: T.Type, data: Data, response: URLResponse?) throws -> T {
        guard let http = response as? HTTPURLResponse else { throw PlexAPIService.APIError.invalidResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw PlexAPIService.APIError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            print("[Jellyfin] HTTP \(http.statusCode). Prefix: \(String(data: data.prefix(240), encoding: .utf8) ?? "?")")
            throw PlexAPIService.APIError.httpFailure(statusCode: http.statusCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// `decode` for sign-in calls: a 2xx web page becomes `.receivedMarkupInsteadOfJSON`
    /// so a wrong path or proxy page isn't reported as a generic failure.
    private static func decodeSignIn<T: Decodable>(_ type: T.Type, data: Data, response: URLResponse?) throws -> T {
        if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
           SignInRequest.looksLikeMarkup(data) {
            throw PlexAPIService.APIError.receivedMarkupInsteadOfJSON(statusCode: http.statusCode)
        }
        return try decode(type, data: data, response: response)
    }

    // MARK: - Connection test

    func testConnection() async throws -> String {
        guard let url = URL(string: "\(serverURL)/System/Info/Public") else {
            throw PlexAPIService.APIError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.session.data(for: req)
        let info = try Self.decode(PublicSystemInfo.self, data: data, response: response)
        return info.ServerName ?? "Jellyfin Server"
    }

    // MARK: - Library sections (views)

    /// Every library the user can open: the ones on the home screen, and the ones the user hides
    /// from it (`hidden`). Jellyfin's /UserViews leaves a hidden library (`MyMediaExcludes`) out
    /// unless asked with `includeHidden=true`, so a library hidden on the server was never listed
    /// and never scanned. Two requests: the plain list, which is what this always asked, then the
    /// list with the hidden ones; a library in the second and not the first is hidden. If the
    /// second fails the answer is the plain list, as before. Emby's list is unchanged.
    func loadSections() async throws -> [PlexSection] {
        let shown = try await userViews(includeHidden: false)
        let everything = (try? await userViews(includeHidden: true)) ?? shown
        let shownIDs = Set(shown.map(\.Id))
        let everythingIDs = Set(everything.map(\.Id))
        let hiddenIDs = everythingIDs.subtracting(shownIDs)
        // The union, in the second answer's order: a second answer that is somehow smaller than the
        // first cannot take a library off the list that the first one had.
        let union = everything + shown.filter { !everythingIDs.contains($0.Id) }
        return Self.videoSections(from: union, hiddenIDs: hiddenIDs)
    }

    private func userViews(includeHidden: Bool) async throws -> [JellyfinItem] {
        guard let req = request(path: "/UserViews", queryItems: Self.userViewsQuery(userId: userId, includeHidden: includeHidden)) else {
            throw PlexAPIService.APIError.invalidResponse
        }
        let (data, response) = try await Self.session.data(for: req)
        // A success with no list in it is a failed read, never "this server has no libraries" (the servers always send
        // `Items`, empty or not).
        guard let views = try Self.decode(ItemsResponse.self, data: data, response: response).Items else {
            print("[Jellyfin] LIBRARIES: a success with no list in it, read as a failure")
            throw PlexAPIService.APIError.invalidResponse
        }
        return views
    }

    /// The query of the request that lists a user's libraries: `userId`, and `includeHidden=true`
    /// for the list with the libraries the user hides from My Media. includeHidden only lifts
    /// that hiding: a library the user has no access to is still not in the answer. The same
    /// request as the web tuner's `NostalgexJellyfinUrls.userViewsPath`, pinned by `views` in
    /// scripts/jellyfin-library-golden.json.
    static func userViewsQuery(userId: String, includeHidden: Bool) -> [URLQueryItem] {
        var items: [URLQueryItem] = [.init(name: "userId", value: userId)]
        if includeHidden { items.append(.init(name: "includeHidden", value: "true")) }
        return items
    }

    /// The views a scan reads: every view except the ones that hold no videos. Those are not
    /// scanned and not offered in library selection. `hiddenIDs` are the views the user hides
    /// from the home screen; they are listed, marked `hidden`.
    static func videoSections(from views: [JellyfinItem], hiddenIDs: Set<String> = []) -> [PlexSection] {
        views.compactMap { view in
            let type = sectionType(for: view.CollectionType)
            guard type != "other" else { return nil }
            var section = PlexSection(key: view.Id, title: view.Name ?? "Library", type: type)
            section.hidden = hiddenIDs.contains(view.Id)
            return section
        }
    }

    /// CollectionTypes with no videos in them (#205, #206). Same list as the web tuner's
    /// `NostalgexJellyfinUrls.sectionType`, pinned by scripts/jellyfin-library-golden.json.
    private static let nonVideoCollectionTypes: Set<String> = [
        "playlists", "music", "boxsets", "books", "audiobooks", "photos", "homevideos",
        "livetv", "trailers", "folders", "channels",
    ]

    /// Maps a Jellyfin `CollectionType` to the section type strings the loader branches on:
    /// "show", "musicvideo", "other" (a view with no videos in it, never read), or "movie".
    ///
    /// A Playlists view answers any items request with its playlists, whatever
    /// `IncludeItemTypes` says (Jellyfin's `PlaylistsFolder` overwrites it), so asking it for
    /// films returned its playlists and the scan filed each as a film: a 33 minute workout mix
    /// aired on VHS VAULT. Music, Collections, Books, Photos, Home Videos, Live TV, Trailers,
    /// Folders and Channels are the same kind of view. A view with no CollectionType, or one
    /// this does not know, is mixed content and still a film view.
    static func sectionType(for collectionType: String?) -> String {
        guard let kind = collectionType?.lowercased() else { return "movie" }
        switch kind {
        case "tvshows": return "show"
        case "musicvideos": return "musicvideo"
        case _ where nonVideoCollectionTypes.contains(kind): return "other"
        default: return "movie"   // movies, mixed content, anything unknown
        }
    }

    /// What a section is asked for, or nil for one that is not read. Jellyfin and Emby file the
    /// videos in a Music Videos library as `MusicVideo`, so asking it for `Movie` alone came
    /// back empty and HIGH ROTATION never filled (I-067, found by @owenvoke). `Movie` stays in
    /// the list for a film someone filed there.
    static func itemTypes(forSectionType type: String) -> String? {
        switch type {
        case "show": return "Series"
        case "musicvideo": return "Movie,MusicVideo"
        case "other": return nil
        default: return "Movie"
        }
    }

    /// True when a row the server sent is one of the types the scan asked for. A row with no
    /// `Type` is kept. Case does not matter. Backstop for a view that answers with something
    /// else than it was asked for (Playlists does; others might).
    static func isAskedType(_ type: String?, asked: String) -> Bool {
        guard let type, !type.isEmpty else { return true }
        let wanted = type.lowercased()
        return asked.split(separator: ",").contains { $0.lowercased() == wanted }
    }

    // MARK: - Library loading

    private static let pageSize = 200

    func loadLibrary(excludedSectionKeys: Set<String> = [], progress: LoadProgress? = nil) async throws -> [PlexMediaItem] {
        try await loadLibrary(excludedSectionKeys: excludedSectionKeys, checkpoint: nil, progress: progress)
    }

    func loadLibrary(excludedSectionKeys: Set<String>, checkpoint: LibraryScanProgressStore.Checkpoint?, progress: LoadProgress?) async throws -> [PlexMediaItem] {
        scanSkips.reset()
        incompleteReads.reset()
        gapRecorder.reset()
        shortReads.reset()
        let allSections = try await loadSections()
        // A section the viewer turned off in library selection (I-054) is dropped here,
        // before a single item request for it is made, never fetched, not fetched
        // and discarded.
        // A library the user hides from the home screen is listed but left out until the viewer
        // switched it on (`hiddenSectionsOnByDefault` flips that): hiding it was a choice made on
        // the server, and its titles must not start airing by surprise.
        let sections = allSections.filter { section in
            if excludedSectionKeys.contains(section.key) { return false }
            if section.hidden, !hiddenSectionsOnByDefault, !includedHiddenSectionKeys.contains(section.key) { return false }
            return true
        }
        var allItems: [PlexMediaItem] = []
        var failures = SectionFailures(backend: "Jellyfin")
        for (i, section) in sections.enumerated() {
            progress?(LoadProgressEvent(
                sectionIndex: i, totalSections: sections.count,
                sectionTitle: section.title, sectionType: section.type,
                itemsLoadedSoFar: allItems.count, showsCompleted: nil, totalShows: nil
            ))
            let baseItemCount = allItems.count
            // A section a killed first setup finished is taken from disk, not asked for again.
            if let kept = checkpoint?.resumable(sectionKey: section.key, signature: nil) {
                print("[Jellyfin] RESUME: section '\(section.title)' kept from the earlier scan, \(kept.items.count) items")
                scanSkips.add(kept.skippedNoRuntime)
                var keptItems = kept.items
                keptItems.stampLibrary(section.key)
                allItems.append(contentsOf: keptItems)
                progress?(LoadProgressEvent(
                    sectionIndex: i, totalSections: sections.count, sectionTitle: section.title,
                    sectionType: section.type, itemsLoadedSoFar: allItems.count, showsCompleted: nil, totalShows: nil
                ))
                continue
            }
            let skipsBeforeSection = scanSkips.count
            let incompleteBeforeSection = incompleteReads.count
            let shortBeforeSection = shortReads.mark()
            var items: [PlexMediaItem]
            do {
                if section.type == "show" {
                    items = try await fetchShowsSection(section) { showsDone, totalShows, episodesSoFar in
                        progress?(LoadProgressEvent(
                            sectionIndex: i, totalSections: sections.count,
                            sectionTitle: section.title, sectionType: section.type,
                            itemsLoadedSoFar: baseItemCount + episodesSoFar,
                            showsCompleted: showsDone, totalShows: totalShows
                        ))
                    }
                } else {
                    let isMusicSection = section.type == "musicvideo"
                    let asked = JellyfinAPIService.itemTypes(forSectionType: section.type) ?? "Movie"
                    // One event per page, as the Plex scan does. Without it the item
                    // count stood still for the whole section, so the stall watch read a
                    // big movie library that was still arriving as a dead server: a
                    // 15,000-movie section at 3 s a page (75 pages) was abandoned at 210 s
                    // with the server still answering (MovieLibraryScaleHarness).
                    let raw = try await fetchAllItems(
                        parentId: section.key, includeItemTypes: asked
                    ) { loaded, _ in
                        progress?(LoadProgressEvent(
                            sectionIndex: i, totalSections: sections.count,
                            sectionTitle: section.title, sectionType: section.type,
                            itemsLoadedSoFar: baseItemCount + loaded, showsCompleted: nil, totalShows: nil
                        ))
                    }
                    items = raw.filter { JellyfinAPIService.isAskedType($0.itemType, asked: asked) }
                        .compactMap { parseMovieItem($0, isMusicSection: isMusicSection) }
                }
            } catch {
                // Cancelled with sections already read: hand those back rather than losing
                // the whole scan. See LibraryScanInterrupted.
                if Task.isCancelled, !allItems.isEmpty {
                    throw LibraryScanInterrupted(partialItems: allItems)
                }
                // A section that fails for good costs that section, not the scan (N-039).
                if failures.absorb(error, section: section.title) {
                    gapRecorder.library(serverID: serverID, key: section.key, title: section.title, type: section.type,
                                        source: .mediaBrowser(sectionType: section.type))
                    continue
                }
                throw error
            }
            // Every item says which library it came from, so a read that loses this library keeps exactly its items (I-162).
            items.stampLibrary(section.key)
            allItems.append(contentsOf: items)
            // A list that ended before the server's total: some of this library did not come, so it is a gap (I-162), with
            // how many came and the total, so the same short list next time is taken as whole (`ScanGapLedger`).
            if !Task.isCancelled, let short = shortReads.since(shortBeforeSection) {
                gapRecorder.library(serverID: serverID, key: section.key, title: section.title, type: section.type,
                                    source: .mediaBrowser(sectionType: section.type), loaded: items.count, short: short)
            }
            // Kept only when the section was read to the end: a cancel makes the fetch hand
            // back the pages it had, which is not the section.
            if !Task.isCancelled, incompleteReads.count == incompleteBeforeSection {
                checkpoint?.record(sectionKey: section.key, sectionTitle: section.title, signature: nil,
                                   skippedNoRuntime: max(0, scanSkips.count - skipsBeforeSection), items: items)
            }

            // A cancelled section now returns the rows it managed to read rather than
            // throwing, so surface the partial scan here instead of issuing another
            // request that is only going to fail.
            if Task.isCancelled, !allItems.isEmpty {
                throw LibraryScanInterrupted(partialItems: allItems)
            }
        }
        try failures.finish(items: allItems)

        // TMDB-manifest channels (franchises, anime, stand-up) only match when items carry
        // tmdbID. Log coverage so a low number flags a server whose metadata isn't scraped yet.
        let withTmdb = allItems.filter { $0.tmdbID != nil }.count
        print("[Jellyfin] LIBRARY: \(allItems.count) items, \(withTmdb) with tmdbID (\(allItems.isEmpty ? 0 : withTmdb * 100 / allItems.count)%)")

        return allItems
    }

    /// Pages through `/Items` for a parent until `TotalRecordCount` is reached.
    /// `onPage` gets (items read so far, the server's total) after every page.
    /// A list that ended short is recorded (`incompleteReads`, `shortReads`): the library it was for came back short.
    private func fetchAllItems(
        parentId: String,
        includeItemTypes: String,
        onPage: (@Sendable (_ loadedSoFar: Int, _ total: Int) -> Void)? = nil
    ) async throws -> [JellyfinItem] {
        let read = try await fetchAllItemsCounted(parentId: parentId, includeItemTypes: includeItemTypes, onPage: onPage)
        if let short = read.short {
            incompleteReads.add()
            shortReads.add(count: short.count, total: short.total)
        }
        return read.items
    }

    /// The pages, and the count and total when the list ended before the server's total (nil when it did not).
    private func fetchAllItemsCounted(
        parentId: String,
        includeItemTypes: String,
        onPage: (@Sendable (_ loadedSoFar: Int, _ total: Int) -> Void)? = nil
    ) async throws -> (items: [JellyfinItem], short: ShortRead?) {
        var collected: [JellyfinItem] = []
        var short: ShortRead?
        var start = 0
        while true {
            let queryItems = MediaBrowserPaging.scanQuery(
                userId: userId, parentId: parentId, includeItemTypes: includeItemTypes,
                start: start, limit: Self.pageSize
            )
            guard let req = request(path: "/Items", queryItems: queryItems) else {
                throw PlexAPIService.APIError.invalidResponse
            }
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await Self.session.data(for: req)
            } catch {
                // Cancelled while a page request is in flight (the stall watch, STOP
                // WAITING): keep the pages already read, as the Plex scan does. This used
                // to throw them away with the request, so an abandoned first section
                // came back with nothing at all.
                if Task.isCancelled, !collected.isEmpty { break }
                throw error
            }
            let page = try Self.decode(ItemsResponse.self, data: data, response: response)
            // A success with no list in it is a failed read, never an empty list.
            guard let items = page.Items else {
                print("[Jellyfin] LIST: a success with no list in it, read as a failure")
                throw PlexAPIService.APIError.invalidResponse
            }
            collected.append(contentsOf: items)
            let total = page.TotalRecordCount ?? collected.count
            start += items.count
            onPage?(collected.count, total)
            // Cancelled part-way through a section (stall watchdog, or the user
            // leaving): stop paging and keep the pages already read. The caller turns
            // this into a LibraryScanInterrupted. Without it, a stall inside the FIRST
            // section discarded the whole scan, because the caller only preserved
            // partials once at least one section had completed.
            if Task.isCancelled { break }
            if items.isEmpty {
                // The server said there were more and sent none: a short list.
                if collected.count < total { short = ShortRead(count: collected.count, total: total) }
                break
            }
            if collected.count >= total { break }
        }
        return (collected, short)
    }

    /// Mirrors the Plex TV path: list series, then fetch each series' episodes in
    /// batches, stamping the series' provider IDs/genres onto every episode (episodes
    /// rarely carry their own TMDB id, and channel rules key off the series).
    private func fetchShowsSection(_ section: PlexSection, onBatch: PlexAPIService.ShowProgress? = nil) async throws -> [PlexMediaItem] {
        let series = try await fetchAllItems(parentId: section.key, includeItemTypes: "Series")
            .filter { JellyfinAPIService.isAskedType($0.itemType, asked: "Series") }
        // A show whose episodes fail, or end before the server's total, is not a show with no episodes (I-162): it is
        // asked once more after the others, one at a time (`ShowSecondPass`). The better answer goes in its place (a list
        // that ended short keeps what came), and one that is still not whole is a gap.
        var byShow = [ShowRead](repeating: .failure, count: series.count)
        var episodesSoFar = 0
        let batchSize = 10
        for batchStart in stride(from: 0, to: series.count, by: batchSize) {
            let batchEnd = min(batchStart + batchSize, series.count)
            // Shows are fetched together but kept in the order they were listed, not
            // the order their requests finish: the schedule reads the library in order,
            // so arrival order made every rescan build a different guide. Measured in
            // EpisodeBatchOrderHarnessTests.
            let batchResults = try await withThrowingTaskGroup(of: (Int, ShowRead).self) { group in
                for index in batchStart ..< batchEnd {
                    let show = series[index]
                    group.addTask { (index, await self.fetchEpisodes(for: show)) }
                }
                var found: [(Int, ShowRead)] = []
                for try await result in group { found.append(result) }
                return found
            }
            for (index, read) in batchResults {
                byShow[index] = read
                episodesSoFar += read.episodes.count
            }
            onBatch?(batchEnd, series.count, episodesSoFar)
        }
        let notWhole = byShow.indices.filter { !byShow[$0].isWhole }
        if !notWhole.isEmpty, !Task.isCancelled {
            let second = await ShowSecondPass.run(notWhole, width: 1) { index in await self.fetchEpisodes(for: series[index]) }
            for (index, read) in second.found { byShow[index] = byShow[index].better(read) }
        }
        for index in notWhole where !byShow[index].isWhole && !Task.isCancelled {
            incompleteReads.add()   // the section is no longer whole
            let read = byShow[index]
            gapRecorder.show(serverID: serverID, showKey: series[index].Id, title: series[index].Name ?? "",
                             loaded: read.episodes.count, short: read.short)
        }
        scanSkips.add(byShow.reduce(0) { $0 + $1.skipped })
        return byShow.flatMap(\.episodes)
    }

    /// One show's episodes: whole, ended short (the episodes that came are kept) or failed. The caller asks again, then
    /// records a gap. Episodes with no runtime are counted by the caller, for the read it keeps (`ShowRead.skipped`).
    private func fetchEpisodes(for show: JellyfinItem) async -> ShowRead {
        do {
            let read = try await fetchAllItemsCounted(parentId: show.Id, includeItemTypes: "Episode")
            let raw = read.items.filter { JellyfinAPIService.isAskedType($0.itemType, asked: "Episode") }
            let episodes = raw.compactMap { parseEpisodeItem($0, show: show, countsSkip: false) }
            if let short = read.short {
                print("[Jellyfin] SHOW: '\(show.Name ?? show.Id)' episodes ended short (\(short.count) of \(short.total))")
            }
            return ShowRead(episodes: episodes, short: read.short, failed: false, skipped: raw.count - episodes.count)
        } catch {
            print("[Jellyfin] SHOW: '\(show.Name ?? show.Id)' episodes failed (\(error))")
            return .failure
        }
    }

    /// One episode as the schedule reads it. The runtime is kept in seconds as well as floored minutes: the schedule
    /// gives the episode its real length as its slot (#315). Nil, and counted as skipped, when the server gave no runtime.
    func parseEpisodeItem(_ ep: JellyfinItem, show: JellyfinItem, countsSkip: Bool = true) -> PlexMediaItem? {
        let showGenres = show.Genres ?? []
        let durationMin = Self.minutes(fromTicks: ep.RunTimeTicks)
        guard durationMin > 0 else { if countsSkip { scanSkips.add() }; return nil }
        let s = ep.ParentIndexNumber.map { "S\(String(format: "%02d", $0))" } ?? ""
        let e = ep.IndexNumber.map { "E\(String(format: "%02d", $0))" } ?? ""
        let source = JellyfinItem.bestMediaSource(ep.MediaSources)
        return PlexMediaItem(
            id: PlexAPIService.compositeID(serverID: serverID, ratingKey: ep.Id),
            title: show.Name ?? ep.SeriesName ?? "",
            artist: nil,
            episodeTitle: ep.Name,
            seTag: (s + e).isEmpty ? nil : s + e,
            summary: ep.Overview ?? show.Overview ?? "",
            year: show.ProductionYear,
            originallyAvailableAt: Self.dateOnly(ep.PremiereDate ?? show.PremiereDate),
            contentRating: show.OfficialRating ?? ep.OfficialRating,
            duration: durationMin,
            ratingKey: ep.Id,
            partKey: source?.Id ?? ep.Id,      // stash MediaSourceId for URL builders
            container: source?.Container,
            videoCodec: source?.videoCodec,
            audioCodec: source?.audioCodec,
            videoProfile: source?.videoProfile,
            bitrate: source?.Bitrate.map { $0 / 1000 },
            genres: showGenres,
            rating: show.CommunityRating ?? 0,
            userRating: 0,
            type: .episode,
            thumb: ep.ImageTags?["Primary"] ?? show.ImageTags?["Primary"],
            art: show.ImageTags?["Backdrop"],
            viewCount: ServerWatchCount.viewCount(playCount: ep.UserData?.PlayCount, played: ep.UserData?.Played),
            addedAt: Self.unixSeconds(fromISO: ep.DateCreated),
            studio: show.Studios?.first?.Name,
            tmdbID: show.tmdbID,
            imdbID: show.imdbID,
            librarySource: .tv,
            serverID: serverID.isEmpty ? nil : serverID,
            videoBitDepth: source?.videoBitDepth,
            videoWidth: source?.videoWidth, videoHeight: source?.videoHeight,
            exactDurationSeconds: Self.seconds(fromTicks: ep.RunTimeTicks),
            showKey: show.Id,
            parentRatingKey: ep.SeasonId,
            countries: show.countryNames
        )
    }

    func parseMovieItem(_ item: JellyfinItem, isMusicSection: Bool) -> PlexMediaItem? {
        let durationMin = Self.minutes(fromTicks: item.RunTimeTicks)
        guard durationMin > 0 else { scanSkips.add(); return nil }
        var genres = item.Genres ?? []
        if isMusicSection && !genres.contains(where: { $0.lowercased().contains("music") }) {
            genres.append("Music Video")
        }
        // A dedicated music-video library is the primary path. As a fallback, a
        // short item tagged with a Music genre inside a regular Movies/TV library
        // is treated as a music video too — lets users route videos into HIGH
        // ROTATION without a separate library. The 10-min cap keeps musicals,
        // biopics, and concert films (90+ min) out.
        let isMusicVideo = isMusicSection
            || (durationMin <= 10 && genres.contains { $0.lowercased().contains("music") })
        let source = JellyfinItem.bestMediaSource(item.MediaSources)
        // Disc-stacked rips (Titanic part 1 + part 2 grouped by the server into one movie)
        // arrive as multiple MediaSources. Detect them so disc 2 plays after disc 1 through
        // the same advance machinery Plex multi-part movies already use, and so the
        // schedule blocks out the full runtime instead of disc 1's.
        let stack = MultiPartStack.detect(
            sources: (item.MediaSources ?? []).map { ($0.Id, $0.Name ?? $0.Path, $0.RunTimeTicks) }
        )
        let stackDurationMin = stack?.totalRunTimeTicks.map { Self.minutes(fromTicks: $0) }
        let parsed = MusicTitleParser.parse(item.Name ?? "")
        let title = isMusicVideo ? parsed.song : (item.Name ?? "")
        let artist = isMusicVideo ? parsed.artist : nil
        var built = PlexMediaItem(
            id: PlexAPIService.compositeID(serverID: serverID, ratingKey: item.Id),
            title: title,
            artist: artist,
            episodeTitle: nil,
            seTag: nil,
            summary: item.Overview ?? "",
            year: item.ProductionYear,
            originallyAvailableAt: Self.dateOnly(item.PremiereDate),
            contentRating: item.OfficialRating,
            duration: stackDurationMin ?? durationMin,
            ratingKey: item.Id,
            partKey: stack?.parts.first?.id ?? source?.Id ?? item.Id,
            container: source?.Container,
            videoCodec: source?.videoCodec,
            audioCodec: source?.audioCodec,
            videoProfile: source?.videoProfile,
            bitrate: source?.Bitrate.map { $0 / 1000 },
            genres: genres,
            rating: item.CommunityRating ?? 0,
            userRating: 0,
            type: .movie,
            thumb: item.ImageTags?["Primary"],
            art: item.ImageTags?["Backdrop"],
            viewCount: ServerWatchCount.viewCount(playCount: item.UserData?.PlayCount, played: item.UserData?.Played),
            addedAt: Self.unixSeconds(fromISO: item.DateCreated),
            studio: item.Studios?.first?.Name,
            tmdbID: item.tmdbID,
            imdbID: item.imdbID,
            librarySource: isMusicVideo ? .musicVideo : .movie,
            serverID: serverID.isEmpty ? nil : serverID,
            videoBitDepth: source?.videoBitDepth,
            videoWidth: source?.videoWidth, videoHeight: source?.videoHeight,
            exactDurationSeconds: Self.seconds(fromTicks: stack?.totalRunTimeTicks ?? item.RunTimeTicks),
            countries: item.countryNames
        )
        if let stack, stack.parts.count > 1 {
            built.additionalPartKeys = Array(stack.parts.dropFirst().map(\.id))
        }
        return built
    }

    /// Jellyfin runtimes are in 100-ns ticks. 600,000,000 ticks == 1 minute.
    /// What a library scan asks the server for, on Jellyfin and on Emby (which reads it from
    /// here). Emby 4.10 leaves `OfficialRating` and `CommunityRating` out of an Items answer
    /// unless they are named; Jellyfin 12.2 sends them anyway. Every channel rule that reads a
    /// certificate or a star rating (kids channels, the 9 PM hold, the `ratingMin` gate) needs
    /// them, so they are named for both (#204). The web tuner, the Roku and the Android app
    /// send the same list.
    static let scanFields = "ProviderIds,Overview,Genres,Studios,MediaSources,ProductionYear,PremiereDate,DateCreated,UserData,OfficialRating,CommunityRating,ProductionLocations"

    /// The runtime in seconds, kept next to the floored minutes so the schedule can give a programme its real length.
    static func seconds(fromTicks ticks: Int64?) -> Double? {
        guard let ticks, ticks > 0 else { return nil }
        return Double(ticks) / 10_000_000
    }

    static func minutes(fromTicks ticks: Int64?) -> Int {
        guard let ticks else { return 0 }
        return Int(ticks / 600_000_000)
    }

    /// Trims a Jellyfin ISO-8601 datetime down to the `YYYY-MM-DD` Plex used.
    /// Unix seconds from Jellyfin's ISO 8601 DateCreated — feeds the premiere scheduling
    /// window, which is why 0 (not "now") is the failure value: an unparseable date must
    /// read as "not recent", never as "added this second".
    static func unixSeconds(fromISO value: String?) -> Int {
        guard let value else { return 0 }
        if let date = ISO8601DateFormatter().date(from: value) { return Int(date.timeIntervalSince1970) }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value).map { Int($0.timeIntervalSince1970) } ?? 0
    }

    static func dateOnly(_ value: String?) -> String? {
        guard let value, value.count >= 10 else { return value }
        return String(value.prefix(10))
    }

    // MARK: - Collections
    // collection-discovery path is Plex-specific; for Jellyfin we return empty so the
    // app falls back to rule-based channels (which is the primary membership source).

    func loadCollections(sectionKey: String) async throws -> [PlexCollection] {
        // Jellyfin models collections as BoxSet items living in their own virtual folder
        // rather than as children of a library, so unlike Plex they cannot be fetched
        // per-section. Every movie section therefore receives the same global list and the
        // caller dedupes by id — the alternative, guessing which library a BoxSet "belongs"
        // to from its members, would drop any collection that spans two libraries.
        let items: [JellyfinItem] = try await MediaBrowserPaging.readAll(pageSize: MediaBrowserPaging.collectionPageSize) { start, limit in
            guard let req = request(path: "/Items", queryItems: MediaBrowserPaging.collectionQuery(userId: userId, start: start, limit: limit)) else {
                throw PlexAPIService.APIError.invalidResponse
            }
            let (data, response) = try await Self.session.data(for: req)
            let page = try Self.decode(ItemsResponse.self, data: data, response: response)
            return (page.Items ?? [], page.TotalRecordCount)
        }
        let boxSets = items.map {
            PlexCollection(
                ratingKey: $0.Id,
                title: $0.Name ?? "Untitled",
                childCount: $0.ChildCount,
                thumb: $0.ImageTags?["Primary"]
            )
        }
        print("[Jellyfin] COLLECTIONS: \(boxSets.count) BoxSets")
        return boxSets
    }

    /// Film and series ids inside a BoxSet. Film ids match the ratingKeys parsed in
    /// `parseMovieItem`; a series id matches the `showKey` on that series' episodes, so
    /// the shared collection matcher can expand it (CollectionMemberIndex). Asking for
    /// Movie alone dropped every series, so a BoxSet of shows read as empty.
    func loadCollectionItems(collectionKey: String) async throws -> [String] {
        try await fetchAllItems(parentId: collectionKey, includeItemTypes: "Movie,Series").map(\.Id)
    }

    // MARK: - Stream URLs

    // Mirror the AVPlayer-native capability sets used by PlexAPIService.
    private static let supportedAudioCodecs: Set<String> = ["aac", "ac3", "eac3", "mp3", "alac", "flac"]
    private static let directPlayContainers: Set<String> = ["mp4", "mov", "m4v"]

    // Apple TV 4K decodes HEVC in hardware; Apple TV HD (4th gen) does not. Used to gate
    // HEVC passthrough on the transcode path so we never hand an incapable device HEVC.
    static let deviceSupportsHEVC: Bool = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)

    func buildDirectPlayURL(for item: PlexMediaItem) -> URL? {
        if let container = item.container?.lowercased(), !Self.directPlayContainers.contains(container) {
            return nil
        }
        // Codec and bit depth: 10-bit H.264 opens fine and plays as sound over a black picture.
        if !CodecSupport.canDecodeVideo(codec: item.videoCodec?.lowercased(), bitDepth: item.videoBitDepth,
                                        hevcCapable: CodecSupport.deviceSupportsHEVC) {
            return nil
        }
        // HEVC in MP4 renders only when tagged hvc1, and most encodes are hev1 (ffmpeg's
        // default): sound over a black picture. The library listing does not carry the tag,
        // so let PlaybackInfo decide. Its profile requires hvc1: the server direct-plays what
        // it knows is hvc1 and remuxes the rest (video copied) into HLS tagged hvc1.
        if PlexAPIService.needsServerRemux(container: item.container, videoCodec: item.videoCodec) {
            return nil
        }
        if let audioCodec = item.audioCodec?.lowercased(), !Self.supportedAudioCodecs.contains(audioCodec) {
            return nil
        }
        // `stream.mp4`, not `stream`: see JellyfinPlaybackResolver.staticStreamURL.
        return JellyfinPlaybackResolver.staticStreamURL(
            serverURL: serverURL, itemId: item.ratingKey,
            mediaSourceId: item.partKey ?? item.ratingKey, apiKey: accessToken
        )
    }

    func buildTranscodeURL(for item: PlexMediaItem) -> URL? {
        buildTranscodeURL(for: item, sessionID: UUID().uuidString)
    }

    /// The hand-built HLS stream: the runtime fallback after a failed direct play, and the
    /// fallback when PlaybackInfo hands back no TranscodingUrl. It carries a client-made
    /// `PlaySessionId`, as Emby's always has (`EmbyAPIService.buildTranscodeURL(for:sessionID:)`)
    /// and as Jellyfin's own TranscodingUrl does. Jellyfin itself plays without one, but
    /// servers that copy its API can require it: Silo answers the master HTTP 400 without it
    /// (GitHub #396, every HEVC title on that server). The id also lets `stopTranscode` end
    /// this encode on the next channel change.
    func buildTranscodeURL(for item: PlexMediaItem, sessionID: String) -> URL? {
        guard var components = URLComponents(string: "\(serverURL)/Videos/\(item.ratingKey)/master.m3u8") else { return nil }
        // CRITICAL: AVPlayer only renders HEVC from fMP4 HLS segments. The old code shipped
        // MPEG-TS ("ts") AND told Jellyfin HEVC was acceptable, so an h265 source was copied
        // straight into a TS segment — which plays the audio but shows a black screen. Fix:
        // request fMP4 segments, and only accept HEVC when the device can decode it (otherwise
        // Jellyfin transcodes to H.264, which plays on every Apple TV). Audio drops the lossless
        // codecs (alac/flac) that can produce silent HLS playback.
        let videoCodecs = Self.deviceSupportsHEVC ? "h264,hevc" : "h264"
        let audioCodecs = "aac,ac3,eac3,mp3"
        components.queryItems = [
            .init(name: "MediaSourceId", value: item.partKey ?? item.ratingKey),
            .init(name: "api_key", value: accessToken),
            .init(name: "DeviceId", value: deviceID),
            .init(name: "PlaySessionId", value: sessionID),
            .init(name: "VideoCodec", value: videoCodecs),
            .init(name: "AudioCodec", value: audioCodecs),
            .init(name: "VideoBitrate", value: "\(StreamQuality.current.maxBitrateBps)"),
            .init(name: "MaxWidth", value: "\(StreamQuality.current.width)"),
            .init(name: "TranscodingMaxAudioChannels", value: "6"),
            .init(name: "SegmentContainer", value: "mp4"),
        ]
        return components.url.map { Self.addingApiKey($0, token: accessToken) }
    }

    /// Adds `ApiKey` beside `api_key` on a URL AVPlayer fetches without our headers.
    ///
    /// Jellyfin 12.2 ignores `api_key` unless the admin turns on "legacy authorization",
    /// and a fresh install has it off (`EnableLegacyAuthorization` false in system.xml).
    /// The hand-built HLS URLs carried only `api_key`, so on such a server the runtime
    /// fallback after a failed direct play, and the 1080p starvation rung, were answered
    /// 401 before ffmpeg started. The failure probe then retried the master playlist with
    /// the Authorization header, got 200, and the card said "This one wouldn't play" with
    /// no reason. Measured 2026-10-12: master.m3u8 with `api_key` 401, with `ApiKey` 200,
    /// and `api_key` 200 again once legacy authorization was switched on. `api_key` stays
    /// for servers older than `ApiKey`. PlaybackInfo's TranscodingUrl already has `ApiKey`.
    static func addingApiKey(_ url: URL, token: String) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = c.queryItems ?? []
        guard !items.contains(where: { $0.name == "ApiKey" }) else { return url }
        items.append(.init(name: "ApiKey", value: token))
        c.queryItems = items
        return c.url ?? url
    }

    // MARK: - Playback negotiation (PlaybackInfo) + session lifecycle

    /// The PlaybackInfo POST. `serverStreamOnly` is the retry after a direct play failed;
    /// see `JellyfinPlaybackResolver.playbackInfoBody`.
    func playbackInfoRequest(for item: PlexMediaItem, serverStreamOnly: Bool) -> URLRequest? {
        playbackInfoRequest(for: item, serverStreamOnly: serverStreamOnly, burningSubtitle: nil)
    }

    /// `burningSubtitle`: the forced track to burn in; see `JellyfinPlaybackResolver.forcedSubtitleToBurn`.
    func playbackInfoRequest(for item: PlexMediaItem, serverStreamOnly: Bool, burningSubtitle: Int?) -> URLRequest? {
        guard var components = URLComponents(string: "\(serverURL)/Items/\(item.ratingKey)/PlaybackInfo") else {
            return nil
        }
        components.queryItems = [.init(name: "userId", value: userId)]
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        // Short timeout: this is a quick negotiation, not a stream. If it hangs we must
        // fall through fast (to the hand-built URL) rather than hold the tuning screen.
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.authorizationHeader(deviceID: deviceID, token: accessToken), forHTTPHeaderField: "Authorization")
        let body = JellyfinPlaybackResolver.playbackInfoBody(
            mediaSourceId: item.partKey ?? item.ratingKey,
            supportsHEVC: Self.deviceSupportsHEVC,
            serverStreamOnly: serverStreamOnly,
            burningSubtitle: burningSubtitle
        )
        guard let encoded = try? JSONEncoder().encode(body) else { return nil }
        req.httpBody = encoded
        return req
    }

    /// Asks Jellyfin how to play a transcode-bound item. Sending a DeviceProfile lets the
    /// server decide direct-stream/remux vs transcode and hand back a TranscodingUrl with a
    /// real PlaySessionId. Falls back to the hand-built `buildTranscodeURL` on any failure.
    /// NOTE: we deliberately do NOT send StartTimeTicks — the app seeks client-side after
    /// readyToPlay, so a server-side offset would double-apply.
    func resolveTranscodePlayback(for item: PlexMediaItem) async -> PlaybackResolution? {
        await negotiatePlayback(for: item, serverStreamOnly: false)
    }

    private func negotiatePlayback(for item: PlexMediaItem, serverStreamOnly: Bool) async -> PlaybackResolution? {
        await negotiatePlayback(
            for: item, serverStreamOnly: serverStreamOnly,
            preferredSubtitleLanguage: SubtitleSelectionLogic.currentSubtitleLanguage(),
            send: { try await Self.session.data(for: $0) }
        )
    }

    /// The PlaybackInfo exchange, with how requests are sent as a parameter so tests can
    /// answer them. A second request burns a forced subtitle track; see
    /// `JellyfinPlaybackResolver.negotiate`.
    func negotiatePlayback(
        for item: PlexMediaItem,
        serverStreamOnly: Bool,
        preferredSubtitleLanguage: String,
        audioLanguage: String = SubtitleSelectionLogic.currentAudioLanguage(),
        send: JellyfinPlaybackResolver.PlaybackInfoSend
    ) async -> PlaybackResolution? {
        let msid = item.partKey ?? item.ratingKey
        do {
            return try await JellyfinPlaybackResolver.negotiate(
                request: { playbackInfoRequest(for: item, serverStreamOnly: serverStreamOnly, burningSubtitle: $0) },
                serverURL: serverURL, apiKey: accessToken, itemId: item.ratingKey, mediaSourceId: msid,
                serverStreamOnly: serverStreamOnly, preferredSubtitleLanguage: preferredSubtitleLanguage,
                audioLanguage: audioLanguage, send: send,
                stopRefused: { await self.stopTranscode(playSessionId: $0) }
            ) ?? fallbackResolution(for: item)
        } catch {
            print("[Plex90] PlaybackInfo failed for \(item.ratingKey): \(error) — falling back to hand-built URL")
            return fallbackResolution(for: item)
        }
    }

    /// The server stream after a direct play gave no picture or starved. Never the static
    /// file: PlaybackInfo is asked with direct play and direct stream off, and if it still
    /// offers nothing but the file, the hand-built HLS stream is used instead.
    func resolveServerStream(for item: PlexMediaItem, offsetSeconds: Int) async -> (resolution: PlaybackResolution, startsAtOffset: Bool)? {
        guard let r = await negotiatePlayback(for: item, serverStreamOnly: true) else { return nil }
        return JellyfinPlaybackResolver.offsetPlayback(r, offsetSeconds: offsetSeconds)
    }

    /// The client seeks to the offset itself. Jellyfin rejects `StartTimeTicks` on HLS
    /// segment requests and its playlist always runs from zero; see
    /// `JellyfinPlaybackResolver.offsetPlayback` for the measurements.
    func resolveTranscodePlayback(for item: PlexMediaItem, offsetSeconds: Int) async -> (resolution: PlaybackResolution, startsAtOffset: Bool)? {
        guard let r = await resolveTranscodePlayback(for: item) else { return nil }
        return JellyfinPlaybackResolver.offsetPlayback(r, offsetSeconds: offsetSeconds)
    }

    func cappedTranscodeURL(for item: PlexMediaItem, offsetSeconds: Int, sessionID: String) -> URL? {
        JellyfinPlaybackResolver.cappedTranscodeURL(
            serverURL: serverURL, item: item, accessToken: accessToken,
            deviceID: deviceID, sessionID: sessionID, supportsHEVC: Self.deviceSupportsHEVC
        ).map { Self.addingApiKey($0, token: accessToken) }
    }

    /// Jellyfin rejects a start time on segment requests, so the capped stream starts at
    /// zero and the caller seeks. Same as the first attempt.
    var cappedStreamStartsAtOffset: Bool { false }

    /// Hand the session id back so the transcode it starts is stopped on the next channel
    /// change, the same as a PlaybackInfo session (and as Emby does).
    private func fallbackResolution(for item: PlexMediaItem) -> PlaybackResolution? {
        let sessionID = UUID().uuidString
        guard let url = buildTranscodeURL(for: item, sessionID: sessionID) else { return nil }
        return PlaybackResolution(url: url, playSessionId: sessionID, isDirectPlay: false)
    }

    func reportWatchActivity(
        itemId: String,
        mediaSourceId: String,
        playSessionId: String,
        positionTicks: Int,
        event: MediaServerPlaybackReport.Event
    ) async -> Bool {
        await MediaServerPlaybackReport.post(
            serverURL: serverURL,
            authorization: Self.authorizationHeader(deviceID: deviceID, token: accessToken),
            event: event,
            itemId: itemId,
            mediaSourceId: mediaSourceId,
            playSessionId: playSessionId,
            positionTicks: positionTicks
        )
    }

    func markWatched(itemId: String) async {
        await MediaServerPlaybackReport.markPlayed(
            serverURL: serverURL,
            authorization: Self.authorizationHeader(deviceID: deviceID, token: accessToken),
            userId: userId,
            itemId: itemId
        )
    }

    var watchStateGuard: any WatchStateGuarding {
        MediaServerWatchStateGuard(
            serverURL: serverURL,
            authorization: Self.authorizationHeader(deviceID: deviceID, token: accessToken),
            userId: userId,
            transport: URLSessionReportTransport.shared
        )
    }

    /// Frees a server-side transcode session immediately rather than waiting on Jellyfin's
    /// inactivity timeout. Fire-and-forget; failures are ignored.
    func stopTranscode(playSessionId: String?) async {
        guard let psid = playSessionId, !psid.isEmpty else { return }
        if var c = URLComponents(string: "\(serverURL)/Videos/ActiveEncodings") {
            c.queryItems = [
                .init(name: "deviceId", value: deviceID),
                .init(name: "playSessionId", value: psid),
                .init(name: "api_key", value: accessToken),
            ]
            if let url = c.url {
                var r = URLRequest(url: url)
                r.httpMethod = "DELETE"
                baseHeaders.forEach { r.setValue($1, forHTTPHeaderField: $0) }
                _ = try? await Self.session.data(for: r)
            }
        }
        if let url = URL(string: "\(serverURL)/Sessions/Playing/Stopped") {
            var r = URLRequest(url: url)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue(Self.authorizationHeader(deviceID: deviceID, token: accessToken), forHTTPHeaderField: "Authorization")
            r.httpBody = try? JSONEncoder().encode(["PlaySessionId": psid])
            _ = try? await Self.session.data(for: r)
        }
    }

    /// The poster URLs to try, best first: an episode's season Primary image, then its series', then its own; a
    /// film's own (#312's chain, on Jellyfin and Emby). Emby reads the same paths (EmbyAPIService calls this).
    static func posterURLs(serverURL: String, for item: PlexMediaItem, width: Int) -> [URL] {
        var ids: [String] = []
        if item.type == .episode {
            if let season = item.parentRatingKey, !season.isEmpty { ids.append(season) }
            if let series = item.showKey, !series.isEmpty, !ids.contains(series) { ids.append(series) }
        }
        if !ids.contains(item.ratingKey) { ids.append(item.ratingKey) }
        return ids.compactMap { id in
            var components = URLComponents(string: "\(serverURL)/Items/\(id)/Images/Primary")
            components?.queryItems = [.init(name: "maxWidth", value: "\(width)")]
            return components?.url
        }
    }

    func posterURLs(for item: PlexMediaItem, width: Int = 300) -> [URL] {
        Self.posterURLs(serverURL: serverURL, for: item, width: width)
    }

    func thumbnailURL(for item: PlexMediaItem, width: Int = 400) -> URL? {
        guard var components = URLComponents(string: "\(serverURL)/Items/\(item.ratingKey)/Images/Primary") else { return nil }
        var query: [URLQueryItem] = [.init(name: "maxWidth", value: "\(width)")]
        if let tag = item.thumb { query.append(.init(name: "tag", value: tag)) }
        components.queryItems = query
        return components.url
    }

    // MARK: - Authentication (static — called from onboarding)

    /// Result of a successful login, ready to persist + construct a service from.
    struct AuthResult: Sendable {
        let accessToken: String
        let userId: String
        let serverID: String
        let serverName: String
    }

    /// Username/password auth against a specific server URL.
    static func authenticate(serverURL: String, username: String, password: String) async throws -> AuthResult {
        guard let url = URL(string: "\(serverURL)/Users/AuthenticateByName") else {
            throw PlexAPIService.APIError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = SignInRequest.timeout
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(authorizationHeader(deviceID: PlexAPIService.clientID, token: ""), forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(["Username": username, "Pw": password])

        let (data, response) = try await session.data(for: req)
        let result = try decodeSignIn(AuthenticationResult.self, data: data, response: response)
        guard let token = result.AccessToken, let uid = result.User?.Id else {
            throw PlexAPIService.APIError.unauthorized
        }
        return AuthResult(accessToken: token, userId: uid,
                          serverID: result.ServerId ?? "", serverName: result.User?.ServerName ?? "Jellyfin Server")
    }

    // MARK: - Quick Connect

    struct QuickConnectInit: Sendable { let code: String; let secret: String }

    /// How a sign-in request is sent. The app uses `session`; tests pass a recorder.
    typealias SignInSend = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Starts a Quick Connect session; user approves `code` in their Jellyfin dashboard.
    static func quickConnectInitiate(serverURL: String) async throws -> QuickConnectInit {
        try await quickConnectInitiate(serverURL: serverURL) { try await session.data(for: $0) }
    }

    /// Jellyfin 10.9 made Initiate a POST and kept GET as a legacy route; 12.0 removed the
    /// GET, so 12.x answers it 405 (measured on 12.2.0). 10.7 and 10.8 have only the GET.
    /// POST first, then GET only when the server says the method or route is wrong.
    static func quickConnectInitiateRetriesWithGET(statusCode: Int) -> Bool {
        statusCode == 405 || statusCode == 404
    }

    static func quickConnectInitiate(serverURL: String, send: SignInSend) async throws -> QuickConnectInit {
        guard let url = URL(string: "\(serverURL)/QuickConnect/Initiate") else {
            throw PlexAPIService.APIError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = SignInRequest.timeout
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(authorizationHeader(deviceID: PlexAPIService.clientID, token: ""), forHTTPHeaderField: "Authorization")
        var (data, response) = try await send(req)
        if let status = (response as? HTTPURLResponse)?.statusCode,
           quickConnectInitiateRetriesWithGET(statusCode: status) {
            req.httpMethod = "GET"
            (data, response) = try await send(req)
        }
        let decoded = try decodeSignIn(QuickConnectResult.self, data: data, response: response)
        guard let code = decoded.Code, let secret = decoded.Secret else {
            throw PlexAPIService.APIError.invalidResponse
        }
        return QuickConnectInit(code: code, secret: secret)
    }

    /// Polls once; returns true when the user has approved the code.
    static func quickConnectCheck(serverURL: String, secret: String) async throws -> Bool {
        guard var components = URLComponents(string: "\(serverURL)/QuickConnect/Connect") else {
            throw PlexAPIService.APIError.invalidResponse
        }
        components.queryItems = [.init(name: "Secret", value: secret)]
        guard let url = components.url else { throw PlexAPIService.APIError.invalidResponse }
        var req = URLRequest(url: url)
        req.timeoutInterval = SignInRequest.timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(authorizationHeader(deviceID: PlexAPIService.clientID, token: ""), forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: req)
        return (try decodeSignIn(QuickConnectResult.self, data: data, response: response).Authenticated) ?? false
    }

    /// Exchanges an approved Quick Connect secret for an access token.
    static func quickConnectAuthenticate(serverURL: String, secret: String) async throws -> AuthResult {
        guard let url = URL(string: "\(serverURL)/Users/AuthenticateWithQuickConnect") else {
            throw PlexAPIService.APIError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = SignInRequest.timeout
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(authorizationHeader(deviceID: PlexAPIService.clientID, token: ""), forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(["Secret": secret])
        let (data, response) = try await session.data(for: req)
        let result = try decodeSignIn(AuthenticationResult.self, data: data, response: response)
        guard let token = result.AccessToken, let uid = result.User?.Id else {
            throw PlexAPIService.APIError.unauthorized
        }
        return AuthResult(accessToken: token, userId: uid,
                          serverID: result.ServerId ?? "", serverName: result.User?.ServerName ?? "Jellyfin Server")
    }
}

// MARK: - Decodable response models

private struct PublicSystemInfo: Decodable {
    let ServerName: String?
    let Version: String?
    let Id: String?
}

private struct AuthenticationResult: Decodable {
    let AccessToken: String?
    let ServerId: String?
    let User: JellyfinUser?
    struct JellyfinUser: Decodable {
        let Id: String?
        let Name: String?
        let ServerName: String?
    }
}

private struct QuickConnectResult: Decodable {
    let Code: String?
    let Secret: String?
    let Authenticated: Bool?
}

/// The collection list (BoxSets) in pages (#318). It was one request with no StartIndex or Limit, and a server with an
/// auto-collections plugin can hold thousands; the web tuner reads 500 at a time. Pages until the server's
/// TotalRecordCount is reached, or a short or empty page says there are no more. Jellyfin and Emby both use it.
enum MediaBrowserPaging {
    static let collectionPageSize = 500

    /// Reads every page through `fetch(startIndex, limit)`, which returns that page's items and the server's total.
    static func readAll<T>(pageSize: Int, maxPages: Int = 1000,
                           fetch: (_ start: Int, _ limit: Int) async throws -> (items: [T], total: Int?)) async throws -> [T] {
        var collected: [T] = []
        for _ in 0..<maxPages {
            let page = try await fetch(collected.count, pageSize)
            collected.append(contentsOf: page.items)
            if page.items.isEmpty || page.items.count < pageSize { break }
            if let total = page.total, collected.count >= total { break }
            if Task.isCancelled { break }
        }
        return collected
    }

    /// Reads the first page, then the rest with up to `ahead` requests in flight, handed back in order. Not wired
    /// into the library scan yet (#318): the gain depends on whether the server builds pages in parallel, which a
    /// model can't say. `MediaBrowserPagingTests` measures it against a model server.
    static func readAllAhead<T: Sendable>(pageSize: Int, ahead: Int,
                                          fetch: @escaping @Sendable (_ start: Int, _ limit: Int) async throws -> (items: [T], total: Int?)) async throws -> [T] {
        let first = try await fetch(0, pageSize)
        guard let total = first.total, first.items.count == pageSize, total > pageSize else { return first.items }
        let starts = Array(stride(from: pageSize, to: total, by: pageSize))
        var pages = [Int: [T]]()
        try await withThrowingTaskGroup(of: (Int, [T]).self) { group in
            var next = 0
            func launch() {
                guard next < starts.count else { return }
                let start = starts[next]; next += 1
                group.addTask { (start, try await fetch(start, pageSize).items) }
            }
            for _ in 0..<max(1, ahead) { launch() }
            for try await (start, items) in group {
                pages[start] = items
                launch()
            }
        }
        return first.items + starts.flatMap { pages[$0] ?? [] }
    }

    /// One page of a library scan, shared by Jellyfin and Emby. `CollapseBoxSetItems=false`
    /// because with the server's "group movies into collections" on, a recursive Movie query
    /// hands back each collection as one BoxSet in place of the films inside it, and the scan
    /// keeps only Movie rows, so every film in a collection went missing (I-148: a lab server
    /// returned 3 of 8 films with grouping on, all 8 with this flag; off, 8 either way).
    static func scanQuery(userId: String, parentId: String, includeItemTypes: String,
                          start: Int, limit: Int) -> [URLQueryItem] {
        [
            .init(name: "userId", value: userId),
            .init(name: "ParentId", value: parentId),
            .init(name: "Recursive", value: "true"),
            .init(name: "IncludeItemTypes", value: includeItemTypes),
            .init(name: "CollapseBoxSetItems", value: "false"),
            // DateCreated is what parseMovieItem reads for addedAt. Without it in
            // this list Emby items all came back with addedAt 0, so the schedule's
            // premiere promotion could never fire on an Emby server. OfficialRating
            // and CommunityRating are the same story (#204): Emby 4.10 sends them
            // only when named, and every title read as unrated without them.
            .init(name: "Fields", value: JellyfinAPIService.scanFields),
            .init(name: "StartIndex", value: "\(start)"),
            .init(name: "Limit", value: "\(limit)"),
            .init(name: "SortBy", value: "SortName"),
        ]
    }

    static func collectionQuery(userId: String, start: Int, limit: Int) -> [URLQueryItem] {
        [
            .init(name: "userId", value: userId),
            .init(name: "IncludeItemTypes", value: "BoxSet"),
            .init(name: "Recursive", value: "true"),
            .init(name: "Fields", value: "ChildCount"),
            .init(name: "SortBy", value: "SortName"),
            .init(name: "StartIndex", value: "\(start)"),
            .init(name: "Limit", value: "\(limit)"),
        ]
    }
}

private struct ItemsResponse: Decodable {
    let Items: [JellyfinItem]?
    let TotalRecordCount: Int?
}

struct JellyfinItem: Decodable {
    let Id: String
    let Name: String?
    let SeriesName: String?
    let Overview: String?
    let ProductionYear: Int?
    let PremiereDate: String?
    let DateCreated: String?
    /// BoxSet member count. Only requested when listing collections.
    let ChildCount: Int?
    let OfficialRating: String?
    let CommunityRating: Double?
    let RunTimeTicks: Int64?
    let Genres: [String]?
    let CollectionType: String?
    let ParentIndexNumber: Int?
    let IndexNumber: Int?
    /// Episodes: the season they are in. Its Primary image is the episode's poster first (as Plex's season poster).
    let SeasonId: String?
    let ProviderIds: [String: String]?
    let Studios: [Studio]?
    /// Production countries ("United Kingdom"), asked for in `scanFields`. The country rule reads them.
    let ProductionLocations: [String]?
    let MediaSources: [MediaSource]?
    let ImageTags: [String: String]?
    let UserData: UserData?
    /// "Movie", "Series", "Episode", "MusicVideo", "Playlist", "Audio", "BoxSet" and so on.
    let itemType: String?

    enum CodingKeys: String, CodingKey {
        case Id, Name, SeriesName, Overview, ProductionYear, PremiereDate, DateCreated, ChildCount
        case OfficialRating, CommunityRating, RunTimeTicks, Genres, CollectionType, ParentIndexNumber
        case IndexNumber, ProviderIds, Studios, MediaSources, ImageTags, UserData, SeasonId, ProductionLocations
        case itemType = "Type"
    }

    struct Studio: Decodable { let Name: String? }

    /// `ProductionLocations` as the server names them, nil when it lists none.
    var countryNames: [String]? {
        let names = (ProductionLocations ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return names.isEmpty ? nil : names
    }
    struct UserData: Decodable {
        let Played: Bool?
        let PlayCount: Int?
    }

    struct MediaSource: Decodable {
        let Id: String?
        let Name: String?
        let Path: String?
        let RunTimeTicks: Int64?
        let Container: String?
        let Bitrate: Int?
        let MediaStreams: [MediaStream]?

        struct MediaStream: Decodable {
            let streamType: String?
            let Codec: String?
            let Profile: String?
            let Width: Int?
            let Height: Int?
            let BitDepth: Int?
            /// Emby only: "DoviProfile50", "DoviProfile81", "Hdr10", "None". Jellyfin does
            /// not send it. See `EmbyAPIService.doviProfile(extendedVideoSubType:)`.
            let ExtendedVideoSubType: String?

            enum CodingKeys: String, CodingKey {
                case streamType = "Type"
                case Codec, Profile, Width, Height, BitDepth, ExtendedVideoSubType
            }
        }

        var videoCodec: String? { MediaStreams?.first(where: { $0.streamType == "Video" })?.Codec }
        var audioCodec: String? { MediaStreams?.first(where: { $0.streamType == "Audio" })?.Codec }
        var videoProfile: String? { MediaStreams?.first(where: { $0.streamType == "Video" })?.Profile }
        var videoHeight: Int? { MediaStreams?.first(where: { $0.streamType == "Video" })?.Height }
        var videoWidth: Int? { MediaStreams?.first(where: { $0.streamType == "Video" })?.Width }
        var videoBitDepth: Int? { MediaStreams?.first(where: { $0.streamType == "Video" })?.BitDepth }
        var videoExtendedSubType: String? { MediaStreams?.first(where: { $0.streamType == "Video" })?.ExtendedVideoSubType }
    }

    /// Highest-quality source: max bitrate, tie-broken on video height. Falls back to the first
    /// when none report a bitrate, preserving prior behavior for libraries without that metadata.
    static func bestMediaSource(_ sources: [MediaSource]?) -> MediaSource? {
        guard let sources, !sources.isEmpty else { return nil }
        guard sources.contains(where: { $0.Bitrate != nil }) else { return sources.first }
        return sources.max { a, b in
            let ba = a.Bitrate ?? Int.min, bb = b.Bitrate ?? Int.min
            if ba != bb { return ba < bb }
            return (a.videoHeight ?? 0) < (b.videoHeight ?? 0)
        }
    }

    /// Provider IDs are case-sensitive keys in Jellyfin ("Tmdb", "Imdb"); match leniently.
    private func providerID(_ name: String) -> String? {
        guard let ids = ProviderIds else { return nil }
        if let exact = ids[name] { return exact }
        return ids.first(where: { $0.key.caseInsensitiveCompare(name) == .orderedSame })?.value
    }

    var tmdbID: String? { providerID("Tmdb") }
    var imdbID: String? { providerID("Imdb") }
}
