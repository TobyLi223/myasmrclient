package com.asmrclient.asmr_client

import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.database.Cursor
import android.webkit.MimeTypeMap
import com.asmrclient.mediahttp.HlsRangeDownloadManager
import com.asmrclient.mediahttp.OkHttpFileDownloadManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.Locale
import java.util.UUID

internal fun mediaDownloadRequestIdentity(
    kind: String,
    sourceKey: String,
    url: String,
    headers: Map<String, String>,
    relativePath: String,
    hlsDownloadId: String? = null,
    hlsCacheNamespace: String? = null,
    hlsStartMs: Long? = null,
    hlsEndMs: Long? = null,
): String {
    val identity = JSONObject()
        .put("kind", kind)
        .put("sourceKey", sourceKey)
        .put("url", url.trim())
        .put("relativePath", relativePath)
        .put("hlsDownloadId", hlsDownloadId)
        .put("hlsCacheNamespace", hlsCacheNamespace)
        .put("hlsStartMs", hlsStartMs)
        .put("hlsEndMs", hlsEndMs)
        .put("headers", canonicalMediaHeadersJson(headers))
        .toString()
    return MessageDigest.getInstance("SHA-256")
        .digest(identity.toByteArray(Charsets.UTF_8))
        .joinToString("") { byte -> "%02x".format(Locale.ROOT, byte) }
}

private fun canonicalMediaHeaders(headers: Map<String, String>): String =
    canonicalMediaHeadersJson(headers).toString()

private fun canonicalMediaHeadersJson(headers: Map<String, String>): JSONArray {
    val entries = headers.entries
        .map { it.key.trim().lowercase(Locale.ROOT) to it.value }
        .filter { it.first.isNotEmpty() }
        .sortedWith(compareBy<Pair<String, String>>({ it.first }, { it.second }))
    val result = JSONArray()
    entries.forEach { (name, value) ->
        result.put(JSONArray().put(name).put(value))
    }
    return result
}

