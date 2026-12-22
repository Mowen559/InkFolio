package com.example.hikerview.ui;

import android.app.Activity;

/**
 * 海阔视界原生包名轻量兼容桩（供第三方规则库如 hikerPop.js 等直接调用 getInstance/getCurrentActivity 时免崩溃）。
 */
public final class ActivityManager {
    private static final ActivityManager INSTANCE = new ActivityManager();

    private ActivityManager() {}

    public static ActivityManager getInstance() {
        return INSTANCE;
    }

    public Activity getCurrentActivity() {
        return null;
    }

    public void finishActivity() {}

    public void finishActivity(Activity activity) {}

    public void finishAllActivity() {}
}
