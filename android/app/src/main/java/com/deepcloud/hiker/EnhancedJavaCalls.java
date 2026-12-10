// Generated from packages/hiker-shims/jvm/shared; do not edit.
package com.deepcloud.hiker;

import java.lang.reflect.*;
import java.util.*;

/** Optional matcher. Called only after the legacy matcher found no candidate. */
public final class EnhancedJavaCalls {
    private EnhancedJavaCalls() {}

    public static Object[] select(List<?> candidates, List<?> args, Map<Integer, Object> objects) {
        Object[] best = null;
        int bestScore = Integer.MAX_VALUE;
        boolean ambiguous = false;
        for (Object candidate : candidates) {
            Object executable = candidate;
            try {
                Object[] converted = arguments(executable, args, objects);
                int score = variable(executable) ? 100 : 0;
                Class<?>[] types = parameters(executable);
                for (Class<?> type : types) if (type == Object.class) score += 10;
                if (score < bestScore) {
                    best = new Object[]{executable, converted};
                    bestScore = score;
                    ambiguous = false;
                } else if (score == bestScore && !executable.equals(best[0])) {
                    ambiguous = true;
                }
            } catch (IllegalArgumentException ignored) { /* Not compatible. */ }
        }
        if (ambiguous) throw new IllegalArgumentException("Ambiguous enhanced Java member");
        if (best == null) throw new IllegalArgumentException("NO_COMPATIBLE_MEMBER");
        return best;
    }

    private static Object[] arguments(Object member, List<?> args, Map<Integer, Object> objects) {
        Class<?>[] types = parameters(member);
        int fixed = variable(member) ? types.length - 1 : types.length;
        if (args.size() < fixed || (!variable(member) && args.size() != fixed)) {
            throw new IllegalArgumentException("Arity mismatch");
        }
        Object[] result = new Object[types.length];
        for (int i = 0; i < fixed; i++) result[i] = convert(args.get(i), types[i], objects, 0);
        if (!variable(member)) return result;
        Class<?> arrayType = types[fixed];
        if (args.size() == types.length && (args.get(fixed) == null || args.get(fixed) instanceof List)) {
            result[fixed] = convert(args.get(fixed), arrayType, objects, 0);
        } else {
            Object tail = Array.newInstance(arrayType.getComponentType(), args.size() - fixed);
            for (int i = fixed; i < args.size(); i++) {
                Array.set(tail, i - fixed, convert(args.get(i), arrayType.getComponentType(), objects, 0));
            }
            result[fixed] = tail;
        }
        return result;
    }

    private static Object convert(Object value, Class<?> type, Map<Integer, Object> objects, int depth) {
        if (depth > 8) throw new IllegalArgumentException("Java argument depth limit");
        if (value instanceof Map) {
            Object id = ((Map<?, ?>) value).get("__javaRef");
            value = id instanceof Number ? objects.get(((Number) id).intValue()) : null;
            if (value == null) throw new IllegalArgumentException("Invalid Java reference");
        }
        if (value == null) {
            if (type.isPrimitive()) throw new IllegalArgumentException("Null primitive");
            return null;
        }
        if (type.isArray() && value instanceof List) {
            List<?> list = (List<?>) value;
            if (list.size() > 65536) throw new IllegalArgumentException("Java array limit");
            Object array = Array.newInstance(type.getComponentType(), list.size());
            for (int i = 0; i < list.size(); i++) {
                Array.set(array, i, convert(list.get(i), type.getComponentType(), objects, depth + 1));
            }
            return array;
        }
        if (value instanceof List) throw new IllegalArgumentException("Expected Java array");
        if (value instanceof Number && isIntegral(type)) number((Number) value, type);
        if (type.isInstance(value)) return value;
        if (type == boolean.class && value instanceof Boolean) return value;
        if ((type == char.class || type == Character.class) && value instanceof String && ((String) value).length() == 1) {
            return ((String) value).charAt(0);
        }
        if (value instanceof Number) return number((Number) value, type);
        throw new IllegalArgumentException("Unsupported Java argument: " + type.getName());
    }

    private static Object number(Number value, Class<?> type) {
        double n = value.doubleValue();
        if ((Double.isInfinite(n) || Double.isNaN(n))) throw new IllegalArgumentException("Non-finite number");
        if (type == double.class || type == Double.class) return n;
        if ((type == float.class || type == Float.class) && Math.abs(n) <= Float.MAX_VALUE) return value.floatValue();
        if (n != Math.rint(n) || Math.abs(n) > 9007199254740991d) throw new IllegalArgumentException("Unsafe integer");
        if ((type == byte.class || type == Byte.class) && n >= -128 && n <= 255) return value.byteValue();
        if ((type == short.class || type == Short.class) && n >= Short.MIN_VALUE && n <= Short.MAX_VALUE) return value.shortValue();
        if ((type == int.class || type == Integer.class) && n >= Integer.MIN_VALUE && n <= Integer.MAX_VALUE) return value.intValue();
        if (type == long.class || type == Long.class) return value.longValue();
        throw new IllegalArgumentException("Numeric range or type mismatch");
    }

    private static boolean isIntegral(Class<?> type) {
        return type == byte.class || type == Byte.class || type == short.class || type == Short.class
            || type == int.class || type == Integer.class || type == long.class || type == Long.class;
    }

    // Executable is unavailable on older Android TV/API 23 devices.
    private static boolean variable(Object member) {
        return member instanceof Constructor ? ((Constructor<?>) member).isVarArgs() : ((Method) member).isVarArgs();
    }

    private static Class<?>[] parameters(Object member) {
        return member instanceof Constructor ? ((Constructor<?>) member).getParameterTypes() : ((Method) member).getParameterTypes();
    }
}
