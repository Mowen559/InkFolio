package com.example.hikerview.utils;

import java.nio.charset.StandardCharsets;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * 兼容原版海阔视界 `com.example.hikerview.utils.AesUtil` 纯 Java 实现。
 */
public final class AesUtil {
    private AesUtil() {}

    public static String encrypt(String key, String data) {
        try {
            byte[] padded = padHikerKey(key);
            if (padded == null) return "";
            Cipher cipher = Cipher.getInstance("AES/ECB/PKCS5Padding");
            cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(padded, "AES"));
            byte[] enc = cipher.doFinal((data == null ? "" : data).getBytes(StandardCharsets.UTF_8));
            return Base64.getEncoder().encodeToString(enc);
        } catch (Throwable ignored) {
            return "";
        }
    }

    public static String decrypt(String key, String data) {
        try {
            byte[] padded = padHikerKey(key);
            if (padded == null || data == null) return "";
            Cipher cipher = Cipher.getInstance("AES/ECB/PKCS5Padding");
            cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(padded, "AES"));
            byte[] raw = Base64.getMimeDecoder().decode(data.trim());
            return new String(cipher.doFinal(raw), StandardCharsets.UTF_8);
        } catch (Throwable ignored) {
            return "";
        }
    }

    public static String encrypt(String data, String key, String iv, String mode) {
        return transform(Cipher.ENCRYPT_MODE, data, key, iv, mode);
    }

    public static String decrypt(String data, String key, String iv, String mode) {
        return transform(Cipher.DECRYPT_MODE, data, key, iv, mode);
    }

    private static String transform(int op, String text, String key, String iv, String mode) {
        try {
            String tr = (mode == null || mode.isEmpty() ? "AES/CBC/PKCS5Padding" : mode).replace("PKCS7Padding", "PKCS5Padding");
            Cipher cipher = Cipher.getInstance(tr);
            SecretKeySpec spec = new SecretKeySpec((key == null ? "" : key).getBytes(StandardCharsets.UTF_8), "AES");
            if (iv != null && !iv.isEmpty()) {
                cipher.init(op, spec, new IvParameterSpec(iv.getBytes(StandardCharsets.UTF_8)));
            } else {
                cipher.init(op, spec);
            }
            if (op == Cipher.ENCRYPT_MODE) {
                return Base64.getEncoder().encodeToString(cipher.doFinal((text == null ? "" : text).getBytes(StandardCharsets.UTF_8)));
            }
            return new String(cipher.doFinal(Base64.getMimeDecoder().decode(text.trim())), StandardCharsets.UTF_8);
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static byte[] padHikerKey(String key) {
        if (key == null) return null;
        byte[] src = key.getBytes(StandardCharsets.UTF_8);
        if (src.length > 32) return null;
        byte[] padded = new byte[32];
        for (int i = 0; i < 32; i++) padded[i] = 0x30;
        System.arraycopy(src, 0, padded, 0, src.length);
        return padded;
    }
}
