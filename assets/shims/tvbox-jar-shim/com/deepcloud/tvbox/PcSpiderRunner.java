package com.deepcloud.tvbox;

import android.content.Context;
import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.lang.reflect.Method;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * PC 端纯中立 JVM Spider JSON-RPC 执行器（通过 stdin/stdout 行协议接收 Dart/Node 调度）。
 */
public class PcSpiderRunner {
    private static final Map<String, URLClassLoader> LOADERS = new ConcurrentHashMap<>();
    private static final Map<String, Object> INSTANCES = new ConcurrentHashMap<>();
    private static final Context SHIM_CTX = new Context();

    public static void main(String[] args) throws Exception {
        BufferedReader reader = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String line;
        while ((line = reader.readLine()) != null) {
            line = line.trim();
            if (line.isEmpty()) continue;
            String id = "";
            try {
                Map<String, Object> req = parseSimpleJson(line);
                id = String.valueOf(req.getOrDefault("id", ""));
                String op = String.valueOf(req.getOrDefault("op", "invoke"));
                if ("ping".equals(op)) {
                    reply(id, true, System.getProperty("java.version"), null);
                    continue;
                }
                String jarPath = String.valueOf(req.getOrDefault("jarPath", ""));
                String className = String.valueOf(req.getOrDefault("className", ""));
                @SuppressWarnings("unchecked")
                List<Object> rawCands = req.get("classCandidates") instanceof List ? (List<Object>) req.get("classCandidates") : Collections.emptyList();
                List<String> classCandidates = new ArrayList<>();
                for (Object c : rawCands) {
                    String s = String.valueOf(c).trim();
                    if (!s.isEmpty()) classCandidates.add(s);
                }
                if (!className.trim().isEmpty() && !classCandidates.contains(className.trim())) classCandidates.add(className.trim());
                String method = String.valueOf(req.getOrDefault("method", ""));
                String ext = String.valueOf(req.getOrDefault("ext", ""));
                @SuppressWarnings("unchecked")
                List<Object> rawDeps = req.get("depJars") instanceof List ? (List<Object>) req.get("depJars") : Collections.emptyList();
                List<String> depJars = new ArrayList<>();
                for (Object d : rawDeps) {
                    String s = String.valueOf(d).trim();
                    if (!s.isEmpty()) depJars.add(s);
                }
                @SuppressWarnings("unchecked")
                List<Object> callArgs = (List<Object>) req.getOrDefault("args", Collections.emptyList());
                Object data = invoke(jarPath, depJars, classCandidates, method, ext, callArgs);
                reply(id, true, data, null);
            } catch (Throwable t) {
                Throwable root = t.getCause() != null ? t.getCause() : t;
                reply(id, false, null, root.getClass().getSimpleName() + ": " + root.getMessage());
            }
        }
    }

    static synchronized Map<String, Object> trimIdleLoaders() {
        int closed = 0;
        for (URLClassLoader loader : LOADERS.values()) {
            try { loader.close(); closed++; } catch (Exception ignored) {}
        }
        LOADERS.clear();
        INSTANCES.clear();
        System.gc();
        Map<String, Object> summary = new LinkedHashMap<>();
        summary.put("trimmed", Boolean.TRUE);
        summary.put("closedLoaders", closed);
        return summary;
    }

