import Foundation

/// Turns a library plus its TMDB enrichment into the franchise channel list.
///
/// Pure and injectable on purpose: it takes the items and an enrichment lookup as
/// arguments and returns value types, so it unit-tests without a network, a server,
/// or `AppState`. Phase 2 feeds its output into Settings and the guide; this file only
/// decides WHAT the franchise channels are, never renders or schedules them.
///
/// Two sources feed a franchise:
///   1. Movies grouped by TMDB `franchiseID` (`belongs_to_collection`). A group with no
///      stock channel makes a dynamic channel once its films and episodes run 12 hours
///      (a curated one also builds from its shows, see `dynamicQualifies`). This is the
///      "found in your library" source. For DICTIONARY franchises, films that TMDB
///      leaves outside any collection (Rogue One, Bumblebee) also join by title: an
///      explicit `filmTitles` entry or a `nameMatchToken`. Auto-found franchises stay
///      franchiseID-only so a token cannot over-match.
///   2. TV shows, which have no `franchiseID`, joined by name-match against the
///      franchise name or by an explicit `FranchiseDictionary` entry.
///
/// The dictionary also merges several collections into one franchise and folds found
/// films/shows into a stock `channels.json` channel (ids 100-106, CH 300-306) instead of making a
/// duplicate.
///
/// The web tuner runs the same rules from `scripts/nostalgex-franchise-builder.js`.
/// Both read `franchises.json` and both must reproduce `scripts/franchise-golden.json`
/// (`FranchiseGoldenTests` here, `npm run test:franchises` there). Change a rule in
/// both files, then add a golden case.
enum FranchiseChannelBuilder {

    /// One resolved franchise: either a fold into an existing stock channel, or a new
    /// dynamic channel.
    struct FranchiseGrouping: Equatable {
        enum Placement: Equatable {
            /// Folds into this stock `channels.json` channel. No duplicate is made.
            case stock(channelID: Int)
            /// Its own runtime channel (like a discovered-collection channel).
            case dynamic
        }

        /// Channel-ready display name, upper-cased.
        let name: String
        let placement: Placement
        /// Movies claimed by `franchiseID`.
        let movies: [PlexMediaItem]
        /// TV items joined by name-match or dictionary.
        let tvItems: [PlexMediaItem]
        /// TMDB collection ids merged into this franchise (sorted, for diagnostics).
        let mergedFranchiseIDs: [Int]
        /// True when a `FranchiseDictionary` entry drove this grouping.
        let fromDictionary: Bool

        var allItems: [PlexMediaItem] { movies + tvItems }
        var itemCount: Int { movies.count + tvItems.count }

        /// Identity that survives a relaunch, a rescan and (later) an iCloud sync, so a
        /// per-franchise on/off choice can be stored as a plain string. A dictionary
        /// franchise is keyed by its canonical name; an auto-found one by the TMDB
        /// collection id that grouped it, which never changes for a given collection.
        var stableID: String {
            if fromDictionary { return "dict:\(name)" }
            return "tmdb:\(mergedFranchiseIDs.first ?? 0)"
        }

        static func == (lhs: FranchiseGrouping, rhs: FranchiseGrouping) -> Bool {
            lhs.name == rhs.name
                && lhs.placement == rhs.placement
                && lhs.movies.map(\.id) == rhs.movies.map(\.id)
                && lhs.tvItems.map(\.id) == rhs.tvItems.map(\.id)
                && lhs.mergedFranchiseIDs == rhs.mergedFranchiseIDs
                && lhs.fromDictionary == rhs.fromDictionary
        }
    }

