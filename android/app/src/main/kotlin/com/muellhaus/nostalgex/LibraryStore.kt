package com.muellhaus.nostalgex

import android.content.Context
import com.muellhaus.nostalgex.engine.MediaItem
import com.muellhaus.nostalgex.engine.ServerCollection
import com.muellhaus.nostalgex.engine.ServerIds
import com.muellhaus.nostalgex.plex.PlexServer
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.decodeFromStream
import kotlinx.serialization.json.encodeToStream
import java.io.File

/**
 * The library as last read, so a launch can build the guide without reading every server
 * first. One file in the app's own storage, written whole to a temporary file and renamed, so
 * a power cut mid-write leaves the previous copy. It is only used for the same servers it was
 * read from, and only in this format or the one before.
 *
 * The same servers are the same server ids (a Plex machine identifier, a Jellyfin or Emby server id), not the same
 * addresses (I-165): a server reached at home and then from outside, or at a new address, is still the server whose
 * library this is. A server that gave no id is told by its address. The items take the servers' addresses and tokens
 * as they are when the copy is read.
 */
class LibraryStore(private val dir: File) {
    constructor(context: Context) : this(context.filesDir)

    @Serializable
    private data class Saved(val format: Int, val servers: List<String>, val items: List<MediaItem>, val collections: List<ServerCollection> = emptyList())

    private val file = File(dir, "library.json")
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

    /** A server as the guide keys it: its id, or its address when it has none (the machine identifier of a Jellyfin or Emby sign-in is "<server id>/<user id>"). */
    private fun key(server: PlexServer) = server.machineIdentifier.ifEmpty { server.url }
    private fun key(servers: List<PlexServer>) = servers.map(::key)

    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    /** The library as last read, with the server collections read with it. */
    class Library(val items: List<MediaItem>, val collections: List<ServerCollection>)

    fun load(servers: List<PlexServer>): Library? = runCatching {
        if (!file.exists()) return null
        val saved = file.inputStream().buffered().use { json.decodeFromStream<Saved>(it) }
        // A saved library with no items is never used: it can only say NO CHANNELS FOUND, and a
        // full load is the way back from that (#198).
        if (saved.items.isEmpty()) return null
        // What each saved server was: by its id from the copy's own header, and the address it had then (a copy of the earlier format
        // names "<machine id>@<address>"; items of that copy carry the address only).
        val savedKeys: List<String>
        val urlToId = HashMap<String, String>()
        val keyByUrl = HashMap<String, String>()
        when (saved.format) {
            FORMAT -> savedKeys = saved.servers
            PREVIOUS_FORMAT -> savedKeys = saved.servers.map { entry ->
                val id = entry.substringBefore('@')
                val url = entry.substringAfter('@')
                urlToId[url] = ServerIds.idOf(id).orEmpty()
                key(PlexServer("", id, url, "")).also { keyByUrl[url] = it }
            }
            else -> return null
        }
        val current = servers.map { ServerIds.Current(ServerIds.idOf(it.machineIdentifier).orEmpty(), it.url, it.token) }
        if (savedKeys.toSet() != key(servers).toSet()) return null
        val collections = if (saved.format == PREVIOUS_FORMAT) ServerIds.migrateCollections(saved.collections, collectionKeys(keyByUrl, servers)) else saved.collections
        Library(ServerIds.restamp(saved.items, current, urlToId), collections)
    }.getOrNull()

    /** An address to the key a collection of that server is under now: the server's id, or the address itself when it has none. */
    private fun collectionKeys(savedKeys: Map<String, String>, servers: List<PlexServer>): Map<String, String> {
        val out = HashMap<String, String>()
        for (server in servers) out[server.url] = ServerIds.key(ServerIds.idOf(server.machineIdentifier), server.url)
        // An address a saved server had: the current server with that key.
        val byKey = servers.associateBy { key(it) }
        for ((url, key) in savedKeys) byKey[key]?.let { out[url] = ServerIds.key(ServerIds.idOf(it.machineIdentifier), it.url) }
        return out
    }

    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    fun save(servers: List<PlexServer>, items: List<MediaItem>, collections: List<ServerCollection>) {
        val tmp = File(file.path + ".tmp")
        tmp.outputStream().buffered().use { json.encodeToStream(Saved(FORMAT, key(servers), items, collections), it) }
        tmp.renameTo(file)
    }

    /** When the saved copy was written, for "Last updated" in Settings. */
    fun savedAtMs(): Long? = file.takeIf { it.exists() }?.lastModified()

    fun clear() {
        file.delete()
    }

    companion object {
        /** The format before items carried their server's id and the header named servers "<machine id>@<address>"; still read, and carried over. */
        private const val PREVIOUS_FORMAT = 11

        /** Bump when MediaItem or what the scan fills in changes, so an old copy is read again. */
        private const val FORMAT = 12 // 12: items carry their server's id, the header names servers by it (I-165); the copies of 11 are carried over, not read again; 2: episodes carry seTag; 3: items carry thumb; 4: and bitrate; 5: episodes carry showKey; 6: audio tracks and frame size; 7: audio tracks keep their own title (#286); 8: items no longer carry the server token; 9: items carry their real runtime in seconds (#315); 10: items carry their poster chain (#312); 11: items carry the server's country names
    }
}
