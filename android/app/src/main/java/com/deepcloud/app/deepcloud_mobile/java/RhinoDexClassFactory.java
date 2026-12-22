package com.deepcloud.app.deepcloud_mobile.java;

import com.android.dx.command.dexer.Main;
import dalvik.system.DexClassLoader;
import org.mozilla.javascript.GeneratedClassLoader;

import java.io.File;
import java.io.FileOutputStream;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicLong;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * 纯 Java Rhino `JavaAdapter` / `.class` -> `.dex` 编译装载器：
 * 通过 `dalvik-dx` 将动态生成的类转为只读 `.dex` 后交给 Android `DexClassLoader`。
 */
final class RhinoDexClassFactory extends ClassLoader implements GeneratedClassLoader {
    private final ClassLoader parentLoader;
    private final File cacheDir;
    private final List<DexClassLoader> dexLoaders = new CopyOnWriteArrayList<>();
    private final AtomicLong seq = new AtomicLong(0L);

    RhinoDexClassFactory(ClassLoader parentLoader, File cacheDir) {
        super(parentLoader);
        this.parentLoader = parentLoader;
        this.cacheDir = cacheDir;
        if (!cacheDir.exists()) {
            cacheDir.mkdirs();
        }
    }

    @Override
    public void linkClass(Class<?> aClass) {
        // DexClassLoader links classes on load.
    }

    @Override
    public synchronized Class<?> defineClass(String name, byte[] data) {
        if (!cacheDir.exists()) cacheDir.mkdirs();
        String id = System.currentTimeMillis() + "_" + seq.incrementAndGet();
        File classJar = new File(cacheDir, "cls_" + id + ".jar");
        File dexJar = new File(cacheDir, "dex_" + id + ".jar");
        try {
            try (ZipOutputStream zos = new ZipOutputStream(new FileOutputStream(classJar))) {
                zos.putNextEntry(new ZipEntry(name.replace('.', '/') + ".class"));
                zos.write(data);
                zos.closeEntry();
            }
            Main.Arguments args = new Main.Arguments();
            args.fileNames = new String[]{classJar.getAbsolutePath()};
            args.outName = dexJar.getAbsolutePath();
            args.jarOutput = true;
            Main.run(args);
            if (dexJar.exists() && dexJar.canWrite()) {
                dexJar.setReadOnly();
            }
            DexClassLoader loader = new DexClassLoader(dexJar.getAbsolutePath(), cacheDir.getAbsolutePath(), null, parentLoader);
            dexLoaders.add(loader);
            return loader.loadClass(name);
        } catch (Throwable t) {
            throw new RuntimeException("Failed to define Rhino adapter class: " + name + " (" + t.getMessage() + ")", t);
        } finally {
            classJar.delete();
        }
    }

    @Override
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
        Class<?> loaded = findLoadedClass(name);
        if (loaded != null) return loaded;
        for (DexClassLoader loader : dexLoaders) {
            try {
                return loader.loadClass(name);
            } catch (ClassNotFoundException ignored) {
            }
        }
        return parentLoader.loadClass(name);
    }
}