    /// Build the franchise channel list.
    ///
    /// - Parameters:
    ///   - movies: library movie items (anything whose `type` is `.movie`).
    ///   - tvItems: library TV items (one per show is enough; episodes also work).
    ///   - enrichmentFor: resolves a TMDB enrichment for an item, or nil when the item
    ///     is not enriched yet. Injected so the builder stays pure.
    ///   - availableStockChannelIDs: which stock channels actually exist in the current
    ///     lineup. A franchise only folds into a stock channel that is present.
    ///   - definitions: the stock dictionary (overridable for tests).
    ///   - minimumFilms: the films gate up to 1.0.35, still the gate for a kept channel.
    ///   - minimumMinutes: the runtime a dynamic channel needs (12 hours since 1.0.36).
    ///     Stock folds are not gated.
    ///   - kept: stable ids of franchise channels the viewer already has (they hold a
    ///     static number). These keep the old gate, so the 12 hour rule never takes a
    ///     channel away; it only stops new small ones.
    ///   - keepAll: every franchise keeps the old gate (the first build after the update,
    ///     before the numbers are frozen).
    static func build(
        movies: [PlexMediaItem],
        tvItems: [PlexMediaItem] = [],
        enrichmentFor: (PlexMediaItem) -> MediaEnrichment?,
        availableStockChannelIDs: Set<Int> = [],
        definitions: [FranchiseDefinition] = FranchiseDictionary.all,
        minimumFilms: Int = 3,
        minimumMinutes: Int = FranchiseChannelBuilder.minimumMinutes,
        kept: Set<String> = [],
        keepAll: Bool = false
    ) -> [FranchiseGrouping] {

        let byCollectionID: [Int: FranchiseDefinition] = {
            var map: [Int: FranchiseDefinition] = [:]
            for def in definitions where !def.studioRuled {
                for id in def.tmdbCollectionIDs { map[id] = def }
            }
            return map
        }()

        // A working bucket keyed either by a dictionary franchise's canonical name or by
        // a found franchise's own id ("found:<fid>").
        struct Bucket {
            var name: String
            var definition: FranchiseDefinition?
            var movies: [PlexMediaItem] = []
            var tvItems: [PlexMediaItem] = []
            var franchiseIDs: Set<Int> = []
        }
        var buckets: [String: Bucket] = [:]
        // Remembers which key a given dictionary franchise lives under, so TV and extra
        // movie collections merge into the same bucket.
        func keyForDefinition(_ def: FranchiseDefinition) -> String { "dict:\(def.canonicalName)" }

        // MARK: 1. Movies, placed once each, in priority order

        // A film lands in exactly one bucket:
        //   a. its franchiseID is a dictionary collection  -> that dictionary franchise
        //   b. its title is in a dictionary `filmTitles` list, or contains a dictionary
        //      `nameMatchToken`                            -> that dictionary franchise
        //   c. it has some other franchiseID               -> an auto-found franchise
        //   d. otherwise it is not a franchise film.
        // (b) exists because TMDB leaves some franchise films outside any collection
        // (Rogue One, Solo, Bumblebee, Rise of the Beasts all have
        // belongs_to_collection: null). It applies to dictionary franchises only, so a
        // token can never over-match an auto-found franchise the dictionary does not
        // know about; those stay franchiseID-only.
        var autoFoundNames: [Int: String] = [:]   // fid -> cleaned franchiseName
        // Auto-found films wait until every collection has its name, then go into one
        // bucket per merge key (see `franchiseMergeKey`), in input order.
        var autoFoundFilms: [(movie: PlexMediaItem, fid: Int)] = []
        for movie in movies {
            let enrichment = enrichmentFor(movie)
            let fid = enrichment?.franchiseID

            // a. dictionary by collection id
            if let fid, let def = byCollectionID[fid] {
                let key = keyForDefinition(def)
                var bucket = buckets[key] ?? Bucket(name: def.canonicalName, definition: def)
                bucket.movies.append(movie)
                bucket.franchiseIDs.insert(fid)
                buckets[key] = bucket
                continue
            }

            // b. dictionary by title (explicit list beats token)
            if let def = Self.dictionaryMatch(forFilmTitle: movie.title, definitions: definitions) {
                let key = keyForDefinition(def)
                var bucket = buckets[key] ?? Bucket(name: def.canonicalName, definition: def)
                bucket.movies.append(movie)
                buckets[key] = bucket
                continue
            }

            // c. auto-found by collection id, named from the enrichment's franchiseName
            if let fid {
                if autoFoundNames[fid] == nil, let raw = enrichment?.franchiseName {
                    autoFoundNames[fid] = FranchiseDictionary.cleanFranchiseName(raw).uppercased()
                }
                autoFoundFilms.append((movie, fid))
            }
            // d. no franchise signal: skip
        }

        // A collection whose films never carried a franchiseName cannot be named, so it
        // cannot be a channel. Named ones whose names match after `franchiseMergeKey`
        // share one bucket: "Spider-Man" + "Spider-Man (MCU)", "American Pie" +
        // "American Pie (Spin-off)". TMDB splits those; viewers see one franchise.
        func foundKey(_ fid: Int) -> String? {
            guard let name = autoFoundNames[fid], !name.isEmpty else { return nil }
            let mergeKey = Self.franchiseMergeKey(name)
            return mergeKey.isEmpty ? "found:#\(fid)" : "found:\(mergeKey)"
        }
        for (movie, fid) in autoFoundFilms {
            guard let key = foundKey(fid) else { continue }
            var bucket = buckets[key] ?? Bucket(name: "", definition: nil)
            bucket.movies.append(movie)
            bucket.franchiseIDs.insert(fid)
            buckets[key] = bucket
        }
        // Named after the lowest collection id; a merged bucket drops its "(MCU)" suffix.
        for key in buckets.keys where buckets[key]?.definition == nil {
            guard let ids = buckets[key]?.franchiseIDs, let lowest = ids.min() else { continue }
            let name = autoFoundNames[lowest] ?? ""
            buckets[key]?.name = ids.count > 1 ? Self.stripParentheticalSuffix(name) : name
        }

        // Found buckets in ascending collection id, the fixed order TV tries them in.
        let foundKeys: [String] = buckets
            .compactMap { key, bucket in
                bucket.definition == nil ? bucket.franchiseIDs.min().map { (key, $0) } : nil
            }
            .sorted { $0.1 < $1.1 }
            .map(\.0)

        // MARK: 2. TV joined by dictionary entry, then by name-match

        for tv in tvItems {
            let titleLower = Self.normalizedTitle(tv.title)

            // Dictionary first: explicit titles, then name tokens. Explicit beats token.
            // A studio-ruled franchise (MARVEL) takes shows here by exact title only;
            // its films never reach a bucket, so the stock fold below carries just TV.
            if let def = Self.dictionaryMatch(title: tv.title, explicit: \.tvShowTitles,
                                              definitions: definitions, includeStudioRuled: true) {
                let key = keyForDefinition(def)
                var bucket = buckets[key] ?? Bucket(name: def.canonicalName, definition: def)
                bucket.tvItems.append(tv)
                buckets[key] = bucket
                continue
            }

            // No dictionary match: try to join a found (dynamic) franchise by its name.
            // Only found buckets with a non-empty name are candidates. Tried in
            // ascending collection id so a show that matches two found names always
            // lands in the same one (Swift dictionary order is not stable, and the web
            // port in scripts/nostalgex-franchise-builder.js must agree).
            for key in foundKeys {
                guard let bucket = buckets[key] else { continue }
                if Self.titleContainsToken(titleLower, bucket.name.lowercased()) {
                    buckets[key]?.tvItems.append(tv)
                    break
                }
            }
        }

        // MARK: 3. Resolve each bucket to a grouping

        var groupings: [FranchiseGrouping] = []
        for bucket in buckets.values {
            let mergedIDs = bucket.franchiseIDs.sorted()
            let fromDict = bucket.definition != nil

            if let def = bucket.definition,
               let stockID = def.stockChannelID,
               availableStockChannelIDs.contains(stockID) {
                // Fold into the stock channel. Not gated on film count: the stock
                // channel already exists; we are only recording that found content maps
                // to it so Phase 2 doesn't also build a duplicate. Needs at least one
                // found item to be worth recording.
                guard bucket.movies.count + bucket.tvItems.count >= 1 else { continue }
                groupings.append(FranchiseGrouping(
                    name: def.canonicalName,
                    placement: .stock(channelID: stockID),
                    movies: bucket.movies,
                    tvItems: bucket.tvItems,
                    mergedFranchiseIDs: mergedIDs,
                    fromDictionary: fromDict
                ))
            } else {
                // Dynamic channel: 12 hours of films and episodes (`dynamicQualifies`). A
                // channel the viewer already has keeps the old gate. A dictionary entry
                // that took over an auto-found collection counts as kept when that one was.
                let grouping = FranchiseGrouping(
                    name: bucket.name,
                    placement: .dynamic,
                    movies: bucket.movies,
                    tvItems: bucket.tvItems,
                    mergedFranchiseIDs: mergedIDs,
                    fromDictionary: fromDict
                )
                let curated = bucket.definition.map { !$0.studioRuled } == true
                let isKept = keepAll || kept.contains(grouping.stableID)
                    || (bucket.definition?.tmdbCollectionIDs ?? []).contains { kept.contains("tmdb:\($0)") }
                guard Self.dynamicQualifies(
                    films: bucket.movies.count,
                    shows: Self.distinctShowCount(bucket.tvItems),
                    minutes: Self.runtimeMinutes(movies: bucket.movies, tvItems: bucket.tvItems),
                    curated: curated, kept: isKept,
                    minimumFilms: minimumFilms, minimumMinutes: minimumMinutes) else { continue }
                groupings.append(grouping)
            }
        }

        // Deterministic order: stock folds first (by channel), then dynamic by name, a
        // name tie (two collections both called "ALIEN") broken by stableID. The web
        // port sorts with the same three keys.
        return groupings.sorted { a, b in
            switch (a.placement, b.placement) {
            case let (.stock(l), .stock(r)): return l < r
            case (.stock, .dynamic): return true
            case (.dynamic, .stock): return false
            case (.dynamic, .dynamic):
                if a.name != b.name { return a.name < b.name }
                return a.stableID < b.stableID
            }
        }
    }

