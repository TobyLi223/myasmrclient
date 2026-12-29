package com.asmrclient.mediahttp

import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.IOException
import java.util.concurrent.TimeUnit

object MediaHttpClient {
    @Volatile
    private var webViewCookieHeaderProvider: (String) -> String? = { null }
    @Volatile
    private var webViewUserAgentProvider: (String) -> String? = { null }
    @Volatile
    private var japaneseAsmrMediaChallengeVerifier:
        ((HttpUrl, () -> Boolean) -> Boolean)? = null

    private val client: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .cookieJar(CookieJar.NO_COOKIES)
            .addInterceptor(InitialCookieScopeInterceptor())
            .addNetworkInterceptor(
                WebViewCookieInterceptor(
                    cookieHeaderForUrl = { url -> webViewCookieHeaderProvider(url) },
                    userAgentForUrl = { url -> webViewUserAgentProvider(url) },
                ),
            )
            .connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(30, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }
    private val nonInteractiveJapaneseAsmrMediaClient: OkHttpClient by lazy {
        forJapaneseAsmrMedia(client, allowInteractiveVerification = false)
    }
    private val interactiveJapaneseAsmrMediaClient: OkHttpClient by lazy {
        forJapaneseAsmrMedia(client, allowInteractiveVerification = true)
    }

    @JvmStatic
    fun get(): OkHttpClient = client

    @JvmStatic
    fun forJapaneseAsmrMedia(allowInteractiveVerification: Boolean): OkHttpClient =
        if (allowInteractiveVerification) {
            interactiveJapaneseAsmrMediaClient
        } else {
            nonInteractiveJapaneseAsmrMediaClient
        }

    internal fun forJapaneseAsmrMedia(
        baseClient: OkHttpClient,
        allowInteractiveVerification: Boolean,
    ): OkHttpClient = baseClient.newBuilder()
        .addInterceptor(
            JapaneseAsmrMediaChallengeInterceptor(
                verifier = { target, isCancelled ->
                    japaneseAsmrMediaChallengeVerifier
                        ?.invoke(target, isCancelled) == true
                },
                allowInteractiveVerification = allowInteractiveVerification,
            ),
        )
        .build()

    @JvmStatic
    fun setJapaneseAsmrMediaChallengeVerifier(
        verifier: ((HttpUrl, () -> Boolean) -> Boolean)?,
    ) {
        japaneseAsmrMediaChallengeVerifier = verifier
    }

    @JvmStatic
    fun setWebViewCookieHeaderProvider(provider: ((String) -> String?)?) {
        webViewCookieHeaderProvider = provider ?: { null }
    }

    @JvmStatic
    fun setWebViewUserAgentProvider(provider: ((String) -> String?)?) {
        webViewUserAgentProvider = provider ?: { null }
    }
}

internal class InitialCookieScopeInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val cookieScope = request.tag(CookieScopeTag::class.java)
        if (cookieScope != null) {
            return chain.proceed(request)
        }

        val source = if (request.header("Cookie") == null) {
            CookieSource.WEB_VIEW
        } else {
            CookieSource.EXPLICIT
        }
        return chain.proceed(
            request.newBuilder()
                .tag(
                    CookieScopeTag::class.java,
                    CookieScopeTag(request.url.originKey(), source),
                )
                .build(),
        )
    }
}

