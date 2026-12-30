package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A library or server that keeps failing is the server's after at least three refreshes AND a day, each counted on its own. Shows are
 * not in the cap. The state holds hashes, counts and times only.
 */
class GapStreakTest {
    private val url = "http://plex.example:32400"
    private val hour = 3_600_000L
    private val t0 = 1_800_000_000_000L

    private fun lib(key: String = "1", u: String = url) = ScanGaps().apply { section(u, key, "Movies", "movie") }
    private fun gaps(vararg shows: String, sections: List<String> = emptyList()) = ScanGaps().apply {
        shows.forEach { show(url, it, "Show $it") }
        sections.forEach { section(url, it, "Library $it", "movie") }
    }

    private fun run(state: Map<String, GapStreak.Entry>, g: ScanGaps, at: Long) = GapStreak.count(state, g, at)

    @Test fun aLibraryThatFailsThreeTimesWithinMinutesIsStillCarried() {
        var state = emptyMap<String, GapStreak.Entry>()
        repeat(5) { n ->
            val counted = run(state, lib(), t0 + n * 60_000L)
            state = counted.state
            assertEquals("launch ${n + 1}", 1, counted.carried.missingSections)
            assertFalse(counted.leftToServer)
        }
        assertEquals(5, state.values.single().count)
    }

    @Test fun aLibraryIsLeftToTheServerOnlyAfterThreeRefreshesAndADay() {
        var state = run(emptyMap(), lib(), t0).state
        state = run(state, lib(), t0 + 10 * hour).state
        // The third refresh, but not yet a day.
        val third = run(state, lib(), t0 + 23 * hour)
        assertEquals(1, third.carried.missingSections)
        assertFalse(third.leftToServer)
        // A day and three refreshes.
        val fourth = run(third.state, lib(), t0 + 24 * hour)
        assertEquals(0, fourth.carried.missingSections)
        assertEquals(1, fourth.capped.missingSections)
        assertTrue(fourth.leftToServer)
        // And it stays left to the server while it keeps failing.
        assertTrue(run(fourth.state, lib(), t0 + 30 * hour).leftToServer)
    }

    @Test fun aDayWithOnlyTwoRefreshesIsNotEnough() {
        val state = run(emptyMap(), lib(), t0).state
        val second = run(state, lib(), t0 + 48 * hour)
        assertEquals(2, second.state.values.single().count)
        assertFalse(second.leftToServer)
        assertEquals(1, second.carried.missingSections)
    }

    @Test fun aLibraryThatAlwaysFailsIsCountedWhateverShowDropsEachTime() {
        var state = emptyMap<String, GapStreak.Entry>()
        var last: GapStreak.Counted? = null
        // A different show lost on every refresh, over three days.
        for (n in 0 until 6) {
            last = run(state, gaps("show-$n", sections = listOf("1")), t0 + n * 14 * hour)
            state = last.state
        }
        assertTrue("the library is left to the server", last!!.leftToServer)
        assertEquals(1, last.capped.missingSections)
        assertEquals(6, state[GapStreak.libraryKey(ScanGaps.Section(url, "1", "Library 1", "movie"))]!!.count)
        // A different show every time is on its first refresh each time: still carried, and only this read's show is in the state.
        assertEquals(listOf("show-5"), last.carried.missedShows().map { it.showKey })
        assertEquals(2, state.size)
    }

    @Test fun aShowThatFailsEveryTimeIsLeftToTheServerAfterThreeRefreshesAndADay() {
        var state = emptyMap<String, GapStreak.Entry>()
        // Three refreshes within a day: carried.
        for (n in 0 until 3) {
            val counted = run(state, gaps("s2"), t0 + n * 10 * hour)
            state = counted.state
            assertEquals("refresh ${n + 1}", 1, counted.carried.missingShows)
            assertFalse(counted.leftToServer)
        }
        // The fourth, a day after the first: dropped from the guide (not carried) and counted as missing.
        val fourth = run(state, gaps("s2"), t0 + 24 * hour)
        assertEquals(0, fourth.carried.missingShows)
        assertEquals(listOf("s2"), fourth.capped.missedShows().map { it.showKey })
        assertTrue(fourth.leftToServer)
        // It stays dropped while it keeps failing, and the count clears as soon as it loads.
        assertTrue(run(fourth.state, gaps("s2"), t0 + 60 * hour).leftToServer)
        val healed = run(fourth.state, ScanGaps(), t0 + 61 * hour)
        assertTrue(healed.state.isEmpty())
        assertFalse(run(healed.state, gaps("s2"), t0 + 62 * hour).leftToServer)
    }

