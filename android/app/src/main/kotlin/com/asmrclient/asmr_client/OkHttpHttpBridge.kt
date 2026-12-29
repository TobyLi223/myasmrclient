package com.asmrclient.asmr_client

import android.os.Handler
import android.os.Looper
import com.asmrclient.mediahttp.OkHttpRequestSessionManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.Closeable
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

internal class OkHttpHttpBridge : MethodChannel.MethodCallHandler, Closeable {
    private val sessions = OkHttpRequestSessionManager()
    private val executor: ExecutorService = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var closed = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (closed) {
            result.error("client_closed", "HTTP client is closed", null)
            return
        }
        when (call.method) {
            "openRequest" -> openRequest(call, result)
            "readNextChunk" -> readNextChunk(call, result)
            "cancelRequest" -> {
                val requestId = call.argument<String>("requestId")
                if (requestId != null) sessions.cancel(requestId)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun openRequest(call: MethodCall, result: MethodChannel.Result) {
        val requestId = call.argument<String>("requestId")
        val method = call.argument<String>("method")
        val url = call.argument<String>("url")
        val headers = readHeaders(call.argument("headers"))
        val body = call.argument<ByteArray>("body") ?: ByteArray(0)
        val followRedirects = call.argument<Boolean>("followRedirects") ?: true
        val maxRedirects = call.argument<Number>("maxRedirects")?.toInt() ?: 5
        val persistentConnection =
            call.argument<Boolean>("persistentConnection") ?: true
        val verifyJapaneseAsmrMedia =
            call.argument<Boolean>("verifyJapaneseAsmrMedia") ?: false
        if (requestId.isNullOrBlank() || method.isNullOrBlank() ||
            url.isNullOrBlank() || headers == null
        ) {
            result.error("invalid_arguments", "Invalid HTTP request", null)
            return
        }
        try {
            sessions.reserve(requestId)
            executor.execute {
                try {
                    val response = sessions.open(
                        requestId,
                        method,
                        url,
                        headers,
                        body,
                        followRedirects,
                        maxRedirects,
                        persistentConnection,
                        verifyJapaneseAsmrMedia,
                    )
                    reply(result) { it.success(response) }
                } catch (error: Exception) {
                    reply(result) {
                        it.error(
                            "http_error",
                            error.message ?: error.javaClass.simpleName,
                            null,
                        )
                    }
                }
            }
        } catch (error: Exception) {
            sessions.cancel(requestId)
            result.error(
                "http_error",
                error.message ?: error.javaClass.simpleName,
                null,
            )
        }
    }

    private fun readNextChunk(call: MethodCall, result: MethodChannel.Result) {
        val requestId = call.argument<String>("requestId")
        if (requestId.isNullOrBlank()) {
            result.error("invalid_arguments", "Missing requestId", null)
            return
        }
        executor.execute {
            try {
                val chunk = sessions.readNextChunk(requestId)
                reply(result) { it.success(chunk) }
            } catch (error: Exception) {
                reply(result) {
                    it.error(
                        "http_error",
                        error.message ?: error.javaClass.simpleName,
                        null,
                    )
                }
            }
        }
    }

    private fun readHeaders(raw: Any?): Map<String, String>? {
        if (raw == null) return emptyMap()
        val values = raw as? Map<*, *> ?: return null
        val headers = linkedMapOf<String, String>()
        for ((name, value) in values) {
            if (name !is String || value !is String) return null
            headers[name] = value
        }
        return headers
    }

    private fun reply(
        result: MethodChannel.Result,
        action: (MethodChannel.Result) -> Unit,
    ) {
        mainHandler.post { action(result) }
    }

    override fun close() {
        closed = true
        sessions.close()
        executor.shutdownNow()
    }
}
