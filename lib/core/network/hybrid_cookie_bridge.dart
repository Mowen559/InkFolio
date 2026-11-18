import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../database/app_database.dart';

/// 全局原生与网络双向穿透 Cookie 共享池 (HybridCookieBridge)
/// 100% 解决规则层无须改动任何代码即可实现 Cookie 凭据双向互通：
/// 1. 规则请求前：自动自愈注入系统 WebView 与持久化 CookieJar 中的最新会话与过盾凭证
/// 2. 接口响应后：捕获到的 Set-Cookie 自动双向回写系统 WebView 原生 CookieManager 与本地文件
class HybridCookieBridge {
  static final HybridCookieBridge instance = HybridCookieBridge._internal();
  factory HybridCookieBridge() => instance;
  HybridCookieBridge._internal();

  final Map<String, String> _domainCookies = {};

  /// 标记当前是否运行在后台 Worker Isolate（后台 Isolate 无 Flutter Platform Channel，禁止触碰 sqflite/WebView）
  static bool isWorkerIsolate = false;

  /// 持久化 CookieJar 目录（由移动端应用启动时装配，避免存入系统缓存被误删）
  static String? persistentCookieDirectory;

  static String get _cookieJarDir {
    final dir = persistentCookieDirectory?.trim();
    if (dir != null && dir.isNotEmpty) {
      try {
        Directory(dir).createSync(recursive: true);
        return dir;
      } catch (_) {}
    }
    return Directory.systemTemp.path;
  }

  /// 获取指定域名的根域名 (例如 www.duse0.com -> duse0.com)
  static String getRootDomain(String host) {
    final clean = host.toLowerCase().trim();
    final parts = clean.split('.');
    if (parts.length >= 3) {
      // 兼容二级域名
      return '${parts[parts.length - 2]}.${parts.last}';
    }
    return clean;
  }

  /// 获取当前已留存的 Cookie 快照
  Map<String, String> get snapshot => Map.unmodifiable(_domainCookies);

  /// 恢复 Cookie 快照
  void restore(Map<String, String> cookies) {
    _domainCookies.addAll(cookies);
  }

  /// 清空内存 Cookie 镜像缓存（用于会话重置与单元测试）
  void clear() {
    _domainCookies.clear();
  }