    @Test fun threeFailuresInAMinuteNeverCapAShow() {
        var state = emptyMap<String, GapStreak.Entry>()
        repeat(6) { n -> state = run(state, gaps("s2"), t0 + n * 60_000L).also { assertFalse(it.leftToServer) }.state }
        assertEquals(6, state.values.single().count)
    }

    @Test fun twoServersThatShareAShowNumberAreCountedApart() {
        val both = ScanGaps().apply { show("mach-a", "7", "Seven"); show("mach-b", "7", "Seven") }
        var state = run(emptyMap(), both, t0).state
        state = run(state, both, t0 + 12 * hour).state
        // Server A's show 7 fails a third time; server B's loaded.
        val onlyA = ScanGaps().apply { show("mach-a", "7", "Seven") }
        val counted = run(state, onlyA, t0 + 25 * hour)
        assertEquals(listOf("mach-a"), counted.capped.missedShows().map { it.serverKey })
        assertEquals(1, counted.state.size)
    }

    @Test fun anAddressThatChangedDoesNotRestartTheCountOfAServerByItsId() {
        fun g() = ScanGaps().apply { section("mach-a", "1", "Films", "movie"); server("mach-a") }
        var state = emptyMap<String, GapStreak.Entry>()
        repeat(3) { n -> state = run(state, g(), t0 + n * 10 * hour).state }
        assertTrue(run(state, g(), t0 + 30 * hour).leftToServer)
    }

    // ── A list that always comes back short ──────────────────────────────────────────────────────

    private fun scanOf(shorts: Map<String, ScanGaps.ShortRead>, loaded: Int = 90, total: Int = 100): ScanGaps {
        val g = ScanGaps(shorts)
        // What a scanner does for a library that came back with items but short of the total.
        if (g.isNewShort('L', "mach-a", "1", loaded, total)) g.section("mach-a", "1", "Films", "movie", partial = true)
        return g
    }

    @Test fun aServerThatAlwaysCountsHigherIsAGapOnceAndThenTheLibraryIsWhole() {
        var state = emptyMap<String, GapStreak.Entry>()
        var shorts = emptyMap<String, ScanGaps.ShortRead>()
        val outcomes = ArrayList<Boolean>()
        // Twelve refreshes over three fake days, the server always gives 90 of the 100 it says it has.
        for (n in 0 until 12) {
            val counted = run(state, scanOf(shorts), t0 + n * 6 * hour)
            state = counted.state; shorts = counted.shorts
            outcomes += !counted.carried.isEmpty || !counted.capped.isEmpty
            // Never missing, never left to the server.
            assertEquals(0, counted.carried.missingSections)
            assertFalse(counted.leftToServer)
        }
        assertEquals("the first read is a gap, the rest are whole", listOf(true) + List(11) { false }, outcomes)
        assertTrue("no failing count is kept", state.isEmpty())
        assertEquals(mapOf(shorts.keys.single() to ScanGaps.ShortRead(90, 100)), shorts)
    }

    @Test fun aShortReadThatDiffersFromTheLastIsAGapAgain() {
        var shorts = run(emptyMap(), scanOf(emptyMap()), t0).shorts
        assertTrue("the same", scanOf(shorts).isEmpty)
        assertFalse("another count", scanOf(shorts, loaded = 80).isEmpty)
        assertFalse("another total", scanOf(shorts, total = 120).isEmpty)
    }

    @Test fun aLibraryThatReadsWholeForgetsItsShortRead() {
        val shorts = run(emptyMap(), scanOf(emptyMap()), t0).shorts
        assertEquals(1, shorts.size)
        // Whole: no short noted, so the next short is a new one.
        val whole = run(emptyMap(), ScanGaps(shorts), t0 + hour)
        assertTrue(whole.shorts.isEmpty())
        assertFalse(scanOf(whole.shorts).isEmpty)
    }

