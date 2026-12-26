package com.deepcloud.tvbox;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.util.*;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/**
 * iOS 15.5+ 进程内 OpenJDK Mobile Zero 宿主入口（Phase 1，纯 Java/DEX，无 Unicorn/unidbg）。
 * 由 AppleRuntime.m 通过 JNI 调用 {@link #request(String)}，严禁调用 System.exit 或派生子进程。
 */
public final class AppleBootstrap {
    private AppleBootstrap() {}

    static {
        System.setProperty("tvbox.apple", "true");
    }

    public static String request(String input) {
        try {
            if (input == null || input.trim().isEmpty()) {
                return errorJson("invalid_request", "Empty JSON request");
            }
            Map<String, Object> req = PcSpiderRunner.parseSimpleJson(input);
            if (req == null) {
                return errorJson("invalid_request", "Malformed JSON request");
            }
            String cmd = str(req.get("command"));
            if (cmd.isEmpty()) cmd = str(req.get("op"));
            if (cmd.isEmpty()) cmd = "invoke";

            if ("trim".equals(cmd)) {
                return okJson(PcSpiderRunner.trimIdleLoaders());
            }
            if ("ping".equals(cmd)) {
                Map<String, Object> info = new LinkedHashMap<>();
                info.put("javaVersion", System.getProperty("java.version"));
                info.put("mode", "ios-zero-phase1");
                return okJson(info);
            }
            if ("dex2jar".equals(cmd)) {
                return handleDex2Jar(str(req.get("src")), str(req.get("dst")));
            }
            if ("invoke".equals(cmd)) {
                return handleInvoke(req);
            }
            return errorJson("unsupported_command", "Unsupported command: " + cmd);
        } catch (Throwable t) {
            Throwable root = t.getCause() != null ? t.getCause() : t;
            String msg = root.getClass().getSimpleName() + ": " + root.getMessage();
            String code = isNativeError(msg) ? "requires_android_native" : "embedded_request";
            return errorJson(code, msg);
        }
    }

    private static String handleInvoke(Map<String, Object> req) throws Exception {
        String jarPath = str(req.get("jarPath"));
        String className = str(req.get("className"));
        List<String> classCandidates = toStringList(req.get("classCandidates"));
        if (!className.isEmpty() && !classCandidates.contains(className)) {
            classCandidates.add(className);
        }
        String method = str(req.get("method"));
        String ext = str(req.get("ext"));
        List<String> depJars = toStringList(req.get("depJars"));
        List<Object> callArgs = req.get("args") instanceof List
            ? new ArrayList<>((List<?>) req.get("args"))
            : Collections.emptyList();
        if (Boolean.TRUE.equals(req.get("resetInstance"))) {
            PcSpiderRunner.trimIdleLoaders();
        }
        Object data = PcSpiderRunner.invoke(jarPath, depJars, classCandidates, method, ext, callArgs);
        return okJson(data);
    }

    /**
     * 进程内反射调用 dex2jar（不派生子进程），并保留原包非 dex 资源文件。
     */
    private static String handleDex2Jar(String srcPath, String dstPath) throws Exception {
        if (srcPath.isEmpty() || dstPath.isEmpty()) {
            return errorJson("invalid_request", "dex2jar requires src and dst paths");
        }
        File src = new File(srcPath);
        File dst = new File(dstPath);
        if (!src.isFile()) {
            return errorJson("missing_file", "Source DEX/JAR not found: " + srcPath);
        }
        try {
            Class<?> cmdClass = Class.forName("com.googlecode.dex2jar.tools.Dex2jarCmd");
            Method mainMethod = cmdClass.getMethod("main", String[].class);
            mainMethod.invoke(null, (Object) new String[]{"-f", "-o", dst.getAbsolutePath(), src.getAbsolutePath()});
        } catch (ClassNotFoundException e) {
            return errorJson("dex2jar_missing", "In-process dex2jar libraries are not bundled in JavaHost/lib");
        }
        if (!dst.isFile() || dst.length() == 0) {
            return errorJson("dex2jar_failed", "In-process dex2jar produced no output");
        }
        mergeNonDexEntries(src, dst);
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("dst", dst.getAbsolutePath());
        out.put("size", dst.length());
        return okJson(out);
    }

    private static void mergeNonDexEntries(File rawJar, File outJar) {
        if (!isZipFile(rawJar)) return;
        File temp = new File(outJar.getAbsolutePath() + ".merge");
        Set<String> seen = new HashSet<>();
        byte[] buf = new byte[8192];
        try (ZipOutputStream zos = new ZipOutputStream(new FileOutputStream(temp))) {
            try (ZipFile existing = new ZipFile(outJar)) {
                Enumeration<? extends ZipEntry> entries = existing.entries();
                while (entries.hasMoreElements()) {
                    ZipEntry e = entries.nextElement();
                    if (!seen.add(e.getName())) continue;
                    zos.putNextEntry(new ZipEntry(e.getName()));
                    if (!e.isDirectory()) copyStream(existing.getInputStream(e), zos, buf);
                    zos.closeEntry();
                }
            }
            try (ZipFile raw = new ZipFile(rawJar)) {
                Enumeration<? extends ZipEntry> entries = raw.entries();
                while (entries.hasMoreElements()) {
                    ZipEntry e = entries.nextElement();
                    String lower = e.getName().toLowerCase(Locale.ROOT);
                    if (lower.endsWith(".dex") || !seen.add(e.getName())) continue;
                    zos.putNextEntry(new ZipEntry(e.getName()));
                    if (!e.isDirectory()) copyStream(raw.getInputStream(e), zos, buf);
                    zos.closeEntry();
                }
            }
        } catch (Exception ignored) {
            if (temp.exists()) temp.delete();
            return;
        }
        if (temp.isFile() && temp.length() > 0 && outJar.delete()) {
            temp.renameTo(outJar);
        } else if (temp.exists()) {
            temp.delete();
        }
    }

    private static boolean isZipFile(File file) {
        try (InputStream in = new FileInputStream(file)) {
            int b0 = in.read();
            int b1 = in.read();
            return b0 == 0x50 && b1 == 0x4b;
        } catch (Exception ignored) {
            return false;
        }
    }

    private static void copyStream(InputStream in, ZipOutputStream out, byte[] buf) throws Exception {
        try (InputStream src = in) {
            int n;
            while ((n = src.read(buf)) > 0) out.write(buf, 0, n);
        }
    }

    private static boolean isNativeError(String msg) {
        return msg.contains("UnsatisfiedLinkError") || msg.contains("BaseSpiderGuard") ||
               msg.contains("DexNative") || msg.contains("wexguard") || msg.contains("oOoOoOo");
    }

    private static List<String> toStringList(Object raw) {
        List<String> out = new ArrayList<>();
        if (raw instanceof List) {
            for (Object item : (List<?>) raw) {
                String s = str(item);
                if (!s.isEmpty()) out.add(s);
            }
        }
        return out;
    }

    private static String str(Object o) {
        return o == null ? "" : String.valueOf(o).trim();
    }

    private static String okJson(Object data) {
        return "{\"ok\":true,\"data\":" + PcSpiderRunner.toJson(data) + "}";
    }

    private static String errorJson(String code, String message) {
        return "{\"ok\":false,\"errorCode\":" + PcSpiderRunner.jsonStr(code) +
               ",\"error\":" + PcSpiderRunner.jsonStr(message == null ? "error" : message) + "}";
    }
}
