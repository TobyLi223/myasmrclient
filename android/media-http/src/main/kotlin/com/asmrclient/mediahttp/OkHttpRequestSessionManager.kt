package com.asmrclient.mediahttp

import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody.Companion.toRequestBody
import okio.Buffer
import java.io.Closeable
import java.io.IOException
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

class OkHttpRequestSessionManager(
    private val client: OkHttpClient = MediaHttpClient.get(),
    private val chunkSizeBytes: Int = DEFAULT_CHUNK_SIZE_BYTES,
) : Closeable {
    private val sessions = ConcurrentHashMap<String, RequestSession>()

    init {
        require(chunkSizeBytes > 0) { "chunkSizeBytes must be positive" }
    }

    fun reserve(requestId: String) {
        require(requestId.isNotBlank()) { "requestId must not be blank" }
        check(sessions.putIfAbsent(requestId, RequestSession()) == null) {
            "Request is already active"
        }
    }

    fun open(
        requestId: String,
        method: String,
        url: String,
        headers: Map<String, String>,
        body: ByteArray,
        followRedirects: Boolean,
        maxRedirects: Int,
        persistentConnection: Boolean,
        verifyJapaneseAsmrMedia: Boolean = false,
    ): Map<String, Any?> {
        val session = sessions[requestId]
            ?: throw IOException("HTTP request was cancelled before it started")
        try {
            val requestClient = if (verifyJapaneseAsmrMedia) {
                MediaHttpClient.forJapaneseAsmrMedia(
                    client,
                    allowInteractiveVerification = true,
                )
            } else {
                client
            }
            var currentUrl = Request.Builder().url(url).build().url
            var currentMethod = method
            var currentBody: ByteArray? = body.takeIf { it.isNotEmpty() }
            var currentHeaders = headers.toMutableMap()
            var redirectCount = 0

            while (true) {
                if (session.isCancelled) {
                    throw IOException("HTTP request was cancelled")
                }
                val requestBody = requestBody(currentMethod, currentBody, currentHeaders)
                val requestBuilder = Request.Builder()
                    .url(currentUrl)
                    .method(currentMethod, requestBody)
                currentHeaders.forEach { (name, value) ->
                    requestBuilder.header(name, value)
                }
                if (!persistentConnection &&
                    currentHeaders.keys.none { it.equals("Connection", ignoreCase = true) }
                ) {
                    requestBuilder.header("Connection", "close")
                }

                val request = requestBuilder.build()
                val call = requestClient.newBuilder()
                    .followRedirects(false)
                    .followSslRedirects(false)
                    .build()
                    .newCall(request)
                session.attach(call)
                val response = call.execute()
                if (session.isCancelled) {
                    response.close()
                    throw IOException("HTTP request was cancelled")
                }
                if (!followRedirects || !response.isRedirect) {
                    if (!session.attach(response)) {
                        throw IOException("HTTP request was cancelled")
                    }
                    return responseHead(response, persistentConnection)
                }

                val location = response.header("Location")
                val nextUrl = location?.let(response.request.url::resolve)
                if (nextUrl == null ||
                    (nextUrl.scheme != "http" && nextUrl.scheme != "https")
                ) {
                    if (!session.attach(response)) {
                        throw IOException("HTTP request was cancelled")
                    }
                    return responseHead(response, persistentConnection)
                }
                if (redirectCount >= maxRedirects) {
                    response.close()
                    throw IOException("Too many redirects")
                }

                val previousUrl = response.request.url
                if (!sameOrigin(previousUrl, nextUrl)) {
                    currentHeaders = currentHeaders.filterNot { (name, _) ->
                        name.lowercase(Locale.US) in CROSS_ORIGIN_SENSITIVE_HEADERS
                    }.toMutableMap()
                }
                val normalizedMethod = currentMethod.uppercase(Locale.US)
                if ((response.code == 303 &&
                        normalizedMethod != "GET" && normalizedMethod != "HEAD") ||
                    ((response.code == 301 || response.code == 302) &&
                        normalizedMethod == "POST")
                ) {
                    currentMethod = "GET"
                    currentBody = null
                    currentHeaders.keys
                        .filter { it.lowercase(Locale.US) in BODY_HEADERS }
                        .toList()
                        .forEach(currentHeaders::remove)
                }
                response.close()
                currentUrl = nextUrl
                redirectCount++
            }
        } catch (error: Exception) {
            sessions.remove(requestId, session)
            session.cancel()
            throw error
        }
    }

    fun readNextChunk(requestId: String): ByteArray? {
        val session = sessions[requestId]
            ?: throw IOException("HTTP response is no longer active")
        return try {
            val chunk = session.readNextChunk(chunkSizeBytes)
            if (chunk == null) sessions.remove(requestId, session)
            chunk
        } catch (error: Exception) {
            sessions.remove(requestId, session)
            session.cancel()
            throw error
        }
    }

    fun cancel(requestId: String) {
        sessions.remove(requestId)?.cancel()
    }

    override fun close() {
        val active = sessions.values.toList()
        sessions.clear()
        active.forEach(RequestSession::cancel)
    }

    private fun requestBody(
        method: String,
        bytes: ByteArray?,
        headers: Map<String, String>,
    ): RequestBody? {
        val bodyRequired = method.uppercase(Locale.US) in METHODS_REQUIRING_BODY
        if (bytes == null && !bodyRequired) return null
        val contentType = headers.entries
            .firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }
            ?.value
            ?.toMediaTypeOrNull()
        return (bytes ?: ByteArray(0)).toRequestBody(contentType)
    }

    private fun responseHead(
        response: Response,
        persistentConnection: Boolean,
    ): Map<String, Any?> {
        val responseHeaders = linkedMapOf<String, String>()
        response.headers.names().forEach { name ->
            responseHeaders[name.lowercase(Locale.US)] =
                response.headers.values(name).joinToString(",")
        }
        val contentLength = response.body?.contentLength() ?: -1L
        return mapOf(
            "statusCode" to response.code,
            "headers" to responseHeaders,
            "contentLength" to contentLength.takeIf { it >= 0L },
            "reasonPhrase" to response.message,
            "isRedirect" to response.isRedirect,
            "persistentConnection" to persistentConnection,
            "url" to response.request.url.toString(),
        )
    }

    private fun sameOrigin(first: HttpUrl, second: HttpUrl): Boolean =
        first.scheme == second.scheme &&
            first.host == second.host &&
            first.port == second.port

    private class RequestSession {
        @Volatile
        var isCancelled = false
            private set

        @Volatile
        private var call: Call? = null

        private var response: Response? = null

        fun attach(call: Call) {
            this.call = call
            if (isCancelled) call.cancel()
        }

        @Synchronized
        fun attach(response: Response): Boolean {
            if (isCancelled) {
                response.close()
                return false
            }
            this.response = response
            return true
        }

        @Synchronized
        fun readNextChunk(chunkSizeBytes: Int): ByteArray? {
            if (isCancelled) throw IOException("HTTP request was cancelled")
            val body = response?.body ?: return null
            val buffer = Buffer()
            val bytesRead = body.source().read(buffer, chunkSizeBytes.toLong())
            if (bytesRead == -1L) {
                response?.close()
                response = null
                return null
            }
            return buffer.readByteArray(bytesRead)
        }

        fun cancel() {
            isCancelled = true
            call?.cancel()
            synchronized(this) {
                response?.close()
                response = null
            }
        }
    }

    private companion object {
        const val DEFAULT_CHUNK_SIZE_BYTES = 64 * 1024
        val CROSS_ORIGIN_SENSITIVE_HEADERS = setOf(
            "authorization",
            "cookie",
            "cookie2",
            "proxy-authorization",
            "referer",
        )
        val BODY_HEADERS = setOf(
            "content-length",
            "content-type",
            "content-encoding",
            "transfer-encoding",
        )
        val METHODS_REQUIRING_BODY = setOf("POST", "PUT", "PATCH", "PROPPATCH", "REPORT")
    }
}
