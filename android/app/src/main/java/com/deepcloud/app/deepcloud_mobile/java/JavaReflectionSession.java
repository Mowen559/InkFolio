package com.deepcloud.app.deepcloud_mobile.java;

import java.io.File;
import java.lang.reflect.*;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;

/** Public-member reflection with references owned by one rule session. */
public final class JavaReflectionSession {
    private final Map<Integer, Object> objects = new HashMap<>();
    private static final AtomicInteger NEXT_ID = new AtomicInteger();
    private boolean closed;
    private ClassLoader loader;
    private File cacheDir;
    private final boolean enhanced;
    private final String token = UUID.randomUUID().toString();

    public JavaReflectionSession(ClassLoader loader) { this(loader, false); }
    public JavaReflectionSession(ClassLoader loader, boolean enhanced) { this.loader = loader; this.enhanced = enhanced; }
    public void setLoader(ClassLoader loader) { this.loader = loader; }
    public void setCacheDir(File cacheDir) { this.cacheDir = cacheDir; }
    public void close() { closed = true; objects.clear(); loader = null; }

    public Object execute(Map<String, Object> request) throws Exception {
        if (closed) throw new IllegalStateException("Java session is closed");
        String op = String.valueOf(request.get("op"));
        if ("rhino_eval".equals(op)) {
            String script = request.get("script") == null ? "" : String.valueOf(request.get("script"));
            Map<String, Object> resolvedArgs = new LinkedHashMap<>();
            if (request.get("args") instanceof Map<?, ?>) {
                Map<?, ?> rawMap = (Map<?, ?>) request.get("args");
                if (enhanced) com.deepcloud.hiker.NativeJavaSupport.validate(new ArrayList<>(rawMap.values()), token, 0);
                for (Map.Entry<?, ?> entry : rawMap.entrySet()) {
                    if (entry.getKey() != null) {
                        resolvedArgs.put(String.valueOf(entry.getKey()), resolveArgRef(entry.getValue()));
                    }
                }
            }
            return RhinoJavaEnhancer.eval(loader, cacheDir, script, resolvedArgs, this);
        }
        if (enhanced && request.get("args") != null) com.deepcloud.hiker.NativeJavaSupport.validate(request.get("args"), token, 0);
        String name = String.valueOf(request.get("name"));
        if ("probe".equals(op)) {
            try { Class.forName(name, false, loader); return true; }
            catch (ClassNotFoundException | LinkageError ignored) { return false; }
        }
        if ("load".equals(op)) return encode(Class.forName(name, true, loader), 0);
        if ("release".equals(op)) {
            Object h = request.get("handle");
            if (h instanceof Number) objects.remove(((Number) h).intValue());
            return true;
        }
        Object object = objects.get(((Number) request.get("handle")).intValue());
        if (object == null) throw new IllegalStateException("Unknown or released Java reference");
        Class<?> type = object instanceof Class ? (Class<?>) object : object.getClass();
        Object receiver = object instanceof Class ? null : object;
        if ("member".equals(op)) {
            if ("class".equals(name)) return map("kind", "field", "value", encode(type, 0));
            try {
                Field field = type.getField(name);
                if (receiver == null && !Modifier.isStatic(field.getModifiers())) throw new NoSuchFieldException(name);
                return map("kind", "field", "value", encode(field.get(receiver), 0));
            } catch (NoSuchFieldException ignored) {
                for (Method method : type.getMethods()) {
                    if (method.getName().equals(name) && (receiver != null || Modifier.isStatic(method.getModifiers()))) {
                        return map("kind", "method");
                    }
                }
                throw new NoSuchFieldException(name);
            }
        }
        if ("set".equals(op)) {
            Field field = type.getField(name);
            field.set(receiver, convert(request.get("value"), field.getType(), 0));
            return true;
        }
        List<?> args = request.get("args") instanceof List ? (List<?>) request.get("args") : Collections.emptyList();
        if (args.size() > 32) throw new IllegalArgumentException("Java argument limit");
        List<Object> candidates = new ArrayList<>();
        if ("construct".equals(op) && object instanceof Class) candidates.addAll(Arrays.asList(type.getConstructors()));
        else if ("call".equals(op)) {
            for (Method method : type.getMethods()) {
                if (method.getName().equals(name) && (receiver != null || Modifier.isStatic(method.getModifiers()))) candidates.add(method);
            }
        } else throw new IllegalArgumentException("Unsupported Java operation: " + op);
        Collections.sort(candidates, new Comparator<Object>() {
            public int compare(Object first, Object second) { return first.toString().compareTo(second.toString()); }
        });
        Object selected = null;
        Object[] converted = null;
        int best = Integer.MAX_VALUE;
        for (Object candidate : candidates) {
            Class<?>[] parameters = candidate instanceof Constructor
                ? ((Constructor<?>) candidate).getParameterTypes() : ((Method) candidate).getParameterTypes();
            boolean varargs = candidate instanceof Constructor ? ((Constructor<?>) candidate).isVarArgs() : ((Method) candidate).isVarArgs();
            if (varargs || parameters.length != args.size()) continue;
            try {
                Object[] values = new Object[args.size()];
                int score = 0;
                for (int i = 0; i < values.length; i++) {
                    values[i] = convert(args.get(i), parameters[i], 0);
                    score += conversionScore(args.get(i), parameters[i]);
                }
                if (score < best) { best = score; selected = candidate; converted = values; }
            } catch (IllegalArgumentException ignored) { /* Try the next public overload. */ }
        }
        if (selected == null && enhanced) {
            try {
                Object[] match = com.deepcloud.hiker.EnhancedJavaCalls.select(candidates, args, objects);
                selected = match[0]; converted = (Object[]) match[1];
            } catch (IllegalArgumentException e) {
                if ("NO_COMPATIBLE_MEMBER".equals(e.getMessage())) {
                    throw new NoSuchMethodException(type.getName() + "." + name + " has no compatible public overload (args=" + args.size() + ")");
                }
                throw e;
            }
        }
        if (selected == null) throw new NoSuchMethodException(type.getName() + "." + name + " has no compatible public overload");
        Object result = selected instanceof Constructor
            ? ((Constructor<?>) selected).newInstance(converted)
            : ((Method) selected).invoke(receiver, converted);
        return selected instanceof Constructor ? reference(result) : encode(result, 0);
    }

