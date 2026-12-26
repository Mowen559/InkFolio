package com.deepcloud.app.deepcloud_mobile.java;

import com.example.hikerview.utils.AesUtil;
import com.example.hikerview.utils.FileUtil;
import com.example.hikerview.utils.StringUtil;
import org.junit.Test;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;

import static org.junit.Assert.*;

public class JavaRhinoEnhancerTest {
    @Test
    public void testRhinoEvalBigIntegerAndJavaRefHandleAndFileUtil() throws Exception {
        assertTrue(RhinoJavaEnhancer.isAvailable());
        JavaReflectionSession session = new JavaReflectionSession(JavaRhinoEnhancerTest.class.getClassLoader(), true);
        try {
            Map<String, Object> evalReq = new HashMap<>();
            evalReq.put("op", "rhino_eval");
            evalReq.put("script", "var bi = new java.math.BigInteger(seed); String(bi.add(java.math.BigInteger.TEN).toString());");
            Map<String, Object> args = new HashMap<>();
            args.put("seed", "32");
            evalReq.put("args", args);
            assertEquals("42", session.execute(evalReq));

            Map<String, Object> refReq = new HashMap<>();
            refReq.put("op", "rhino_eval");
            refReq.put("script", "new java.lang.StringBuilder('ab');");
            Object refObj = session.execute(refReq);
            assertTrue(refObj instanceof Map);
            Map<?, ?> refMap = (Map<?, ?>) refObj;
            assertNotNull(refMap.get("__javaRef"));
            assertTrue(refMap.get("methods") instanceof List);
            assertTrue(((List<?>) refMap.get("methods")).contains("append"));

            RhinoJavaEnhancer.clearCompiledCacheForTesting();
            assertEquals(0, RhinoJavaEnhancer.compiledCacheSizeForTesting());
            assertEquals("42", session.execute(evalReq));
            assertEquals(1, RhinoJavaEnhancer.compiledCacheSizeForTesting());
            assertEquals("42", session.execute(evalReq));
            assertEquals(1, RhinoJavaEnhancer.compiledCacheSizeForTesting());

            Map<String, Object> passBackReq = new HashMap<>();
            passBackReq.put("op", "rhino_eval");
            passBackReq.put("script", "String(sb.append('cd').toString());");
            Map<String, Object> passArgs = new HashMap<>();
            passArgs.put("sb", refObj);
            passBackReq.put("args", passArgs);
            assertEquals("abcd", session.execute(passBackReq));

            byte[] rawBytes = "stream-bytes-123".getBytes(StandardCharsets.UTF_8);
            assertArrayEquals(rawBytes, FileUtil.toBytes(FileUtil.toInputStream(rawBytes)));
            assertEquals("hello", AesUtil.decrypt("k1", AesUtil.encrypt("k1", "hello")));
            assertFalse(StringUtil.md5("abc").isEmpty());
        } finally {
            session.close();
        }
    }

    @Test
    public void testCryptoJavaAssetCompilesUnderRhinoEs6() throws Exception {
        File asset = null;
        for (String p : Arrays.asList("assets/shims/crypto-java.js", "../assets/shims/crypto-java.js", "../../assets/shims/crypto-java.js")) {
            File f = new File(p);
            if (f.exists()) { asset = f; break; }
        }
        assertNotNull("crypto-java.js asset missing", asset);
        String src = new String(Files.readAllBytes(asset.toPath()), StandardCharsets.UTF_8);
        org.mozilla.javascript.Context cx = org.mozilla.javascript.Context.enter();
        try {
            cx.setOptimizationLevel(-1);
            cx.setLanguageVersion(org.mozilla.javascript.Context.VERSION_ES6);
            cx.compileString(src, "crypto-java.js", 1, null);
        } finally {
            org.mozilla.javascript.Context.exit();
        }
    }
}
