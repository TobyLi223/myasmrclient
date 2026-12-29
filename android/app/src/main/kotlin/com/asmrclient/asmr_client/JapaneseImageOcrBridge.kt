package com.asmrclient.asmr_client

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

internal class JapaneseImageOcrBridge(context: Context) :
    MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val models = JapaneseOcrModelStore(appContext)
    private val recognizer = JapaneseOfflineOcr(models)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> execute(result, "status_failed") {
                mapOf("supported" to true, "available" to models.isReady())
            }
            "download" -> execute(result, "download_failed") {
                models.installMissing()
                null
            }
            "recognize" -> {
                val path = call.argument<String>("filePath")
                if (path.isNullOrBlank()) {
                    result.error("invalid_arguments", "Missing image file path", null)
                    return
                }
                execute(result, "recognition_failed") {
                    recognizer.recognize(File(path))
                }
            }
            else -> result.notImplemented()
        }
    }

    fun releaseSessions() {
        executor.execute { recognizer.release() }
    }

    fun close() {
        executor.execute { recognizer.release() }
        executor.shutdown()
    }

    private fun execute(
        result: MethodChannel.Result,
        errorCode: String,
        block: () -> Any?,
    ) {
        try {
            executor.execute {
                try {
                    val value = block()
                    mainHandler.post { result.success(value) }
                } catch (error: Exception) {
                    mainHandler.post {
                        result.error(errorCode, error.message ?: "OCR operation failed", null)
                    }
                }
            }
        } catch (error: Exception) {
            result.error(errorCode, error.message ?: "OCR executor is unavailable", null)
        }
    }
}
