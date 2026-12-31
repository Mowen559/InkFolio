import java.io.*;
import java.lang.reflect.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Lightweight local JVM reflection host for PC (Electron & Flutter Desktop).
 * Mirrors Android JavaReflectionSession protocol over 127.0.0.1 JSON-lines TCP.
 */
public final class PcJavaReflectHost {
    private static final Map<String, Session> SESSIONS = new ConcurrentHashMap<>();
    private static final ExecutorService POOL = Executors.newCachedThreadPool();
    private static final Map<String, Object> RHINO_SCRIPTS = Collections.synchronizedMap(
        new LinkedHashMap<String, Object>(64, 0.75f, true) {
            @Override protected boolean removeEldestEntry(Map.Entry<String, Object> e) { return size() > 64; }
        }
    );

    private static final class Session {
        final Map<Integer, Object> objects = new ConcurrentHashMap<>();
        final AtomicInteger nextId = new AtomicInteger();
        ClassLoader loader = ClassLoader.getSystemClassLoader();
        volatile boolean closed = false;
        final boolean enhanced;
        final String token = UUID.randomUUID().toString();
        Session(boolean enhanced) { this.enhanced = enhanced; }
        boolean enhancementReady() {
            try { Class.forName("com.deepcloud.hiker.EnhancedJavaCalls"); return enhanced; }
            catch (ClassNotFoundException ignored) { return false; }
        }

        synchronized Object execute(Map<String, Object> req) throws Exception {
            if (closed) throw new IllegalStateException("Java session is closed");
            String op = String.valueOf(req.get("op"));
            if ("rhino_eval".equals(op)) {
                if (enhancementReady() && req.get("args") instanceof Map<?, ?>) {
                    Class.forName("com.deepcloud.hiker.NativeJavaSupport")
                        .getMethod("validate", Object.class, String.class, int.class)
                        .invoke(null, new ArrayList<>(((Map<?, ?>) req.get("args")).values()), token, 0);
                }
                return evalRhino(req);
            }
            if (enhancementReady() && req.get("args") != null) Class.forName("com.deepcloud.hiker.NativeJavaSupport")
                .getMethod("validate", Object.class, String.class, int.class).invoke(null, req.get("args"), token, 0);
            if ("capabilities".equals(op)) {
                Map<String, Object> caps = new LinkedHashMap<>();
                caps.put("nativeJvm", true);
                caps.put("nativeClassBridge", true);
                boolean unidbgReady = hasUnidbgBridge();
                boolean d2jReady = !System.getProperty("tvbox.d2j.cp", "").trim().isEmpty();
                caps.put("dexExecution", unidbgReady || d2jReady);
                caps.put("unidbgNativeExecution", unidbgReady);
                boolean enh = enhancementReady();
                caps.put("nativeJavaEnhancement", enh);
                caps.put("rhinoEnhancement", enh && hasRhinoEngine(loader));
                return caps;
            }
            if (enhanced && "release".equals(op)) return objects.remove(((Number) req.get("handle")).intValue()) != null;
            String name = String.valueOf(req.get("name"));
            boolean blockedClass = isBlockedDangerousClass(name);
            if ("probe".equals(op)) {
                if (blockedClass) return false;
                try {
                    Class.forName(name, false, loader);
                    return true;
                } catch (ClassNotFoundException | LinkageError ignored) {
                    return false;
                }
            }
            if ("load".equals(op)) {
                if (blockedClass) {
                    throw new SecurityException("Blocked dangerous Java class: " + name);
                }
                String path = req.get("path") == null ? "" : String.valueOf(req.get("path"));
                if (!path.isEmpty() && !"null".equals(path) && path.toLowerCase().endsWith(".jar")) {
                    File jar = new File(path);
                    if (jar.isFile()) {
                        loader = openJarClassLoader(jar, loader);
                        Thread.currentThread().setContextClassLoader(loader);
                    }
                }
                return encode(Class.forName(name, true, loader), 0);
            }
            Number handleNum = (Number) req.get("handle");
            Object obj = handleNum == null ? null : objects.get(handleNum.intValue());
            if (obj == null) throw new IllegalStateException("Unknown or released Java reference");
            Class<?> type = obj instanceof Class<?> ? (Class<?>) obj : obj.getClass();
            Object receiver = obj instanceof Class<?> ? null : obj;
            if ("member".equals(op)) return handleMember(type, receiver, name);
            if ("set".equals(op)) {
                Field f = type.getField(name);
                f.set(receiver, convert(req.get("value"), f.getType(), 0));
                return true;
            }
            List<?> args = req.get("args") instanceof List<?> ? (List<?>) req.get("args") : Collections.emptyList();
            if (args.size() > 32) throw new IllegalArgumentException("Java argument limit");
            return invokeMethodOrCtor(op, name, obj, type, receiver, args);
        }

