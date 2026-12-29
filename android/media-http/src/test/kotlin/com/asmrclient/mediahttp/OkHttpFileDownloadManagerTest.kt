package com.asmrclient.mediahttp

import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.OkHttpClient
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.io.File
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
class OkHttpFileDownloadManagerTest {
    @get:Rule
    val temporaryFolder = TemporaryFolder()

    @Test
    fun streamsFileWithRequestHeadersToDestination() {
        val server = MockWebServer()
        server.start()
        val events = CopyOnWriteArrayList<Map<String, Any?>>()
        val completed = CountDownLatch(1)
        val manager = OkHttpFileDownloadManager { event ->
            events.add(event)
            if (event["state"] == "completed") completed.countDown()
        }
        try {
            val payload = ByteArray(512 * 1024) { (it % 251).toByte() }
            server.enqueue(MockResponse().setBody(Buffer().write(payload)))
            val destination = File(temporaryFolder.root, "eara-track.m4a")

            assertTrue(
                manager.start(
                    "eara-download",
                    loopbackUrl(server, "/track.m4a"),
                    destination,
                    mapOf(
                        "Referer" to "https://eara.example/work/123",
                        "X-Download-Token" to "test-token",
                    ),
                ),
            )
            assertTrue(completed.await(5, TimeUnit.SECONDS))

            val request = server.takeRequest()
            assertTrue(request.path!!.endsWith("/track.m4a"))
            assertTrue(request.getHeader("Referer") == "https://eara.example/work/123")
            assertTrue(request.getHeader("X-Download-Token") == "test-token")
            assertArrayEquals(payload, destination.readBytes())
            assertTrue(events.any { it["state"] == "downloading" })
            assertTrue(events.any { it["state"] == "completed" })
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun rejectsHttpErrorsWithoutLeavingACompletedFile() {
        val server = MockWebServer()
        server.start()
        val events = CopyOnWriteArrayList<Map<String, Any?>>()
        val failed = CountDownLatch(1)
        val manager = OkHttpFileDownloadManager { event ->
            events.add(event)
            if (event["state"] == "failed") failed.countDown()
        }
        try {
            server.enqueue(MockResponse().setResponseCode(403).setBody("forbidden"))
            val destination = File(temporaryFolder.root, "rejected.m4a")

            assertTrue(
                manager.start(
                    "eara-denied",
                    loopbackUrl(server, "/denied.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(failed.await(5, TimeUnit.SECONDS))

            assertFalse(destination.exists())
            assertTrue(events.any { (it["error"] as? String).orEmpty().contains("403") })
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun removesFailedDownloadWithoutLeavingItsDestination() {
        val server = MockWebServer()
        server.start()
        val failed = CountDownLatch(1)
        val manager = OkHttpFileDownloadManager { event ->
            if (event["state"] == "failed") failed.countDown()
        }
        try {
            server.enqueue(MockResponse().setResponseCode(403).setBody("forbidden"))
            val destination = File(temporaryFolder.root, "failed.m4a")

            assertTrue(
                manager.start(
                    "eara-failed-remove",
                    loopbackUrl(server, "/failed.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(failed.await(5, TimeUnit.SECONDS))

            assertTrue(manager.remove("eara-failed-remove", destination))
            assertFalse(destination.exists())
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun cancellationStopsTheRequestAndRemovesPartialFile() {
        val server = MockWebServer()
        server.start()
        val downloading = CountDownLatch(1)
        val cancelled = CountDownLatch(1)
        val manager = OkHttpFileDownloadManager { event ->
            if (event["state"] == "downloading") downloading.countDown()
            if (event["state"] == "cancelled") cancelled.countDown()
        }
        try {
            server.enqueue(
                MockResponse()
                    .setBody(Buffer().write(ByteArray(4 * 1024 * 1024) { 7 }))
                    .throttleBody(1024, 10, TimeUnit.MILLISECONDS),
            )
            val destination = File(temporaryFolder.root, "cancelled.m4a")

            assertTrue(
                manager.start(
                    "eara-cancel",
                    loopbackUrl(server, "/slow.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(downloading.await(5, TimeUnit.SECONDS))
            assertTrue(manager.cancel("eara-cancel"))
            assertTrue(cancelled.await(5, TimeUnit.SECONDS))

            assertFalse(destination.exists())
            assertTrue(temporaryFolder.root.listFiles().orEmpty().isEmpty())
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun removesACompletedFile() {
        val server = MockWebServer()
        server.start()
        val completed = CountDownLatch(1)
        val removed = CountDownLatch(1)
        val manager = OkHttpFileDownloadManager { event ->
            if (event["state"] == "completed") completed.countDown()
            if (event["state"] == "removed") removed.countDown()
        }
        try {
            server.enqueue(MockResponse().setBody("downloaded"))
            val destination = File(temporaryFolder.root, "remove-me.m4a")
            assertTrue(
                manager.start(
                    "eara-remove",
                    loopbackUrl(server, "/remove.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(completed.await(5, TimeUnit.SECONDS))
            assertTrue(manager.remove("eara-remove", destination))
            assertTrue(removed.await(5, TimeUnit.SECONDS))
            assertFalse(destination.exists())
        } finally {
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun removingCancelledTaskDoesNotDeleteRetryAtTheSamePath() {
        val server = MockWebServer()
        server.start()
        val oldRequestEntered = CountDownLatch(1)
        val releaseOldRequest = CountDownLatch(1)
        val newDownloadCompleted = CountDownLatch(1)
        val oldDownloadRemoved = CountDownLatch(1)
        val client = OkHttpClient.Builder()
            .addInterceptor { chain ->
                if (chain.request().url.encodedPath == "/old.m4a") {
                    oldRequestEntered.countDown()
                    check(releaseOldRequest.await(5, TimeUnit.SECONDS))
                    throw IOException("cancelled")
                }
                chain.proceed(chain.request())
            }
            .build()
        val manager = OkHttpFileDownloadManager(client) { event ->
            when {
                event["id"] == "eara-old" && event["state"] == "removed" ->
                    oldDownloadRemoved.countDown()
                event["id"] == "eara-retry" && event["state"] == "completed" ->
                    newDownloadCompleted.countDown()
            }
        }
        try {
            server.enqueue(MockResponse().setBody("new download"))
            val destination = File(temporaryFolder.root, "retry.m4a")
            assertTrue(
                manager.start(
                    "eara-old",
                    loopbackUrl(server, "/old.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(oldRequestEntered.await(5, TimeUnit.SECONDS))
            assertTrue(manager.remove("eara-old", destination))

            assertTrue(
                manager.start(
                    "eara-retry",
                    loopbackUrl(server, "/retry.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(newDownloadCompleted.await(5, TimeUnit.SECONDS))
            releaseOldRequest.countDown()
            assertTrue(oldDownloadRemoved.await(5, TimeUnit.SECONDS))

            assertArrayEquals("new download".toByteArray(), destination.readBytes())
        } finally {
            releaseOldRequest.countDown()
            manager.close()
            server.shutdown()
        }
    }

    @Test
    fun closesActiveTaskAsPausedAndCanRestartIt() {
        val firstServer = MockWebServer()
        val secondServer = MockWebServer()
        firstServer.start()
        secondServer.start()
        val downloading = CountDownLatch(1)
        val paused = CountDownLatch(1)
        val completed = CountDownLatch(1)
        val firstManager = OkHttpFileDownloadManager { event ->
            if (event["state"] == "downloading") downloading.countDown()
            if (event["state"] == "paused") paused.countDown()
        }
        val secondManager = OkHttpFileDownloadManager { event ->
            if (event["state"] == "completed") completed.countDown()
        }
        try {
            firstServer.enqueue(
                MockResponse()
                    .setBody(Buffer().write(ByteArray(4 * 1024 * 1024) { 9 }))
                    .throttleBody(1024, 10, TimeUnit.MILLISECONDS),
            )
            val destination = File(temporaryFolder.root, "restart.m4a")
            assertTrue(
                firstManager.start(
                    "eara-restart",
                    loopbackUrl(firstServer, "/slow.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(downloading.await(5, TimeUnit.SECONDS))
            firstManager.close()
            assertTrue(paused.await(5, TimeUnit.SECONDS))
            assertFalse(destination.exists())
            assertTrue(temporaryFolder.root.listFiles().orEmpty().isEmpty())

            secondServer.enqueue(MockResponse().setBody("restarted"))
            assertTrue(
                secondManager.start(
                    "eara-restart",
                    loopbackUrl(secondServer, "/track.m4a"),
                    destination,
                    emptyMap(),
                ),
            )
            assertTrue(completed.await(5, TimeUnit.SECONDS))
            assertArrayEquals("restarted".toByteArray(), destination.readBytes())
        } finally {
            firstManager.close()
            secondManager.close()
            firstServer.shutdown()
            secondServer.shutdown()
        }
    }

    private fun loopbackUrl(server: MockWebServer, path: String): String =
        server.url(path).newBuilder().host("127.0.0.1").build().toString()
}
