package com.asmrclient.mediahttp

import android.content.Context
import android.net.Uri
import android.os.Process
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.hls.offline.HlsDownloader
import androidx.media3.exoplayer.offline.Downloader
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ThreadFactory
import java.util.concurrent.atomic.AtomicBoolean

@UnstableApi
class HlsRangeDownloadManager(
    context: Context,
    private val listener: (Map<String, Any?>) -> Unit,
) {
    private val applicationContext = context.applicationContext
    private val executor = Executors.newSingleThreadExecutor(
        ThreadFactory { runnable ->
            Thread(runnable, "asmr-hls-download").apply { isDaemon = true }
        },
    )
    private val segmentExecutor = Executors.newSingleThreadExecutor(
        ThreadFactory { runnable ->
            Thread(runnable, "asmr-hls-download-segment").apply { isDaemon = true }
        },
    )
    private val tasks = ConcurrentHashMap<String, DownloadTask>()

    fun start(
        downloadId: String,
        cacheNamespace: String,
        uri: String,
        requestHeaders: Map<String, String>,
        startMs: Long,
        endMs: Long?,
        isJapaneseAsmrMedia: Boolean = false,
        allowInteractiveVerification: Boolean = false,
    ): Boolean {
        require(downloadId.isNotBlank()) { "downloadId cannot be blank" }
        require(cacheNamespace.isNotBlank()) { "cacheNamespace cannot be blank" }
        require(startMs >= 0L) { "startMs must be non-negative" }
        require(endMs == null || endMs > startMs) {
            "endMs must be greater than startMs"
        }
        require(!allowInteractiveVerification || isJapaneseAsmrMedia) {
            "Interactive verification is only available to Japanese ASMR media"
        }

        val parsedUri = Uri.parse(uri)
        require(parsedUri.scheme == "http" || parsedUri.scheme == "https") {
            "Only HTTP HLS playlists can be downloaded"
        }

        val task = DownloadTask(
            downloadId = downloadId,
            cacheNamespace = cacheNamespace,
            requestHeaders = requestHeaders.toMap(),
            isJapaneseAsmrMedia = isJapaneseAsmrMedia,
            allowInteractiveVerification = allowInteractiveVerification,
        )
        if (tasks.putIfAbsent(downloadId, task) != null) return false

        try {
            beginNamespaceTask(task)
        } catch (error: Exception) {
            tasks.remove(downloadId, task)
            throw error
        }
        emit(downloadId, "queued")
        try {
            executor.execute {
                if (task.cancelled.get()) {
                    finishCancelled(task)
                    return@execute
                }

                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                    val sourceFactory = MediaCache.dataSourceFactory(
                        applicationContext,
                        task.requestHeaders,
                        task.cacheNamespace,
                        task.isJapaneseAsmrMedia,
                        task.allowInteractiveVerification,
                    )
                    val mediaItem = MediaItem.Builder()
                        .setUri(parsedUri)
                        .setMimeType(MimeTypes.APPLICATION_M3U8)
                        .build()
                    val downloader = HlsDownloader.Factory(sourceFactory)
                        .setExecutor(segmentExecutor)
                        .setStartPositionUs(Math.multiplyExact(startMs, 1_000L))
                        .setDurationUs(
                            endMs?.let { Math.multiplyExact(it - startMs, 1_000L) }
                                ?: C.TIME_UNSET,
                        )
                        .create(mediaItem)
                    task.downloader = downloader

                    if (task.cancelled.get()) {
                        downloader.cancel()
                        finishCancelled(task)
                        return@execute
                    }

                    emit(downloadId, "downloading")
                    downloader.download { contentLength, bytesDownloaded, percentDownloaded ->
                        if (!task.cancelled.get()) {
                            emit(
                                downloadId,
                                "downloading",
                                bytesDownloaded = bytesDownloaded,
                                contentLength = contentLength,
                                percentDownloaded = percentDownloaded,
                            )
                        }
                    }

                    if (task.cancelled.get()) {
                        finishCancelled(task)
                    } else {
                        finishNamespaceTask(task, completed = true)
                        emit(downloadId, "completed", percentDownloaded = 100.0f)
                    }
                } catch (error: Exception) {
                    if (task.cancelled.get()) {
                        finishCancelled(task)
                    } else {
                        finishNamespaceTask(task, completed = false)
                        emit(downloadId, "failed", error = error.javaClass.simpleName)
                    }
                } finally {
                    tasks.remove(downloadId, task)
                }
            }
        } catch (error: RuntimeException) {
            tasks.remove(downloadId, task)
            finishNamespaceTask(task, completed = false)
            throw error
        }
        return true
    }

    fun cancel(downloadId: String): Boolean {
        val task = tasks[downloadId] ?: return false
        task.cancelled.set(true)
        task.downloader?.cancel()
        return true
    }

    fun remove(
        downloadId: String,
        cacheNamespace: String,
        requestHeaders: Map<String, String>,
    ): Boolean {
        val namespaceKey = MediaCache.namespacePrefix(cacheNamespace, requestHeaders)
        if (MediaCache.isNamespaceActive(cacheNamespace, requestHeaders) ||
            !namespacePins.beginRemoval(namespaceKey)
        ) return false
        try {
            executor.execute {
                try {
                    val removedBytes = MediaCache.removeNamespace(
                        applicationContext,
                        cacheNamespace,
                        requestHeaders,
                        true,
                    )
                    if (removedBytes < 0L) {
                        emit(downloadId, "failed", error = "cache_in_use")
                    } else {
                        MediaCache.unpinNamespace(
                            applicationContext,
                            cacheNamespace,
                            requestHeaders,
                        )
                        emit(downloadId, "removed")
                    }
                } finally {
                    namespacePins.finishRemoval(namespaceKey)
                }
            }
        } catch (_: RuntimeException) {
            namespacePins.finishRemoval(namespaceKey)
            return false
        }
        return true
    }

    fun close() {
        tasks.keys.toList().forEach(::cancel)
        executor.shutdown()
        segmentExecutor.shutdown()
    }

    private fun finishCancelled(task: DownloadTask) {
        finishNamespaceTask(task, completed = false)
        emit(task.downloadId, "cancelled")
    }

    private fun beginNamespaceTask(task: DownloadTask) {
        val key = MediaCache.namespacePrefix(task.cacheNamespace, task.requestHeaders)
        task.namespaceTaskKey = key
        namespacePins.begin(
            key = key,
            wasPinned = MediaCache.isNamespacePinned(
                applicationContext,
                task.cacheNamespace,
                task.requestHeaders,
            ),
        ) {
            MediaCache.pinNamespace(
                applicationContext,
                task.cacheNamespace,
                task.requestHeaders,
            )
        }
    }

    private fun finishNamespaceTask(task: DownloadTask, completed: Boolean) {
        if (!task.namespaceFinished.compareAndSet(false, true)) return
        val key = task.namespaceTaskKey ?: return
        namespacePins.finish(key, completed) {
            MediaCache.unpinNamespace(
                applicationContext,
                task.cacheNamespace,
                task.requestHeaders,
            )
        }
    }

    private fun emit(
        id: String,
        state: String,
        bytesDownloaded: Long? = null,
        contentLength: Long? = null,
        percentDownloaded: Float? = null,
        error: String? = null,
    ) {
        listener(
            buildMap {
                put("id", id)
                put("state", state)
                bytesDownloaded?.let { put("bytesDownloaded", it) }
                contentLength?.let { put("contentLength", it) }
                percentDownloaded?.let { put("percentDownloaded", it.toDouble()) }
                error?.let { put("error", it) }
            },
        )
    }

    private class DownloadTask(
        val downloadId: String,
        val cacheNamespace: String,
        val requestHeaders: Map<String, String>,
        val isJapaneseAsmrMedia: Boolean,
        val allowInteractiveVerification: Boolean,
        val cancelled: AtomicBoolean = AtomicBoolean(),
        val namespaceFinished: AtomicBoolean = AtomicBoolean(),
        @Volatile var namespaceTaskKey: String? = null,
        @Volatile var downloader: Downloader? = null,
    )

    companion object {
        private val namespacePins = NamespaceDownloadPins()
    }
}

