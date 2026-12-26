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
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import java.util.zip.ZipFile

/**
 * 纯中立 Android 字节码/DEX 反射沙箱通道（零内置业务包名、类名或规则）。
 * 已拆离下载逻辑至 TvboxArtifactDownloader，具备有界安全级联 LRU、.no_so 哨兵标记与脱敏 [TvboxPerf] 日志。
 */
object NativeBytecodeBridge {
    private const val MAX_LOADERS = 6
    private const val MAX_INSTANCES = 32
    private const val NO_SO_SENTINEL = ".no_so"

    private class LoaderEntry(val key: String, val loader: DexClassLoader) {
        val activeCount = AtomicInteger(0)
        @Volatile var lastUsedAt: Long = System.currentTimeMillis()
        @Volatile var pinnedUntil: Long = 0L
    }

    private class InstanceEntry(val key: String, val loaderKey: String, val obj: Any) {
        @Volatile var lastUsedAt: Long = System.currentTimeMillis()
    }

    private val executor = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private val loaderLock = Any()
    private val classLoaders = ConcurrentHashMap<String, LoaderEntry>()
    private val bootstrappedLoaders = ConcurrentHashMap<String, Boolean>()
    private val instances = ConcurrentHashMap<String, InstanceEntry>()
    private val lastCredDigests = ConcurrentHashMap<String, String>()
    private val methodCache = ConcurrentHashMap<String, Method>()
    @Volatile private var threadGuardInstalled = false

    private fun installSpiderThreadGuard() {
        if (threadGuardInstalled) return
        synchronized(this) {
            if (threadGuardInstalled) return
            val previous = Thread.getDefaultUncaughtExceptionHandler()
            Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
                val isMain = thread == Looper.getMainLooper().thread
                val isDynamicLoaderThread = thread.contextClassLoader is DexClassLoader
                val hasSandboxFrame = generateSequence<Throwable>(throwable) { it.cause }.any { err ->
                    err is LinkageError || err.stackTrace.any { frame ->
                        val cls = frame.className
                        cls.startsWith("com.github.catvod.") || cls.startsWith("com.fongmi.") ||
                            cls.startsWith("com.tvbox.") || cls.startsWith("com.github.tvbox.") ||
                            cls.contains("NativeBytecodeBridge") || cls.contains("DexClassLoader")
                    }
                }
                if (!isMain && (isDynamicLoaderThread || hasSandboxFrame)) {
                    Log.e("NativeBytecodeBridge", "Intercepted uncaught error in sandbox thread=${thread.name}: ${formatError(throwable)}", throwable)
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
                "checkSupport" -> result.success(mapOf("supported" to true, "platform" to "android", "sdkInt" to Build.VERSION.SDK_INT))
                "getProxyPort" -> result.success(AndroidTvboxLocalProxy.ensureStarted())
                "invalidateCache" -> {
                    TvboxArtifactDownloader.invalidateAll()
                    AndroidTvboxCredentialSync.invalidateCache()
                    methodCache.clear()
                    result.success(mapOf("ok" to true))
                }
                "probeDeps" -> handleProbeDeps(context.applicationContext, call, result)
                "warmup" -> handleWarmup(context.applicationContext, call, result)
                "invoke" -> handleInvoke(context.applicationContext, call, result)
                else -> result.notImplemented()
            }
        }
        MethodChannel(messenger, "deepcloud/bytecode_reflect").setMethodCallHandler(handler)
        MethodChannel(messenger, "deepcloud/tvbox_jar").setMethodCallHandler(handler)
    }