    static Object invoke(String jarPath, List<String> depJars, List<String> classCandidates, String methodName, String ext, List<Object> args) throws Exception {
        File jar = new File(jarPath);
        if (!jar.isFile()) throw new IllegalArgumentException("Jar not found: " + jarPath);
        List<URL> urls = new ArrayList<>();
        for (String dep : depJars) {
            File df = new File(dep);
            if (df.isFile()) urls.add(df.toURI().toURL());
        }
        urls.add(jar.toURI().toURL());
        String loaderKey = String.join("|", depJars) + "|" + jar.getAbsolutePath();
        URLClassLoader loader = LOADERS.computeIfAbsent(loaderKey, k ->
            new URLClassLoader(urls.toArray(new URL[0]), PcSpiderRunner.class.getClassLoader())
        );
        String key = loaderKey + "|" + String.join(",", classCandidates) + "|" + ext;
        Object spider = INSTANCES.computeIfAbsent(key, k -> {
            try {
                Class<?> cls = loadTargetClass(loader, classCandidates);
                Object obj = cls.getDeclaredConstructor().newInstance();
                tryInit(cls, obj, ext);
                return obj;
            } catch (Exception e) {
                throw new RuntimeException(e);
            }
        });
        if ("init".equals(methodName)) return Boolean.TRUE;
        Method target = findMethod(spider.getClass(), methodName, args.size());
        if (target == null) throw new NoSuchMethodException(spider.getClass().getName() + "." + methodName);
        return target.invoke(spider, convertArgs(target.getParameterTypes(), args));
    }

    private static Class<?> loadTargetClass(ClassLoader loader, List<String> candidates) throws ClassNotFoundException {
        for (String name : candidates) {
            try { return loader.loadClass(name); } catch (ClassNotFoundException ignored) {}
        }
        throw new ClassNotFoundException("Target class not found: " + candidates);
    }

    private static void tryInit(Class<?> cls, Object obj, String ext) throws Exception {
        for (Method m : cls.getMethods()) {
            if ("init".equals(m.getName()) && m.getParameterCount() == 2 && Context.class.isAssignableFrom(m.getParameterTypes()[0])) {
                m.invoke(obj, SHIM_CTX, ext);
                return;
            }
        }
        for (Method m : cls.getMethods()) {
            if ("init".equals(m.getName()) && m.getParameterCount() == 1 && m.getParameterTypes()[0] == String.class) {
                m.invoke(obj, ext);
                return;
            }
        }
        for (Method m : cls.getMethods()) {
            if ("init".equals(m.getName()) && m.getParameterCount() == 1 && Context.class.isAssignableFrom(m.getParameterTypes()[0])) {
                m.invoke(obj, SHIM_CTX);
                return;
            }
        }
    }

    private static Method findMethod(Class<?> cls, String name, int argCount) {
        Method fallback = null;
        for (Method m : cls.getMethods()) {
            if (m.getName().equals(name)) {
                if (m.getParameterCount() == argCount) return m;
                if (fallback == null) fallback = m;
            }
        }
        return fallback;
    }

    private static Object[] convertArgs(Class<?>[] pts, List<Object> args) {
        Object[] out = new Object[pts.length];
        for (int i = 0; i < pts.length; i++) {
            Object raw = i < args.size() ? args.get(i) : null;
            Class<?> pt = pts[i];
            if (pt == String.class) out[i] = raw == null ? "" : String.valueOf(raw);
            else if (pt == boolean.class || pt == Boolean.class) out[i] = Boolean.parseBoolean(String.valueOf(raw));
            else if (pt == int.class || pt == Integer.class) out[i] = raw instanceof Number ? ((Number) raw).intValue() : 0;
            else if (Map.class.isAssignableFrom(pt)) out[i] = raw instanceof Map ? new HashMap<>((Map<?, ?>) raw) : new HashMap<>();
            else if (List.class.isAssignableFrom(pt)) out[i] = raw instanceof List ? new ArrayList<>((List<?>) raw) : new ArrayList<>();
            else out[i] = raw;
        }
        return out;
    }

    private static synchronized void reply(String id, boolean ok, Object data, String err) {
        StringBuilder sb = new StringBuilder();
        sb.append("{\"id\":").append(jsonStr(id)).append(",\"ok\":").append(ok);
        if (ok) sb.append(",\"data\":").append(toJson(data));
        else sb.append(",\"error\":").append(jsonStr(err == null ? "error" : err));
        sb.append("}");
        System.out.println(sb);
        System.out.flush();
    }

