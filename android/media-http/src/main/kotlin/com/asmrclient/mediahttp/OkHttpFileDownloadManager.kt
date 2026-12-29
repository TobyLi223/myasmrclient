package com.asmrclient.mediahttp

import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.BufferedOutputStream
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ThreadFactory
import java.util.concurrent.atomic.AtomicBoolean

class OkHttpFileDownloadManager(
    private val client: OkHttpClient = MediaHttpClient.get(),
    private val listener: (Map<String, Any?>) -> Unit,
) : Closeable {
    private val executor = Executors.newFixedThreadPool(
        MAX_CONCURRENT_DOWNLOADS,
        ThreadFactory { runnable ->
            Thread(runnable, "asmr-okhttp-download").apply { isDaemon = true }
        },
    )
    private val tasks = ConcurrentHashMap<String, DownloadTask>()
    private val closed = AtomicBoolean(false)

    fun start(
        downloadId: String,
        url: String,
        destination: File,
        requestHeaders: Map<String, String>,
        rejectHtmlOrChallengeResponses: Boolean = false,
        allowInteractiveVerification: Boolean = false,
    ): Boolean {
        require(downloadId.isNotBlank()) { "downloadId cannot be blank" }
        require(downloadId.all { it.isLetterOrDigit() || it == '-' || it == '_' }) {
            "downloadId is invalid"
        }
        require(url.startsWith("http://", ignoreCase = true) ||
            url.startsWith("https://", ignoreCase = true)
        ) { "Only HTTP or HTTPS files can be downloaded" }
        require(!allowInteractiveVerification || rejectHtmlOrChallengeResponses) {
            "Interactive verification is only available to Japanese ASMR media"
        }
        Request.Builder().url(url).build()
        check(!closed.get()) { "Download manager is closed" }

        val task = DownloadTask(
            id = downloadId,
            url = url,
            destination = destination.canonicalFile,
            requestHeaders = requestHeaders.toMap(),
            rejectHtmlOrChallengeResponses = rejectHtmlOrChallengeResponses,
            allowInteractiveVerification = allowInteractiveVerification,
        )
        if (tasks.putIfAbsent(downloadId, task) != null) return false
        emit(downloadId, "queued", 0L, -1L)
        try {
            executor.execute { download(task) }
        } catch (error: RuntimeException) {
            tasks.remove(downloadId, task)
            throw error
        }
        return true
    }

    fun cancel(downloadId: String): Boolean {
        val task = tasks[downloadId] ?: return false
        synchronized(task) {
            if (task.finished) return false
            task.cancelled = true
            task.call?.cancel()
        }
        return true
    }

    fun remove(downloadId: String, destination: File): Boolean {
        val task = tasks[downloadId]
        if (task == null) {
            val file = destination.canonicalFile
            val removed = !file.exists() || file.delete()
            if (removed) emit(downloadId, "removed", 0L, -1L)
            return removed
        }

        synchronized(task) {
            if (task.finished) {
                val removed = !task.destination.exists() || task.destination.delete()
                if (removed) {
                    tasks.remove(downloadId, task)
                    emit(downloadId, "removed", task.bytesDownloaded, task.totalBytes)
                }
                return removed
            }
            task.removeRequested = true
            task.cancelled = true
            task.call?.cancel()
        }
        return true
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        tasks.values.forEach { task ->
            synchronized(task) {
                if (!task.finished) {
                    task.pauseRequested = true
                    task.cancelled = true
                    task.call?.cancel()
                }
            }
        }
        executor.shutdown()
    }

    private fun download(task: DownloadTask) {
        val temporary = temporaryFile(task)
        try {
            if (task.cancelled) throw IOException("Download cancelled")
            temporary.parentFile?.let { parent ->
                require(parent.mkdirs() || parent.isDirectory) {
                    "Unable to create download directory"
                }
            }
            if (temporary.exists() && !temporary.delete()) {
                throw IOException("Unable to clear partial download")
            }

            val request = Request.Builder()
                .url(task.url)
                .apply {
                    task.requestHeaders.forEach { (name, value) ->
                        if (name.isNotBlank() && value.isNotBlank()) {
                            header(name, value)
                        }
                    }
                }
                .build()
            val requestClient = if (task.rejectHtmlOrChallengeResponses) {
                MediaHttpClient.forJapaneseAsmrMedia(
                    client,
                    allowInteractiveVerification = task.allowInteractiveVerification,
                )
            } else {
                client
            }
            val call = requestClient.newCall(request)
            synchronized(task) {
                task.call = call
                if (task.cancelled) call.cancel()
            }
            call.execute().use { response ->
                if (!response.isSuccessful) {
                    throw IOException("HTTP ${response.code} ${response.message}".trim())
                }
                if (task.rejectHtmlOrChallengeResponses &&
                    response.header("cf-mitigated")
                        ?.trim()
                        ?.equals("challenge", ignoreCase = true) == true
                ) {
                    throw IOException("Cloudflare challenge response is not an audio file")
                }
                val body = response.body
                val contentType = body?.contentType()
                if (task.rejectHtmlOrChallengeResponses &&
                    contentType != null &&
                    ((contentType.type.equals("text", ignoreCase = true) &&
                        contentType.subtype.equals("html", ignoreCase = true)) ||
                        (contentType.type.equals("application", ignoreCase = true) &&
                            contentType.subtype.equals("xhtml+xml", ignoreCase = true)))
                ) {
                    throw IOException("HTML response is not an audio file")
                }
                task.totalBytes = body?.contentLength() ?: -1L
                emit(task.id, "downloading", task.bytesDownloaded, task.totalBytes)
                body?.byteStream()?.use { input ->
                    BufferedOutputStream(temporary.outputStream()).use { output ->
                        val buffer = ByteArray(BUFFER_SIZE_BYTES)
                        var lastReportedBytes = 0L
                        while (true) {
                            if (task.cancelled) throw IOException("Download cancelled")
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                            task.bytesDownloaded += count
                            if (task.bytesDownloaded - lastReportedBytes >=
                                PROGRESS_INTERVAL_BYTES
                            ) {
                                emit(
                                    task.id,
                                    "downloading",
                                    task.bytesDownloaded,
                                    task.totalBytes,
                                )
                                lastReportedBytes = task.bytesDownloaded
                            }
                        }
                    }
                }
            }

            synchronized(task) {
                if (task.cancelled) throw IOException("Download cancelled")
                task.destination.parentFile?.let { parent ->
                    require(parent.mkdirs() || parent.isDirectory) {
                        "Unable to create download directory"
                    }
                }
                if (task.destination.exists() && !task.destination.delete()) {
                    throw IOException("Unable to replace existing download")
                }
                if (!temporary.renameTo(task.destination)) {
                    throw IOException("Unable to finish downloaded file")
                }
                task.finished = true
                emit(task.id, "completed", task.bytesDownloaded, task.totalBytes)
            }
        } catch (error: Exception) {
            temporary.delete()
            when {
                task.removeRequested -> {
                    emit(task.id, "removed", task.bytesDownloaded, task.totalBytes)
                }
                task.pauseRequested ->
                    emit(task.id, "paused", task.bytesDownloaded, task.totalBytes)
                task.cancelled ->
                    emit(task.id, "cancelled", task.bytesDownloaded, task.totalBytes)
                else ->
                    emit(
                        task.id,
                        "failed",
                        task.bytesDownloaded,
                        task.totalBytes,
                        error.message ?: error.javaClass.simpleName,
                    )
            }
        } finally {
            tasks.remove(task.id, task)
        }
    }

    private fun temporaryFile(task: DownloadTask): File {
        val safeId = task.id.filter { it.isLetterOrDigit() || it == '-' || it == '_' }
        require(safeId.isNotEmpty()) { "downloadId is invalid" }
        return File(task.destination.parentFile, ".${task.destination.name}.$safeId.part")
    }

    private fun emit(
        id: String,
        state: String,
        bytesDownloaded: Long,
        totalBytes: Long,
        error: String? = null,
    ) {
        try {
            listener(
                buildMap {
                    put("id", id)
                    put("state", state)
                    put("bytesDownloaded", bytesDownloaded)
                    put("totalBytes", totalBytes)
                    error?.let { put("error", it) }
                },
            )
        } catch (_: Exception) {
            // Listener failures must not interrupt the file transfer.
        }
    }

    private class DownloadTask(
        val id: String,
        val url: String,
        val destination: File,
        val requestHeaders: Map<String, String>,
        val rejectHtmlOrChallengeResponses: Boolean,
        val allowInteractiveVerification: Boolean,
        @Volatile var cancelled: Boolean = false,
        @Volatile var pauseRequested: Boolean = false,
        @Volatile var removeRequested: Boolean = false,
        @Volatile var finished: Boolean = false,
        @Volatile var bytesDownloaded: Long = 0L,
        @Volatile var totalBytes: Long = -1L,
        @Volatile var call: okhttp3.Call? = null,
    )

    private companion object {
        const val MAX_CONCURRENT_DOWNLOADS = 3
        const val BUFFER_SIZE_BYTES = 64 * 1024
        const val PROGRESS_INTERVAL_BYTES = 256 * 1024
    }
}
