package com.muellhaus.nostalgex.plex

import android.os.Build
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import android.os.SystemClock
import android.util.Log
import com.muellhaus.nostalgex.engine.PlainAddress
import com.muellhaus.nostalgex.engine.ServerResolve
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import com.muellhaus.nostalgex.engine.PlexLocal
import com.muellhaus.nostalgex.engine.PlexUtf8Repair
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.concurrent.TimeUnit

@Serializable
data class PlexServer(
    val name: String,
    val machineIdentifier: String,
    val url: String,
    val token: String,
    val owned: Boolean = true,
    /** The saved address is plex.tv's relay (the last resort), found when no direct address answered: a launch asks again for a direct one (#399). */
    val relay: Boolean = false,
    /**
     * The address in use is the plain home address (http, a private IPv4), the last try before the relay (#399). Never written to disk
     * ([Transient]): a server that is on its plain address is saved at another one ([SavedServers.storable]) and the plain address is found
     * again, with every rule, at each launch and after each change of network.
     */
    @Transient val plain: Boolean = false,
    /** Where a server that is on its plain address is saved when it has no earlier saved address: a secure or relay address plex.tv lists for it. Never written to disk. */
    @Transient val fallbackUrl: String? = null,
)

/** A plex.tv/link code; `expiresIn` is how long plex.tv keeps it, in seconds, when it says (#284). */
data class PlexPin(val id: Long, val code: String, val expiresIn: Long? = null)

/**
 * plex.tv sign-in and the server API, as plex-tuner.html does them (startPlexAuth,
 * discoverServers, findWorkingConnection, plexLibraryFetchForServer).
 */
/** A server or plex.tv answered with an HTTP error. */
class PlexHttpException(val code: Int, url: String) : IOException("HTTP $code from $url")

class PlexClient(private val clientId: String, versionName: String) {
    /** How many servers the last discovery found, reachable or not, for the error that says so. */
    var lastServerCount = 0
        private set
    /** How many of those the account owns, so the error can tell your server from a shared one. */
    var lastOwnedCount = 0
        private set

    val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .addNetworkInterceptor(PlainRedirectGuard)
        .build()

    /**
     * The TV's own IPv4 addresses on the network it is using now, for the plain home address (it is tried only on a network the TV is on).
     * Empty until the app says (and in the tests that do not care): no plain address is tried then.
     */
    var networkLinks: () -> List<PlainAddress.Link> = { emptyList() }

    private val json = Json { ignoreUnknownKeys = true }

    val headers = mapOf(
        "Accept" to "application/json",
        "X-Plex-Product" to "Nostalgex",
        "X-Plex-Version" to versionName,
        "X-Plex-Platform" to "Android",
        "X-Plex-Device" to "Android TV",
        "X-Plex-Device-Name" to (Build.MODEL ?: "Android TV"),
        "X-Plex-Client-Identifier" to clientId,
    )

    private fun request(url: String, token: String? = null) = Request.Builder().url(url).apply {
        headers.forEach { (k, v) -> header(k, v) }
        // A local server with no plex.tv sign-in (I-057) has no token: none is sent.
        if (PlexLocal.hasToken(token)) header("X-Plex-Token", token!!)
    }

    /** The request a call would make, for the tests: its headers show what leaves the TV. */
    internal fun requestFor(url: String, token: String? = null): Request = request(url, token).build()

    /**
     * The "is this address alive, and whose is it" probe: GET /identity with the client's headers and NO token. /identity answers
     * without one, and an address from plex.tv's list may be a different server's by now (or a stranger's on a shared network), which
     * must not be handed the account's token just for being asked who it is.
     */
    internal fun identityRequest(baseUrl: String): Request = request("$baseUrl/identity").build()