    static String toJson(Object o) {
        if (o == null) return "null";
        if (o instanceof Boolean || o instanceof Number) return String.valueOf(o);
        if (o instanceof Map) {
            StringBuilder sb = new StringBuilder("{");
            boolean first = true;
            for (Map.Entry<?, ?> e : ((Map<?, ?>) o).entrySet()) {
                if (!first) sb.append(",");
                first = false;
                sb.append(jsonStr(String.valueOf(e.getKey()))).append(":").append(toJson(e.getValue()));
            }
            return sb.append("}").toString();
        }
        if (o instanceof Collection) {
            StringBuilder sb = new StringBuilder("[");
            boolean first = true;
            for (Object item : (Collection<?>) o) {
                if (!first) sb.append(",");
                first = false;
                sb.append(toJson(item));
            }
            return sb.append("]").toString();
        }
        return jsonStr(String.valueOf(o));
    }

    static String jsonStr(String s) {
        StringBuilder sb = new StringBuilder("\"");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '"') sb.append("\\\"");
            else if (c == '\\') sb.append("\\\\");
            else if (c == '\n') sb.append("\\n");
            else if (c == '\r') sb.append("\\r");
            else if (c == '\t') sb.append("\\t");
            else if (c < 0x20) sb.append(String.format("\\u%04x", (int) c));
            else sb.append(c);
        }
        return sb.append("\"").toString();
    }

    @SuppressWarnings("unchecked")
    static Map<String, Object> parseSimpleJson(String json) {
        return (Map<String, Object>) new JsonParser(json).parse();
    }

    private static final class JsonParser {
        private final String s;
        private int p = 0;
        JsonParser(String s) { this.s = s; }
        Object parse() {
            skip();
            if (p >= s.length()) return null;
            char c = s.charAt(p);
            if (c == '{') return obj();
            if (c == '[') return arr();
            if (c == '"') return str();
            if (c == 't' || c == 'f') { boolean b = s.startsWith("true", p); p += b ? 4 : 5; return b; }
            if (c == 'n') { p += 4; return null; }
            int st = p;
            while (p < s.length() && "-0123456789.eE+".indexOf(s.charAt(p)) >= 0) p++;
            String num = s.substring(st, p);
            return num.contains(".") ? Double.parseDouble(num) : Long.parseLong(num);
        }
        Map<String, Object> obj() {
            Map<String, Object> m = new LinkedHashMap<>();
            p++; skip();
            if (p < s.length() && s.charAt(p) == '}') { p++; return m; }
            while (p < s.length()) {
                skip(); String k = str(); skip(); p++;
                m.put(k, parse()); skip();
                if (p < s.length() && s.charAt(p) == ',') { p++; continue; }
                if (p < s.length() && s.charAt(p) == '}') { p++; break; }
            }
            return m;
        }
        List<Object> arr() {
            List<Object> l = new ArrayList<>();
            p++; skip();
            if (p < s.length() && s.charAt(p) == ']') { p++; return l; }
            while (p < s.length()) {
                l.add(parse()); skip();
                if (p < s.length() && s.charAt(p) == ',') { p++; continue; }
                if (p < s.length() && s.charAt(p) == ']') { p++; break; }
            }
            return l;
        }
        String str() {
            p++;
            StringBuilder sb = new StringBuilder();
            while (p < s.length()) {
                char c = s.charAt(p++);
                if (c == '"') break;
                if (c == '\\' && p < s.length()) {
                    char e = s.charAt(p++);
                    if (e == 'n') sb.append('\n');
                    else if (e == 'r') sb.append('\r');
                    else if (e == 't') sb.append('\t');
                    else if (e == 'u' && p + 4 <= s.length()) { sb.append((char) Integer.parseInt(s.substring(p, p + 4), 16)); p += 4; }
                    else sb.append(e);
                } else sb.append(c);
            }
            return sb.toString();
        }
        void skip() { while (p < s.length() && Character.isWhitespace(s.charAt(p))) p++; }
    }
}
