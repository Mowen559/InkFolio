package com.deepcloud.app.deepcloud_mobile.tvbox

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/**
 * Android 端 TVBox JAR 蜘蛛原生网盘凭据多通道同步器。
 *
 * 严格遵循提供方隔离原则：仅同步当前作用域传入的 [rawCredentials]（按 provider 裁剪），
 * 曾由宿主托管但本次未传入的 provider 会自动清理，绝不覆盖用户手工写入的非托管字段，
 * 且绝不在日志中输出任何明文凭据。
 */
internal object AndroidTvboxCredentialSync {
    private const val WEX_PREFS = "NewWexFnw_preferences"
    private const val MANAGED_PREFS = "deepcloud_tvbox_managed_creds"
    private const val MANAGED_PROVIDERS_KEY = "__managed_providers__"

    private val prefKeysByProvider = mapOf(
        "quark" to listOf("Wex_quark_cookie"),
        "uc" to listOf("Wex_ucpan_cookie"),
        "baidu" to listOf("Wex_baidu_cookie"),
        "115" to listOf("Wex_pan115_cookie", "Wex_115_cookie", "115_cookie", "cookie_115", "pan115_cookie"),
        "thunder" to listOf("thunderCfg", "Wex_thunder_token"),
        "guangya" to listOf("Wex_GuangYa_Cache", "Wex_guangya_token"),
        "tianyi" to listOf("Wex_pan189_cookie"),
        "pan123" to listOf("Wex_123_Login"),
        "bili" to listOf("Wex_bili_cookie"),
        "aliyun" to listOf("Wex_ali_token", "Wex_alipan_token"),
    )

    private val rawFileNamesByProvider = mapOf(
        "quark" to listOf(".quarkcookie", "quark_cookie.txt"),
        "uc" to listOf(".ucpancookie", "uc_cookie.txt"),
        "baidu" to listOf(".baiducookie", "baidu_cookie.txt", "baidu.txt"),
        "115" to listOf(".115cookie", "115_cookie.txt", "115.txt"),
        "thunder" to listOf(
            ".xunleitoken",
            ".xunleicookie",
            "xunlei_token.txt",
            "xunlei_cookie.txt",
            "xunlei.txt",
            ".thundertoken",
            "thunder_token.txt",
        ),
        "guangya" to listOf(".guangyatoken", ".guangyacookie", "guangya_token.txt", "guangya_cookie.txt", "guangya.txt"),
        "bili" to listOf("bili_cookie.txt", ".bilicookie"),
        "tianyi" to listOf(".189cookie", "pan189_cookie.txt"),
        "pan123" to listOf(".123token", "pan123_token.txt"),
        "aliyun" to listOf("ali_token.txt", "alipan_token.txt"),
    )

    private val pizazzFileNamesByProvider = mapOf(
        "quark" to "quark_cookie.txt",
        "uc" to "uc_cookie.txt",
        "baidu" to "baidu.txt",
        "aliyun" to "aliyun.txt",
        "thunder" to "xunlei_cookie.txt",
        "guangya" to "guangya_token.txt",
        "115" to "115.txt",
    )

    @Volatile
    private var lastSyncedDigest: String? = null

    @Synchronized
    fun invalidateCache() {
        lastSyncedDigest = null
    }

    @Synchronized
    fun sync(context: Context, rawCredentials: Map<*, *>): String {
        val normalized = normalizeCredentials(rawCredentials)
        val nextDigest = digestOf(normalized)
        val spiderCacheDir = File(context.cacheDir, "dc_spider_cache")
        if (lastSyncedDigest == nextDigest && spiderCacheDir.isDirectory) {
            return nextDigest
        }
        spiderCacheDir.mkdirs()
        runCatching {
            System.setProperty("tvbox.spiderCacheDir", spiderCacheDir.absolutePath)
            System.setProperty("java.io.tmpdir", context.cacheDir.absolutePath)
        }

        val managedPrefs = context.getSharedPreferences(MANAGED_PREFS, Context.MODE_PRIVATE)
        val managedEdit = managedPrefs.edit()
        val prevManaged = managedPrefs.getStringSet(MANAGED_PROVIDERS_KEY, emptySet())?.toSet().orEmpty()
        val activeProviders = normalized.keys.toSet()

        syncWexPrefs(context, normalized, prevManaged, managedPrefs, managedEdit)
        syncRawFileChannels(context, spiderCacheDir, normalized, prevManaged, managedPrefs, managedEdit)
        syncPizazzChannel(context, normalized, prevManaged, managedPrefs, managedEdit)

        managedEdit.putStringSet(MANAGED_PROVIDERS_KEY, activeProviders)
        managedEdit.apply()

        lastSyncedDigest = nextDigest
        return nextDigest
    }