    /**
     * A Plex answer as JSON. Its bytes are read and repaired first (PlexUtf8Repair, #196): Plex
     * copies a Latin-1 file name into a title byte for byte, and decoding that as UTF-8 showed
     * "Caf\uFFFD Society". A valid answer is decoded as it is; a repaired one logs the Apple TV's line.
     */
    private suspend fun getJson(url: String, token: String? = null, client: OkHttpClient = http): JsonElement = withContext(Dispatchers.IO) {
        client.newCall(request(url, token).build()).execute().use { res ->
            if (!res.isSuccessful) throw PlexHttpException(res.code, url.substringBefore('?'))
            val decoded = PlexUtf8Repair.decode(res.body.bytes())
            if (decoded.repairedBytes > 0) Log.i(TAG, PlexUtf8Repair.logLine(logContext(url), decoded.repairedBytes))
            json.parseToJsonElement(decoded.text)
        }
    }

    /** The request's path and query with any token left out, for the log (PlexAPIService.logContext). */
    private fun logContext(url: String): String {
        val u = url.toHttpUrlOrNull() ?: return "?"
        val query = (0 until u.querySize).filter { !u.queryParameterName(it).lowercase().contains("token") }
            .joinToString("&") { "${u.queryParameterName(it)}=${u.queryParameterValue(it) ?: ""}" }
        return u.encodedPath + if (query.isEmpty()) "" else "?$query"
    }

    suspend fun createPin(): PlexPin = withContext(Dispatchers.IO) {
        val req = request("https://plex.tv/api/v2/pins?strong=false").post(ByteArray(0).toRequestBody()).build()
        http.newCall(req).execute().use { res ->
            if (!res.isSuccessful) throw IOException("PIN request failed: ${res.code}")
            val o = json.parseToJsonElement(res.body.string()).jsonObject
            PlexPin(o["id"]!!.jsonPrimitive.longOrNull!!, o["code"]!!.jsonPrimitive.content.uppercase(), (o["expiresIn"] as? JsonPrimitive)?.longOrNull)
        }
    }

    /** The account token once the code has been entered at plex.tv/link, else null. */
    suspend fun pollPin(pin: PlexPin): String? {
        val o = getJson("https://plex.tv/api/v2/pins/${pin.id}").jsonObject
        return (o["authToken"] as? JsonPrimitive)?.content?.takeIf { it.isNotEmpty() && it != "null" }
    }

    /**
     * The account's servers, each on the first address that answers /identity. At sign-in, owned
     * servers only when there are any: shared servers can be most of a first load (the Roku
     * port's rule). Settings asks for all of them (`includeShared`), to switch any on.
     */
    suspend fun discoverServers(accountToken: String, includeShared: Boolean = false): List<PlexServer> = coroutineScope {
        val resources = getJson("https://plex.tv/api/v2/resources?includeHttps=1&includeRelay=1", accountToken).jsonArray
            .map { it.jsonObject }
            .filter { r -> (r["provides"] as? JsonPrimitive)?.content?.split(',')?.contains("server") == true }
            .also { lastServerCount = it.size }
        val owned = resources.filter { (it["owned"] as? JsonPrimitive)?.booleanOrNull == true }
        lastOwnedCount = owned.size
        (if (includeShared) resources else owned.ifEmpty { resources }).map { r ->
            async {
                val token = (r["accessToken"] as? JsonPrimitive)?.content ?: accountToken
                val conn = findWorkingConnection(r) ?: return@async null
                PlexServer(
                    name = r["name"]?.jsonPrimitive?.content ?: "Plex",
                    machineIdentifier = (r["clientIdentifier"] as? JsonPrimitive)?.content ?: "",
                    url = conn.uri,
                    token = token,
                    owned = (r["owned"] as? JsonPrimitive)?.booleanOrNull == true,
                    relay = conn.relay,
                    plain = PlainAddress.isPlainUrl(conn.uri),
                    fallbackUrl = savedFallback(r),
                )
            }
        }.awaitAll().filterNotNull()
    }