internal class MediaDownloadBridge(
    context: Context,
    private val hlsRangeDownloadManager: HlsRangeDownloadManager,
    private val okHttpFileDownloadManager: OkHttpFileDownloadManager,
) : MethodChannel.MethodCallHandler {
    private val applicationContext = context.applicationContext
    private val downloadManager =
        applicationContext.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
    private val preferences =
        applicationContext.getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "enqueue" -> result.success(enqueue(call))
                "list" -> result.success(list())
                "cancel" -> {
                    cancel(requireId(call))
                    result.success(null)
                }
                "remove" -> {
                    remove(requireId(call))
                    result.success(null)
                }
                "export" -> result.success(
                    export(
                        requireId(call),
                        call.argument<String>("directoryUri")
                            ?: throw IllegalArgumentException("缺少导出目录"),
                    ),
                )
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error(
                "media_download_failed",
                error.message ?: error.javaClass.simpleName,
                null,
            )
        }
    }

    private fun enqueue(call: MethodCall): Map<String, Any?> {
        call.argument<String>("hlsDownloadId")?.let { return enqueueHls(call, it) }
        val sourceKey = call.argument<String>("sourceKey").orEmpty()
        val url = call.argument<String>("url")?.trim()
            ?: throw IllegalArgumentException("缺少媒体地址")
        val uri = Uri.parse(url)
        require(uri.scheme == "http" || uri.scheme == "https") {
            "只支持 HTTP 或 HTTPS 媒体地址"
        }
        require(!uri.lastPathSegment.equals("m3u8", ignoreCase = true) &&
            !uri.path.orEmpty().endsWith(".m3u8", ignoreCase = true)
        ) {
            "m3u8 音轨请使用播放器的区间缓存"
        }

        val relativePath = sanitizeRelativePath(
            call.argument<String>("relativePath") ?: throw
                IllegalArgumentException("缺少目标路径"),
        )
        require(relativePath.isNotEmpty()) { "目标路径不能为空" }
        val sourceName = safeSegment(
            call.argument<String>("sourceName") ?: "来源",
            "来源",
        )
        val rj = safeSegment(call.argument<String>("rj") ?: "unknown", "unknown")
        val snapshot = call.argument<String>("workSnapshot").orEmpty()
        val externalFiles = applicationContext.getExternalFilesDir(null)
            ?: throw IllegalStateException("应用数据目录暂不可用")
        val root = File(externalFiles, DOWNLOAD_DIRECTORY).canonicalFile
        val destination = File(root, relativePath).canonicalFile
        require(destination.path.startsWith(root.path + File.separator)) {
            "目标路径无效"
        }
        require(destination.parentFile?.let { it.mkdirs() || it.isDirectory } == true) {
            "无法创建作品目录"
        }
        if (snapshot.isNotEmpty()) writeWorkSnapshot(sourceName, rj, snapshot)

        val taskKey = call.argument<String>("taskKey")?.trim()
            ?: throw IllegalArgumentException("缺少媒体任务标识")
        require(taskKey.isNotEmpty()) { "媒体任务标识不能为空" }
        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
        if (sourceKey == EARA_SOURCE_KEY || sourceKey == JAPANESE_ASMR_SOURCE_KEY) {
            return enqueueOkHttpFile(
                call = call,
                taskKey = taskKey,
                url = url,
                headers = headers,
                relativePath = relativePath,
                sourceName = sourceName,
                rj = rj,
                destination = destination,
            )
        }
        val requestIdentity = mediaDownloadRequestIdentity(
            kind = DOWNLOAD_MANAGER_FILE_KIND,
            sourceKey = sourceKey,
            url = url,
            headers = headers,
            relativePath = relativePath,
        )
        val existing = records().firstOrNull {
            it.optString("kind") != HLS_KIND && it.optString("taskKey") == taskKey
        }
        if (existing != null) {
            val existingId = existing.optLong("id", -1L)
            val snapshot = if (existingId >= 0L) {
                querySnapshot(existingId)
            } else {
                null
            }
            val status = snapshot?.status
            val sameRequest =
                existing.optString("mediaRequestIdentity") == requestIdentity
            if (sameRequest && (status == DownloadManager.STATUS_PENDING ||
                status == DownloadManager.STATUS_RUNNING ||
                status == DownloadManager.STATUS_PAUSED ||
                (status == DownloadManager.STATUS_SUCCESSFUL &&
                    File(existing.optString("localPath")).isFile))
            ) {
                return recordFor(existing, snapshot)
            }
            if (existingId >= 0L) downloadManager.remove(existingId)
            removeRecord(existingId.toString())
        }

        val request = DownloadManager.Request(uri)
            .setTitle(call.argument<String>("title") ?: destination.name)
            .setDescription(
                "${call.argument<String>("sourceName") ?: "来源"} · " +
                    (call.argument<String>("rj") ?: ""),
            )
            .setNotificationVisibility(
                DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED,
            )
            .setDestinationInExternalFilesDir(
                applicationContext,
                null,
                "$DOWNLOAD_DIRECTORY/$relativePath",
            )
        mimeType(destination.name)?.let(request::setMimeType)
        headers.forEach { (name, value) ->
            if (name.isNotBlank() && value.isNotBlank()) {
                request.addRequestHeader(name, value)
            }
        }

        val id = downloadManager.enqueue(request)
        val record = JSONObject()
            .put("id", id)
            .put("taskKey", taskKey)
            .put("sourceKey", call.argument<String>("sourceKey").orEmpty())
            .put("sourceName", sourceName)
            .put("sourceId", call.argument<String>("sourceId").orEmpty())
            .put("rj", rj)
            .put("trackKey", call.argument<String>("trackKey").orEmpty())
            .put("title", call.argument<String>("title") ?: destination.name)
            .put("relativePath", relativePath)
            .put("localPath", destination.absolutePath)
            .put("mediaRequestIdentity", requestIdentity)
            .put("createdAt", System.currentTimeMillis())
            .put("cancelled", false)
        upsertRecord(record)
        return recordFor(
            record,
            DownloadSnapshot(
                status = DownloadManager.STATUS_PENDING,
                bytesDownloaded = 0L,
                totalBytes = -1L,
                reason = null,
            ),
        )
    }

    private fun enqueueOkHttpFile(
        call: MethodCall,
        taskKey: String,
        url: String,
        headers: Map<String, String>,
        relativePath: String,
        sourceName: String,
        rj: String,
        destination: File,
    ): Map<String, Any?> {
        val sourceKey = call.argument<String>("sourceKey").orEmpty()
        val requestIdentity = mediaDownloadRequestIdentity(
            kind = OKHTTP_FILE_KIND,
            sourceKey = sourceKey,
            url = url,
            headers = headers,
            relativePath = relativePath,
        )
        val existing = records().firstOrNull {
            it.optString("kind") != HLS_KIND && it.optString("taskKey") == taskKey
        }
        if (existing != null) {
            val existingId = existing.optString("id")
            val sameRequest =
                existing.optString("mediaRequestIdentity") == requestIdentity
            if (existing.optString("kind") == OKHTTP_FILE_KIND) {
                if (sameRequest && existing.optString("state") in ACTIVE_DOWNLOAD_STATES
                ) {
                    return recordForOkHttpFile(existing)
                }
                if (sameRequest && existing.optString("state") == "complete" &&
                    File(existing.optString("localPath")).isFile
                ) {
                    return recordForOkHttpFile(existing)
                }
                okHttpFileDownloadManager.remove(
                    existingId,
                    File(existing.optString("localPath")),
                )
            } else {
                val numericId = existing.optLong("id", -1L)
                val snapshot = if (numericId >= 0L) querySnapshot(numericId) else null
                if (sameRequest && snapshot?.status == DownloadManager.STATUS_SUCCESSFUL &&
                    File(existing.optString("localPath")).isFile
                ) {
                    return recordFor(existing, snapshot)
                }
                if (sameRequest && snapshot?.status in setOf(
                        DownloadManager.STATUS_PENDING,
                        DownloadManager.STATUS_RUNNING,
                        DownloadManager.STATUS_PAUSED,
                    )
                ) {
                    return recordFor(existing, snapshot)
                }
                if (numericId >= 0L) downloadManager.remove(numericId)
            }
            removeRecord(existingId)
        }

        val title = call.argument<String>("title") ?: destination.name
        val id = UUID.randomUUID().toString()
        val record = JSONObject()
            .put("id", id)
            .put("kind", OKHTTP_FILE_KIND)
            .put("taskKey", taskKey)
            .put("sourceKey", call.argument<String>("sourceKey").orEmpty())
            .put("sourceName", sourceName)
            .put("sourceId", call.argument<String>("sourceId").orEmpty())
            .put("rj", rj)
            .put("trackKey", call.argument<String>("trackKey").orEmpty())
            .put("title", title)
            .put("relativePath", relativePath)
            .put("localPath", destination.absolutePath)
            .put("mediaRequestIdentity", requestIdentity)
            .put("okHttpUrl", url)
            .put("okHttpHeaders", JSONObject(headers))
            .put("state", "pending")
            .put("bytesDownloaded", 0L)
            .put("totalBytes", -1L)
            .put("createdAt", System.currentTimeMillis())
            .put("cancelled", false)
        upsertRecord(record)
        try {
            require(
                okHttpFileDownloadManager.start(
                    id,
                    url,
                    destination,
                    headers,
                    rejectHtmlOrChallengeResponses =
                        call.argument<String>("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                    allowInteractiveVerification =
                        call.argument<String>("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                ),
            ) {
                "OkHttp 下载任务已存在"
            }
        } catch (error: Exception) {
            removeRecord(id)
            throw error
        }
        return recordForOkHttpFile(record)
    }

    private fun enqueueHls(
        call: MethodCall,
        downloadId: String,
    ): Map<String, Any?> {
        val url = call.argument<String>("url")?.trim()
            ?: throw IllegalArgumentException("缺少 HLS 媒体地址")
        val uri = Uri.parse(url)
        require(uri.scheme == "http" || uri.scheme == "https") {
            "只支持 HTTP 或 HTTPS HLS 地址"
        }
        require(uri.path.orEmpty().endsWith(".m3u8", ignoreCase = true)) {
            "HLS 音轨地址无效"
        }
        val cacheNamespace = call.argument<String>("hlsCacheNamespace")
            ?.takeIf(String::isNotBlank)
            ?: throw IllegalArgumentException("缺少 HLS 缓存标识")
        val startMs = call.argument<Number>("hlsStartMs")?.toLong()
            ?: throw IllegalArgumentException("缺少 HLS 区间起点")
        val endMs = call.argument<Number>("hlsEndMs")?.toLong()
        require(startMs >= 0L && (endMs == null || endMs > startMs)) {
            "HLS 区间无效"
        }
        val taskKey = call.argument<String>("taskKey")?.trim()
            ?.takeIf(String::isNotEmpty)
            ?: throw IllegalArgumentException("缺少媒体任务标识")
        val relativePath = sanitizeRelativePath(
            call.argument<String>("relativePath") ?: throw
                IllegalArgumentException("缺少目标路径"),
        )
        require(relativePath.isNotEmpty()) { "目标路径不能为空" }
        val sourceName = safeSegment(
            call.argument<String>("sourceName") ?: "来源",
            "来源",
        )
        val rj = safeSegment(call.argument<String>("rj") ?: "unknown", "unknown")
        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
        val requestIdentity = mediaDownloadRequestIdentity(
            kind = HLS_KIND,
            sourceKey = call.argument<String>("sourceKey").orEmpty(),
            url = uri.toString(),
            headers = headers,
            relativePath = relativePath,
            hlsDownloadId = downloadId,
            hlsCacheNamespace = cacheNamespace,
            hlsStartMs = startMs,
            hlsEndMs = endMs,
        )
        val existing = records().firstOrNull {
            it.optString("kind") == HLS_KIND && it.optString("taskKey") == taskKey
        }
        if (existing != null) {
            val state = existing.optString("state")
            if (existing.optString("mediaRequestIdentity") == requestIdentity &&
                (state == "pending" || state == "running" || state == "paused" ||
                    state == "complete")
            ) {
                return recordForHls(existing)
            }
            if (state in ACTIVE_DOWNLOAD_STATES) {
                hlsRangeDownloadManager.cancel(existing.optString("id"))
            }
            val existingCacheNamespace = existing.optString("hlsCacheNamespace")
            val existingHeaders = hlsHeaders(existing)
            val sameCacheNamespace =
                existingCacheNamespace == cacheNamespace &&
                    canonicalMediaHeaders(existingHeaders) == canonicalMediaHeaders(headers)
            if (!sameCacheNamespace && state == "complete") {
                removeHlsCache(existing)
            }
            removeRecord(existing.optString("id"))
        }

        val externalFiles = applicationContext.getExternalFilesDir(null)
            ?: throw IllegalStateException("应用数据目录暂不可用")
        val root = File(externalFiles, DOWNLOAD_DIRECTORY).canonicalFile
        val destination = File(root, relativePath).canonicalFile
        require(destination.path.startsWith(root.path + File.separator)) {
            "目标路径无效"
        }
        require(destination.parentFile?.let { it.mkdirs() || it.isDirectory } == true) {
            "无法创建作品目录"
        }
        call.argument<String>("workSnapshot")
            ?.takeIf(String::isNotEmpty)
            ?.let { writeWorkSnapshot(sourceName, rj, it) }

        val record = JSONObject()
            .put("id", downloadId)
            .put("kind", HLS_KIND)
            .put("taskKey", taskKey)
            .put("sourceKey", call.argument<String>("sourceKey").orEmpty())
            .put("sourceName", sourceName)
            .put("sourceId", call.argument<String>("sourceId").orEmpty())
            .put("rj", rj)
            .put("trackKey", call.argument<String>("trackKey").orEmpty())
            .put("title", call.argument<String>("title") ?: destination.name)
            .put("relativePath", relativePath)
            .put("hlsUri", uri.toString())
            .put("hlsCacheNamespace", cacheNamespace)
            .put("mediaRequestIdentity", requestIdentity)
            .put("hlsStartMs", startMs)
            .put("hlsEndMs", endMs)
            .put("hlsHeaders", JSONObject(headers))
            .put("state", "pending")
            .put("bytesDownloaded", 0L)
            .put("totalBytes", -1L)
            .put("createdAt", System.currentTimeMillis())
            .put("cancelled", false)
        upsertRecord(record)
        try {
            require(
                hlsRangeDownloadManager.start(
                    downloadId,
                    cacheNamespace,
                    uri.toString(),
                    headers,
                    startMs,
                    endMs,
                    isJapaneseAsmrMedia =
                        call.argument<String>("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                    allowInteractiveVerification =
                        call.argument<String>("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                ),
            ) { "HLS 下载任务已存在" }
        } catch (error: Exception) {
            removeRecord(downloadId)
            throw error
        }
        return recordForHls(record)
    }

    private fun list(): List<Map<String, Any?>> {
        val values = records()
        val ids = values
            .filter {
                it.optString("kind") != HLS_KIND &&
                    it.optString("kind") != OKHTTP_FILE_KIND &&
                    !it.optBoolean("cancelled")
            }
            .map { it.optLong("id", -1L) }
            .filter { it >= 0L }
            .toLongArray()
        val snapshots = querySnapshots(ids)
        return values
            .map { record ->
                if (record.optString("kind") == HLS_KIND) {
                    recordForHls(record)
                } else if (record.optString("kind") == OKHTTP_FILE_KIND) {
                    recordForOkHttpFile(record)
                } else {
                    val id = record.optLong("id", -1L)
                    val snapshot = if (record.optBoolean("cancelled")) {
                        null
                    } else {
                        snapshots[id]
                    }
                    recordFor(record, snapshot)
                }
            }
            .sortedByDescending { (it["createdAt"] as? Number)?.toLong() ?: 0L }
    }

    private fun recordFor(
        record: JSONObject,
        snapshot: DownloadSnapshot?,
    ): Map<String, Any?> {
        val id = record.optLong("id", -1L)
        val state = when {
            record.optBoolean("cancelled") -> "failed"
            snapshot?.status == DownloadManager.STATUS_PENDING -> "pending"
            snapshot?.status == DownloadManager.STATUS_RUNNING -> "running"
            snapshot?.status == DownloadManager.STATUS_PAUSED -> "paused"
            snapshot?.status == DownloadManager.STATUS_SUCCESSFUL -> "complete"
            snapshot?.status == DownloadManager.STATUS_FAILED -> "failed"
            else -> "failed"
        }
        val localPath = record.optString("localPath").takeIf(String::isNotEmpty)
        return mapOf(
            "id" to id.toString(),
            "taskKey" to record.optString("taskKey"),
            "sourceKey" to record.optString("sourceKey"),
            "sourceName" to record.optString("sourceName"),
            "sourceId" to record.optString("sourceId"),
            "rj" to record.optString("rj"),
            "trackKey" to record.optString("trackKey"),
            "title" to record.optString("title"),
            "relativePath" to record.optString("relativePath"),
            "kind" to record.optString("kind", "file"),
            "state" to state,
            "bytesDownloaded" to (snapshot?.bytesDownloaded ?: 0L),
            "totalBytes" to (snapshot?.totalBytes ?: -1L),
            "createdAt" to record.optLong("createdAt"),
            "reason" to snapshot?.reason,
            "localUri" to localPath,
        )
    }

    private fun recordForOkHttpFile(record: JSONObject): Map<String, Any?> {
        val state = if (record.optBoolean("cancelled")) {
            "failed"
        } else {
            record.optString("state").takeIf { it in DOWNLOAD_STATES } ?: "failed"
        }
        return mapOf(
            "id" to record.optString("id"),
            "taskKey" to record.optString("taskKey"),
            "sourceKey" to record.optString("sourceKey"),
            "sourceName" to record.optString("sourceName"),
            "sourceId" to record.optString("sourceId"),
            "rj" to record.optString("rj"),
            "trackKey" to record.optString("trackKey"),
            "title" to record.optString("title"),
            "relativePath" to record.optString("relativePath"),
            "kind" to OKHTTP_FILE_KIND,
            "state" to state,
            "bytesDownloaded" to record.optLong("bytesDownloaded", 0L),
            "totalBytes" to record.optLong("totalBytes", -1L),
            "createdAt" to record.optLong("createdAt"),
            "reason" to null,
            "localUri" to record.optString("localPath").takeIf(String::isNotEmpty),
        )
    }

    internal fun onHlsEvent(event: Map<String, Any?>) {
        val id = event["id"] as? String ?: return
        val record = records().firstOrNull {
            it.optString("kind") == HLS_KIND && it.optString("id") == id
        } ?: return
        val eventState = event["state"] as? String ?: return
        if (eventState == "removed") {
            removeRecord(id)
            return
        }
        val state = when (eventState) {
            "queued" -> "pending"
            "downloading" -> "running"
            "completed" -> "complete"
            "cancelled", "failed" -> "failed"
            else -> record.optString("state", "pending")
        }
        record.put("state", state)
        (event["bytesDownloaded"] as? Number)?.let {
            record.put("bytesDownloaded", it.toLong())
        }
        (event["contentLength"] as? Number)?.let {
            record.put("totalBytes", it.toLong())
        }
        (event["error"] as? String)?.let { record.put("error", it) }
        upsertRecord(record)
    }

    internal fun onOkHttpFileEvent(event: Map<String, Any?>) {
        val id = event["id"] as? String ?: return
        val record = records().firstOrNull {
            it.optString("kind") == OKHTTP_FILE_KIND && it.optString("id") == id
        } ?: return
        val eventState = event["state"] as? String ?: return
        if (eventState == "removed") {
            removeRecord(id)
            return
        }
        val state = when (eventState) {
            "queued" -> "pending"
            "downloading" -> "running"
            "completed" -> "complete"
            "paused" -> "paused"
            "cancelled", "failed" -> "failed"
            else -> record.optString("state", "pending")
        }
        record.put("state", state)
            .put("cancelled", eventState == "cancelled")
        (event["bytesDownloaded"] as? Number)?.let {
            record.put("bytesDownloaded", it.toLong())
        }
        (event["totalBytes"] as? Number)?.let {
            record.put("totalBytes", it.toLong())
        }
        (event["error"] as? String)?.let { record.put("error", it) }
        upsertRecord(record)
    }

    internal fun resumePendingHlsDownloads() {
        records()
            .filter {
                it.optString("kind") == HLS_KIND &&
                    it.optString("state") in setOf("pending", "running", "paused")
            }
            .forEach { record ->
                try {
                    hlsRangeDownloadManager.start(
                        record.optString("id"),
                        record.optString("hlsCacheNamespace"),
                        record.optString("hlsUri"),
                        hlsHeaders(record),
                        record.optLong("hlsStartMs"),
                        if (record.has("hlsEndMs") && !record.isNull("hlsEndMs")) {
                            record.optLong("hlsEndMs")
                        } else {
                            null
                        },
                        isJapaneseAsmrMedia =
                            record.optString("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                        allowInteractiveVerification =
                            record.optString("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                    )
                } catch (_: Exception) {
                    record.put("state", "failed").put("error", "resume_failed")
                    upsertRecord(record)
                }
            }
    }

    internal fun resumePendingOkHttpDownloads() {
        records()
            .filter {
                it.optString("kind") == OKHTTP_FILE_KIND &&
                    it.optString("state") in ACTIVE_DOWNLOAD_STATES
            }
            .forEach { record ->
                try {
                    okHttpFileDownloadManager.start(
                        record.optString("id"),
                        record.optString("okHttpUrl"),
                        File(record.optString("localPath")),
                        okHttpHeaders(record),
                        rejectHtmlOrChallengeResponses =
                            record.optString("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                        allowInteractiveVerification =
                            record.optString("sourceKey") == JAPANESE_ASMR_SOURCE_KEY,
                    )
                } catch (error: Exception) {
                    record.put("state", "failed")
                        .put("error", error.message ?: "resume_failed")
                    upsertRecord(record)
                }
            }
    }

    private fun recordForHls(record: JSONObject): Map<String, Any?> {
        val state = when (record.optString("state")) {
            "queued", "pending" -> "pending"
            "downloading", "running" -> "running"
            "completed", "complete" -> "complete"
            "paused" -> "paused"
            else -> "failed"
        }
        return mapOf(
            "id" to record.optString("id"),
            "taskKey" to record.optString("taskKey"),
            "sourceKey" to record.optString("sourceKey"),
            "sourceName" to record.optString("sourceName"),
            "sourceId" to record.optString("sourceId"),
            "rj" to record.optString("rj"),
            "trackKey" to record.optString("trackKey"),
            "title" to record.optString("title"),
            "relativePath" to record.optString("relativePath"),
            "kind" to HLS_KIND,
            "state" to state,
            "bytesDownloaded" to record.optLong("bytesDownloaded", 0L),
            "totalBytes" to record.optLong("totalBytes", -1L),
            "createdAt" to record.optLong("createdAt"),
            "reason" to null,
            "localUri" to null,
        )
    }

    private fun removeHlsCache(record: JSONObject): Boolean {
        val id = record.optString("id")
        val accepted = hlsRangeDownloadManager.remove(
            id,
            record.optString("hlsCacheNamespace"),
            hlsHeaders(record),
        )
        if (accepted) record.put("state", "failed")
        return accepted
    }

    private fun hlsHeaders(record: JSONObject): Map<String, String> {
        val values = record.optJSONObject("hlsHeaders") ?: return emptyMap()
        return buildMap {
            val keys = values.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                put(key, values.optString(key))
            }
        }
    }

    private fun okHttpHeaders(record: JSONObject): Map<String, String> {
        val values = record.optJSONObject("okHttpHeaders") ?: return emptyMap()
        return buildMap {
            val keys = values.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                put(key, values.optString(key))
            }
        }
    }

    private fun cancel(idValue: String) {
        val record = records().firstOrNull { it.optString("id") == idValue }
            ?: throw IllegalArgumentException("下载记录不存在")
        if (record.optString("kind") == HLS_KIND) {
            require(hlsRangeDownloadManager.cancel(idValue)) {
                "HLS 缓存任务已经结束"
            }
            record.put("cancelled", true).put("state", "failed")
            upsertRecord(record)
            return
        }
        if (record.optString("kind") == OKHTTP_FILE_KIND) {
            require(okHttpFileDownloadManager.cancel(idValue)) {
                "OkHttp 下载任务已经结束"
            }
            record.put("cancelled", true).put("state", "failed")
            upsertRecord(record)
            return
        }
        val id = idValue.toLongOrNull() ?: throw IllegalArgumentException("任务编号无效")
        downloadManager.remove(id)
        record.put("cancelled", true)
        upsertRecord(record)
    }

    private fun remove(idValue: String) {
        val record = records().firstOrNull { it.optString("id") == idValue }
            ?: throw IllegalArgumentException("下载记录不存在")
        if (record.optString("kind") == HLS_KIND) {
            require(removeHlsCache(record)) {
                "HLS 缓存正在使用，请停止播放后重试"
            }
            return
        }
        if (record.optString("kind") == OKHTTP_FILE_KIND) {
            require(
                okHttpFileDownloadManager.remove(
                    idValue,
                    File(record.optString("localPath")),
                ),
            ) { "无法删除 OkHttp 下载文件" }
            removeRecord(idValue)
            return
        }
        val id = idValue.toLongOrNull() ?: throw IllegalArgumentException("任务编号无效")
        downloadManager.remove(id)
        removeRecord(idValue)
    }

    private fun export(idValue: String, directoryValue: String): String {
        val record = records().firstOrNull { it.optString("id") == idValue }
            ?: throw IllegalArgumentException("下载记录不存在")
        require(record.optString("kind") != HLS_KIND) {
            "HLS 区间缓存仅用于应用内播放，暂不能导出为独立媒体文件"
        }
        if (record.optString("kind") == OKHTTP_FILE_KIND) {
            require(record.optString("state") == "complete") {
                "下载完成后才能导出"
            }
        } else {
            val id = idValue.toLongOrNull() ?: throw IllegalArgumentException("任务编号无效")
            val download = querySnapshot(id)
            require(download?.status == DownloadManager.STATUS_SUCCESSFUL) {
                "下载完成后才能导出"
            }
        }
        val treeUri = Uri.parse(directoryValue)
        require(
            applicationContext.contentResolver.persistedUriPermissions.any {
                it.uri == treeUri && it.isWritePermission
            },
        ) { "导出目录授权已失效，请重新选择" }

        val localPath = record.optString("localPath")
        val source = File(localPath)
        require(source.isFile) { "下载文件不存在" }
        val relativePath = sanitizeRelativePath(record.optString("relativePath"))
        val segments = relativePath.split('/').filter(String::isNotEmpty)
        require(segments.isNotEmpty()) { "下载路径无效" }
        var directoryUri = directoryDocumentUri(treeUri)
        for (segment in segments.dropLast(1)) {
            directoryUri = ensureDirectory(treeUri, directoryUri, segment)
        }
        val targetUri = ensureFile(
            treeUri,
            directoryUri,
            segments.last(),
            mimeType(segments.last()) ?: "application/octet-stream",
        )
        source.inputStream().use { input ->
            applicationContext.contentResolver
                .openOutputStream(targetUri, "wt")
                ?.use(input::copyTo)
                ?: throw IOException("无法写入所选导出目录")
        }

        val sourceName = safeSegment(record.optString("sourceName"), "来源")
        val rj = safeSegment(record.optString("rj"), "unknown")
        val snapshot = File(
            applicationContext.getExternalFilesDir(null)
                ?: applicationContext.filesDir,
            "$DOWNLOAD_DIRECTORY/$sourceName/$rj/$WORK_INFO_FILE",
        )
        if (snapshot.isFile) {
            val sourceDirectoryUri = ensureDirectory(
                treeUri,
                ensureDirectory(treeUri, directoryDocumentUri(treeUri), segments[0]),
                segments.getOrElse(1) { rj },
            )
            val snapshotUri = ensureFile(
                treeUri,
                sourceDirectoryUri,
                WORK_INFO_FILE,
                "application/json",
            )
            snapshot.inputStream().use { input ->
                applicationContext.contentResolver
                    .openOutputStream(snapshotUri, "wt")
                    ?.use(input::copyTo)
                    ?: throw IOException("无法导出作品详情数据")
            }
        }
        return targetUri.toString()
    }

    private fun writeWorkSnapshot(sourceName: String, rj: String, json: String) {
        val root = File(
            applicationContext.getExternalFilesDir(null)
                ?: applicationContext.filesDir,
            "$DOWNLOAD_DIRECTORY/$sourceName/$rj",
        )
        require(root.mkdirs() || root.isDirectory) { "无法创建作品目录" }
        val target = File(root, WORK_INFO_FILE)
        val temporary = File(root, "$WORK_INFO_FILE.tmp")
        temporary.writeText(json, Charsets.UTF_8)
        if (target.exists() && !target.delete()) {
            temporary.delete()
            throw IOException("无法更新作品详情数据")
        }
        if (!temporary.renameTo(target)) {
            temporary.delete()
            throw IOException("无法保存作品详情数据")
        }
    }

    private fun ensureDirectory(
        treeUri: Uri,
        parentUri: Uri,
        name: String,
    ): Uri {
        findChild(treeUri, parentUri, name, Document.MIME_TYPE_DIR)?.let { return it }
        return DocumentsContract.createDocument(
            applicationContext.contentResolver,
            parentUri,
            Document.MIME_TYPE_DIR,
            name,
        ) ?: throw IOException("无法创建导出文件夹：$name")
    }

    private fun ensureFile(
        treeUri: Uri,
        parentUri: Uri,
        name: String,
        mime: String,
    ): Uri {
        findChild(treeUri, parentUri, name, mime)?.let { return it }
        return DocumentsContract.createDocument(
            applicationContext.contentResolver,
            parentUri,
            mime,
            name,
        ) ?: throw IOException("无法创建导出文件：$name")
    }

    private fun findChild(
        treeUri: Uri,
        parentUri: Uri,
        name: String,
        mime: String,
    ): Uri? {
        val parentId = DocumentsContract.getDocumentId(parentUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            parentId,
        )
        var cursor: Cursor? = null
        try {
            cursor = applicationContext.contentResolver.query(
                childrenUri,
                arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE),
                null,
                null,
                null,
            )
            while (cursor?.moveToNext() == true) {
                if (cursor.getString(1) == name && cursor.getString(2) == mime) {
                    return DocumentsContract.buildDocumentUriUsingTree(
                        treeUri,
                        cursor.getString(0),
                    )
                }
            }
        } finally {
            cursor?.close()
        }
        return null
    }

    private fun directoryDocumentUri(treeUri: Uri): Uri {
        val treeId = DocumentsContract.getTreeDocumentId(treeUri)
        return DocumentsContract.buildDocumentUriUsingTree(treeUri, treeId)
    }

    private fun querySnapshot(id: Long): DownloadSnapshot? =
        querySnapshots(longArrayOf(id))[id]

    private fun querySnapshots(ids: LongArray): Map<Long, DownloadSnapshot> {
        if (ids.isEmpty()) return emptyMap()
        val cursor = downloadManager.query(
            DownloadManager.Query().setFilterById(*ids),
        )
        val snapshots = mutableMapOf<Long, DownloadSnapshot>()
        return cursor.use {
            val idIndex = it.getColumnIndexOrThrow(DownloadManager.COLUMN_ID)
            val statusIndex = it.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)
            val bytesIndex = it.getColumnIndexOrThrow(
                DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR,
            )
            val totalIndex = it.getColumnIndexOrThrow(
                DownloadManager.COLUMN_TOTAL_SIZE_BYTES,
            )
            val reasonIndex = it.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON)
            while (it.moveToNext()) {
                snapshots[it.getLong(idIndex)] = DownloadSnapshot(
                    status = it.getInt(statusIndex),
                    bytesDownloaded = it.getLong(bytesIndex),
                    totalBytes = if (it.isNull(totalIndex)) -1L else it.getLong(totalIndex),
                    reason = if (it.isNull(reasonIndex)) {
                        null
                    } else {
                        it.getInt(reasonIndex)
                    },
                )
            }
            snapshots
        }
    }

    private fun records(): List<JSONObject> {
        val encoded = preferences.getString(RECORDS_KEY, null) ?: return emptyList()
        return try {
            val values = JSONArray(encoded)
            List(values.length()) { index -> values.getJSONObject(index) }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun upsertRecord(record: JSONObject) {
        val id = record.optString("id")
        val next = records().filterNot { it.optString("id") == id } + record
        saveRecords(next)
    }

    private fun removeRecord(id: String) {
        saveRecords(records().filterNot { it.optString("id") == id })
    }

    private fun saveRecords(records: List<JSONObject>) {
        val values = JSONArray()
        records.forEach(values::put)
        preferences.edit().putString(RECORDS_KEY, values.toString()).apply()
    }

    private fun requireId(call: MethodCall): String =
        call.argument<String>("id")?.takeIf(String::isNotBlank)
            ?: throw IllegalArgumentException("缺少下载任务编号")

    private fun sanitizeRelativePath(value: String): String =
        value.split('/', '\\')
            .mapNotNull { segment ->
                val normalized = safeSegment(segment, "")
                normalized.takeIf(String::isNotEmpty)
            }
            .joinToString("/")

    private fun safeSegment(value: String, fallback: String): String {
        val cleaned = value
            .replace(Regex("[\\x00-\\x1f\\\\/:*?\"<>|]"), "_")
            .replace(Regex("\\s+"), " ")
            .trim()
            .trim('.', ' ')
        return cleaned.ifEmpty { fallback }.take(180)
    }

    private fun mimeType(fileName: String): String? {
        val extension = fileName.substringAfterLast('.', "").lowercase()
        if (extension.isEmpty()) return null
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
    }

    private data class DownloadSnapshot(
        val status: Int,
        val bytesDownloaded: Long,
        val totalBytes: Long,
        val reason: Int?,
    )

    companion object {
        private const val PREFERENCES_NAME = "media_downloads"
        private const val RECORDS_KEY = "records"
        private const val HLS_KIND = "hls-cache"
        private const val OKHTTP_FILE_KIND = "okhttp-file"
        private const val DOWNLOAD_MANAGER_FILE_KIND = "download-manager-file"
        private const val EARA_SOURCE_KEY = "eara"
        private const val JAPANESE_ASMR_SOURCE_KEY = "japanese-asmr"
        private val ACTIVE_DOWNLOAD_STATES = setOf("pending", "running", "paused")
        private val DOWNLOAD_STATES = ACTIVE_DOWNLOAD_STATES + setOf("complete", "failed")
        private const val DOWNLOAD_DIRECTORY = "ASMR_Client_Downloads"
        private const val WORK_INFO_FILE = "work-info.json"
    }
}