    @Test fun twoLibrariesAndAShowKeepTheirOwnShortReads() {
        val g = ScanGaps()
        assertTrue(g.isNewShort('L', "mach-a", "1", 9, 10))
        assertTrue(g.isNewShort('L', "mach-a", "2", 9, 10))
        assertTrue(g.isNewShort('L', "mach-b", "1", 9, 10))
        assertTrue(g.isNewShort('S', "mach-a", "1", 9, 10))
        val next = ScanGaps(run(emptyMap(), g, t0).shorts)
        assertFalse(next.isNewShort('L', "mach-a", "2", 9, 10))
        assertFalse(next.isNewShort('S', "mach-a", "1", 9, 10))
        assertTrue(next.isNewShort('S', "mach-b", "1", 9, 10))
    }

    @Test fun aPartialLibraryIsCountedAndLetGoAtTheCapButNeverMissingOrLeftToTheServer() {
        val g = ScanGaps().apply { section("mach-a", "1", "Films", "movie", partial = true) }
        var state = emptyMap<String, GapStreak.Entry>()
        // Three reads within minutes: counted, still carried.
        repeat(4) { n ->
            val counted = run(state, g, t0 + n * 60_000L)
            state = counted.state
            assertEquals("read ${n + 1}", 1, counted.carried.sections().size)
            assertTrue(counted.carried.sections().single().partial)
            assertEquals(0, counted.carried.missingSections)
            assertFalse(counted.leftToServer)
        }
        assertEquals(4, state.values.single().count)
        // The next read is a day after the first: the cap is reached. Nothing is carried, nothing is capped, nothing is missing.
        val atCap = run(state, g, t0 + 25 * hour)
        assertTrue(atCap.carried.isEmpty)
        assertTrue(atCap.capped.isEmpty)
        assertFalse(atCap.leftToServer)
        assertEquals(0, atCap.carried.missingSections + atCap.capped.missingSections)
        // And it stays let go while it keeps coming back short.
        assertTrue(run(atCap.state, g, t0 + 26 * hour).carried.isEmpty)
    }

    @Test fun aPartialLibraryNeedsThreeReadsAndADayJustLikeAFailedOne() {
        val g = ScanGaps().apply { section("mach-a", "1", "Films", "movie", partial = true) }
        var state = run(emptyMap(), g, t0).state
        state = run(state, g, t0 + 10 * hour).state
        // The third read, but not yet a day.
        assertEquals(1, run(state, g, t0 + 20 * hour).carried.sections().size)
        // A day, but only the second read.
        assertEquals(1, run(run(emptyMap(), g, t0).state, g, t0 + 30 * hour).carried.sections().size)
        // Both.
        assertTrue(run(state, g, t0 + 25 * hour).carried.isEmpty)
    }

    @Test fun aPartialLibraryThatReadsWholeAgainLeavesTheCount() {
        val g = ScanGaps().apply { section("mach-a", "1", "Films", "movie", partial = true) }
        var state = run(emptyMap(), g, t0).state
        state = run(state, g, t0 + 10 * hour).state
        state = run(state, ScanGaps(), t0 + 12 * hour).state
        assertTrue(state.isEmpty())
    }

    @Test fun aPartialShowIsCountedAndLetGoAtTheCapButNeverMissingOrLeftToTheServer() {
        val g = ScanGaps().apply { show("mach-a", "s1", "Show s1", partial = true) }
        assertEquals(0, g.missingShows)
        var state = emptyMap<String, GapStreak.Entry>()
        repeat(4) { n ->
            val counted = run(state, g, t0 + n * 60_000L)
            state = counted.state
            assertEquals(1, counted.carried.missedShows().size)
            assertEquals(0, counted.carried.missingShows)
            assertFalse(counted.leftToServer)
        }
        val atCap = run(state, g, t0 + 25 * hour)
        assertTrue(atCap.carried.isEmpty)
        assertTrue(atCap.capped.isEmpty)
        assertFalse(atCap.leftToServer)
    }

