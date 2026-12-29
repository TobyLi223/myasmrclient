package com.asmrclient.asmr_client

import android.content.Intent
import android.content.ContentValues
import android.content.ComponentCallbacks2
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.media.MediaScannerConnection
import android.provider.MediaStore
import android.provider.DocumentsContract
import android.webkit.CookieManager
import android.webkit.WebSettings
import androidx.media3.common.util.UnstableApi
import com.asmrclient.mediahttp.HlsRangeDownloadManager
import com.asmrclient.mediahttp.MediaCache
import com.asmrclient.mediahttp.MediaHttpClient
import com.asmrclient.mediahttp.OkHttpFileDownloadManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import android.view.WindowManager
import java.io.File

private const val EXTERNAL_FILES_CHANNEL =
    "com.asmrclient.asmr_client/external_files"
private const val MEDIA_DOWNLOADS_CHANNEL =
    "com.asmrclient.asmr_client/media_downloads"
private const val HLS_DOWNLOAD_CHANNEL =
    "com.asmrclient.asmr_client/hls_downloads"
private const val HLS_DOWNLOAD_EVENTS =
    "com.asmrclient.asmr_client/hls_download_events"
private const val IMAGE_OCR_CHANNEL =
    "com.asmrclient.asmr_client/image_ocr"
private const val OKHTTP_HTTP_CHANNEL =
    "com.asmrclient.asmr_client/okhttp_http"
private const val JAPANESE_ASMR_BROWSER_CHANNEL =
    "com.asmrclient.asmr_client/japanese_asmr_browser"