    private fun normalizeCredentials(raw: Map<*, *>): Map<String, String> {
        val out = linkedMapOf<String, String>()
        raw.forEach { (k, v) ->
            val canon = canonicalProvider(k?.toString().orEmpty())
            val secret = v?.toString()?.trim().orEmpty()
            if (canon.isNotEmpty() && secret.isNotEmpty()) {
                out[canon] = secret
            }
        }
        return out
    }

    private fun canonicalProvider(raw: String): String = when (raw.trim().lowercase()) {
        "quark" -> "quark"
        "uc", "ucpan" -> "uc"
        "baidu", "bd" -> "baidu"
        "alipan", "aliyun", "ali" -> "aliyun"
        "thunder", "xunlei" -> "thunder"
        "pan115", "115" -> "115"
        "tianyi", "pan189", "189" -> "tianyi"
        "pan123", "123" -> "pan123"
        "bili", "bilibili" -> "bili"
        "guangya" -> "guangya"
        else -> ""
    }

    private fun syncWexPrefs(
        context: Context,
        creds: Map<String, String>,
        prevManaged: Set<String>,
        managedPrefs: android.content.SharedPreferences,
        managedEdit: android.content.SharedPreferences.Editor,
    ) {
        runCatching {
            val prefs = context.getSharedPreferences(WEX_PREFS, Context.MODE_PRIVATE)
            val edit = prefs.edit()
            var changed = false
            for ((provider, keys) in prefKeysByProvider) {
                val raw = creds[provider].orEmpty()
                for (prefKey in keys) {
                    val trackKey = "pref:$prefKey"
                    val curVal = prefs.getString(prefKey, null)
                    val prevHash = managedPrefs.getString(trackKey, null)
                    if (raw.isNotEmpty()) {
                        val nextVal = formatWexPrefValue(prefKey, raw)
                        val canWrite = curVal.isNullOrEmpty() || (prevHash != null && sha256(curVal) == prevHash)
                        if (canWrite && curVal != nextVal) {
                            edit.putString(prefKey, nextVal)
                            changed = true
                        }
                        if (canWrite) {
                            managedEdit.putString(trackKey, sha256(nextVal))
                        }
                    } else if (prevManaged.contains(provider) && prevHash != null) {
                        if (curVal != null && sha256(curVal) == prevHash) {
                            edit.remove(prefKey)
                            changed = true
                        }
                        managedEdit.remove(trackKey)
                    }
                }
            }
            if (creds.isNotEmpty() && prefs.getString("pan.thread_proxy_mode", null) != "java") {
                edit.putString("pan.thread_proxy_mode", "java")
                changed = true
            }
            if (changed) edit.apply()
        }
    }

    private fun syncRawFileChannels(
        context: Context,
        spiderCacheDir: File,
        creds: Map<String, String>,
        prevManaged: Set<String>,
        managedPrefs: android.content.SharedPreferences,
        managedEdit: android.content.SharedPreferences.Editor,
    ) {
        val tvRoots = linkedSetOf<File>().apply {
            context.filesDir?.let { f ->
                add(File(f, "TV"))
                add(File(f, "files/TV"))
                add(File(f, "TVBox"))
            }
            runCatching { add(context.getDir("TV", Context.MODE_PRIVATE)) }
            runCatching { add(File(context.dataDir, "files/TV")) }
            add(File(context.cacheDir, "TVBox"))
            add(File(context.cacheDir, "files/TV"))
            context.getExternalFilesDir(null)?.let {
                add(File(it, "TVBox"))
                add(File(it, "TV"))
            }
            add(File(spiderCacheDir, "files/TV"))
        }
        val aowuRoots = linkedSetOf<File>().apply {
            add(File(spiderCacheDir, "files/aowu"))
            context.filesDir?.let { add(File(it, "aowu")) }
            add(File(context.cacheDir, "files/aowu"))
        }

        for ((provider, names) in rawFileNamesByProvider) {
            val value = creds[provider].orEmpty()
            for (root in tvRoots) {
                for (name in names) {
                    writeOrClearManagedFile(File(root, name), provider, value, prevManaged, managedPrefs, managedEdit)
                }
            }
            for (root in aowuRoots) {
                for (name in names) {
                    writeOrClearManagedFile(File(root, name), provider, value, prevManaged, managedPrefs, managedEdit)
                }
                val authJson = if (value.isNotEmpty()) {
                    JSONObject().put("cookie", value).put("value", value).toString()
                } else {
                    ""
                }
                writeOrClearManagedFile(File(root, "$provider.auth"), provider, authJson, prevManaged, managedPrefs, managedEdit)
            }
        }
    }

