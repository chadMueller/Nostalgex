package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId

/**
 * EPISODE ORDER (I-103), held to the web tuner's engine one function at a time, as the Roku port is: scripts/
 * nostalgex-daily-manifest.js run over roku/tests/gen-vectors.mjs's fixture C (shows with ids, shows told apart by
 * year, a show held twice, tags in every form, films) gives the answers in build/vectors/schedule.json
 * (the engine's `genScheduleVectors` task). The Apple TV's own answers for whole lineups are
 * ScheduleParityGoldenTest and EpisodeOrderGoldenTest. A difference here is a bug in the port, never a reason to
 * change the vectors.
 */
class EpisodeOrderVectorTest {
    private val v = Json.parseToJsonElement(File(System.getProperty("nostalgex.scheduleVectors")).readText()).jsonObject
    private val e = v["episodeOrder"]!!.jsonObject
    private val fixtures = v["fixtures"]!!.jsonObject

    private fun item(o: JsonObject) = MediaItem(
        ratingKey = o["ratingKey"]!!.jsonPrimitive.content,
        title = o["title"]!!.jsonPrimitive.content,
        type = o["type"]!!.jsonPrimitive.content,
        duration = o["duration"]!!.jsonPrimitive.int,
        addedAt = o["addedAt"]!!.jsonPrimitive.long,
        seTag = o["seTag"]?.jsonPrimitive?.content,
        showKey = o["showKey"]?.jsonPrimitive?.content,
        year = o["year"]?.jsonPrimitive?.int,
    )

    private fun pool(name: String) = fixtures[name]!!.jsonObject["pool"]!!.jsonArray.map { item(it.jsonObject) }
    private val poolC = pool("C")
    private val byKey = poolC.associateBy { it.ratingKey }
    private val utc = ZoneId.of("UTC")

    private fun ids(l: List<MediaItem>) = l.joinToString(",") { it.ratingKey }
    private fun keyed(m: Map<String, String>) = m.entries.map { "${it.key}>${it.value}" }.sorted().joinToString(",")
    private fun show(name: String) = poolC.filter { it.type == "episode" && it.title == name }
    private fun order(wire: String) = EpisodeOrder.fromWire(wire)

    @Test
    fun theTagAsTheEngineReadsIt() {
        for ((tag, want) in e["seTags"]!!.jsonObject) {
            val n = DailyManifest.seriesNumber(MediaItem("x", seTag = tag))
            assertEquals("tag '$tag'", want.jsonPrimitive.content, if (n == null) "none" else "${n.season}x${n.episode}")
        }
    }

    @Test
    fun whichShowAnItemBelongsTo() {
        for ((k, want) in e["identity"]!!.jsonObject) assertEquals("identity $k", want.jsonPrimitive.content, DailyManifest.showIdentity(byKey.getValue(k)))
        // A year of 0 is no year; a title is kept in its case.
        assertEquals("title_X|", DailyManifest.showIdentity(MediaItem("x", "X", "episode", year = 0)))
        assertNotEquals(DailyManifest.showIdentity(MediaItem("a", "The Wire", "episode")), DailyManifest.showIdentity(MediaItem("b", "the wire", "episode")))
    }

    @Test
    fun oneShowInSeriesOrderWithoutSecondCopies() {
        val s = e["series"]!!.jsonObject
        assertEquals(s["alpha"]!!.jsonPrimitive.content, ids(DailyManifest.inSeriesOrder(show("Alpha"))))
        assertEquals("the numbered first, the untagged last", s["bravo"]!!.jsonPrimitive.content, ids(DailyManifest.inSeriesOrder(show("Bravo"))))
        assertEquals(e["dedupe"]!!.jsonObject["echo"]!!.jsonPrimitive.content, ids(DailyManifest.withoutSecondCopies(show("Echo"))))
        assertEquals(
            "a tag without a season is no copy", "x1,x2",
            ids(DailyManifest.withoutSecondCopies(listOf(MediaItem("x1", type = "episode", seTag = "E01"), MediaItem("x2", type = "episode", seTag = "E01")))),
        )
        assertEquals("a film never is", "m1,m2", ids(DailyManifest.withoutSecondCopies(listOf(MediaItem("m1"), MediaItem("m2")))))
    }

    @Test
    fun whatFollowsWhat() {
        val n = e["next"]!!.jsonObject
        assertEquals(n["pool"]!!.jsonPrimitive.content, keyed(DailyManifest.seriesNext(poolC)))
        assertEquals("films have none", n["film"]!!.jsonPrimitive.content, keyed(DailyManifest.seriesNext(poolC.filter { it.type == "movie" })))
    }

