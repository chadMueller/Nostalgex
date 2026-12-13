package com.muellhaus.nostalgex.homerow

import android.annotation.SuppressLint
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Log
import androidx.tvprovider.media.tv.Channel
import androidx.tvprovider.media.tv.ChannelLogoUtils
import androidx.tvprovider.media.tv.PreviewProgram
import androidx.tvprovider.media.tv.TvContractCompat
import com.muellhaus.nostalgex.MainActivity
import com.muellhaus.nostalgex.R
import com.muellhaus.nostalgex.engine.HomeRowSnapshot
import java.io.File

/**
 * The home screen row (N-103), the counterpart of the Apple TV's Top Shelf: a preview channel, "ON NOW", with a tile for what is
 * airing on a few channels. A tile opens its channel (`nostalgex://channel/<id>`, DeepLink). Fed from [HomeRowSnapshot], a small
 * file in the app's private storage, so the row can be refreshed while the app is closed ([HomeRowWorker]) with no server, no
 * sign-in and no scheduling of its own.
 *
 * The art is one fixed card from the app's resources, so no poster, server address or token is ever put in the provider. The
 * titles are the viewer's own and are never logged: a refresh logs only how many tiles it wrote.
 *
 * Where it shows: preview channels are the Android TV home screen's rows. Google TV's home is built around Watch Next ("Continue
 * watching", whose rules cover unfinished films and episodes, not a schedule) and its own recommendations; whether it shows an
 * app's preview channel on a given build is for the TV to say, and the code does no harm where it does not (the provider keeps the
 * rows and the launcher ignores them).
 */
object HomeRow {
    private const val TAG = "Nostalgex"
    private const val PREFS = "nostalgex_homerow"
    private const val FILE = "homerow.json"
    private const val CHANNEL_KEY = "channel_id"
    private const val REMOVED_KEY = "removed"
    const val PROVIDER_ID = "nostalgex-on-now"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Writes the snapshot where the job can read it. */
    fun write(context: Context, snapshot: HomeRowSnapshot) {
        runCatching { File(context.filesDir, FILE).writeText(snapshot.toJson()) }
    }

    fun read(context: Context): HomeRowSnapshot? = runCatching { File(context.filesDir, FILE).readText() }.getOrNull().let(HomeRowSnapshot::parse)

    /** Brings the row in line with the snapshot and the time. Safe to call from any thread, and when the provider is missing or refuses. */
    // Lint flags these tvprovider builder getters/setters as RestrictedApi; they are the documented public API (PreviewProgram.Builder, fromCursor).
    @SuppressLint("RestrictedApi")
    fun publish(context: Context, nowMs: Long = System.currentTimeMillis()) {
        val tiles = read(context)?.tiles(nowMs).orEmpty().filter { it.channelId.toString() !in removed(context) }
        try {
            val channelId = ensureChannel(context)
            if (channelId == null) {
                // The provider answered the insert with nothing: the launcher's TvProvider did not take the channel. Say so (it used to return silently).
                Log.i(TAG, "HOME ROW channel insert returned null: the TV's provider did not create the channel")
                return
            }
            val existing = existingPrograms(context, channelId)
            val wanted = tiles.associateBy { PROVIDER_PREFIX + it.channelId }
            // Gone: a tile whose channel is no longer on now. Changed or new: written again with the same id, so the launcher keeps its place.
            for ((key, id) in existing) if (key !in wanted) context.contentResolver.delete(TvContractCompat.buildPreviewProgramUri(id), null, null)
            for ((key, tile) in wanted) {
                val program = PreviewProgram.Builder()
                    .setChannelId(channelId)
                    .setType(TvContractCompat.PreviewPrograms.TYPE_CLIP)
                    .setTitle("CH ${tile.channelNumber}  ${tile.channelName}")
                    .setDescription(tile.title)
                    .setPosterArtUri(Uri.parse("android.resource://${context.packageName}/${R.drawable.home_card}"))
                    .setPosterArtAspectRatio(TvContractCompat.PreviewPrograms.ASPECT_RATIO_16_9)
                    .setIntentUri(Uri.parse(Intent(Intent.ACTION_VIEW, Uri.parse(HomeRowSnapshot.link(tile.channelId))).setPackage(context.packageName).toUri(Intent.URI_INTENT_SCHEME)))
                    .setInternalProviderId(key)
                    .setWeight(1000 - tile.channelNumber)
                    .build()
                val id = existing[key]
                if (id == null) context.contentResolver.insert(TvContractCompat.PreviewPrograms.CONTENT_URI, program.toContentValues())
                else context.contentResolver.update(TvContractCompat.buildPreviewProgramUri(id), program.toContentValues(), null, null)
            }
            Log.i(TAG, "HOME ROW ${wanted.size} tile(s)")
        } catch (e: SecurityException) {
            // The system can take the provider away from an app that misbehaves, or a TV can lack it: nothing to do.
            Log.i(TAG, "HOME ROW provider refused: ${e.javaClass.simpleName}")
        } catch (e: Exception) {
            Log.i(TAG, "HOME ROW not published: ${e.javaClass.simpleName}")
        }
    }

