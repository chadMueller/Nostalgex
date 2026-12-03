package com.muellhaus.nostalgex

import com.muellhaus.nostalgex.engine.Enrichment
import com.muellhaus.nostalgex.engine.EnrichmentService.CacheRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The enrichment file cache's format bump (N-094): rows are kept by type and number, and a file from before is not read. */
class EnrichmentFileCacheTest {
    private fun tempFile(): File = File.createTempFile("enrichment", ".json").also { it.deleteOnExit() }

    @Test fun aFilmAndAShowWithOneNumberAreTwoRowsAndSurviveAReload() {
        val file = tempFile()
        val film = CacheRow("603", "movie", 1000, Enrichment(keywords = listOf("f"), tmdbID = "603", mediaType = "movie"))
        val show = CacheRow("603", "tv", 1000, Enrichment(keywords = listOf("s"), tmdbID = "603", mediaType = "tv"))
        FileCache(file).putMany(listOf(film, show))
        val got = FileCache(file).getMany(listOf("movie:603", "tv:603", "movie:604"))
        assertEquals(listOf("movie:603", "tv:603"), got.keys.sorted())
        assertEquals(listOf("f"), got.getValue("movie:603").record!!.keywords)
        assertEquals(listOf("s"), got.getValue("tv:603").record!!.keywords)
    }

    @Test fun aSavedMissKeepsItsTypeSoItIsOnlyAMissForThatType() {
        val file = tempFile()
        FileCache(file).putMany(listOf(CacheRow("9", "movie", 5, null)))
        val cache = FileCache(file)
        assertNull(cache.getMany(listOf("movie:9")).getValue("movie:9").record)
        assertTrue("the show with that number was never a miss", cache.getMany(listOf("tv:9")).isEmpty())
    }

    @Test fun aFileInTheOldFormatIsNotReadAndIsRewrittenInTheNewOne() {
        val file = tempFile()
        // Format 1: rows by the bare number, so a film's row could stand in for a show's.
        file.writeText("""{"format":1,"rows":{"603":{"savedAtMs":1000,"record":{"keywords":["old"],"tmdbID":"603","mediaType":"movie"}}}}""")
        val cache = FileCache(file)
        assertTrue(cache.getMany(listOf("603", "movie:603", "tv:603")).isEmpty())
        cache.putMany(listOf(CacheRow("1", "tv", 7, Enrichment(tmdbID = "1", mediaType = "tv"))))
        val text = file.readText()
        assertTrue(text, text.contains("\"format\":2"))
        assertTrue("the old row is gone", !text.contains("old"))
        assertEquals(listOf("tv:1"), FileCache(file).getMany(listOf("tv:1", "movie:603")).keys.toList())
    }
}