    @Test
    fun theDaysOrderingUnderEachOrder() {
        for ((key, want) in e["interleave"]!!.jsonObject) {
            val (ord, seed, day) = key.split(":")
            val follows = if (ord == "classic") DailyManifest.seriesNext(poolC) else null
            assertEquals("interleave $key", want.jsonPrimitive.content, ids(DailyManifest.interleaveByShow(poolC, seed.toLong(), day.toLong(), order(ord), follows)))
            // Handing no `follows` gives the same day: the whole list is the pool.
            if (follows != null) assertEquals("interleave $key, follows from the list", want.jsonPrimitive.content, ids(DailyManifest.interleaveByShow(poolC, seed.toLong(), day.toLong(), order(ord))))
        }
        val ordC = DailyManifest.interleaveByShow(poolC, 7, 20732, EpisodeOrder.CLASSIC_RERUNS, DailyManifest.seriesNext(poolC))
        assertEquals(
            "pairs: classic",
            e["pairs"]!!.jsonObject["classic"]!!.jsonPrimitive.content.split(",").filter { it.isNotEmpty() }.sorted().joinToString(","),
            keyed(DailyManifest.pairsIn(ordC, DailyManifest.seriesNext(poolC))),
        )
        // Shuffle: every title once, no film lost, and the two second copies in Echo (e1b, e2b) not at all.
        assertEquals(poolC.size - 2, DailyManifest.interleaveByShow(poolC, 7, 20732, EpisodeOrder.SHUFFLE).size)
    }

    @Test
    fun pickCandidatesTwoNewRules() {
        val m = DailyManifest(utc, InMemoryManifestStore())
        for (c in e["pick"]!!.jsonArray.map { it.jsonObject }) {
            val q = c["queue"]!!.jsonArray.map { byKey.getValue(it.jsonPrimitive.content) }
            val got = m.pickCandidate(
                q, 0, { i -> q[i].duration * 60L }, null, 1,
                (c["avoidKey"] as? JsonPrimitive)?.takeIf { it.isString }?.content, false, false,
                c["keepShowOrder"]!!.jsonPrimitive.boolean, (c["avoidShow"] as? JsonPrimitive)?.takeIf { it.isString }?.content,
            )
            assertEquals("pick: ${c["name"]!!.jsonPrimitive.content}", c["want"]!!.jsonPrimitive.int, got)
        }
    }

    private fun blocks(b: List<StoredBlock>) = b.joinToString(",") { "${it.ratingKey}@${it.startSec}-${it.endSec}" }