  /// 从多级容器中提取目标 Host 的合并有效 Cookie
  String getMergedCookieForHost(String host, {String? ruleTitle, String? preloadedCookie}) {
    if (host.isEmpty) return preloadedCookie ?? '';
    final h = host.toLowerCase().trim();
    final root = getRootDomain(h);

    final Map<String, String> merged = {};

    void mergeFromStr(String? s) {
      if (s == null || s.trim().isEmpty) return;
      for (final seg in s.split(';')) {
        final trimmed = seg.trim();
        if (trimmed.isEmpty) continue;
        final eq = trimmed.indexOf('=');
        if (eq > 0) {
          final k = trimmed.substring(0, eq).trim();
          final v = trimmed.substring(eq + 1).trim();
          final kLower = k.toLowerCase();
          if (kLower != 'path' && kLower != 'domain' && kLower != 'expires' &&
              kLower != 'max-age' && kLower != 'samesite' && kLower != 'secure' && kLower != 'httponly') {
            merged[k] = v;
          }
        }
      }
    }

    // 1. 合并预加载 Cookie
    mergeFromStr(preloadedCookie);

    // 2. 合并根域名内存 Cookie
    if (root != h) {
      mergeFromStr(_domainCookies[root]);
    }

    // 3. 合并全限定主机内存 Cookie (优先级更高)
    mergeFromStr(_domainCookies[h]);

    // 4. 从本地文件 CookieJar 读取有效 Cookie
    final fileCookie = _readCookiesFromJarFiles(h, ruleTitle: ruleTitle);
    mergeFromStr(fileCookie);

    if (merged.isEmpty) return '';
    return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// 将新捕获的 Cookie 存储并全量分发到内存、文件与 SQLite
  void saveCookie(String host, String newCookie, {String? ruleTitle}) {
    if (host.isEmpty || newCookie.trim().isEmpty) return;
    final h = host.toLowerCase().trim();
    final cur = _domainCookies[h] ?? '';
    final combined = _mergeTwoCookieStrings(cur, newCookie);
    _domainCookies[h] = combined;

    // 若显式声明了 Domain 属性（如 Domain=.duse0.com）则自动同步到对应上级域
    String? explicitDomain;
    final domainMatch = RegExp(r'(?:^|;\s*)Domain=([^;]+)', caseSensitive: false).firstMatch(newCookie);
    if (domainMatch != null) {
      var d = domainMatch.group(1)?.trim().toLowerCase() ?? '';
      if (d.startsWith('.')) d = d.substring(1);
      if (d.isNotEmpty && d != h) {
        explicitDomain = d;
        final dCur = _domainCookies[d] ?? '';
        _domainCookies[d] = _mergeTwoCookieStrings(dCur, newCookie);
      }
    }

    // Worker Isolate 内仅更新内存镜像，数据库与原生 WebView CookieManager 统一由 Root Isolate 持久化
    if (isWorkerIsolate) return;

    // 异步同步到 SQLite 数据库
    try {
      AppDatabase.instance.putVar('$h@cookie', combined);
      if (explicitDomain != null) {
        AppDatabase.instance.putVar('$explicitDomain@cookie', _domainCookies[explicitDomain]!);
      }
      if (ruleTitle != null && ruleTitle.isNotEmpty) {
        AppDatabase.instance.putVar('$ruleTitle@cookie', combined);
      }
    } catch (_) {}

    // 异步写入本地 Netscape CookieJar 文件供 curl 直接挂载
    _writeCookiesToJarFiles(h, combined, ruleTitle: ruleTitle);
    if (explicitDomain != null) {
      _writeCookiesToJarFiles(explicitDomain, _domainCookies[explicitDomain]!, ruleTitle: ruleTitle);
    }

    // 跨端双向穿透：在主线程异步向原生 WebView CookieManager 注入
    _syncToPlatformCookieManager(h, combined);
    if (explicitDomain != null) {
      _syncToPlatformCookieManager(explicitDomain, _domainCookies[explicitDomain]!);
    }
  }

  /// 从原生系统 Webview 中抓取当前页面的全部 Cookie 并镜像入库
  Future<String> syncFromWebview(Uri uri, {String? ruleTitle}) async {
    try {
      final cookies = await CookieManager.instance().getCookies(url: WebUri.uri(uri));
      if (cookies.isEmpty) return '';
      final str = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      if (str.isNotEmpty && uri.host.isNotEmpty) {
        saveCookie(uri.host, str, ruleTitle: ruleTitle);
      }
      return str;
    } catch (e) {
      debugPrint('[HybridCookieBridge] Webview Cookie 镜像同步异常: $e');
      return '';
    }
  }

  /// 读取 Netscape CookieJar 文件
  String _readCookiesFromJarFiles(String host, {String? ruleTitle}) {
    final Map<String, String> map = {};
    void readOneFile(File f) {
      if (!f.existsSync()) return;
      try {
        final lines = f.readAsLinesSync();
        for (final line in lines) {
          final t = line.trim();
          if (t.isEmpty || t.startsWith('#')) continue;
          final parts = t.split('\t');
          if (parts.length >= 7) {
            final name = parts[5].trim();
            final value = parts[6].trim();
            if (name.isNotEmpty) map[name] = value;
          }
        }
      } catch (_) {}
    }

    final tempDir = _cookieJarDir;
    // 规则专属 CookieJar
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final safeTitle = ruleTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      readOneFile(File(p.join(tempDir, 'deepcloud_cookie_$safeTitle.txt')));
    }
    // 主机专属 CookieJar
    final safeHost = host.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    readOneFile(File(p.join(tempDir, 'deepcloud_cookie_h_$safeHost.txt')));

    if (map.isEmpty) return '';
    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// 写入 Netscape CookieJar 文件
  void _writeCookiesToJarFiles(String host, String cookieStr, {String? ruleTitle}) {
    try {
      final tempDir = _cookieJarDir;
      final safeHost = host.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final hostFile = File(p.join(tempDir, 'deepcloud_cookie_h_$safeHost.txt'));
      final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 86400 * 30;

      final lines = <String>[
        '# Netscape HTTP Cookie File',
        '# Generated by DeepCloud HybridCookieBridge',
      ];

      for (final seg in cookieStr.split(';')) {
        final trimmed = seg.trim();
        final eq = trimmed.indexOf('=');
        if (eq > 0) {
          final k = trimmed.substring(0, eq).trim();
          final v = trimmed.substring(eq + 1).trim();
          lines.add('$host\tTRUE\t/\tFALSE\t$expiry\t$k\t$v');
        }
      }

      hostFile.writeAsStringSync(lines.join('\n'));

      if (ruleTitle != null && ruleTitle.isNotEmpty) {
        final safeTitle = ruleTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final ruleFile = File(p.join(tempDir, 'deepcloud_cookie_$safeTitle.txt'));
        ruleFile.writeAsStringSync(lines.join('\n'));
      }
    } catch (_) {}
  }

  /// 跨端双向回写原生 WebView CookieManager
  Future<void> _syncToPlatformCookieManager(String host, String cookieStr) async {
    try {
      final scheme = host.startsWith('localhost') || host.startsWith('127.0.0.1') ? 'http' : 'https';
      final webUri = WebUri('$scheme://$host');
      final cm = CookieManager.instance();

      for (final seg in cookieStr.split(';')) {
        final trimmed = seg.trim();
        final eq = trimmed.indexOf('=');
        if (eq > 0) {
          final k = trimmed.substring(0, eq).trim();
          final v = trimmed.substring(eq + 1).trim();
          await cm.setCookie(
            url: webUri,
            name: k,
            value: v,
            domain: host,
            path: '/',
            isSecure: scheme == 'https',
          );
        }
      }
    } catch (_) {
      // 容错：后台无 WebView 插件绑定时静默忽略
    }
  }

  static String _mergeTwoCookieStrings(String oldCk, String newCk) {
    final Map<String, String> map = {};
    void parse(String s) {
      if (s.isEmpty) return;
      for (final seg in s.split(';')) {
        final trimmed = seg.trim();
        if (trimmed.isEmpty) continue;
        final eq = trimmed.indexOf('=');
        if (eq > 0) {
          final k = trimmed.substring(0, eq).trim();
          final v = trimmed.substring(eq + 1).trim();
          final kLower = k.toLowerCase();
          if (kLower != 'path' && kLower != 'domain' && kLower != 'expires' &&
              kLower != 'max-age' && kLower != 'samesite' && kLower != 'secure' && kLower != 'httponly') {
            map[k] = v;
          }
        }
      }
    }
    parse(oldCk);
    parse(newCk);
    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }
}
