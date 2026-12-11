import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../database/app_database.dart';
import '../toolkits/netdisk_account_store.dart';
import 'http_client.dart';

/// 全局原生与网络双向穿透 Cookie 共享池 (HybridCookieBridge)
/// 100% 解决规则层无须改动任何代码即可实现 Cookie 凭据双向互通：
/// 1. 规则请求前：自动自愈注入系统 WebView 与持久化 CookieJar 中的最新会话与过盾凭证
/// 2. 接口响应后：捕获到的 Set-Cookie 自动双向回写系统 WebView 原生 CookieManager 与本地文件
class HybridCookieBridge {
  static final HybridCookieBridge instance = HybridCookieBridge._internal();
  factory HybridCookieBridge() => instance;
  HybridCookieBridge._internal();

  /// 持久化 Cookie 文件存储目录
  static String? persistentCookieDirectory;

  static bool _workerIsolateMode = false;
  static bool get isWorkerIsolateMode => _workerIsolateMode;

  /// 在后台 Worker Isolate 中禁用直连 SQLite / 平台通道持久化，改由宿主统一落库
  static void enableWorkerIsolateMode() {
    _workerIsolateMode = true;
  }

  @visibleForTesting
  static void setWorkerIsolateModeForTesting(bool enabled) {
    _workerIsolateMode = enabled;
  }

  final Map<String, String> _domainCookies = {};
  final Map<String, String> _domainUserAgents = {};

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

  /// 获取当前已留存的域名 UA 绑定快照
  Map<String, String> get uaSnapshot => Map.unmodifiable(_domainUserAgents);

  /// 恢复 Cookie 快照（主 Isolate 且数据库已就绪时同步落盘与 CookieJar）
  void restore(Map<String, String> cookies, {String? ruleTitle}) {
    _domainCookies.addAll(cookies);
    if (_workerIsolateMode || !AppDatabase.isInitialized) return;
    for (final entry in cookies.entries) {
      if (entry.key.trim().isNotEmpty && entry.value.trim().isNotEmpty) {
        saveCookie(entry.key, entry.value, ruleTitle: ruleTitle);
      }
    }
  }

  /// 清空内存 Cookie 与 UA 镜像缓存（用于会话重置与单元测试）
  void clear() {
    _domainCookies.clear();
    _domainUserAgents.clear();
  }

  /// 记录域名对应的 WebView 过盾 User-Agent（精确域名 + 根域同步绑定）
  void saveHostUa(String host, String? ua) {
    final h = host.toLowerCase().trim();
    final trimmedUa = ua?.trim() ?? '';
    if (h.isEmpty || trimmedUa.isEmpty) return;
    final resolvedUa = AppHttpClient.resolveUserAgent(trimmedUa);
    _domainUserAgents[h] = resolvedUa;
    final root = getRootDomain(h);
    if (root.isNotEmpty && root != h) {
      _domainUserAgents[root] = resolvedUa;
    }
    if (_workerIsolateMode) return;
    try {
      AppDatabase.instance.putVar('$h@ua', resolvedUa);
    } catch (_) {}
  }