    private fun syncPizazzChannel(
        context: Context,
        creds: Map<String, String>,
        prevManaged: Set<String>,
        managedPrefs: android.content.SharedPreferences,
        managedEdit: android.content.SharedPreferences.Editor,
    ) {
        val dirs = linkedSetOf<File>().apply {
            add(File(context.cacheDir, "tvbox-ext/TVBox"))
            context.filesDir?.let { add(File(it, "tvbox-ext/TVBox")) }
            context.getExternalFilesDir(null)?.let { add(File(it, "TVBox")) }
        }
        for (dir in dirs) {
            for ((provider, name) in pizazzFileNamesByProvider) {
                val value = creds[provider].orEmpty()
                val file = File(dir, name)
                val nextJson = if (value.isNotEmpty()) {
                    val obj = if (file.exists()) runCatching { JSONObject(file.readText()) }.getOrElse { JSONObject() } else JSONObject()
                    obj.put("cookie", value)
                    if (obj.optString("nickname").isEmpty()) obj.put("nickname", "DeepCloud")
                    if (obj.optString("member_type").isEmpty()) obj.put("member_type", "1")
                    obj.toString()
                } else {
                    ""
                }
                writeOrClearManagedFile(file, provider, nextJson, prevManaged, managedPrefs, managedEdit)
            }
        }
    }

    private fun writeOrClearManagedFile(
        file: File,
        provider: String,
        content: String,
        prevManaged: Set<String>,
        managedPrefs: android.content.SharedPreferences,
        managedEdit: android.content.SharedPreferences.Editor,
    ) {
        runCatching {
            val trackKey = "file:${file.absolutePath}"
            val prevHash = managedPrefs.getString(trackKey, null)
            val existing = if (file.isFile) runCatching { file.readText() }.getOrNull() else null
            if (content.isNotEmpty()) {
                val canWrite = existing.isNullOrEmpty() || (prevHash != null && sha256(existing) == prevHash)
                if (canWrite) {
                    if (existing != content) {
                        file.parentFile?.mkdirs()
                        file.writeText(content)
                    }
                    managedEdit.putString(trackKey, sha256(content))
                }
            } else if (prevManaged.contains(provider) && prevHash != null) {
                if (existing != null && sha256(existing) == prevHash) {
                    file.delete()
                }
                managedEdit.remove(trackKey)
            }
        }
    }

    private fun formatWexPrefValue(prefKey: String, raw: String): String {
        val trimmed = raw.trim()
        if (prefKey == "Wex_GuangYa_Cache") {
            val obj = if (trimmed.startsWith("{")) runCatching { JSONObject(trimmed) }.getOrNull() else null
            return JSONObject().apply {
                put("token_type", obj?.optString("token_type")?.ifEmpty { obj.optString("tokenType") }?.ifEmpty { "Bearer" } ?: "Bearer")
                put("access_token", obj?.optString("access_token")?.ifEmpty { obj.optString("accessToken") } ?: "")
                put("refresh_token", obj?.optString("refresh_token")?.ifEmpty { obj.optString("refreshToken") } ?: trimmed)
            }.toString()
        }
        if (prefKey == "thunderCfg") {
            val obj = if (trimmed.startsWith("{")) runCatching { JSONObject(trimmed) }.getOrNull() else null
            val resp = obj?.optJSONObject("token_resp") ?: obj
            return JSONObject().apply {
                put("accessToken", resp?.optString("accessToken")?.ifEmpty { resp.optString("access_token") } ?: "")
                put("refreshToken", resp?.optString("refreshToken")?.ifEmpty { resp.optString("refresh_token") } ?: trimmed)
                put("tokenType", resp?.optString("tokenType")?.ifEmpty { resp.optString("token_type") }?.ifEmpty { "Bearer" } ?: "Bearer")
                put("userId", resp?.optString("userId")?.ifEmpty { resp.optString("sub") } ?: "")
            }.toString()
        }
        return trimmed
    }

    private fun digestOf(creds: Map<String, String>): String {
        if (creds.isEmpty()) return ""
        val joined = creds.keys.sorted().joinToString("|") { "$it:${creds[it]}" }
        return sha256(joined)
    }

    private fun sha256(s: String): String =
        MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
}
