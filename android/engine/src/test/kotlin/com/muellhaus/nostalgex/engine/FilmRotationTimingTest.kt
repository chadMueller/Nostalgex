package com.muellhaus.nostalgex.engine

import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * What FILM ROTATION and the SAME-DAY RULE cost to pack one day for a whole lineup: a made-up library of 50,000 items (30,000
 * films, 20,000 episodes of 500 shows) and 96 channels (60 of films, 36 of shows with a few films) whose pools overlap heavily,
 * a film on about 4 or 5 film channels. Packed with both switches off (what every build before aired), rotation only, and both.
 *
 * Off by default (a timing check does not belong in the suite): NX_TIMING=1 runs it, NX_TIMING_OUT=/path also writes the lines to a file.
 *
 *     NX_TIMING=1 ./gradlew :engine:cleanTest :engine:test --tests '*FilmRotationTimingTest*'
 */
class FilmRotationTimingTest {
    private val zone = ZoneId.of("America/New_York")
    private val dayMs = LocalDateTime.of(2026, 12, 7, 12, 0).atZone(zone).toInstant().toEpochMilli()

    private class Library(val films: List<MediaItem>, val episodes: List<MediaItem>) { val size get() = films.size + episodes.size }

    private fun library(): Library {
        val films = (0 until 30_000).map { i ->
            // Every 100th film is the second part of a story (a sequel mark), so the sequel path runs on a library's worth.
            val title = if (i % 100 == 99) "Saga ${i / 100} Part 2" else if (i % 100 == 98) "Saga ${i / 100} Part 1" else "Film $i"
            MediaItem("f$i", title, "movie", 80 + (i * 37) % 91, if (i % 40 == 0) 1_800_000_000L - i else 1_500_000_000L, exactDurationSeconds = (80 + (i * 37) % 91) * 60.0 + (i % 50))
        }
        val episodes = (0 until 20_000).map { i ->
            val show = i / 40
            MediaItem("e$i", "Show $show", "episode", 22 + (show % 3) * 11, 1_500_000_000L, seTag = "S%02dE%02d".format(1 + (i % 40) / 20, 1 + i % 20), showKey = "show$show")
        }
        return Library(films, episodes)
    }

    private fun lineup(lib: Library): List<Pair<ScheduleChannel, List<MediaItem>>> {
        val out = ArrayList<Pair<ScheduleChannel, List<MediaItem>>>()
        for (c in 0 until 96) {
            val id = 100 + c
            val pool = if (c < 60) {
                val p = 3 + (c * 7) % 10                            // 3% to 12% of the films
                lib.films.filterIndexed { i, _ -> (i * 31 + c * 17) % 100 < p }
            } else {
                val p = 2 + (c * 5) % 11                            // 2% to 12% of the episodes, and a few films
                lib.episodes.filterIndexed { i, _ -> (i * 29 + c * 13) % 100 < p } + lib.films.filterIndexed { i, _ -> (i * 31 + c * 17) % 100 < 2 }
            }
            out += ScheduleChannel(id, isPremiereChannel = c == 5, gated = c == 7) to pool
        }
        return out
    }

    private fun median(l: List<Double>) = l.sorted()[l.size / 2]

    @Test fun packingOneDayForTheWholeLineup() {
        assumeTrue("set NX_TIMING=1", System.getenv("NX_TIMING") == "1")
        val lib = library()
        val lineup = lineup(lib)
        val memberships = lineup.sumOf { it.second.size }
        val filmChannels = lineup.count { FilmRotation.isFilmOnlyPool(it.second) }
        val rotating = lineup.count { FilmRotation.slices(it.second, it.first.id) != null }
        val lines = ArrayList<String>()
        lines += "library ${lib.size} items, ${lineup.size} channels ($filmChannels film-only, $rotating rotating), $memberships pool entries, " +
            "pools ${lineup.minOf { it.second.size }}..${lineup.maxOf { it.second.size }}"
        val modes = listOf(Triple("off", false, false), Triple("rotation only", true, false), Triple("both", true, true))
        val times = modes.associate { it.first to ArrayList<Double>() }
        // The next day on the same engine: the pools are the same lists, so a rotating channel's slices are already cut.
        val nextTimes = modes.associate { it.first to ArrayList<Double>() }
        var airings = HashMap<String, Int>()
        for (run in 0 until 7) {
            for ((name, rotation, sameDay) in modes) {
                val m = DailyManifest(zone, InMemoryManifestStore())
                m.filmRotation = rotation
                m.sameDayRule = sameDay
                m.setLineup { lineup }
                val t0 = System.nanoTime()
                val blocks = m.getManifestBlocks(lineup[0].first, lineup[0].second, dayMs, "timing")
                val ms = (System.nanoTime() - t0) / 1e6
                if (run >= 2) times.getValue(name) += ms     // the first two runs warm the JIT
                val t1 = System.nanoTime()
                m.getManifestBlocks(lineup[0].first, lineup[0].second, dayMs + 86_400_000L, "timing")
                if (run >= 2) nextTimes.getValue(name) += (System.nanoTime() - t1) / 1e6
                if (run == 6) airings[name] = blocks.size
            }
        }
        // What the slices cost on their own: every channel's, once.
        val s0 = System.nanoTime()
        for ((c, pool) in lineup) FilmRotation.slices(pool, c.id)
        val sliceMs = (System.nanoTime() - s0) / 1e6
        val off = median(times.getValue("off"))
        for ((name, _, _) in modes) {
            val t = times.getValue(name)
            lines += "packing one day, $name: median %.0f ms (%.2fx off), runs %s".format(median(t), median(t) / off, t.joinToString(",") { "%.0f".format(it) })
        }
        val offNext = median(nextTimes.getValue("off"))
        for ((name, _, _) in modes) {
            val t = nextTimes.getValue(name)
            lines += "packing the next day, $name: median %.0f ms (%.2fx off), runs %s".format(median(t), median(t) / offNext, t.joinToString(",") { "%.0f".format(it) })
        }
        lines += "slices alone for every channel, warm: %.1f ms".format(sliceMs)
        println(lines.joinToString("\n"))
        System.getenv("NX_TIMING_OUT")?.let { File(it).writeText(lines.joinToString("\n") + "\n") }
    }
}