    /** The viewer signed out or the library went: the row goes too. */
    fun clear(context: Context) {
        runCatching { File(context.filesDir, FILE).delete() }
        runCatching {
            val id = prefs(context).getLong(CHANNEL_KEY, -1L)
            if (id > 0) existingPrograms(context, id).values.forEach { context.contentResolver.delete(TvContractCompat.buildPreviewProgramUri(it), null, null) }
        }
    }

    /** The viewer chose "remove" on a tile: it goes and is not put back (the system's ACTION_PREVIEW_PROGRAM_BROWSABLE_DISABLED). */
    // Lint flags these tvprovider builder getters/setters as RestrictedApi; they are the documented public API (PreviewProgram.Builder, fromCursor).
    @SuppressLint("RestrictedApi")
    fun programRemoved(context: Context, programId: Long) {
        runCatching {
            context.contentResolver.query(TvContractCompat.buildPreviewProgramUri(programId), null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val key = PreviewProgram.fromCursor(c).internalProviderId.orEmpty()
                    if (key.startsWith(PROVIDER_PREFIX)) prefs(context).edit().putStringSet(REMOVED_KEY, removed(context) + key.removePrefix(PROVIDER_PREFIX)).apply()
                }
            }
            context.contentResolver.delete(TvContractCompat.buildPreviewProgramUri(programId), null, null)
        }
    }

    private const val PROVIDER_PREFIX = "channel-"

    private fun removed(context: Context): Set<String> = prefs(context).getStringSet(REMOVED_KEY, emptySet()) ?: emptySet()

    /** The row's channel, made the first time. The first channel an app makes is its default one: it appears with no approval. */
    private fun ensureChannel(context: Context): Long? {
        val p = prefs(context)
        val saved = p.getLong(CHANNEL_KEY, -1L)
        if (saved > 0 && channelExists(context, saved)) return saved
        val channel = Channel.Builder()
            .setType(TvContractCompat.Channels.TYPE_PREVIEW)
            .setDisplayName("ON NOW")
            .setAppLinkIntentUri(Uri.parse(Intent(context, MainActivity::class.java).toUri(Intent.URI_INTENT_SCHEME)))
            .setInternalProviderId(PROVIDER_ID)
            .build()
        val uri = context.contentResolver.insert(TvContractCompat.Channels.CONTENT_URI, channel.toContentValues()) ?: return null
        val id = ContentUris.parseId(uri)
        p.edit().putLong(CHANNEL_KEY, id).apply()
        BitmapFactory.decodeResource(context.resources, R.drawable.channel_logo)?.let { ChannelLogoUtils.storeChannelLogo(context, id, it) }
        TvContractCompat.requestChannelBrowsable(context, id)
        return id
    }

    private fun channelExists(context: Context, id: Long) =
        context.contentResolver.query(TvContractCompat.buildChannelUri(id), arrayOf(TvContractCompat.Channels._ID), null, null, null)?.use { it.moveToFirst() } == true

    /** The app's own programs on its channel: provider id to row id. (The provider allows no WHERE clause, so every row of the app is read.) */
    // Lint flags these tvprovider builder getters/setters as RestrictedApi; they are the documented public API (PreviewProgram.Builder, fromCursor).
    @SuppressLint("RestrictedApi")
    private fun existingPrograms(context: Context, channelId: Long): Map<String, Long> {
        val out = HashMap<String, Long>()
        context.contentResolver.query(TvContractCompat.PreviewPrograms.CONTENT_URI, PreviewProgram.PROJECTION, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val p = PreviewProgram.fromCursor(c)
                if (p.channelId == channelId) p.internalProviderId?.let { out[it] = p.id }
            }
        }
        return out
    }
}