class WebViewCookieInterceptor(
    private val cookieHeaderForUrl: (String) -> String?,
    private val userAgentForUrl: (String) -> String?,
    private val isAllowedOrigin: (String) -> Boolean =
        JapaneseAsmrWebViewCookiePolicy::isAllowedOrigin,
) : Interceptor {
    constructor(cookieHeaderForUrl: (String) -> String?) : this(
        cookieHeaderForUrl,
        { null },
        JapaneseAsmrWebViewCookiePolicy::isAllowedOrigin,
    )

    override fun intercept(chain: Interceptor.Chain): Response =
        chain.proceed(requestWithWebViewCookies(chain.request()))

    internal fun requestWithWebViewCookies(request: Request): Request {
        val requestWithUserAgent = requestWithWebViewUserAgent(request)
        val currentOrigin = requestWithUserAgent.url.originKey()
        val cookieScope = requestWithUserAgent.tag(CookieScopeTag::class.java) ?: CookieScopeTag(
            currentOrigin,
            if (requestWithUserAgent.header("Cookie") == null) {
                CookieSource.WEB_VIEW
            } else {
                CookieSource.EXPLICIT
            },
        )
        val scopedRequest = if (requestWithUserAgent.tag(CookieScopeTag::class.java) == null) {
            requestWithUserAgent.newBuilder()
                .tag(CookieScopeTag::class.java, cookieScope)
                .build()
        } else {
            requestWithUserAgent
        }
        if (cookieScope.source == CookieSource.EXPLICIT) {
            if (cookieScope.cookiePresent && cookieScope.origin == currentOrigin) {
                return scopedRequest.withCurrentUrlWebViewCookies()
            }
            val requestWithoutExplicitCookie = scopedRequest.newBuilder()
                .removeHeader("Cookie")
                .apply {
                    if (cookieScope.cookiePresent) {
                        tag(
                            CookieScopeTag::class.java,
                            cookieScope.copy(cookiePresent = false),
                        )
                    }
                }
                .build()
            return requestWithCurrentOriginWebViewCookie(requestWithoutExplicitCookie)
        }
        val requestWithoutOldWebViewCookies = scopedRequest.newBuilder()
            .removeHeader("Cookie")
            .build()
        return requestWithCurrentOriginWebViewCookie(requestWithoutOldWebViewCookies)
    }

    private fun requestWithCurrentOriginWebViewCookie(request: Request): Request {
        if (!isAllowedOrigin(request.url.toString())) return request
        return request.withCurrentUrlWebViewCookies()
    }

    private fun Request.withCurrentUrlWebViewCookies(): Request {
        if (!isAllowedOrigin(url.toString())) return this
        val webViewCookies = cookieHeaderForUrl(url.toString())
            ?.toCookieEntries()
            .orEmpty()
        if (webViewCookies.isEmpty()) return this

        val webViewCookiesByName = webViewCookies.groupBy { it.first }
        val replacedCookieNames = mutableSetOf<String>()
        val cookies = mutableListOf<String>()
        for (cookie in headers.values("Cookie")
            .flatMap { it.split(';') }
            .mapNotNull(String::toCookieEntry)
        ) {
            val replacement = webViewCookiesByName[cookie.first]
            if (replacement == null) {
                cookies += cookie.second
            } else if (replacedCookieNames.add(cookie.first)) {
                cookies += replacement.map { it.second }
            }
        }
        cookies += webViewCookies
            .filter { (name, _) -> name !in replacedCookieNames }
            .map { it.second }
        return newBuilder()
            .removeHeader("Cookie")
            .header("Cookie", cookies.joinToString("; "))
            .build()
    }

    private fun requestWithWebViewUserAgent(request: Request): Request {
        val existingScope = request.tag(UserAgentScopeTag::class.java)
        val originalUserAgent = if (existingScope == null) {
            request.header("User-Agent")
        } else {
            existingScope.originalUserAgent
        }
        val scopedRequest = if (existingScope == null) {
            request.newBuilder()
                .tag(
                    UserAgentScopeTag::class.java,
                    UserAgentScopeTag(originalUserAgent),
                )
                .build()
        } else {
            request
        }
        if (!isAllowedOrigin(request.url.toString())) {
            return if (existingScope == null) {
                scopedRequest
            } else {
                scopedRequest.withUserAgent(originalUserAgent)
            }
        }
        val userAgent = userAgentForUrl(request.url.toString())
            ?.trim()
            ?.takeIf(String::isNotEmpty)
        return if (userAgent != null) {
            scopedRequest.newBuilder()
                .header("User-Agent", userAgent)
                .build()
        } else if (existingScope == null) {
            scopedRequest
        } else {
            scopedRequest.withUserAgent(originalUserAgent)
        }
    }

    private fun Request.withUserAgent(userAgent: String?): Request =
        newBuilder()
            .apply {
                if (userAgent == null) {
                    removeHeader("User-Agent")
                } else {
                    header("User-Agent", userAgent)
                }
            }
            .build()
}

