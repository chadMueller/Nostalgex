import Foundation

enum CollectionClassifier {

    /// - Parameter enrichmentFor: optional TMDB enrichment lookup. When provided and the
    ///   library is enriched, a shared `franchiseID` across the collection's films is the
    ///   authoritative franchise signal; the string heuristics below are the fallback for
    ///   un-enriched items. Defaulted to nil so existing callers and tests are unchanged.
    static func classify(title: String, items: [PlexMediaItem],
                         enrichmentFor: ((PlexMediaItem) -> MediaEnrichment?)? = nil) -> CollectionCategory {
        // Shows. Every episode carries its show's title, so the repeated-word and
        // name-in-titles rules below would call any collection of shows a franchise
        // (one show with 30 episodes is "30 titles sharing a word"). FRANCHISES is movie
        // series, so the films alone decide, exactly as they did when the scan kept only
        // films; a collection with no films is the viewer's own set.
        let films = items.filter { $0.type == .movie }
        if films.count < items.count {
            guard !films.isEmpty else { return .custom }
            return classify(title: title, items: films, enrichmentFor: enrichmentFor)
        }

        let cleaned = title
            .replacingOccurrences(of: " Collection", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "Collection", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "'s", with: "")
            .replacingOccurrences(of: "\u{2019}s", with: "")
            .trimmingCharacters(in: .whitespaces)
        let lower = cleaned.lowercased()

        // 0. Auto-generated list/overlay collections (e.g. "IMDb Popular", "Anilist Top
        //    Rated", "MyAnimeList Favorited"). These are not franchises, so they go
        //    straight to Custom. Checked before the franchiseID signal so a "Popular"
        //    list that happens to hold two films of one series still lands in Custom.
        if isGeneratedListCollection(lower) { return .custom }

        // 0.5 Enriched truth: when 2+ of the collection's films share a non-nil TMDB
        //    franchiseID (belongs_to_collection) AND those films are most of the
        //    collection (`isMost`), it is a real franchise collection no matter how the name
        //    reads. Two films of one series inside a big mixed list ("4K", a decade, a
        //    studio) are not: Chad, 2026-12-28, "my collections - anything that isn't a
        //    franchise should appear here - correct? and franchises should only be
        //    franchises". The heuristics remain the fallback for un-enriched items.
        if let enrichmentFor, sharesFranchiseID(items, enrichmentFor: enrichmentFor) {
            return .franchises
        }

        // 0.6 A holiday list ("Christmas", "Halloween Movies", "Holiday Classics"): its
        //    films share the holiday's word, which reads like a franchise to the rules
        //    below, but it is the viewer's own set. Only when the name is nothing but
        //    holiday and filler words; a real franchise named for a holiday with enriched
        //    films was already caught at 0.5.
        if isHolidayList(lower) { return .custom }

        // 1. Known franchise names (catches tricky ones like James Bond)
        if isKnownFranchise(lower) { return .franchises }

        // 2. Franchise keywords in title (saga, trilogy, etc.)
        if hasFranchiseKeyword(lower) { return .franchises }

        // 3. Repeating name detection -- if 3+ items share a common title word/phrase, it's a franchise
        if items.count >= 3 && hasRepeatingNames(items) { return .franchises }

        // 4. The collection's own name in most of its titles (2+ and `isMost`). Catches
        //    franchises that read like a person ("John Wick", "Hunger Games") when a
        //    sequel drops the name ("Parabellum", "Catching Fire") and step 3 misses. A
        //    person's name almost never appears in their films' titles more than once.
        if nameAppearsInTitles(lower, items: items) { return .franchises }

        // 5. Everything else, actor and director sets included. NOTABLE STARS used to
        //    sit here as its own category; those collections now belong with the rest
        //    of the user's own sets under OTHER COLLECTIONS.
        return .custom
    }

    /// The share a franchise signal has to cover: `count` of `total` is at least 2 and at
    /// least 60 percent (count * 5 >= total * 3, whole numbers, so every port agrees). The
    /// 60 matches the other overlap checks (the fold's "already on CH N"). Used by the
    /// enriched test, the name-in-titles test and the stock fold
    /// (`FranchiseChannelBuilder.stockChannel(forCollectionItems:)`).
    static func isMost(_ count: Int, of total: Int) -> Bool {
        count >= 2 && total > 0 && count * 5 >= total * 3
    }

