package com.asmrclient.mediahttp

import android.content.Context
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheKeyFactory
import androidx.media3.datasource.cache.CacheEvictor
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.common.util.Util
import java.io.File
import java.security.MessageDigest
import java.util.Collections
import java.util.Locale

@UnstableApi
object MediaCache {
    private const val CACHE_DIRECTORY = "media3-hls-cache"
    private const val PREFERENCES_NAME = "media3-hls-cache"
    private const val PINNED_NAMESPACES_KEY = "pinned_namespaces"

    private val cacheLock = Any()
    private val activeNamespaces = Collections.synchronizedSet(mutableSetOf<String>())
    @Volatile
    private var sharedCache: SimpleCache? = null
    @Volatile
    private var sharedEvictor: PlaybackAwareCacheEvictor? = null

    @JvmStatic
    fun dataSourceFactory(
        context: Context,
        requestHeaders: Map<*, *>?,
        cacheNamespace: String?,
        isJapaneseAsmrMedia: Boolean = false,
        allowInteractiveVerification: Boolean = false,
    ): CacheDataSource.Factory {
        require(!allowInteractiveVerification || isJapaneseAsmrMedia) {
            "Interactive verification is only available to Japanese ASMR media"
        }
        val headers = normalizeHeaders(requestHeaders)
        val userAgent = headers.entries.firstOrNull {
            it.key.equals("user-agent", ignoreCase = true)
        }?.value ?: Util.getUserAgent(context, "asmr-client")
        val requestProperties = headers.filterKeys {
            !it.equals("user-agent", ignoreCase = true)
        }

        val client = if (isJapaneseAsmrMedia) {
            MediaHttpClient.forJapaneseAsmrMedia(allowInteractiveVerification)
        } else {
            MediaHttpClient.get()
        }
        val upstream = OkHttpDataSource.Factory(client)
            .setUserAgent(userAgent)
            .apply {
                if (requestProperties.isNotEmpty()) {
                    setDefaultRequestProperties(requestProperties)
                }
            }
        val upstreamFactory = DefaultDataSource.Factory(context, upstream)
        return cacheDataSourceFactory(
            cache(context),
            upstreamFactory,
            cacheNamespace,
            headers,
        )
    }

    @JvmStatic
    fun cacheDataSourceFactory(
        cache: Cache,
        upstreamFactory: DataSource.Factory,
        cacheNamespace: String?,
        requestHeaders: Map<*, *>?,
    ): CacheDataSource.Factory = CacheDataSource.Factory()
        .setCache(cache)
        .setUpstreamDataSourceFactory(upstreamFactory)
        .setCacheKeyFactory(MediaCacheKeyFactory(cacheNamespace, requestHeaders))
        .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)

    @JvmStatic
    fun isNamespacePinned(
        context: Context,
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
    ): Boolean {
        val prefix = namespacePrefix(cacheNamespace, requestHeaders)
        return prefix in pinnedNamespaces(context)
    }

    @JvmStatic
    fun setNamespaceActive(
        context: Context,
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
        active: Boolean,
    ) {
        val prefix = namespacePrefix(cacheNamespace, requestHeaders)
        synchronized(cacheLock) {
            if (active) {
                activeNamespaces.add(prefix)
            } else {
                activeNamespaces.remove(prefix)
            }
            sharedEvictor?.trim()
        }
    }

    @JvmStatic
    fun isNamespaceActive(
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
    ): Boolean = namespacePrefix(cacheNamespace, requestHeaders) in activeNamespaces

    @JvmStatic
    fun namespacePrefix(
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
    ): String = MediaCacheKeyFactory(cacheNamespace, requestHeaders).namespacePrefix

    @JvmStatic
    fun pinNamespace(
        context: Context,
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
    ) {
        val prefix = MediaCacheKeyFactory(cacheNamespace, requestHeaders).namespacePrefix
        val preferences = context.applicationContext
            .getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
        val updated = preferences.getStringSet(PINNED_NAMESPACES_KEY, emptySet())
            .orEmpty()
            .toMutableSet()
            .apply { add(prefix) }
        preferences.edit().putStringSet(PINNED_NAMESPACES_KEY, updated).apply()
    }

    @JvmStatic
    fun unpinNamespace(
        context: Context,
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
    ) {
        val prefix = MediaCacheKeyFactory(cacheNamespace, requestHeaders).namespacePrefix
        val preferences = context.applicationContext
            .getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
        val updated = preferences.getStringSet(PINNED_NAMESPACES_KEY, emptySet())
            .orEmpty()
            .toMutableSet()
            .apply { remove(prefix) }
        preferences.edit().putStringSet(PINNED_NAMESPACES_KEY, updated).apply()
    }

    @JvmStatic
    fun removeNamespace(
        context: Context,
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
        force: Boolean,
    ): Long {
        val prefix = namespacePrefix(cacheNamespace, requestHeaders)
        synchronized(cacheLock) {
            if (prefix in activeNamespaces) return -1L
            if (!force && prefix in pinnedNamespaces(context)) return 0L
            return removeNamespace(cache(context), cacheNamespace, requestHeaders)
        }
    }

    @JvmStatic
    fun removeNamespace(
        cache: Cache,
        cacheNamespace: String,
        requestHeaders: Map<*, *>?,
    ): Long {
        val prefix = MediaCacheKeyFactory(cacheNamespace, requestHeaders).namespacePrefix
        val sizeBefore = cache.cacheSpace
        cache.keys.filter { it.startsWith(prefix) }.forEach(cache::removeResource)
        return (sizeBefore - cache.cacheSpace).coerceAtLeast(0L)
    }

    @JvmStatic
    fun cacheSpace(context: Context): Long = cache(context).cacheSpace

    @JvmStatic
    fun clearInactiveNamespaces(context: Context): Long = synchronized(cacheLock) {
        val protected = pinnedNamespaces(context) + activeNamespaces.toSet()
        clearInactiveNamespaces(cache(context), protected)
    }

    @JvmStatic
    fun clearInactiveNamespaces(cache: Cache, protectedPrefixes: Set<String>): Long {
        val inactiveKeys = cache.keys
            .filterNot { key -> protectedPrefixes.any(key::startsWith) }
        inactiveKeys.forEach(cache::removeResource)
        return inactiveKeys.size.toLong()
    }

    private fun cache(context: Context): SimpleCache {
        sharedCache?.let { return it }
        return synchronized(cacheLock) {
            sharedCache ?: run {
                val applicationContext = context.applicationContext
                val evictor = PlaybackAwareCacheEvictor(MAX_CACHE_BYTES) {
                    pinnedNamespaces(applicationContext) + activeNamespaces.toSet()
                }
                val created = SimpleCache(
                    File(applicationContext.filesDir, CACHE_DIRECTORY),
                    evictor,
                    StandaloneDatabaseProvider(applicationContext),
                )
                sharedEvictor = evictor
                sharedCache = created
                evictor.trim()
                created
            }
        }
    }

    private fun pinnedNamespaces(context: Context): Set<String> =
        context.applicationContext
            .getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
            .getStringSet(PINNED_NAMESPACES_KEY, emptySet())
            .orEmpty()

    private const val MAX_CACHE_BYTES = 512L * 1024L * 1024L
}

