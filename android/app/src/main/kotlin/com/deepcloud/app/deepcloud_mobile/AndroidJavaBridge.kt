package com.deepcloud.app.deepcloud_mobile

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.deepcloud.app.deepcloud_mobile.java.JavaReflectionSession
import dalvik.system.DexClassLoader
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

/** Optional native bridge. Flutter workers supply the synchronous facade. */
object AndroidJavaBridge {
    private data class Session(val root: File, val reflection: JavaReflectionSession, val enhanced: Boolean)
    private val sessions = LinkedHashMap<String, Session>(16, 0.75f, true)
    private val executor = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    fun registerWith(messenger: BinaryMessenger, context: Context) {
        channel = MethodChannel(messenger, "deepcloud/native_java").apply {
            setMethodCallHandler { call, result ->
                executor.execute {
                    val response = try {
                        val id = call.argument<String>("session") ?: error("Missing Java session")
                        if (call.method == "close") {
                            val removed = synchronized(sessions) { sessions.remove(id) }
                            removed?.let { synchronized(it) { it.reflection.close() } }
                            null
                        } else {
                            require(call.method == "invoke") { "Unknown native Java method" }
                            val request = call.argument<Map<String, Any?>>("request") ?: error("Missing Java request")
                            val op = request["op"]
                            val enhanced = call.argument<Boolean>("enhanced") == true
                            val rootArg = call.argument<String>("root")
                            val session = synchronized(sessions) {
                                sessions[id] ?: createSession(context, id, rootArg, enhanced)
                            }
                            require(session.enhanced == enhanced) { "Java session mode changed" }
                            require(session.root == File(rootArg ?: error("Rule root is required")).canonicalFile) { "Java session root changed" }
                            val value = if (op == "capabilities") {
                                // Exercise reflection, rather than infer readiness from Platform.isAndroid.
                                Class.forName("java.lang.String").getMethod("valueOf", Int::class.javaPrimitiveType).invoke(null, 1)
                                mapOf(
                                    "androidRuntime" to true,
                                    "nativeClassBridge" to true,
                                    "dexExecution" to true,
                                    "nativeJavaEnhancement" to session.enhanced,
                                    "rhinoEnhancement" to (session.enhanced && com.deepcloud.app.deepcloud_mobile.java.RhinoJavaEnhancer.isAvailable()),
                                )
                            } else {
                                synchronized(session) {
                                    if (op == "load" && !request["path"].toString().let { it == "null" || it.isEmpty() }) {
                                        session.reflection.setLoader(loadDex(context, session.root, request["path"].toString()))
                                    }
                                    session.reflection.execute(request)
                                }
                            }
                            mapOf("ok" to true, "value" to value)
                        }
                    } catch (error: Throwable) {
                        val failure = mutableMapOf<String, Any?>("ok" to false, "error" to (error.cause?.message ?: error.message ?: error.javaClass.name))
                        if (call.argument<Boolean>("enhanced") == true) failure["javaError"] = com.deepcloud.hiker.NativeJavaSupport.error(error)
                        failure
                    }
                    main.post { result.success(response) }
                }
            }
        }
    }

    private fun createSession(context: Context, id: String, path: String?, enhanced: Boolean): Session {
        while (sessions.size >= 32) {
            val oldestKey = sessions.keys.firstOrNull() ?: break
            sessions.remove(oldestKey)?.reflection?.close()
        }
        val root = File(path ?: error("Rule file root is required")).canonicalFile
        val appRoot = context.filesDir.parentFile!!.canonicalFile
        require(root.path.startsWith(appRoot.path + File.separator)) { "Rule root must be app-private" }
        root.mkdirs()
        return Session(root, JavaReflectionSession(context.classLoader, enhanced).apply { setCacheDir(context.cacheDir) }, enhanced).also { sessions[id] = it }
    }

    private fun loadDex(context: Context, root: File, raw: String): ClassLoader {
        val clean = raw.removePrefix("hiker://files/")
        val source = (if (raw.startsWith("file://")) File(java.net.URI(raw)) else if (File(clean).isAbsolute) File(clean) else File(root, clean)).canonicalFile
        require(source.path.startsWith(root.path + File.separator)) { "DEX path escapes rule sandbox" }
        require(source.isFile && source.length() in 1..(16 * 1024 * 1024).toLong()) { "Invalid DEX file size" }
        require(source.extension.lowercase() in setOf("dex", "jar", "apk", "zip")) { "Unsupported Java artifact" }
        val bytes = source.readBytes()
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        val directory = File(context.codeCacheDir, "hiker-java").apply { mkdirs() }
        val target = File(directory, "$digest.${source.extension.lowercase()}")
        val requiresReadOnly = Build.VERSION.SDK_INT >= 34
        if (target.exists()) {
            val validCache = runCatching {
                MessageDigest.getInstance("SHA-256").digest(target.readBytes())
                    .contentEquals(MessageDigest.getInstance("SHA-256").digest(bytes))
            }.getOrDefault(false)
            if (!validCache) {
                runCatching { target.setWritable(true) }
                target.delete()
            }
        }
        if (!target.exists()) {
            FileOutputStream(target).use { output ->
                if (requiresReadOnly) {
                    check(target.setReadOnly()) { "Cannot mark DEX read-only" }
                } else {
                    runCatching { target.setReadOnly() }
                }
                output.write(bytes)
            }
        } else if (requiresReadOnly) {
            check(target.setReadOnly()) { "Cannot mark DEX read-only" }
        } else {
            runCatching { target.setReadOnly() }
        }
        return DexClassLoader(target.path, directory.path, null, context.classLoader)
    }

    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        executor.execute {
            val snapshot = synchronized(sessions) {
                sessions.values.toList().also { sessions.clear() }
            }
            snapshot.forEach { synchronized(it) { it.reflection.close() } }
        }
    }
}