    /**
     * The address a server that is on its plain address is saved at when nothing earlier is saved for it: the first secure (https, not relay)
     * address plex.tv lists for it, else the relay. Listed, not proved: it is only where the next launch starts looking.
     */
    internal fun savedFallback(resource: JsonObject): String? {
        val listed = resource["connections"]?.let { it as? JsonArray }?.map { it.jsonObject } ?: return null
        fun uri(c: JsonObject) = (c["uri"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.startsWith("https://", ignoreCase = true) }
        fun relay(c: JsonObject) = (c["relay"] as? JsonPrimitive)?.booleanOrNull == true
        return listed.firstOrNull { !relay(it) && uri(it) != null }?.let(::uri) ?: listed.firstOrNull { relay(it) && uri(it) != null }?.let(::uri)
    }

    private val probe = http.newBuilder().callTimeout(5, TimeUnit.SECONDS).build()

    /** The probe of a plain home address: a redirect is a failure, not something to follow, and a server that will not take http fails fast. */
    internal val plainProbe = probe.newBuilder().followRedirects(false).followSslRedirects(false).callTimeout(3, TimeUnit.SECONDS).build()

    /**
     * Whether the server answers at the address it is saved with: its own /identity, 5 s at most, with no token. Throws what the
     * connection threw, or a [PlexHttpException] for an answer that is not a success. An answer that is not this server's is
     * [AnotherServerException], and that includes a 200 that is no Plex answer at all (a router's page, a captive portal, a body that
     * cannot be read): only a readable machine id that is the saved one counts. (The sign-in probe accepts an unreadable answer; this one
     * is the check that decides an address is dead, and a page that is not Plex is not a server that answers.)
     */
    suspend fun identity(server: PlexServer) {
        // A server saved with no address (its only address was the plain one, never saved) has nothing to ask: it is looked up at plex.tv.
        if (server.url.isBlank()) throw java.io.IOException("no saved address")
        withContext(Dispatchers.IO) {
            (if (server.plain) plainProbe else probe).newCall(identityRequest(server.url)).execute().use { res ->
                if (!res.isSuccessful) throw PlexHttpException(res.code, "${server.url}/identity")
                val body = runCatching { res.body.string() }.getOrNull()
                if (!ServerResolve.identityIsThisServer(plexMachineId(body), server.machineIdentifier)) throw AnotherServerException(server.url)
            }
        }
    }

    /** The machineIdentifier of a Plex /identity answer, or null when the body is not one. */
    internal fun plexMachineId(body: String?): String? = runCatching {
        ((json.parseToJsonElement(body ?: return null).jsonObject["MediaContainer"] as? JsonObject)?.get("machineIdentifier") as? JsonPrimitive)?.content
    }.getOrNull()

    /**
     * The address to use for one server: every address asked at once, and no more waiting once the
     * answer cannot change (ServerResolve, the Apple TV's bestReachableURI and Roku's
     * NxResolveOutcome, through the web tuner's nostalgex-server-resolve.js). Home network first,
     * then remote HTTPS, remote plain, relay. A home answer settles at once; a home address silent
     * for 3 s stops holding up a remote answer; 10 s ends the wait. The probes still waiting are
     * cancelled when it settles. A probe is /identity with a 5 s timeout, as the web's, and an
     * address that answers as a different Plex server is turned down.
     */
    private suspend fun findWorkingConnection(resource: JsonObject): ServerResolve.Conn? {
        val listed = resource["connections"]?.jsonArray?.map { it.jsonObject } ?: return null
        val conns = listed.map { c ->
            ServerResolve.Conn(
                (c["uri"] as? JsonPrimitive)?.content ?: "",
                (c["local"] as? JsonPrimitive)?.booleanOrNull == true,
                (c["relay"] as? JsonPrimitive)?.booleanOrNull == true,
            )
        }
        // The plain home address (PlainAddress): http, a private address on the TV's own network, only where the server takes plain
        // connections. To the resolver it is a "remote plain" address, which sorts after every secure kind and before the relay.
        val plain = PlainAddress.candidates(
            listed.map { c ->
                PlainAddress.Listed(
                    (c["address"] as? JsonPrimitive)?.contentOrNull,
                    (c["port"] as? JsonPrimitive)?.intOrNull,
                    (c["local"] as? JsonPrimitive)?.booleanOrNull == true,
                    (c["relay"] as? JsonPrimitive)?.booleanOrNull == true,
                )
            },
            httpsRequired = (resource["httpsRequired"] as? JsonPrimitive)?.booleanOrNull == true,
            links = networkLinks(),
        ).filter { p -> conns.none { it.uri.equals(p, ignoreCase = true) } }
        return resolveAddress(resource, conns, plain)
    }

    /**
     * The resolution itself, with the plain home addresses already chosen ([PlainAddress.candidates]): the tests give it one on a local
     * port, where the real rules would never find a private address.
     */
    internal suspend fun resolveAddress(resource: JsonObject, conns: List<ServerResolve.Conn>, plain: List<String>): ServerResolve.Conn? {
        val machineId = (resource["clientIdentifier"] as? JsonPrimitive)?.content
        val resolver = ServerResolve.Resolver(conns + plain.map { ServerResolve.Conn(it, local = false, relay = false) })
        resolver.result?.let { return null }
        val started = SystemClock.elapsedRealtime()
        fun elapsed() = SystemClock.elapsedRealtime() - started
        // Every probe and timer reports here; the resolver is read on one coroutine only.
        val events = Channel<() -> ServerResolve.Outcome?>(Channel.UNLIMITED)
        val calls = java.util.concurrent.ConcurrentLinkedQueue<okhttp3.Call>()
        // Why each address failed, for the log: refused, timed out, an HTTP status, or another server.
        val why = java.util.concurrent.ConcurrentHashMap<String, String>()
        val name = resource["name"]?.jsonPrimitive?.content ?: "Plex"
        return coroutineScope {
            val graceJob = launch { delay(resolver.graceMs); events.send { resolver.graceFired(elapsed()) } }
            val deadlineJob = launch { delay(resolver.deadlineMs); events.send { resolver.expired(elapsed()) } }
            for (c in resolver.candidates) {
                // A plain address is the strict kind of probe: no redirect, and an answer that names this server (a machine id is read, and equal).
                val isPlain = c.conn.uri in plain
                val call = (if (isPlain) plainProbe else probe).newCall(identityRequest(c.conn.uri))
                calls += call
                call.enqueue(object : okhttp3.Callback {
                    override fun onFailure(call: okhttp3.Call, e: IOException) {
                        if (!call.isCanceled()) why[c.kind] = (why[c.kind]?.let { "$it, " } ?: "") + (e::class.simpleName ?: "error")
                        events.trySend { resolver.report(c, false, elapsed()) }
                    }
                    override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                        val ok = response.use { res ->
                            res.isSuccessful && runCatching {
                                val mc = json.parseToJsonElement(res.body.string()).jsonObject["MediaContainer"] as? JsonObject
                                val answered = (mc?.get("machineIdentifier") as? JsonPrimitive)?.content
                                if (isPlain) ServerResolve.identityIsThisServer(answered, machineId) && !machineId.isNullOrEmpty()
                                else ServerResolve.identityMatches(answered, machineId)
                            }.getOrDefault(!isPlain).also { if (!it) why[c.kind] = (why[c.kind]?.let { w -> "$w, " } ?: "") + "another server" }
                        }
                        if (!response.isSuccessful) why[c.kind] = (why[c.kind]?.let { "$it, " } ?: "") + "HTTP ${response.code}"
                        events.trySend { resolver.report(c, ok, elapsed()) }
                    }
                })
            }
            var out: ServerResolve.Outcome? = null
            while (out == null) out = events.receive()()
            graceJob.cancel()
            deadlineJob.cancel()
            calls.forEach { it.cancel() }
            Log.i(TAG, "SERVER ADDRESS \"$name\": ${out.conn?.let { if (it.uri in plain) "home network plain http" else "${out.kind} ${it.uri.substringBefore("://")}" } ?: "none answered"} in ${elapsed()} ms of ${resolver.candidates.size} tried" +
                (if (why.isEmpty()) "" else "; failed: " + why.entries.joinToString("; ") { "${it.key} ${it.value}" }))
            out.conn
        }
    }