    /// True when the most common non-nil TMDB franchiseID among the films is `isMost` of
    /// them. Actor/director sets (Tom Hanks, Christopher Nolan) hold films from many
    /// different collections, so they never trip this, and neither does a big mixed list
    /// with two films of one series. One film alone is never enough.
    private static func sharesFranchiseID(_ items: [PlexMediaItem],
                                          enrichmentFor: (PlexMediaItem) -> MediaEnrichment?) -> Bool {
        var counts: [Int: Int] = [:]
        for item in items {
            guard let fid = enrichmentFor(item)?.franchiseID else { continue }
            counts[fid, default: 0] += 1
        }
        return isMost(counts.values.max() ?? 0, of: items.count)
    }

    private static func nameAppearsInTitles(_ lowerName: String, items: [PlexMediaItem]) -> Bool {
        guard lowerName.count >= 3 else { return false }
        return isMost(items.filter { $0.title.lowercased().contains(lowerName) }.count, of: items.count)
    }

    // MARK: - Holiday lists

    /// The occasions a viewer gathers films for, as whole words of the cleaned, lowercased
    /// collection name ("valentine's" arrives as "valentine"). "New year" and "new years"
    /// are matched as phrases in `isHolidayList`.
    static let holidayWords: Set<String> = [
        "christmas", "xmas", "x-mas", "holiday", "holidays", "halloween", "thanksgiving",
        "easter", "valentine", "valentines", "hanukkah", "chanukah", "kwanzaa"
    ]

    /// Words a holiday list's name may carry besides the holiday ("Christmas Movies",
    /// "Holiday Classics", "Family Christmas Favorites").
    private static let holidayFiller: Set<String> = [
        "the", "a", "an", "and", "&", "of", "my", "our", "family", "kids", "movies", "movie",
        "films", "film", "classics", "classic", "favorites", "favourites", "specials", "special", "season",
        "day", "eve"
    ]

