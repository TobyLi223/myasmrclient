package com.asmrclient.asmr_client

import com.asmrclient.mediahttp.HlsRangeDownloadManager
import com.asmrclient.mediahttp.OkHttpFileDownloadManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.net.InetAddress
import java.net.ServerSocket
import java.util.UUID
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
class JapaneseAsmrMediaDownloadTest {
    private val servers = mutableListOf<LocalResponseServer>()

    @After
    fun closeServers() {
        servers.forEach(LocalResponseServer::close)
        servers.clear()
    }

    @Test
    fun japaneseAsmrAudioDoesNotSaveAnHtmlPage() {
        val outcome = download(contentType = "Text/HTML; charset=UTF-8")

        assertRejected(outcome)
    }

    @Test
    fun japaneseAsmrAudioDoesNotSaveAnXhtmlPage() {
        val outcome = download(contentType = "Application/XHTML+XML; charset=UTF-8")

        assertRejected(outcome)
    }

    @Test
    fun japaneseAsmrAudioDoesNotSaveAConfirmedChallenge() {
        val outcome = download(
            contentType = "application/octet-stream",
            cfMitigated = "Challenge",
        )

        assertRejected(outcome)
    }

    @Test
    fun ordinaryJapaneseAsmrHttp403StillReportsTheHttpFailure() {
        val outcome = download(
            httpStatus = 403,
            contentType = "text/html",
        )

        assertRejected(outcome)
        assertTrue(outcome.error.orEmpty().startsWith("HTTP 403"))
    }

    @Test
    fun japaneseAsmrAudioAcceptsAnUnspecifiedBinaryType() {
        val outcome = download(contentType = "application/octet-stream")

        assertEquals("complete", outcome.state)
        assertEquals(FIXTURE_BODY, outcome.destination.readText())
    }

    @Test
    fun japaneseAsmrAudioAcceptsAnUnspecifiedContentType() {
        val outcome = download(contentType = null)

        assertEquals("complete", outcome.state)
        assertEquals(FIXTURE_BODY, outcome.destination.readText())
    }

    @Test
    fun anEaraDownloadKeepsTheGenericFileBehavior() {
        val outcome = download(sourceKey = "eara", contentType = "text/html")

        assertEquals("complete", outcome.state)
        assertEquals(FIXTURE_BODY, outcome.destination.readText())
    }

    @Test
    fun changedMediaUrlWithTheSameTaskKeyStartsANewDownload() {
        val context = RuntimeEnvironment.getApplication()
        val firstServer = LocalResponseServer(
            httpStatus = 200,
            contentType = "application/octet-stream",
            cfMitigated = null,
            body = "first media",
        )
        val secondServer = LocalResponseServer(
            httpStatus = 200,
            contentType = "application/octet-stream",
            cfMitigated = null,
            body = "refreshed media",
        )
        servers.add(firstServer)
        servers.add(secondServer)
        val events = LinkedBlockingQueue<Map<String, Any?>>()
        val hls = HlsRangeDownloadManager(context) {}
        lateinit var bridge: MediaDownloadBridge
        val files = OkHttpFileDownloadManager { event ->
            bridge.onOkHttpFileEvent(event)
            if (event["state"] in setOf("completed", "failed")) events.add(event)
        }
        bridge = MediaDownloadBridge(context, hls, files)
        try {
            val taskKey = "japanese-asmr:fixture:refreshed"
            val relativePath = "japanese-asmr/fixture/refreshed.m4a"
            val firstResult = RecordingResult()
            bridge.onMethodCall(
                MethodCall(
                    "enqueue",
                    mapOf(
                        "sourceKey" to "japanese-asmr",
                        "taskKey" to taskKey,
                        "url" to "http://127.0.0.1:${firstServer.port}/old.m4a",
                        "relativePath" to relativePath,
                    ),
                ),
                firstResult,
            )
            assertEquals(null, firstResult.errorCode)
            val firstRecord = firstResult.value as Map<*, *>
            val firstId = firstRecord["id"] as String
            val firstEvent = checkNotNull(events.poll(5, TimeUnit.SECONDS)) {
                "The initial local download did not finish"
            }
            assertEquals(firstId, firstEvent["id"])

            val refreshedResult = RecordingResult()
            bridge.onMethodCall(
                MethodCall(
                    "enqueue",
                    mapOf(
                        "sourceKey" to "japanese-asmr",
                        "taskKey" to taskKey,
                        "url" to "http://127.0.0.1:${secondServer.port}/new.m4a",
                        "relativePath" to relativePath,
                    ),
                ),
                refreshedResult,
            )

            assertEquals(null, refreshedResult.errorCode)
            val refreshedRecord = refreshedResult.value as Map<*, *>
            val refreshedId = refreshedRecord["id"] as String
            assertTrue("A changed media URL must not reuse the old download", firstId != refreshedId)
            val refreshedEvent = checkNotNull(events.poll(5, TimeUnit.SECONDS)) {
                "The refreshed local download did not finish"
            }
            assertEquals(refreshedId, refreshedEvent["id"])
            assertEquals("refreshed media", File(refreshedRecord["localUri"] as String).readText())
        } finally {
            files.close()
            hls.close()
        }
    }

