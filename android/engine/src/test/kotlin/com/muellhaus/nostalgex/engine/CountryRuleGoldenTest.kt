package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * scripts/country-golden.json, the cases the Apple TV, the web engine and the Roku run (docs/COUNTRY-RULE.md): the table verbatim,
 * the names, and 22 titles, each through the rule alone and through a channel (the channel filter, the gate before every way in).
 */
class CountryRuleGoldenTest {
    private val golden = Json.parseToJsonElement(File(System.getProperty("nostalgex.repoRoot") ?: "..").resolve("scripts/country-golden.json").readText()).jsonObject

    @Test fun theEmbeddedTableIsTheGoldenTable() =
        assertEquals(golden["table"]!!.jsonPrimitive.content, CountryRule.TABLE)

    @Test fun everyNameReadsAsItsCode() {
        val names = golden["names"]!!.jsonObject
        assertTrue(names.isNotEmpty())
        for ((raw, code) in names) {
            assertEquals("name \"$raw\"", (code as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content, CountryRule.code(raw))
        }
    }

    private fun item(type: String, server: List<String>, origin: List<String>) = MediaItem(
        ratingKey = "g", title = "T", type = type, librarySource = if (type == "episode") "tv" else "movie", genres = listOf("Drama"),
        countries = server, enrichment = Enrichment(originCountries = origin),
    )

    @Test fun everyCaseHasItsVerdictFromTheRuleAndFromAChannel() {
        val cases = golden["cases"]!!.jsonArray
        assertEquals(22, cases.size)
        for (c in cases) {
            val o = c.jsonObject
            val name = o["name"]!!.jsonPrimitive.content
            val type = o["type"]!!.jsonPrimitive.content
            val rule = o["rule"]!!.jsonArray.map { it.jsonPrimitive.content }
            val expect = o["expect"]!!.jsonPrimitive.content.toBoolean()
            val it = item(type, o["server"]!!.jsonArray.map { x -> x.jsonPrimitive.content }, o["tmdbOrigin"]!!.jsonArray.map { x -> x.jsonPrimitive.content })
            assertEquals(name, expect, CountryRule.matches(it, rule))
            // The same verdict through a channel whose only other rule is the type.
            val channel = ChannelFilter.Channel(9001, buildJsonObject { put("type", type); put("countries", JsonArray(rule.map { r -> JsonPrimitive(r) })) }, null)
            assertEquals("$name (channel)", expect, ChannelFilter.itemPasses(it, channel) != null)
        }
    }

    @Test fun aChannelWithoutTheRuleIsUnchanged() {
        val movie = item("movie", emptyList(), emptyList())
        assertNotNull(ChannelFilter.itemPasses(movie, ChannelFilter.Channel(1, buildJsonObject { put("type", "movie") }, null)))
        assertNull(ChannelFilter.itemPasses(movie, ChannelFilter.Channel(1, buildJsonObject { put("type", "movie"); put("countries", JsonArray(listOf(JsonPrimitive("GB")))) }, null)))
    }

    @Test fun theGateComesBeforeTheManifest() {
        // A title the manifest puts on the channel still needs the country.
        val manifest = Json.parseToJsonElement("""{"channels":{}}""").jsonObject
        val rules = buildJsonObject { put("countries", JsonArray(listOf(JsonPrimitive("GB")))) }
        val us = item("episode", listOf("United States of America"), emptyList())
        assertFalse(ChannelFilter.itemPasses(us, ChannelFilter.Channel(9001, rules, null), ChannelFilter.Options(manifest = manifest)) != null)
    }
}
