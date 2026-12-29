package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** TMDB origin countries on the enrichment record (docs/COUNTRY-RULE.md section 5): what is read, written, and when a record is asked for again. */
class CountryEnrichmentTest {
    private fun tmdb(json: String, type: String) = EnrichmentService.parseTMDBResponse(Json.parseToJsonElement(json), "1", null, type, 0)

    @Test fun aShowTakesItsOriginCountryInOrderAsUpperCase() =
        assertEquals(listOf("GB", "IE"), tmdb("""{"origin_country":["gb","IE"]}""", "tv").originCountries)

    @Test fun aFilmWithNoOriginTakesItsProductionCountries() =
        assertEquals(listOf("GB", "US"), tmdb("""{"production_countries":[{"iso_3166_1":"GB","name":"United Kingdom"},{"iso_3166_1":"US"}]}""", "movie").originCountries)

    @Test fun aFilmWithAnOriginKeepsOnlyIt() =
        assertEquals(listOf("GB"), tmdb("""{"origin_country":["GB"],"production_countries":[{"iso_3166_1":"US"}]}""", "movie").originCountries)

    @Test fun noCountryAtAllIsAnEmptyListSoTheRowIsNotAskedAgain() =
        assertEquals(emptyList<String>(), tmdb("{}", "movie").originCountries)

    @Test fun aRowWithTheColumnIsReadAndOneWithoutIsNull() {
        val with = EnrichmentService.fromSupabaseRow(Json.parseToJsonElement("""{"tmdb_id":5,"media_type":"movie","origin_countries":["GB"]}"""))!!
        assertEquals(listOf("GB"), with.originCountries)
        assertEquals(emptyList<String>(), EnrichmentService.fromSupabaseRow(Json.parseToJsonElement("""{"tmdb_id":5,"media_type":"movie","origin_countries":[]}"""))!!.originCountries)
        assertNull(EnrichmentService.fromSupabaseRow(Json.parseToJsonElement("""{"tmdb_id":5,"media_type":"movie","origin_countries":null}"""))!!.originCountries)
        assertNull(EnrichmentService.fromSupabaseRow(Json.parseToJsonElement("""{"tmdb_id":5,"media_type":"movie"}"""))!!.originCountries)
    }

    @Test fun theWriteAlwaysCarriesTheColumnSoNoBatchMixesRowsWithAndWithoutIt() {
        val known = Enrichment(tmdbID = "1", mediaType = "movie", originCountries = listOf("GB"), fetchedAt = "t")
        val none = Enrichment(tmdbID = "2", mediaType = "movie", originCountries = emptyList(), fetchedAt = "t")
        val unknown = Enrichment(tmdbID = "3", mediaType = "movie", originCountries = null, fetchedAt = "t")
        val groups = EnrichmentService.upsertGroups(listOf(known, unknown, none), omdb = false)
        assertEquals(1, groups.size)
        assertTrue("origin_countries" in groups[0].columns)
        assertEquals(3, groups[0].rows.size)
        assertEquals(JsonArray(listOf(JsonPrimitive("GB"))), groups[0].rows[0]["origin_countries"])
        assertEquals(JsonArray(emptyList()), groups[0].rows[1]["origin_countries"])
    }

    // The narrow refresh: a record with no origin countries is asked for again only while a channel with a countries rule is in the guide.
    private class Net : EnrichmentService.Net {
        val urls = java.util.Collections.synchronizedList(ArrayList<String>())
        override fun get(url: String, headers: Map<String, String>): EnrichmentService.Response {
            urls += url
            return if (url.contains("/rest/v1/")) EnrichmentService.Response(200, "[]") else EnrichmentService.Response(200, """{"origin_country":["GB"]}""")
        }
        override fun post(url: String, headers: Map<String, String>, body: String) = EnrichmentService.Response(201, "")
    }
    private class Cache(val row: EnrichmentService.CacheRow) : EnrichmentService.Cache {
        override fun getMany(keys: List<String>) = mapOf(row.key to row)
        override fun putMany(rows: List<EnrichmentService.CacheRow>) {}
    }
    private val now = java.time.Instant.parse("2026-12-18T12:00:00.000Z").toEpochMilli()
    private val cfg = EnrichmentService.Config("https://example.supabase.co", "anon", "https://nostalgex.app/api/tmdb")
    private fun run(channels: List<kotlinx.serialization.json.JsonObject?>): Pair<EnrichmentService.Result, List<String>> {
        val net = Net()
        val old = Enrichment(tmdbID = "9", mediaType = "movie", originCountries = null)
        val svc = EnrichmentService(cfg, net, Cache(EnrichmentService.CacheRow("9", "movie", now, old)), object : EnrichmentService.OmdbBackoff {
            override fun blockedUntilMs() = 0L
            override fun mark(nowMs: Long) {}
        })
        return svc.enrich(listOf(MediaItem("k", tmdbID = 9L)), channels = channels, nowMs = now) to net.urls.filter { it.contains("path=") }
    }

