package com.deepcloud.app.deepcloud_mobile.tvbox

import android.util.Log
import java.io.BufferedOutputStream
import java.io.InputStream
import java.lang.reflect.Method
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.net.URLDecoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * 纯中立 TVBox Android 进程内 `/proxy` 环回代理服务：
 * - 优先监听 `127.0.0.1:9978`（失败则退回系统分配端口），响应 `do=ck` 健康探测（`"ok"`）避免 15s ECONNREFUSED 阻塞；
 * - 将 `/proxy?...` 请求转发给最近注册的活动蜘蛛 `Proxy.proxy(Map)` / `spider.proxy(Map)` / `spider.proxyLocal(Map)`。
 */
internal object AndroidTvboxLocalProxy {
    private const val TAG = "TvboxLocalProxy"
    private const val PREFERRED_PORT = 9978

    private data class SpiderHolder(val loader: ClassLoader, val instance: Any, val clazz: Class<*>)
    private class ProxyReply(
        val status: Int,
        val contentType: String?,
        val bodyBytes: ByteArray?,
        val bodyStream: InputStream?,
        val headers: Map<String, String>,
    )

    private class CachedMethod(val method: Method?)
    private val holders = CopyOnWriteArrayList<SpiderHolder>()
    private val workerPool = ThreadPoolExecutor(
        4,
        16,
        30L,
        TimeUnit.SECONDS,
        LinkedBlockingQueue<Runnable>(128),
        ThreadPoolExecutor.DiscardOldestPolicy(),
    )
    private val globalProxyMethods = ConcurrentHashMap<ClassLoader, CachedMethod>()
    private val instanceProxyMethods = ConcurrentHashMap<Class<*>, CachedMethod>()

    @Volatile
    private var lastHitHolder: SpiderHolder? = null

    @Volatile
    private var server: ServerSocket? = null

    @Volatile
    var port: Int = 0
        private set

    fun evictByLoader(loader: ClassLoader) {
        holders.removeAll { it.loader === loader }
        globalProxyMethods.remove(loader)
        instanceProxyMethods.keys.removeAll { it.classLoader === loader }
        if (lastHitHolder?.loader === loader) lastHitHolder = null
    }

    fun registerHolder(loader: ClassLoader, instance: Any) {
        val next = SpiderHolder(loader, instance, instance.javaClass)
        holders.removeAll { it.instance === instance }
        holders.add(0, next)
        while (holders.size > 16) holders.removeAt(holders.lastIndex)
        ensureStarted()
    }

    @Synchronized
    fun ensureStarted(): Int {
        val cur = server
        if (cur != null && !cur.isClosed && port > 0) return port
        val bound = runCatching {
            ServerSocket(PREFERRED_PORT, 50, InetAddress.getLoopbackAddress())
        }.getOrElse {
            runCatching { ServerSocket(0, 50, InetAddress.getLoopbackAddress()) }.getOrNull()
        } ?: return 0

        server = bound
        port = bound.localPort
        Log.i(TAG, "Started TVBox local proxy on 127.0.0.1:$port")
        Thread({
            while (!bound.isClosed) {
                try {
                    val sock = bound.accept() ?: break
                    workerPool.execute { handleSocket(sock) }
                } catch (_: Throwable) {
                    if (bound.isClosed) break
                }
            }
        }, "tvbox-proxy-accept").apply { isDaemon = true }.start()
        return port
    }