@UnstableApi
private class PlaybackAwareCacheEvictor(
    private val maxBytes: Long,
    private val protectedPrefixes: () -> Set<String>,
) : CacheEvictor {
    @Volatile
    private var cache: Cache? = null

    override fun onCacheInitialized() = Unit

    override fun onStartFile(cache: Cache, key: String, position: Long, length: Long) {
        this.cache = cache
        if (length >= 0L) trimTo(cache, (maxBytes - length).coerceAtLeast(0L))
    }

    override fun onSpanAdded(cache: Cache, span: CacheSpan) {
        this.cache = cache
        trimTo(cache, maxBytes)
    }

    override fun onSpanRemoved(cache: Cache, span: CacheSpan) {
        this.cache = cache
    }

    override fun onSpanTouched(cache: Cache, oldSpan: CacheSpan, newSpan: CacheSpan) {
        this.cache = cache
        trimTo(cache, maxBytes)
    }

    override fun requiresCacheSpanTouches(): Boolean = true

    fun trim() {
        cache?.let { trimTo(it, maxBytes) }
    }

    private fun trimTo(cache: Cache, targetBytes: Long) {
        val protected = protectedPrefixes()
        while (cache.cacheSpace > targetBytes) {
            val oldestRemovable = cache.keys.asSequence()
                .filterNot { key -> protected.any(key::startsWith) }
                .flatMap { key -> cache.getCachedSpans(key).asSequence() }
                .minByOrNull(CacheSpan::lastTouchTimestamp)
                ?: return
            cache.removeSpan(oldestRemovable)
        }
    }
}

@UnstableApi
class MediaCacheKeyFactory(
    cacheNamespace: String?,
    requestHeaders: Map<*, *>?,
) : CacheKeyFactory {
    val namespacePrefix: String = buildString {
        append(sha256("${cacheNamespace.orEmpty()}\u0000${canonicalHeaders(requestHeaders)}"))
        append(':')
    }

    override fun buildCacheKey(dataSpec: DataSpec): String {
        // Keep byte ranges under one resource key. Cache stores each range by
        // its DataSpec position, which lets overlapping HLS byte ranges reuse
        // already downloaded bytes.
        val resourceIdentity = dataSpec.key ?: dataSpec.uri.toString()
        return namespacePrefix + sha256(resourceIdentity)
    }

    companion object {
        private fun canonicalHeaders(requestHeaders: Map<*, *>?): String =
            normalizeHeaders(requestHeaders)
                .entries
                .sortedBy { it.key }
                .joinToString("\n") { (name, value) -> "$name\u0000$value" }

        private fun sha256(value: String): String =
            MessageDigest.getInstance("SHA-256")
                .digest(value.toByteArray(Charsets.UTF_8))
                .joinToString("") { byte -> "%02x".format(Locale.ROOT, byte) }
    }
}

private fun normalizeHeaders(requestHeaders: Map<*, *>?): Map<String, String> {
    val normalized = linkedMapOf<String, String>()
    requestHeaders?.forEach { (rawName, rawValue) ->
        val name = rawName as? String ?: return@forEach
        val value = rawValue as? String ?: return@forEach
        val normalizedName = name.trim().lowercase(Locale.ROOT)
        if (normalizedName.isNotEmpty()) normalized[normalizedName] = value
    }
    return normalized
}
