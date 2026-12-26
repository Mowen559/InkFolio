package com.deepcloud.app.deepcloud_mobile.java;

import org.mozilla.javascript.Context;
import org.mozilla.javascript.ContextFactory;
import org.mozilla.javascript.Function;
import org.mozilla.javascript.GeneratedClassLoader;
import org.mozilla.javascript.ImporterTopLevel;
import org.mozilla.javascript.NativeArray;
import org.mozilla.javascript.NativeObject;
import org.mozilla.javascript.Script;
import org.mozilla.javascript.Scriptable;
import org.mozilla.javascript.ScriptableObject;
import org.mozilla.javascript.Wrapper;

import java.io.File;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * 轻量纯 Java Rhino 兼容增强执行器：
 * 不内置任何海阔业务/网络/DOM 逻辑，仅向 QuickJS 提供原生 Java 片段执行、
 * `javax.crypto`/`BigInteger`/`.dex`/`JavaAdapter` 批量求值、脚本预编译缓存与 `__javaRef` 句柄返回。
 */
public final class RhinoJavaEnhancer {
    private static final long DEFAULT_TIMEOUT_MS = 20_000L;
    private static final int MAX_COMPILED_SCRIPTS = 64;
    private static final int MAX_CACHE_SCRIPT_LEN = 32_768;
    private static final ThreadLocal<Long> DEADLINE_MS = new ThreadLocal<>();
    private static final ConcurrentHashMap<String, ContextFactory> FACTORIES = new ConcurrentHashMap<>();
    private static final Map<String, Script> SCRIPT_CACHE = Collections.synchronizedMap(
            new LinkedHashMap<String, Script>(64, 0.75f, true) {
                @Override
                protected boolean removeEldestEntry(Map.Entry<String, Script> eldest) {
                    return size() > MAX_COMPILED_SCRIPTS;
                }
            }
    );

    private RhinoJavaEnhancer() {}

    public static boolean isAvailable() {
        try {
            Class.forName("org.mozilla.javascript.Context", false, RhinoJavaEnhancer.class.getClassLoader());
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static final class WatchdogContext extends Context {
        final long deadlineMs;
        WatchdogContext(ContextFactory factory, long deadlineMs) {
            super(factory);
            this.deadlineMs = deadlineMs;
        }
    }

    private static ContextFactory createFactory(final File cacheDir) {
        return new ContextFactory() {
            @Override
            protected Context makeContext() {
                Long dl = DEADLINE_MS.get();
                WatchdogContext cx = new WatchdogContext(this, dl != null ? dl : System.currentTimeMillis() + DEFAULT_TIMEOUT_MS);
                cx.setOptimizationLevel(-1);
                cx.setLanguageVersion(Context.VERSION_ES6);
                cx.setInstructionObserverThreshold(10_000);
                return cx;
            }

            @Override
            protected boolean hasFeature(Context cx, int featureIndex) {
                if (featureIndex == Context.FEATURE_E4X) return false;
                return super.hasFeature(cx, featureIndex);
            }

            @Override
            protected GeneratedClassLoader createClassLoader(ClassLoader parent) {
                try {
                    Class.forName("dalvik.system.DexClassLoader", false, parent);
                    File dir = cacheDir != null ? new File(cacheDir, "rhino_dex_classes") : new File(System.getProperty("java.io.tmpdir", "."), "rhino_dex");
                    return new RhinoDexClassFactory(parent, dir);
                } catch (Throwable ignored) {
                    return super.createClassLoader(parent);
                }
            }

            @Override
            protected void observeInstructionCount(Context cx, int instructionCount) {
                if (cx instanceof WatchdogContext && System.currentTimeMillis() > ((WatchdogContext) cx).deadlineMs) {
                    throw new Error("Rhino java evaluation timed out");
                }
            }
        };
    }

    private static ContextFactory getOrCreateFactory(final File cacheDir) {
        final String key = cacheDir != null ? cacheDir.getAbsolutePath() : "";
        ContextFactory existing = FACTORIES.get(key);
        if (existing != null) return existing;
        ContextFactory created = createFactory(cacheDir);
        ContextFactory race = FACTORIES.putIfAbsent(key, created);
        return race != null ? race : created;
    }

    static int compiledCacheSizeForTesting() {
        return SCRIPT_CACHE.size();
    }

    static void clearCompiledCacheForTesting() {
        SCRIPT_CACHE.clear();
    }

    static Object eval(
            ClassLoader loader,
            File cacheDir,
            String script,
            Map<String, Object> resolvedArgs,
            JavaReflectionSession session
    ) {
        if (script == null || script.trim().isEmpty()) return null;
        DEADLINE_MS.set(System.currentTimeMillis() + DEFAULT_TIMEOUT_MS);
        ContextFactory factory = getOrCreateFactory(cacheDir);
        Context cx = factory.enterContext();
        try {
            if (loader != null) {
                cx.setApplicationClassLoader(loader);
            }
            ScriptableObject scope = new ImporterTopLevel(cx, false);
            cx.evaluateString(
                    scope,
                    "if (typeof android === 'undefined' && typeof Packages !== 'undefined') { var android = Packages.android; }",
                    "<rhino-java-init>",
                    1,
                    null
            );
            ScriptableObject.putProperty(scope, "javaLoader", Context.javaToJS(loader, scope));
            if (resolvedArgs != null) {
                for (Map.Entry<String, Object> entry : resolvedArgs.entrySet()) {
                    if (entry.getKey() != null) {
                        ScriptableObject.putProperty(scope, entry.getKey(), Context.javaToJS(entry.getValue(), scope));
                    }
                }
            }
            Object raw;
            if (script.length() <= MAX_CACHE_SCRIPT_LEN) {
                String cacheKey = (loader != null ? System.identityHashCode(loader) : 0) + ":" + script;
                Script compiled = SCRIPT_CACHE.get(cacheKey);
                if (compiled == null) {
                    compiled = cx.compileString(script, "<rhino-java-eval>", 1, null);
                    SCRIPT_CACHE.put(cacheKey, compiled);
                }
                raw = compiled.exec(cx, scope);
            } else {
                raw = cx.evaluateString(scope, script, "<rhino-java-eval>", 1, null);
            }
            return convertResult(raw, session, 0);
        } finally {
            Context.exit();
            DEADLINE_MS.remove();
        }
    }

    private static Object convertResult(Object value, JavaReflectionSession session, int depth) {
        if (value == null || value == Context.getUndefinedValue() || value == Scriptable.NOT_FOUND) {
            return null;
        }
        if (depth > 10) return String.valueOf(value);
        if (value instanceof String || value instanceof Boolean || value instanceof Number) {
            return session.encodeValue(value, depth);
        }
        if (value instanceof Wrapper) {
            return session.encodeValue(((Wrapper) value).unwrap(), depth);
        }
        if (value instanceof NativeArray) {
            NativeArray arr = (NativeArray) value;
            int len = (int) Math.min(arr.getLength(), 65536L);
            List<Object> out = new ArrayList<>(len);
            for (int i = 0; i < len; i++) {
                out.add(convertResult(arr.get(i, arr), session, depth + 1));
            }
            return out;
        }
        if (value instanceof NativeObject) {
            NativeObject obj = (NativeObject) value;
            Map<String, Object> out = new LinkedHashMap<>();
            for (Object id : obj.getIds()) {
                String k = String.valueOf(id);
                out.put(k, convertResult(obj.get(k, obj), session, depth + 1));
            }
            return out;
        }
        if (value instanceof Function) {
            return "[Function]";
        }
        return session.encodeValue(value, depth);
    }
}
