package com.asmrclient.asmr_client

import android.app.Activity
import android.net.Uri
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.DownloadListener
import android.webkit.WebResourceRequest
import android.webkit.WebView
import io.flutter.plugin.common.MethodChannel
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowDialog
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

@RunWith(RobolectricTestRunner::class)
class JapaneseAsmrMediaVerificationBridgeTest {
    @Test
    fun mediaChallengeWaitingForHostReturnsAfterVerificationTimeout() {
        var canShow = false
        Robolectric.buildActivity(Activity::class.java).setup().use { controller ->
            JapaneseAsmrVerificationBridge(
                controller.get(),
                canShowMediaVerification = { canShow },
            ).use { bridge ->
                val executor = Executors.newSingleThreadExecutor()
                try {
                    val result = executor.submit<Boolean> {
                        bridge.awaitMediaChallenge(MEDIA_URL.toHttpUrl(), { false })
                    }
                    Thread.sleep(50)
                    shadowOf(Looper.getMainLooper()).idle()

                    assertFalse(result.isDone)

                    shadowOf(Looper.getMainLooper()).idleFor(
                        java.time.Duration.ofMinutes(3),
                    )

                    assertFalse(result.get(2, TimeUnit.SECONDS))
                    assertTrue(ShadowDialog.getLatestDialog() == null)
                } finally {
                    executor.shutdownNow()
                }
            }
        }
    }

    @Test
    fun verificationWindowDoesNotNavigateToAnotherAllowedOrigin() =
        withBridge { bridge ->
            bridge.verifyChallenge(PAGE_URL, PageResult())
            val webView = findWebView(checkNotNull(ShadowDialog.getLatestDialog().window).decorView)

            assertFalse(webView.webViewClient.shouldOverrideUrlLoading(webView, mainFrame(PAGE_URL)))
            assertTrue(webView.webViewClient.shouldOverrideUrlLoading(webView, mainFrame(MEDIA_URL)))
        }

    @Test
    fun cancellingMediaRequestDismissesItsVerificationWindow() = withBridge { bridge ->
        val cancelled = AtomicBoolean(false)
        val executor = Executors.newSingleThreadExecutor()
        try {
            val result = executor.submit<Boolean> {
                bridge.awaitMediaChallenge(MEDIA_URL.toHttpUrl(), cancelled::get)
            }
            val dialog = awaitDialog()
            val webView = findWebView(checkNotNull(dialog.window).decorView)

            cancelled.set(true)
            assertFalse(result.get(2, TimeUnit.SECONDS))
            shadowOf(Looper.getMainLooper()).idle()

            assertFalse(dialog.isShowing)
            assertTrue(shadowOf(webView).wasDestroyCalled())
        } finally {
            executor.shutdownNow()
        }
    }

    @Test
    fun mediaChallengeWaitsForTheHostToReturnBeforeShowingVerification() {
        var canShow = false
        Robolectric.buildActivity(Activity::class.java).setup().use { controller ->
            JapaneseAsmrVerificationBridge(
                controller.get(),
                canShowMediaVerification = { canShow },
            ).use { bridge ->
                val executor = Executors.newSingleThreadExecutor()
                try {
                    val result = executor.submit<Boolean> {
                        bridge.awaitMediaChallenge(MEDIA_URL.toHttpUrl(), { false })
                    }
                    Thread.sleep(50)
                    shadowOf(Looper.getMainLooper()).idle()

                    assertFalse(result.isDone)
                    assertTrue(ShadowDialog.getLatestDialog() == null)

                    canShow = true
                    bridge.onHostStarted()
                    val dialog = awaitDialog()
                    val webView = findWebView(checkNotNull(dialog.window).decorView)
                    CookieManager.getInstance().setCookie(MEDIA_URL, "cf_clearance=fresh")
                    webView.webViewClient.onPageStarted(webView, MEDIA_URL, null)
                    webView.webViewClient.onPageFinished(webView, MEDIA_URL)
                    shadowOf(webView).lastEvaluatedJavascriptCallback.onReceiveValue("false")

                    assertTrue(result.get(2, TimeUnit.SECONDS))
                    assertFalse(dialog.isShowing)
                } finally {
                    executor.shutdownNow()
                }
            }
        }
    }