@UnstableApi
class MainActivity : AudioServiceActivity() {
    private var directoryPickerResult: MethodChannel.Result? = null
    private var launchDirectoryPicker: (() -> Unit)? = null
    private var hlsDownloadEventSink: EventChannel.EventSink? = null
    private var hlsRangeDownloadManager: HlsRangeDownloadManager? = null
    private var okHttpFileDownloadManager: OkHttpFileDownloadManager? = null
    private var mediaDownloadBridge: MediaDownloadBridge? = null
    private var okHttpHttpBridge: OkHttpHttpBridge? = null
    private var japaneseImageOcrBridge: JapaneseImageOcrBridge? = null
    private var japaneseAsmrVerificationBridge: JapaneseAsmrVerificationBridge? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MediaHttpClient.setWebViewCookieHeaderProvider { url ->
            CookieManager.getInstance().getCookie(url)
        }
        val webViewUserAgent = WebSettings.getDefaultUserAgent(applicationContext)
        MediaHttpClient.setWebViewUserAgentProvider { webViewUserAgent }
        okHttpHttpBridge?.close()
        okHttpHttpBridge = OkHttpHttpBridge().also { bridge ->
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                OKHTTP_HTTP_CHANNEL,
            ).setMethodCallHandler(bridge)
        }
        japaneseImageOcrBridge?.close()
        val imageOcrBridge = JapaneseImageOcrBridge(applicationContext)
        japaneseImageOcrBridge = imageOcrBridge
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            IMAGE_OCR_CHANNEL,
        ).setMethodCallHandler(imageOcrBridge)
        japaneseAsmrVerificationBridge?.close()
        val verificationBridge = JapaneseAsmrVerificationBridge(
            this,
            canShowMediaVerification = {
                lifecycle.currentState.isAtLeast(
                    androidx.lifecycle.Lifecycle.State.STARTED,
                )
            },
        )
        japaneseAsmrVerificationBridge = verificationBridge
        verificationBridge.onHostStarted()
        MediaHttpClient.setJapaneseAsmrMediaChallengeVerifier { target, isCancelled ->
            verificationBridge.awaitMediaChallenge(target, isCancelled)
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            JAPANESE_ASMR_BROWSER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val uri = (call.arguments as? String)?.let(Uri::parse)
                    if (uri == null || !isAllowedJapaneseAsmrPage(uri)) {
                        result.error("invalid_url", "Invalid public Japanese ASMR page", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val browserSelector = Intent(Intent.ACTION_VIEW, Uri.parse("https:"))
                            .addCategory(Intent.CATEGORY_BROWSABLE)
                        startActivity(
                            Intent(Intent.ACTION_VIEW, uri).apply {
                                selector = browserSelector
                            },
                        )
                        result.success(null)
                    } catch (_: Exception) {
                        result.error(
                            "browser_unavailable",
                            "No browser can open this page",
                            null,
                        )
                    }
                }
                "verifyChallenge" ->
                    verificationBridge.verifyChallenge(call.arguments, result)
                else -> result.notImplemented()
            }
        }
        hlsRangeDownloadManager?.close()
        okHttpFileDownloadManager?.close()
        hlsRangeDownloadManager = HlsRangeDownloadManager(applicationContext) { event ->
            mainHandler.post {
                hlsDownloadEventSink?.success(event)
                mediaDownloadBridge?.onHlsEvent(event)
            }
        }
        okHttpFileDownloadManager = OkHttpFileDownloadManager { event ->
            mainHandler.post {
                mediaDownloadBridge?.onOkHttpFileEvent(event)
            }
        }
        val downloadBridge = MediaDownloadBridge(
            applicationContext,
            hlsRangeDownloadManager
                ?: throw IllegalStateException("HLS 下载器未能启动"),
            okHttpFileDownloadManager
                ?: throw IllegalStateException("OkHttp 下载器未能启动"),
        )
        mediaDownloadBridge = downloadBridge
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_DOWNLOADS_CHANNEL,
        ).setMethodCallHandler(downloadBridge)
        downloadBridge.resumePendingHlsDownloads()
        downloadBridge.resumePendingOkHttpDownloads()
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HLS_DOWNLOAD_EVENTS,
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    hlsDownloadEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    hlsDownloadEventSink = null
                }
            },
        )
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HLS_DOWNLOAD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            val arguments = call.arguments as? Map<*, *>
            when (call.method) {
                "startRangeDownload" -> {
                    val values = readHlsDownloadArguments(arguments)
                    if (values == null) {
                        result.error("invalid_arguments", "Invalid HLS range request", null)
                    } else {
                        try {
                            val started = hlsRangeDownloadManager?.start(
                                values.downloadId,
                                values.cacheNamespace,
                                values.uri,
                                values.headers,
                                values.startMs,
                                values.endMs,
                            isJapaneseAsmrMedia = values.isJapaneseAsmrMedia,
                            allowInteractiveVerification =
                                values.allowInteractiveVerification,
                            ) ?: false
                            if (started) {
                                result.success(null)
                            } else {
                                result.error("already_running", "Download is already running", null)
                            }
                        } catch (error: Exception) {
                            result.error("invalid_request", error.message, null)
                        }
                    }
                }
                "cancelRangeDownload" -> {
                    val downloadId = arguments?.get("downloadId") as? String
                    if (downloadId == null) {
                        result.error("invalid_arguments", "Missing downloadId", null)
                    } else {
                        result.success(hlsRangeDownloadManager?.cancel(downloadId) ?: false)
                    }
                }
                "removeRangeDownload" -> {
                    val values = readHlsDownloadArguments(arguments)
                    if (values == null) {
                        result.error("invalid_arguments", "Invalid HLS range request", null)
                    } else {
                        val accepted = hlsRangeDownloadManager?.remove(
                            values.downloadId,
                            values.cacheNamespace,
                            values.headers,
                        ) ?: false
                        if (accepted) {
                            result.success(null)
                        } else {
                            result.error(
                                "cache_busy",
                                "The HLS cache is currently in use or being removed",
                                null,
                            )
                        }
                    }
                }
                "clearPlaybackNamespace" -> {
                    val namespace = arguments?.get("cacheNamespace") as? String
                    val headers = readHeaders(arguments?.get("headers"))
                    if (namespace.isNullOrBlank() || headers == null) {
                        result.error("invalid_arguments", "Invalid cache namespace", null)
                    } else {
                        result.success(
                            MediaCache.removeNamespace(
                                applicationContext,
                                namespace,
                                headers,
                                false,
                            ),
                        )
                    }
                }
                "clearInactivePlaybackCache" -> {
                    result.success(
                        MediaCache.clearInactiveNamespaces(applicationContext),
                    )
                }
                "setPlaybackNamespaceActive" -> {
                    val namespace = arguments?.get("cacheNamespace") as? String
                    val headers = readHeaders(arguments?.get("headers"))
                    val active = arguments?.get("active") as? Boolean
                    if (namespace.isNullOrBlank() || headers == null || active == null) {
                        result.error("invalid_arguments", "Invalid cache namespace state", null)
                    } else {
                        MediaCache.setNamespaceActive(
                            applicationContext,
                            namespace,
                            headers,
                            active,
                        )
                        result.success(null)
                    }
                }
                "cacheSpace" -> result.success(MediaCache.cacheSpace(applicationContext))
                else -> result.notImplemented()
            }
        }
        launchDirectoryPicker = {
            startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                    )
                },
                DIRECTORY_PICKER_REQUEST,
            )
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.asmrclient.asmr_client/screen_awake",
        ).setMethodCallHandler { call, result ->
            if (call.method != "setKeepScreenOn") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val enabled = call.arguments as? Boolean
            if (enabled == null) {
                result.error("invalid_argument", "Expected a boolean value", null)
                return@setMethodCallHandler
            }

            if (enabled) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            result.success(null)
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EXTERNAL_FILES_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getDirectory" -> result.success(readDirectoryUri())
                "selectDirectory" -> {
                    if (directoryPickerResult != null) {
                        result.error("picker_busy", "A directory picker is already open", null)
                    } else {
                        directoryPickerResult = result
                        try {
                            launchDirectoryPicker?.invoke()
                                ?: throw IllegalStateException("Directory picker unavailable")
                        } catch (error: Exception) {
                            directoryPickerResult = null
                            result.error("picker_failed", error.message, null)
                        }
                    }
                }
                "writeBytes" -> writeBytes(call.arguments as? Map<*, *>, result)
                "copyFile" -> copyFile(call.arguments as? Map<*, *>, result)
                "saveImageToGallery" -> saveImageToGallery(
                    call.arguments as? Map<*, *>,
                    result,
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun isAllowedJapaneseAsmrPage(uri: Uri): Boolean {
        if (
            uri.scheme != "https" ||
            uri.host != "japaneseasmr.com" ||
            uri.port !in listOf(-1, 443) ||
            !uri.userInfo.isNullOrEmpty() ||
            uri.encodedFragment != null
        ) {
            return false
        }
        val encodedPath = uri.encodedPath.orEmpty()
        if (Regex("%(?:2f|5c|25|3f|23)", RegexOption.IGNORE_CASE).containsMatchIn(encodedPath)) {
            return false
        }
        val path = uri.path.orEmpty().ifEmpty { "/" }
        if (
            path.contains('\\') ||
            path.any { it.code <= 0x20 || it.code == 0x7f }
        ) {
            return false
        }
        if (uri.pathSegments.any { it == "." || it == ".." }) return false
        val isSearchArchive = path.matches(Regex("^/$")) ||
            path.matches(Regex("^/page/[1-9][0-9]*/?$"))
        val isSearchQuery = uri.encodedQuery == null ||
            (isSearchArchive &&
                uri.queryParameterNames == setOf("s") &&
                uri.getQueryParameters("s").size == 1)
        if (!isSearchQuery) return false

        return path.matches(Regex("^/$")) ||
            path.matches(Regex("^/(?:[0-9]+|tags|cv|circles)/?$")) ||
            path.matches(Regex("^/tag/[^/]+/?$")) ||
            path.matches(Regex("^/category/[^/]+(?:/[^/]+)*/?$")) ||
            path.matches(Regex("^/(?:tag/[^/]+|category/[^/]+(?:/[^/]+)*)/page/[1-9][0-9]*/?$")) ||
            path.matches(Regex("^/page/[1-9][0-9]*/?$"))
    }

    override fun onDestroy() {
        japaneseAsmrVerificationBridge?.close()
        japaneseAsmrVerificationBridge = null
        MediaHttpClient.setJapaneseAsmrMediaChallengeVerifier(null)
        okHttpHttpBridge?.close()
        okHttpHttpBridge = null
        hlsRangeDownloadManager?.close()
        hlsRangeDownloadManager = null
        okHttpFileDownloadManager?.close()
        okHttpFileDownloadManager = null
        japaneseImageOcrBridge?.close()
        japaneseImageOcrBridge = null
        super.onDestroy()
    }

    override fun onStart() {
        super.onStart()
        japaneseAsmrVerificationBridge?.onHostStarted()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW) {
            japaneseImageOcrBridge?.releaseSessions()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != DIRECTORY_PICKER_REQUEST) return
        val pending = directoryPickerResult ?: return
        directoryPickerResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            pending.success(null)
            return
        }
        try {
            val flags = data.flags and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            contentResolver.takePersistableUriPermission(uri, flags)
            getPreferences(MODE_PRIVATE).edit()
                .putString(DIRECTORY_URI_KEY, uri.toString())
                .apply()
            pending.success(uri.toString())
        } catch (error: Exception) {
            pending.error("permission_failed", error.message, null)
        }
    }

    private fun readDirectoryUri(): String? {
        val stored = getPreferences(MODE_PRIVATE).getString(DIRECTORY_URI_KEY, null)
            ?: return null
        val uri = Uri.parse(stored)
        val isGranted = contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isWritePermission
        }
        if (isGranted && isDirectoryAvailable(uri)) return stored
        getPreferences(MODE_PRIVATE).edit().remove(DIRECTORY_URI_KEY).apply()
        return null
    }

    private fun isDirectoryAvailable(treeUri: Uri): Boolean = try {
        contentResolver.query(
            directoryDocumentUri(treeUri.toString()),
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
            null,
            null,
            null,
        )?.use { it.moveToFirst() } == true
    } catch (_: Exception) {
        false
    }

    private fun writeBytes(arguments: Map<*, *>?, result: MethodChannel.Result) {
        val directoryUri = arguments?.string("directoryUri")
        val fileName = arguments?.string("fileName")
        val mimeType = arguments?.string("mimeType")
        val bytes = arguments?.get("bytes") as? ByteArray
        if (directoryUri == null || fileName == null || mimeType == null || bytes == null) {
            result.error("invalid_arguments", "Missing file export arguments", null)
            return
        }
        try {
            val fileUri = DocumentsContract.createDocument(
                contentResolver,
                directoryDocumentUri(directoryUri),
                mimeType,
                fileName,
            ) ?: throw IllegalStateException("Unable to create document")
            contentResolver.openOutputStream(fileUri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("Unable to open document")
            result.success(fileUri.toString())
        } catch (error: Exception) {
            result.error("write_failed", error.message, null)
        }
    }

    private fun copyFile(arguments: Map<*, *>?, result: MethodChannel.Result) {
        val directoryUri = arguments?.string("directoryUri")
        val filePath = arguments?.string("filePath")
        val fileName = arguments?.string("fileName")
        val mimeType = arguments?.string("mimeType")
        if (directoryUri == null || filePath == null || fileName == null || mimeType == null) {
            result.error("invalid_arguments", "Missing file copy arguments", null)
            return
        }
        try {
            val fileUri = DocumentsContract.createDocument(
                contentResolver,
                directoryDocumentUri(directoryUri),
                mimeType,
                fileName,
            ) ?: throw IllegalStateException("Unable to create document")
            val source = File(filePath)
            if (!source.exists()) throw IllegalStateException("Source file missing")
            source.inputStream().use { input ->
                contentResolver.openOutputStream(fileUri)?.use { output ->
                    input.copyTo(output)
                } ?: throw IllegalStateException("Unable to open document")
            }
            result.success(fileUri.toString())
        } catch (error: Exception) {
            result.error("copy_failed", error.message, null)
        }
    }

    private fun saveImageToGallery(
        arguments: Map<*, *>?,
        result: MethodChannel.Result,
    ) {
        val fileName = arguments?.string("fileName")
        val mimeType = arguments?.string("mimeType")
        val bytes = arguments?.get("bytes") as? ByteArray
        if (fileName == null || mimeType == null || bytes == null) {
            result.error("invalid_arguments", "Missing gallery image arguments", null)
            return
        }
        try {
            val galleryFolder = packageName
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                    put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                    put(
                        MediaStore.Images.Media.RELATIVE_PATH,
                        "${Environment.DIRECTORY_PICTURES}/$galleryFolder",
                    )
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
                val collection = MediaStore.Images.Media.getContentUri(
                    MediaStore.VOLUME_EXTERNAL_PRIMARY,
                )
                val imageUri = contentResolver.insert(collection, values)
                    ?: throw IllegalStateException("Unable to create gallery image")
                try {
                    contentResolver.openOutputStream(imageUri)?.use { it.write(bytes) }
                        ?: throw IllegalStateException("Unable to open gallery image")
                    contentResolver.update(
                        imageUri,
                        ContentValues().apply {
                            put(MediaStore.Images.Media.IS_PENDING, 0)
                        },
                        null,
                        null,
                    )
                } catch (error: Exception) {
                    contentResolver.delete(imageUri, null, null)
                    throw error
                }
                result.success(imageUri.toString())
                return
            }

            val directory = File(
                Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_PICTURES,
                ),
                galleryFolder,
            )
            require(directory.mkdirs() || directory.isDirectory) {
                "Unable to create gallery folder"
            }
            val target = File(directory, fileName)
            target.outputStream().use { it.write(bytes) }
            MediaScannerConnection.scanFile(
                this,
                arrayOf(target.absolutePath),
                arrayOf(mimeType),
                null,
            )
            result.success(Uri.fromFile(target).toString())
        } catch (error: Exception) {
            result.error("gallery_write_failed", error.message, null)
        }
    }

    private fun Map<*, *>.string(key: String): String? = get(key) as? String

    private fun readHlsDownloadArguments(arguments: Map<*, *>?): HlsDownloadArguments? {
        val downloadId = arguments?.get("downloadId") as? String ?: return null
        val cacheNamespace = arguments["cacheNamespace"] as? String ?: return null
        val uri = arguments["uri"] as? String ?: return null
        val startMs = (arguments["startMs"] as? Number)?.toLong() ?: return null
        val endMs = (arguments["endMs"] as? Number)?.toLong()
        val headers = readHeaders(arguments["headers"]) ?: return null
        val isJapaneseAsmrMedia =
            arguments["isJapaneseAsmrMedia"] as? Boolean ?: false
        val allowInteractiveVerification =
            arguments["allowInteractiveVerification"] as? Boolean == true &&
                isJapaneseAsmrMedia
        if (downloadId.isBlank() || cacheNamespace.isBlank()) return null
        if (startMs < 0L || (endMs != null && endMs <= startMs)) return null
        return HlsDownloadArguments(
            downloadId,
            cacheNamespace,
            uri,
            headers,
            startMs,
            endMs,
            isJapaneseAsmrMedia,
            allowInteractiveVerification,
        )
    }

    private fun readHeaders(rawHeaders: Any?): Map<String, String>? {
        if (rawHeaders == null) return emptyMap()
        val headers = rawHeaders as? Map<*, *> ?: return null
        val result = linkedMapOf<String, String>()
        for ((rawName, rawValue) in headers) {
            val name = rawName as? String ?: return null
            val value = rawValue as? String ?: return null
            result[name] = value
        }
        return result
    }

    private data class HlsDownloadArguments(
        val downloadId: String,
        val cacheNamespace: String,
        val uri: String,
        val headers: Map<String, String>,
        val startMs: Long,
        val endMs: Long?,
        val isJapaneseAsmrMedia: Boolean,
        val allowInteractiveVerification: Boolean,
    )

    private fun directoryDocumentUri(treeUriValue: String): Uri {
        val treeUri = Uri.parse(treeUriValue)
        val treeDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
        return DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocumentId)
    }

    companion object {
        private const val DIRECTORY_PICKER_REQUEST = 7412
        private const val DIRECTORY_URI_KEY = "external_directory_uri"
    }
}