    @Test fun aShowThatFailsOutrightIsStillCappedAsMissing() {
        val g = ScanGaps().apply { show("mach-a", "s1", "Show s1") }
        var state = run(emptyMap(), g, t0).state
        state = run(state, g, t0 + 10 * hour).state
        val atCap = run(state, g, t0 + 25 * hour)
        assertEquals(1, atCap.capped.missingShows)
        assertTrue(atCap.leftToServer)
    }

    @Test fun aListThatSentNothingIsNeverTheSameShortAgain() {
        // Said 5, sent none, twice over: the first read is noted, the second must not take it for the list's own count.
        var shorts = emptyMap<String, ScanGaps.ShortRead>()
        repeat(4) { n ->
            val g = ScanGaps(shorts)
            assertTrue("read $n", g.isNewShort('L', "mach-a", "1", 0, 5))
            assertTrue("read $n (a show)", g.isNewShort('S', "mach-a", "7", 0, 2))
            shorts = g.shortsSeen()
        }
        assertTrue("nothing is noted for a list that sent none", shorts.isEmpty())
        // The same short with items is still the list's own count the second time.
        val a = ScanGaps(); assertTrue(a.isNewShort('L', "mach-a", "1", 90, 100))
        assertFalse(ScanGaps(a.shortsSeen()).isNewShort('L', "mach-a", "1", 90, 100))
    }

    @Test fun eachLibraryAndServerIsCountedOnItsOwn() {
        // Library 1 fails from the start, library 2 only from the third refresh.
        var state = emptyMap<String, GapStreak.Entry>()
        state = run(state, lib("1"), t0).state
        state = run(state, lib("1"), t0 + 12 * hour).state
        val both = ScanGaps().apply { section(url, "1", "A", "movie"); section(url, "2", "B", "movie"); server("http://other:8096") }
        val counted = run(state, both, t0 + 25 * hour)
        assertEquals(listOf("1"), counted.capped.sections().map { it.key })
        assertEquals(listOf("2"), counted.carried.sections().map { it.key })
        assertEquals(listOf("http://other:8096"), counted.carried.missedServers().toList())
        // Library 2 and the server are on their first refresh.
        assertEquals(setOf(1), counted.state.values.map { it.count }.toSet() - setOf(3))
    }

    @Test fun aMissedServerFollowsTheSameRule() {
        var state = emptyMap<String, GapStreak.Entry>()
        val missed = ScanGaps().apply { server("http://nas:8096") }
        state = run(state, missed, t0).state
        state = run(state, missed, t0 + 12 * hour).state
        val third = run(state, missed, t0 + 25 * hour)
        assertTrue(third.leftToServer)
        assertEquals(listOf("http://nas:8096"), third.capped.missedServers().toList())
        assertTrue(third.carried.missedServers().isEmpty())
    }

    @Test fun aLibraryThatReadsAgainStartsFromNothing() {
        var state = run(emptyMap(), lib(), t0).state
        state = run(state, lib(), t0 + 12 * hour).state
        val healed = run(state, ScanGaps(), t0 + 25 * hour)
        assertTrue(healed.state.isEmpty())
        // It fails again later: the first sighting is new, nothing is left to the server.
        val again = run(healed.state, lib(), t0 + 40 * hour)
        assertEquals(1, again.state.values.single().count)
        assertEquals(t0 + 40 * hour, again.state.values.single().firstSeenMs)
        assertFalse(again.leftToServer)
    }

    @Test fun oneLibraryComingBackLeavesTheOthersCounting() {
        var state = emptyMap<String, GapStreak.Entry>()
        val two = ScanGaps().apply { section(url, "1", "A", "movie"); section(url, "2", "B", "tv") }
        state = run(state, two, t0).state
        state = run(state, two, t0 + 12 * hour).state
        // Library 2 reads again; library 1 still fails.
        val counted = run(state, lib("1"), t0 + 25 * hour)
        assertTrue(counted.leftToServer)
        assertEquals(1, counted.state.size)
    }