    @Test fun withNoCountriesChannelARecordWithoutCountriesIsLeftAlone() {
        val (r, relay) = run(listOf(buildJsonObject { put("type", "movie") }))
        assertTrue(relay.isEmpty())
        assertNull(r.records["movie:9"]!!.originCountries)
    }

    @Test fun withACountriesChannelTheRecordIsAskedForAgainAndGainsItsCountries() {
        val (r, relay) = run(listOf(buildJsonObject { put("countries", JsonArray(listOf(JsonPrimitive("GB")))) }))
        assertEquals(1, relay.size)
        assertEquals(listOf("GB"), r.records["movie:9"]!!.originCountries)
    }

    @Test fun aRecordReadAgainForItsCountriesKeepsItsOMDbFields() {
        val net = Net()
        val old = Enrichment(tmdbID = "9", mediaType = "movie", imdbID = "tt0000009", imdbRating = 8.1, imdbVotes = 1000.0, rtScore = 90.0, metacriticScore = 70.0, awards = "Won 1 Oscar.", originCountries = null)
        val svc = EnrichmentService(cfg, net, Cache(EnrichmentService.CacheRow("9", "movie", now, old)), object : EnrichmentService.OmdbBackoff {
            override fun blockedUntilMs() = 0L
            override fun mark(nowMs: Long) {}
        })
        val r = svc.enrich(listOf(MediaItem("k", tmdbID = 9L)), channels = listOf(buildJsonObject { put("countries", JsonArray(listOf(JsonPrimitive("GB")))) }), nowMs = now)
        val e = r.records["movie:9"]!!
        assertEquals(listOf("GB"), e.originCountries)
        assertEquals(8.1, e.imdbRating!!, 0.0)
        assertEquals("tt0000009", e.imdbID)
        assertEquals("Won 1 Oscar.", e.awards)
    }

    /** The shared table has the countries but no OMDb fields; the device's cached record has the OMDb fields but no countries. */
    @Test fun aSharedRowThatReplacesARecordForItsCountriesKeepsItsOMDbFields() {
        val net = object : EnrichmentService.Net {
            override fun get(url: String, headers: Map<String, String>) =
                if (url.contains("/rest/v1/")) EnrichmentService.Response(200, """[{"tmdb_id":9,"media_type":"movie","origin_countries":["GB"]}]""")
                else EnrichmentService.Response(500, "")
            override fun post(url: String, headers: Map<String, String>, body: String) = EnrichmentService.Response(201, "")
        }
        val old = Enrichment(tmdbID = "9", mediaType = "movie", imdbID = "tt0000009", imdbRating = 8.1, imdbVotes = 1000.0, rtScore = 90.0, metacriticScore = 70.0, awards = "Won 1 Oscar.", originCountries = null)
        val svc = EnrichmentService(cfg, net, Cache(EnrichmentService.CacheRow("9", "movie", now, old)), object : EnrichmentService.OmdbBackoff {
            override fun blockedUntilMs() = 0L
            override fun mark(nowMs: Long) {}
        })
        val r = svc.enrich(listOf(MediaItem("k", tmdbID = 9L)), channels = listOf(buildJsonObject { put("countries", JsonArray(listOf(JsonPrimitive("GB")))) }), nowMs = now)
        val e = r.records["movie:9"]!!
        assertEquals(listOf("GB"), e.originCountries)
        assertEquals("tt0000009", e.imdbID)
        assertEquals(8.1, e.imdbRating!!, 0.0)
        assertEquals(1000.0, e.imdbVotes!!, 0.0)
        assertEquals(90.0, e.rtScore!!, 0.0)
        assertEquals(70.0, e.metacriticScore!!, 0.0)
        assertEquals("Won 1 Oscar.", e.awards)
    }
}
