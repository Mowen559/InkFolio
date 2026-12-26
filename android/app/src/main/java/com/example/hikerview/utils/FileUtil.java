package com.example.hikerview.utils;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/**
 * 兼容原版海阔视界 `com.example.hikerview.utils.FileUtil` 常用静态方法。
 */
public final class FileUtil {
    private FileUtil() {}

    public static String fileToString(String path) {
        try {
            File f = new File(path);
            if (!f.exists() || !f.isFile()) return "";
            return new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
        } catch (Throwable ignored) {
            return "";
        }
    }

    public static boolean stringToFile(String content, String path) {
        try {
            File f = new File(path);
            File parent = f.getParentFile();
            if (parent != null && !parent.exists()) parent.mkdirs();
            Files.write(f.toPath(), (content == null ? "" : content).getBytes(StandardCharsets.UTF_8));
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    public static byte[] toBytes(InputStream stream) {
        if (stream == null) return new byte[0];
        try (InputStream in = stream; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
            }
            return out.toByteArray();
        } catch (Throwable ignored) {
            return new byte[0];
        }
    }

    public static InputStream toInputStream(byte[] bytes) {
        return new ByteArrayInputStream(bytes == null ? new byte[0] : bytes);
    }
}
