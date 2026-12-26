package com.deepcloud.app.deepcloud_mobile.tvbox

import android.content.Context
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

/**
 * Android 端 TVBox JAR/DEX 制品下载器（严格兼容 minSdk = 23，禁止 API 24+ CompletableFuture）：
 * - FutureTask 单飞合并防止后台预热与前台点击双写损坏；
 * - 500ms 错峰双路竞速 + 失效镜像 10 分钟冷却降权；
 * - 原子 renameTo 后强制 setReadOnly() 兼容 Android 14+ 动态代码加载只读红线；
 * - 失败负缓存（TTL 120s，支持 forceRetry 穿透）。
 */
internal object TvboxArtifactDownloader {
    private const val NEG_CACHE_TTL_MS = 120_000L
    private const val MIRROR_COOLDOWN_MS = 600_000L
    private const val STAGGER_MS = 500L
    private const val CONNECT_TIMEOUT_MS = 2500
    private const val READ_TIMEOUT_MS = 12_000

    private data class NegEntry(val message: String, val expireAt: Long)

    private val dlExecutor = Executors.newFixedThreadPool(6)
    private val inFlight = ConcurrentHashMap<String, FutureTask<File>>()
    private val negCache = ConcurrentHashMap<String, NegEntry>()
    private val mirrorCooldownUntil = ConcurrentHashMap<String, Long>()
    private val md5Cache = ConcurrentHashMap<String, String>()

    fun invalidateAll() {
        negCache.clear()
        md5Cache.clear()
        mirrorCooldownUntil.clear()
    }

    fun findCachedArtifact(context: Context, rawArtifact: String): File? {
        val (location, expectedMd5) = splitArtifactSpec(rawArtifact)
        if (!location.startsWith("http://") && !location.startsWith("https://")) {
            val local = File(location)
            return if (local.isFile && local.length() > 0L) local else null
        }
        val target = targetCacheFile(context, location)
        if (target.isFile && target.length() > 0L) {
            if (expectedMd5.isEmpty() || md5File(target) == expectedMd5) {
                target.setReadOnly()
                return target
            }
        }
        return null
    }

    fun ensureArtifactFile(context: Context, rawArtifact: String, forceRetry: Boolean = false): File {
        val (location, expectedMd5) = splitArtifactSpec(rawArtifact)
        if (!location.startsWith("http://") && !location.startsWith("https://")) {
            return copyLocalArtifact(context, location)
        }
        val target = targetCacheFile(context, location)
        if (!forceRetry && target.isFile && target.length() > 0L) {
            if (expectedMd5.isEmpty() || md5File(target) == expectedMd5) {
                target.setReadOnly()
                return target
            }
        }
        if (forceRetry) {
            negCache.remove(location)
        } else {
            val neg = negCache[location]
            if (neg != null && neg.expireAt > System.currentTimeMillis()) {
                throw IllegalStateException("[neg-cache] ${neg.message}")
            }
        }

        val created = FutureTask {
            try {
                val resolved = downloadRacedAndPersist(target, location, expectedMd5)
                negCache.remove(location)
                resolved
            } catch (t: Throwable) {
                negCache[location] = NegEntry(t.message ?: "download failed", System.currentTimeMillis() + NEG_CACHE_TTL_MS)
                throw t
            } finally {
                inFlight.remove(location)
            }
        }
        val existing = inFlight.putIfAbsent(location, created)
        val task = existing ?: created
        if (existing == null) dlExecutor.execute(task)
        return try {
            task.get()
        } catch (e: java.util.concurrent.ExecutionException) {
            throw (e.cause ?: e)
        }
    }