    @Test
    fun identicalMediaRequestWithHeaderNameCaseChangesReusesTheDownload() {
        val context = RuntimeEnvironment.getApplication()
        val server = LocalResponseServer(
            httpStatus = 200,
            contentType = "application/octet-stream",
            cfMitigated = null,
            body = "same media",
        )
        servers.add(server)
        val events = LinkedBlockingQueue<Map<String, Any?>>()
        val hls = HlsRangeDownloadManager(context) {}
        lateinit var bridge: MediaDownloadBridge
        val files = OkHttpFileDownloadManager { event ->
            bridge.onOkHttpFileEvent(event)
            if (event["state"] in setOf("completed", "failed")) events.add(event)
        }
        bridge = MediaDownloadBridge(context, hls, files)
        try {
            val taskKey = "japanese-asmr:fixture:stable"
            val args = mapOf(
                "sourceKey" to "japanese-asmr",
                "taskKey" to taskKey,
                "url" to "http://127.0.0.1:${server.port}/same.m4a",
                "relativePath" to "japanese-asmr/fixture/stable.m4a",
            )
            val firstResult = RecordingResult()
            bridge.onMethodCall(
                MethodCall(
                    "enqueue",
                    args + ("headers" to mapOf("Referer" to "https://japaneseasmr.com/")),
                ),
                firstResult,
            )
            assertEquals(null, firstResult.errorCode)
            val firstRecord = firstResult.value as Map<*, *>
            checkNotNull(events.poll(5, TimeUnit.SECONDS)) {
                "The local download did not finish"
            }

            val repeatedResult = RecordingResult()
            bridge.onMethodCall(
                MethodCall(
                    "enqueue",
                    args + ("headers" to mapOf("referer" to "https://japaneseasmr.com/")),
                ),
                repeatedResult,
            )

            assertEquals(null, repeatedResult.errorCode)
            val repeatedRecord = repeatedResult.value as Map<*, *>
            assertEquals(firstRecord["id"], repeatedRecord["id"])
        } finally {
            files.close()
            hls.close()
        }
    }

    @Test
    fun hlsRequestIdentityIncludesUrlHeadersNamespaceAndRange() {
        fun identity(
            url: String = "https://media.test/audio.m3u8",
            headers: Map<String, String> = mapOf("Referer" to "https://japaneseasmr.com/"),
            namespace: String = "japanese-asmr:1:main-audio",
            startMs: Long = 0L,
            endMs: Long? = null,
        ) = mediaDownloadRequestIdentity(
            kind = "hls-cache",
            sourceKey = "japanese-asmr",
            url = url,
            headers = headers,
            relativePath = "japanese-asmr/post-1/audio.m4a",
            hlsDownloadId = "stable-id",
            hlsCacheNamespace = namespace,
            hlsStartMs = startMs,
            hlsEndMs = endMs,
        )

        val baseline = identity()
        assertEquals(
            baseline,
            identity(headers = mapOf("referer" to "https://japaneseasmr.com/")),
        )
        assertTrue(baseline != identity(url = "https://media.test/refreshed.m3u8"))
        assertTrue(baseline != identity(headers = mapOf("Referer" to "https://other.test/")))
        assertTrue(baseline != identity(namespace = "japanese-asmr:1:other-track"))
        assertTrue(baseline != identity(startMs = 100L))
        assertTrue(baseline != identity(endMs = 5_000L))
    }

    private fun assertRejected(outcome: DownloadOutcome) {
        assertEquals("failed", outcome.state)
        assertFalse(outcome.destination.exists())
        assertFalse(outcome.destination.parentFile!!.listFiles().orEmpty().any {
            it.name.endsWith(".part")
        })
        assertFalse(outcome.canExport)
    }

