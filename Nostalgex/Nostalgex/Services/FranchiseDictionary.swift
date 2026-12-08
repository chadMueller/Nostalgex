import Foundation

/// One canonical franchise and everything that rolls up into it.
///
/// This is the hand-maintained half of franchise channel building. The automatic
/// half (`FranchiseChannelBuilder`) groups a library's movies by their TMDB
/// `belongs_to_collection` id. That handles the common case, but it can't know that
/// the prequel-trilogy collection and the sequel-trilogy collection are both "Star
/// Wars", or that The Mandalorian belongs with the films even though its title never
/// says "Star Wars". This dictionary carries that editorial knowledge.
///
/// The definitions themselves live in `franchises.json` at the repo root, shared with
/// the web tuner (`scripts/nostalgex-franchise-builder.js`). This type is the decoded
/// form; the field docs below match the `fields` block in that file.
struct FranchiseDefinition: Decodable {
    /// Channel-ready display name, upper-cased to match the rest of the lineup.
    let canonicalName: String

    /// The stock `channels.json` channel this franchise maps to, when one exists.
    /// Found films and shows fold INTO this channel rather than making a duplicate
    /// runtime channel next to it. nil means "no stock channel, build it dynamically".
    let stockChannelID: Int?

    /// TMDB `belongs_to_collection` ids that all roll up into this one franchise. A
    /// movie whose `franchiseID` is in here is claimed by this franchise, and several
    /// collections (LORD OF THE RINGS + THE HOBBIT) merge into a single channel.
    /// Empty for a studio-ruled franchise (see `studioRuled`).
    let tmdbCollectionIDs: [Int]

    /// Substrings a title must contain to join by name (word-boundary, case
    /// insensitive). Applies to TV shows AND, for dictionary franchises only, to films
    /// that TMDB leaves outside any collection: "star wars" catches "Star Wars: The
    /// Clone Wars" and "Rogue One: A Star Wars Story" (belongs_to_collection is null on
    /// TMDB); "transformers" catches "Transformers: Rise of the Beasts" (also null).
    /// It does not catch "The Mandalorian" or "Bumblebee" (those need the explicit
    /// title lists). Auto-found franchises never use tokens, so a token cannot
    /// over-match a franchise the dictionary does not know about.
    let nameMatchTokens: [String]

    /// TV shows that belong but do NOT name-match (STAR WARS -> The Mandalorian).
    let tvShowTitles: [String]

    /// Films that belong but have no `belongs_to_collection` on TMDB AND do not
    /// name-match (TRANSFORMERS -> Bumblebee). Exact title, case insensitive, with any
    /// trailing " (YYYY)" ignored.
    let filmTitles: [String]

    /// Marvel is defined by studio (CH101 carries a `studios` rule), not by collection
    /// grouping: its films live in dozens of tiny TMDB collections. When true the
    /// builder never places a FILM in this franchise (no `franchiseID` grouping, no
    /// `filmTitles`, no name tokens); the stock channel's studio rule owns the films.
    /// TV still joins, by exact `tvShowTitles` only, since a studio rule cannot see
    /// shows (CH101's rule is `type: movie`).
    let studioRuled: Bool

    /// A found franchise with this flag starts switched ON (a dynamic franchise only;
    /// a stock classic always starts on and has its own switch in Settings). The viewer can still turn it off,
    /// and that choice is kept (`nostalgex_disabled_franchises`). Nothing is built when
    /// the library has none of it: the usual three-film gate still applies.
    let defaultOn: Bool

    init(canonicalName: String,
         stockChannelID: Int? = nil,
         tmdbCollectionIDs: [Int] = [],
         nameMatchTokens: [String] = [],
         tvShowTitles: [String] = [],
         filmTitles: [String] = [],
         studioRuled: Bool = false,
         defaultOn: Bool = false) {
        self.canonicalName = canonicalName
        self.stockChannelID = stockChannelID
        self.tmdbCollectionIDs = tmdbCollectionIDs
        self.nameMatchTokens = nameMatchTokens
        self.tvShowTitles = tvShowTitles
        self.filmTitles = filmTitles
        self.studioRuled = studioRuled
        self.defaultOn = defaultOn
    }

    private enum CodingKeys: String, CodingKey {
        case canonicalName, stockChannelID, tmdbCollectionIDs, nameMatchTokens,
             tvShowTitles, filmTitles, studioRuled, defaultOn
    }

