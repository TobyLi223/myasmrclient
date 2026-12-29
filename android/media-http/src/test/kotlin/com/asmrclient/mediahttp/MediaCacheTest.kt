package com.asmrclient.mediahttp

import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.cache.CacheDataSink
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.hls.offline.HlsDownloader
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
@androidx.annotation.OptIn(UnstableApi::class)
class MediaCacheTest {
    @Test
    fun cancelledConcurrentDownloadKeepsNamespacePinnedUntilAllTasksFinish() {
        val pins = NamespaceDownloadPins()
        var pinCalls = 0
        var unpinCalls = 0

        pins.begin("track-a", wasPinned = false) { pinCalls++ }
        pins.begin("track-a", wasPinned = true) { pinCalls++ }
        pins.finish("track-a", completed = false) { unpinCalls++ }

        assertEquals(2, pinCalls)
        assertEquals(0, unpinCalls)

        pins.finish("track-a", completed = false) { unpinCalls++ }
        assertEquals(1, unpinCalls)
    }

    @Test
    fun completedConcurrentDownloadKeepsNamespacePinnedAfterOtherFailure() {
        val pins = NamespaceDownloadPins()
        var unpinCalls = 0

        pins.begin("track-a", wasPinned = false) {}
        pins.begin("track-a", wasPinned = true) {}
        pins.finish("track-a", completed = true) { unpinCalls++ }
        pins.finish("track-a", completed = false) { unpinCalls++ }

        assertEquals(0, unpinCalls)
    }

    @Test
    fun namespaceCannotBeRemovedWhileDownloadingOrRestartedDuringRemoval() {
        val pins = NamespaceDownloadPins()
        pins.begin("track-a", wasPinned = false) {}

        assertFalse(pins.beginRemoval("track-a"))
        pins.finish("track-a", completed = true) {}

        assertTrue(pins.beginRemoval("track-a"))
        try {
            assertFalse(runCatching {
                pins.begin("track-a", wasPinned = true) {}
            }.isSuccess)
        } finally {
            pins.finishRemoval("track-a")
        }

        assertTrue(pins.beginRemoval("track-a"))
        pins.finishRemoval("track-a")
    }

    @Test
    fun activeNamespaceCannotBeRemovedEvenWhenRemovalIsForced() {
        val context = RuntimeEnvironment.getApplication()
        val namespace = "playing-track"
        val headers = mapOf("Referer" to "https://media.example/")
        MediaCache.setNamespaceActive(context, namespace, headers, true)

        try {
            assertTrue(MediaCache.isNamespaceActive(namespace, headers))
            assertEquals(
                -1L,
                MediaCache.removeNamespace(
                    context,
                    namespace,
                    headers,
                    true,
                ),
            )
        } finally {
            MediaCache.setNamespaceActive(context, namespace, headers, false)
        }
    }

    @Test
    fun clearingInactiveNamespacesKeepsActiveAndPinnedCacheEntries() {
        val cacheDirectory = Files.createTempDirectory("media-cache-clear").toFile()
        val cache = SimpleCache(
            cacheDirectory,
            NoOpCacheEvictor(),
            StandaloneDatabaseProvider(RuntimeEnvironment.getApplication()),
        )
        val activePrefix = "active:"
        val pinnedPrefix = "pinned:"
        val idlePrefix = "idle:"
        try {
            listOf(activePrefix, pinnedPrefix, idlePrefix).forEachIndexed { index, prefix ->
                val spec = DataSpec.Builder()
                    .setUri(Uri.parse("https://media.example/$index"))
                    .setKey("${prefix}resource")
                    .setLength(3)
                    .build()
                val sink = CacheDataSink.Factory().setCache(cache).createDataSink()
                sink.open(spec)
                sink.write(byteArrayOf(1, 2, 3), 0, 3)
                sink.close()
            }

            assertEquals(
                1L,
                MediaCache.clearInactiveNamespaces(
                    cache,
                    setOf(activePrefix, pinnedPrefix),
                ),
            )
            assertTrue(cache.keys.any { it.startsWith(activePrefix) })
            assertTrue(cache.keys.any { it.startsWith(pinnedPrefix) })
            assertFalse(cache.keys.any { it.startsWith(idlePrefix) })
        } finally {
            cache.release()
            cacheDirectory.deleteRecursively()
        }
    }

