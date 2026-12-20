package com.asmrclient.mediahttp

import android.net.Uri
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.common.util.UnstableApi
import okhttp3.Request
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
@androidx.annotation.OptIn(UnstableApi::class)
class MediaHttpClientTest {
    @Test
    fun stripsAuthorizationOnCrossHostRedirect() {
        val first = MockWebServer()
        val second = MockWebServer()
        first.start()
        second.start()
        try {
            first.enqueue(
                MockResponse().setResponseCode(302)
                    .setHeader(
                        "Location",
                        loopbackUrl(second, "/audio").toString()
                    )
            )
            second.enqueue(MockResponse().setBody("ok"))

            MediaHttpClient.get().newCall(
                Request.Builder()
                    .url(first.url("/redirect"))
                    .header("Authorization", "Bearer private")
                    .build()
            ).execute().use { response ->
                assertEquals(200, response.code)
                assertEquals(
                    "Bearer private",
                    first.takeRequest().getHeader("Authorization")
                )
            }
            assertNull(second.takeRequest().getHeader("Authorization"))
        } finally {
            first.shutdown()
            second.shutdown()
        }
    }

    @Test
    fun rangeRequestsSupportSeekOffsets() {
        val server = MockWebServer()
        server.start()
        try {
            val payload = ByteArray(50) { it.toByte() }
            server.enqueue(
                MockResponse().setResponseCode(206)
                    .setHeader("Content-Range", "bytes 100-149/1000")
                    .setBody(okio.Buffer().write(payload))
            )
            val source = OkHttpDataSource.Factory(MediaHttpClient.get()).createDataSource()

            source.open(
                DataSpec.Builder()
                    .setUri(Uri.parse(loopbackUrl(server, "/media").toString()))
                    .setPosition(100)
                    .setLength(50)
                    .build()
            )
            val received = ByteArray(50)
            assertEquals(50, source.read(received, 0, received.size))
            source.close()

            assertArrayEquals(payload, received)
            assertEquals("bytes=100-149", server.takeRequest().getHeader("Range"))
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun clientDoesNotPersistCookiesBetweenRequests() {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setHeader("Set-Cookie", "session=private").setBody("one"))
            server.enqueue(MockResponse().setBody("two"))
            val client = MediaHttpClient.get()
            client.newCall(Request.Builder().url(loopbackUrl(server, "/one")).build()).execute().close()
            client.newCall(Request.Builder().url(loopbackUrl(server, "/two")).build()).execute().close()

            assertNull(server.takeRequest().getHeader("Cookie"))
            assertNull(server.takeRequest().getHeader("Cookie"))
        } finally {
            server.shutdown()
        }
    }

    private fun loopbackUrl(server: MockWebServer, path: String) =
        server.url(path).newBuilder().host("127.0.0.1").build()
}
