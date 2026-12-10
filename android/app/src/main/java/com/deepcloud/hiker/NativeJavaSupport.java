// Generated from packages/hiker-shims/jvm/shared; do not edit.
package com.deepcloud.hiker;

import java.util.*;

/** Metadata and ownership for opt-in calls; not an Android permission sandbox. */
public final class NativeJavaSupport {
    private NativeJavaSupport() {}

    public static void validate(Object value, String token, int depth) {
        if (depth > 8) throw new IllegalArgumentException("Java argument depth limit");
        if (value instanceof Map) {
            Map<?, ?> map = (Map<?, ?>) value;
            if (!token.equals(map.get("__javaSession"))) throw new IllegalArgumentException("Java reference session mismatch");
        } else if (value instanceof List) {
            for (Object item : (List<?>) value) validate(item, token, depth + 1);
        }
    }

    public static Map<String, Object> error(Throwable error) {
        Map<String, Object> result = new LinkedHashMap<>();
        List<Object> causes = new ArrayList<>();
        for (int i = 0; error != null && i < 4; i++, error = error.getCause()) {
            Map<String, Object> entry = new LinkedHashMap<>();
            entry.put("type", error.getClass().getName());
            String message = error.getMessage();
            entry.put("message", message == null ? "" : message.substring(0, Math.min(message.length(), 2048)));
            causes.add(entry);
        }
        result.put("causes", causes);
        return result;
    }
}
