package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * I-159: a refresh that lost a show or a library must not replace a good saved guide with a smaller one. What the gaps name is
 * carried from the saved copy, in the place it had; nothing else is.
 */
class ScanCarryTest {
    private val url = "http://s1"
    private fun film(k: String, u: String = url) = MediaItem(k, title = k, type = "movie", serverUrl = u)
    private fun ep(k: String, show: String, u: String = url) = MediaItem(k, title = "Show $show", type = "episode", showKey = show, serverUrl = u, librarySource = "tv")
    private fun keys(l: List<MediaItem>) = l.map { it.ratingKey }

    @Test fun aReadWithNoGapsIsReturnedAsItIs() {
        val read = listOf(film("a"))
        assertSame(read, ScanCarry.merge(listOf(film("a"), film("b")), read, ScanGaps()))
    }

    @Test fun aFailedShowKeepsItsSavedEpisodesWhereTheyWere() {
        val saved = listOf(ep("e1", "s1"), ep("e2", "s1"), ep("e3", "s2"), ep("e4", "s2"), ep("e5", "s3"))
        // s2 failed: the read has s1 and s3 only.
        val read = listOf(ep("e1", "s1"), ep("e2", "s1"), ep("e5", "s3"))
        val gaps = ScanGaps().apply { show(url, "s2", "Show s2") }
        assertEquals(listOf("e1", "e2", "e3", "e4", "e5"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aFailedShowAtTheStartGoesFirst() {
        val saved = listOf(ep("e1", "s1"), ep("e2", "s2"))
        val read = listOf(ep("e2", "s2"))
        val gaps = ScanGaps().apply { show(url, "s1", "Show s1") }
        assertEquals(listOf("e1", "e2"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun anEpisodeTheServerNoLongerListsIsNotCarriedWhenItsShowReadFine() {
        val saved = listOf(ep("e1", "s1"), ep("e2", "s1"), ep("e3", "s2"))
        // s1 read without e2 (removed on the server); s2 failed.
        val read = listOf(ep("e1", "s1"))
        val gaps = ScanGaps().apply { show(url, "s2", "Show s2") }
        assertEquals(listOf("e1", "e3"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aNewEpisodeInTheReadIsKeptAndTheFailedShowStaysBehindItsNeighbour() {
        val saved = listOf(ep("e1", "s1"), ep("e3", "s2"))
        val read = listOf(ep("e1", "s1"), ep("e1b", "s1"))
        val gaps = ScanGaps().apply { show(url, "s2", "Show s2") }
        assertEquals(listOf("e1", "e3", "e1b"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aFailedLibraryKeepsTheSavedItemsOfItsKindFromThatServerOnly() {
        val saved = listOf(film("m1"), film("m2"), ep("e1", "s1"), film("o1", "http://s2"))
        // The film library failed: the read has the episodes and the other server's film.
        val read = listOf(ep("e1", "s1"), film("o1", "http://s2"))
        val gaps = ScanGaps().apply { section(url, "1", "Movies", "movie") }
        assertEquals(listOf("m1", "m2", "e1", "o1"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aFailedShowLibraryKeepsItsSavedEpisodes() {
        val saved = listOf(film("m1"), ep("e1", "s1"), ep("e2", "s2"))
        val read = listOf(film("m1"))
        val gaps = ScanGaps().apply { section(url, "2", "TV", "tv") }
        assertEquals(listOf("m1", "e1", "e2"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aLibraryThatCameBackShortKeepsTheSavedItemsItDidNotReturnAndNotTheOnesItDid() {
        val saved = listOf(film("m1"), film("m2"), film("m3"))
        val read = listOf(film("m1"), film("m2"))
        val gaps = ScanGaps().apply { section(url, "1", "Movies", "movie") }
        assertEquals(listOf("m1", "m2", "m3"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aServerThatWasNotReadKeepsEverythingSavedOfIt() {
        val saved = listOf(film("a1"), film("b1", "http://s2"), film("a2"))
        val read = listOf(film("b1", "http://s2"))
        val gaps = ScanGaps().apply { server(url) }
        assertEquals(listOf("a1", "b1", "a2").sorted(), keys(ScanCarry.merge(saved, read, gaps)).sorted())
        assertEquals(setOf("a1", "a2", "b1"), keys(ScanCarry.merge(saved, read, gaps)).toSet())
    }

    @Test fun aServerThatMovedKeepsItsCarriedItemsUnderTheNewAddress() {
        // The server is its id: the read is at the new address, the saved copy has the old one, and they are one server.
        fun at(u: String, k: String, show: String) = ep(k, show, u).copy(serverID = "mach-a")
        val saved = listOf(at("http://old", "e1", "s1"), at("http://old", "e2", "s2"))
        val read = listOf(at("http://new", "e1", "s1"))
        val gaps = ScanGaps().apply { moved("mach-a", "http://new", "tok"); show("mach-a", "s2", "Show s2") }
        val merged = ScanCarry.merge(saved, read, gaps)
        assertEquals(listOf("e1", "e2"), keys(merged))
        assertEquals(listOf("http://new", "http://new"), merged.map { it.serverUrl })
        assertEquals("tok", merged[1].serverToken)
    }

    @Test fun twoServersThatNumberTheirTitlesAlikeAreNeverMixed() {
        // Both servers have a show "7" and an episode "e1"; server B's show failed. Only B's saved episodes are carried, and A's read episode is not taken for B's.
        fun on(id: String, u: String, k: String, show: String) = ep(k, show, u).copy(serverID = id)
        val saved = listOf(on("mach-a", "http://a", "e1", "7"), on("mach-b", "http://b", "e1", "7"), on("mach-b", "http://b", "e2", "7"))
        val read = listOf(on("mach-a", "http://a", "e1", "7"))
        val gaps = ScanGaps().apply { show("mach-b", "7", "Show 7") }
        val merged = ScanCarry.merge(saved, read, gaps)
        assertEquals(listOf("mach-a:e1", "mach-b:e1", "mach-b:e2"), merged.map { it.id })
        // The same with A's show failed: B's read is not touched.
        val gapsA = ScanGaps().apply { show("mach-a", "7", "Show 7") }
        val readB = listOf(on("mach-b", "http://b", "e1", "7"))
        assertEquals(listOf("mach-a:e1", "mach-b:e1"), ScanCarry.merge(saved.take(2), readB, gapsA).map { it.id })
    }

    @Test fun aServerReachedOnAnotherAddressThanTheSavedCopyHadStillHasItsItemsCarried() {
        // No move was seen during this scan: the saved items carry the address of before, the read the one of now. Same server id.
        val saved = listOf(ep("e1", "s1", "http://home").copy(serverID = "mach-a"), ep("e2", "s2", "http://home").copy(serverID = "mach-a"))
        val read = listOf(ep("e1", "s1", "https://away").copy(serverID = "mach-a"))
        val gaps = ScanGaps().apply { show("mach-a", "s2", "Show s2") }
        assertEquals(listOf("e1", "e2"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aFailedMusicVideoLibraryHoldsOnToMusicVideosAndNotToDeletedFilms() {
        fun clip(k: String) = MediaItem(k, title = k, type = "movie", serverUrl = url, librarySource = "musicVideo")
        val saved = listOf(film("m1"), film("m2"), clip("c1"), clip("c2"))
        // The music video library failed; the film library read, and m2 was deleted on the server.
        val read = listOf(film("m1"), clip("c1"))
        val gaps = ScanGaps().apply { section(url, "5", "Music Videos", "musicVideo") }
        assertEquals(listOf("m1", "c1", "c2"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aFailedFilmLibraryAlsoHoldsOnToTheShortMusicTaggedFilmsItMayHold() {
        fun clip(k: String) = MediaItem(k, title = k, type = "movie", serverUrl = url, librarySource = "musicVideo")
        val saved = listOf(film("m1"), clip("c1"), ep("e1", "s1"))
        val read = listOf(ep("e1", "s1"))
        val gaps = ScanGaps().apply { section(url, "1", "Films", "movie") }
        assertEquals(listOf("m1", "c1", "e1"), keys(ScanCarry.merge(saved, read, gaps)))
    }

    @Test fun aLibraryThatCameBackShortWithItemsIsNotMissingWhateverIsSaved() {
        val gaps = ScanGaps().apply { section(url, "1", "Films", "movie", partial = true) }
        assertEquals(0, gaps.missingSections)
        assertFalse(gaps.isEmpty)
        // With nothing saved to stand in for it, it is still not a missing library.
        assertEquals(0, ScanCarry.mergeWithMissing(emptyList(), listOf(film("m1")), gaps).missing.missingSections)
    }

    @Test fun aShowThatCameBackShortWithEpisodesIsNotMissingWhateverIsSaved() {
        val gaps = ScanGaps().apply { show(url, "s1", "Show s1", partial = true) }
        assertEquals(0, gaps.missingShows)
        assertFalse(gaps.isEmpty)
        // With nothing saved to stand in for it, it is still not a missing show, and it stays partial.
        val merged = ScanCarry.mergeWithMissing(emptyList(), listOf(ep("e1", "s1")), gaps)
        assertEquals(0, merged.missing.missingShows)
        // Its saved episodes the read did not bring back are carried while it is held.
        val saved = listOf(ep("e1", "s1"), ep("e2", "s1"))
        assertTrue(keys(ScanCarry.merge(saved, listOf(ep("e1", "s1")), gaps)) == listOf("e1", "e2"))
    }

    @Test fun aShortShowWithNoSavedEpisodesToCarryKeepsItsPartialMarkInWhatIsStillMissing() {
        val saved = listOf(ep("e1", "s2"))
        val gaps = ScanGaps().apply { show(url, "s1", "Show s1", partial = true); show(url, "s2", "Show s2") }
        val merged = ScanCarry.mergeWithMissing(saved, listOf(ep("e9", "s1")), gaps)
        // s2 failed and its saved episode is carried; s1 has nothing saved, stays listed as short, not as missing.
        assertEquals(listOf(ScanGaps.Show(url, "s1", "Show s1", partial = true)), merged.missing.missedShows())
        assertEquals(0, merged.missing.missingShows)
    }

    @Test fun nothingIsCarriedWhenTheSavedCopyHasNothingTheGapsName() {
        val saved = listOf(film("m1"))
        val read = listOf(film("m1"))
        val gaps = ScanGaps().apply { show(url, "gone", "Gone") }
        assertSame(read, ScanCarry.merge(saved, read, gaps))
    }

    @Test fun twoMissedShowsInARowKeepTheirOrder() {
        val saved = listOf(ep("e1", "s1"), ep("e2", "s2"), ep("e3", "s3"), ep("e4", "s4"))
        val read = listOf(ep("e1", "s1"), ep("e4", "s4"))
        val gaps = ScanGaps().apply { show(url, "s2", "a"); show(url, "s3", "b") }
        assertTrue(keys(ScanCarry.merge(saved, read, gaps)) == listOf("e1", "e2", "e3", "e4"))
    }

    // Item 7 of the review: the header counts only what the guide really lacks.
    @Test fun aShowWhoseSavedEpisodesWereKeptIsNotMissing() {
        val saved = listOf(ep("e1", "s1"), ep("e2", "s2"))
        val read = listOf(ep("e1", "s1"))
        val gaps = ScanGaps().apply { show(url, "s2", "Show s2") }
        val merged = ScanCarry.mergeWithMissing(saved, read, gaps)
        assertEquals(listOf("e1", "e2"), keys(merged.items))
        assertTrue(merged.missing.isEmpty)
    }

    @Test fun aShowTheSavedGuideNeverHadIsStillMissing() {
        val saved = listOf(ep("e1", "s1"))
        val read = listOf(ep("e1", "s1"))
        val gaps = ScanGaps().apply { show(url, "new", "New Show") }
        val merged = ScanCarry.mergeWithMissing(saved, read, gaps)
        assertEquals(listOf(ScanGaps.Show(url, "new", "New Show")), merged.missing.missedShows())
    }

    @Test fun aLibraryWhoseSavedTitlesWereKeptIsNotMissingButOneWithNoSavedTitlesIs() {
        val saved = listOf(film("m1"), film("m2"))
        val read = listOf(ep("e1", "s1"))
        val gaps = ScanGaps().apply { section(url, "1", "Films", "movie"); section(url, "9", "Docs", "tv") }
        val merged = ScanCarry.mergeWithMissing(saved, read, gaps)
        assertEquals(listOf("e1", "m1", "m2").sorted(), keys(merged.items).sorted())
        // Films were carried; the TV library had nothing saved to stand in for it.
        assertEquals(listOf("9"), merged.missing.sections().map { it.key })
    }

    @Test fun withNothingSavedEverythingThatFailedIsMissing() {
        val gaps = ScanGaps().apply { show(url, "s2", "Show s2"); section(url, "1", "Films", "movie"); server("http://s2") }
        val merged = ScanCarry.mergeWithMissing(emptyList(), listOf(film("m1")), gaps)
        assertEquals(1, merged.missing.missingShows)
        assertEquals(1, merged.missing.missingSections)
        assertEquals(1, merged.missing.missingServers)
    }

    @Test fun aServerNotReadIsNotMissingWhenItsSavedItemsWereKept() {
        val saved = listOf(film("a1", "http://s1"), film("b1", "http://s2"))
        val read = listOf(film("a1", "http://s1"))
        val gaps = ScanGaps().apply { server("http://s2") }
        assertTrue(ScanCarry.mergeWithMissing(saved, read, gaps).missing.isEmpty)
    }
}
