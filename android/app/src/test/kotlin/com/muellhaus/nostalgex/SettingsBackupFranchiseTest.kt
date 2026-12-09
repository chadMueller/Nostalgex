package com.muellhaus.nostalgex

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import com.muellhaus.nostalgex.LocalPlexSignInTest.MemoryPrefs
import com.muellhaus.nostalgex.engine.SyncedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What a TV that restores a backup does with the former-defaults freeze (STAR TREK, FAST & FURIOUS, JASON BOURNE).
 * A backup made after the update says the freeze already ran where it was made, and carries what it wrote; a backup
 * made before the update says nothing, and the restored TV migrates as for an existing install.
 */
class SettingsBackupFranchiseTest {
    private val three = setOf("dict:STAR TREK", "dict:FAST & FURIOUS", "dict:JASON BOURNE")

    /** A TV: its main preferences and its mirror file, found by name as the real Context does. */
    private class Tv : ContextWrapper(null) {
        val main = MemoryPrefs()
        val mirror = MemoryPrefs()
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences = when (name) {
            "nostalgex" -> main
            SyncedPreferences.MIRROR_FILE -> mirror
            else -> error("unexpected preferences file $name")
        }
    }

    /** Auto Backup carries the mirror file to the new TV and nothing else. */
    private fun carryBackup(from: Tv): Tv {
        val to = Tv()
        to.mirror.values.putAll(from.mirror.values)
        return to
    }

    private fun Tv.ctx(): Context = this
    private fun Tv.launch(): Prefs {
        SettingsBackup.restoreIfFresh(ctx())            // MainActivity, before AppModel
        return Prefs(main).also { it.migrateFranchiseDefaultsIfNeeded() }   // AppModel's init
    }

    /** A TV on the update with the backup switch on, its lineup chosen, then stopped (which writes the mirror). */
    private fun updatedTv(setup: (Prefs) -> Unit = {}): Tv {
        val tv = Tv()
        val prefs = Prefs(tv.main)
        prefs.migrateFranchiseDefaultsIfNeeded()          // first launch on the update
        prefs.enabledBundles = setOf("nostalgex", "franchises")
        prefs.settingsBackup = true
        setup(prefs)
        SettingsBackup.mirror(tv.ctx())
        return tv
    }

    @Test fun aBackupFromANewInstallKeepsTheThreeOffOnTheNewTv() {
        val old = updatedTv()   // a new install: the three were never on
        assertEquals(emptySet<String>(), Prefs(old.main).enabledFranchises)
        val restored = carryBackup(old)
        val prefs = restored.launch()
        assertEquals("the choices are exactly as backed up", emptySet<String>(), prefs.enabledFranchises)
        assertEquals(emptySet<String>(), prefs.frozenFranchises)
    }

    @Test fun aBackupFromAnUpdatedExistingInstallCarriesTheOnsAndTheFreezeRecord() {
        val old = Tv()
        old.main.values["enabledBundles"] = hashSetOf("nostalgex", "franchises")   // a lineup chosen before the update
        old.main.values["nostalgex_enabled_franchises"] = hashSetOf("dict:STAR WARS")
        old.main.values["nostalgex_disabled_franchises"] = hashSetOf("dict:FAST & FURIOUS")   // the viewer switched this one off
        val before = Prefs(old.main)
        before.settingsBackup = true
        before.migrateFranchiseDefaultsIfNeeded()          // the update's first launch
        SettingsBackup.mirror(old.ctx())                   // the TV stops: the mirror is written

        val restored = carryBackup(old)
        val prefs = restored.launch()
        assertEquals(setOf("dict:STAR WARS", "dict:STAR TREK", "dict:JASON BOURNE"), prefs.enabledFranchises)
        assertEquals(setOf("dict:FAST & FURIOUS"), prefs.disabledFranchises)
        assertEquals("the freeze record came with it, so a short one is still the freeze's and not the viewer's",
            setOf("dict:STAR TREK", "dict:JASON BOURNE"), prefs.frozenFranchises)
        assertTrue("the restored TV does not run the migration again", restored.main.values["nostalgex_franchise_defaults_frozen"] == true)
    }

    @Test fun aBackupWhereTheViewerSwitchedOneOffAfterTheUpdateKeepsItOff() {
        val old = updatedTv { it.disabledFranchises = setOf("dict:STAR TREK") }
        val prefs = carryBackup(old).launch()
        assertEquals(emptySet<String>(), prefs.enabledFranchises)
        assertEquals(setOf("dict:STAR TREK"), prefs.disabledFranchises)
    }

    @Test fun aBackupFromBeforeTheUpdateMigratesAsAnExistingInstall() {
        // What the mirror held when the build before the update stopped: the settings it knew, none of the freeze's.
        val tv = Tv()
        tv.mirror.values["enabledBundles"] = hashSetOf("nostalgex", "franchises")
        tv.mirror.values["nostalgex_enabled_franchises"] = hashSetOf("dict:STAR WARS")
        tv.mirror.values["nostalgex_disabled_franchises"] = hashSetOf("dict:JASON BOURNE")
        tv.mirror.values["retroMode"] = true
        val prefs = tv.launch()
        assertEquals(setOf("dict:STAR WARS", "dict:STAR TREK", "dict:FAST & FURIOUS"), prefs.enabledFranchises)
        assertEquals("a former default the viewer had switched off stays off", setOf("dict:JASON BOURNE"), prefs.disabledFranchises)
        assertEquals(setOf("dict:STAR TREK", "dict:FAST & FURIOUS"), prefs.frozenFranchises)
        assertTrue(tv.main.values["retroMode"] == true)
    }

    @Test fun theThreeAreInTheBackupOnlyOnceTheUpdateHasRun() {
        val tv = Tv()
        tv.main.values["enabledBundles"] = hashSetOf("nostalgex")
        val prefs = Prefs(tv.main)
        prefs.settingsBackup = true
        SettingsBackup.mirror(tv.ctx())
        assertFalse("before the migration the mirror says nothing about it", "nostalgex_franchise_defaults_frozen" in tv.mirror.values)
        prefs.migrateFranchiseDefaultsIfNeeded()
        SettingsBackup.mirror(tv.ctx())
        assertTrue(tv.mirror.values["nostalgex_franchise_defaults_frozen"] == true)
        assertEquals(three, (tv.mirror.values["nostalgex_franchise_freeze_on"] as Set<*>).toSet())
    }
}