    /// The stock channel a Plex/Jellyfin server collection maps to, if any, decided by
    /// the TMDB franchiseIDs of its member items. Lets the scan path fold a server
    /// collection into a stock channel instead of showing it twice. Returns the stock
    /// channel id when the members whose franchiseID the dictionary maps to it are 2+ AND
    /// most of the collection's films (`CollectionClassifier.isMost`, 60 percent): a big
    /// mixed list holding two Star Wars films is the viewer's own and stays under MY
    /// COLLECTIONS (Chad, 2026-12-28). The lowest such channel if several qualify.
    static func stockChannel(
        forCollectionItems items: [PlexMediaItem],
        enrichmentFor: (PlexMediaItem) -> MediaEnrichment?,
        availableStockChannelIDs: Set<Int>,
        definitions: [FranchiseDefinition] = FranchiseDictionary.all
    ) -> Int? {
        let byCollectionID: [Int: FranchiseDefinition] = {
            var map: [Int: FranchiseDefinition] = [:]
            for def in definitions where !def.studioRuled {
                for id in def.tmdbCollectionIDs { map[id] = def }
            }
            return map
        }()

        var stockHits: [Int: Int] = [:]
        for item in items {
            guard let fid = enrichmentFor(item)?.franchiseID,
                  let def = byCollectionID[fid],
                  let stockID = def.stockChannelID,
                  availableStockChannelIDs.contains(stockID) else { continue }
            stockHits[stockID, default: 0] += 1
        }
        // Films only: enrichment is a film's, and a collection's shows are checked by
        // `FranchiseCollectionFold.carriesEveryShow`.
        let films = items.filter { $0.type == .movie }.count
        // Lowest qualifying channel, so the answer never depends on dictionary order (the
        // web port picks the same one).
        return stockHits.filter { CollectionClassifier.isMost($0.value, of: films) }.keys.min()
    }