    @Test
    fun pageChallengeWaitsForTheHostToReturnBeforeShowingVerification() {
        var canShow = false
        Robolectric.buildActivity(Activity::class.java).setup().use { controller ->
            JapaneseAsmrVerificationBridge(
                controller.get(),
                canShowMediaVerification = { canShow },
            ).use { bridge ->
                bridge.verifyChallenge(PAGE_URL, PageResult())
                shadowOf(Looper.getMainLooper()).idle()

                assertTrue(ShadowDialog.getLatestDialog() == null)

                canShow = true
                bridge.onHostStarted()
                assertTrue(awaitDialog().isShowing)
            }
        }
    }

    @Test
    fun differentOriginMediaVerificationWaitsUntilCurrentDialogFinishes() =
        withBridge { bridge ->
            val pageResult = PageResult()
            bridge.verifyChallenge(PAGE_URL, pageResult)
            val pageDialog = checkNotNull(ShadowDialog.getLatestDialog())
            val pageWebView = findWebView(checkNotNull(pageDialog.window).decorView)
            val executor = Executors.newSingleThreadExecutor()
            try {
                val mediaResult = executor.submit<Boolean> {
                    bridge.awaitMediaChallenge(MEDIA_URL.toHttpUrl(), { false })
                }
                Thread.sleep(50)
                shadowOf(Looper.getMainLooper()).idle()

                assertSame(pageDialog, ShadowDialog.getLatestDialog())
                assertTrue(pageDialog.isShowing)
                assertFalse(mediaResult.isDone)

                CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=page")
                pageWebView.webViewClient.onPageStarted(pageWebView, PAGE_URL, null)
                pageWebView.webViewClient.onPageFinished(pageWebView, PAGE_URL)
                shadowOf(pageWebView).lastEvaluatedJavascriptCallback.onReceiveValue("false")

                val mediaDialog = awaitDialogAfter(pageDialog)
                assertFalse(pageDialog.isShowing)
                assertTrue(mediaDialog.isShowing)
                assertFalse(mediaResult.isDone)

                CookieManager.getInstance().setCookie(MEDIA_URL, "cf_clearance=media")
                val mediaWebView = findWebView(checkNotNull(mediaDialog.window).decorView)
                mediaWebView.webViewClient.onPageStarted(mediaWebView, MEDIA_URL, null)
                mediaWebView.webViewClient.onPageFinished(mediaWebView, MEDIA_URL)
                shadowOf(mediaWebView).lastEvaluatedJavascriptCallback.onReceiveValue("false")

                assertTrue(mediaResult.get(2, TimeUnit.SECONDS))
                assertFalse(mediaDialog.isShowing)
            } finally {
                executor.shutdownNow()
            }
        }

    @Test
    fun mediaDownloadCallbackCompletesOnlyForCurrentOriginAfterClearance() =
        withBridge { bridge ->
            val executor = Executors.newSingleThreadExecutor()
            try {
                val result = executor.submit<Boolean> {
                    bridge.awaitMediaChallenge(MEDIA_URL.toHttpUrl(), { false })
                }
                val dialog = awaitDialog()
                val webView = findWebView(checkNotNull(dialog.window).decorView)
                val downloadListener = checkNotNull(webView.getDownloadListenerForTest())

                CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=page")
                CookieManager.getInstance().setCookie(MEDIA_URL, "cf_clearance=media")
                downloadListener.onDownloadStart(
                    PAGE_URL,
                    "agent",
                    "fixture/stream.m3u8",
                    "application/vnd.apple.mpegurl",
                    0,
                )
                assertFalse(result.isDone)
                assertTrue(dialog.isShowing)

                downloadListener.onDownloadStart(
                    MEDIA_URL,
                    "agent",
                    "fixture/stream.m3u8",
                    "application/vnd.apple.mpegurl",
                    0,
                )

                assertTrue(result.get(2, TimeUnit.SECONDS))
                assertFalse(dialog.isShowing)
            } finally {
                executor.shutdownNow()
            }
        }