    private fun copyLocalArtifact(context: Context, location: String): File {
        val local = File(location)
        require(local.isFile) {
            if (location.contains("/cache/file_picker/")) {
                "未找到本地 Spider Jar ($location)：单文件导入不会携带同级 jar 目录，请改用「导入文件夹 / ZIP」或在线订阅地址导入"
            } else {
                "未找到本地 Spider Jar 文件: $location"
            }
        }
        val target = targetCacheFile(context, location)
        if (target.isFile && target.length() == local.length() && target.lastModified() >= local.lastModified()) {
            target.setReadOnly()
            return target
        }
        val tmp = File("${target.absolutePath}.${System.nanoTime()}.tmp")
        try {
            local.inputStream().use { input -> FileOutputStream(tmp).use { output -> input.copyTo(output) } }
            if (target.exists()) target.setWritable(true)
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
            target.setReadOnly()
            return target
        } finally {
            if (tmp.exists()) tmp.delete()
        }
    }

    private fun downloadRacedAndPersist(target: File, location: String, expectedMd5: String): File {
        val candidates = prioritizeCandidates(expandDownloadCandidates(location))
        val winner = AtomicReference<ByteArray?>(null)
        val lastErr = AtomicReference<Throwable?>(null)
        val cancelled = AtomicBoolean(false)
        val done = CountDownLatch(1)
        val attempts = candidates.take(4)

        val tasks = mutableListOf<java.util.concurrent.Future<*>>()
        val maxConcurrent = if (attempts.size >= 2) 2 else 1
        val running = AtomicReference<Int>(0)
        val idx = java.util.concurrent.atomic.AtomicInteger(0)

        fun tryLaunchNext() {
            while (!cancelled.get() && running.get() < maxConcurrent) {
                val i = idx.getAndIncrement()
                if (i >= attempts.size) break
                val url = attempts[i]
                synchronized(running) { running.set(running.get() + 1) }
                tasks += dlExecutor.submit {
                    val host = runCatching { URL(url).host.lowercase() }.getOrDefault(url)
                    try {
                        val bytes = downloadAndVerify(url, expectedMd5, cancelled)
                        if (winner.compareAndSet(null, bytes)) {
                            cancelled.set(true)
                            mirrorCooldownUntil.remove(host)
                            done.countDown()
                        }
                    } catch (t: Throwable) {
                        if (!cancelled.get()) {
                            mirrorCooldownUntil[host] = System.currentTimeMillis() + MIRROR_COOLDOWN_MS
                            lastErr.set(t)
                        }
                    } finally {
                        synchronized(running) { running.set((running.get() - 1).coerceAtLeast(0)) }
                        if (!cancelled.get()) tryLaunchNext()
                        if (!cancelled.get() && idx.get() >= attempts.size && running.get() == 0) done.countDown()
                    }
                }
                if (maxConcurrent > 1 && i == 0) {
                    if (done.await(STAGGER_MS, TimeUnit.MILLISECONDS)) break
                }
            }
        }

        tryLaunchNext()
        done.await(25, TimeUnit.SECONDS)
        cancelled.set(true)
        tasks.forEach { it.cancel(true) }

        val resolved = winner.get() ?: throw (lastErr.get() ?: IllegalStateException("Failed downloading artifact: $location"))
        target.parentFile?.mkdirs()
        val tmp = File("${target.absolutePath}.${System.nanoTime()}.tmp")
        try {
            FileOutputStream(tmp).use { it.write(resolved) }
            if (target.exists()) target.setWritable(true)
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
            target.setReadOnly()
            return target
        } finally {
            if (tmp.exists()) tmp.delete()
        }
    }

    private fun downloadAndVerify(initialUrl: String, expectedMd5: String, cancelled: AtomicBoolean): ByteArray {
        val fetched = downloadWithRedirects(initialUrl, cancelled)
        require(fetched.size >= 4 && fetched.size <= 32 * 1024 * 1024) { "Invalid artifact size: ${fetched.size}" }
        val isZip = fetched[0] == 0x50.toByte() && fetched[1] == 0x4B.toByte()
        val isDex = fetched[0] == 0x64.toByte() && fetched[1] == 0x65.toByte() && fetched[2] == 0x78.toByte() && fetched[3] == 0x0A.toByte()
        require(isZip || isDex) { "Invalid DEX/JAR archive header from: $initialUrl" }
        if (expectedMd5.isNotEmpty()) {
            val actual = md5Bytes(fetched)
            require(actual == expectedMd5) { "Artifact MD5 mismatch: $actual != $expectedMd5" }
        }
        return fetched
    }