    /// Only `canonicalName` is required; every list defaults to empty and every flag to
    /// false, the same defaults as the memberwise init and the JS loader
    /// (`normalizeDefinitions`). Unknown keys such as `note` are ignored.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            canonicalName: try c.decode(String.self, forKey: .canonicalName),
            stockChannelID: try c.decodeIfPresent(Int.self, forKey: .stockChannelID),
            tmdbCollectionIDs: try c.decodeIfPresent([Int].self, forKey: .tmdbCollectionIDs) ?? [],
            nameMatchTokens: try c.decodeIfPresent([String].self, forKey: .nameMatchTokens) ?? [],
            tvShowTitles: try c.decodeIfPresent([String].self, forKey: .tvShowTitles) ?? [],
            filmTitles: try c.decodeIfPresent([String].self, forKey: .filmTitles) ?? [],
            studioRuled: try c.decodeIfPresent(Bool.self, forKey: .studioRuled) ?? false,
            defaultOn: try c.decodeIfPresent(Bool.self, forKey: .defaultOn) ?? false
        )
    }

    /// The `FoundFranchise` / `FranchiseGrouping.stableID` this definition produces.
    var stableID: String { "dict:\(canonicalName)" }
}

/// The franchise dictionary: the bundled `franchises.json`, or a newer copy fetched live.
///
/// `franchises.json` lives at the repo root next to `channels.json` and is the single
/// source for both engines: the "Sync channel config" build phase copies it into the
/// app bundle, and `public/franchises.json` (a symlink) ships it with the web build, where
/// `FranchiseConfigStore` fetches it from (https://www.nostalgex.app/franchises.json),
/// the same way `ChannelConfigStore` fetches channels.json. A kept live copy that passes
/// replaces the bundled definitions through `install`, at launch or at a safe point;
/// everything below reads whichever set is installed.
///
/// Every TMDB collection id in it was verified against the live TMDB API (the first
/// nineteen 2026-10-11, the rest 2026-12-08); the per-entry `note` fields say which
/// collection each id is. `scripts/franchise-golden.json` pins the groupings both engines
/// must produce: `FranchiseGoldenTests` (Swift) and `npm run test:franchises` (node).
///
/// What TMDB cannot carry, and the dictionary covers instead:
/// - Films with `belongs_to_collection: null`. Rogue One, Solo, Bumblebee and
///   Transformers: Rise of the Beasts are all null on TMDB. The "A Star Wars Story"
///   pair and Rise of the Beasts join by `nameMatchTokens`; Bumblebee, whose title
///   says nothing, is listed in `filmTitles`.
/// - MARVEL stays studio-ruled by design (CH101's `studios` rule), never grouped by
///   collection id.
/// - TV has no collection id at all, so it joins by token or by `tvShowTitles`.
///
/// If the bundled file is missing or does not decode, the dictionary is empty and a
/// CONFIG line is logged: franchise channels then come only from auto-found collections.
/// Degraded, never a crash. A bad live copy never gets this far (`FranchiseConfigStore`).
enum FranchiseDictionary {

    /// Highest `franchises.json` `formatVersion` this build reads (missing counts as 1).
    /// `version` is the content version, raised on every edit.
    static let supportedFormatVersion = 1

    /// The definitions in the app bundle.
    static let bundled: [FranchiseDefinition] = loadBundled()

    /// The installed definitions and the lookups derived from them, swapped as one value.
    private struct Installed {
        let all: [FranchiseDefinition]
        let byCollectionID: [Int: FranchiseDefinition]
        let defaultOnIDs: Set<String>
        let byStockChannelID: [Int: FranchiseDefinition]
        let byStableID: [String: FranchiseDefinition]

        init(_ all: [FranchiseDefinition]) {
            self.all = all
            var byCollection: [Int: FranchiseDefinition] = [:]
            var byStock: [Int: FranchiseDefinition] = [:]
            var byStable: [String: FranchiseDefinition] = [:]
            for def in all {
                for id in def.tmdbCollectionIDs { byCollection[id] = def }
                if let id = def.stockChannelID { byStock[id] = def }
                byStable[def.stableID] = def
            }
            byCollectionID = byCollection
            byStockChannelID = byStock
            byStableID = byStable
            defaultOnIDs = Set(all.filter(\.defaultOn).map(\.stableID))
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed = Installed(initialDefinitions())

    /// What the first lookup sees: the active copy (the kept live one when it passes, else the bundled one), so a
    /// snapshot restore, which never runs `loadChannelConfig`, reads the same dictionary the last build used. Unit
    /// tests always read the bundled file, whatever a simulator run left in the caches.
    private static func initialDefinitions() -> [FranchiseDefinition] {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return bundled }
        return FranchiseConfigStore.active().definitions
    }

    private static var current: Installed {
        lock.lock(); defer { lock.unlock() }
        return installed
    }

    /// Replace the definitions every lookup reads (a live copy, or the bundled one back).
    /// Callers rebuild the franchises afterwards; nothing here touches the guide.
    static func install(_ definitions: [FranchiseDefinition]) {
        let next = Installed(definitions)
        lock.lock(); installed = next; lock.unlock()
    }

    static var all: [FranchiseDefinition] { current.all }

    // MARK: - Loading

    private struct File: Decodable {
        let version: Int?
        let formatVersion: Int?
        let franchises: [FranchiseDefinition]
    }