    /** A local server's name and id (I-057), from its own /identity and its libraries read with no token. */
    class LocalServer(val machineIdentifier: String, val name: String)

    /** The server wants a sign-in from this device: Plex's "allowed without auth" list does not take this network. */
    class PlexUnauthorizedException(val code: Int) : IOException("HTTP $code: this Plex server wants a sign-in")

    /** The saved address now answers as another Plex server (the address changed hands): for this server it is a dead address. */
    class AnotherServerException(url: String) : IOException("$url answers as another Plex server")

    /** What answered at the address is not a Plex server. */
    class NotPlexException : IOException("That address answered, but not as a Plex server")

    private val local by lazy { http.newBuilder().callTimeout(10, TimeUnit.SECONDS).build() }

    /**
     * LOCAL SERVER (NO PLEX.TV), the Apple TV's `PlexAPIService.checkLocalServer`: asks the server who it is (/identity answers without a
     * sign-in), then whether this network may read its libraries without one (/library/sections, no token). Throws
     * [PlexUnauthorizedException] on a 401 or 403 there, [NotPlexException] when /identity is not Plex's, [PlexHttpException] on any other
     * status. Nothing here goes to plex.tv, and no token is sent.
     */
    suspend fun checkLocalServer(url: String): LocalServer = withContext(Dispatchers.IO) {
        fun call(path: String): Pair<Int, String> = local.newCall(request("$url$path").build()).execute().use { it.code to it.body.string() }
        val (idCode, idBody) = call("/identity")
        if (idCode !in 200..299) throw PlexHttpException(idCode, "$url/identity")
        val id = runCatching { (json.parseToJsonElement(idBody).jsonObject["MediaContainer"] as JsonObject) }.getOrNull() ?: throw NotPlexException()
        val machine = (id["machineIdentifier"] as? JsonPrimitive)?.content.orEmpty()
        val (secCode, _) = call("/library/sections")
        if (secCode == 401 || secCode == 403) throw PlexUnauthorizedException(secCode)
        if (secCode !in 200..299) throw PlexHttpException(secCode, "$url/library/sections")
        // The server's own name, from its root, which answers once the sections did.
        val name = runCatching {
            val (code, body) = call("/")
            if (code !in 200..299) null else ((json.parseToJsonElement(body).jsonObject["MediaContainer"] as? JsonObject)?.get("friendlyName") as? JsonPrimitive)?.content?.takeIf { it.isNotEmpty() }
        }.getOrNull() ?: "Plex Server"
        LocalServer(machine, name)
    }