        private static boolean hasRhinoEngine(ClassLoader cl) {
            try { Class.forName("org.mozilla.javascript.Context", false, cl); return true; }
            catch (Throwable ignored) { return false; }
        }

        private Object evalRhino(Map<String, Object> req) throws Exception {
            String script = req.get("script") == null ? "" : String.valueOf(req.get("script"));
            if (script.trim().isEmpty()) return null;
            Class<?> cxCls = Class.forName("org.mozilla.javascript.Context", true, loader);
            Class<?> scopeCls = Class.forName("org.mozilla.javascript.Scriptable", true, loader);
            Class<?> soCls = Class.forName("org.mozilla.javascript.ScriptableObject", true, loader);
            Class<?> impCls = Class.forName("org.mozilla.javascript.ImporterTopLevel", true, loader);
            Class<?> scrCls = Class.forName("org.mozilla.javascript.Script", true, loader);
            Object cx = cxCls.getMethod("enter").invoke(null);
            try {
                cxCls.getMethod("setOptimizationLevel", int.class).invoke(cx, -1);
                cxCls.getMethod("setLanguageVersion", int.class).invoke(cx, 200);
                cxCls.getMethod("setApplicationClassLoader", ClassLoader.class).invoke(cx, loader);
                Object scope = impCls.getConstructor(cxCls, boolean.class).newInstance(cx, false);
                if (req.get("args") instanceof Map<?, ?>) {
                    Method putProp = soCls.getMethod("putProperty", scopeCls, String.class, Object.class);
                    Method toJs = cxCls.getMethod("javaToJS", Object.class, scopeCls);
                    for (Map.Entry<?, ?> e : ((Map<?, ?>) req.get("args")).entrySet()) {
                        if (e.getKey() == null) continue;
                        Object v = e.getValue();
                        if (v instanceof Map<?, ?> && ((Map<?, ?>) v).get("__javaRef") instanceof Number) {
                            v = objects.get(((Number) ((Map<?, ?>) v).get("__javaRef")).intValue());
                        }
                        putProp.invoke(null, scope, String.valueOf(e.getKey()), toJs.invoke(null, v, scope));
                    }
                }
                Object raw;
                if (script.length() <= 32768) {
                    String key = System.identityHashCode(loader) + ":" + script;
                    Object compiled = RHINO_SCRIPTS.get(key);
                    if (compiled == null) {
                        compiled = cxCls.getMethod("compileString", String.class, String.class, int.class, Object.class)
                            .invoke(cx, script, "<pc-rhino-eval>", 1, null);
                        RHINO_SCRIPTS.put(key, compiled);
                    }
                    raw = scrCls.getMethod("exec", cxCls, scopeCls).invoke(compiled, cx, scope);
                } else {
                    raw = cxCls.getMethod("evaluateString", scopeCls, String.class, String.class, int.class, Object.class)
                        .invoke(cx, scope, script, "<pc-rhino-eval>", 1, null);
                }
                if (raw == null || raw == cxCls.getMethod("getUndefinedValue").invoke(null)) return null;
                Class<?> wrapCls = Class.forName("org.mozilla.javascript.Wrapper", false, loader);
                if (wrapCls.isInstance(raw)) raw = wrapCls.getMethod("unwrap").invoke(raw);
                return encode(raw, 0);
            } finally { cxCls.getMethod("exit").invoke(null); }
        }

        private Object handleMember(Class<?> type, Object receiver, String name) throws Exception {
            if ("class".equals(name)) return mapOf("kind", "field", "value", encode(type, 0));
            try {
                Field f = type.getField(name);
                if (receiver == null && !Modifier.isStatic(f.getModifiers())) throw new NoSuchFieldException(name);
                return mapOf("kind", "field", "value", encode(f.get(receiver), 0));
            } catch (NoSuchFieldException ignored) {
                for (Method m : type.getMethods()) {
                    if (m.getName().equals(name) && (receiver != null || Modifier.isStatic(m.getModifiers()))) {
                        return mapOf("kind", "method");
                    }
                }
                throw new NoSuchFieldException(name);
            }
        }