    /// Decode a `franchises.json` document. Throws on malformed JSON so a test can see
    /// the error; the app path (`loadBundled`) turns a throw into an empty dictionary.
    static func decode(_ data: Data) throws -> [FranchiseDefinition] {
        try JSONDecoder().decode(File.self, from: data).franchises
    }

    /// The bundled `franchises.json`, or an empty dictionary plus a log line.
    static func loadBundled(bundle: Bundle? = nil) -> [FranchiseDefinition] {
        let bundle = bundle ?? Bundle(for: BundleToken.self)
        guard let url = bundle.url(forResource: "franchises", withExtension: "json") else {
            print("[Plex90] CONFIG: bundled franchises.json MISSING from app, franchise dictionary is empty")
            return []
        }
        do {
            let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
            if let f = file.formatVersion, f > supportedFormatVersion {
                print("[Plex90] CONFIG: franchises.json format \(f) is newer than \(supportedFormatVersion), unknown fields ignored")
            }
            return file.franchises
        } catch {
            print("[Plex90] CONFIG: franchises.json failed to decode (\(error)), franchise dictionary is empty")
            return []
        }
    }

    /// Resolves the app bundle from inside the app and from a hosted test bundle alike.
    private final class BundleToken {}

    // MARK: - Lookups

    /// franchiseID -> definition, for every definition that declares collection ids.
    /// A studio-ruled franchise (Marvel) declares none, so it never appears here and is
    /// never matched by franchiseID.
    static var byCollectionID: [Int: FranchiseDefinition] { current.byCollectionID }

    static func definition(forFranchiseID id: Int) -> FranchiseDefinition? {
        byCollectionID[id]
    }

    /// Stable ids of the franchises that start switched on. None since 1.0.36 (Chad, 2026-12-08: "franchises
    /// shouldnt be on by default"); the flag stays for a future entry.
    static var defaultOnIDs: Set<String> { current.defaultOnIDs }

    /// The franchises that started switched on before 1.0.36. An install from before keeps them as it saw them
    /// (`freezingFormerDefaults`); a new install starts with them off. JASON BOURNE is here because it was a stock
    /// classic, on unless switched off: when channels.json retires its stock channel it builds as a found franchise,
    /// and a viewer who had it keeps it on. Mirrors `FORMER_DEFAULT_ON_IDS` in the web port.
    static let formerDefaultOnIDs: [String] = ["dict:STAR TREK", "dict:FAST & FURIOUS", "dict:JASON BOURNE"]

    /// Today's effective switches written down, once, so turning the defaults off moves nothing on an existing
    /// install: a former default the viewer did not switch off is recorded as switched on. Mirrors
    /// `freezeFormerDefaults` in the web port.
    static func freezingFormerDefaults(enabled: Set<String>, disabled: Set<String>) -> Set<String> {
        enabled.union(formerDefaultOnIDs.filter { !disabled.contains($0) })
    }

    /// The found ids a curated franchise took over: `tmdb:<id>` for each of its
    /// collections, lowest first. A collection the app used to find on its own (SHREK,
    /// tmdb:2150) keeps the viewer's switch once franchises.json curates it. Mirrors
    /// `inheritedIDs` in the web port.
    static func inheritedIDs(for id: String) -> [String] {
        guard id.hasPrefix("dict:"), let def = current.byStableID[id] else { return [] }
        return def.tmdbCollectionIDs.sorted().map { "tmdb:\($0)" }
    }

    /// Whether a found franchise is on: an explicit choice wins either way, then a
    /// choice saved under a found id it took over (on beats off), then the dictionary
    /// default. Shared by the rebuild, the snapshot restore and iCloud arrivals so all
    /// three agree.
    static func isOn(_ id: String, enabledIDs: Set<String>, disabledIDs: Set<String>) -> Bool {
        if enabledIDs.contains(id) { return true }
        if disabledIDs.contains(id) { return false }
        let inherited = inheritedIDs(for: id)
        if inherited.contains(where: enabledIDs.contains) { return true }
        if inherited.contains(where: disabledIDs.contains) { return false }
        return defaultOnIDs.contains(id)
    }

    /// Same rule with an explicit default. A stock classic (ids 100-106, CH 300-306) defaults ON: it
    /// is off only when the viewer switched it off (`nostalgex_disabled_franchises`).
    static func isOn(_ id: String, enabledIDs: Set<String>, disabledIDs: Set<String>, defaultOn: Bool) -> Bool {
        if enabledIDs.contains(id) { return true }
        if disabledIDs.contains(id) { return false }
        return defaultOn
    }

    /// The stock definitions (a `stockChannelID`), keyed by that channel id.
    static var byStockChannelID: [Int: FranchiseDefinition] { current.byStockChannelID }

    /// Strip a trailing " Collection" (case insensitive) and tidy whitespace.
    /// "John Wick Collection" -> "John Wick".
    static func cleanFranchiseName(_ raw: String) -> String {
        var name = raw
        let suffix = " collection"
        if name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
