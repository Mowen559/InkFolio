# 保护 Flutter / QuickJS / InAppWebView / MediaKit / Sqflite 反射与 JNI 符号
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

-keep class com.pichillilorenzo.flutter_inappwebview_android.** { *; }
-keep class com.abner.flutter_js.** { *; }
-keep class io.abner.flutter_js.** { *; }
-keep class com.alexmercerind.media_kit_video.** { *; }
-keep class com.tekartik.sqflite.** { *; }

-keep class * extends com.github.catvod.crawler.Spider { *; }
-keep class com.deepcloud.app.deepcloud_mobile.node.** { *; }
-keep class com.deepcloud.app.deepcloud_mobile.thunder.** { *; }
-keep class com.xunlei.** { *; }
-keep class org.mozilla.javascript.** { *; }
-keep class com.deepcloud.app.deepcloud_mobile.java.** { *; }
-dontwarn org.mozilla.javascript.**
-keep class org.jsoup.** { *; }
-keep class com.example.hikerview.** { *; }
-keep class com.lxj.xpopup.** { *; }
-keep class com.android.dx.** { *; }
-dontwarn com.android.dx.**
-dontwarn dalvik.**

-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Flutter 引擎内置可选 Play Core Deferred Components 依赖，非 Play 商店分发包忽略未引入告警
-dontwarn com.google.android.play.core.**