  /// 查询指定域名绑定的过盾 User-Agent（优先精确域名，次选根域）
  String? getBoundUaForHost(String host) {
    final h = host.toLowerCase().trim();
    if (h.isEmpty) return null;
    final exact = _domainUserAgents[h];
    if (exact != null && exact.isNotEmpty) return AppHttpClient.resolveUserAgent(exact);
    final root = getRootDomain(h);
    if (root.isNotEmpty && root != h) {
      final rootUa = _domainUserAgents[root];
      if (rootUa != null && rootUa.isNotEmpty) return AppHttpClient.resolveUserAgent(rootUa);
    }
    return null;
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

  /// 便捷查询：支持直接传入 URL 或 Host
  String getCookie(String urlOrHost, {String? ruleTitle}) {
    if (urlOrHost.trim().isEmpty) return '';
    String host = urlOrHost.trim();
    if (host.startsWith('http://') || host.startsWith('https://')) {
      final uri = Uri.tryParse(host);
      if (uri != null && uri.host.isNotEmpty) {
        host = uri.host;
      }
    } else if (host.contains('/')) {
      host = host.split('/')[0];
    }
    return getMergedCookieForHost(host, ruleTitle: ruleTitle);
  }

  /// 移除指定域名的内存 Cookie 缓存与主机 CookieJar 文件
  void removeDomainCookie(String host) {
    final h = host.toLowerCase().trim();
    if (h.isEmpty) return;
    _domainCookies.remove(h);
    try {
      final tempDir = persistentCookieDirectory ?? Directory.systemTemp.path;
      final safeHost = h.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final hostFile = File(p.join(tempDir, 'deepcloud_cookie_h_$safeHost.txt'));
      if (hostFile.existsSync()) hostFile.deleteSync();
    } catch (_) {}
  }

  /// 将新捕获的 Cookie 存储并全量分发到内存、文件与 SQLite
  void saveCookie(
    String hostOrUrl,
    String newCookie, {
    String? ruleTitle,
    bool skipNetdiskSync = false,
  }) {
    if (hostOrUrl.isEmpty || newCookie.trim().isEmpty) return;
    String host = hostOrUrl.trim();
    if (host.startsWith('http://') || host.startsWith('https://')) {
      final uri = Uri.tryParse(host);
      if (uri != null && uri.host.isNotEmpty) {
        host = uri.host;
      }
    } else if (host.contains('/')) {
      host = host.split('/')[0];
    }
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

    if (_workerIsolateMode) return;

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

    // 反向同步至 DSL 网盘账号仓库（仅当命中核心鉴权字段时落盘）
    if (!skipNetdiskSync) {
      NetdiskAccountStore.syncFromBridgeCookie(h, combined).catchError((_) {});
    }
  }

  /// 从原生系统 Webview 中抓取当前页面的全部 Cookie（含 HttpOnly）并同步绑定 User-Agent
  Future<String> syncFromWebview(
    Uri uri, {
    String? ruleTitle,
    String? userAgent,
    bool hasActiveWebView = false,
    String? domCookieFallback,
    Future<List<Cookie>> Function(WebUri url)? cookieReaderOverride,
  }) async {
    try {
      if (uri.host.isNotEmpty && userAgent != null && userAgent.trim().isNotEmpty) {
        saveHostUa(uri.host, userAgent);
      }
      String nativeStr = '';
      if (!Platform.isWindows || hasActiveWebView || cookieReaderOverride != null) {
        try {
          final target = WebUri.uri(uri);
          final cookies = cookieReaderOverride != null
              ? await cookieReaderOverride(target)
              : await CookieManager.instance().getCookies(url: target);
          nativeStr = cookies
              .where((c) => c.name.isNotEmpty)
              .map((c) => '${c.name}=${c.value}')
              .join('; ');
        } catch (e) {
          debugPrint('[HybridCookieBridge] CookieManager 提取失败（降级 DOM 合并）: $e');
        }
      }
      final domStr = domCookieFallback?.trim() ?? '';
      final merged = mergeCookies(domStr, nativeStr).trim();
      if (merged.isEmpty) {
        return uri.host.isNotEmpty ? getCookie(uri.host, ruleTitle: ruleTitle) : '';
      }
      if (uri.host.isNotEmpty) {
        saveCookie(uri.host, merged, ruleTitle: ruleTitle);
      }
      return merged;
    } catch (e) {
      debugPrint('[HybridCookieBridge] Webview Cookie 镜像同步异常: $e');
      return '';
    }
  }

  /// 校验 Netscape Cookie 条目域名是否归属于目标请求 Host（防止规则站点的 Session Cookie 泄露到第三方 CDN）
  static bool _cookieDomainMatchesHost(String cookieDomain, String targetHost) {
    var domain = cookieDomain.trim().toLowerCase();
    final host = targetHost.trim().toLowerCase();
    if (domain.isEmpty || host.isEmpty) return false;
    if (domain.startsWith('.')) domain = domain.substring(1);
    if (domain == host || host.endsWith('.$domain')) return true;
    final hostRoot = getRootDomain(host);
    final domainRoot = getRootDomain(domain);
    return hostRoot.isNotEmpty && hostRoot == domainRoot;
  }

  /// 读取 Netscape CookieJar 文件
  String _readCookiesFromJarFiles(String host, {String? ruleTitle}) {
    final Map<String, String> map = {};
    void readOneFile(File f, {bool filterByHost = false}) {
      if (!f.existsSync()) return;
      try {
        final lines = f.readAsLinesSync();
        for (final line in lines) {
          final t = line.trim();
          if (t.isEmpty || t.startsWith('#')) continue;
          final parts = t.split('\t');
          if (parts.length >= 7) {
            if (filterByHost && !_cookieDomainMatchesHost(parts[0], host)) {
              continue;
            }
            final name = parts[5].trim();
            final value = parts[6].trim();
            if (name.isNotEmpty) map[name] = value;
          }
        }
      } catch (_) {}
    }

    final tempDir = persistentCookieDirectory ?? Directory.systemTemp.path;
    // 规则专属 CookieJar：按条目域名过滤，避免站点登录态污染无关媒体/图片 CDN
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final safeTitle = ruleTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      readOneFile(
        File(p.join(tempDir, 'deepcloud_cookie_$safeTitle.txt')),
        filterByHost: true,
      );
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
      final tempDir = persistentCookieDirectory ?? Directory.systemTemp.path;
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
    // 关键防御：Windows 平台 flutter_inappwebview_windows 插件在无活动 WebView 视窗时，
    // 其底层 C++ getWebView() 返回 nullptr，调用 CallDevToolsProtocolMethod 触发 0xc0000005 内存段错误闪退。
    // Windows 平台网络栈完全由 Dart CookieJar 与本地文件自治，杜绝向原生 CookieManager 发起空视窗调用。
    if (Platform.isWindows) return;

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

  /// 通用合并两份 Cookie 字符串（以 overrideCookie 为主，自动增量吸收 baseCookie 中的其余凭证如放行盾）
  static String mergeCookies(String baseCookie, String overrideCookie) {
    return _mergeTwoCookieStrings(baseCookie, overrideCookie);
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
