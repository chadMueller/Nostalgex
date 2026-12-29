package com.muellhaus.nostalgex

import com.muellhaus.nostalgex.engine.MediaItem
import kotlinx.serialization.json.Json
import kotlinx.serialization.encodeToString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** A saved library from before items carried their server countries is read again, not used as it is. */
class LibraryStoreFormatTest {
    @get:Rule val tmp = TemporaryFolder()

    private val item = MediaItem("k", countries = listOf("United Kingdom"))

    @Test fun aLibrarySavedBeforeItemsCarriedCountriesIsNotUsed() {
        val dir = tmp.newFolder()
        val json = Json { explicitNulls = false }
        File(dir, "library.json").writeText("""{"format":10,"servers":[],"items":[${json.encodeToString(item)}]}""")
        assertNull(LibraryStore(dir).load(emptyList()))
    }

    @Test fun aLibrarySavedNowComesBackWithItsCountries() {
        val dir = tmp.newFolder()
        val store = LibraryStore(dir)
        store.save(emptyList(), listOf(item), emptyList())
        val back = store.load(emptyList())
        assertNotNull(back)
        assertEquals(listOf("United Kingdom"), back!!.items.single().countries)
    }
}
