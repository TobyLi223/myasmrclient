package com.asmrclient.asmr_client

import android.content.Context
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.TimeUnit
import java.util.zip.ZipInputStream

internal class JapaneseOcrModelStore(context: Context) {
    private val appContext = context.applicationContext
    private val root = File(appContext.filesDir, "image-ocr-models")
    private val client = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(120, TimeUnit.SECONDS)
        .build()

    fun isReady(): Boolean = MODELS.all(::isReady)

    fun installMissing() {
        check(root.exists() || root.mkdirs()) { "无法创建 OCR 模型目录" }
        for (model in MODELS) {
            if (!isReady(model)) install(model)
        }
    }

    fun mangaOcrDirectory(): File = modelDirectory(MANGA_OCR)

    fun detectorFile(): File = File(modelDirectory(TEXT_DETECTOR), "comictextdetector.pt.onnx")

    private fun isReady(model: Model): Boolean {
        val directory = modelDirectory(model)
        return model.files.all { name ->
            File(directory, name).let { it.isFile && it.length() > 0L }
        }
    }

    private fun install(model: Model) {
        val directory = modelDirectory(model)
        val staging = File(root, "${model.id}.staging")
        val backup = File(root, "${model.id}.backup")
        val archive = File(appContext.cacheDir, "${model.id}.zip")
        val partial = File(appContext.cacheDir, "${model.id}.zip.part")
        check(staging.deleteRecursively() || !staging.exists()) {
            "无法清理 OCR 模型暂存目录"
        }
        check(backup.deleteRecursively() || !backup.exists()) {
            "无法清理 OCR 模型备份目录"
        }
        check(archive.delete() || !archive.exists()) { "无法清理旧 OCR 模型包" }
        check(partial.delete() || !partial.exists()) { "无法清理未完成的 OCR 下载" }

        try {
            download(model, partial)
            check(partial.renameTo(archive)) { "无法保存 OCR 模型下载包" }
            extract(model, archive, staging)
            if (directory.exists()) {
                check(directory.renameTo(backup)) { "无法备份现有 OCR 模型" }
            }
            if (!staging.renameTo(directory)) {
                if (backup.exists()) backup.renameTo(directory)
                error("无法安装 OCR 模型")
            }
            backup.deleteRecursively()
        } finally {
            archive.delete()
            partial.delete()
            staging.deleteRecursively()
            if (backup.exists() && !directory.exists()) backup.renameTo(directory)
        }
    }

    private fun download(model: Model, destination: File) {
        val request = Request.Builder()
            .url(model.url)
            .header("User-Agent", "asmr-client")
            .build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) {
                throw IOException("GitHub 模型下载失败：HTTP ${response.code}")
            }
            val body = response.body ?: throw IOException("GitHub 返回了空模型文件")
            if (body.contentLength() > MAX_ARCHIVE_BYTES) {
                throw IOException("OCR 模型包超过大小限制")
            }
            var bytesWritten = 0L
            body.byteStream().use { input ->
                FileOutputStream(destination).use { output ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        bytesWritten += count
                        if (bytesWritten > MAX_ARCHIVE_BYTES) {
                            throw IOException("OCR 模型包超过大小限制")
                        }
                        output.write(buffer, 0, count)
                    }
                    output.fd.sync()
                }
            }
            if (bytesWritten == 0L) throw IOException("GitHub 返回了空模型文件")
        }
    }

    private fun extract(model: Model, archive: File, staging: File) {
        val signature = ByteArray(4)
        archive.inputStream().use { input ->
            if (input.read(signature) != signature.size ||
                !signature.contentEquals(byteArrayOf(0x50, 0x4b, 0x03, 0x04))
            ) {
                throw IOException("OCR 模型包格式无效")
            }
        }
        check(staging.mkdirs()) { "无法创建 OCR 模型暂存目录" }
        val canonicalRoot = staging.canonicalPath + File.separator
        var expandedBytes = 0L
        ZipInputStream(archive.inputStream()).use { zip ->
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            while (true) {
                val entry = zip.nextEntry ?: break
                if (!entry.isDirectory) {
                    val outputFile = File(staging, entry.name)
                    if (!outputFile.canonicalPath.startsWith(canonicalRoot)) {
                        throw SecurityException("OCR 模型包包含越界路径")
                    }
                    outputFile.parentFile?.let { parent ->
                        check(parent.exists() || parent.mkdirs()) {
                            "无法创建 OCR 模型文件目录"
                        }
                    }
                    FileOutputStream(outputFile).use { output ->
                        while (true) {
                            val count = zip.read(buffer)
                            if (count < 0) break
                            expandedBytes += count
                            if (expandedBytes > MAX_EXPANDED_BYTES) {
                                throw IOException("OCR 模型包解压后超过大小限制")
                            }
                            output.write(buffer, 0, count)
                        }
                    }
                }
                zip.closeEntry()
            }
        }
        if (model.files.any { name -> File(staging, name).let { !it.isFile || it.length() == 0L } }) {
            throw IOException("OCR 模型包缺少必要文件")
        }
    }

    private fun modelDirectory(model: Model): File = File(root, model.id)

    private data class Model(
        val id: String,
        val url: String,
        val files: List<String>,
    )

    private companion object {
        const val MAX_ARCHIVE_BYTES = 180L * 1024L * 1024L
        const val MAX_EXPANDED_BYTES = 320L * 1024L * 1024L
        val MANGA_OCR = Model(
            id = "manga-ocr-base",
            url = "https://github.com/CeuiLiSA/Pixiv-Shaft/releases/download/v4.5.1/manga-ocr-base-int8.zip",
            files = listOf(
                "config.json",
                "encoder_model_quantized.onnx",
                "decoder_model_quantized.onnx",
                "vocab.json",
            ),
        )
        val TEXT_DETECTOR = Model(
            id = "comic-text-detector",
            url = "https://github.com/CeuiLiSA/Pixiv-Shaft/releases/download/v4.5.1/comic-text-detector.zip",
            files = listOf("comictextdetector.pt.onnx"),
        )
        val MODELS = listOf(MANGA_OCR, TEXT_DETECTOR)
    }
}