        private Object invokeMethodOrCtor(String op, String name, Object obj, Class<?> type, Object receiver, List<?> args) throws Exception {
            List<Executable> cands = new ArrayList<>();
            if ("construct".equals(op) && obj instanceof Class<?>) {
                cands.addAll(Arrays.asList(type.getConstructors()));
            } else if ("call".equals(op)) {
                for (Method m : type.getMethods()) {
                    if (m.getName().equals(name) && (receiver != null || Modifier.isStatic(m.getModifiers()))) cands.add(m);
                }
            } else {
                throw new IllegalArgumentException("Unsupported Java operation: " + op);
            }
            cands.sort(Comparator.comparing(Object::toString));
            Executable selected = null;
            Object[] converted = null;
            int best = Integer.MAX_VALUE;
            for (Executable cand : cands) {
                if (cand.isVarArgs() || cand.getParameterCount() != args.size()) continue;
                Class<?>[] params = cand.getParameterTypes();
                try {
                    Object[] vals = new Object[args.size()];
                    int score = 0;
                    for (int i = 0; i < vals.length; i++) {
                        vals[i] = convert(args.get(i), params[i], 0);
                        score += conversionScore(args.get(i), params[i]);
                    }
                    if (score < best) { best = score; selected = cand; converted = vals; }
                } catch (IllegalArgumentException ignored) {}
            }
            if (selected == null && enhancementReady()) {
                try {
                    Object[] match = (Object[]) Class.forName("com.deepcloud.hiker.EnhancedJavaCalls")
                        .getMethod("select", List.class, List.class, Map.class).invoke(null, cands, args, objects);
                    selected = (Executable) match[0]; converted = (Object[]) match[1];
                } catch (InvocationTargetException e) {
                    Throwable cause = e.getTargetException();
                    if (cause instanceof IllegalArgumentException && "NO_COMPATIBLE_MEMBER".equals(cause.getMessage())) {
                        throw new NoSuchMethodException(type.getName() + "." + name + " has no compatible public overload (args=" + args.size() + ")");
                    }
                    throw cause instanceof Exception ? (Exception) cause : e;
                }
            }
            if (selected == null) throw new NoSuchMethodException(type.getName() + "." + name);
            Object res = selected instanceof Constructor<?>
                ? ((Constructor<?>) selected).newInstance(converted)
                : ((Method) selected).invoke(receiver, converted);
            return encode(res, 0);
        }

        private Object encode(Object v, int depth) {
            if (depth > 8 || v == null || v instanceof String || v instanceof Boolean || v instanceof Number) return v;
            if (v instanceof Character) return String.valueOf(v);
            if (v.getClass().isArray()) {
                int len = Math.min(Array.getLength(v), 65536);
                List<Object> list = new ArrayList<>(len);
                for (int i = 0; i < len; i++) list.add(encode(Array.get(v, i), depth + 1));
                return list;
            }
            if (objects.size() >= 1024) throw new IllegalStateException("Java object limit exceeded");
            int id = nextId.incrementAndGet();
            objects.put(id, v);
            boolean isStaticClass = v instanceof Class<?>;
            Class<?> type = isStaticClass ? (Class<?>) v : v.getClass();
            Set<String> fieldNames = new HashSet<>();
            for (Field f : type.getFields()) if (!isStaticClass || Modifier.isStatic(f.getModifiers())) fieldNames.add(f.getName());
            Set<String> methodNames = new LinkedHashSet<>();
            for (Method m : type.getMethods()) if ((!isStaticClass || Modifier.isStatic(m.getModifiers())) && !fieldNames.contains(m.getName())) methodNames.add(m.getName());
            Map<String, Object> ref = new LinkedHashMap<>();
            ref.put("__javaRef", id); if (enhancementReady()) ref.put("__javaSession", token);
            ref.put("kind", isStaticClass ? "class" : "object");
            ref.put("name", type.getName());
            ref.put("methods", new ArrayList<>(methodNames));
            return ref;
        }

