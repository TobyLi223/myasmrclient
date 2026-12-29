package com.asmrclient.asmr_client

import android.app.Activity
import android.app.Dialog
import android.net.Uri
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.SyntheticWebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.widget.TextView
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowDialog
import java.io.ByteArrayInputStream
import java.time.Duration

@RunWith(RobolectricTestRunner::class)
class JapaneseAsmrVerificationBridgeTest {
    @Test
    fun verificationDialogExplainsAutomaticReturnAndUsesAComfortableViewport() =
        withBridge { bridge ->
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val decorView = checkNotNull(dialog.window).decorView

            assertTrue(findTextView(decorView, "完成安全验证") != null)
            assertTrue(
                findTextView(
                    decorView,
                    "请在下方网页完成验证，验证成功后会自动返回应用。",
                ) != null,
            )
            val headline = checkNotNull(findTextView(decorView, "完成安全验证"))
            val guidance = checkNotNull(
                findTextView(
                    decorView,
                    "请在下方网页完成验证，验证成功后会自动返回应用。",
                ),
            )
            assertTrue(headline.textSize > guidance.textSize)
            assertTrue(findTextView(decorView, "japaneseasmr.com") != null)
            assertTrue(findTextView(decorView, "取消") != null)
            assertTrue(webView.settings.javaScriptEnabled)
            assertTrue(webView.settings.domStorageEnabled)
            val contentBackground = webView.parent.let { parent ->
                (parent as? ViewGroup)?.background as? android.graphics.drawable.GradientDrawable
            }
            assertTrue(contentBackground != null)
            assertTrue(checkNotNull(contentBackground).cornerRadius > 0f)

            val screenWidth = decorView.resources.displayMetrics.widthPixels
            val dialogWidth = checkNotNull(dialog.window).attributes.width
            assertTrue(dialogWidth > screenWidth * 0.85f)
            assertTrue(dialogWidth < screenWidth)
        }

    @Test
    fun inconclusiveInspectionKeepsDialogOpenUntilConfirmed() = withBridge { bridge ->
        val result = RecordingResult()
        val (dialog, webView) = open(bridge, result)
        val shadow = shadowOf(webView)
        CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=synthetic")

        finishPageLoad(webView)
        shadow.lastEvaluatedJavascriptCallback.onReceiveValue("null")

        assertTrue(dialog.isShowing)
        assertTrue(result.outcomes.isEmpty())

        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
        shadow.lastEvaluatedJavascriptCallback.onReceiveValue("true")

        assertTrue(dialog.isShowing)
        assertTrue(result.outcomes.isEmpty())

        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
        shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")

        assertFalse(dialog.isShowing)
        assertTrue(shadow.wasDestroyCalled())
        assertEquals(listOf(true), result.outcomes)
    }

    @Test
    fun existingClearanceDoesNotFinishVerificationWhileTheMainFrameIsLoading() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=stale")
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val shadow = shadowOf(webView)

            webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
            shadow.lastEvaluatedJavascriptCallback?.onReceiveValue("false")

