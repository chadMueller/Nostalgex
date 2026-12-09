package com.muellhaus.nostalgex

import com.muellhaus.nostalgex.LocalPlexSignInTest.MemoryPrefs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The one-time former-defaults freeze (STAR TREK, FAST & FURIOUS, JASON BOURNE) writes ON for an install that has a lineup.
 * It records what it wrote, so a short stock classic (under 12 hours) is never switched on by the freeze, only by the viewer.
 */
class FranchiseFreezePrefsTest {
    @Test fun theFreezeRecordsExactlyWhatItWrote() {
        val store = MemoryPrefs()
        store.values["enabledBundles"] = hashSetOf("nostalgex")
        val prefs = Prefs(store)
        prefs.enabledFranchises = setOf("dict:STAR WARS")
        prefs.disabledFranchises = setOf("dict:FAST & FURIOUS")
        val wrote = prefs.migrateFranchiseDefaultsIfNeeded()
        assertEquals(setOf("dict:STAR WARS", "dict:STAR TREK", "dict:JASON BOURNE"), wrote)
        assertEquals(setOf("dict:STAR TREK", "dict:JASON BOURNE"), prefs.frozenFranchises)
        assertTrue("a viewer's own earlier ON is not the freeze's", "dict:STAR WARS" !in prefs.frozenFranchises)
        assertTrue("dict:JASON BOURNE" in prefs.enabledFranchises)
    }

    @Test fun aNewInstallWritesNothing() {
        val prefs = Prefs(MemoryPrefs())
        assertEquals(emptySet<String>(), prefs.migrateFranchiseDefaultsIfNeeded())
        assertEquals(emptySet<String>(), prefs.frozenFranchises)
    }
}