    // MARK: - Helpers

    /// The runtime a new franchise channel needs: 12 hours (Chad, 2026-12-08).
    static let minimumMinutes = 720
    /// Counted for an item the server gave no runtime.
    static let fallbackFilmMinutes = 100
    static let fallbackEpisodeMinutes = 22

    /// Films plus episodes, in minutes, from the runtime the library reports (`duration`).
    /// An item with none counts as a 100 minute film or a 22 minute episode.
    static func runtimeMinutes(movies: [PlexMediaItem], tvItems: [PlexMediaItem]) -> Int {
        movies.reduce(0) { $0 + ($1.duration > 0 ? $1.duration : fallbackFilmMinutes) }
            + tvItems.reduce(0) { $0 + ($1.duration > 0 ? $1.duration : fallbackEpisodeMinutes) }
    }

    /// A channel pool's runtime in minutes, films and episodes mixed (by `type`), with the same fallbacks.
    static func poolMinutes(_ items: [PlexMediaItem]) -> Int {
        items.reduce(0) { $0 + ($1.duration > 0 ? $1.duration : ($1.type == .episode ? fallbackEpisodeMinutes : fallbackFilmMinutes)) }
    }

    /// A stock franchise channel (the FRANCHISES package in channels.json) airs only when its pool in this library,
    /// folds included, runs 12 hours (Chad, 2026-12-08: "the 12 hour rule - this is only for franchises"). Genre,
    /// decade and other stock channels, and MY COLLECTIONS are not gated. Mirrors
    /// `stockChannelOnAir` in the web port.
    static func stockChannelOnAir(pool: [PlexMediaItem]) -> Bool {
        poolMinutes(pool) >= minimumMinutes
    }