    private fun handleProbeDeps(appCtx: Context, call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        val depJars = call.argument<List<String>>("depJars")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
        val download = call.argument<Boolean>("download") ?: false
        executor.execute {
            val futures = depJars.map { dep ->
                executor.submit<Map<String, Any?>> {
                    try {
                        val cached = TvboxArtifactDownloader.findCachedArtifact(appCtx, dep)
                        val file = cached ?: if (download) TvboxArtifactDownloader.ensureArtifactFile(appCtx, dep) else null
                        mapOf("url" to dep, "ready" to (file != null && file.isFile && file.length() > 0L), "size" to (file?.length() ?: 0L), "path" to (file?.absolutePath ?: ""))
                    } catch (t: Throwable) {
                        mapOf("url" to dep, "ready" to false, "error" to formatError(t))
                    }
                }
            }
            val items = futures.map { it.get() }
            main.post { result.success(mapOf("ok" to true, "items" to items)) }
        }
    }

    private fun handleWarmup(appCtx: Context, call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        val jarPath = call.argument<String>("jarPath")?.trim().orEmpty()
        val depJars = call.argument<List<String>>("depJars")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
        val classCandidates = call.argument<List<String>>("classCandidates")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
        if (jarPath.isEmpty()) {
            result.success(mapOf("ok" to false, "skipped" to true))
            return
        }
        executor.execute {
            val ok = runCatching {
                val (depFiles, file) = fetchAllArtifactsParallel(appCtx, jarPath, depJars, forceRetry = false)
                val dexPaths = (depFiles + file).joinToString(File.pathSeparator) { it.absolutePath }
                val entry = acquireLoader(appCtx, dexPaths, depFiles + file)
                try {
                    if (classCandidates.isNotEmpty()) {
                        runCatching { resolveTargetClass(entry.loader, classCandidates) }
                    }
                } finally {
                    entry.activeCount.decrementAndGet()
                    entry.lastUsedAt = System.currentTimeMillis()
                }
                true
            }.getOrDefault(false)
            main.post { result.success(mapOf("ok" to ok)) }
        }
    }

    private fun handleInvoke(appCtx: Context, call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        val jarPath = call.argument<String>("jarPath")?.trim().orEmpty()
        val depJars = call.argument<List<String>>("depJars")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
        val className = call.argument<String>("className")?.trim().orEmpty()
        val classCandidates = call.argument<List<String>>("classCandidates")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
        val method = call.argument<String>("method")?.trim().orEmpty()
        val ext = call.argument<String>("ext").orEmpty()
        val args = call.argument<List<Any?>>("args") ?: emptyList()
        val bootstrapClasses = call.argument<List<String>>("bootstrapClasses")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
        val bootstrapMethod = call.argument<String>("bootstrapMethod")?.trim().orEmpty().ifEmpty { "init" }
        val driveCredentials = call.argument<Map<*, *>>("driveCredentials") ?: emptyMap<Any, Any>()
        val resetInstance = call.argument<Boolean>("resetInstance") ?: false
        val forceRetry = call.argument<Boolean>("forceRetry") ?: false
        val candidates = (classCandidates + listOf(className)).filter { it.isNotEmpty() }.distinct()
        executor.execute {
            val t0 = System.currentTimeMillis()
            val response = try {
                val out = invokeArtifact(appCtx, jarPath, depJars, candidates, method, ext, args, bootstrapClasses, bootstrapMethod, driveCredentials, resetInstance, forceRetry, t0)
                mapOf("ok" to true, "data" to out)
            } catch (t: Throwable) {
                Log.e("NativeBytecodeBridge", "invoke failed: $method (${candidates.firstOrNull()})", t)
                mapOf("ok" to false, "error" to formatError(t))
            }
            main.post { result.success(response) }
        }
    }

