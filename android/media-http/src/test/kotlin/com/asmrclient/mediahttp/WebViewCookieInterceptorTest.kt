package com.asmrclient.mediahttp

import okhttp3.CookieJar
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress

class WebViewCookieInterceptorTest {
    @Test
    fun attachesSyntheticWebViewCookiesOnlyToAllowedHttpsOrigins() {
        val requestedUrls = mutableListOf<String>()
        val interceptor = WebViewCookieInterceptor { url ->
            requestedUrls += url
            "cf_clearance=synthetic-clearance; session=synthetic-session"
        }
        val request = Request.Builder()
            .url("https://japaneseasmr.com/track")
            .build()

        val result = interceptor.requestWithWebViewCookies(request)

        assertEquals(
            "cf_clearance=synthetic-clearance; session=synthetic-session",
            result.header("Cookie"),
        )
        assertEquals(listOf("https://japaneseasmr.com/track"), requestedUrls)
    }

    @Test
    fun preservesAnExplicitCookieHeader() {
        val interceptor = WebViewCookieInterceptor {
            "cf_clearance=synthetic; challenge_session=webview"
        }
        val request = Request.Builder()
            .url("https://japaneseasmr.com/track")
            .header("cOoKiE", "session=explicit")
            .build()

        val result = interceptor.requestWithWebViewCookies(request)

        assertEquals(
            "session=explicit; cf_clearance=synthetic; challenge_session=webview",
            result.header("Cookie"),
        )
    }

    @Test
    fun refreshedWebViewCookieReplacesAnExplicitCookieWithTheSameName() {
        val interceptor = WebViewCookieInterceptor {
            "cf_clearance=fresh; challenge_session=webview"
        }
        val request = Request.Builder()
            .url("https://japaneseasmr.com/track")
            .header("Cookie", "cf_clearance=stale; session=explicit")
            .build()

        val result = interceptor.requestWithWebViewCookies(request)

        assertEquals(
            "cf_clearance=fresh; session=explicit; challenge_session=webview",
            result.header("Cookie"),
        )
    }

    @Test
    fun preservesSameNameWebViewCookiesThatApplyToDifferentPaths() {
        val interceptor = WebViewCookieInterceptor {
            "session=site-root; session=media-path; cf_clearance=fresh"
        }
        val request = Request.Builder()
            .url("https://japaneseasmr.com/media/track")
            .build()

        val result = interceptor.requestWithWebViewCookies(request)

        assertEquals(
            "session=site-root; session=media-path; cf_clearance=fresh",
            result.header("Cookie"),
        )
    }

    @Test
    fun overridesUserAgentOnlyForAllowedOriginsAndRestoresItAfterRedirect() {
        val requestedUrls = mutableListOf<String>()
        val interceptor = WebViewCookieInterceptor(
            cookieHeaderForUrl = { null },
            userAgentForUrl = { url ->
                requestedUrls += url
                "Synthetic-WebView-UA"
            },
        )
        val firstRequest = interceptor.requestWithWebViewCookies(
            Request.Builder()
                .url("https://japaneseasmr.com/start")
                .header("User-Agent", "Synthetic-App-UA")
                .build(),
        )
        val audioRequest = interceptor.requestWithWebViewCookies(
            firstRequest.newBuilder()
                .url("https://v.weeab0o.xyz/track")
                .build(),
        )
        val outsideRequest = interceptor.requestWithWebViewCookies(
            audioRequest.newBuilder()
                .url("https://outside.example/track")
                .build(),
        )

        assertEquals("Synthetic-WebView-UA", firstRequest.header("User-Agent"))
        assertEquals("Synthetic-WebView-UA", audioRequest.header("User-Agent"))
        assertEquals("Synthetic-App-UA", outsideRequest.header("User-Agent"))
        assertEquals(
            listOf(
                "https://japaneseasmr.com/start",
                "https://v.weeab0o.xyz/track",
            ),
            requestedUrls,
        )
    }