    suspend fun get(server: PlexServer, path: String): JsonObject =
        getJson("${server.url}$path", server.token).jsonObject

    /**
     * The server's collections from its movie and TV sections (nostalgex-collections.js
     * fetchPlexCollections), each with its members' keys. The server key is its address, as
     * the library's items carry it (`serverUrl`), so members resolve against this server only.
     */
    suspend fun collections(server: PlexServer, isSectionOn: ((String) -> Boolean)? = null): List<com.muellhaus.nostalgex.engine.ServerCollection> = withContext(Dispatchers.IO) {
        com.muellhaus.nostalgex.engine.Collections.fetchPlexCollections(com.muellhaus.nostalgex.engine.ServerIds.key(com.muellhaus.nostalgex.engine.ServerIds.idOf(server.machineIdentifier), server.url), { path -> kotlinx.coroutines.runBlocking { get(server, path) } }, isSectionOn = isSectionOn)
    }

    /**
     * Asks Plex's decision for a server stream before starting it, with the same query and
     * session (`/video/:/transcode/universal/decision`). Plex 1.43.5 refuses a start.m3u8 whose
     * session has no decision ("Denying access due to session lacking decision for transcode")
     * once this client has started that file before: measured on a lab server, a second tune of
     * the same film within minutes answered HTTP 400 and the card said the server wouldn't start
     * it; with the decision asked first, 4 of 4 starts answered 200. Blocking: call it off the
     * main thread. Returns the HTTP status and body, or null when nothing answered.
     */
    fun decision(startUrl: String): Pair<Int, String>? = runCatching {
        val url = startUrl.replace("/video/:/transcode/universal/start.m3u8", "/video/:/transcode/universal/decision")
        decisionHttp.newCall(Request.Builder().url(url).build()).execute().use { it.code to (it.body?.string() ?: "") }
    }.getOrNull()