        private Object convert(Object v, Class<?> target, int depth) {
            if (depth > 8) throw new IllegalArgumentException("Nesting limit");
            if (v instanceof Map<?, ?> && ((Map<?, ?>) v).get("__javaRef") instanceof Number) {
                Object ref = objects.get(((Number) ((Map<?, ?>) v).get("__javaRef")).intValue());
                if (ref == null || !target.isInstance(ref)) throw new IllegalArgumentException("Ref mismatch");
                return ref;
            }
            if (v == null) {
                if (target.isPrimitive()) throw new IllegalArgumentException("Null primitive");
                return null;
            }
            if (target == Object.class || target.isInstance(v)) return v;
            if (target == String.class) return String.valueOf(v);
            if (target == char.class || target == Character.class) {
                if (v instanceof String && ((String) v).length() == 1) return ((String) v).charAt(0);
                if (v instanceof Number) return (char) ((Number) v).intValue();
                throw new IllegalArgumentException("Not a char");
            }
            if (target == boolean.class || target == Boolean.class) {
                if (v instanceof Boolean) return v;
                throw new IllegalArgumentException("Not a boolean");
            }
            if (v instanceof Number) {
                Number n = (Number) v;
                if (target == int.class || target == Integer.class) return n.intValue();
                if (target == long.class || target == Long.class) return n.longValue();
                if (target == double.class || target == Double.class) return n.doubleValue();
                if (target == float.class || target == Float.class) return n.floatValue();
                if (target == short.class || target == Short.class) return n.shortValue();
                if (target == byte.class || target == Byte.class) return n.byteValue();
            }
            if (target.isArray() && v instanceof List<?>) {
                List<?> src = (List<?>) v;
                Class<?> comp = target.getComponentType();
                Object arr = Array.newInstance(comp, src.size());
                for (int i = 0; i < src.size(); i++) Array.set(arr, i, convert(src.get(i), comp, depth + 1));
                return arr;
            }
            throw new IllegalArgumentException("Cannot convert to " + target.getName());
        }

        private static int conversionScore(Object v, Class<?> t) {
            if (v == null) return 1;
            if (t.isInstance(v)) return 0;
            if (v instanceof Number && (t == int.class || t == Integer.class || t == long.class || t == double.class)) return 1;
            if (t == Object.class) return 3;
            return 2;
        }

        private static boolean hasUnidbgBridge() {
            try { Class.forName("com.winbox.nativebridge.NativeBridgeMain"); return true; }
            catch (Throwable ignored) { return false; }
        }

        private static ClassLoader openJarClassLoader(File jar, ClassLoader parent) throws Exception {
            initAndroidRuntimeEnv(parent);
            if (!hasUnidbgBridge()) return new URLClassLoader(new URL[]{jar.toURI().toURL()}, parent);
            String patchRoot = System.getProperty("tvbox.native.patch", "").trim();
            String workRoot = System.getProperty("tvbox.native.work", "").trim();
            if (workRoot.isEmpty()) return new URLClassLoader(new URL[]{jar.toURI().toURL()}, parent);
            Class<?> facade = Class.forName("com.winbox.nativebridge.NativeBridgeMain");
            File workDir = new File(workRoot, jar.getName());
            File patchedDir = null;
            boolean armedNative = false;
            URLClassLoader resolver = new URLClassLoader(new URL[]{jar.toURI().toURL()}, parent);
            try {
                boolean hasNative = Boolean.TRUE.equals(facade.getMethod("hasNativeMethods", File.class).invoke(null, jar));
                if (hasNative && !patchRoot.isEmpty()) {
                    patchedDir = new File(patchRoot, jar.getName() + ".patched");
                    patchedDir.mkdirs();
                    facade.getMethod("prepare", File.class, File.class, File.class, ClassLoader.class)
                        .invoke(null, jar, workDir, patchedDir, resolver);
                    armedNative = true;
                } else {
                    patchedDir = (File) facade.getMethod("prepareDynamic", File.class, File.class, ClassLoader.class)
                        .invoke(null, jar, workDir, resolver);
                }
            } catch (Throwable ignored) {
                patchedDir = null;
                armedNative = false;
            } finally {
                try { resolver.close(); } catch (Throwable ignored) {}
            }
            URL[] urls = patchedDir != null ? new URL[]{patchedDir.toURI().toURL(), jar.toURI().toURL()} : new URL[]{jar.toURI().toURL()};
            URLClassLoader cl = new URLClassLoader(urls, parent);
            try {
                if (armedNative) {
                    facade.getMethod("arm", File.class, File.class, ClassLoader.class).invoke(null, jar, workDir, cl);
                    facade.getMethod("rebind", File.class, File.class, ClassLoader.class).invoke(null, jar, workDir, cl);
                } else if (patchedDir != null) {
                    facade.getMethod("arm", File.class, File.class, ClassLoader.class).invoke(null, jar, workDir, cl);
                }
            } catch (Throwable ignored) {}
            initAndroidRuntimeEnv(cl);
            return cl;
        }

