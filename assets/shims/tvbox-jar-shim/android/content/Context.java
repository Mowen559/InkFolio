package android.content;

import java.io.File;

/**
 * 极简中立 Android Context Shim（供 PC JVM 沙箱加载 TVBox Spider 类时满足签名与缓存目录需求）。
 */
public class Context {
    private final File filesDir;
    private final File cacheDir;

    public Context() {
        String tmp = System.getProperty("java.io.tmpdir", ".");
        this.filesDir = new File(tmp, "deepcloud_tvbox_files");
        this.cacheDir = new File(tmp, "deepcloud_tvbox_cache");
        this.filesDir.mkdirs();
        this.cacheDir.mkdirs();
    }

    public Context getApplicationContext() { return this; }
    public File getFilesDir() { return filesDir; }
    public File getCacheDir() { return cacheDir; }
    public String getPackageName() { return "com.deepcloud.tvbox.shim"; }
}
