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

    /**
     * The flag, the ONs and the freeze record are one edit: wherever the process dies, the next launch either finds all of it written
     * or none of it (and migrates again). The flag alone, written ahead of the other two, left an install with no migration and no channels.
     */
    @Test fun aProcessDeathAtAnyPointLeavesAllOrNothing() {
        val allowed = listOf(0, 1, 2, 3, 4)   // how many writes land before the process dies; more than the migration makes is a clean run
        for (landed in allowed) {
            val store = MemoryPrefs()
            store.values["enabledBundles"] = hashSetOf("nostalgex")
            store.values["nostalgex_enabled_franchises"] = hashSetOf("dict:STAR WARS")
            store.appliesBeforeDeath = landed
            try { Prefs(store).migrateFranchiseDefaultsIfNeeded() } catch (_: MemoryPrefs.ProcessDied) { }

            store.appliesBeforeDeath = Int.MAX_VALUE
            val relaunched = Prefs(store)   // a new process over what reached the file
            relaunched.migrateFranchiseDefaultsIfNeeded()
            assertEquals("after $landed writes landed and a relaunch, the three are on",
                setOf("dict:STAR WARS", "dict:STAR TREK", "dict:FAST & FURIOUS", "dict:JASON BOURNE"), relaunched.enabledFranchises)
            assertEquals("after $landed writes landed and a relaunch, the freeze record is there",
                setOf("dict:STAR TREK", "dict:FAST & FURIOUS", "dict:JASON BOURNE"), relaunched.frozenFranchises)
        }
    }

    @Test fun theMigrationIsOneEditAndRunsOnce() {
        val store = MemoryPrefs()
        store.values["enabledBundles"] = hashSetOf("nostalgex")
        store.appliesBeforeDeath = 1   // exactly one write may land
        val prefs = Prefs(store)
        prefs.migrateFranchiseDefaultsIfNeeded()
        assertTrue("flag", store.values["nostalgex_franchise_defaults_frozen"] == true)
        assertTrue("ons", "dict:STAR TREK" in prefs.enabledFranchises)
        assertTrue("record", "dict:STAR TREK" in prefs.frozenFranchises)
        assertEquals("nothing more on a second launch", emptySet<String>(), Prefs(store).migrateFranchiseDefaultsIfNeeded())
    }
}