        private static void initAndroidRuntimeEnv(ClassLoader cl) {
            try {
                String base = System.getProperty("tvbox.spiderCacheDir", "").trim();
                if (!base.isEmpty()) {
                    Class<?> ctxCls = Class.forName("android.content.Context");
                    ctxCls.getMethod("setBaseDir", File.class).invoke(null, new File(base));
                }
            } catch (Throwable ignored) {}
            try {
                Class<?> appCls = Class.forName("android.app.Application");
                Object app = appCls.getDeclaredConstructor().newInstance();
                appCls.getMethod("setClassLoader", ClassLoader.class).invoke(app, cl);
                Class.forName("android.app.ActivityThread").getMethod("setCurrentApplication", appCls).invoke(null, app);
            } catch (Throwable ignored) {}
        }
    }

    private static Map<String, Object> mapOf(Object... kv) {
        Map<String, Object> m = new LinkedHashMap<>();
        for (int i = 0; i + 1 < kv.length; i += 2) m.put(String.valueOf(kv[i]), kv[i + 1]);
        return m;
    }

    public static void main(String[] args) throws Exception {
        ServerSocket server = new ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"));
        if (args != null && args.length > 0 && args[0] != null && !args[0].isEmpty()) {
            File portFile = new File(args[0]);
            if (portFile.getParentFile() != null) portFile.getParentFile().mkdirs();
            File tmp = new File(args[0] + ".tmp");
            try (FileOutputStream fos = new FileOutputStream(tmp)) { fos.write(String.valueOf(server.getLocalPort()).getBytes(StandardCharsets.UTF_8)); }
            if (!tmp.renameTo(portFile)) try (FileOutputStream fos = new FileOutputStream(portFile)) { fos.write(String.valueOf(server.getLocalPort()).getBytes(StandardCharsets.UTF_8)); }
        }
        System.out.println("READY " + server.getLocalPort());
        System.out.flush();
        while (true) { Socket sock = server.accept(); POOL.execute(() -> handleClient(sock)); }
    }

    private static void handleClient(Socket sock) {
        try (BufferedReader br = new BufferedReader(new InputStreamReader(sock.getInputStream(), StandardCharsets.UTF_8));
             BufferedWriter bw = new BufferedWriter(new OutputStreamWriter(sock.getOutputStream(), StandardCharsets.UTF_8))) {
            String line;
            while ((line = br.readLine()) != null) {
                if (line.trim().isEmpty()) continue;
                bw.write(processLine(line)); bw.newLine(); bw.flush();
            }
        } catch (IOException ignored) {
        } finally { try { sock.close(); } catch (IOException ignored) {} }
    }

    @SuppressWarnings("unchecked")
    private static String processLine(String line) {
        boolean enhancedError = false;
        try {
            Map<String, Object> msg = (Map<String, Object>) JsonCodec.parse(line);
            String method = String.valueOf(msg.get("method"));
            String sid = String.valueOf(msg.get("session"));
            if ("close".equals(method)) {
                Session s = SESSIONS.remove(sid);
                if (s != null) { s.closed = true; s.objects.clear(); }
                return JsonCodec.stringify(mapOf("ok", true, "value", null));
            }
            Map<String, Object> req = (Map<String, Object>) msg.get("request");
            Session s = SESSIONS.computeIfAbsent(sid, k -> new Session(Boolean.TRUE.equals(msg.get("enhanced"))));
            if (s.enhanced != Boolean.TRUE.equals(msg.get("enhanced"))) throw new IllegalStateException("Java session mode changed");
            enhancedError = s.enhancementReady();
            Object val = s.execute(req);
            return JsonCodec.stringify(mapOf("ok", true, "value", val));
        } catch (Throwable t) {
            Throwable c = t.getCause() != null ? t.getCause() : t;
            Map<String, Object> result = mapOf("ok", false, "error", c.getMessage() != null ? c.getMessage() : c.getClass().getName());
            try { if (enhancedError) result.put("javaError", Class.forName("com.deepcloud.hiker.NativeJavaSupport").getMethod("error", Throwable.class).invoke(null, c)); } catch (Exception ignored) {}
            return JsonCodec.stringify(result);
        }
    }