    @Test
    fun cacheKeysShareOverlappingByteRangesAndIsolateNamespaceAndHeaders() {
        val uri = Uri.parse("https://media.example/playlist/segment.ts")
        val base = DataSpec.Builder().setUri(uri).setPosition(100).setLength(50).build()
        val overlapping = DataSpec.Builder()
            .setUri(uri)
            .setPosition(110)
            .setLength(20)
            .build()
        val firstFactory = MediaCacheKeyFactory(
            "track-a",
            mapOf("Authorization" to "Bearer private"),
        )

        assertEquals(
            firstFactory.buildCacheKey(base),
            firstFactory.buildCacheKey(overlapping),
        )
        assertNotEquals(
            firstFactory.buildCacheKey(base),
            MediaCacheKeyFactory(
                "track-b",
                mapOf("Authorization" to "Bearer private"),
            ).buildCacheKey(base),
        )
        val otherAccountKey = MediaCacheKeyFactory(
            "track-a",
            mapOf("authorization" to "Bearer other"),
        ).buildCacheKey(base)
        assertNotEquals(firstFactory.buildCacheKey(base), otherAccountKey)
        assertFalse(firstFactory.buildCacheKey(base).contains("Bearer private"))
    }

    @Test
    fun cacheDataSourceReusesPartialRangesAndDoesNotMixNamespaces() {
        val server = MockWebServer()
        val cacheDirectory = Files.createTempDirectory("media-cache-range").toFile()
        val cache = SimpleCache(
            cacheDirectory,
            NoOpCacheEvictor(),
            StandaloneDatabaseProvider(RuntimeEnvironment.getApplication()),
        )
        server.start()
        try {
            val bytes = ByteArray(50) { it.toByte() }
            repeat(3) {
                server.enqueue(
                    MockResponse()
                        .setResponseCode(206)
                        .setHeader("Content-Range", "bytes 100-149/1000")
                        .setBody(Buffer().write(bytes)),
                )
            }
            val uri = Uri.parse(server.url("/segment.bin").toString())
            val headers = mapOf("Authorization" to "Bearer private")
            val firstFactory = cacheFactory(cache, "track-a", headers)
            val secondNamespaceFactory = cacheFactory(cache, "track-b", headers)
            val secondAccountFactory = cacheFactory(
                cache,
                "track-a",
                mapOf("Authorization" to "Bearer other"),
            )
            val range = DataSpec.Builder()
                .setUri(uri)
                .setPosition(100)
                .setLength(50)
                .build()

            assertArrayEquals(bytes, read(firstFactory, range))
            assertArrayEquals(bytes, read(firstFactory, range))
            assertEquals(1, server.requestCount)

            assertArrayEquals(bytes, read(secondNamespaceFactory, range))
            assertArrayEquals(bytes, read(secondAccountFactory, range))
            assertEquals(3, server.requestCount)

            val overlappingRange = DataSpec.Builder()
                .setUri(uri)
                .setPosition(110)
                .setLength(20)
                .build()
            assertArrayEquals(bytes.copyOfRange(10, 30), read(firstFactory, overlappingRange))
            assertEquals(3, server.requestCount)
        } finally {
            cache.release()
            server.shutdown()
            cacheDirectory.deleteRecursively()
        }
    }

