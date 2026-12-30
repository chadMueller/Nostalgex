package com.muellhaus.nostalgex

import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.io.IOException
import java.net.InetSocketAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** A music lookup in flight ends the moment it is cancelled (a server or library switch must not wait out the 30 s call timeout). */
class MusicHttpCancelTest {
    private lateinit var server: HttpServer
    private val inHandler = CountDownLatch(1)
    private val release = CountDownLatch(1)
    @Volatile private var answer: Pair<Int, String>? = null
    private val http = OkHttpClient.Builder().callTimeout(30, TimeUnit.SECONDS).build()

    @Before fun start() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { ex ->
            inHandler.countDown()
            val a = answer
            if (a == null) {
                release.await(20, TimeUnit.SECONDS)          // an answer that never comes
                ex.close()
            } else {
                val bytes = a.second.toByteArray()
                ex.sendResponseHeaders(a.first, bytes.size.toLong()); ex.responseBody.use { it.write(bytes) }
            }
        }
        server.start()
    }

    @After fun stop() { release.countDown(); server.stop(0) }

    private fun call() = http.newCall(Request.Builder().url("http://127.0.0.1:${server.address.port}/x").build())

    @Test fun aCancelEndsARequestInFlightAtOnce() = runBlocking {
        val call = call()
        val job = launch(Dispatchers.Default) { awaitBody(call, "test") }
        assertTrue("the request reached the server", inHandler.await(5, TimeUnit.SECONDS))
        val t0 = System.nanoTime()
        job.cancelAndJoin()
        val ms = (System.nanoTime() - t0) / 1_000_000
        assertTrue("the cancel took $ms ms", ms < 1_000)
        assertTrue("the call itself was cancelled, not left to time out", call.isCanceled())
    }

    @Test fun aGoodAnswerIsItsBody() = runBlocking {
        answer = 200 to """{"ok":true}"""
        assertEquals("""{"ok":true}""", awaitBody(call(), "test"))
    }

    @Test fun aNon200IsAnIOExceptionNamingTheHost() = runBlocking {
        answer = 503 to "busy"
        try { awaitBody(call(), "musicbrainz.org"); fail("a 503 is a failed lookup") } catch (e: IOException) {
            assertTrue(e.message!!.contains("503") && e.message!!.contains("musicbrainz.org"))
        }
    }
}
