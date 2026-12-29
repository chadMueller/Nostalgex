package com.muellhaus.nostalgex.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * MY COLLECTIONS holds everything that is not a franchise (Chad, 2026-12-28), as the Apple TV's CollectionClassifier:
 * the three franchise tests need 2+ films that are also most of the collection's films, a holiday list is the viewer's
 * own, "marvel" and "mcu" are known names, and a switch is saved by collection id so it survives a change of group.
 * The shared goldens (scripts/franchise-lineup-golden.json, scripts/franchise-golden.json) pin the Apple TV's answers;
 * these are the edges around them.
 */
class MyCollectionsRuleTest {
    private fun film(key: String, title: String, fid: Double? = null) =
        MediaItem(ratingKey = key, title = title, type = "movie", duration = 100, serverID = "srv", enrichment = fid?.let { Enrichment(franchiseID = it) })

    /** Titles with no word in common, so the repeated-word rule has nothing to read. */
    private val unrelated = listOf("Alpha", "Bravo", "Casablanca", "Fargo", "Gladiator", "Heat", "Memento", "Psycho", "Rocky", "Vertigo")

    private fun classify(name: String, items: List<MediaItem>) = CollectionClassifier.classify(name, items)

    @Test fun mostMeansTwoAndSixtyPercent() {
        assertTrue(CollectionClassifier.isMost(2, 3))   // 10 >= 9
        assertFalse(CollectionClassifier.isMost(2, 4))  // 10 < 12
        assertTrue(CollectionClassifier.isMost(3, 5))   // 15 >= 15
        assertFalse(CollectionClassifier.isMost(1, 1))
        assertFalse(CollectionClassifier.isMost(2, 0))
        assertTrue(CollectionClassifier.isMost(2, 2))
    }

    @Test fun twoFilmsOfOneSeriesInABigMixedListAreNotAFranchise() {
        val mixed = listOf(film("1", unrelated[0], 10.0), film("2", unrelated[1], 10.0)) + (3..8).map { film("$it", unrelated[it], it * 100.0) }
        assertEquals(CollectionCategory.CUSTOM, classify("4K", mixed))
        val series = (1..3).map { film("$it", unrelated[it], 10.0) } + listOf(film("9", unrelated[9], 5.0))
        assertEquals(CollectionCategory.FRANCHISES, classify("4K", series))
    }

    @Test fun theCollectionNameInTwoTitlesOfManyIsNotEnough() {
        val titles = listOf("Wick One", "Wick Two") + (2..7).map { unrelated[it] }
        assertEquals(CollectionCategory.CUSTOM, classify("Wick", titles.mapIndexed { i, t -> film("$i", t) }))
        assertEquals(CollectionCategory.FRANCHISES, classify("Wick", listOf("Wick One", "Parabellum Wick", unrelated[3]).mapIndexed { i, t -> film("$i", t) }))
    }

    @Test fun aHolidayListIsMyCollectionsUnlessItsFilmsAreASeries() {
        val repeating = listOf("Christmas Vacation", "Christmas Carol", "Christmas Story").mapIndexed { i, t -> film("$i", t) }
        for (name in listOf("Christmas", "Halloween Movies", "Holiday Classics 2024", "Family Christmas Favorites", "Valentine's Day", "New Years Eve Movies", "Christmas Collection")) {
            assertEquals(name, CollectionCategory.CUSTOM, classify(name, repeating))
        }
        // Other words in the name, so not a holiday list by name.
        assertFalse(CollectionClassifier.isHolidayList("a christmas story"))
        assertFalse(CollectionClassifier.isHolidayList("the santa clause"))
        assertFalse(CollectionClassifier.isHolidayList("movies"))
        // Enriched films that are a series stay a franchise even under a holiday name.
        val series = (1..3).map { film("$it", "Santa Film $it", 77.0) }
        assertEquals(CollectionCategory.FRANCHISES, classify("Christmas", series))
    }

    @Test fun marvelAndMcuAreKnownNames() {
        val scattered = (1..6).map { film("$it", "Film $it", it * 10.0) }
        assertEquals(CollectionCategory.FRANCHISES, classify("Marvel", scattered))
        assertEquals(CollectionCategory.FRANCHISES, classify("MCU Phase 1", scattered))
    }

    @Test fun aSwitchedOnCollectionStaysOnWhenItChangesGroupAndNothingNewComesOn() {
        val series = (1..3).map { film("s$it", unrelated[it], 10.0) }
        val mixed = listOf(film("m1", unrelated[0], 10.0), film("m2", unrelated[1], 10.0)) + (3..8).map { film("m$it", unrelated[it], it * 100.0) }
        fun build(items: List<MediaItem>, enabled: Set<String>) = Collections.buildCandidates(
            listOf(ServerCollection("srv:decade", "Decade", items.map { it.ratingKey }, "srv"), ServerCollection("srv:holiday", "Holiday", items.map { it.ratingKey }, "srv")),
            Collections.indexLibrary(items) { it.serverID!! },
            Collections.Context(enabledKeys = enabled, classify = true),
        )
        val saved = setOf("srv:decade")
        val before = build(series, saved)
        assertEquals(CollectionCategory.FRANCHISES, before.first { it.id == "srv:decade" }.category)
        val after = build(mixed, saved)
        assertEquals(CollectionCategory.CUSTOM, after.first { it.id == "srv:decade" }.category)
        assertTrue(after.first { it.id == "srv:decade" }.enabled)
        assertFalse(after.first { it.id == "srv:holiday" }.enabled)
        assertFalse(before.first { it.id == "srv:holiday" }.enabled)
    }
}
