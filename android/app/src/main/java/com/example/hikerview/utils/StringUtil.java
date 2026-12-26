package com.example.hikerview.utils;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/**
 * 兼容原版海阔视界 `com.example.hikerview.utils.StringUtil` 纯 Java 实现。
 */
public final class StringUtil {
    private StringUtil() {}

    public static boolean isEmpty(String s) {
        return s == null || s.isEmpty();
    }

    public static boolean isNotEmpty(String s) {
        return s != null && !s.isEmpty();
    }

    public static String md5(String s) {
        return digest("MD5", s);
    }

    public static String sha256(String s) {
        return digest("SHA-256", s);
    }

    private static String digest(String algo, String s) {
        try {
            byte[] bytes = MessageDigest.getInstance(algo).digest((s == null ? "" : s).getBytes(StandardCharsets.UTF_8));
            char[] hex = new char[bytes.length * 2];
            char[] table = "0123456789abcdef".toCharArray();
            for (int i = 0; i < bytes.length; i++) {
                int v = bytes[i] & 0xFF;
                hex[i * 2] = table[v >>> 4];
                hex[i * 2 + 1] = table[v & 0x0F];
            }
            return new String(hex);
        } catch (Throwable ignored) {
            return "";
        }
    }
}