    /// The gate for a franchise with no stock channel in the lineup (1.0.36).
    ///
    /// New channel: 12 hours of films and episodes, and something to build on: a film, or
    /// for a curated franchise 2+ shows (one show alone never builds; see
    /// `curatedQualifies`). A channel the viewer already has (`kept`) keeps the gate it
    /// was built under: 3+ films, or for a curated franchise the shows rule. Mirrors
    /// `dynamicQualifies` in the web port.
    static func dynamicQualifies(films: Int, shows: Int, minutes: Int, curated: Bool, kept: Bool,
                                 minimumFilms: Int = 3, minimumMinutes: Int = minimumMinutes) -> Bool {
        let showsRule = curated && curatedQualifies(films: films, shows: shows)
        let content = films >= 1 || showsRule
        if content && minutes >= minimumMinutes { return true }
        return kept && (films >= minimumFilms || showsRule)
    }

    /// The first build after the update (`keepAll`) keeps every franchise on the gate it was built under, so it should
    /// build what 1.0.35 built. 1.0.35 built a franchise with no stock channel from 3+ films only; the shows rule came
    /// with 1.0.36. So a dynamic grouping under 3 films, not kept, that would not make a new channel today (12 hours)
    /// never had a channel: it is dropped here. Without this the one-time freeze gave a small curated franchise
    /// (STAR TREK from one film and one short show, which the former-defaults freeze writes down as on) a number,
    /// and the number kept it for good (bot review on #363). Applied after `build`, whose `keepAll` the golden file
    /// pins with the shows rule.
    static func keepingOnlyWhatHadAChannel(_ groupings: [FranchiseGrouping], keepAll: Bool, kept: Set<String>,
                                           minimumFilms: Int = 3) -> [FranchiseGrouping] {
        guard keepAll else { return groupings }
        return groupings.filter { g in
            guard g.placement == .dynamic, g.movies.count < minimumFilms else { return true }
            let def = g.fromDictionary ? FranchiseDictionary.all.first { $0.canonicalName == g.name } : nil
            if kept.contains(g.stableID) || (def?.tmdbCollectionIDs ?? []).contains(where: { kept.contains("tmdb:\($0)") }) {
                return true
            }
            return dynamicQualifies(films: g.movies.count, shows: distinctShowCount(g.tvItems),
                                    minutes: runtimeMinutes(movies: g.movies, tvItems: g.tvItems),
                                    curated: def.map { !$0.studioRuled } == true, kept: false)
        }
    }

    /// The shows rule for a CURATED franchise with no stock channel in the lineup: 2+
    /// distinct owned shows (BIG BANG THEORY, YELLOWSTONE), or 1 show plus 1 film (THE
    /// SIMPSONS with The Simpsons Movie). One show alone never builds. Auto-found
    /// collections and the studio-ruled MARVEL keep the films-only gate. Mirrors
    /// `curatedQualifies` in the web port.
    static func curatedQualifies(films: Int, shows: Int) -> Bool {
        shows >= 2 || (shows >= 1 && films >= 1)
    }

    /// Distinct shows among TV items (episodes carry their show's title), by the same
    /// key the explicit lists use, so "Yellowstone (2018)" and "Yellowstone" are one.
    static func distinctShowCount(_ tvItems: [PlexMediaItem]) -> Int {
        Set(tvItems.map { explicitTitleKey($0.title) }).count
    }

    /// The dictionary franchise a film title belongs to, or nil. Explicit `filmTitles`
    /// beat `nameMatchTokens`. Never matches a studio-ruled franchise.
    static func dictionaryMatch(forFilmTitle title: String,
                                definitions: [FranchiseDefinition] = FranchiseDictionary.all) -> FranchiseDefinition? {
        dictionaryMatch(title: title, explicit: \.filmTitles, definitions: definitions)
    }

    /// Shared matcher for films and TV: an exact hit on the explicit list wins across
    /// every definition before any token is tried, so a show that is listed under one
    /// franchise cannot be stolen by another franchise's broad token.
    ///
    /// `includeStudioRuled` lets a studio-ruled franchise answer the EXACT-title pass
    /// (TV only). Its tokens are never tried, and films never pass it in, so CH101's
    /// films stay with its studio rule.
    private static func dictionaryMatch(title: String,
                                        explicit: KeyPath<FranchiseDefinition, [String]>,
                                        definitions: [FranchiseDefinition],
                                        includeStudioRuled: Bool = false) -> FranchiseDefinition? {
        let titleKey = explicitTitleKey(title)
        for def in definitions where includeStudioRuled || !def.studioRuled {
            if def[keyPath: explicit].contains(where: { explicitTitleKey($0) == titleKey }) {
                return def
            }
        }
        let titleLower = normalizedTitle(title)
        for def in definitions where !def.studioRuled {
            if def.nameMatchTokens.contains(where: { titleContainsToken(titleLower, $0) }) {
                return def
            }
        }
        return nil
    }

