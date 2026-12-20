package com.deepcloud.app.deepcloud_mobile.tvbox

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import dalvik.system.DexClassLoader
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.lang.reflect.Method
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.zip.ZipFile

/**
 * 纯中立 Android 字节码/DEX 反射沙箱通道（零内置任何业务包名、类名或规则）。
 * 所有目标类名候选（classCandidates）与方法名均由外部 DSL 工具包显式传入。
 */
object NativeBytecodeBridge {
    private val executor = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private val classLoaders = ConcurrentHashMap<String, DexClassLoader>()
    private val bootstrappedLoaders = ConcurrentHashMap<String, Boolean>()
    private val instances = ConcurrentHashMap<String, Any>()
    private val lastCredDigests = ConcurrentHashMap<String, String>()
    private val md5Cache = ConcurrentHashMap<String, String>()
    private val methodCache = ConcurrentHashMap<String, Method>()
    @Volatile
    private var threadGuardInstalled = false

    private fun installSpiderThreadGuard() {
        if (threadGuardInstalled) return
        synchronized(this) {
            if (threadGuardInstalled) return
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
                val isMain = thread == Looper.getMainLooper().thread
                val isDynamicLoaderThread = thread.contextClassLoader is DexClassLoader
                val hasLinkageOrSandboxFrame = generateSequence<Throwable>(throwable) { it.cause }.any { err ->
                    err is LinkageError || err.stackTrace.any { frame ->
                        val cls = frame.className
                        cls.startsWith("com.github.catvod.") ||
                            cls.startsWith("com.fongmi.") ||
                            cls.startsWith("com.tvbox.") ||
                            cls.startsWith("com.github.tvbox.") ||
                            cls.contains("NativeBytecodeBridge") ||
                            cls.contains("DexClassLoader")
                    }
                }
                if (!isMain && (isDynamicLoaderThread || hasLinkageOrSandboxFrame)) {
                    Log.e(
                        "NativeBytecodeBridge",
                        "Intercepted uncaught error in background sandbox thread=${thread.name}: ${formatError(throwable)}",
                        throwable,
                    )
                    return@setDefaultUncaughtExceptionHandler
                }
                previous?.uncaughtException(thread, throwable)
            }
            threadGuardInstalled = true
        }
    }

    fun registerWith(messenger: BinaryMessenger, context: Context) {
        installSpiderThreadGuard()
        val handler = MethodChannel.MethodCallHandler { call, result ->
            when (call.method) {
                "checkSupport" -> result.success(
                    mapOf(
                        "supported" to true,
                        "platform" to "android",
                        "sdkInt" to Build.VERSION.SDK_INT,
                    )
                )
                "getProxyPort" -> result.success(AndroidTvboxLocalProxy.ensureStarted())
                "probeDeps" -> {
                    val depJars = call.argument<List<String>>("depJars")
                        ?.map { it.trim() }
                        ?.filter { it.isNotEmpty() }
                        ?: emptyList()
                    val download = call.argument<Boolean>("download") ?: false
                    executor.execute {
                        val futures = depJars.map { dep ->
                            executor.submit<Map<String, Any?>> {
                                try {
                                    val cached = findCachedArtifact(context.applicationContext, dep)
                                    val file = if (cached != null) cached else if (download) ensureArtifactFile(context.applicationContext, dep) else null
                                    mapOf(
                                        "url" to dep,
                                        "ready" to (file != null && file.isFile && file.length() > 0L),
                                        "size" to (file?.length() ?: 0L),
                                        "path" to (file?.absolutePath ?: ""),
                                    )
                                } catch (t: Throwable) {
                                    mapOf("url" to dep, "ready" to false, "error" to formatError(t))
                                }
                            }
                        }
                        val items = futures.map { it.get() }
                        main.post { result.success(mapOf("ok" to true, "items" to items)) }
                    }
                }
                "invoke" -> {
                    val jarPath = call.argument<String>("jarPath")?.trim().orEmpty()
                    val depJars = call.argument<List<String>>("depJars")
                        ?.map { it.trim() }
                        ?.filter { it.isNotEmpty() }
                        ?: emptyList()
                    val className = call.argument<String>("className")?.trim().orEmpty()
                    val classCandidates = call.argument<List<String>>("classCandidates")
                        ?.map { it.trim() }
                        ?.filter { it.isNotEmpty() }
                        ?: emptyList()
                    val method = call.argument<String>("method")?.trim().orEmpty()
                    val ext = call.argument<String>("ext").orEmpty()
                    val args = call.argument<List<Any?>>("args") ?: emptyList()
                    val bootstrapClasses = call.argument<List<String>>("bootstrapClasses")
                        ?.map { it.trim() }
                        ?.filter { it.isNotEmpty() }
                        ?: emptyList()
                    val bootstrapMethod = call.argument<String>("bootstrapMethod")?.trim().orEmpty().ifEmpty { "init" }
                    val driveCredentials = call.argument<Map<*, *>>("driveCredentials") ?: emptyMap<Any, Any>()
                    val resetInstance = call.argument<Boolean>("resetInstance") ?: false
                    val candidates = (classCandidates + listOf(className)).filter { it.isNotEmpty() }.distinct()
                    executor.execute {
                        val response = try {
                            val out = invokeArtifact(
                                context.applicationContext,
                                jarPath,
                                depJars,
                                candidates,
                                method,
                                ext,
                                args,
                                bootstrapClasses,
                                bootstrapMethod,
                                driveCredentials,
                                resetInstance,
                            )
                            mapOf("ok" to true, "data" to out)
                        } catch (t: Throwable) {
                            Log.e("NativeBytecodeBridge", "invoke failed: $method (${candidates.firstOrNull()})", t)
                            mapOf("ok" to false, "error" to formatError(t))
                        }
                        main.post { result.success(response) }
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(messenger, "deepcloud/bytecode_reflect").setMethodCallHandler(handler)
        MethodChannel(messenger, "deepcloud/tvbox_jar").setMethodCallHandler(handler)
    }

    private fun invokeArtifact(
        context: Context,
        rawArtifact: String,
        depJars: List<String>,
        classCandidates: List<String>,
        methodName: String,
        ext: String,
        args: List<Any?>,
        bootstrapClasses: List<String> = emptyList(),
        bootstrapMethod: String = "init",
        driveCredentials: Map<*, *> = emptyMap<Any, Any>(),
        resetInstance: Boolean = false,
    ): Any? {
        require(rawArtifact.isNotEmpty() && classCandidates.isNotEmpty() && methodName.isNotEmpty()) {
            "jarPath, classCandidates/className, method are required"
        }
        val appCtx = context.applicationContext ?: context
        AndroidTvboxLocalProxy.ensureStarted()
        val credDigest = AndroidTvboxCredentialSync.sync(appCtx, driveCredentials)
        val distinctDeps = depJars.distinct()
        val depFiles = if (distinctDeps.size <= 1) {
            distinctDeps.mapNotNull { dep ->
                runCatching { ensureArtifactFile(context, dep) }
                    .onFailure { Log.w("NativeBytecodeBridge", "optional depJar skipped ($dep): ${formatError(it)}") }
                    .getOrNull()
            }
        } else {
            distinctDeps.map { dep ->
                executor.submit<File?> {
                    runCatching { ensureArtifactFile(context, dep) }
                        .onFailure { Log.w("NativeBytecodeBridge", "optional depJar skipped ($dep): ${formatError(it)}") }
                        .getOrNull()
                }
            }.mapNotNull { runCatching { it.get() }.getOrNull() }
        }
        val file = ensureArtifactFile(context, rawArtifact)
        val dexPaths = (depFiles + file).joinToString(File.pathSeparator) { it.absolutePath }
        val prevDigest = lastCredDigests.put(dexPaths, credDigest)
        val shouldReset = resetInstance || (prevDigest != null && prevDigest != credDigest)
        val loader = classLoaders.getOrPut(dexPaths) {
            val optDir = File(context.codeCacheDir, "dc_dex_opt").apply { mkdirs() }
            val libDir = extractNativeLibs(context, depFiles + file, sha256(dexPaths))
            DexClassLoader(dexPaths, optDir.absolutePath, libDir?.absolutePath, context.classLoader)
        }
        val sandboxCtx = SandboxApplication(appCtx, loader)
        synchronized(loader) {
            if (shouldReset) {
                instances.keys.removeAll { it.startsWith("$dexPaths|") }
                bootstrappedLoaders.keys.removeAll { it.startsWith("$dexPaths|") }
            }
            runBootstrapIfNeeded(loader, dexPaths, sandboxCtx, bootstrapClasses, bootstrapMethod)
        }

        val instanceKey = "$dexPaths|${classCandidates.joinToString(",")}|$ext"
        val instance = instances[instanceKey] ?: synchronized(loader) {
            instances.getOrPut(instanceKey) {
                val cls = resolveTargetClass(loader, classCandidates)
                val obj = cls.getDeclaredConstructor().newInstance()
                tryInitInstance(cls, obj, sandboxCtx, ext)
                obj
            }
        }
        AndroidTvboxLocalProxy.registerHolder(loader, instance)
        if (methodName == "init") return true

        val cls = instance.javaClass
        val targetMethod = findMatchingMethod(cls, methodName, args.size)
            ?: throw NoSuchMethodException("${cls.name}.$methodName(${args.size} args)")
        val converted = convertArgs(targetMethod.parameterTypes, args)
        val out = targetMethod.invoke(instance, *converted)
        if (methodName == "playerContent") {
            val fileNames = runCatching {
                (sandboxCtx.filesDir.list()?.toList().orEmpty() +
                    sandboxCtx.cacheDir.list()?.filter { !it.startsWith(".wex") }.orEmpty())
                    .take(20)
            }.getOrDefault(emptyList())
            Log.i("NativeBytecodeBridge", "playerContent cls=${cls.simpleName} extLen=${ext.length} sandboxFiles=$fileNames")
        }
        return out
    }

    private fun findCachedArtifact(context: Context, rawArtifact: String): File? {
        val parts = rawArtifact.split(";md5;", ignoreCase = true)
        val location = parts[0].trim()
        val expectedMd5 = if (parts.size > 1) parts[1].trim().lowercase() else ""
        if (!location.startsWith("http://") && !location.startsWith("https://")) {
            val local = File(location)
            return if (local.isFile && local.length() > 0L) local else null
        }
        val cacheDir = File(context.codeCacheDir, "dc_dex_jars").apply { mkdirs() }
        val target = File(cacheDir, "${sha256(location)}.jar")
        if (target.isFile && target.length() > 0L) {
            if (expectedMd5.isEmpty() || md5File(target) == expectedMd5) {
                target.setReadOnly()
                return target
            }
        }
        return null
    }

    private fun formatError(t: Throwable): String {
        val cause = t.cause ?: t
        val msg = cause.message ?: t.message
        if (cause is IllegalArgumentException && !msg.isNullOrBlank()) {
            return msg
        }
        return "${cause.javaClass.simpleName}: ${msg ?: "unknown"}"
    }

    private fun ensureArtifactFile(context: Context, rawArtifact: String): File {
        val parts = rawArtifact.split(";md5;", ignoreCase = true)
        val location = parts[0].trim()
        val expectedMd5 = if (parts.size > 1) parts[1].trim().lowercase() else ""

        val cacheDir = File(context.codeCacheDir, "dc_dex_jars").apply { mkdirs() }
        val key = sha256(location)
        val target = File(cacheDir, "$key.jar")
        if (!location.startsWith("http://") && !location.startsWith("https://")) {
            val local = File(location)
            require(local.isFile) {
                if (location.contains("/cache/file_picker/")) {
                    "未找到本地 Spider Jar ($location)：单文件导入不会携带同级 jar 目录，请改用「导入文件夹 / ZIP」或在线订阅地址导入"
                } else {
                    "未找到本地 Spider Jar 文件: $location"
                }
            }
            if (target.isFile && target.length() == local.length() && target.lastModified() >= local.lastModified()) {
                target.setReadOnly()
                return target
            }
            if (target.exists()) target.setWritable(true)
            local.inputStream().use { input -> FileOutputStream(target).use { output -> input.copyTo(output) } }
            target.setReadOnly()
            return target
        }
        if (target.isFile && target.length() > 0L) {
            if (expectedMd5.isEmpty() || md5File(target) == expectedMd5) {
                target.setReadOnly()
                return target
            }
        }

        var lastErr: Throwable? = null
        var bytes: ByteArray? = null
        for (candUrl in expandDownloadCandidates(location)) {
            try {
                val fetched = downloadWithRedirects(candUrl)
                require(fetched.size >= 4 && fetched.size <= 32 * 1024 * 1024) { "Invalid artifact size: ${fetched.size}" }
                val isZip = fetched[0] == 0x50.toByte() && fetched[1] == 0x4B.toByte()
                val isDex = fetched[0] == 0x64.toByte() && fetched[1] == 0x65.toByte() && fetched[2] == 0x78.toByte() && fetched[3] == 0x0A.toByte()
                require(isZip || isDex) { "Invalid DEX/JAR archive header from: $candUrl" }
                if (expectedMd5.isNotEmpty()) {
                    val actual = md5Bytes(fetched)
                    require(actual == expectedMd5) { "Artifact MD5 mismatch: $actual != $expectedMd5" }
                }
                bytes = fetched
                break
            } catch (t: Throwable) {
                lastErr = t
            }
        }
        val resolvedBytes = bytes ?: throw (lastErr ?: IllegalStateException("Failed downloading artifact: $location"))
        if (target.exists()) target.setWritable(true)
        FileOutputStream(target).use { it.write(resolvedBytes) }
        target.setReadOnly()
        return target
    }

    private fun expandDownloadCandidates(location: String): List<String> {
        val out = mutableListOf<String>()
        val rawGhMatch = Regex("^https?://raw\\.githubusercontent\\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$").find(location)
        val jsDelivrMatch = Regex("^https?://[^/]+/gh/([^/@]+)/([^/@]+)@([^/]+)/(.+)$").find(location)
        val m = rawGhMatch ?: jsDelivrMatch
        if (m != null) {
            val (owner, repo, ref, path) = m.destructured
            val rawUrl = "https://raw.githubusercontent.com/$owner/$repo/$ref/$path"
            out += "https://gh-proxy.com/$rawUrl"
            out += "https://ghfast.top/$rawUrl"
            out += "https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path"
            out += rawUrl
            out += "https://ghproxy.net/$rawUrl"
        }
        if (!out.contains(location)) out += location
        return out
    }

    private fun downloadWithRedirects(initialUrl: String, maxHops: Int = 5): ByteArray {
        var current = initialUrl
        for (hop in 0..maxHops) {
            val conn = (URL(current).openConnection() as HttpURLConnection).apply {
                connectTimeout = 4500
                readTimeout = 15000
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

    private fun extractNativeLibs(context: Context, archives: List<File>, key: String): File? {
        val libRoot = File(context.codeCacheDir, "dc_dex_libs/$key")
        if (libRoot.isDirectory && (libRoot.listFiles()?.isNotEmpty() == true)) return libRoot
        var extracted = false
        for (abi in Build.SUPPORTED_ABIS) {
            val prefix = "lib/$abi/"
            for (jar in archives) {
                runCatching {
                    ZipFile(jar).use { zip ->
                        val entries = zip.entries()
                        while (entries.hasMoreElements()) {
                            val entry = entries.nextElement()
                            if (!entry.isDirectory && entry.name.startsWith(prefix) && entry.name.endsWith(".so")) {
                                val outName = entry.name.substringAfterLast('/')
                                if (outName.isEmpty()) continue
                                libRoot.mkdirs()
                                val outFile = File(libRoot, outName)
                                if (outFile.exists()) outFile.setWritable(true)
                                zip.getInputStream(entry).use { inp ->
                                    FileOutputStream(outFile).use { out -> inp.copyTo(out) }
                                }
                                outFile.setReadOnly()
                                extracted = true
                            }
                        }
                    }
                }
            }
            if (extracted) break
        }
        return if (extracted) libRoot else null
    }

    private fun runBootstrapIfNeeded(
        loader: ClassLoader,
        artifactPath: String,
        context: Context,
        bootstrapClasses: List<String>,
        bootstrapMethod: String,
    ) {
        if (bootstrapClasses.isEmpty()) return
        val key = "$artifactPath|${bootstrapClasses.joinToString(",")}|$bootstrapMethod"
        if (bootstrappedLoaders[key] == true) return
        val appCtx = context.applicationContext ?: context
        for (clsName in bootstrapClasses) {
            val cls = try {
                loader.loadClass(clsName)
            } catch (_: ClassNotFoundException) {
                continue
            }
            val mCtx = cls.methods.firstOrNull {
                it.name == bootstrapMethod &&
                    it.parameterTypes.size == 1 &&
                    it.parameterTypes[0].isAssignableFrom(appCtx.javaClass)
            } ?: cls.methods.firstOrNull {
                it.name == bootstrapMethod &&
                    it.parameterTypes.size == 1 &&
                    Context::class.java.isAssignableFrom(it.parameterTypes[0])
            }
            if (mCtx != null) {
                runCatching { mCtx.invoke(null, appCtx) }
                    .onFailure { Log.w("NativeBytecodeBridge", "bootstrap($clsName) skipped: ${formatError(it)}") }
                bootstrappedLoaders[key] = true
                return
            }
            val mEmpty = cls.methods.firstOrNull { it.name == bootstrapMethod && it.parameterTypes.isEmpty() }
            if (mEmpty != null) {
                runCatching { mEmpty.invoke(null) }
                    .onFailure { Log.w("NativeBytecodeBridge", "bootstrap($clsName) skipped: ${formatError(it)}") }
                bootstrappedLoaders[key] = true
                return
            }
        }
        bootstrappedLoaders[key] = true
    }

    private fun resolveTargetClass(loader: ClassLoader, candidates: List<String>): Class<*> {
        for (name in candidates) {
            try {
                return loader.loadClass(name)
            } catch (_: ClassNotFoundException) {
            }
        }
        throw ClassNotFoundException("Target class not found in: ${candidates.joinToString()}")
    }

    private fun tryInitInstance(cls: Class<*>, obj: Any, context: Context, ext: String) {
        val mCtxExt = cls.methods.firstOrNull {
            it.name == "init" &&
                it.parameterTypes.size == 2 &&
                Context::class.java.isAssignableFrom(it.parameterTypes[0])
        }
        if (mCtxExt != null) {
            mCtxExt.invoke(obj, context, ext)
            return
        }
        val mExt = cls.methods.firstOrNull { it.name == "init" && it.parameterTypes.size == 1 && it.parameterTypes[0] == String::class.java }
        if (mExt != null) {
            mExt.invoke(obj, ext)
            return
        }
        val mCtx = cls.methods.firstOrNull { it.name == "init" && it.parameterTypes.size == 1 && Context::class.java.isAssignableFrom(it.parameterTypes[0]) }
        if (mCtx != null) {
            mCtx.invoke(obj, context)
            return
        }
        cls.methods.firstOrNull { it.name == "init" && it.parameterTypes.isEmpty() }?.invoke(obj)
    }

    private fun findMatchingMethod(cls: Class<*>, name: String, argCount: Int): Method? {
        val key = "${cls.name}|$name|$argCount"
        methodCache[key]?.let { return it }
        val found = cls.methods.firstOrNull { it.name == name && it.parameterTypes.size == argCount }
            ?: cls.methods.firstOrNull { it.name == name }
        if (found != null) {
            if (methodCache.size > 512) methodCache.clear()
            methodCache[key] = found
        }
        return found
    }

    private fun convertArgs(paramTypes: Array<Class<*>>, args: List<Any?>): Array<Any?> {
        return Array(paramTypes.size) { idx ->
            val raw = if (idx < args.size) args[idx] else null
            val pt = paramTypes[idx]
            when {
                pt == String::class.java -> raw?.toString() ?: ""
                pt == Boolean::class.javaPrimitiveType || pt == Boolean::class.java ->
                    raw as? Boolean ?: (raw?.toString()?.lowercase() == "true")
                pt == Int::class.javaPrimitiveType || pt == Int::class.java ->
                    (raw as? Number)?.toInt() ?: raw?.toString()?.toIntOrNull() ?: 0
                pt == java.util.HashMap::class.java || pt == Map::class.java ->
                    if (raw is Map<*, *>) HashMap<Any?, Any?>(raw) else HashMap<Any?, Any?>()
                pt == List::class.java || pt == java.util.ArrayList::class.java ->
                    if (raw is List<*>) ArrayList<Any?>(raw) else ArrayList<Any?>()
                else -> raw
            }
        }
    }

    private fun sha256(s: String): String =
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