    /**
     * An item's own audio streams (the bulk listing has none), for the commentary rule on a
     * server stream (#286, as the web tuner reads them). Blocking, at most 5 s; null on any failure.
     */
    fun audioStreams(server: String, token: String, ratingKey: String): List<com.muellhaus.nostalgex.engine.AudioPick.PlexAudio>? = runCatching {
        val url = "$server/library/metadata/$ratingKey".toHttpUrl().newBuilder().apply { if (PlexLocal.hasToken(token)) addQueryParameter("X-Plex-Token", token) }.build()
        decisionHttp.newCall(request(url.toString()).build()).execute().use { res ->
            if (!res.isSuccessful) return@runCatching null
            val o = json.parseToJsonElement(res.body.string()).jsonObject
            val part = ((((o["MediaContainer"] as? JsonObject)?.get("Metadata") as? JsonArray)?.firstOrNull() as? JsonObject)
                ?.get("Media") as? JsonArray)?.firstOrNull()?.let { (it as? JsonObject)?.get("Part") as? JsonArray }?.firstOrNull() as? JsonObject
            (part?.get("Stream") as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }
                .filter { (it["streamType"] as? JsonPrimitive)?.intOrNull == 2 }
                .mapNotNull { s ->
                    val id = (s["id"] as? JsonPrimitive)?.longOrNull ?: return@mapNotNull null
                    val selected = (s["selected"] as? JsonPrimitive)?.let { it.booleanOrNull ?: (it.intOrNull == 1) } ?: false
                    com.muellhaus.nostalgex.engine.AudioPick.PlexAudio(id, selected, s.str("title"), s.str("displayTitle"))
                }
        }
    }.getOrNull()

    /** At most 5 s: the startup watchdog only begins once the stream loads. */
    private val decisionHttp by lazy { http.newBuilder().callTimeout(5, java.util.concurrent.TimeUnit.SECONDS).build() }

    /** Ends a transcode this app started, by its own session id only. */
    fun stopTranscode(server: String, token: String, session: String) {
        val url = "$server/video/:/transcode/universal/stop".toHttpUrl().newBuilder()
            .addQueryParameter("session", session)
            .apply { if (PlexLocal.hasToken(token)) addQueryParameter("X-Plex-Token", token) }
            .build()
        http.newCall(Request.Builder().url(url).build()).enqueue(object : okhttp3.Callback {
            override fun onFailure(call: okhttp3.Call, e: IOException) {}
            override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) = response.close()
        })
    }

    companion object {
        private const val TAG = "Nostalgex"
        fun JsonObject.str(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString || it.content != "null" }?.content
        fun JsonObject.long(key: String): Long? = (this[key] as? JsonPrimitive)?.let { it.longOrNull ?: it.content.toDoubleOrNull()?.toLong() }
    }
}