    @Test
    fun wholeDaysUnderEachOrder() {
        for (c in e["packDay"]!!.jsonArray.map { it.jsonObject }) {
            val m = DailyManifest(utc, InMemoryManifestStore())
            m.episodeOrder = order(c["order"]!!.jsonPrimitive.content)
            val got = m.packDay(
                poolC, c["dayStart"]!!.jsonPrimitive.long, c["day"]!!.jsonPrimitive.long, c["channel"]!!.jsonPrimitive.int,
                c["aired"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet(), false, (c["last"] as? JsonPrimitive)?.takeIf { it.isString }?.content,
            )
            assertEquals("packDay ${c["name"]!!.jsonPrimitive.content}", c["blocks"]!!.jsonPrimitive.content, blocks(got))
        }
    }

    /** One day is one order: the order a day is packed under is the one passed in, whatever the setting says by then (a press mid-pack). */
    @Test
    fun aDayIsPackedUnderTheOrderItWasHanded() {
        val m = DailyManifest(utc, InMemoryManifestStore())
        assertEquals(EpisodeOrder.CLASSIC_RERUNS, m.episodeOrder)
        for (c in e["packDay"]!!.jsonArray.map { it.jsonObject }) {
            val got = m.packDay(
                poolC, c["dayStart"]!!.jsonPrimitive.long, c["day"]!!.jsonPrimitive.long, c["channel"]!!.jsonPrimitive.int,
                c["aired"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet(), false, (c["last"] as? JsonPrimitive)?.takeIf { it.isString }?.content,
                order = order(c["order"]!!.jsonPrimitive.content),
            )
            assertEquals("packDay ${c["name"]!!.jsonPrimitive.content} on an instance set to CLASSIC RERUNS", c["blocks"]!!.jsonPrimitive.content, blocks(got))
        }
    }

    /** The older fixtures (A, B), whose shows carry no tags and no ids: the default order is CLASSIC RERUNS, as the engine's. */
    @Test
    fun theOlderFixturesUnderTheDefaultOrder() {
        val b = pool("B")
        val dayStartB = fixtures["B"]!!.jsonObject["dayStart"]!!.jsonPrimitive.long
        for ((key, want) in v["order"]!!.jsonObject) {
            val (kind, seed, day) = key.split(":")
            val a = DailyManifest.interleaveByShow(b, seed.toLong(), day.toLong())
            val p = DailyManifest.promoteRecentlyAdded(a, dayStartB, seed.toInt())
            val got = when (kind) {
                "INTER" -> a
                "PROMO" -> p
                "SEQ" -> DailyManifest.groupSequelParts(p)
                "SEQONLY" -> DailyManifest.groupSequelParts(a)
                else -> error(kind)
            }
            assertEquals(key, want.jsonPrimitive.content, ids(got))
        }
        for (c in v["packDay"]!!.jsonArray.map { it.jsonObject }) {
            val m = DailyManifest(utc, InMemoryManifestStore())
            val got = m.packDay(
                pool(c["pool"]!!.jsonPrimitive.content), c["dayStart"]!!.jsonPrimitive.long, c["day"]!!.jsonPrimitive.long, c["channel"]!!.jsonPrimitive.int,
                c["aired"]!!.jsonArray.map { it.jsonPrimitive.content }.toSet(), c["premiere"]!!.jsonPrimitive.boolean,
                (c["last"] as? JsonPrimitive)?.takeIf { it.isString }?.content,
            )
            assertEquals("packDay ${c["name"]!!.jsonPrimitive.content}", c["blocks"]!!.jsonPrimitive.content, blocks(got))
        }
    }

    @Test
    fun theSettingAndTheWordsAreTheAppleTvs() {
        assertEquals(EpisodeOrder.CLASSIC_RERUNS, EpisodeOrder.fromWire(null))
        assertEquals(EpisodeOrder.CLASSIC_RERUNS, EpisodeOrder.fromWire("nonsense"))
        assertEquals(EpisodeOrder.SHUFFLE, EpisodeOrder.fromWire("shuffle"))
        assertEquals(EpisodeOrder.SHUFFLE, EpisodeOrder.CLASSIC_RERUNS.next)
        assertEquals(EpisodeOrder.CLASSIC_RERUNS, EpisodeOrder.SHUFFLE.next)
        assertEquals("CLASSIC RERUNS", EpisodeOrder.CLASSIC_RERUNS.title)
        assertEquals("SHUFFLE", EpisodeOrder.SHUFFLE.title)
        assertEquals("Two episodes of a show back to back, in order. Movie channels are not affected.", EpisodeOrder.CLASSIC_RERUNS.explanation)
        assertEquals("One episode at a time, picked at random. Movie channels are not affected.", EpisodeOrder.SHUFFLE.explanation)
        assertEquals("nostalgex_episode_order", EpisodeOrder.STORAGE_KEY)
    }

    @Test
    fun aChangeOfOrderMovesTheFingerprintAndRepacksTheDay() {
        val valid = poolC.filter { it.duration > 0 }
        assertEquals("classic keeps the fingerprint every stored day carries", DailyManifest.poolFingerprint(valid), DailyManifest.poolFingerprint(valid, EpisodeOrder.CLASSIC_RERUNS))
        assertNotEquals(DailyManifest.poolFingerprint(valid), DailyManifest.poolFingerprint(valid, EpisodeOrder.SHUFFLE))
        assertTrue(DailyManifest.poolFingerprint(valid, EpisodeOrder.SHUFFLE).endsWith("|order=shuffle"))

        // A manifest packed under one order is packed again under the other, and again as it was when the order comes back.
        val m = DailyManifest(utc, InMemoryManifestStore())
        val ch = ScheduleChannel(7, false, false)
        m.setLineup { listOf(ch to poolC) }
        val t = 1791262800L * 1000 + 3_600_000
        fun day() = m.getManifestBlocks(ch, poolC, t, "sk").map { it.item.ratingKey to it.startSec }
        val classic = day()
        m.episodeOrder = EpisodeOrder.SHUFFLE
        val shuffle = day()
        assertNotEquals("the same day under the other order is another day", classic, shuffle)
        m.episodeOrder = EpisodeOrder.CLASSIC_RERUNS
        assertEquals("and back again", classic, day())
    }
}