    private fun download(
        sourceKey: String = "japanese-asmr",
        httpStatus: Int = 200,
        contentType: String?,
        cfMitigated: String? = null,
    ): DownloadOutcome {
        val context = RuntimeEnvironment.getApplication()
        val server = LocalResponseServer(
            httpStatus = httpStatus,
            contentType = contentType,
            cfMitigated = cfMitigated,
            body = FIXTURE_BODY,
        )
        servers.add(server)
        val events = LinkedBlockingQueue<Map<String, Any?>>()
        val hls = HlsRangeDownloadManager(context) {}
        lateinit var bridge: MediaDownloadBridge
        val files = OkHttpFileDownloadManager { event ->
            bridge.onOkHttpFileEvent(event)
            if (event["state"] in setOf("completed", "failed")) events.add(event)
        }
        bridge = MediaDownloadBridge(context, hls, files)
        try {
            val taskKey = "$sourceKey:fixture:${UUID.randomUUID()}"
            val enqueued = RecordingResult()
            bridge.onMethodCall(
                MethodCall(
                    "enqueue",
                    mapOf(
                        "sourceKey" to sourceKey,
                        "taskKey" to taskKey,
                        "url" to "http://127.0.0.1:${server.port}/$taskKey.m4a",
                        "relativePath" to "$sourceKey/fixture/$taskKey.m4a",
                    ),
                ),
                enqueued,
            )
            assertEquals(null, enqueued.errorCode)
            val record = enqueued.value as Map<*, *>
            val id = record["id"] as String
            val destination = File(record["localUri"] as String)
            val event = checkNotNull(events.poll(5, TimeUnit.SECONDS)) {
                "The local download did not finish"
            }

            val listed = RecordingResult()
            bridge.onMethodCall(MethodCall("list", null), listed)
            assertEquals(null, listed.errorCode)
            val state = (listed.value as List<*>)
                .filterIsInstance<Map<*, *>>()
                .single { it["id"] == id }["state"]
            val export = RecordingResult()
            if (state == "failed") {
                bridge.onMethodCall(
                    MethodCall(
                        "export",
                        mapOf("id" to id, "directoryUri" to "content://unused"),
                    ),
                    export,
                )
            }
            return DownloadOutcome(
                state,
                destination,
                event["error"] as? String,
                canExport = state == "complete" || export.errorCode == null,
            )
        } finally {
            files.close()
            hls.close()
        }
    }

    private class LocalResponseServer(
        httpStatus: Int,
        contentType: String?,
        cfMitigated: String?,
        body: String,
    ) : AutoCloseable {
        private val server = ServerSocket(0, 1, InetAddress.getLoopbackAddress())
        private val worker = Thread(
            {
                server.accept().use { socket ->
                    val input = BufferedReader(InputStreamReader(socket.getInputStream()))
                    while (input.readLine()?.isNotEmpty() == true) {}
                    val bytes = body.toByteArray()
                    val statusText = if (httpStatus == 200) "OK" else "Forbidden"
                    val headers = buildString {
                        append("HTTP/1.1 $httpStatus $statusText\r\n")
                        contentType?.let { append("Content-Type: $it\r\n") }
                        append("Content-Length: ${bytes.size}\r\n")
                        append("Connection: close\r\n")
                        if (cfMitigated != null) {
                            append("cf-mitigated: $cfMitigated\r\n")
                        }
                        append("\r\n")
                    }
                    socket.getOutputStream().use { output ->
                        output.write(headers.toByteArray())
                        output.write(bytes)
                    }
                }
            },
            "japanese-asmr-download-fixture",
        ).apply {
            isDaemon = true
            start()
        }

        val port: Int
            get() = server.localPort

        override fun close() {
            server.close()
            worker.join(TimeUnit.SECONDS.toMillis(1))
        }
    }

    private class RecordingResult : MethodChannel.Result {
        var value: Any? = null
        var errorCode: String? = null

        override fun success(result: Any?) {
            value = result
        }

        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            this.errorCode = errorCode
        }

        override fun notImplemented() {
            throw AssertionError("Unexpected notImplemented callback")
        }
    }

    private data class DownloadOutcome(
        val state: Any?,
        val destination: File,
        val error: String?,
        val canExport: Boolean,
    )

    private companion object {
        const val FIXTURE_BODY = "not remote media"
    }
}
