package com.asmrclient.mediahttp

import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class OkHttpRequestSessionManagerTest {
    @Test
    fun streamsResponseInBoundedChunks() {
        val server = MockWebServer()
        server.start()
        val manager = OkHttpRequestSessionManager(chunkSizeBytes = 4)
        try {
            val payload = ByteArray(11) { it.toByte() }
            server.enqueue(MockResponse().setBody(Buffer().write(payload)))
            manager.reserve("stream")

            val head = manager.open(
                "stream",
                "GET",
                loopbackUrl(server, "/large").toString(),
                emptyMap(),
                ByteArray(0),
                followRedirects = false,
                maxRedirects = 5,
                persistentConnection = true,
            )

            assertEquals(200, head["statusCode"])
            assertEquals(11L, head["contentLength"])
            val chunks = listOf(
                manager.readNextChunk("stream")!!,
                manager.readNextChunk("stream")!!,
                manager.readNextChunk("stream")!!,
            )
            assertTrue(chunks.all { it.size <= 4 })
            assertArrayEquals(payload, chunks.flatMap(ByteArray::asList).toByteArray())
            assertNull(manager.readNextChunk("stream"))
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun stripsSensitiveHeadersOnCrossOriginRedirect() {
        val first = MockWebServer()
        val second = MockWebServer()
        first.start()
        second.start()
        val manager = OkHttpRequestSessionManager()
        try {
            first.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .setHeader("Location", loopbackUrl(second, "/cover").toString()),
            )
            second.enqueue(MockResponse().setBody("cover"))
            manager.reserve("redirect")

            val head = manager.open(
                "redirect",
                "GET",
                loopbackUrl(first, "/redirect").toString(),
                mapOf(
                    "Authorization" to "Bearer private",
                    "Cookie" to "session=private",
                    "Referer" to "https://japaneseasmr.com/",
                    "X-Trace" to "keep",
                ),
                ByteArray(0),
                followRedirects = true,
                maxRedirects = 5,
                persistentConnection = true,
            )

            assertEquals(200, head["statusCode"])
            val originalRequest = first.takeRequest()
            assertEquals("https://japaneseasmr.com/", originalRequest.getHeader("Referer"))
            val redirectedRequest = second.takeRequest()
            assertNull(redirectedRequest.getHeader("Authorization"))
            assertNull(redirectedRequest.getHeader("Cookie"))
            assertNull(redirectedRequest.getHeader("Referer"))
            assertEquals("keep", redirectedRequest.getHeader("X-Trace"))
        } finally {
            manager.close()
            first.shutdown()
            second.shutdown()
        }
    }

    @Test
    fun preservesRefererOnSameOriginRedirect() {
        val server = MockWebServer()
        server.start()
        val manager = OkHttpRequestSessionManager()
        try {
            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .setHeader("Location", "/cover"),
            )
            server.enqueue(MockResponse().setBody("cover"))
            manager.reserve("same-origin-redirect")

            val head = manager.open(
                "same-origin-redirect",
                "GET",
                loopbackUrl(server, "/redirect").toString(),
                mapOf("Referer" to "https://japaneseasmr.com/"),
                ByteArray(0),
                followRedirects = true,
                maxRedirects = 5,
                persistentConnection = true,
            )

            assertEquals(200, head["statusCode"])
            assertEquals(
                listOf("https://japaneseasmr.com/", "https://japaneseasmr.com/"),
                listOf(server.takeRequest(), server.takeRequest())
                    .map { it.getHeader("Referer") },
            )
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun followsRequestRedirectSettingAndRewritesPostOn302() {
        val server = MockWebServer()
        server.start()
        val manager = OkHttpRequestSessionManager()
        try {
            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .setHeader("Location", "/target"),
            )
            server.enqueue(MockResponse().setBody("done"))
            manager.reserve("post-redirect")

            val head = manager.open(
                "post-redirect",
                "POST",
                loopbackUrl(server, "/start").toString(),
                mapOf("Content-Type" to "text/plain"),
                "hello".toByteArray(),
                followRedirects = true,
                maxRedirects = 5,
                persistentConnection = true,
            )
            val firstRequest = server.takeRequest()
            val redirectedRequest = server.takeRequest()

            assertEquals(200, head["statusCode"])
            assertEquals("POST", firstRequest.method)
            assertEquals("hello", firstRequest.body.readUtf8())
            assertEquals("GET", redirectedRequest.method)
            assertEquals(0, redirectedRequest.body.size)
            assertFalse(redirectedRequest.headers.names().contains("Content-Type"))
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    private fun loopbackUrl(server: MockWebServer, path: String) =
        server.url(path).newBuilder().host("127.0.0.1").build()
}