    private Object convert(Object input, Class<?> type, int depth) {
        if (depth > 8) throw new IllegalArgumentException("Java argument depth limit");
        Object value = input;
        if (input instanceof Map) {
            Object handle = ((Map<?, ?>) input).get("__javaRef");
            if (!(handle instanceof Number) || !objects.containsKey(((Number) handle).intValue())) throw new IllegalArgumentException("Invalid Java reference");
            value = objects.get(((Number) handle).intValue());
        }
        if (value == null) {
            if (type.isPrimitive()) throw new IllegalArgumentException("Null primitive");
            return null;
        }
        if (type.isInstance(value)) return value;
        if (type == boolean.class && value instanceof Boolean) return value;
        if (type == char.class && value instanceof String && ((String) value).length() == 1) return ((String) value).charAt(0);
        if (type.isArray() && value instanceof List) {
            List<?> list = (List<?>) value;
            if (list.size() > 65536) throw new IllegalArgumentException("Java array limit");
            Object array = Array.newInstance(type.getComponentType(), list.size());
            for (int i = 0; i < list.size(); i++) Array.set(array, i, convert(list.get(i), type.getComponentType(), depth + 1));
            return array;
        }
        if (value instanceof Number) {
            Number number = (Number) value;
            double n = number.doubleValue();
            if (type == double.class || type == Double.class) return n;
            if (type == float.class || type == Float.class) return number.floatValue();
            if (n != Math.rint(n)) throw new IllegalArgumentException("Fractional Java integer");
            if ((type == byte.class || type == Byte.class) && n >= -128 && n <= 255) return number.byteValue();
            if ((type == short.class || type == Short.class) && n >= Short.MIN_VALUE && n <= Short.MAX_VALUE) return number.shortValue();
            if ((type == int.class || type == Integer.class) && n >= Integer.MIN_VALUE && n <= Integer.MAX_VALUE) return number.intValue();
            if ((type == long.class || type == Long.class) && Math.abs(n) <= 9007199254740991d) return number.longValue();
        }
        throw new IllegalArgumentException("Unsupported Java argument for " + type.getName());
    }