internal class JapaneseAsmrMediaChallengeInterceptor(
    private val verifier: (HttpUrl, () -> Boolean) -> Boolean,
    private val isAllowedOrigin: (HttpUrl) -> Boolean = {
        JapaneseAsmrWebViewCookiePolicy.isAllowedOrigin(it.toString())
    },
    private val allowInteractiveVerification: Boolean = true,
) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        if (!isAllowedOrigin(request.url)) return chain.proceed(request)

        val response = chain.proceed(request)
        val inspection = inspect(response)
        if (!inspection.isCloudflareChallenge) {
            if (response.isSuccessful && inspection.isHtml) {
                response.close()
                throw IOException("HTML response is not a Japanese ASMR media file")
            }
            return response
        }

        response.close()
        val challengedUrl = response.request.url
        if (!allowInteractiveVerification || !isAllowedOrigin(challengedUrl)) {
            throw JapaneseAsmrVerificationException(
                "Cloudflare challenge blocked a Japanese ASMR media request",
            )
        }
        if (request.method !in REPLAYABLE_METHODS) {
            throw JapaneseAsmrVerificationException("Cloudflare challenge request cannot be replayed")
        }

        val call = chain.call()
        if (call.isCanceled() ||
            !verifier(challengedUrl) { call.isCanceled() } ||
            call.isCanceled()
        ) {
            throw JapaneseAsmrVerificationException(
                "Japanese ASMR verification was cancelled or unsuccessful",
            )
        }

        // Resolve cookies at the network hop, never add them to the redirect's original URL.
        val retryRequest = request.newBuilder()
            .build()
        val retried = chain.proceed(retryRequest)
        val retryInspection = inspect(retried)
        if (retryInspection.isCloudflareChallenge) {
            retried.close()
            throw JapaneseAsmrVerificationException("Cloudflare challenge remained after verification")
        }
        if (retried.isSuccessful && retryInspection.isHtml) {
            retried.close()
            throw IOException("HTML response is not a Japanese ASMR media file")
        }
        return retried
    }

    private fun inspect(response: Response): ResponseInspection {
        val body = response.body
        val contentType = body?.contentType()
        val isDeclaredHtml = contentType?.let {
            (it.type.equals("text", ignoreCase = true) &&
                it.subtype.equals("html", ignoreCase = true)) ||
                (it.type.equals("application", ignoreCase = true) &&
                    it.subtype.equals("xhtml+xml", ignoreCase = true))
        } == true
        val shouldInspectBody = !response.isSuccessful || isDeclaredHtml ||
            contentType?.subtype in HLS_PLAYLIST_TYPES
        val preview = try {
            if (shouldInspectBody) {
                body?.let { response.peekBody(MAX_INSPECTION_BYTES).string() }
                    .orEmpty()
                    .lowercase()
            } else {
                ""
            }
        } catch (_: IOException) {
            ""
        }
        val isHtml = isDeclaredHtml || preview.trimStart().startsWith("<!doctype html") ||
            preview.trimStart().startsWith("<html")
        val challengeHeader = response.header("cf-mitigated")
            ?.trim()
            ?.equals("challenge", ignoreCase = true) == true
        val challengeBody = isHtml && CHALLENGE_MARKERS.any(preview::contains)
        return ResponseInspection(
            isCloudflareChallenge = challengeHeader || challengeBody,
            isHtml = isHtml,
        )
    }

    private data class ResponseInspection(
        val isCloudflareChallenge: Boolean,
        val isHtml: Boolean,
    )

    private companion object {
        const val MAX_INSPECTION_BYTES = 8L * 1024L
        val HLS_PLAYLIST_TYPES = setOf("vnd.apple.mpegurl", "x-mpegurl", "plain")
        val REPLAYABLE_METHODS = setOf("GET", "HEAD")
        val CHALLENGE_MARKERS = listOf(
            "just a moment",
            "checking your browser",
            "performing security verification",
            "verify you are human",
            "challenge-form",
            "challenge-running",
            "cf-chl-",
        )
    }
}

private data class CookieScopeTag(
    val origin: String,
    val source: CookieSource,
    val cookiePresent: Boolean = true,
)

private data class UserAgentScopeTag(
    val originalUserAgent: String?,
)

private enum class CookieSource {
    EXPLICIT,
    WEB_VIEW,
}

private fun HttpUrl.originKey(): String = "$scheme://$host:$port"

private fun String.toCookieEntry(): Pair<String, String>? {
    val cookie = trim()
    val separator = cookie.indexOf('=')
    if (separator <= 0) return null
    val name = cookie.substring(0, separator).trim()
    if (name.isEmpty()) return null
    return name to cookie
}

private fun String.toCookieEntries(): List<Pair<String, String>> =
    split(';').mapNotNull(String::toCookieEntry)

object JapaneseAsmrWebViewCookiePolicy {
    private val allowedHosts = setOf("japaneseasmr.com", "v.weeab0o.xyz")

    @JvmStatic
    fun isAllowedOrigin(url: String): Boolean =
        url.toHttpUrlOrNull()?.let(::isAllowedOrigin) == true

    @JvmStatic
    fun verificationTarget(argument: Any?): HttpUrl? {
        val url = (argument as? String)?.toHttpUrlOrNull() ?: return null
        return url.takeIf(::isAllowedOrigin)
    }

    @JvmStatic
    fun hasClearanceCookie(cookieHeader: String?): Boolean =
        cookieHeader.orEmpty()
            .split(';')
            .asSequence()
            .map(String::trim)
            .any { cookie ->
                val separator = cookie.indexOf('=')
                separator > 0 &&
                    cookie.substring(0, separator).trim() == "cf_clearance" &&
                    cookie.substring(separator + 1).trim().isNotEmpty()
            }

    private fun isAllowedOrigin(url: HttpUrl): Boolean =
        url.isHttps &&
            url.port == 443 &&
            url.host in allowedHosts &&
            url.username.isEmpty() &&
            url.password.isEmpty()
}
