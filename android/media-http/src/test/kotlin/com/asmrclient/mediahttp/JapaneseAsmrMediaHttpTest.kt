package com.asmrclient.mediahttp

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class JapaneseAsmrMediaHttpTest {
    @Test
    fun refreshesCookiesForTheChallengedOriginAndRepeatsTheOriginalRangeRequest() {
        var verifiedOrigin: String? = null
        var waitCount = 0
        val mediaRequests = mutableListOf<Request>()
        var cookie: String? = null
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(
                MockResponse().setResponseCode(403)
                    .setHeader("cf-mitigated", "challenge")
                    .setHeader("Content-Type", "text/html")
                    .setBody("<html>challenge fixture</html>"),
            )
            server.enqueue(
                MockResponse().setResponseCode(206)
                    .setHeader("Content-Type", "audio/mp4")
                    .setBody("media"),
            )
            val client = clientFor(server, mediaRequests) { url, isCancelled ->
                waitCount++
                assertTrue(!isCancelled())
                verifiedOrigin = url.toString()
                cookie = "cf_clearance=synthetic-media"
                true
            }

            client.newCall(request(server.url("/track.m4a").toString()))
                .execute().use { result ->
                assertEquals(206, result.code)
                assertEquals("media", result.body!!.string())
            }

            assertEquals(server.url("/track.m4a").toString(), verifiedOrigin)
            assertEquals(1, waitCount)
            assertEquals(2, mediaRequests.size)
            assertEquals(listOf("bytes=100-119", "bytes=100-119"), mediaRequests.map { it.header("Range") })
            assertEquals(listOf(REFERER, REFERER), mediaRequests.map { it.header("Referer") })
            assertEquals(
                listOf("Synthetic-Android-WebView", "Synthetic-Android-WebView"),
                mediaRequests.map { it.header("User-Agent") },
            )
            assertEquals(listOf(null, "cf_clearance=synthetic-media"), mediaRequests.map { it.header("Cookie") })
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun doesNotOpenAnotherDialogOrReturnTheChallengeBodyIfRetryIsStillChallenged() {
        var waits = 0
        val requests = mutableListOf<Request>()
        val server = MockWebServer()
        server.start()
        try {
            repeat(2) {
                server.enqueue(
                    MockResponse().setResponseCode(403)
                        .setHeader("cf-mitigated", "challenge")
                        .setHeader("Content-Type", "text/html")
                        .setBody("<html>challenge fixture</html>"),
                )
            }
            val client = clientFor(server, requests) { _, _ ->
                waits++
                true
            }

            assertThrows(IOException::class.java) {
                client.newCall(request(server.url("/track.m4a").toString()))
                    .execute().close()
            }
            assertEquals(2, requests.size)
            assertEquals(1, waits)
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun decliningVerificationDoesNotRepeatTheRequest() {
        var waits = 0
        val requests = mutableListOf<Request>()
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(
                MockResponse().setResponseCode(403)
                    .setHeader("cf-mitigated", "challenge")
                    .setHeader("Content-Type", "text/html")
                    .setBody("<html>challenge fixture</html>"),
            )
            val client = clientFor(server, requests) { _, _ ->
                waits++
                false
            }

            assertThrows(IOException::class.java) {
                client.newCall(request(server.url("/track.m4a").toString()))
                    .execute().close()
            }
            assertEquals(1, requests.size)
            assertEquals(1, waits)
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun retryAddsFreshClearanceWithoutDroppingAnExplicitCookie() {
        val requests = mutableListOf<Request>()
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(
                MockResponse().setResponseCode(403)
                    .setHeader("cf-mitigated", "challenge")
                    .setHeader("Content-Type", "text/html")
                    .setBody("<html>challenge fixture</html>"),
            )
            server.enqueue(MockResponse().setResponseCode(206).setBody("media"))
            val client = clientFor(
                server,
                requests,
                freshCookieForUrl = {
                    "cf_clearance=synthetic-media; __cf_bm=synthetic-bot"
                },
            ) { _, _ -> true }

            client.newCall(
                request(server.url("/track.m4a").toString())
                    .newBuilder()
                    .header("Cookie", "session=synthetic-session")
                    .build(),
            ).execute().use { result ->
                assertEquals("media", result.body!!.string())
            }

            assertEquals("session=synthetic-session", requests[0].header("Cookie"))
            assertEquals(
                "session=synthetic-session; cf_clearance=synthetic-media; __cf_bm=synthetic-bot",
                requests[1].header("Cookie"),
            )
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun clearanceForTheRedirectTargetIsNotAttachedToTheOriginalPath() {
        val requests = mutableListOf<Request>()
        MockWebServer().use { server ->
            val original = server.url("/public/start")
            val target = server.url("/media/track.m4a")
            repeat(2) { attempt ->
                server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", target))
                server.enqueue(
                    if (attempt == 0) {
                        MockResponse().setResponseCode(403).setHeader("cf-mitigated", "challenge")
                    } else {
                        MockResponse().setResponseCode(206).setBody("media")
                    },
                )
            }
            val client = clientFor(
                server,
                requests,
                freshCookieForUrl = { url -> if (url == target.toString()) "cf_clearance=media" else null },
            ) { verifiedUrl, _ ->
                assertEquals(target, verifiedUrl)
                true
            }

            client.newCall(
                request(original.toString()).newBuilder()
                    .header("Cookie", "session=caller")
                    .header("Origin", "https://japaneseasmr.com")
                    .build(),
            ).execute().use { result ->
                assertEquals(206, result.code)
                assertEquals("media", result.body!!.string())
            }

            assertEquals(
                listOf("session=caller", "session=caller", "session=caller", "session=caller; cf_clearance=media"),
                requests.map { it.header("Cookie") },
            )
            assertEquals(listOf("bytes=100-119", "bytes=100-119"), listOf(requests[0], requests[2]).map {
                it.header("Range")
            })
            assertEquals("https://japaneseasmr.com", requests[3].header("Origin"))
        }
    }

    @Test
    fun aChallengeAtAnUnapprovedRedirectTargetNeverOpensVerification() {
        var waits = 0
        val requests = mutableListOf<Request>()
        MockWebServer().use { server ->
            val initial = server.url("/start")
            val redirected = server.url("/outside/track.m4a")
            server.enqueue(MockResponse().setResponseCode(302).setHeader("Location", redirected))
            server.enqueue(MockResponse().setResponseCode(403).setHeader("cf-mitigated", "challenge"))
            // An incorrect replay must not hang waiting for another response.
            server.enqueue(MockResponse().setResponseCode(403).setHeader("cf-mitigated", "challenge"))
            val client = clientFor(server, requests, allowedOrigin = { it == initial }) { _, _ ->
                waits++
                true
            }

            assertThrows(IOException::class.java) {
                client.newCall(request(initial.toString())).execute().close()
            }
            assertEquals(0, waits)
            assertEquals(2, requests.size)
        }
    }

    @Test
    fun doesNotPromptForAPageRequestABackgroundDownloadOrAnUnapprovedOrigin() {
        var waits = 0
        val requests = mutableListOf<Request>()
        val server = MockWebServer()
        server.start()
        try {
            repeat(3) {
                server.enqueue(
                    MockResponse().setResponseCode(403)
                        .setHeader("cf-mitigated", "challenge")
                        .setHeader("Content-Type", "text/html")
                        .setBody("<html>challenge fixture</html>"),
                )
            }
            val pageClient = OkHttpClient.Builder()
                .addInterceptor(InitialCookieScopeInterceptor())
                .addNetworkInterceptor(WebViewCookieInterceptor { null })
                .build()
            pageClient.newCall(request(server.url("/page").toString()))
                .execute().use { result -> assertEquals(403, result.code) }

            val backgroundClient = clientFor(
                server,
                requests,
                allowInteractiveVerification = false,
            ) { _, _ ->
                waits++
                true
            }
            assertThrows(IOException::class.java) {
                backgroundClient.newCall(request(server.url("/background").toString()))
                    .execute().close()
            }
            val unapprovedClient = clientFor(
                server,
                requests,
                allowedOrigin = { false },
            ) { _, _ ->
                waits++
                true
            }
            unapprovedClient.newCall(request(server.url("/external").toString()))
                .execute().use { result -> assertEquals(403, result.code) }
        } finally {
            server.shutdown()
        }
        assertEquals(0, waits)
    }

    @Test
    fun detectsUnmarkedChallengeButDoesNotPromptForOrdinaryHtmlOr403() {
        var waits = 0
        val requests = mutableListOf<Request>()
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(
                MockResponse().setResponseCode(200)
                    .setHeader("Content-Type", "text/html")
                    .setBody("<html><title>Just a moment...</title><div id=\"challenge-running\"></div></html>"),
            )
            server.enqueue(MockResponse().setResponseCode(206).setBody("audio"))
            server.enqueue(
                MockResponse().setResponseCode(200)
                    .setHeader("Content-Type", "application/xhtml+xml")
                    .setBody("<html>not audio</html>"),
            )
            server.enqueue(
                MockResponse().setResponseCode(403)
                    .setHeader("Content-Type", "text/html")
                    .setBody("<html>Forbidden</html>"),
            )
            val client = clientFor(server, requests) { _, _ ->
                waits++
                true
            }

            client.newCall(request(server.url("/unmarked-challenge").toString()))
                .execute().use { result -> assertEquals("audio", result.body!!.string()) }
            assertThrows(IOException::class.java) {
                client.newCall(request(server.url("/html").toString()))
                    .execute().close()
            }
            client.newCall(request(server.url("/forbidden").toString()))
                .execute().use { result -> assertEquals(403, result.code) }
            assertEquals(1, waits)
            assertEquals(4, requests.size)
        } finally {
            server.shutdown()
        }
    }

    private fun request(url: String): Request =
        Request.Builder()
            .url(url)
            .header("Range", "bytes=100-119")
            .header("Referer", REFERER)
            .build()

    private fun clientFor(
        server: MockWebServer,
        requests: MutableList<Request>,
        allowInteractiveVerification: Boolean = true,
        allowedOrigin: (okhttp3.HttpUrl) -> Boolean = { true },
        freshCookieForUrl: (String) -> String? = { "cf_clearance=synthetic-media" },
        verifier: (okhttp3.HttpUrl, () -> Boolean) -> Boolean,
    ): OkHttpClient {
        var verified = false
        val cookieForUrl: (String) -> String? = { url ->
            if (verified) freshCookieForUrl(url) else null
        }
        val webViewCookies = WebViewCookieInterceptor(
            cookieHeaderForUrl = cookieForUrl,
            userAgentForUrl = { "Synthetic-Android-WebView" },
            isAllowedOrigin = { true },
        )
        return OkHttpClient.Builder()
            .addInterceptor(InitialCookieScopeInterceptor())
            .addInterceptor(
                JapaneseAsmrMediaChallengeInterceptor(
                    verifier = { url, isCancelled ->
                        val accepted = verifier(url, isCancelled)
                        if (accepted) verified = true
                        accepted
                    },
                    isAllowedOrigin = allowedOrigin,
                    allowInteractiveVerification = allowInteractiveVerification,
                ),
            )
            .addNetworkInterceptor { chain ->
                val media = webViewCookies.requestWithWebViewCookies(chain.request())
                requests += media
                chain.proceed(media)
            }
            .build()
    }

    private companion object {
        const val REFERER = "https://japaneseasmr.com/"
    }
}