    @Test fun aClockThatJumpsBackwardsStartsTheDayAgain() {
        var state = run(emptyMap(), lib(), t0).state
        state = run(state, lib(), t0 + 12 * hour).state
        // The clock is now before the first sighting (a reset, a wrong time corrected): the day is counted from now.
        val back = run(state, lib(), t0 - 5 * hour)
        assertEquals(3, back.state.values.single().count)
        assertEquals(t0 - 5 * hour, back.state.values.single().firstSeenMs)
        assertFalse(back.leftToServer)
        // A day after the new anchor it is left to the server; not before.
        assertFalse(run(back.state, lib(), t0 + 18 * hour).leftToServer)
        assertTrue(run(back.state, lib(), t0 + 19 * hour).leftToServer)
    }

    @Test fun aClockThatIsOnlyALittleBehindKeepsTheCountAndNeverCapsEarly() {
        var state = run(emptyMap(), lib(), t0).state
        state = run(state, lib(), t0 + hour).state
        val skewed = run(state, lib(), t0 + 30 * 60_000L)
        assertFalse(skewed.leftToServer)
    }

    @Test fun theMovesAreAlwaysKept() {
        val g = lib().also { it.moved("http://old:32400", "http://new:32400", "tok") }
        var state = emptyMap<String, GapStreak.Entry>()
        repeat(3) { n -> state = run(state, g, t0 + n * 20 * hour).state }
        val capped = run(state, g, t0 + 80 * hour)
        assertTrue(capped.leftToServer)
        assertEquals("http://new:32400", capped.carried.moveOf("http://old:32400")?.url)
    }

    @Test fun theSavedStateHoldsNoTitleAndNoAddress() {
        val g = ScanGaps().apply { section("http://192.168.1.20:32400", "7", "Family Movies", "movie"); server("http://nas.local:8096"); show(url, "k9", "Some Show") }
        val text = GapStreak.encode(run(emptyMap(), g, t0).state)!!
        assertFalse(text.contains("Family") || text.contains("http") || text.contains("192") || text.contains("nas") || text.contains("Some") || text.contains("k9"))
        // A hash per library, show and server, a count and a time: three lines.
        assertEquals(3, text.lines().size)
    }

    @Test fun theSavedStateReadsBackAndGarbageIsNoStreak() {
        val state = run(run(emptyMap(), lib(), t0).state, lib(), t0 + hour).state
        val back = GapStreak.decode(GapStreak.encode(state))
        assertEquals(state, back)
        assertTrue(GapStreak.decode(null).isEmpty())
        assertTrue(GapStreak.decode("").isEmpty())
        assertTrue(GapStreak.decode("garbage").isEmpty())
        assertTrue(GapStreak.decode("0123456789abcdef,x,5").isEmpty())
        assertTrue(GapStreak.decode("0123456789abcdef,0,5").isEmpty())
        assertTrue(GapStreak.decode("0123456789abcdef,2,-1").isEmpty())
        // One bad line does not lose the others.
        assertEquals(1, GapStreak.decode("junk\n0123456789abcdef,2,500").size)
    }

    @Test fun theShortReadsAreSavedWithTheStreakAndReadBackApart() {
        val g = ScanGaps().apply { section(url, "7", "Family Movies", "movie"); isNewShort('L', url, "8", 90, 100); isNewShort('S', url, "k9", 3, 4) }
        val counted = run(emptyMap(), g, t0)
        val text = GapStreak.encode(counted.state, counted.shorts)!!
        assertFalse(text.contains("Family") || text.contains("http") || text.contains("k9"))
        assertEquals(counted.state, GapStreak.decode(text))
        assertEquals(counted.shorts, GapStreak.decodeShorts(text))
        assertEquals(2, GapStreak.decodeShorts(text).size)
        // Shorts alone are a state too; nothing at all is no preference.
        assertEquals("~" + counted.shorts.keys.first() + ",90,100", GapStreak.encode(emptyMap(), mapOf(counted.shorts.entries.first().toPair()))!!)
        assertNull(GapStreak.encode(emptyMap(), emptyMap()))
        assertTrue(GapStreak.decodeShorts("~0123456789abcdef,x,5\njunk\n0123456789abcdef,2,500").isEmpty())
    }

    @Test fun theOldSingleHashStateIsReadAsNoStreak() {
        // What an earlier build saved: "count|signature". It starts the count again instead of failing.
        assertTrue(GapStreak.decode("2|0123456789abcdef").isEmpty())
    }
}