    private fun fetchAllArtifactsParallel(
        context: Context,
        rawArtifact: String,
        depJars: List<String>,
        forceRetry: Boolean,
    ): Pair<List<File>, File> {
        val distinctDeps = depJars.distinct()
        val mainFuture = executor.submit<File> { TvboxArtifactDownloader.ensureArtifactFile(context, rawArtifact, forceRetry) }
        val depFutures = distinctDeps.map { dep ->
            executor.submit<File?> {
                runCatching { TvboxArtifactDownloader.ensureArtifactFile(context, dep, forceRetry) }
                    .onFailure { Log.w("NativeBytecodeBridge", "optional depJar skipped ($dep): ${formatError(it)}") }
                    .getOrNull()
            }
        }
        val mainFile = try {
            mainFuture.get()
        } catch (e: java.util.concurrent.ExecutionException) {
            throw (e.cause ?: e)
        }
        val depFiles = depFutures.mapNotNull { runCatching { it.get() }.getOrNull() }
        return depFiles to mainFile
    }

    private fun invokeArtifact(
        context: Context,
        rawArtifact: String,
        depJars: List<String>,
        classCandidates: List<String>,
        methodName: String,
        ext: String,
        args: List<Any?>,
        bootstrapClasses: List<String>,
        bootstrapMethod: String,
        driveCredentials: Map<*, *>,
        resetInstance: Boolean,
        forceRetry: Boolean,
        t0: Long,
    ): Any? {
        require(rawArtifact.isNotEmpty() && classCandidates.isNotEmpty() && methodName.isNotEmpty()) {
            "jarPath, classCandidates/className, method are required"
        }
        AndroidTvboxLocalProxy.ensureStarted()
        val credDigest = AndroidTvboxCredentialSync.sync(context, driveCredentials)
        val dlStart = System.currentTimeMillis()
        val (depFiles, file) = fetchAllArtifactsParallel(context, rawArtifact, depJars, forceRetry)
        val downloadMs = System.currentTimeMillis() - dlStart
        val dexPaths = (depFiles + file).joinToString(File.pathSeparator) { it.absolutePath }
        val prevDigest = lastCredDigests.put(dexPaths, credDigest)
        val shouldReset = resetInstance || (prevDigest != null && prevDigest != credDigest)

        val loaderEntry = acquireLoader(context, dexPaths, depFiles + file)
        try {
            val loader = loaderEntry.loader
            val sandboxCtx = SandboxApplication(context, loader)
            synchronized(loader) {
                if (shouldReset) {
                    instances.keys.removeAll { it.startsWith("$dexPaths|") }
                    bootstrappedLoaders.keys.removeAll { it.startsWith("$dexPaths|") }
                }
                runBootstrapIfNeeded(loader, dexPaths, sandboxCtx, bootstrapClasses, bootstrapMethod)
            }
            val instanceKey = "$dexPaths|${classCandidates.joinToString(",")}|$ext"
            val instEntry = getOrCreateInstance(loader, dexPaths, instanceKey, classCandidates, sandboxCtx, ext)
            instEntry.lastUsedAt = System.currentTimeMillis()
            val instance = instEntry.obj
            AndroidTvboxLocalProxy.registerHolder(loader, instance)
            if (methodName == "init") return true

            val cls = instance.javaClass
            val targetMethod = findMatchingMethod(cls, methodName, args.size)
                ?: throw NoSuchMethodException("${cls.name}.$methodName(${args.size} args)")
            val invStart = System.currentTimeMillis()
            val out = targetMethod.invoke(instance, *convertArgs(targetMethod.parameterTypes, args))
            val invokeMs = System.currentTimeMillis() - invStart
            if (methodName == "playerContent") {
                loaderEntry.pinnedUntil = System.currentTimeMillis() + 300_000L
            }
            Log.d("TvboxPerf", "stage=$methodName runtime=android cacheHit=${downloadMs < 20} downloadMs=$downloadMs invokeMs=$invokeMs totalMs=${System.currentTimeMillis() - t0}")
            return out
        } finally {
            loaderEntry.lastUsedAt = System.currentTimeMillis()
            loaderEntry.activeCount.decrementAndGet()
        }
    }