    @Test
    fun hlsDownloaderCachesOnlySegmentsIntersectingRequestedTimeRange() {
        val server = MockWebServer()
        val cacheDirectory = Files.createTempDirectory("media-cache-hls-range").toFile()
        val cache = SimpleCache(
            cacheDirectory,
            NoOpCacheEvictor(),
            StandaloneDatabaseProvider(RuntimeEnvironment.getApplication()),
        )
        val segmentExecutor = Executors.newSingleThreadExecutor()
        server.start()
        try {
            server.enqueue(
                MockResponse().setBody(
                    """
                    #EXTM3U
                    #EXT-X-VERSION:3
                    #EXT-X-TARGETDURATION:2
                    #EXT-X-PLAYLIST-TYPE:VOD
                    #EXTINF:2.0,
                    segment-0.ts
                    #EXTINF:2.0,
                    segment-1.ts
                    #EXTINF:2.0,
                    segment-2.ts
                    #EXTINF:2.0,
                    segment-3.ts
                    #EXT-X-ENDLIST
                    """.trimIndent(),
                ),
            )
            repeat(2) {
                server.enqueue(MockResponse().setBody("segment"))
            }
            val headers = mapOf("Referer" to "https://media.example/")
            val namespace = "eara:work-1:track-2"
            val upstream = OkHttpDataSource.Factory(MediaHttpClient.get())
                .setDefaultRequestProperties(headers)
            val cacheFactory = MediaCache.cacheDataSourceFactory(
                cache,
                upstream,
                namespace,
                headers,
            )
            val downloader = HlsDownloader.Factory(cacheFactory)
                .setExecutor(segmentExecutor)
                .setStartPositionUs(2_100_000L)
                .setDurationUs(1_800_000L)
                .create(
                    MediaItem.Builder()
                        .setUri(server.url("/playlist.m3u8").toString())
                        .setMimeType(MimeTypes.APPLICATION_M3U8)
                        .build(),
                )

            downloader.download { _, _, _ -> }

            val requestedPaths = buildList {
                repeat(server.requestCount) {
                    add(server.takeRequest().path.orEmpty())
                }
            }
            assertEquals(2, requestedPaths.size)
            assertTrue(requestedPaths.any { it.endsWith("/playlist.m3u8") })
            assertTrue(requestedPaths.any { it.endsWith("/segment-1.ts") })
            assertFalse(requestedPaths.any { it.endsWith("/segment-0.ts") })
            assertFalse(requestedPaths.any { it.endsWith("/segment-2.ts") })

            val playbackFactory = MediaCache.cacheDataSourceFactory(
                cache,
                upstream,
                namespace,
                headers,
            )
            val segmentUri = Uri.parse(server.url("/segment-1.ts").toString())
            val cachedSegment = DataSpec.Builder().setUri(segmentUri).build()
            assertEquals("segment", String(read(playbackFactory, cachedSegment)))
            assertEquals(2, server.requestCount)
        } finally {
            segmentExecutor.shutdownNow()
            cache.release()
            server.shutdown()
            cacheDirectory.deleteRecursively()
        }
    }