    /// "Spider-Man (MCU)" -> "Spider-Man". Drops trailing parenthetical suffixes, one or
    /// more, never the whole name. Mirrors `stripParentheticalSuffix` in the web port.
    static func stripParentheticalSuffix(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix(")") {
            guard let open = s.lastIndex(of: "("), open != s.startIndex else { break }
            s = String(s[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    /// Found franchises with the same merge key are one channel: drop " Collection" and
    /// any trailing parenthetical ("(MCU)", "(Spin-off)", "(Reboot)"), compare by
    /// `explicitTitleKey` (case and punctuation ignored), and ignore a leading "The".
    /// Pinned by `mergeKeys` in scripts/franchise-golden.json, same as the web port.
    static func franchiseMergeKey(_ raw: String) -> String {
        let base = FranchiseDictionary.cleanFranchiseName(
            stripParentheticalSuffix(FranchiseDictionary.cleanFranchiseName(raw)))
        let key = explicitTitleKey(base)
        return key.hasPrefix("the ") ? String(key.dropFirst(4)) : key
    }

    /// Lowercased, with any trailing " (YYYY)" suffix dropped (Plex's TMDB agent appends
    /// release year). Kept local so the builder stays nonisolated and pure; this mirrors
    /// the logic of `AppState.stripTrailingYearSuffix`.
    private static func normalizedTitle(_ raw: String) -> String {
        let s = raw.lowercased()
        guard s.count >= 7, s.hasSuffix(")") else { return s }
        let endIdx = s.index(s.endIndex, offsetBy: -7)
        let chars = Array(s[endIdx..<s.endIndex])
        guard chars[0] == " ", chars[1] == "(",
              chars[2].isNumber, chars[3].isNumber,
              chars[4].isNumber, chars[5].isNumber,
              chars[6] == ")" else { return s }
        return String(s[..<endIdx])
    }

    /// Key for EXACT title lists: `normalizedTitle`, then every run of punctuation and
    /// whitespace collapsed to one space. Servers disagree on punctuation, so "What
    /// If...?", "What If…?" and "What If" are one key, as are "Agents of S.H.I.E.L.D."
    /// and "Agents of S.H.I.E.L.D" or "She-Hulk: Attorney at Law" and "She Hulk
    /// Attorney at Law". Still whole-title equality, never containment.
    static func explicitTitleKey(_ raw: String) -> String {
        var out = ""
        var pendingSpace = false
        for ch in normalizedTitle(raw) {
            if ch.isLetter || ch.isNumber {
                if pendingSpace && !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(ch)
            } else if ch == "'" || ch == "\u{2019}" {
                // "Marvel's" and "Marvel’s" read the same; an apostrophe never splits a word.
                continue
            } else {
                pendingSpace = true
            }
        }
        return out
    }

    /// Word-boundary, case-insensitive containment so "star wars" matches "Star Wars
    /// Rebels" but "men" does not match "Mentalist". Both inputs are already lowercased.
    /// Mirrors `AppState.titleContainsWordLower`.
    private static func titleContainsToken(_ titleLower: String, _ tokenLower: String) -> Bool {
        guard !tokenLower.isEmpty else { return false }
        var searchStart = titleLower.startIndex
        while let range = titleLower.range(of: tokenLower, range: searchStart..<titleLower.endIndex) {
            let leftOK: Bool
            if range.lowerBound == titleLower.startIndex {
                leftOK = true
            } else {
                let prev = titleLower[titleLower.index(before: range.lowerBound)]
                leftOK = !prev.isLetter && !prev.isNumber
            }
            let rightOK: Bool
            if range.upperBound == titleLower.endIndex {
                rightOK = true
            } else {
                let next = titleLower[range.upperBound]
                rightOK = !next.isLetter && !next.isNumber
            }
            if leftOK && rightOK { return true }
            searchStart = titleLower.index(after: range.lowerBound)
        }
        return false
    }
}