    Object encodeValue(Object value, int depth) {
        return encode(value, depth);
    }

    private Object resolveArgRef(Object input) {
        if (input instanceof Map<?, ?>) {
            Object handle = ((Map<?, ?>) input).get("__javaRef");
            if (handle instanceof Number && objects.containsKey(((Number) handle).intValue())) {
                return objects.get(((Number) handle).intValue());
            }
        }
        return input;
    }

    private Object encode(Object value, int depth) {
        if (depth > 8) throw new IllegalArgumentException("Java result depth limit");
        if (value == null || value instanceof String || value instanceof Boolean) return value;
        if (value instanceof Character) return value.toString();
        if (value instanceof Byte || value instanceof Short || value instanceof Integer || value instanceof Float || value instanceof Double) return value;
        if (value instanceof Long && Math.abs(((Long) value).doubleValue()) <= 9007199254740991d) return value;
        if (value.getClass().isArray()) {
            int count = Array.getLength(value);
            if (count > 65536) throw new IllegalArgumentException("Java result array limit");
            List<Object> result = new ArrayList<>();
            for (int i = 0; i < count; i++) result.add(encode(Array.get(value, i), depth + 1));
            return result;
        }
        return reference(value);
    }

    private Object reference(Object value) {
        if (objects.size() >= 1024) throw new IllegalStateException("Java reference limit");
        int handle = NEXT_ID.incrementAndGet();
        objects.put(handle, value);
        Class<?> type = value instanceof Class ? (Class<?>) value : value.getClass();
        boolean isStaticClass = value instanceof Class;
        Set<String> fieldNames = new HashSet<>();
        for (Field f : type.getFields()) {
            if (!isStaticClass || Modifier.isStatic(f.getModifiers())) fieldNames.add(f.getName());
        }
        Set<String> methodNames = new LinkedHashSet<>();
        for (Method m : type.getMethods()) {
            if ((!isStaticClass || Modifier.isStatic(m.getModifiers())) && !fieldNames.contains(m.getName())) {
                methodNames.add(m.getName());
            }
        }
        Map<String, Object> ref = map("__javaRef", handle, "kind", isStaticClass ? "class" : "object",
            "name", type.getName(), "methods", new ArrayList<>(methodNames));
        if (enhanced) ref.put("__javaSession", token);
        return ref;
    }

    private static Map<String, Object> map(Object... pairs) {
        Map<String, Object> result = new HashMap<>();
        for (int i = 0; i < pairs.length; i += 2) result.put((String) pairs[i], pairs[i + 1]);
        return result;
    }

    private int conversionScore(Object input, Class<?> type) {
        Object value = input;
        if (value instanceof Map) {
            Object handle = ((Map<?, ?>) value).get("__javaRef");
            value = handle instanceof Number ? objects.get(((Number) handle).intValue()) : null;
        }
        String name = type.isPrimitive() ? type.getName() : "";
        Class<?> boxed = "int".equals(name) ? Integer.class : "long".equals(name) ? Long.class
            : "double".equals(name) ? Double.class : "float".equals(name) ? Float.class
            : "byte".equals(name) ? Byte.class : "short".equals(name) ? Short.class
            : "boolean".equals(name) ? Boolean.class : "char".equals(name) ? Character.class : type;
        if (value != null && value.getClass().equals(boxed)) return 0;
        if (value != null && type.isInstance(value)) return 8;
        return type == double.class ? 4 : type == float.class ? 3 : 2;
    }
}
