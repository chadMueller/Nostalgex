package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The top-level `addOns` of channels.json (docs/COUNTRY-RULE.md section 6): channels that need a rule key older builds drop. A build
 * merges an add-on only when it knows every key in `requires`; otherwise the whole add-on is skipped. formatVersion stays 1.
 */
class ChannelAddOnsTest {
    private fun file(addOns: String) = """{
      "version": 7,
      "channels": [{"id": 1, "number": 3, "name": "ONE", "rules": {"type": "movie"}}],
      "bundles": [{"id": "b1", "name": "ONE BUNDLE", "channelIDs": [1]}],
      "exclusiveRules": [],
      "addOns": $addOns
    }"""

    private fun config(addOns: String) = ChannelConfig(Json.parseToJsonElement(file(addOns)).jsonObject)

    private val telly = """[{"id": "the-telly", "requires": ["countries"],
      "bundles": [{"id": "telly", "name": "THE TELLY", "description": "x", "channelIDs": [426, 427]}],
      "channels": [
        {"id": 426, "number": 140, "name": "BRITCOM", "rules": {"countries": ["GB"]}},
        {"id": 427, "number": 141, "name": "PANEL SHOWS", "rules": {"countries": ["GB"]}}
      ]}]"""

    @Test fun anAddOnThisBuildKnowsIsReadAfterTheFilesOwn() {
        val c = config(telly)
        assertEquals(listOf(1, 426, 427), c.channels.map { it.id })
        assertEquals(listOf(3, 140, 141), c.channels.map { it.number })
        assertEquals(listOf("b1", "telly"), c.bundles.map { it.id })
        assertEquals(listOf(426, 427), c.bundles.last().channelIDs)
    }

    @Test fun anAddOnNeedingAKeyThisBuildLacksIsSkippedWhole() {
        val c = config(telly.replace("\"countries\"]", "\"countries\", \"somethingNew\"]"))
        assertEquals(listOf(1), c.channels.map { it.id })
        assertEquals(listOf("b1"), c.bundles.map { it.id })
    }

    // An add-on must name the keys it needs: a missing, non-list or empty `requires` is skipped, not read.
    @Test fun anAddOnWithNoRequiresIsSkipped() =
        assertEquals(listOf(1), config(telly.replace("\"requires\": [\"countries\"],", "")).channels.map { it.id })

    @Test fun anAddOnWithARequiresThatIsNotAListIsSkipped() =
        assertEquals(listOf(1), config(telly.replace("[\"countries\"],", "\"countries\",")).channels.map { it.id })

    @Test fun anAddOnWithAnEmptyRequiresIsSkipped() =
        assertEquals(listOf(1), config(telly.replace("[\"countries\"],", "[],")).channels.map { it.id })

    @Test fun oneAddOnSkippedLeavesTheOthersRead() {
        val two = telly.dropLast(1) + """, {"id": "later", "requires": ["notYet"], "channels": [{"id": 500, "number": 150, "name": "LATER", "rules": {}}]}]"""
        assertEquals(listOf(1, 426, 427), config(two).channels.map { it.id })
    }

    @Test fun aFileWithoutAddOnsReadsAsBefore() {
        val c = ChannelConfig(Json.parseToJsonElement("""{"version": 7, "channels": [{"id": 1, "number": 3, "name": "ONE", "rules": {}}]}""").jsonObject)
        assertEquals(listOf(1), c.channels.map { it.id })
        assertTrue(c.bundles.isEmpty())
    }

    @Test fun theShippedFileStillLoadsWithNoAddOnYet() {
        val shipped = java.io.File(System.getProperty("nostalgex.repoRoot") ?: "..").resolve("channels.json").readText()
        assertTrue(ChannelConfig(Json.parseToJsonElement(shipped).jsonObject).channels.isNotEmpty())
    }

    // The live copy: formatVersion stays 1, so a file with an add-on is taken like any other, and a merged id twice is refused.
    @Test fun aLiveCopyWithAnAddOnIsAcceptedAtFormatOne() =
        assertTrue(LiveChannels.validate(file(telly), 7) is LiveChannels.Verdict.Accepted)

    @Test fun anAddOnChannelWithAnIdTheFileHasIsRefused() =
        assertFalse(LiveChannels.validate(file(telly.replace("\"id\": 426", "\"id\": 1")), 7) is LiveChannels.Verdict.Accepted)

    @Test fun anAddOnThisBuildSkipsCannotBreakAcceptance() =
        assertTrue(LiveChannels.validate(file(telly.replace("[\"countries\"]", "[\"notYet\"]").replace("\"id\": 426", "\"id\": 1")), 7) is LiveChannels.Verdict.Accepted)
}