    @Test
    fun japaneseWholeTrackDownloadIsReadableThroughPlaybackCacheWithoutUpstream() {
        val resources = mapOf(
            "/playlist.m3u8" to """
                #EXTM3U
                #EXT-X-VERSION:3
                #EXT-X-TARGETDURATION:2
                #EXT-X-PLAYLIST-TYPE:VOD
                #EXTINF:2.0,
                segment-0.ts
                #EXTINF:2.0,
                segment-1.ts
                #EXTINF:2.0,
                segment-2.ts
                #EXT-X-ENDLIST
                """.trimIndent(),
            "/segment-0.ts" to "first fixture segment",
            "/segment-1.ts" to "second fixture segment",
            "/segment-2.ts" to "last fixture segment",
        )
        val online = AtomicBoolean(true)
        val context = RuntimeEnvironment.getApplication()
        val namespace = "japanese-asmr:${UUID.randomUUID()}:main-audio"
        val headers = mapOf("Referer" to "https://media.example/")
        val terminalEvents = LinkedBlockingQueue<Map<String, Any?>>()

        MockWebServer().use { server ->
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    val body = if (online.get()) resources[request.path] else null
                    return body?.let { MockResponse().setBody(it) }
                        ?: MockResponse().setResponseCode(404)
                }
            }
            server.start()
            val manager = HlsRangeDownloadManager(context) { event ->
                if (event["state"] in setOf("completed", "failed", "cancelled")) {
                    terminalEvents.add(event)
                }
            }
            try {
                assertTrue(
                    manager.start(
                        downloadId = namespace,
                        cacheNamespace = namespace,
                        uri = server.url("/playlist.m3u8").toString(),
                        requestHeaders = headers,
                        startMs = 0L,
                        endMs = null,
                    ),
                )
                val terminal = terminalEvents.poll(10, TimeUnit.SECONDS)
                assertEquals(
                    "Download terminal event: $terminal",
                    "completed",
                    terminal?.get("state"),
                )
                assertTrue(MediaCache.isNamespacePinned(context, namespace, headers))

                online.set(false)
                val downloadRequestCount = server.requestCount
                val playbackFactory = MediaCache.dataSourceFactory(context, headers, namespace)
                for ((path, expected) in resources) {
                    val spec = DataSpec.Builder()
                        .setUri(Uri.parse(server.url(path).toString()))
                        .build()
                    assertArrayEquals(path, expected.toByteArray(), read(playbackFactory, spec))
                }
                assertEquals(downloadRequestCount, server.requestCount)
            } finally {
                manager.close()
                MediaCache.unpinNamespace(context, namespace, headers)
                MediaCache.removeNamespace(context, namespace, headers, force = true)
            }
        }
    }

    @Test
    fun removingOneNamespaceLeavesOtherNamespacesCached() {
        val server = MockWebServer()
        val cacheDirectory = Files.createTempDirectory("media-cache-remove").toFile()
        val cache = SimpleCache(
            cacheDirectory,
            NoOpCacheEvictor(),
            StandaloneDatabaseProvider(RuntimeEnvironment.getApplication()),
        )
        server.start()
        try {
            repeat(3) {
                server.enqueue(MockResponse().setBody("segment"))
            }
            val uri = Uri.parse(server.url("/segment.ts").toString())
            val headers = emptyMap<String, String>()
            val range = DataSpec.Builder().setUri(uri).build()
            val first = cacheFactory(cache, "track-a", headers)
            val second = cacheFactory(cache, "track-b", headers)

            assertEquals("segment", String(read(first, range)))
            assertEquals("segment", String(read(second, range)))
            assertEquals(2, server.requestCount)

            MediaCache.removeNamespace(cache, "track-a", headers)
            assertEquals("segment", String(read(second, range)))
            assertEquals(2, server.requestCount)
            assertEquals("segment", String(read(first, range)))
            assertEquals(3, server.requestCount)
        } finally {
            cache.release()
            server.shutdown()
            cacheDirectory.deleteRecursively()
        }
    }

    private fun cacheFactory(
        cache: SimpleCache,
        namespace: String,
        headers: Map<String, String>,
    ) = MediaCache.cacheDataSourceFactory(
        cache,
        OkHttpDataSource.Factory(MediaHttpClient.get())
            .setDefaultRequestProperties(headers),
        namespace,
        headers,
    )

    private fun read(
        factory: androidx.media3.datasource.cache.CacheDataSource.Factory,
        dataSpec: DataSpec,
    ): ByteArray {
        val source = factory.createDataSource()
        val output = Buffer()
        try {
            source.open(dataSpec)
            val chunk = ByteArray(512)
            while (true) {
                val count = source.read(chunk, 0, chunk.size)
                if (count == -1) break
                output.write(chunk, 0, count)
            }
            return output.readByteArray()
        } finally {
            source.close()
        }
    }
}
