package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * FILM ROTATION and the SAME-DAY RULE (I-158). scripts/film-rotation-golden.json pins the hash, the story each title gives,
 * the slices and the orders bit for bit for every platform (the Apple TV's answers, the web engine's before them); the whole
 * days are pinned by the film-rotation cases of scripts/schedule-parity-golden.json (ScheduleParityGoldenTest). The file is
 * read, never written, by this test.
 */
class FilmRotationGoldenTest {
    private val golden = Json.parseToJsonElement(
        File(System.getProperty("nostalgex.repoRoot") ?: "..").resolve("scripts/film-rotation-golden.json").readText(),
    ).jsonObject

    private fun movie(id: String, minutes: Int, title: String = "Film $id", type: String = "movie", source: String = "movie") =
        MediaItem(id, title, type, minutes, 0, librarySource = source)

    // ── The golden file ──────────────────────────────────────────────────────────────────────────

    /** The story and part the sequel mark finds in every title of the file, exactly as JavaScript does (the regex, its Unicode corners, lower-case and trim). */
    @Test fun theSequelMarkGivesTheWebEnginesStoryForEveryTitleInTheFile() {
        val rows = golden["stories"]!!.jsonArray
        assertTrue(rows.size >= 20)
        val wrong = ArrayList<String>()
        for (row in rows) {
            val title = row.jsonArray[0].jsonPrimitive.content
            val mark = DailyManifest.sequelMark(movie("t", 90, title))
            val base = (row.jsonArray[1] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content
            val ordinal = (row.jsonArray[2] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.int
            if (mark?.base != base || mark?.ordinal != ordinal) wrong += "${title.map { "\\u%04x".format(it.code) }.joinToString("")}: here ${mark?.base?.map { "\\u%04x".format(it.code) }?.joinToString("")}/${mark?.ordinal}, file ${base?.map { "\\u%04x".format(it.code) }?.joinToString("")}/$ordinal"
        }
        assertEquals("titles whose story differs from the file's", emptyList<String>(), wrong)
    }

    /**
     * The quick look at the end of a title that runs before the regex (a library's worth of titles) never turns a mark away that the
     * regex finds: 300,000 titles made of the pieces that matter (part, pt, pt., digits, the JavaScript spaces, U+0085, separators, letters) agree.
     */
    @Test fun theQuickLookAtATitleAgreesWithTheRegexOnManyTitles() {
        val pieces = listOf("Film", " ", " ", "part", "Part", "PART", "pt", "PT.", "Pt.", "1", "2", "12", "07", "123", ":", ",", "-", "\u00a0", "\u0085", "\u2003", "\ufeff", "\n", "\t", "x", "\u00e9", "\u03a3", "p", "t", "a", "r", ".")
        val rnd = java.util.Random(158)
        var marks = 0
        repeat(300_000) { n ->
            val title = (0 until 1 + rnd.nextInt(7)).joinToString("") { pieces[rnd.nextInt(pieces.size)] }
            val regex = DailyManifest.SEQUEL_MARKER.matchEntire(title)
            val got = DailyManifest.sequelMark(movie("t", 90, title))
            if (regex == null) assertNull("title #$n ${title.map { "\\u%04x".format(it.code) }.joinToString("")}", got)
            else {
                val base = JsText.trim(regex.groupValues[1].lowercase())
                if (base.isEmpty()) assertNull(got) else { assertEquals(base, got?.base); assertEquals(regex.groupValues[2].toInt(), got?.ordinal); marks++ }
            }
        }
        assertTrue("the generator makes real marks too: $marks", marks > 1000)
    }

    @Test fun theHashAndScrambleAreTheWebEnginesBitForBit() {
        val rows = golden["hash"]!!.jsonArray
        assertTrue(rows.size >= 5)
        for (row in rows) {
            val text = row.jsonArray[0].jsonPrimitive.content
            assertEquals("hash(\"$text\")", row.jsonArray[1].jsonPrimitive.long, FilmRotation.hash(text))
            assertEquals("scramble(\"$text\")", row.jsonArray[2].jsonPrimitive.long, FilmRotation.scramble(text))
        }
    }

    @Test fun theSlicesAndOrdersAreTheWebEnginesBitForBit() {
        val pools = golden["pools"]!!.jsonArray
        assertTrue(pools.size >= 3)
        for (p in pools.map { it.jsonObject }) {
            val name = p["name"]!!.jsonPrimitive.content
            val channelId = p["channelId"]!!.jsonPrimitive.int
            val pool = p["items"]!!.jsonArray.map { r -> movie(r.jsonArray[0].jsonPrimitive.content, r.jsonArray[1].jsonPrimitive.int, r.jsonArray[2].jsonPrimitive.content) }
            val expectedL = p["L"]!!.jsonPrimitive.int
            val slices = FilmRotation.slices(pool, channelId)
            if (expectedL <= 1) {
                assertNull("$name: one slice is left as it was", slices)
            } else {
                assertEquals("$name: L", expectedL, slices?.count)
                val want = p["slices"]!!.jsonObject.mapValues { it.value.jsonPrimitive.int }
                assertEquals("$name: slices", want, slices!!.slicesById())
            }
            // The pool's own order stands in for the daily shuffle, so only the rotation shows.
            for ((day, want) in p["orders"]!!.jsonObject) {
                val got = FilmRotation.rotate(pool, slices, day.toLong()).map { it.ratingKey }
                assertEquals("$name: day $day", want.jsonArray.map { it.jsonPrimitive.content }, got)
            }
        }
    }

    // ── Where it applies ─────────────────────────────────────────────────────────────────────────

    /** The four pools of scripts/nostalgex-film-rotation-smoke.mjs (`pools()`), built the same way. */
    private fun goldenPools(): List<Triple<String, Int, List<MediaItem>>> {
        val a = (0 until 36).map { movie((5001 + it).toString(), 95 + (it * 29) % 56) }
        val b = (0 until 12).map { movie("x$it", 120) }
        val c = (0 until 60).map { movie("g-${it * 7919 % 1000}", 60 + (it % 5) * 31) }
        val d = (0 until 40).map { movie("m$it", 90 + (it % 6) * 12) }.toMutableList()
        listOf("The Long Way" to 4, "Caf\u00e9 \u00dcber" to 3, "Dune Runner" to 2, "Night Shift" to 4).forEachIndexed { s, (name, parts) ->
            for (p in 1..parts) d.add(3 + s * 9 + p, movie("saga$s-$p", 100 + p * 7, "$name: Part $p"))
        }
        d.add(movie("solo-2", 97, "Solo Quest: Part 2"))
        return listOf(Triple("a", 40, a), Triple("b", 41, b), Triple("c", 9, c), Triple("d", 44, d))
    }

    @Test fun aChannelWithAnEpisodeInItIsLeftAsItWas() {
        val pool = (0 until 40).map { movie("f$it", 120) } + MediaItem("e1", "Show", "episode", 22, 0)
        assertNull(FilmRotation.slices(pool, 9))
        assertFalse(FilmRotation.isFilmOnlyPool(pool))
        assertEquals(pool.map { it.ratingKey }, FilmRotation.rotate(pool, FilmRotation.slices(pool, 9), 20450).map { it.ratingKey })
    }

    @Test fun anItemWithNoDurationDoesNotCountAndMusicVideosRotate() {
        val films = (0 until 40).map { movie("f$it", 120) }
        assertNotNull("an episode with no duration does not stop the rotation", FilmRotation.slices(films + MediaItem("e0", "Show", "episode", 0, 0), 9))
        val clips = (0 until 400).map { movie("v$it", 4, source = "musicVideo") }
        assertNull("1600 minutes of clips: one slice, left as it was", FilmRotation.slices(clips, 73))
        val moreClips = (0 until 2200).map { movie("v$it", 4, source = "musicVideo") }
        assertEquals("8800 minutes of clips: six slices", 6, FilmRotation.slices(moreClips, 73)?.count)
    }

    @Test fun aPoolOfOneIsNeverRotated() {
        assertNull(FilmRotation.slices(listOf(movie("only", 3000)), 5))
        assertFalse(FilmRotation.isFilmOnlyPool(listOf(movie("only", 3000))))
    }

    @Test fun allThePartsOfAStoryShareOneSlice() {
        val (_, channelId, pool) = goldenPools()[3]
        val s = FilmRotation.slices(pool, channelId)!!
        val byId = s.slicesById()
        for ((story, parts) in listOf(0 to 4, 1 to 3, 2 to 2, 3 to 4)) {
            val slices = (1..parts).map { byId["saga$story-$it"] }.toSet()
            assertEquals("story $story", 1, slices.size)
        }
    }

    /**
     * A story is told by its code units, as the web engine's Map and ===: "Caf\u00e9 Noir" with the one accented letter and with an
     * "e" and a combining accent are two stories (the Apple TV compared them as one until its review). Nothing here normalises a title.
     */
    @Test fun aComposedAndADecomposedAccentAreTwoStories() {
        val composed = movie("c1", 90, "Caf\u00e9 Noir Part 1")
        val decomposed = movie("d2", 90, "Cafe\u0301 Noir Part 2")
        assertEquals("caf\u00e9 noir", DailyManifest.sequelMark(composed)!!.base)
        assertEquals("cafe\u0301 noir", DailyManifest.sequelMark(decomposed)!!.base)
        assertTrue(DailyManifest.sequelMark(composed)!!.base != DailyManifest.sequelMark(decomposed)!!.base)
        val others = (1..40).map { movie("x$it", 90, "Other Film $it") }
        // The golden file's fifth pool pins the two groups' slices; here the other half: one form of the accent is one story, in one slice.
        val oneForm = listOf(movie("c1", 90, "Caf\u00e9 Noir Part 1"), movie("c2", 90, "Caf\u00e9 Noir Part 2")) + others
        val t = FilmRotation.slices(oneForm, 50)!!
        assertEquals(t.slicesById()["c1"], t.slicesById()["c2"])
    }

    /** A title's id is "<serverID>:<ratingKey>", the ratingKey alone where there is no serverID or an empty one (the web engine's itemID, the Apple TV's compositeID). */
    @Test fun aTitleIdIsTheServerAndTheRatingKey() {
        assertEquals("abc:5001", MediaItem("5001", serverID = "abc").id)
        assertEquals("5001", MediaItem("5001", serverID = "").id)
        assertEquals("5001", MediaItem("5001").id)
    }

    /**
     * The hash text of a single film is "<channelId>|<ratingKey>", never with the server id in front: the web leaves Jellyfin and Emby items without
     * one and the Apple TV stamps one, so the same library must cut the same slices either way. The same pool with and without server ids
     * gives the same slices; they are looked up by the item, so two films that share a number on two servers are an entry each.
     */
    @Test fun theSameFilmsWithAndWithoutServerIdsCutTheSameSlices() {
        fun pool(server: String?) = (0 until 30).map { MediaItem((5001 + it).toString(), "Film $it", "movie", 120 + it % 5, 0, serverID = server) }
        val p = pool("abc")
        val with = FilmRotation.slices(p, 40)!!
        val without = FilmRotation.slices(pool(null), 40)!!
        assertEquals(without.count, with.count)
        assertEquals(without.slicesById().mapKeys { it.key }, with.slicesById().mapKeys { it.key.removePrefix("abc:") })
        // Slices follow the scrambled "40|<ratingKey>" order.
        val byId = without.slicesById()
        val byScramble = pool(null).withIndex().sortedWith(compareBy({ FilmRotation.scramble("40|${it.value.ratingKey}") }, { it.index })).map { it.value.ratingKey }
        val bySlice = byScramble.map { byId.getValue(it) }
        assertEquals("slices never go back as the scrambled order walks", bySlice.sorted(), bySlice)
        // Each item answers for itself.
        for (item in p) assertEquals(byId.getValue(item.ratingKey), with.sliceOf(item))
    }

    @Test fun twoFilmsThatShareANumberOnTwoServersShareASliceAndAreAnEntryEach() {
        val a = (1..30).map { MediaItem("$it", "A $it", "movie", 120, 0, serverID = "a") }
        val twin = a + MediaItem("1", "B 1", "movie", 120, 0, serverID = "b")
        val s = FilmRotation.slices(twin, 41)!!
        assertEquals(twin.size, s.slicesById().size)
        assertEquals(s.sliceOf(twin.first()), s.sliceOf(twin.last()))
    }

    // ── 64-bit arithmetic and the shift ──────────────────────────────────────────────────────────

    @Test fun theScrambleIs31BitsAndTheHashStaysUnder2To31() {
        for (text in listOf("", "40|5001", "62|1", "44|#\ud83c\udfac clip", "9|g-327", "x".repeat(500))) {
            assertTrue(text, FilmRotation.hash(text) in 0 until 2_147_483_647L)
            assertTrue(text, FilmRotation.scramble(text) in 0 until 2_147_483_648L)
        }
        // A hash step passes 32 bits: 2147483646 * 257 does not fit an Int, so the arithmetic is Long.
        assertTrue(2_147_483_646L * 257 > Int.MAX_VALUE)
    }

    /** `cum * L` passes 32 bits on a big pool: a channel of 9,000 films of 3 hours is 1,620,000 minutes, 1,125 days: the last slice is L - 1. */
    @Test fun aBigPoolCutsWithoutOverflow() {
        val pool = (0 until 9000).map { movie("b$it", 180) }
        val s = FilmRotation.slices(pool, 12)!!
        assertEquals(1125, s.count)
        assertEquals((0 until 1125).toSet(), s.slicesById().values.toSet())
        val perSlice = s.slicesById().values.groupingBy { it }.eachCount().values
        assertTrue("every slice holds 8 films, one more or less: ${perSlice.min()}..${perSlice.max()}", perSlice.min() >= 7 && perSlice.max() <= 9)
    }

    // ── The day number ───────────────────────────────────────────────────────────────────────────

    @Test fun everyDateIsItsOwnDayNumberAlsoWhereTheClocksChange() {
        val london = ZoneId.of("Europe/London")
        fun midnight(y: Int, m: Int, d: Int) = LocalDate.of(y, m, d).atStartOfDay(london).toEpochSecond()
        val nums = (26..30).map { FilmRotation.rotationDayNumber(midnight(2027, 3, it), london) }
        assertEquals(nums.indices.map { nums[0] + it }, nums)
        // The seeds' number floors the UTC instant of local midnight: two dates share one (why the rotation does not use it).
        val m = DailyManifest(london, InMemoryManifestStore())
        val noon = { d: Int -> LocalDateTime.of(2027, 3, d, 12, 0).atZone(london).toInstant().toEpochMilli() }
        assertEquals(m.localDayNumber(noon(28)), m.localDayNumber(noon(29)))
        // 1970-01-01 is day 0, and a zone far from UTC reads its own calendar date.
        assertEquals(0L, FilmRotation.rotationDayNumber(LocalDate.of(1970, 1, 1).atStartOfDay(ZoneId.of("UTC")).toEpochSecond(), ZoneId.of("UTC")))
        val auckland = ZoneId.of("Pacific/Auckland")
        assertEquals(LocalDate.of(2026, 12, 7).toEpochDay(), FilmRotation.rotationDayNumber(LocalDate.of(2026, 12, 7).atStartOfDay(auckland).toEpochSecond(), auckland))
    }

    // ── Whole days ───────────────────────────────────────────────────────────────────────────────

    private val ny = ZoneId.of("America/New_York")
    private val day0 = LocalDateTime.of(2026, 12, 7, 12, 0).atZone(ny).toInstant().toEpochMilli()
    private fun dayMs(n: Int) = day0 + n * 86_400_000L

    private fun engine(rotation: Boolean = true, sameDay: Boolean = true) =
        DailyManifest(ny, InMemoryManifestStore()).also { it.filmRotation = rotation; it.sameDayRule = sameDay }

    private fun packAlone(pool: List<MediaItem>, channelId: Int, days: Int, sk: String, rotation: Boolean = true, sameDay: Boolean = true): List<List<String>> {
        val m = engine(rotation, sameDay)
        val channel = ScheduleChannel(channelId)
        m.setLineup { listOf(channel to pool) }
        return (0..days).map { d -> m.getManifestBlocks(channel, pool, dayMs(d), sk).map { it.item.ratingKey } }
    }

    @Test fun aloneADayOpensFromTodaysSliceAndNoFilmAirsTwice() {
        val (_, channelId, pool) = goldenPools()[0]
        val days = packAlone(pool, channelId, 5, "rot-alone")
        val r = FilmRotation.slices(pool, channelId)!!
        days.forEachIndexed { n, keys ->
            assertEquals("day $n: no film twice", keys.size, keys.toSet().size)
            val want = Math.floorMod(java.time.Instant.ofEpochMilli(dayMs(n)).atZone(ny).toLocalDate().toEpochDay(), r.count.toLong()).toInt()
            assertEquals("day $n opens from today's slice", want, r.slicesById()[keys[0]])
        }
    }

    @Test fun aloneNoFilmComesBackWithinLMinusOneDays() {
        for (idx in listOf(0, 2, 3)) {
            val (name, channelId, pool) = goldenPools()[idx]
            val l = FilmRotation.slices(pool, channelId)!!.count
            val days = packAlone(pool, channelId, 40, "promise-$idx")
            val last = HashMap<String, Int>()
            var shortest = Int.MAX_VALUE
            days.forEachIndexed { n, keys -> for (k in keys) { last[k]?.let { shortest = minOf(shortest, n - it) }; last[k] = n } }
            assertTrue("$name (L $l): shortest gap $shortest", shortest >= l - 1)
        }
    }

    @Test fun aMixedChannelAndAChannelOfOneSliceArePackedAsTheyWere() {
        val (_, _, pool) = goldenPools()[0]
        val eps = (0 until 6).map { MediaItem("e$it", "Show $it", "episode", 22, 0, seTag = "S01E0${it + 1}", showKey = "s1") }
        val mixed = pool + eps
        assertEquals("a mixed channel is packed as it was", packAlone(mixed, 43, 3, "mixed-off", rotation = false, sameDay = false), packAlone(mixed, 43, 3, "mixed-on"))
        assertNull(FilmRotation.slices(mixed, 43))
        val small = goldenPools()[1]
        assertEquals("a channel of one slice is packed as it was", packAlone(small.third, 41, 3, "small-off", rotation = false, sameDay = false), packAlone(small.third, 41, 3, "small-on"))
    }

    /**
     * A mixed channel that shares every one of its films with a film channel: the film channel is first in the lineup, so the mixed
     * channel packs against its day. With both switches on it airs the day it airs with both off: episodes are not pushed ahead of
     * the films the other channel has on (the same-day rule is for film-only channels). The first day only: from the second on the
     * film channel itself avoids the films the mixed channel's night run-over has on, and the mixed channel packs against that.
     */
    @Test fun aMixedChannelSharingAllItsFilmsWithAFilmChannelAirsTheSameDayWithBothSwitchesOnAndOff() {
        val shared = (0 until 6).map { movie("sh$it", 120) }       // 720 minutes: one slice, so the film channel is not rotated
        val eps = (0 until 20).map { MediaItem("se$it", "Show ${it % 4}", "episode", 30, 0, seTag = "S01E%02d".format(it + 1), showKey = "s${it % 4}") }
        val mixed = shared + eps
        fun run(on: Boolean, sk: String): List<String> {
            val m = engine(on, on)
            val film = ScheduleChannel(50)
            val mix = ScheduleChannel(51)
            m.setLineup { listOf(film to shared, mix to mixed) }
            return m.getManifestBlocks(mix, mixed, dayMs(0), sk).map { "${it.item.ratingKey}@${it.startSec}" }
        }
        assertEquals(run(false, "mixed-share-off"), run(true, "mixed-share-on"))
        val keys = run(true, "mixed-share-on2")
        assertTrue("the mixed channel still airs films, not only episodes: ${keys.count { it.startsWith("sh") }} of ${keys.size}", keys.count { it.startsWith("sh") }.toDouble() / keys.size > 0.15)
    }

    @Test fun theSwitchesAreInTheDaysFingerprintAndAddNothingWhenBothAreOn() {
        val pool = (0 until 10).map { movie("f$it", 100) }
        val both = DailyManifest.poolFingerprint(pool)
        assertEquals(both, DailyManifest.poolFingerprint(pool, switches = FilmSwitches.ON))
        assertNotEquals(both, DailyManifest.poolFingerprint(pool, switches = FilmSwitches(rotation = false, sameDay = true)))
        assertNotEquals(both, DailyManifest.poolFingerprint(pool, switches = FilmSwitches(rotation = true, sameDay = false)))
        assertEquals("|rot=off|sd=off", FilmSwitches(false, false).fingerprintSuffix)
        assertEquals("", FilmSwitches.ON.fingerprintSuffix)
    }

    @Test fun aPoolListedAgainWithTheSameItemsKeepsItsSlicesAndOtherItemsCutThemAgain() {
        val pool = (0 until 40).map { movie("m$it", 100 + it % 5) }
        val m = DailyManifest(ny, InMemoryManifestStore())
        val a = m.slicesFor(pool, 7)!!
        assertSame("the same list", a, m.slicesFor(pool, 7))
        assertSame("a new list of the same items in the same order (a filtered pool every pack)", a, m.slicesFor(pool.filter { true }, 7))
        assertEquals(1, m.cachedSliceCount())
        val reordered = m.slicesFor(pool.reversed(), 7)!!
        assertNotSame("the same items in another order are cut again", a, reordered)
        val read = pool.map { it.copy() }
        assertNotSame("a library read again makes new items and is cut again", reordered, m.slicesFor(read, 7))
        assertEquals("one entry per channel", 1, m.cachedSliceCount())
        assertNull("a pool of shows under two days of films gets no slices", m.slicesFor(listOf(movie("x", 90)), 7))
        assertEquals("and keeps nothing", 0, m.cachedSliceCount())
    }

    @Test fun theSliceCacheIsEmptiedWithTheStoredDaysAndOnRelease() {
        val pool = (0 until 40).map { movie("m$it", 100 + it % 5) }
        val m = DailyManifest(ny, InMemoryManifestStore())
        m.slicesFor(pool, 1); m.slicesFor(pool, 2)
        assertEquals(2, m.cachedSliceCount())
        m.clearManifests("anything")
        assertEquals(0, m.cachedSliceCount())
        m.slicesFor(pool, 1)
        m.clearSlices()
        assertEquals(0, m.cachedSliceCount())
    }

    @Test fun aDayStoredUnderSchema5IsPackedAgain() {
        val (_, channelId, pool) = goldenPools()[0]
        val store = InMemoryManifestStore()
        val m = DailyManifest(ny, store)
        val channel = ScheduleChannel(channelId)
        m.setLineup { listOf(channel to pool) }
        val fresh = m.getManifestBlocks(channel, pool, dayMs(0), "schema").map { it.item.ratingKey }
        val key = store.keys().first { "schema_${channelId}_" in it }
        val text = store.get(key)!!
        assertTrue("a stored day carries schema 6", "\"schemaVersion\":6" in text.replace(" ", ""))
        // Change the stored blocks first, so a stored day that is read back differs from a fresh one.
        val first = fresh[0]
        val other = pool.map { it.ratingKey }.first { it != first && it !in fresh }
        val changed = Regex("\"ratingKey\"\\s*:\\s*\"" + Regex.escape(first) + "\"").replace(text, "\"ratingKey\":\"$other\"")
        assertNotEquals("the stored text was changed", text, changed)
        fun read(stored: String): List<String> {
            store.set(key, stored)
            return DailyManifest(ny, store).also { it.setLineup { listOf(channel to pool) } }.getManifestBlocks(channel, pool, dayMs(0), "schema").map { it.item.ratingKey }
        }
        val readBack = read(changed)
        assertEquals("a schema 6 day is read back as stored (control)", other, readBack[0])
        val asSchema5 = changed.replace("\"schemaVersion\":6", "\"schemaVersion\":5").replace("\"schemaVersion\": 6", "\"schemaVersion\": 5")
        assertNotEquals(changed, asSchema5)
        assertEquals("a schema 5 day is replaced by a fresh pack", fresh, read(asSchema5))
    }

    /** Two channels with most of their films in common air fewer of one film on both in a day with the same-day rule on, and each still has a full day. */
    @Test fun theSameDayRuleKeepsSharedFilmsOffTwoChannelsAndEveryChannelFull() {
        val films = (0 until 60).map { movie("d$it", 100 + (it % 7) * 9) }
        fun lineupDay(sameDay: Boolean, sk: String): Pair<List<List<String>>, Int> {
            val lineup = listOf(20 to films.subList(0, 45), 21 to films.subList(5, 50), 22 to films.subList(10, 55), 23 to films.subList(15, 60))
            val m = engine(rotation = false, sameDay = sameDay)
            m.setLineup { lineup.map { (id, p) -> ScheduleChannel(id) to p } }
            val day = lineup.map { (id, p) -> m.getManifestBlocks(ScheduleChannel(id), p, dayMs(0), sk).map { it.item.ratingKey } }
            val count = HashMap<String, Int>()
            for (keys in day) for (k in keys) count.merge(k, 1, Int::plus)
            return day to count.values.count { it > 1 }
        }
        val (_, doubledOff) = lineupDay(false, "sd-off")
        val (dayOn, doubledOn) = lineupDay(true, "sd-on")
        assertTrue("off $doubledOff, on $doubledOn", doubledOn < doubledOff)
        assertTrue(dayOn.all { it.size >= 10 })
    }
}
