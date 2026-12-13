package com.deepcloud.app.deepcloud_mobile.tvbox

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/**
 * 纯中立 Android 沙箱 Application 包装器：
 * 隔离 ClassLoader 并在诊断模式下仅记录 SharedPreferences 名称/键名与沙箱文件名（绝不输出凭据值）。
 */
internal class SandboxApplication(
    base: Context,
    private val customLoader: ClassLoader,
) : Application() {
    init {
        attachBaseContext(base)
    }

    override fun getClassLoader(): ClassLoader = customLoader

    override fun getApplicationContext(): Context = this

    override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences {
        val prefName = name.orEmpty()
        Log.i("NativeBytecodeBridge", "sp.open name=$prefName")
        val delegate = super.getSharedPreferences(name, mode)
        return LoggingSharedPreferences(prefName, delegate)
    }

    override fun openFileInput(name: String?): FileInputStream {
        Log.i("NativeBytecodeBridge", "ctx.openFileInput name=${name.orEmpty()}")
        return super.openFileInput(name)
    }

    override fun openFileOutput(name: String?, mode: Int): FileOutputStream {
        Log.i("NativeBytecodeBridge", "ctx.openFileOutput name=${name.orEmpty()}")
        return super.openFileOutput(name, mode)
    }

    override fun getExternalFilesDir(type: String?): File? {
        val dir = super.getExternalFilesDir(type)
        Log.i("NativeBytecodeBridge", "ctx.externalFilesDir type=${type.orEmpty()} exists=${dir?.exists() == true}")
        return dir
    }

    private class LoggingSharedPreferences(
        private val prefName: String,
        private val delegate: SharedPreferences,
    ) : SharedPreferences {
        override fun getAll(): MutableMap<String, *> {
            val all = delegate.all
            Log.i("NativeBytecodeBridge", "sp.getAll name=$prefName keys=${all.keys.take(20)}")
            return all
        }

        override fun getString(key: String?, defValue: String?): String? {
            val v = delegate.getString(key, defValue)
            Log.i("NativeBytecodeBridge", "sp.getString name=$prefName key=${key.orEmpty()} hasVal=${!v.isNullOrEmpty()}")
            return v
        }

        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? {
            val v = delegate.getStringSet(key, defValues)
            Log.i("NativeBytecodeBridge", "sp.getStringSet name=$prefName key=${key.orEmpty()} hasVal=${!v.isNullOrEmpty()}")
            return v
        }

        override fun getInt(key: String?, defValue: Int): Int = delegate.getInt(key, defValue)
        override fun getLong(key: String?, defValue: Long): Long = delegate.getLong(key, defValue)
        override fun getFloat(key: String?, defValue: Float): Float = delegate.getFloat(key, defValue)
        override fun getBoolean(key: String?, defValue: Boolean): Boolean = delegate.getBoolean(key, defValue)

        override fun contains(key: String?): Boolean {
            val hit = delegate.contains(key)
            Log.i("NativeBytecodeBridge", "sp.contains name=$prefName key=${key.orEmpty()} hit=$hit")
            return hit
        }

        override fun edit(): SharedPreferences.Editor = LoggingEditor(prefName, delegate.edit())

        override fun registerOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) = delegate.registerOnSharedPreferenceChangeListener(listener)

        override fun unregisterOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) = delegate.unregisterOnSharedPreferenceChangeListener(listener)
    }

    private class LoggingEditor(
        private val prefName: String,
        private val delegate: SharedPreferences.Editor,
    ) : SharedPreferences.Editor by delegate {
        override fun putString(key: String?, value: String?): SharedPreferences.Editor {
            Log.i("NativeBytecodeBridge", "sp.putString name=$prefName key=${key.orEmpty()} len=${value?.length ?: 0}")
            delegate.putString(key, value)
            return this
        }
    }
}
