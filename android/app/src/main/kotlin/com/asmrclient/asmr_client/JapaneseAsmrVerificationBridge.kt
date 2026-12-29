package com.asmrclient.asmr_client

import android.app.Activity
import android.app.Dialog
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Bitmap
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.DownloadListener
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import com.asmrclient.mediahttp.JapaneseAsmrWebViewCookiePolicy
import io.flutter.plugin.common.MethodChannel
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.Closeable
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

internal class JapaneseAsmrVerificationBridge(
    private val activity: Activity,
    private val canShowMediaVerification: () -> Boolean = { true },
    private val pageWaitTimeoutMs: Long = VERIFICATION_TIMEOUT_MS,
) : Closeable {
    private val handler = Handler(Looper.getMainLooper())
    private val cookieManager = CookieManager.getInstance()
    private var activeVerification: Verification? = null
    private val pendingWaiters = mutableListOf<PendingWaiter>()
    private var closed = false

    fun verifyChallenge(argument: Any?, result: MethodChannel.Result) {
        val target = JapaneseAsmrWebViewCookiePolicy.verificationTarget(argument)
        if (target == null) {
            result.error("invalid_url", "Invalid Japanese ASMR verification URL", null)
            return
        }
        val waiter = PageWaiter(target, result, handler)
        waiter.startTimeout(pageWaitTimeoutMs) {
            removeWaiter(waiter)
        }
        runOnUiThread { enqueue(target, waiter) }
    }

    fun onHostStarted() {
        runOnUiThread {
            if (!closed) startNextVerification()
        }
    }

    fun awaitMediaChallenge(
        target: HttpUrl,
        isCancelled: () -> Boolean,
    ): Boolean {
        if (!JapaneseAsmrWebViewCookiePolicy.isAllowedOrigin(target.toString()) ||
            Looper.myLooper() == Looper.getMainLooper()
        ) {
            return false
        }
        val waiter = MediaWaiter(target, isCancelled)
        val expiresAtElapsedMs = SystemClock.elapsedRealtime() + VERIFICATION_TIMEOUT_MS
        handler.post { enqueue(target, waiter) }
        try {
            while (!waiter.isCancelled()) {
                val remaining = expiresAtElapsedMs - SystemClock.elapsedRealtime()
                if (remaining <= 0L) break
                if (waiter.completed.await(
                        minOf(remaining, CANCELLATION_POLL_INTERVAL_MS),
                        TimeUnit.MILLISECONDS,
                    )
                ) {
                    return waiter.verified
                }
            }
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
        waiter.cancel()
        runOnUiThread { removeWaiter(waiter) }
        return false
    }

    override fun close() {
        runOnUiThread {
            closed = true
            activeVerification?.let { finishVerification(it, verified = false) }
            pendingWaiters.toList().forEach { it.waiter.complete(false) }
            pendingWaiters.clear()
        }
    }

    private fun enqueue(target: HttpUrl, waiter: VerificationWaiter) {
        if (waiter.isCancelled()) {
            waiter.complete(false)
            return
        }
        if (closed || activity.isFinishing || activity.isDestroyed) {
            waiter.complete(false)
            return
        }
        val active = activeVerification
        if (active == null && !canShowMediaVerification()) {
            pendingWaiters.add(PendingWaiter(target, waiter))
            return
        }
        when {
            active == null -> showVerification(target, mutableListOf(waiter))
            active.origin == target.originKey() -> active.waiters.add(waiter)
            else -> pendingWaiters.add(PendingWaiter(target, waiter))
        }
    }

    private fun showVerification(target: HttpUrl, waiters: MutableList<VerificationWaiter>) {
        if (activity.isFinishing || activity.isDestroyed) {
            waiters.forEach { it.complete(false) }
            return
        }
        if (!canShowMediaVerification()) {
            pendingWaiters.addAll(
                waiters.map { waiter -> PendingWaiter(target, waiter) },
            )
            return
        }
        cookieManager.setAcceptCookie(true)
        val webView = WebView(activity).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
        }
        val dialog = Dialog(activity)
        val verification = Verification(
            dialog = dialog,
            webView = webView,
            origin = target.originKey(),
            waiters = waiters,
            clearanceCookieAtStart = clearanceCookie(target.toString()),
        )
        verification.poll = Runnable { inspectPage(verification) }
        verification.deadline = Runnable {
            finishVerification(verification, verified = false)
        }

        val palette = VerificationPalette.forActivity(activity)
        val siteLabel = TextView(activity).apply {
            text = target.host
            textSize = 11f
            setTextColor(palette.accent)
            setTypeface(typeface, Typeface.BOLD)
            background = roundedBackground(palette.accentSurface, dp(999))
            setPadding(dp(10), dp(5), dp(10), dp(5))
        }
        val title = TextView(activity).apply {
            text = "完成安全验证"
            textSize = 20f
            setTextColor(palette.primaryText)
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER_VERTICAL
        }
        val titleBlock = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            addView(siteLabel)
            addView(
                title,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = dp(7)
                },
            )
        }
        val cancel = Button(activity).apply {
            text = "取消"
            isAllCaps = false
            minWidth = dp(56)
            setTextColor(palette.accent)
            setOnClickListener { finishVerification(verification, verified = false) }
        }
        val header = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(20), dp(18), dp(12), dp(8))
            addView(
                titleBlock,
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
            )
            addView(
                cancel,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
        }
        val guidance = TextView(activity).apply {
            text = "请在下方网页完成验证，验证成功后会自动返回应用。"
            textSize = 13f
            setTextColor(palette.secondaryText)
            setPadding(dp(20), 0, dp(20), dp(16))
        }
        val divider = View(activity).apply {
            setBackgroundColor(palette.outline)
        }
        val content = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            background = roundedBackground(
                palette.surface,
                dp(20),
                palette.outline,
            )
            clipToOutline = true
            addView(
                header,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
            addView(
                guidance,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
            addView(
                divider,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    dp(1),
                ),
            )
            webView.setBackgroundColor(palette.surface)
            addView(
                webView,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    0,
                    1f,
                ),
            )
        }

        webView.webViewClient = object : WebViewClient() {
            @Suppress("DEPRECATION")
            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                super.onPageStarted(view, url, favicon)
                verification.pageGeneration++
                verification.pageUrl = url
                verification.pageLoadFinished = false
                verification.mainFrameHttpError = false
            }

            @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(view: WebView, url: String): Boolean =
                !isCurrentOrigin(verification, url)

            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest,
            ): Boolean = request.isForMainFrame &&
                !isCurrentOrigin(verification, request.url.toString())

            override fun onPageFinished(view: WebView, url: String) {
                super.onPageFinished(view, url)
                if (isCurrentOrigin(verification, url)) {
                    verification.pageLoadFinished = true
                    inspectPage(verification)
                }
            }

            @Suppress("DEPRECATION")
            override fun onReceivedError(
                view: WebView,
                request: WebResourceRequest,
                error: WebResourceError,
            ) {
                if (isCurrentMainFrame(verification, request)) {
                    finishVerification(verification, verified = false)
                }
            }

            override fun onReceivedHttpError(
                view: WebView,
                request: WebResourceRequest,
                errorResponse: android.webkit.WebResourceResponse,
            ) {
                if (!isCurrentMainFrame(verification, request)) return
                verification.pageGeneration++
                verification.mainFrameHttpError =
                    errorResponse.statusCode !in 200..299
                scheduleInspection(verification)
            }

            override fun onRenderProcessGone(
                view: WebView,
                detail: RenderProcessGoneDetail,
            ): Boolean {
                finishVerification(verification, verified = false)
                return true
            }
        }
        webView.setDownloadListener(
            DownloadListener { url, _, _, mimeType, _ ->
                if (activeVerification === verification &&
                    isCurrentOrigin(verification, url) &&
                    isMediaDownloadMime(url, mimeType) &&
                    hasVerifiedClearance(verification, url)
                ) {
                    finishVerification(verification, verified = true)
                }
            },
        )
        dialog.setContentView(content)
        dialog.window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        dialog.setCanceledOnTouchOutside(true)
        dialog.setOnCancelListener {
            finishVerification(verification, verified = false)
        }
        dialog.setOnDismissListener {
            finishVerification(verification, verified = false)
        }
        activeVerification = verification
        dialog.show()
        val metrics = activity.resources.displayMetrics
        dialog.window?.setLayout(
            minOf((metrics.widthPixels * 0.94f).toInt(), dp(760)),
            (metrics.heightPixels * 0.88f).toInt(),
        )
        scheduleInspection(verification)
        handler.postDelayed(verification.deadline, VERIFICATION_TIMEOUT_MS)
        webView.loadUrl(target.toString())
    }

    private fun removeWaiter(waiter: VerificationWaiter) {
        pendingWaiters.removeAll { it.waiter === waiter }
        val active = activeVerification ?: return
        active.waiters.removeAll { it === waiter || it.isCancelled() }
        if (active.waiters.isEmpty()) {
            finishVerification(active, verified = false)
        }
    }

    private fun inspectPage(verification: Verification) {
        if (activeVerification !== verification) return
        verification.waiters.removeAll(VerificationWaiter::isCancelled)
        if (verification.waiters.isEmpty()) {
            finishVerification(verification, verified = false)
            return
        }
        if (!verification.pageLoadFinished) {
            scheduleInspection(verification)
            return
        }
        val webView = verification.webView
        val inspectedUrl = webView.url
        if (inspectedUrl == null ||
            !isCurrentOrigin(verification, inspectedUrl)
        ) {
            scheduleInspection(verification)
            return
        }
        val inspectedGeneration = verification.pageGeneration
        webView.evaluateJavascript(CHALLENGE_DETECTOR) { challengeResult ->
            if (activeVerification !== verification) return@evaluateJavascript
            if (webView.url != inspectedUrl ||
                verification.pageGeneration != inspectedGeneration
            ) {
                scheduleInspection(verification)
                return@evaluateJavascript
            }
            if (challengeResult == "true") {
                verification.challengeWasObserved = true
                verification.mainFrameHttpError = false
            }
            if (challengeResult == "false" &&
                hasVerifiedClearance(verification, inspectedUrl)
            ) {
                finishVerification(verification, verified = true)
            } else {
                scheduleInspection(verification)
            }
        }
    }

    private fun scheduleInspection(verification: Verification) {
        if (activeVerification !== verification) return
        handler.removeCallbacks(verification.poll)
        handler.postDelayed(verification.poll, INSPECTION_INTERVAL_MS)
    }

    private fun finishVerification(verification: Verification, verified: Boolean) {
        if (activeVerification !== verification) return
        activeVerification = null
        handler.removeCallbacks(verification.poll)
        handler.removeCallbacks(verification.deadline)
        verification.webView.stopLoading()
        verification.dialog.setOnCancelListener(null)
        verification.dialog.setOnDismissListener(null)
        if (verification.dialog.isShowing) verification.dialog.dismiss()
        (verification.webView.parent as? ViewGroup)?.removeView(verification.webView)
        verification.webView.destroy()
        verification.waiters.forEach { it.complete(verified) }
        verification.waiters.clear()
        startNextVerification()
    }

    private fun dp(value: Int): Int =
        (value * activity.resources.displayMetrics.density).toInt()

    private fun roundedBackground(
        color: Int,
        radius: Int,
        strokeColor: Int? = null,
    ): GradientDrawable = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        cornerRadius = radius.toFloat()
        setColor(color)
        if (strokeColor != null) setStroke(dp(1), strokeColor)
    }

    private data class VerificationPalette(
        val surface: Int,
        val primaryText: Int,
        val secondaryText: Int,
        val accent: Int,
        val accentSurface: Int,
        val outline: Int,
    ) {
        companion object {
            fun forActivity(activity: Activity): VerificationPalette {
                val isDark =
                    activity.resources.configuration.uiMode and
                        Configuration.UI_MODE_NIGHT_MASK ==
                        Configuration.UI_MODE_NIGHT_YES
                return if (isDark) {
                    VerificationPalette(
                        surface = Color.rgb(31, 29, 28),
                        primaryText = Color.rgb(246, 242, 239),
                        secondaryText = Color.rgb(191, 182, 177),
                        accent = Color.rgb(228, 157, 137),
                        accentSurface = Color.rgb(61, 42, 37),
                        outline = Color.rgb(73, 65, 61),
                    )
                } else {
                    VerificationPalette(
                        surface = Color.rgb(252, 250, 248),
                        primaryText = Color.rgb(37, 32, 30),
                        secondaryText = Color.rgb(111, 103, 99),
                        accent = Color.rgb(151, 69, 51),
                        accentSurface = Color.rgb(245, 232, 227),
                        outline = Color.rgb(226, 216, 211),
                    )
                }
            }
        }
    }

    private fun startNextVerification() {
        if (activeVerification != null || closed || pendingWaiters.isEmpty()) return
        while (pendingWaiters.isNotEmpty()) {
            val first = pendingWaiters.removeAt(0)
            val sameOrigin = mutableListOf(first.waiter)
            val matching = pendingWaiters.iterator()
            while (matching.hasNext()) {
                val pending = matching.next()
                if (pending.target.originKey() == first.target.originKey()) {
                    sameOrigin.add(pending.waiter)
                    matching.remove()
                }
            }
            sameOrigin.removeAll(VerificationWaiter::isCancelled)
            if (sameOrigin.isEmpty()) continue
            if (activity.isFinishing || activity.isDestroyed) {
                sameOrigin.forEach { it.complete(false) }
                continue
            }
            if (!canShowMediaVerification()) {
                pendingWaiters.addAll(
                    sameOrigin.map { waiter -> PendingWaiter(first.target, waiter) },
                )
                return
            }
            showVerification(first.target, sameOrigin)
            return
        }
    }

    private fun isCurrentMainFrame(
        verification: Verification,
        request: WebResourceRequest,
    ): Boolean {
        if (!request.isForMainFrame) return false
        val currentUrl = verification.pageUrl ?: verification.webView.url
        return request.url.toString() == currentUrl &&
            isCurrentOrigin(verification, request.url.toString())
    }

    private fun isCurrentOrigin(verification: Verification, url: String): Boolean =
        JapaneseAsmrWebViewCookiePolicy.isAllowedOrigin(url) &&
            url.toHttpUrlOrNull()?.originKey() == verification.origin

    private fun clearanceCookie(url: String): String? = try {
        cookieManager.flush()
        cookieManager.getCookie(url)
            ?.split(';')
            ?.map(String::trim)
            ?.firstOrNull(JapaneseAsmrWebViewCookiePolicy::hasClearanceCookie)
    } catch (_: Exception) {
        null
    }

    private fun hasVerifiedClearance(verification: Verification, url: String): Boolean {
        val clearance = clearanceCookie(url) ?: return false
        if (clearance != verification.clearanceCookieAtStart) return true
        return verification.challengeWasObserved && !verification.mainFrameHttpError
    }

    private fun runOnUiThread(action: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            action()
        } else {
            handler.post(action)
        }
    }

    private fun isMediaDownloadMime(url: String, rawMimeType: String?): Boolean {
        val mimeType = rawMimeType.orEmpty().substringBefore(';').trim().lowercase()
        if (mimeType.startsWith("audio/") || mimeType.startsWith("video/")) return true
        if (mimeType in setOf(
                "application/octet-stream",
                "application/x-mpegurl",
                "application/vnd.apple.mpegurl",
            )
        ) {
            return true
        }
        val path = url.toHttpUrlOrNull()?.encodedPath.orEmpty().lowercase()
        return path.endsWith(".m3u8") && mimeType == "text/plain"
    }

    private interface VerificationWaiter {
        fun isCancelled(): Boolean
        fun complete(verified: Boolean)
    }

    private class PageWaiter(
        val target: HttpUrl,
        private val result: MethodChannel.Result,
        private val handler: Handler,
    ) : VerificationWaiter {
        private val completed = AtomicBoolean(false)
        private var timeout: Runnable? = null

        fun startTimeout(timeoutMs: Long, onTimeout: () -> Unit) {
            val pendingTimeout = Runnable {
                onTimeout()
                complete(false)
            }
            timeout = pendingTimeout
            handler.postDelayed(pendingTimeout, timeoutMs)
        }

        override fun isCancelled(): Boolean = completed.get()

        override fun complete(verified: Boolean) {
            if (!completed.compareAndSet(false, true)) return
            timeout?.let(handler::removeCallbacks)
            result.success(verified)
        }
    }

    private class MediaWaiter(
        val target: HttpUrl,
        private val cancellationRequested: () -> Boolean,
    ) : VerificationWaiter {
        val completed = CountDownLatch(1)
        @Volatile var verified = false
            private set

        override fun isCancelled(): Boolean = cancellationRequested()

        override fun complete(verified: Boolean) {
            this.verified = verified
            completed.countDown()
        }

        fun cancel() {
            complete(false)
        }
    }

    private class PendingWaiter(
        val target: HttpUrl,
        val waiter: VerificationWaiter,
    )

    private class Verification(
        val dialog: Dialog,
        val webView: WebView,
        val origin: String,
        val waiters: MutableList<VerificationWaiter>,
        val clearanceCookieAtStart: String?,
    ) {
        lateinit var poll: Runnable
        lateinit var deadline: Runnable
        var pageGeneration = 0L
        var pageUrl: String? = null
        var challengeWasObserved = false
        var pageLoadFinished = false
        var mainFrameHttpError = false
    }

    private fun HttpUrl.originKey(): String = "$scheme://$host:$port"

    private companion object {
        const val INSPECTION_INTERVAL_MS = 750L
        const val CANCELLATION_POLL_INTERVAL_MS = 100L
        const val VERIFICATION_TIMEOUT_MS = 120_000L
        const val CHALLENGE_DETECTOR = """
            (function() {
              if (document.readyState !== "complete") return null;
              var title = (document.title || "").trim().toLowerCase();
              var body = ((document.body && document.body.innerText) || "")
                .slice(0, 4000).toLowerCase();
              var marker = document.querySelector(
                "#challenge-form, #challenge-running, [id^='cf-chl-']"
              );
              return !!marker || title.indexOf("just a moment") === 0 ||
                /checking your browser|performing security verification|verify you are human/.test(body);
            })()
        """
    }
}