    @Test
    fun realSameOriginRedirectPreservesAnExplicitCookieHeader() {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(
                MockResponse().setResponseCode(302).setHeader("Location", "/next"),
            )
            server.enqueue(MockResponse().setBody("done"))
            val client = OkHttpClient.Builder()
                .cookieJar(CookieJar.NO_COOKIES)
                .addInterceptor(InitialCookieScopeInterceptor())
                .addNetworkInterceptor(WebViewCookieInterceptor { null })
                .build()

            client.newCall(
                Request.Builder()
                    .url(server.url("/start"))
                    .header("Cookie", "session=synthetic-explicit")
                    .build(),
            ).execute().use { response ->
                assertEquals(200, response.code)
            }

            assertEquals("session=synthetic-explicit", server.takeRequest().getHeader("Cookie"))
            assertEquals("session=synthetic-explicit", server.takeRequest().getHeader("Cookie"))
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun realCrossOriginRedirectRemovesAnExplicitCookieHeader() {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(
                MockResponse()
                    .setResponseCode(302)
                    .setHeader(
                        "Location",
                        "http://outside.example:${server.port}/track",
                    ),
            )
            server.enqueue(MockResponse().setBody("done"))
            val loopback = InetAddress.getByName("127.0.0.1")
            val client = OkHttpClient.Builder()
                .cookieJar(CookieJar.NO_COOKIES)
                .dns(
                    object : Dns {
                        override fun lookup(hostname: String): List<InetAddress> =
                            if (hostname == "japaneseasmr.com" ||
                                hostname == "outside.example"
                            ) {
                                listOf(loopback)
                            } else {
                                Dns.SYSTEM.lookup(hostname)
                            }
                    }
                )
                .addNetworkInterceptor(WebViewCookieInterceptor { null })
                .addInterceptor(InitialCookieScopeInterceptor())
                .build()

            client.newCall(
                Request.Builder()
                    .url(
                        server.url("/start")
                            .newBuilder()
                            .host("japaneseasmr.com")
                            .build(),
                    )
                    .header("Cookie", "session=synthetic-explicit")
                    .build(),
            ).execute().use { response ->
                assertEquals(200, response.code)
            }

            assertEquals("session=synthetic-explicit", server.takeRequest().getHeader("Cookie"))
            assertNull(server.takeRequest().getHeader("Cookie"))
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun removesImportedCookiesFromCrossHostRedirectRequests() {
        val requestedUrls = mutableListOf<String>()
        val interceptor = WebViewCookieInterceptor { url ->
            requestedUrls += url
            if (url.contains("japaneseasmr.com")) {
                "cf_clearance=synthetic-ja"
            } else {
                "cf_clearance=synthetic-media"
            }
        }
        val firstRequest = interceptor.requestWithWebViewCookies(
            Request.Builder().url("https://japaneseasmr.com/start").build(),
        )
        val redirectedRequest = interceptor.requestWithWebViewCookies(
            firstRequest.newBuilder()
                .url("https://v.weeab0o.xyz/track")
                .build(),
        )

        assertEquals("cf_clearance=synthetic-ja", firstRequest.header("Cookie"))
        assertEquals("cf_clearance=synthetic-media", redirectedRequest.header("Cookie"))
        assertEquals(
            listOf(
                "https://japaneseasmr.com/start",
                "https://v.weeab0o.xyz/track",
            ),
            requestedUrls,
        )
    }

    @Test
    fun replacesExplicitCookiesWithTheRedirectOriginWebViewCookies() {
        val requestedUrls = mutableListOf<String>()
        val interceptor = WebViewCookieInterceptor(
            cookieHeaderForUrl = { url ->
                requestedUrls += url
                when {
                    url.contains("japaneseasmr.com") -> "cf_clearance=site-cookie"
                    url.contains("v.weeab0o.xyz") -> "cf_clearance=media-cookie"
                    else -> null
                }
            },
            userAgentForUrl = { null },
        )
        val firstRequest = interceptor.requestWithWebViewCookies(
            Request.Builder()
                .url("https://japaneseasmr.com/redirect")
                .header("Cookie", "session=explicit")
                .build(),
        )
        val redirectedRequest = interceptor.requestWithWebViewCookies(
            firstRequest.newBuilder()
                .url("https://v.weeab0o.xyz/track")
                .build(),
        )

        assertEquals(
            "session=explicit; cf_clearance=site-cookie",
            firstRequest.header("Cookie"),
        )
        assertEquals("cf_clearance=media-cookie", redirectedRequest.header("Cookie"))
        assertEquals(
            listOf(
                "https://japaneseasmr.com/redirect",
                "https://v.weeab0o.xyz/track",
            ),
            requestedUrls,
        )
    }

    @Test
    fun removesImportedCookiesWhenRedirectLeavesTheAllowlist() {
        val requestedUrls = mutableListOf<String>()
        val interceptor = WebViewCookieInterceptor { url ->
            requestedUrls += url
            "cf_clearance=synthetic"
        }
        val firstRequest = interceptor.requestWithWebViewCookies(
            Request.Builder().url("https://japaneseasmr.com/start").build(),
        )
        val redirectedRequest = interceptor.requestWithWebViewCookies(
            firstRequest.newBuilder()
                .url("https://media.example/track")
                .build(),
        )

        assertEquals("cf_clearance=synthetic", firstRequest.header("Cookie"))
        assertNull(redirectedRequest.header("Cookie"))
        assertEquals(listOf("https://japaneseasmr.com/start"), requestedUrls)
    }

    @Test
    fun doesNotReadOrAttachCookiesOrUserAgentsForOtherOrigins() {
        var cookieProviderCalls = 0
        var userAgentProviderCalls = 0
        val interceptor = WebViewCookieInterceptor(
            cookieHeaderForUrl = {
                cookieProviderCalls++
                "cf_clearance=synthetic"
            },
            userAgentForUrl = {
                userAgentProviderCalls++
                "Synthetic-WebView-UA"
            },
        )
        val requests = listOf(
            "https://sub.japaneseasmr.com/track",
            "https://weeab0.xyz/track",
            "https://v.weeab0.xyz/track",
            "https://v.weeab0.xyz.evil.example/track",
            "http://japaneseasmr.com/track",
            "https://japaneseasmr.com:444/track",
        ).map { url ->
            interceptor.requestWithWebViewCookies(
                Request.Builder().url(url).build(),
            )
        }

        assertTrue(requests.all { it.header("Cookie") == null })
        assertTrue(requests.all { it.header("User-Agent") == null })
        assertEquals(0, cookieProviderCalls)
        assertEquals(0, userAgentProviderCalls)
    }

    @Test
    fun acceptsVerificationBridgeUrlOnlyForJapaneseAsmrHttpsOrigin() {
        assertEquals(
            "https://japaneseasmr.com/153271",
            JapaneseAsmrWebViewCookiePolicy
                .verificationTarget("https://japaneseasmr.com/153271")
                ?.toString(),
        )
        assertNull(
            JapaneseAsmrWebViewCookiePolicy
                .verificationTarget("https://japaneseasmr.com.evil.example/"),
        )
        assertNull(
            JapaneseAsmrWebViewCookiePolicy
                .verificationTarget("http://japaneseasmr.com/"),
        )
        assertNull(JapaneseAsmrWebViewCookiePolicy.verificationTarget(mapOf("url" to "https://japaneseasmr.com/")))
    }

    @Test
    fun detectsAUsableClearanceCookieWithoutExposingItsValue() {
        assertTrue(
            JapaneseAsmrWebViewCookiePolicy.hasClearanceCookie(
                "other=synthetic; cf_clearance=synthetic-clearance",
            ),
        )
        assertFalse(
            JapaneseAsmrWebViewCookiePolicy.hasClearanceCookie(
                "not_cf_clearance=synthetic; cf_clearance=",
            ),
        )
    }
}
