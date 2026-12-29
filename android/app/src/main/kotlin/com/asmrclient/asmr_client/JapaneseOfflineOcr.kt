package com.asmrclient.asmr_client

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.FloatBuffer
import java.nio.LongBuffer
import java.text.Normalizer
import kotlin.math.roundToInt

internal class JapaneseOfflineOcr(private val modelStore: JapaneseOcrModelStore) {
    private val environment = OrtEnvironment.getEnvironment()
    private var detectorSession: OrtSession? = null
    private var encoderSession: OrtSession? = null
    private var decoderSession: OrtSession? = null
    private var detectorInputName = "images"
    private var detectorOutputIndex = -1
    private var config: MangaOcrConfig? = null
    private var vocabulary: List<String>? = null

    @Synchronized
    fun recognize(file: File): List<Map<String, Any>> {
        require(file.isFile && file.canRead()) { "图片文件不可用" }
        check(modelStore.isReady()) { "请先在设置中手动下载离线 OCR 模型" }
        loadSessions()

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "图片格式无效" }
        var sample = 1
        while (
            maxOf(bounds.outWidth / sample, bounds.outHeight / sample) > MAX_IMAGE_SIDE ||
            bounds.outWidth.toLong() / sample * (bounds.outHeight.toLong() / sample) >
                MAX_IMAGE_PIXELS
        ) {
            sample *= 2
        }
        val bitmap = BitmapFactory.decodeFile(
            file.absolutePath,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            },
        ) ?: error("无法读取图片")
        val scaleX = bounds.outWidth.toFloat() / bitmap.width
        val scaleY = bounds.outHeight.toFloat() / bitmap.height

        return try {
            detect(bitmap).mapNotNull { box ->
                val paddingX = box.width * CROP_PADDING
                val paddingY = box.height * CROP_PADDING
                val left = (box.left - paddingX).toInt().coerceIn(0, bitmap.width - 1)
                val top = (box.top - paddingY).toInt().coerceIn(0, bitmap.height - 1)
                val right = (box.right + paddingX).toInt().coerceIn(left + 1, bitmap.width)
                val bottom = (box.bottom + paddingY).toInt().coerceIn(top + 1, bitmap.height)
                val crop = Bitmap.createBitmap(bitmap, left, top, right - left, bottom - top)
                val text = try {
                    recognizeCrop(crop).trimEnd { it in TRAILING_NOISE }
                } finally {
                    crop.recycle()
                }
                if (text.isBlank()) return@mapNotNull null
                mapOf(
                    "text" to text,
                    "left" to (left * scaleX).roundToInt(),
                    "top" to (top * scaleY).roundToInt(),
                    "right" to (right * scaleX).roundToInt(),
                    "bottom" to (bottom * scaleY).roundToInt(),
                )
            }
        } finally {
            bitmap.recycle()
        }
    }

    @Synchronized
    fun release() {
        detectorSession?.close()
        encoderSession?.close()
        decoderSession?.close()
        detectorSession = null
        encoderSession = null
        decoderSession = null
        config = null
        vocabulary = null
    }

    private fun loadSessions() {
        if (detectorSession != null && encoderSession != null && decoderSession != null) return
        val detector = createSession(modelStore.detectorFile())
        var encoder: OrtSession? = null
        var decoder: OrtSession? = null
        try {
            val mangaDirectory = modelStore.mangaOcrDirectory()
            val json = JSONObject(File(mangaDirectory, "config.json").readText())
            val mean = json.getJSONArray("image_mean").toFloatArray()
            val std = json.getJSONArray("image_std").toFloatArray()
            val nextConfig = MangaOcrConfig(
                encoderFile = json.getString("encoder_file"),
                decoderFile = json.getString("decoder_file"),
                vocabFile = json.getString("vocab_file"),
                imageSize = json.getInt("image_size"),
                imageMean = mean,
                imageStd = std,
                bosTokenId = json.getInt("bos_token_id"),
                eosTokenId = json.getInt("eos_token_id"),
                padTokenId = json.optInt("pad_token_id", 0),
                maxLength = json.optInt("max_length", 300),
            )
            require(
                nextConfig.encoderFile == "encoder_model_quantized.onnx" &&
                    nextConfig.decoderFile == "decoder_model_quantized.onnx" &&
                    nextConfig.vocabFile == "vocab.json"
            ) {
                "Manga-OCR 文件配置不受支持"
            }
            require(nextConfig.imageSize in 1..1024 && nextConfig.maxLength in 1..1024) {
                "Manga-OCR 图像或解码长度配置无效"
            }
            require(nextConfig.imageMean.size == 3 && nextConfig.imageStd.size == 3) {
                "Manga-OCR 图像配置无效"
            }
            require(nextConfig.imageStd.all { it != 0f }) {
                "Manga-OCR 标准差配置无效"
            }
            encoder = createSession(File(mangaDirectory, nextConfig.encoderFile))
            decoder = createSession(File(mangaDirectory, nextConfig.decoderFile))
            val vocabJson = JSONArray(File(mangaDirectory, nextConfig.vocabFile).readText())
            val tokens = List(vocabJson.length()) { vocabJson.getString(it) }
            val detectorShape = detector.outputInfo.values.mapNotNull { info ->
                (info.info as? TensorInfo)?.shape
            }
            detectorOutputIndex = detectorShape.indexOfFirst {
                it.size == 3 && it[2] in 5..16
            }
            check(detectorOutputIndex >= 0) { "文本检测模型输出格式不支持" }
            detectorInputName = detector.inputNames.firstOrNull() ?: "images"
            detectorSession = detector
            encoderSession = encoder
            decoderSession = decoder
            config = nextConfig
            vocabulary = tokens
        } catch (error: Exception) {
            detector.close()
            encoder?.close()
            decoder?.close()
            throw error
        }
    }

    private fun createSession(file: File): OrtSession {
        check(file.isFile && file.length() > 0L) { "OCR 模型文件缺失：${file.name}" }
        val options = OrtSession.SessionOptions()
        return try {
            options.setIntraOpNumThreads(2)
            environment.createSession(file.absolutePath, options)
        } finally {
            options.close()
        }
    }

    private fun detect(bitmap: Bitmap): List<DetectionBox> {
        val session = checkNotNull(detectorSession)
        val scale = minOf(
            DETECTOR_INPUT_SIZE.toFloat() / bitmap.width,
            DETECTOR_INPUT_SIZE.toFloat() / bitmap.height,
        )
        val resizedWidth = (bitmap.width * scale).roundToInt().coerceAtLeast(1)
        val resizedHeight = (bitmap.height * scale).roundToInt().coerceAtLeast(1)
        val padLeft = (
            (DETECTOR_INPUT_SIZE - resizedWidth) / 2f - 0.1f
            ).roundToInt()
        val padTop = (
            (DETECTOR_INPUT_SIZE - resizedHeight) / 2f - 0.1f
            ).roundToInt()
        val letterbox = Bitmap.createBitmap(
            DETECTOR_INPUT_SIZE,
            DETECTOR_INPUT_SIZE,
            Bitmap.Config.ARGB_8888,
        )
        val inputValues = try {
            val canvas = Canvas(letterbox)
            canvas.drawColor(Color.rgb(114, 114, 114))
            canvas.drawBitmap(
                bitmap,
                Rect(0, 0, bitmap.width, bitmap.height),
                RectF(
                    padLeft.toFloat(),
                    padTop.toFloat(),
                    (padLeft + resizedWidth).toFloat(),
                    (padTop + resizedHeight).toFloat(),
                ),
                Paint(Paint.FILTER_BITMAP_FLAG),
            )
            val planeSize = DETECTOR_INPUT_SIZE * DETECTOR_INPUT_SIZE
            FloatBuffer.allocate(3 * planeSize).apply {
                val row = IntArray(DETECTOR_INPUT_SIZE)
                for (y in 0 until DETECTOR_INPUT_SIZE) {
                    letterbox.getPixels(
                        row,
                        0,
                        DETECTOR_INPUT_SIZE,
                        0,
                        y,
                        DETECTOR_INPUT_SIZE,
                        1,
                    )
                    for (x in 0 until DETECTOR_INPUT_SIZE) {
                        val pixel = row[x]
                        val offset = y * DETECTOR_INPUT_SIZE + x
                        put(offset, Color.red(pixel) / 255f)
                        put(planeSize + offset, Color.green(pixel) / 255f)
                        put(2 * planeSize + offset, Color.blue(pixel) / 255f)
                    }
                }
                position(limit())
                rewind()
            }
        } finally {
            letterbox.recycle()
        }
        val tensor = OnnxTensor.createTensor(
            environment,
            inputValues,
            longArrayOf(1, 3, DETECTOR_INPUT_SIZE.toLong(), DETECTOR_INPUT_SIZE.toLong()),
        )
        try {
            session.run(mapOf(detectorInputName to tensor)).use { output ->
                val prediction = output[detectorOutputIndex] as OnnxTensor
                val shape = prediction.info.shape
                check(shape.size == 3 && shape[2] >= 6) { "文本检测器返回了无效结果" }
                val count = shape[1].toInt()
                val columns = shape[2].toInt()
                val values = prediction.floatBuffer
                val candidates = ArrayList<DetectionBox>()
                for (index in 0 until count) {
                    val offset = index * columns
                    val objectness = values.get(offset + 4)
                    if (objectness < DETECTOR_CONFIDENCE) continue
                    var classScore = 1f
                    if (columns > 5) {
                        classScore = Float.NEGATIVE_INFINITY
                        for (column in 5 until columns) {
                            classScore = maxOf(classScore, values.get(offset + column))
                        }
                    }
                    val confidence = objectness * classScore
                    if (confidence < DETECTOR_CONFIDENCE) continue
                    val centerX = values.get(offset) - padLeft
                    val centerY = values.get(offset + 1) - padTop
                    val left = (
                        (centerX - values.get(offset + 2) / 2f) / scale
                        ).coerceIn(0f, bitmap.width.toFloat())
                    val top = (
                        (centerY - values.get(offset + 3) / 2f) / scale
                        ).coerceIn(0f, bitmap.height.toFloat())
                    val right = (
                        (centerX + values.get(offset + 2) / 2f) / scale
                        ).coerceIn(0f, bitmap.width.toFloat())
                    val bottom = (
                        (centerY + values.get(offset + 3) / 2f) / scale
                        ).coerceIn(0f, bitmap.height.toFloat())
                    if (right > left && bottom > top) {
                        candidates += DetectionBox(left, top, right, bottom, confidence)
                    }
                }
                return nonMaximumSuppression(candidates)
            }
        } finally {
            tensor.close()
        }
    }

    private fun nonMaximumSuppression(boxes: List<DetectionBox>): List<DetectionBox> {
        val pending = boxes.sortedByDescending { it.confidence }.toMutableList()
        val kept = mutableListOf<DetectionBox>()
        while (pending.isNotEmpty()) {
            val current = pending.removeAt(0)
            kept += current
            pending.removeAll { intersectionOverUnion(current, it) > DETECTOR_IOU_THRESHOLD }
        }
        return kept
    }

    private fun intersectionOverUnion(a: DetectionBox, b: DetectionBox): Float {
        val left = maxOf(a.left, b.left)
        val top = maxOf(a.top, b.top)
        val right = minOf(a.right, b.right)
        val bottom = minOf(a.bottom, b.bottom)
        val intersection = maxOf(0f, right - left) * maxOf(0f, bottom - top)
        val areaA = (a.right - a.left) * (a.bottom - a.top)
        val areaB = (b.right - b.left) * (b.bottom - b.top)
        return if (intersection <= 0f) 0f else intersection / (areaA + areaB - intersection)
    }

    private fun recognizeCrop(bitmap: Bitmap): String {
        val cfg = checkNotNull(config)
        val encoder = checkNotNull(encoderSession)
        val decoder = checkNotNull(decoderSession)
        val tokens = checkNotNull(vocabulary)
        val size = cfg.imageSize
        val scaled = Bitmap.createScaledBitmap(bitmap, size, size, true)
        val inputValues = try {
            val pixels = IntArray(size * size)
            scaled.getPixels(pixels, 0, size, 0, 0, size, size)
            FloatBuffer.allocate(3 * size * size).apply {
                for (channel in 0..2) {
                    for (pixel in pixels) {
                        val component = when (channel) {
                            0 -> Color.red(pixel)
                            1 -> Color.green(pixel)
                            else -> Color.blue(pixel)
                        }
                        put(
                            (component / 255f - cfg.imageMean[channel]) /
                                cfg.imageStd[channel],
                        )
                    }
                }
                rewind()
            }
        } finally {
            if (scaled !== bitmap) scaled.recycle()
        }
        val pixelTensor = OnnxTensor.createTensor(
            environment,
            inputValues,
            longArrayOf(1, 3, size.toLong(), size.toLong()),
        )
        try {
            encoder.run(mapOf("pixel_values" to pixelTensor)).use { encoderOutput ->
                val encoderHidden = encoderOutput[0] as OnnxTensor
                val decodedTokens = mutableListOf<Int>()
                var decoderInput = longArrayOf(cfg.bosTokenId.toLong())
                for (step in 0 until cfg.maxLength) {
                    val inputTensor = OnnxTensor.createTensor(
                        environment,
                        LongBuffer.wrap(decoderInput),
                        longArrayOf(1, decoderInput.size.toLong()),
                    )
                    val nextToken = try {
                        decoder.run(
                            mapOf(
                                "input_ids" to inputTensor,
                                "encoder_hidden_states" to encoderHidden,
                            ),
                        ).use { decoderOutput ->
                            val logits = decoderOutput[0] as OnnxTensor
                            val shape = logits.info.shape
                            val vocabSize = shape[2].toInt()
                            val offset = (shape[1].toInt() - 1) * vocabSize
                            val values = logits.floatBuffer
                            var bestIndex = 0
                            var maximum = Float.NEGATIVE_INFINITY
                            for (index in 0 until vocabSize) {
                                val value = values.get(offset + index)
                                if (value > maximum) {
                                    maximum = value
                                    bestIndex = index
                                }
                            }
                            bestIndex
                        }
                    } finally {
                        inputTensor.close()
                    }
                    if (nextToken == cfg.eosTokenId) break
                    decodedTokens += nextToken
                    decoderInput += nextToken.toLong()
                }
                val output = StringBuilder()
                for (tokenId in decodedTokens) {
                    if (
                        tokenId == cfg.bosTokenId ||
                        tokenId == cfg.eosTokenId ||
                        tokenId == cfg.padTokenId ||
                        tokenId !in tokens.indices
                    ) {
                        continue
                    }
                    val token = tokens[tokenId]
                    if (token in SPECIAL_TOKENS) continue
                    output.append(token)
                }
                return Normalizer.normalize(output, Normalizer.Form.NFKC)
            }
        } finally {
            pixelTensor.close()
        }
    }

    private fun JSONArray.toFloatArray(): FloatArray =
        FloatArray(length()) { getDouble(it).toFloat() }

    private data class MangaOcrConfig(
        val encoderFile: String,
        val decoderFile: String,
        val vocabFile: String,
        val imageSize: Int,
        val imageMean: FloatArray,
        val imageStd: FloatArray,
        val bosTokenId: Int,
        val eosTokenId: Int,
        val padTokenId: Int,
        val maxLength: Int,
    )

    private data class DetectionBox(
        val left: Float,
        val top: Float,
        val right: Float,
        val bottom: Float,
        val confidence: Float,
    ) {
        val width: Float get() = right - left
        val height: Float get() = bottom - top
    }

    private companion object {
        const val DETECTOR_INPUT_SIZE = 1024
        const val DETECTOR_CONFIDENCE = 0.4f
        const val DETECTOR_IOU_THRESHOLD = 0.35f
        const val CROP_PADDING = 0.04f
        const val MAX_IMAGE_SIDE = 3000
        const val MAX_IMAGE_PIXELS = 12_000_000L
        val SPECIAL_TOKENS = setOf("[CLS]", "[SEP]", "[PAD]", "[UNK]", "[MASK]")
        val TRAILING_NOISE = setOf(
            '〈', '〉', '《', '》', '「', '」', '『', '』', '【', '】',
            '(', ')', '（', '）', '[', ']', '［', '］', '〔', '〕',
            '"', '\'', '‘', '’', '“', '”',
        )
    }
}