    @Test
    fun mediaDownloadCallbackRequiresFreshClearanceOrAnObservedChallenge() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(MEDIA_URL, "cf_clearance=stale")
            val executor = Executors.newSingleThreadExecutor()
            try {
                val result = executor.submit<Boolean> {
                    bridge.awaitMediaChallenge(MEDIA_URL.toHttpUrl(), { false })
                }
                val dialog = awaitDialog()
                val webView = findWebView(checkNotNull(dialog.window).decorView)
                val downloadListener = checkNotNull(webView.getDownloadListenerForTest())

                downloadListener.onDownloadStart(
                    MEDIA_URL,
                    "agent",
                    "fixture/stream.m3u8",
                    "application/vnd.apple.mpegurl",
                    0,
                )
                assertFalse(result.isDone)
                assertTrue(dialog.isShowing)

                CookieManager.getInstance().setCookie(MEDIA_URL, "cf_clearance=fresh")
                downloadListener.onDownloadStart(
                    MEDIA_URL,
                    "agent",
                    "fixture/stream.m3u8",
                    "application/vnd.apple.mpegurl",
                    0,
                )

                assertTrue(result.get(2, TimeUnit.SECONDS))
                assertFalse(dialog.isShowing)
            } finally {
                executor.shutdownNow()
            }
        }

    private fun withBridge(run: (JapaneseAsmrVerificationBridge) -> Unit) {
        Robolectric.buildActivity(Activity::class.java).setup().use { controller ->
            JapaneseAsmrVerificationBridge(controller.get()).use(run)
        }
    }

    private fun findWebView(view: View): WebView =
        checkNotNull(walk(view).filterIsInstance<WebView>().firstOrNull())

    private fun WebView.getDownloadListenerForTest(): DownloadListener? =
        shadowOf(this).downloadListener

    private fun awaitDialog(): android.app.Dialog {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            ShadowDialog.getLatestDialog()?.let { return it }
            Thread.sleep(10)
        }
        throw AssertionError("Verification dialog was not shown")
    }

    private fun awaitDialogAfter(previous: android.app.Dialog): android.app.Dialog {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            ShadowDialog.getLatestDialog()
                ?.takeIf { it !== previous }
                ?.let { return it }
            Thread.sleep(10)
        }
        throw AssertionError("Next verification dialog was not shown")
    }

    private fun walk(view: View): Sequence<View> = sequence {
        yield(view)
        if (view is ViewGroup) {
            for (child in 0 until view.childCount) yieldAll(walk(view.getChildAt(child)))
        }
    }

    private fun mainFrame(url: String): WebResourceRequest = object : WebResourceRequest {
        override fun getUrl(): Uri = Uri.parse(url)
        override fun isForMainFrame(): Boolean = true
        override fun isRedirect(): Boolean = false
        override fun hasGesture(): Boolean = false
        override fun getMethod(): String = "GET"
        override fun getRequestHeaders(): Map<String, String> = emptyMap()
    }

    private class PageResult : MethodChannel.Result {
        override fun success(result: Any?) = Unit

        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            throw AssertionError("$errorCode: $errorMessage")
        }

        override fun notImplemented() {
            throw AssertionError("Unexpected MethodChannel.notImplemented")
        }
    }

    private companion object {
        const val PAGE_URL = "https://japaneseasmr.com/"
        const val MEDIA_URL = "https://v.weeab0o.xyz/fixture/stream.m3u8"
    }
}