    private fun handleSocket(sock: Socket) {
        try {
            sock.soTimeout = 15000
            sock.tcpNoDelay = true
            val reader = sock.getInputStream().bufferedReader()
            val out = BufferedOutputStream(sock.getOutputStream(), 65536)
            var keepAliveCount = 0
            while (!sock.isClosed && keepAliveCount < 32) {
                val requestLine = reader.readLine() ?: break
                if (requestLine.isEmpty()) continue
                keepAliveCount++
                val parts = requestLine.split(" ")
                if (parts.size < 2) break
                val httpMethod = parts[0].uppercase()
                val isHead = httpMethod == "HEAD"
                val isHttp10 = parts.getOrNull(2)?.equals("HTTP/1.0", ignoreCase = true) == true
                val uri = URI.create("http://localhost${parts[1]}")
                val params = LinkedHashMap<String, String>()
                uri.rawQuery?.split("&")?.forEach { pair ->
                    val eq = pair.indexOf('=')
                    if (eq > 0) {
                        params[decodeUrl(pair.substring(0, eq))] = decodeUrl(pair.substring(eq + 1))
                    }
                }
                val rawPath = uri.rawPath ?: ""
                if (rawPath.startsWith("/proxy/")) {
                    val sub = rawPath.removePrefix("/proxy/")
                    val slash = sub.indexOf('/')
                    val firstSeg = decodeUrl(if (slash >= 0) sub.substring(0, slash) else sub)
                    val rest = decodeUrl(if (slash >= 0) sub.substring(slash + 1) else "")
                    if (firstSeg.isNotEmpty() && !params.containsKey("do")) params["do"] = firstSeg
                    params["path"] = decodeUrl(sub)
                    params["uri"] = rawPath
                    if (rest.isNotEmpty()) params["subpath"] = rest
                }
                var reqContentLen = 0L
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    val colon = line.indexOf(':')
                    if (colon > 0) {
                        val key = line.substring(0, colon).trim().lowercase()
                        val valStr = line.substring(colon + 1).trim()
                        if (key == "content-length") {
                            reqContentLen = valStr.toLongOrNull() ?: 0L
                        }
                        if (key.isNotEmpty() && !params.containsKey(key)) params[key] = valStr
                    }
                }
                val connHeader = params["connection"]?.lowercase()
                val clientWantsClose = (isHttp10 && connHeader != "keep-alive") || connHeader == "close" || reqContentLen > 0L
                val reply = if (params["do"] == "ck") {
                    ProxyReply(200, "text/plain; charset=utf-8", "ok".toByteArray(), null, emptyMap())
                } else {
                    dispatchToSpider(params)
                }
                val hasKnownLength = isHead || reply.bodyBytes != null ||
                    reply.headers.keys.any { it.equals("Content-Length", ignoreCase = true) }
                val keepAlive = !clientWantsClose && hasKnownLength && (httpMethod == "GET" || httpMethod == "HEAD")
                writeHttpReply(out, reply, isHead, keepAlive)
                if (!keepAlive) break
            }
        } catch (t: Throwable) {
            Log.w(TAG, "proxy handle error: ${t.message}")
        } finally {
            runCatching { sock.close() }
        }
    }

    private fun dispatchToSpider(params: Map<String, String>): ProxyReply {
        if (holders.isEmpty()) {
            return ProxyReply(503, "text/plain; charset=utf-8", "spider not loaded".toByteArray(), null, emptyMap())
        }
        var lastError: Throwable? = null
        val orderedHolders = LinkedHashSet<SpiderHolder>(holders.size + 1)
        lastHitHolder?.let { if (holders.contains(it)) orderedHolders.add(it) }
        orderedHolders.addAll(holders)

        for (h in orderedHolders) {
            try {
                val ret = if (params.containsKey("do")) {
                    invokeGlobalProxy(h.loader, params) ?: invokeInstanceProxy(h, params)
                } else {
                    invokeInstanceProxy(h, params) ?: invokeGlobalProxy(h.loader, params)
                }
                val arr = ret as? Array<*> ?: continue
                lastHitHolder = h
                val status = (arr.getOrNull(0) as? Number)?.toInt() ?: 200
                val contentType = (arr.getOrNull(1) as? String)?.takeIf { it.isNotBlank() }
                val hdrs = LinkedHashMap<String, String>()
                (arr.getOrNull(3) as? Map<*, *>)?.forEach { (k, v) ->
                    val ks = k?.toString()?.trim()
                    val vs = v?.toString()?.trim()
                    if (!ks.isNullOrEmpty() && vs != null) hdrs[ks] = vs
                }
                return when (val body = arr.getOrNull(2)) {
                    is InputStream -> ProxyReply(status, contentType, null, body, hdrs)
                    is ByteArray -> ProxyReply(status, contentType, body, null, hdrs)
                    is String -> ProxyReply(status, contentType, body.toByteArray(), null, hdrs)
                    else -> ProxyReply(status, contentType, ByteArray(0), null, hdrs)
                }
            } catch (t: Throwable) {
                lastError = t
            }
        }
        val msg = lastError?.message ?: "bad proxy return"
        return ProxyReply(500, "text/plain; charset=utf-8", msg.toByteArray(), null, emptyMap())
    }

    private fun invokeGlobalProxy(loader: ClassLoader, params: Map<String, String>): Any? {
        val cached = globalProxyMethods.getOrPut(loader) {
            val m = runCatching {
                Class.forName("com.github.catvod.spider.Proxy", true, loader)
                    .getMethod("proxy", Map::class.java)
            }.getOrNull()
            CachedMethod(m)
        }
        val method = cached.method ?: return null
        return runCatching { method.invoke(null, params) }.getOrNull()
    }

    private fun invokeInstanceProxy(h: SpiderHolder, params: Map<String, String>): Any? {
        val cached = instanceProxyMethods.getOrPut(h.clazz) {
            val m = runCatching { h.clazz.getMethod("proxy", Map::class.java) }.getOrNull()
                ?: runCatching { h.clazz.getMethod("proxyLocal", Map::class.java) }.getOrNull()
            CachedMethod(m)
        }
        val method = cached.method ?: return null
        return runCatching { method.invoke(h.instance, params) }.getOrNull()
    }

    private fun writeHttpReply(os: BufferedOutputStream, reply: ProxyReply, isHead: Boolean, keepAlive: Boolean) {
        val hasCt = reply.headers.keys.any { it.equals("Content-Type", ignoreCase = true) }
        val hasLen = reply.headers.keys.any { it.equals("Content-Length", ignoreCase = true) }
        val hasCors = reply.headers.keys.any { it.equals("Access-Control-Allow-Origin", ignoreCase = true) }
        val headText = buildString {
            append("HTTP/1.1 ${reply.status} ${statusText(reply.status)}\r\n")
            if (!hasCt && reply.contentType != null) append("Content-Type: ${reply.contentType}\r\n")
            reply.headers.forEach { (k, v) ->
                if (!k.equals("Connection", ignoreCase = true) && !k.equals("Transfer-Encoding", ignoreCase = true)) {
                    append("$k: $v\r\n")
                }
            }
            if (!hasLen && reply.bodyBytes != null) append("Content-Length: ${reply.bodyBytes.size}\r\n")
            if (!hasCors) append("Access-Control-Allow-Origin: *\r\n")
            append(if (keepAlive) "Connection: keep-alive\r\n\r\n" else "Connection: close\r\n\r\n")
        }
        os.write(headText.toByteArray())
        if (isHead) {
            runCatching { reply.bodyStream?.close() }
        } else if (reply.bodyStream != null) {
            reply.bodyStream.use { stream ->
                val buf = ByteArray(65536)
                while (true) {
                    val n = stream.read(buf)
                    if (n < 0) break
                    if (n > 0) os.write(buf, 0, n)
                }
            }
        } else if (reply.bodyBytes != null && reply.bodyBytes.isNotEmpty()) {
            os.write(reply.bodyBytes)
        }
        os.flush()
    }

    private fun decodeUrl(raw: String): String =
        runCatching { URLDecoder.decode(raw, "UTF-8") }.getOrDefault(raw)

    private fun statusText(code: Int): String = when (code) {
        200 -> "OK"; 206 -> "Partial Content"; 302 -> "Found"
        403 -> "Forbidden"; 404 -> "Not Found"; 416 -> "Range Not Satisfiable"
        503 -> "Service Unavailable"; else -> "OK"
    }
}