            assertTrue(dialog.isShowing)
            assertTrue(result.outcomes.isEmpty())

            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=fresh")
            webView.webViewClient.onPageFinished(webView, PAGE_URL)
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")
            assertFalse(dialog.isShowing)
            assertEquals(listOf(true), result.outcomes)
        }

    @Test
    fun existingClearanceDoesNotFinishWhenTheLoadedPageNeverShowedAChallenge() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=stale")
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val shadow = shadowOf(webView)

            finishPageLoad(webView)
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")

            assertTrue(dialog.isShowing)
            assertTrue(result.outcomes.isEmpty())
        }

    @Test
    fun sameDocumentHttpChallengeCanCompleteWithoutANewNavigation() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=stale")
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val shadow = shadowOf(webView)

            webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
            webView.webViewClient.onReceivedHttpError(
                webView,
                mainFrameRequest(PAGE_URL),
                WebResourceResponse(
                    "text/html",
                    "utf-8",
                    403,
                    "Forbidden",
                    mapOf("cf-mitigated" to "challenge"),
                    ByteArrayInputStream(byteArrayOf()),
                ),
            )
            webView.webViewClient.onPageFinished(webView, PAGE_URL)
            checkNotNull(shadow.lastEvaluatedJavascriptCallback).onReceiveValue("true")

            assertTrue(dialog.isShowing)
            assertTrue(result.outcomes.isEmpty())

            webView.webViewClient.onPageFinished(webView, PAGE_URL)
            checkNotNull(shadow.lastEvaluatedJavascriptCallback).onReceiveValue("false")

            assertFalse(dialog.isShowing)
            assertEquals(listOf(true), result.outcomes)
        }

    @Test
    fun resultFromAnEarlierLoadOfTheSameUrlCannotDismissDialog() = withBridge { bridge ->
        val result = RecordingResult()
        val (dialog, webView) = open(bridge, result)
        val shadow = shadowOf(webView)
        CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=synthetic")

        finishPageLoad(webView)
        val previousDocument = shadow.lastEvaluatedJavascriptCallback
        webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
        previousDocument.onReceiveValue("false")

        assertTrue(dialog.isShowing)
        assertTrue(result.outcomes.isEmpty())

        webView.webViewClient.onPageFinished(webView, PAGE_URL)
        shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")
        assertFalse(dialog.isShowing)
        assertEquals(listOf(true), result.outcomes)
    }

    @Test
    fun mainFrameHttpErrorCannotConfirmVerificationWithAnExistingCookie() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=stale")
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val shadow = shadowOf(webView)

            finishPageLoad(webView)
            val inspection = shadow.lastEvaluatedJavascriptCallback
            webView.webViewClient.onReceivedHttpError(
                webView,
                mainFrameRequest(PAGE_URL),
                WebResourceResponse(
                    "text/html",
                    "utf-8",
                    403,
                    "Forbidden",
                    emptyMap(),
                    ByteArrayInputStream(byteArrayOf()),
                ),
            )
            inspection.onReceiveValue("false")

            assertTrue(dialog.isShowing)
            assertTrue(result.outcomes.isEmpty())

            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=fresh")
            finishPageLoad(webView)
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")
            assertFalse(dialog.isShowing)
            assertEquals(listOf(true), result.outcomes)
        }

    @Test
    fun nonChallengeHttpErrorAfterChallengeDoesNotConfirmWithStaleClearance() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=stale")
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val shadow = shadowOf(webView)

            finishPageLoad(webView)
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("true")

            webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
            webView.webViewClient.onReceivedHttpError(
                webView,
                mainFrameRequest(PAGE_URL),
                WebResourceResponse(
                    "text/html",
                    "utf-8",
                    403,
                    "Forbidden",
                    emptyMap(),
                    ByteArrayInputStream(byteArrayOf()),
                ),
            )
            webView.webViewClient.onPageFinished(webView, PAGE_URL)
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")

            assertTrue(dialog.isShowing)
            assertTrue(result.outcomes.isEmpty())
        }

    @Test
    fun nonChallengeHttpErrorCanConfirmWhenClearanceChangesAfterChallenge() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=stale")
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val shadow = shadowOf(webView)

            finishPageLoad(webView)
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("true")

            webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
            webView.webViewClient.onReceivedHttpError(
                webView,
                mainFrameRequest(PAGE_URL),
                WebResourceResponse(
                    "text/html",
                    "utf-8",
                    403,
                    "Forbidden",
                    emptyMap(),
                    ByteArrayInputStream(byteArrayOf()),
                ),
            )
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=fresh")
            webView.webViewClient.onPageFinished(webView, PAGE_URL)
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")

            assertFalse(dialog.isShowing)
            assertEquals(listOf(true), result.outcomes)
        }

    @Test
    fun challengeResponseInvalidatesAnOldInspectionAndAllowsANewOne() =
        withBridge { bridge ->
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=stale")
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)
            val shadow = shadowOf(webView)

            finishPageLoad(webView)
            val oldInspection = shadow.lastEvaluatedJavascriptCallback
            webView.webViewClient.onReceivedHttpError(
                webView,
                mainFrameRequest(PAGE_URL),
                WebResourceResponse(
                    "text/html",
                    "utf-8",
                    403,
                    "Forbidden",
                    mapOf("cf-mitigated" to "challenge"),
                    ByteArrayInputStream(byteArrayOf()),
                ),
            )
            oldInspection.onReceiveValue("false")
            webView.webViewClient.onPageFinished(webView, PAGE_URL)

            assertTrue(dialog.isShowing)
            assertTrue(result.outcomes.isEmpty())

            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")
            assertTrue(dialog.isShowing)
            assertTrue(result.outcomes.isEmpty())

            webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
            CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=fresh")
            webView.webViewClient.onPageFinished(webView, PAGE_URL)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
            shadow.lastEvaluatedJavascriptCallback.onReceiveValue("false")

            assertFalse(dialog.isShowing)
            assertTrue(shadow.wasDestroyCalled())
            assertEquals(listOf(true), result.outcomes)
        }

    @Test
    fun lateMainFrameLoadErrorFromAnEarlierUrlDoesNotCloseNewPage() = withBridge { bridge ->
        val result = RecordingResult()
        val (dialog, webView) = open(bridge, result)
        val nextUrl = "https://japaneseasmr.com/tags/"
        webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
        webView.loadUrl(nextUrl)
        webView.webViewClient.onPageStarted(webView, nextUrl, null)

        webView.webViewClient.onReceivedError(
            webView,
            mainFrameRequest(PAGE_URL),
            SyntheticWebResourceError(),
        )

        assertTrue(dialog.isShowing)
        assertTrue(result.outcomes.isEmpty())

        CookieManager.getInstance().setCookie(nextUrl, "cf_clearance=synthetic")
        webView.webViewClient.onPageFinished(webView, nextUrl)
        shadowOf(webView).lastEvaluatedJavascriptCallback.onReceiveValue("false")
        assertFalse(dialog.isShowing)
        assertEquals(listOf(true), result.outcomes)
    }


    @Test
    fun lateMainFrameHttpErrorFromAnEarlierUrlDoesNotBlockNewPage() = withBridge { bridge ->
        val result = RecordingResult()
        val (dialog, webView) = open(bridge, result)
        val nextUrl = "https://japaneseasmr.com/tags/"
        webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
        webView.loadUrl(nextUrl)
        webView.webViewClient.onPageStarted(webView, nextUrl, null)

        webView.webViewClient.onReceivedHttpError(
            webView,
            mainFrameRequest(PAGE_URL),
            WebResourceResponse(
                "text/html",
                "utf-8",
                404,
                "Not Found",
                emptyMap(),
                ByteArrayInputStream(byteArrayOf()),
            ),
        )

        CookieManager.getInstance().setCookie(nextUrl, "cf_clearance=synthetic")
        webView.webViewClient.onPageFinished(webView, nextUrl)
        shadowOf(webView).lastEvaluatedJavascriptCallback.onReceiveValue("false")
        assertFalse(dialog.isShowing)
        assertEquals(listOf(true), result.outcomes)
    }

    @Test
    fun concurrentSiteRequestsWaitForTheSameDialog() = withBridge { bridge ->
        val first = RecordingResult()
        val second = RecordingResult()
        val (dialog, webView) = open(bridge, first)

        bridge.verifyChallenge("https://japaneseasmr.com/tags/", second)

        assertSame(dialog, ShadowDialog.getLatestDialog())
        assertTrue(second.outcomes.isEmpty())

        CookieManager.getInstance().setCookie(PAGE_URL, "cf_clearance=synthetic")
        finishPageLoad(webView)
        shadowOf(webView).lastEvaluatedJavascriptCallback.onReceiveValue("false")

        assertFalse(dialog.isShowing)
        assertEquals(listOf(true), first.outcomes)
        assertEquals(listOf(true), second.outcomes)
    }

    @Test
    fun verificationWithoutAnyPageCallbackEndsRatherThanBlockingTheRequest() =
        withBridge { bridge ->
            val result = RecordingResult()
            val (dialog, webView) = open(bridge, result)

            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMinutes(5))

            assertFalse(dialog.isShowing)
            assertTrue(shadowOf(webView).wasDestroyCalled())
            assertEquals(listOf(false), result.outcomes)
        }

    @Test
    fun queuedPageVerificationExpiresBeforeTheHostReturnsToForeground() {
        Robolectric.buildActivity(Activity::class.java).setup().use { activity ->
            var canShowVerification = false
            val bridge = JapaneseAsmrVerificationBridge(
                activity.get(),
                canShowMediaVerification = { canShowVerification },
                pageWaitTimeoutMs = 1_000L,
            )
            bridge.use {
                val result = RecordingResult()
                bridge.verifyChallenge(PAGE_URL, result)
                shadowOf(Looper.getMainLooper()).idle()

                assertTrue(result.outcomes.isEmpty())

                shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(2))
                assertEquals(listOf(false), result.outcomes)

                canShowVerification = true
                bridge.onHostStarted()
                shadowOf(Looper.getMainLooper()).idle()
                assertEquals(listOf(false), result.outcomes)
                assertTrue(ShadowDialog.getLatestDialog() == null)
            }
        }
    }

    private fun withBridge(run: (JapaneseAsmrVerificationBridge) -> Unit) {
        Robolectric.buildActivity(Activity::class.java).setup().use { activity ->
            val bridge = JapaneseAsmrVerificationBridge(activity.get())
            bridge.use(run)
        }
    }

    private fun open(
        bridge: JapaneseAsmrVerificationBridge,
        result: RecordingResult,
    ): Pair<Dialog, WebView> {
        bridge.verifyChallenge(PAGE_URL, result)
        val dialog = checkNotNull(ShadowDialog.getLatestDialog())
        assertTrue(dialog.isShowing)
        return dialog to checkNotNull(findWebView(checkNotNull(dialog.window).decorView))
    }

    private fun finishPageLoad(webView: WebView) {
        webView.webViewClient.onPageStarted(webView, PAGE_URL, null)
        webView.webViewClient.onPageFinished(webView, PAGE_URL)
    }

    private fun mainFrameRequest(url: String): WebResourceRequest = object : WebResourceRequest {
        override fun getUrl(): Uri = Uri.parse(url)
        override fun isForMainFrame(): Boolean = true
        override fun isRedirect(): Boolean = false
        override fun hasGesture(): Boolean = false
        override fun getMethod(): String = "GET"
        override fun getRequestHeaders(): Map<String, String> = emptyMap()
    }

    private fun findWebView(view: View): WebView? {
        if (view is WebView) return view
        if (view is ViewGroup) {
            for (index in 0 until view.childCount) {
                findWebView(view.getChildAt(index))?.let { return it }
            }
        }
        return null
    }

    private fun findTextView(view: View, text: String): TextView? {
        if (view is TextView && view.text.toString() == text) return view
        if (view is ViewGroup) {
            for (index in 0 until view.childCount) {
                findTextView(view.getChildAt(index), text)?.let { return it }
            }
        }
        return null
    }

    private class RecordingResult : MethodChannel.Result {
        val outcomes = mutableListOf<Boolean>()

        override fun success(result: Any?) {
            outcomes.add(result as Boolean)
        }

        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            throw AssertionError("$errorCode: $errorMessage")
        }

        override fun notImplemented() {
            throw AssertionError("Unexpected notImplemented callback")
        }
    }

    private companion object {
        const val PAGE_URL = "https://japaneseasmr.com/"
    }
}