    private static final class JsonCodec {
        private final String s;
        private int p = 0;
        private JsonCodec(String s) { this.s = s; }
        static Object parse(String s) { return new JsonCodec(s).readVal(); }
        private void skipWs() { while (p < s.length() && Character.isWhitespace(s.charAt(p))) p++; }
        private Object readVal() {
            skipWs();
            if (p >= s.length()) throw new IllegalArgumentException("EOF");
            char c = s.charAt(p);
            if (c == '{') return readObj();
            if (c == '[') return readArr();
            if (c == '"') return readStr();
            if (c == 't') { p += 4; return Boolean.TRUE; }
            if (c == 'f') { p += 5; return Boolean.FALSE; }
            if (c == 'n') { p += 4; return null; }
            int start = p;
            while (p < s.length() && "0123456789.-+eE".indexOf(s.charAt(p)) >= 0) p++;
            String num = s.substring(start, p);
            return (num.indexOf('.') >= 0 || num.indexOf('e') >= 0 || num.indexOf('E') >= 0) ? Double.parseDouble(num) : Long.parseLong(num);
        }
        private Map<String, Object> readObj() {
            Map<String, Object> m = new LinkedHashMap<>(); p++; skipWs();
            if (s.charAt(p) == '}') { p++; return m; }
            while (true) { skipWs(); String k = readStr(); skipWs(); p++; m.put(k, readVal()); skipWs(); if (s.charAt(p) == '}') { p++; return m; } p++; }
        }
        private List<Object> readArr() {
            List<Object> l = new ArrayList<>(); p++; skipWs();
            if (s.charAt(p) == ']') { p++; return l; }
            while (true) { l.add(readVal()); skipWs(); if (s.charAt(p) == ']') { p++; return l; } p++; }
        }
        private String readStr() {
            p++; StringBuilder sb = new StringBuilder();
            while (p < s.length()) {
                char c = s.charAt(p++);
                if (c == '"') return sb.toString();
                if (c == '\\') {
                    char e = s.charAt(p++);
                    if (e == '"' || e == '\\' || e == '/') sb.append(e);
                    else if (e == 'b') sb.append('\b'); else if (e == 'f') sb.append('\f'); else if (e == 'n') sb.append('\n');
                    else if (e == 'r') sb.append('\r'); else if (e == 't') sb.append('\t');
                    else if (e == 'u') { sb.append((char) Integer.parseInt(s.substring(p, p + 4), 16)); p += 4; }
                } else sb.append(c);
            }
            throw new IllegalArgumentException("Unterminated string");
        }
        static String stringify(Object v) {
            if (v == null || v instanceof Boolean || v instanceof Number) return String.valueOf(v);
            if (v instanceof Map<?, ?>) {
                StringBuilder sb = new StringBuilder("{"); boolean first = true;
                for (Map.Entry<?, ?> e : ((Map<?, ?>) v).entrySet()) {
                    if (!first) sb.append(','); first = false;
                    sb.append(quote(String.valueOf(e.getKey()))).append(':').append(stringify(e.getValue()));
                }
                return sb.append('}').toString();
            }
            if (v instanceof Collection<?>) {
                StringBuilder sb = new StringBuilder("["); boolean first = true;
                for (Object item : (Collection<?>) v) { if (!first) sb.append(','); first = false; sb.append(stringify(item)); }
                return sb.append(']').toString();
            }
            return quote(String.valueOf(v));
        }
        private static String quote(String str) {
            StringBuilder sb = new StringBuilder("\"");
            for (int i = 0; i < str.length(); i++) {
                char c = str.charAt(i);
                if (c == '"' || c == '\\') sb.append('\\').append(c);
                else if (c == '\n') sb.append("\\n");
                else if (c == '\r') sb.append("\\r");
                else if (c == '\t') sb.append("\\t");
                else if (c < 0x20) sb.append(String.format("\\u%04x", (int) c));
                else sb.append(c);
            }
            return sb.append('"').toString();
        }
    }

    private static boolean isBlockedDangerousClass(String name) {
        if (name == null || name.isEmpty()) return true;
        return name.equals("java.lang.Runtime")
                || name.equals("java.lang.ProcessBuilder")
                || name.equals("java.lang.ClassLoader")
                || name.startsWith("javax.script.")
                || name.startsWith("java.lang.reflect.")
                || name.startsWith("sun.misc.")
                || name.startsWith("jdk.internal.");
    }
}
