package com.muellhaus.nostalgex.engine

/**
 * A server by what stays the same when its address changes (I-165): the Plex machine identifier, or the Jellyfin or Emby server id.
 * An address is not that (home and remote, a new IP, a port), so nothing that must survive a move is keyed by one: the saved
 * guide, a server collection's id, the title's own id ([MediaItem.id]).
 */
object ServerIds {
    /**
     * The id a server gives its items, from what the app holds as its "machine identifier": a Plex machine identifier, or a Jellyfin or
     * Emby server id (the app holds that as "<server id>/<user id>", so a user is a library of his own). Null when there is none: an
     * empty one, or the address that stands in for one (a Plex server signed in to by address that did not say).
     */
    fun idOf(machineIdentifier: String?): String? =
        machineIdentifier?.takeIf { it.isNotEmpty() && "://" !in it }?.substringBefore('/')?.takeIf { it.isNotEmpty() }

    /** The stable key of a server: its id, or its address when it has none (a server that did not say). */
    fun key(serverId: String?, url: String): String = serverId?.takeIf { it.isNotEmpty() } ?: url

    /** A server as it is now: its id (empty when none), where it is now and the token to use there. */
    data class Current(val id: String, val url: String, val token: String) {
        val key: String get() = key(id, url)
    }

    /**
     * A saved item, or one kept from a killed scan, put on the servers signed in now. It is matched by its server id first, then by
     * the address it was saved with (a copy saved before items carried an id, [urlToId] says which id that address had), and takes
     * the server's address and token as they are now: a server that moved still answers for its titles. An item that has an id (its own,
     * or from the address its copy was saved with) belongs to the server with that id and to no other; the address only places an item
     * that has none. An item no current server claims keeps what it has and gets no token, as it had none to play with. The same list
     * when nothing changed.
     */
    fun restamp(items: List<MediaItem>, servers: List<Current>, urlToId: Map<String, String> = emptyMap()): List<MediaItem> {
        val byId = HashMap<String, Current>()
        val byUrl = HashMap<String, Current>()
        for (s in servers) { if (s.id.isNotEmpty()) byId[s.id] = s; byUrl[s.url] = s }
        return items.map { item ->
            val id = item.serverID?.takeIf { it.isNotEmpty() } ?: item.serverUrl?.let(urlToId::get)?.takeIf { it.isNotEmpty() }
            // An item that has a server id is that server's or nobody's: the address is only for an item with none, so an item can
            // never be given the token of another server that now sits at the address it was read from.
            val server = if (id != null) byId[id] else item.serverUrl?.let(byUrl::get)
            if (server == null) {
                if (id == item.serverID) item.copy(serverToken = null) else item.copy(serverID = id, serverToken = null)
            } else {
                val stampedId = server.id.takeIf { it.isNotEmpty() } ?: id
                if (item.serverID == stampedId && item.serverUrl == server.url && item.serverToken == server.token) item
                else item.copy(serverID = stampedId, serverUrl = server.url, serverToken = server.token)
            }
        }
    }

    /**
     * A collection's id is "<server key>:<its key on the server>". Before this a server's key was its address, so the ids the viewer
     * switched on ("http://192.168.1.5:32400:123") named an address; they name the server now. [keyByUrl] says which key each address
     * has. An address in no map stays as it is (its collection is nobody's, and switches nothing on). What is already a server key is
     * left alone, so this can run on every load.
     */
    fun migrateCollectionId(id: String, keyByUrl: Map<String, String>): String {
        if ("://" !in id) return id
        val split = id.lastIndexOf(':')
        if (split <= 0) return id
        val head = id.substring(0, split)
        val rest = id.substring(split + 1)
        return keyByUrl[head]?.let { "$it:$rest" } ?: id
    }

    /**
     * Which key each address stands for, for what was saved under an address: the addresses the copy saved with it named (its header,
     * which is when those ids and collections were made, so it decides), then the servers' addresses now for the rest. An address in
     * neither is not here.
     */
    fun keyByAddress(current: List<Current>, saved: Map<String, String>): Map<String, String> {
        val out = HashMap<String, String>()
        for (s in current) out[s.url] = s.key
        out.putAll(saved)
        return out
    }

    fun migrateCollectionIds(ids: Set<String>, keyByUrl: Map<String, String>): Set<String> =
        if (ids.none { "://" in it }) ids else ids.mapTo(LinkedHashSet()) { migrateCollectionId(it, keyByUrl) }

    /** The same collections under the servers' keys (the id and the server key both change; the members do not). */
    fun migrateCollections(collections: List<ServerCollection>, keyByUrl: Map<String, String>): List<ServerCollection> =
        collections.map { c ->
            if ("://" !in c.serverKey && "://" !in c.id) c
            else c.copy(id = migrateCollectionId(c.id, keyByUrl), serverKey = keyByUrl[c.serverKey] ?: c.serverKey)
        }
}