internal class NamespaceDownloadPins {
    private val states = mutableMapOf<String, NamespacePinState>()
    private val removingKeys = mutableSetOf<String>()

    @Synchronized
    fun begin(key: String, wasPinned: Boolean, pin: () -> Unit) {
        check(key !in removingKeys) { "Cache namespace is being removed" }
        val state = states.getOrPut(key) { NamespacePinState(wasPinned) }
        state.runningTasks++
        pin()
    }

    @Synchronized
    fun finish(key: String, completed: Boolean, unpin: () -> Unit) {
        val state = states[key] ?: return
        state.completed = state.completed || completed
        state.runningTasks--
        check(state.runningTasks >= 0) { "Namespace task finished more than once" }
        if (state.runningTasks > 0) return
        if (!state.wasPinned && !state.completed) unpin()
        states.remove(key)
    }

    @Synchronized
    fun beginRemoval(key: String): Boolean {
        if (key in removingKeys || (states[key]?.runningTasks ?: 0) > 0) return false
        removingKeys.add(key)
        return true
    }

    @Synchronized
    fun finishRemoval(key: String) {
        removingKeys.remove(key)
    }
}

private class NamespacePinState(
    val wasPinned: Boolean,
    var runningTasks: Int = 0,
    var completed: Boolean = false,
)