    private fun acquireLoader(context: Context, dexPaths: String, archives: List<File>): LoaderEntry {
        synchronized(loaderLock) {
            classLoaders[dexPaths]?.let {
                it.lastUsedAt = System.currentTimeMillis()
                it.activeCount.incrementAndGet()
                return it
            }
            evictLruLoadersLocked()
            val optDir = File(context.codeCacheDir, "dc_dex_opt").apply { mkdirs() }
            val libDir = extractNativeLibs(context, archives, TvboxArtifactDownloader.sha256(dexPaths))
            val entry = LoaderEntry(dexPaths, DexClassLoader(dexPaths, optDir.absolutePath, libDir?.absolutePath, context.classLoader))
            entry.activeCount.incrementAndGet()
            classLoaders[dexPaths] = entry
            return entry
        }
    }

    private fun evictLruLoadersLocked() {
        val now = System.currentTimeMillis()
        while (classLoaders.size >= MAX_LOADERS) {
            val victim = classLoaders.values
                .filter { it.activeCount.get() == 0 && it.pinnedUntil <= now }
                .minByOrNull { it.lastUsedAt } ?: break
            classLoaders.remove(victim.key)
            instances.values.removeAll { it.loaderKey == victim.key }
            bootstrappedLoaders.keys.removeAll { it.startsWith("${victim.key}|") }
            methodCache.keys.removeAll { key -> methodCache[key]?.declaringClass?.classLoader === victim.loader }
            AndroidTvboxLocalProxy.evictByLoader(victim.loader)
        }
    }

    private fun getOrCreateInstance(
        loader: ClassLoader,
        loaderKey: String,
        instanceKey: String,
        candidates: List<String>,
        ctx: Context,
        ext: String,
    ): InstanceEntry {
        instances[instanceKey]?.let { return it }
        return synchronized(loader) {
            instances[instanceKey] ?: run {
                while (instances.size >= MAX_INSTANCES) {
                    val victim = instances.values.minByOrNull { it.lastUsedAt } ?: break
                    instances.remove(victim.key)
                }
                val cls = resolveTargetClass(loader, candidates)
                val obj = cls.getDeclaredConstructor().newInstance()
                tryInitInstance(cls, obj, ctx, ext)
                val created = InstanceEntry(instanceKey, loaderKey, obj)
                instances[instanceKey] = created
                created
            }
        }
    }