    private fun downloadWithRedirects(initialUrl: String, cancelled: AtomicBoolean, maxHops: Int = 5): ByteArray {
        var current = initialUrl
        for (hop in 0..maxHops) {
            if (cancelled.get()) throw InterruptedException("raced-out")
            val conn = (URL(current).openConnection() as HttpURLConnection).apply {
                connectTimeout = CONNECT_TIMEOUT_MS
                readTimeout = READ_TIMEOUT_MS
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", "okhttp/4.12.0")
                setRequestProperty("Accept", "*/*")
            }
            try {
                val status = conn.responseCode
                if (status in listOf(301, 302, 303, 307, 308)) {
                    val loc = conn.getHeaderField("Location")?.trim().orEmpty()
                    if (loc.isEmpty()) break
                    current = URL(URL(current), loc).toString()
                    continue
                }
                require(status in 200..299) { "HTTP $status downloading artifact: $current" }
                return conn.inputStream.use { it.readBytes() }
            } finally {
                conn.disconnect()
            }
        }
        throw IllegalStateException("Too many redirects downloading artifact: $initialUrl")
    }

    private fun prioritizeCandidates(candidates: List<String>): List<String> {
        val now = System.currentTimeMillis()
        return candidates.sortedBy { url ->
            val host = runCatching { URL(url).host.lowercase() }.getOrDefault(url)
            val coolUntil = mirrorCooldownUntil[host] ?: 0L
            if (coolUntil > now) 1 else 0
        }
    }

    private fun expandDownloadCandidates(location: String): List<String> {
        val out = mutableListOf<String>()
        val rawGhMatch = Regex("^https?://raw\\.githubusercontent\\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$").find(location)
        val jsDelivrMatch = Regex("^https?://[^/]+/gh/([^/@]+)/([^/@]+)@([^/]+)/(.+)$").find(location)
        val m = rawGhMatch ?: jsDelivrMatch
        if (m != null) {
            val (owner, repo, ref, path) = m.destructured
            val rawUrl = "https://raw.githubusercontent.com/$owner/$repo/$ref/$path"
            out += "https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path"
            out += "https://gh-proxy.com/$rawUrl"
            out += "https://ghfast.top/$rawUrl"
            out += rawUrl
            out += "https://ghproxy.net/$rawUrl"
        }
        if (!out.contains(location)) out += location
        return out
    }

    private fun splitArtifactSpec(raw: String): Pair<String, String> {
        val parts = raw.split(";md5;", ignoreCase = true)
        return parts[0].trim() to (if (parts.size > 1) parts[1].trim().lowercase() else "")
    }

    private fun targetCacheFile(context: Context, location: String): File {
        val cacheDir = File(context.codeCacheDir, "dc_dex_jars").apply { mkdirs() }
        return File(cacheDir, "${sha256(location)}.jar")
    }

    fun sha256(s: String): String =
        MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }

    private fun md5Bytes(bytes: ByteArray): String =
        MessageDigest.getInstance("MD5").digest(bytes).joinToString("") { "%02x".format(it) }

    private fun md5File(file: File): String {
        val cacheKey = "${file.absolutePath}|${file.length()}|${file.lastModified()}"
        md5Cache[cacheKey]?.let { return it }
        val computed = md5Bytes(file.readBytes())
        if (md5Cache.size > 128) md5Cache.clear()
        md5Cache[cacheKey] = computed
        return computed
    }
}
