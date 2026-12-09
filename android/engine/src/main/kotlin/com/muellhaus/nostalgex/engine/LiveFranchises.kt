package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject

/**
 * Live franchises.json (Apple TV's FranchiseConfigStore, 2026-12-08): the franchise dictionary is built from the
 * franchises.json on nostalgex.app when a good copy has been fetched, so a new franchise or a fixed title list reaches
 * a TV without a store release. The same pattern as [LiveChannels], file for file, and it reuses that class's cache and
 * fetch types: the last good copy kept in the app's own files, the bundled copy as the fallback, a fetch that never
 * holds startup and a new copy that is applied only at the next guide rebuild.
 *
 * A fetched file is taken only if all of these hold, otherwise it is thrown away and the copy in use is kept:
 *  - it parses, and names a `version`;
 *  - its optional `formatVersion` (absent means 1) is no higher than [SUPPORTED_FORMAT];
 *  - it holds at least one franchise;
 *  - its `version` is not older than the bundled copy's (a build never goes back before what it shipped with).
 *
 * A new franchise ships with `defaultOn: false`, so it takes no channel number until a viewer switches it on.
 */
class LiveFranchises(
    private val bundledText: () -> String,
    private val cache: LiveChannels.Cache,
    private val fetch: (url: String, etag: String?) -> LiveChannels.Fetched?,
) {
    /** The dictionary a build reads and where it came from ("cache" or "bundled"). */
    class Loaded(val definitions: List<FranchiseDefinition>, val version: Int, val source: String)

    sealed class Verdict {
        class Accepted(val definitions: List<FranchiseDefinition>, val version: Int) : Verdict()
        class Rejected(val reason: String) : Verdict()
    }

    sealed class Refresh {
        /** A new copy, now in the cache. The app applies it at its next guide rebuild. */
        class Updated(val definitions: List<FranchiseDefinition>, val version: Int) : Refresh()
        /** The site's copy is the one already kept. */
        object Unchanged : Refresh()
        /** Nothing fetched, or what came was not acceptable. The copy in use stays. */
        class Kept(val reason: String) : Refresh()
    }

    private val bundledVersion: Int by lazy { versionOf(bundledText()) ?: 0 }

    /** The cache if it holds a good copy no older than the bundled one, else the bundled copy. Reads files only. */
    fun load(): Loaded {
        val kept = cache.read()
        if (kept != null) {
            val v = validate(kept, bundledVersion)
            if (v is Verdict.Accepted) return Loaded(v.definitions, v.version, "cache")
        }
        val text = bundledText()
        return Loaded(FranchiseBuilder.parseDefinitions(text), versionOf(text) ?: 0, "bundled")
    }

    /** One conditional fetch on the caller's thread, as [LiveChannels.refresh]. */
    fun refresh(): Refresh {
        val kept = cache.read()
        val etag = if (kept != null) cache.readEtag() else null
        val answer = runCatching { fetch(URL, etag) }.getOrNull() ?: return Refresh.Kept("no answer")
        if (answer.code == 304) return if (kept != null) Refresh.Unchanged else Refresh.Kept("304 with no copy kept")
        val text = answer.body
        if (answer.code !in 200..299 || text == null) return Refresh.Kept("HTTP ${answer.code}")
        val verdict = validate(text, bundledVersion)
        if (verdict is Verdict.Rejected) return Refresh.Kept(verdict.reason)
        verdict as Verdict.Accepted
        if (text == kept) {
            if (answer.etag != etag) runCatching { cache.writeEtag(answer.etag) }
            return Refresh.Unchanged
        }
        runCatching { cache.write(text); cache.writeEtag(answer.etag) }.onFailure { return Refresh.Kept("could not keep the copy: ${it.message}") }
        return if (text == bundledText()) Refresh.Unchanged else Refresh.Updated(verdict.definitions, verdict.version)
    }

    companion object {
        const val URL = "https://www.nostalgex.app/franchises.json"
        /** The highest `formatVersion` this build reads (FranchiseDictionary.supportedFormatVersion). */
        const val SUPPORTED_FORMAT = 1
        /** A franchises.json is 40 KB today. Anything near this is not one. */
        const val MAX_CHARS = 4_000_000

        private fun versionOf(text: String): Int? =
            runCatching { (Json.parseToJsonElement(text).jsonObject["version"] as? JsonPrimitive)?.intOrNull }.getOrNull()

        /** Whether `text` is a franchises.json this build may use, given the bundled copy's version. Mirrors FranchiseConfigStore.verdict. */
        fun validate(text: String, bundledVersion: Int): Verdict {
            if (text.isBlank() || text.length > MAX_CHARS) return Verdict.Rejected("wrong size")
            val root: JsonObject = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull() ?: return Verdict.Rejected("not a JSON object")
            val version = (root["version"] as? JsonPrimitive)?.intOrNull ?: return Verdict.Rejected("no version")
            val format = (root["formatVersion"] as? JsonPrimitive)?.let { it.intOrNull ?: return Verdict.Rejected("formatVersion is not a number") } ?: 1
            if (format > SUPPORTED_FORMAT) return Verdict.Rejected("format $format is newer than this build reads ($SUPPORTED_FORMAT)")
            val definitions = FranchiseBuilder.parseDefinitions(root)
            if (definitions.isEmpty()) return Verdict.Rejected("no franchises")
            if (version < bundledVersion) return Verdict.Rejected("version $version is older than the bundled $bundledVersion")
            return Verdict.Accepted(definitions, version)
        }
    }
}