    private fun extractNativeLibs(context: Context, archives: List<File>, key: String): File? {
        val libRoot = File(context.codeCacheDir, "dc_dex_libs/$key")
        val noSoMark = File(libRoot, NO_SO_SENTINEL)
        if (noSoMark.isFile) return null
        if (libRoot.isDirectory && (libRoot.listFiles()?.any { it.name.endsWith(".so") } == true)) return libRoot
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
                                zip.getInputStream(entry).use { inp -> FileOutputStream(outFile).use { out -> inp.copyTo(out) } }
                                outFile.setReadOnly()
                                extracted = true
                            }
                        }
                    }
                }
            }
            if (extracted) break
        }
        if (!extracted) {
            runCatching {
                libRoot.mkdirs()
                noSoMark.writeText("0")
            }
            return null
        }
        return libRoot
    }

    private fun runBootstrapIfNeeded(loader: ClassLoader, artifactPath: String, context: Context, bootstrapClasses: List<String>, bootstrapMethod: String) {
        if (bootstrapClasses.isEmpty()) return
        val key = "$artifactPath|${bootstrapClasses.joinToString(",")}|$bootstrapMethod"
        if (bootstrappedLoaders[key] == true) return
        val appCtx = context.applicationContext ?: context
        for (clsName in bootstrapClasses) {
            val cls = try { loader.loadClass(clsName) } catch (_: ClassNotFoundException) { continue }
            val mCtx = cls.methods.firstOrNull { it.name == bootstrapMethod && it.parameterTypes.size == 1 && it.parameterTypes[0].isAssignableFrom(appCtx.javaClass) }
                ?: cls.methods.firstOrNull { it.name == bootstrapMethod && it.parameterTypes.size == 1 && Context::class.java.isAssignableFrom(it.parameterTypes[0]) }
            if (mCtx != null) {
                runCatching { mCtx.invoke(null, appCtx) }.onFailure { Log.w("NativeBytecodeBridge", "bootstrap($clsName) skipped: ${formatError(it)}") }
                bootstrappedLoaders[key] = true
                return
            }
            val mEmpty = cls.methods.firstOrNull { it.name == bootstrapMethod && it.parameterTypes.isEmpty() }
            if (mEmpty != null) {
                runCatching { mEmpty.invoke(null) }.onFailure { Log.w("NativeBytecodeBridge", "bootstrap($clsName) skipped: ${formatError(it)}") }
                bootstrappedLoaders[key] = true
                return
            }
        }
        bootstrappedLoaders[key] = true
    }

    private fun resolveTargetClass(loader: ClassLoader, candidates: List<String>): Class<*> {
        for (name in candidates) {
            try { return loader.loadClass(name) } catch (_: ClassNotFoundException) {}
        }
        throw ClassNotFoundException("Target class not found in: ${candidates.joinToString()}")
    }

    private fun tryInitInstance(cls: Class<*>, obj: Any, context: Context, ext: String) {
        cls.methods.firstOrNull { it.name == "init" && it.parameterTypes.size == 2 && Context::class.java.isAssignableFrom(it.parameterTypes[0]) }?.let { it.invoke(obj, context, ext); return }
        cls.methods.firstOrNull { it.name == "init" && it.parameterTypes.size == 1 && it.parameterTypes[0] == String::class.java }?.let { it.invoke(obj, ext); return }
        cls.methods.firstOrNull { it.name == "init" && it.parameterTypes.size == 1 && Context::class.java.isAssignableFrom(it.parameterTypes[0]) }?.let { it.invoke(obj, context); return }
        cls.methods.firstOrNull { it.name == "init" && it.parameterTypes.isEmpty() }?.invoke(obj)
    }

    private fun findMatchingMethod(cls: Class<*>, name: String, argCount: Int): Method? {
        val key = "${cls.name}|$name|$argCount"
        methodCache[key]?.let { return it }
        val found = cls.methods.firstOrNull { it.name == name && it.parameterTypes.size == argCount } ?: cls.methods.firstOrNull { it.name == name }
        if (found != null) {
            if (methodCache.size > 512) methodCache.clear()
            methodCache[key] = found
        }
        return found
    }

    private fun convertArgs(paramTypes: Array<Class<*>>, args: List<Any?>): Array<Any?> =
        Array(paramTypes.size) { idx ->
            val raw = if (idx < args.size) args[idx] else null
            val pt = paramTypes[idx]
            when {
                pt == String::class.java -> raw?.toString() ?: ""
                pt == Boolean::class.javaPrimitiveType || pt == Boolean::class.java -> raw as? Boolean ?: (raw?.toString()?.lowercase() == "true")
                pt == Int::class.javaPrimitiveType || pt == Int::class.java -> (raw as? Number)?.toInt() ?: raw?.toString()?.toIntOrNull() ?: 0
                pt == java.util.HashMap::class.java || pt == Map::class.java -> if (raw is Map<*, *>) HashMap<Any?, Any?>(raw) else HashMap<Any?, Any?>()
                pt == List::class.java || pt == java.util.ArrayList::class.java -> if (raw is List<*>) ArrayList<Any?>(raw) else ArrayList<Any?>()
                else -> raw
            }
        }

    private fun formatError(t: Throwable): String {
        val cause = t.cause ?: t
        val msg = cause.message ?: t.message
        if (cause is IllegalArgumentException && !msg.isNullOrBlank()) return msg
        return "${cause.javaClass.simpleName}: ${msg ?: "unknown"}"
    }
}
