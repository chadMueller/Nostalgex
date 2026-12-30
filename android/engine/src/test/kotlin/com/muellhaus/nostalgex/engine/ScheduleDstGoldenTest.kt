package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.ZoneId

/**
 * Shared golden vectors for the schedule on the days the clocks change (scripts/schedule-dst-golden.json, the file the Apple
 * TV's ScheduleDSTGoldenTests and the web tuner's node test read). FILM ROTATION counts days from the local calendar date, so
 * the days where a day is 23 or 25 hours long are held to the same file as everything else.
 */
class ScheduleDstGoldenTest {
    private val golden = Json.parseToJsonElement(
        File(System.getProperty("nostalgex.repoRoot") ?: "..").resolve("scripts/schedule-dst-golden.json").readText(),
    ).jsonObject

    private fun pool(name: String): List<MediaItem> = golden["pools"]!!.jsonObject[name]!!.jsonArray.map { r ->
        val a = r.jsonArray
        MediaItem(a[0].jsonPrimitive.content, a[1].jsonPrimitive.content, a[2].jsonPrimitive.content, a[3].jsonPrimitive.content.toInt(), 0)
    }

    private val days = golden["days"]!!.jsonArray.map { it.jsonObject }

    @Test fun dayStartNextDayAndYesterdayInEveryZone() {
        for (d in days) {
            val m = DailyManifest(ZoneId.of(d["zone"]!!.jsonPrimitive.content), InMemoryManifestStore())
            for (t in d["at"]!!.jsonArray) {
                val ms = t.jsonPrimitive.long * 1000
                val label = "${d["zone"]!!.jsonPrimitive.content} ${d["date"]!!.jsonPrimitive.content} at ${t.jsonPrimitive.content}"
                assertEquals(label, d["date"]!!.jsonPrimitive.content, m.localDayKey(ms))
                assertEquals(label, d["start"]!!.jsonPrimitive.long, m.startOfLocalDayMs(ms) / 1000)
                assertEquals(label, d["nextStart"]!!.jsonPrimitive.long, m.startOfNextLocalDayMs(ms) / 1000)
                assertEquals(label, d["previous"]!!.jsonPrimitive.content, m.previousLocalDayKey(ms))
            }
        }
    }

    /** A 25-hour day has no empty last hour, and a 23-hour day is covered to its end; the last programme plays to its own end. */
    @Test fun aFullDayOfScheduleWithNoHoleAndNoCutAtMidnight() {
        val small = pool("small")
        for (d in days) {
            val m = DailyManifest(ZoneId.of(d["zone"]!!.jsonPrimitive.content), InMemoryManifestStore())
            val channel = ScheduleChannel(201)
            m.setLineup { listOf(channel to small) }
            val label = "${d["zone"]!!.jsonPrimitive.content} ${d["date"]!!.jsonPrimitive.content}"
            val blocks = m.getManifestBlocks(channel, small, d["at"]!!.jsonArray[2].jsonPrimitive.long * 1000, "dst-fill")
            assertEquals(label, d["start"]!!.jsonPrimitive.long, blocks.first().startSec)
            val nextStart = d["nextStart"]!!.jsonPrimitive.long
            val last = blocks.last()
            assertTrue("$label: the day is not covered", last.endSec >= nextStart)
            assertTrue("$label: runs a whole programme past midnight", last.endSec - nextStart < last.item.slotSeconds)
            assertTrue("$label: only the last programme runs over", blocks[blocks.size - 2].endSec < nextStart)
            assertTrue("$label: a block is cut short", blocks.all { it.endSec - it.startSec == it.item.slotSeconds.toLong() })
            for ((a, b) in blocks.zipWithNext()) assertEquals("$label: a hole or an overlap", a.endSec, b.startSec)
        }
    }

    /** The day after the clocks go forward reads the day before it, not two days back. */
    @Test fun theDayAfterAirsNothingYesterdayAired() {
        val big = pool("big")
        for (y in golden["yesterday"]!!.jsonArray.map { it.jsonObject }) {
            val zone = y["zone"]!!.jsonPrimitive.content
            val m = DailyManifest(ZoneId.of(zone), InMemoryManifestStore())
            val channel = ScheduleChannel(203)
            m.setLineup { listOf(channel to big) }
            fun noon(date: String) = days.first { it["zone"]!!.jsonPrimitive.content == zone && it["date"]!!.jsonPrimitive.content == date }["at"]!!.jsonArray[2].jsonPrimitive.long * 1000
            val before = m.getManifestBlocks(channel, big, noon(y["previous"]!!.jsonPrimitive.content), "dst-yesterday")
            val after = m.getManifestBlocks(channel, big, noon(y["date"]!!.jsonPrimitive.content), "dst-yesterday")
            val aired = before.map { it.item.ratingKey }.toSet()
            assertFalse("$zone ${y["previous"]!!.jsonPrimitive.content}", before.isEmpty())
            assertEquals("$zone ${y["date"]!!.jsonPrimitive.content}", 0, after.count { it.item.ratingKey in aired })
        }
    }
}