    /// True when the name holds a holiday word and nothing else but filler and numbers
    /// ("Christmas", "Christmas 2024", "Halloween Movies"). "A Christmas Story" or "The
    /// Santa Clause" carry other words, so they are not holiday lists by name.
    static func isHolidayList(_ lowerName: String) -> Bool {
        var name = " " + lowerName + " "
        var sawHoliday = false
        for phrase in ["new years", "new year"] where name.contains(" \(phrase) ") {
            name = name.replacingOccurrences(of: " \(phrase) ", with: " ")
            sawHoliday = true
        }
        let words = name.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ":" }).map(String.init)
        for word in words {
            if holidayWords.contains(word) { sawHoliday = true; continue }
            if holidayFiller.contains(word) || word.allSatisfy(\.isNumber) { continue }
            return false
        }
        return sawHoliday
    }

    // MARK: - Generated / list collections

    /// Source names (safe as substrings) for service-generated collections.
    private static let listSources: [String] = [
        "anilist", "myanimelist", "mal ", "imdb", "tmdb", "themoviedb",
        "letterboxd", "trakt", "tvdb", "rotten tomatoes", "metacritic"
    ]

    /// List/quality phrases that mark a generated collection rather than a franchise or
    /// actor set. Phrases (not bare ambiguous words like "top") so real titles such as
    /// "Top Gun" aren't caught.
    private static let listPhrases: [String] = [
        "popular", "trending", "top rated", "highest rated", "best rated",
        "most watched", "most popular", "recently added", "recently released",
        "newly added", "new releases", "favorited", "recommended", "watchlist",
        "top 250", "top 100", "top 50", "top 10"
    ]

    private static func isGeneratedListCollection(_ lower: String) -> Bool {
        if listSources.contains(where: { lower.contains($0) }) { return true }
        if listPhrases.contains(where: { lower.contains($0) }) { return true }
        return false
    }

    // MARK: - Known Franchises (for ones that are hard to detect by name repetition)

    private static let knownFranchises: [String] = [
        // Superheroes (titles vary a lot: Batman Begins, The Dark Knight, The Batman)
        "batman", "superman", "spider-man", "spiderman",
        "wolverine", "x-men", "deadpool", "venom",
        "wonder woman", "aquaman", "the flash",
        "iron man", "captain america", "thor", "ant-man",
        "black panther", "hulk", "avengers",
        "guardians of the galaxy",
        "fantastic four", "blade",
        "hellboy", "spawn", "the crow",
        "teenage mutant ninja turtles", "tmnt",
        // MCU films scatter across dozens of small TMDB collections, so the enriched share
        // test (0.5) never sees a majority in a "Marvel" collection (2026-12-28).
        "marvel", "mcu",

        // Spy / Action (different titles per film)
        "james bond", "007",
        "jack ryan", "jack reacher",
        "the equalizer",

        // Horror (different titles per film)
        "the conjuring", "conjuring", "annabelle",
        "final destination",
        "a nightmare on elm street", "elm street",
        "friday the 13th",
        "child's play", "chucky",
        "the exorcist", "the omen",
        "evil dead",

        // Comedy (different titles per film)
        "national lampoon",
        "monty python",
        "ocean", // Ocean's Eleven, Twelve, Thirteen
        "naked gun",
        "scary movie",
        "hot shots",

        // Misc (titles don't repeat cleanly)
        "planet of the apes",
        "the karate kid", "karate kid",
        "the chronicles of narnia", "narnia"
    ]

    private static func isKnownFranchise(_ title: String) -> Bool {
        knownFranchises.contains { title.contains($0) }
    }

    // MARK: - Franchise Keywords

    private static func hasFranchiseKeyword(_ title: String) -> Bool {
        let keywords = ["saga", "trilogy", "universe", "chronicles", "franchise", "cinematic"]
        return keywords.contains { title.contains($0) }
    }

    // MARK: - Repeating Name Detection

    /// Check if 3+ items in the collection share a significant common word or phrase
    /// e.g. "Fast and Furious", "2 Fast 2 Furious", "Fast Five" all contain "fast"
    /// e.g. "High School Musical", "High School Musical 2" share "high school musical"
    private static func hasRepeatingNames(_ items: [PlexMediaItem]) -> Bool {
        let titles = items.map { $0.title.lowercased() }

        // Strategy 1: Find longest common substring shared by 3+ titles
        // Start by checking if the collection name words appear across items
        // Build word frequency across all titles
        let stopWords: Set<String> = [
            "the", "a", "an", "of", "and", "in", "on", "to", "for", "is", "it",
            "at", "by", "or", "as", "no", "not", "but", "be", "was", "with", "from"
        ]

        // Extract meaningful words from each title
        let titleWords: [[String]] = titles.map { title in
            title.split(separator: " ")
                .map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                .filter { $0.count >= 3 && !stopWords.contains($0) }
        }

        // Count how many titles contain each word
        var wordHits: [String: Int] = [:]
        for words in titleWords {
            let unique = Set(words)
            for word in unique {
                wordHits[word, default: 0] += 1
            }
        }

        // If any meaningful word appears in 3+ titles (or 60%+ of titles), it's a franchise
        let threshold = max(3, items.count * 6 / 10)
        if wordHits.values.contains(where: { $0 >= threshold }) {
            return true
        }

        // Strategy 2: Check for shared multi-word prefix
        // "High School Musical" and "High School Musical 2" share "high school musical"
        if let prefix = longestCommonPrefix(titles), prefix.count >= 4 {
            let matchCount = titles.filter { $0.hasPrefix(prefix) }.count
            if matchCount >= threshold { return true }
        }

        return false
    }

    // MARK: - Helpers

    private static func longestCommonPrefix(_ strings: [String]) -> String? {
        guard let first = strings.first else { return nil }
        var prefix = first
        for s in strings.dropFirst() {
            while !s.hasPrefix(prefix) && !prefix.isEmpty {
                prefix = String(prefix.dropLast())
            }
        }
        let trimmed = prefix.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        return trimmed.isEmpty ? nil : trimmed
    }
}
