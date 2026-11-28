import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'bridge/engine_filesystem_bridge.dart';
import '../util/hiker_url_resolver.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';

/// 海阔视界网络请求提纯实体
class HikerCleanedRequest {
  final String cleanUrl;
  final String method;
  final Map<String, dynamic> headers;
  final String? charset;

  const HikerCleanedRequest({
    required this.cleanUrl,
    required this.method,
    required this.headers,
    this.charset,
  });
}

/// 海阔视界原生同步网络桥接中枢 (HikerNetworkBridge)
///
/// 专职负责：
/// 1. 提纯与解构海阔复杂 URL 语法（剥离客户端修饰符与 ;get;UTF-8;{headers}）；
/// 2. 跨进程执行同步阻塞请求（curl），支持 HTTP 响应头解析与状态码提取；
/// 3. 全局会话 Cookie 容器自动同步注入与 Set-Cookie 捕获，彻底解决验证码等 Session 丢失缺陷；
/// 4. 支撑 withHeaders: true 官方信封标准打包；
/// 5. 域名级智能熔断保护与 GitHub 镜像智能降级。
class HikerNetworkBridge {
  static final Map<String, int> _circuitBreakerHosts = {};
  static final Map<String, int> _hostFailureCounts = {};

  /// 获取指定域名的 Cookie 镜像
  static Map<String, String> get cookieSnapshot => HybridCookieBridge.instance.snapshot;

  static void restoreCookies(Map<String, String> cookies) {
    HybridCookieBridge.instance.restore(cookies);
  }

  static String getCookieForDomain(String domain) {
    return HybridCookieBridge.instance.getMergedCookieForHost(domain);
  }

  /// 设置指定域名的 Cookie 镜像
  static void setCookieForDomain(String domain, String cookie) {
    HybridCookieBridge.instance.saveCookie(domain, cookie);
  }

  /// 判断指定 Host 是否正处于智能断路器冷却熔断期
  static bool isHostBlocked(String host) {
    if (host.isEmpty) return false;
    final blockedUntil = _circuitBreakerHosts[host.toLowerCase()];
    return blockedUntil != null && DateTime.now().millisecondsSinceEpoch < blockedUntil;
  }

  /// 记录指定 Host 故障并开启熔断保护 (默认冷却 20 秒)
  static void recordHostFailure(String host, [int durationMs = 20000]) {
    if (host.isEmpty) return;
    final lower = host.toLowerCase();
    _hostFailureCounts[lower] = (_hostFailureCounts[lower] ?? 0) + 1;
    _circuitBreakerHosts[lower] = DateTime.now().millisecondsSinceEpoch + durationMs;
  }

  /// 重置指定 Host 的熔断状态
  static void resetHostFailure(String host) {
    if (host.isEmpty) return;
    final lower = host.toLowerCase();
    _circuitBreakerHosts.remove(lower);
    _hostFailureCounts.remove(lower);
  }

  /// 提纯海阔视界复杂网络请求 URL (剥离客户端修饰符，解构 ;get;UTF-8;{headers} 扩展分段)
  static HikerCleanedRequest cleanHikerFetchRequest(
    String rawUrl, {
    String? explicitMethod,
    Map<String, dynamic>? explicitHeaders,
  }) {
    String cleanUrl = rawUrl.trim();
    // 0. 剥离海阔客户端伪协议前缀 (video://, web://, x5://, hiker://video?url= 等)
    final lower = cleanUrl.toLowerCase();
    if (lower.startsWith('video://')) {
      cleanUrl = cleanUrl.substring(8).trim();
    } else if (lower.startsWith('web://')) {
      cleanUrl = cleanUrl.substring(6).trim();
    } else if (lower.startsWith('x5://')) {
      cleanUrl = cleanUrl.substring(5).trim();
    } else if (lower.startsWith('hiker://video?url=')) {
      cleanUrl = Uri.tryParse(cleanUrl)?.queryParameters['url'] ?? cleanUrl.substring(18).trim();
    }

    String method = (explicitMethod ?? 'GET').trim().toUpperCase();
    final headers = Map<String, dynamic>.from(explicitHeaders ?? {});
    String? charset;

    // 1. 先解析海阔分号扩展语法 (;get;UTF-8;{headers})，避免分号参数被修饰符剥离截断
    if (cleanUrl.contains(';')) {
      final parts = cleanUrl.split(';');
      cleanUrl = parts[0].trim();

      for (int i = 1; i < parts.length; i++) {
        final part = parts[i].trim();
        if (part.isEmpty) continue;
        final partLower = part.toLowerCase();

        // 识别编码段 (如 UTF-8, GBK, GB2312, BIG5)
        if (partLower == 'utf-8' || partLower == 'gbk' || partLower == 'gb2312' || partLower == 'big5') {
          charset = part;
          continue;
        }

        // 识别方法段
        if (partLower == 'get') {
          method = 'GET';
        } else if (partLower == 'post') {
          method = 'POST';
        } else if (partLower == 'put') {
          method = 'PUT';
        } else if (partLower == 'delete') {
          method = 'DELETE';
        }

        // 识别请求头段: 形如 {referer@https://...} 或 {User-Agent@...&&Referer@...}
        if (part.startsWith('{') || part.contains('@') || partLower.startsWith('referer@') || partLower.startsWith('user-agent@')) {
          final content = part.replaceFirst(RegExp(r'^\{'), '').replaceFirst(RegExp(r'\}$'), '').trim();
          final delimiter = content.contains('&&') ? RegExp(r'&&') : RegExp(r'&');
          for (final pair in content.split(delimiter)) {
            final p = pair.trim();
            if (p.isEmpty) continue;
            final match = RegExp(r'''^["']?([a-zA-Z0-9_-]+)["']?\s*[@=:]\s*["']?([\s\S]*?)["']?$''').firstMatch(p);
            if (match != null) {
              final k = match.group(1)!.trim();
              final v = match.group(2)!.trim();
              if (k.isNotEmpty && v.isNotEmpty) {
                String normKey = k;
                if (k.toLowerCase() == 'referer') {
                  normKey = 'Referer';
                } else if (k.toLowerCase() == 'user-agent') {
                  normKey = 'User-Agent';
                } else if (k.toLowerCase() == 'cookie') {
                  normKey = 'Cookie';
                } else if (k.toLowerCase() == 'origin') {
                  normKey = 'Origin';
                }
                headers[normKey] = v;
              }
            }
          }
        }
      }
    }

    // 2. 剥离主 URL 上的客户端修饰符 (#autoCache#, #noHistory#, #fypage# 等)
    cleanUrl = cleanUrl
        .replaceAll(
          RegExp(r'#(?:autoCache|noHistory|noRecordHistory|immersiveTheme|noLoading|isVideo=true|isVideo|fypage)#[^#]*$|#[^#]*#', caseSensitive: false),
          '',
        )
        .trim();
    if (cleanUrl.contains('#') && !cleanUrl.contains('#/')) {
      cleanUrl = cleanUrl.split('#')[0].trim();
    }

    // 3. 终极宏清洗：安全剥离未替换的海阔占位符 (fyarea, fysort, fyyear 等)
    cleanUrl = HikerUrlResolver.cleanRemainingMacros(cleanUrl);

    return HikerCleanedRequest(
      cleanUrl: cleanUrl,
      method: method,
      headers: headers,
      charset: charset,
    );
  }

  static final RegExp _nonPageCaptchaPathReg = RegExp(
    r'(?:/captcha\.php|/api(?:/|\.php)|/ajax/|/index\.php/ajax/|\.(?:json|png|jpe?g|gif|webp|ico|css|js)$)',
    caseSensitive: false,
  );

  /// 提纯人机验证过盾目标地址：剥离 captcha:// / ## / 海阔修饰符与分号指令；
  /// 若触发请求为非 GET（如 POST）或接口/图片资源路径，自动回退至站点根域名避免 WebView 404/405。
  static String normalizeCaptchaUrl(String rawUrl, {String? method}) {
    var candidate = rawUrl
        .trim()
        .replaceFirst(RegExp(r'^(?:captcha|challenge|webview)://', caseSensitive: false), '')
        .trim();
    if (candidate.isEmpty) return '';
    if (candidate.startsWith('//')) {
      candidate = 'https:$candidate';
    }
    if (candidate.contains('##')) {
      final httpPart = candidate
          .split('##')
          .map((s) => s.trim())
          .firstWhere((s) => s.startsWith('http://') || s.startsWith('https://'), orElse: () => '');
      if (httpPart.isNotEmpty) candidate = httpPart;
    }
    final cleaned = cleanHikerFetchRequest(candidate, explicitMethod: method);
    final uri = Uri.tryParse(cleaned.cleanUrl);
    if (uri == null || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      return '';
    }
    if (cleaned.method != 'GET' || _nonPageCaptchaPathReg.hasMatch(uri.path)) {
      return '${uri.scheme}://${uri.authority}/';
    }
    return uri.toString();
  }

  /// 同步阻塞执行网络请求并自动打通信封与会话 Cookie
  static String executeFetchSync({
    required String rawUrl,
    String? method,
    Map<String, dynamic>? headers,
    dynamic body,
    int? timeoutMs,
    bool withHeaders = false,
    bool withStatusCode = false,
    bool onlyHeaders = false,
    bool redirect = true,
    bool toHex = false,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
    String? cookieJarDirectory,
    bool Function()? isCancelled,
  }) {
    if (isCancelled?.call() ?? false) return '';
    final wantMeta = withHeaders || withStatusCode || onlyHeaders;
    final cleanedReq = cleanHikerFetchRequest(
      rawUrl,
      explicitMethod: method,
      explicitHeaders: headers,
    );
    final cleanUrl = cleanedReq.cleanUrl;

    // 对齐海阔原生引擎：本地文件协议 (file:// 或 hiker://files/) 绝不调用 curl 进程，直接读取本地文件或优雅回退
    if (cleanUrl.startsWith('file://') || cleanUrl.startsWith('hiker://files/')) {
      final target = EngineFileSystemBridge.resolveReadableHikerFile(
        cleanUrl,
        ruleFilesDirectory: cookieJarDirectory,
      );
      if (target != null && target.existsSync()) {
        try {
          final content = toHex
              ? target.readAsBytesSync().map((b) => b.toRadixString(16).padLeft(2, '0')).join()
              : target.readAsStringSync();
          return wantMeta
              ? jsonEncode({
                  'statusCode': 200,
                  'code': 200,
                  'headers': {'content-type': 'text/plain; charset=utf-8'},
                  'body': onlyHeaders ? '' : content,
                  'url': cleanUrl,
                })
              : content;
        } catch (_) {}
      }
      return wantMeta
          ? jsonEncode({
              'statusCode': 404,
              'code': 404,
              'headers': {},
              'body': '',
              'url': cleanUrl,
            })
          : '';
    }

    final reqMethod = (onlyHeaders && (method == null || method.trim().isEmpty))
        ? 'HEAD'
        : cleanedReq.method;
    final reqHeaders = cleanedReq.headers;

    final isGithub = cleanUrl.contains('raw.githubusercontent.com') ||
        cleanUrl.contains('github.com') ||
        cleanUrl.contains('gist.githubusercontent.com');

    final uri = Uri.tryParse(cleanUrl);
    final host = uri?.host.toLowerCase() ?? '';
    if (!isGithub && host.isNotEmpty && isHostBlocked(host)) {
      return wantMeta
          ? jsonEncode({'statusCode': 500, 'code': 500, 'headers': {}, 'body': '', 'url': cleanUrl})
          : '';
    }

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS || Platform.isAndroid) {
      final maxSec = timeoutMs != null
          ? (timeoutMs / 1000).ceil().clamp(2, 30)
          : (isGithub ? 15 : 10);
      final connSec = timeoutMs != null
          ? (timeoutMs / 2000).ceil().clamp(2, 8)
          : (isGithub ? 8 : 4);

      final List<String> baseCurlArgs = [
        '-sS', // 静默但保留关键错误输出到 stderr
        '-k',
        if (redirect) '-L',
        if (onlyHeaders) '-I' else '-i',
        '--http1.1', // 强制 HTTP/1.1，彻底根除 Android 系统 curl 默认 HTTP/2 协商触发 exitCode: 52 (CURLE_GOT_NOTHING)
        '--max-time',
        '$maxSec',
        '--connect-timeout',
        '$connSec',
      ];
      if (Platform.isWindows) {
        baseCurlArgs.add('--ssl-no-revoke');
      }

      bool hasUa = false;
      bool hasCookie = false;
      String? explicitCookie;

      reqHeaders.forEach((k, v) {
        final isUa = k.toLowerCase() == 'user-agent';
        if (isUa) hasUa = true;
        if (k.toLowerCase() == 'cookie') {
          hasCookie = true;
          explicitCookie = v?.toString();
          return;
        }
        final headerVal = isUa ? AppHttpClient.resolveUserAgent(v?.toString()) : v;
        baseCurlArgs.addAll(['-H', '$k: $headerVal']);
      });

      if (!hasUa) {
        final effectiveUa = AppHttpClient.resolveUserAgent(fallbackUa, preferDesktopFallback: true);
        baseCurlArgs.addAll(['-H', 'User-Agent: $effectiveUa']);
      }

      // 核心过盾持久化与原生 CookieJar 挂载：优先挂载本地 Netscape CookieJar 文件
      if (ruleTitle != null && ruleTitle.isNotEmpty) {
        final safeTitle = ruleTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final cookieFile = File(p.join(cookieJarDirectory ?? Directory.systemTemp.path, 'deepcloud_cookie_$safeTitle.txt'));
        if (cookieFile.existsSync()) {
          baseCurlArgs.addAll(['-b', cookieFile.path, '-c', cookieFile.path]);
        }
      }

      // 核心会话保持：自动按 Host 注入全局双向穿透 Cookie 共享池（支持与规则显式 Cookie 增量补齐合并）
      final String activeCookie = host.isNotEmpty
          ? HybridCookieBridge.instance.getMergedCookieForHost(
              host,
              ruleTitle: ruleTitle,
              preloadedCookie: preloadedCookie,
            )
          : (preloadedCookie ?? '');

      final expCk = explicitCookie;
      if (hasCookie && expCk != null && expCk.isNotEmpty) {
        if (activeCookie.isNotEmpty) {
          final augmentedCookie = HybridCookieBridge.mergeCookies(
            activeCookie,
            expCk,
          );
          baseCurlArgs.addAll(['-H', 'Cookie: $augmentedCookie']);
        } else {
          baseCurlArgs.addAll(['-H', 'Cookie: $expCk']);
        }
      } else if (activeCookie.isNotEmpty) {
        baseCurlArgs.addAll(['-H', 'Cookie: $activeCookie']);
      }

      if (!reqHeaders.containsKey('Accept') && !reqHeaders.containsKey('accept')) {
        baseCurlArgs.addAll(['-H', 'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8']);
      }
      if (!reqHeaders.containsKey('Accept-Language') && !reqHeaders.containsKey('accept-language')) {
        baseCurlArgs.addAll(['-H', 'Accept-Language: zh-CN,zh;q=0.9,en;q=0.8']);
      }
      if (!reqHeaders.containsKey('Connection') && !reqHeaders.containsKey('connection')) {
        baseCurlArgs.addAll(['-H', 'Connection: close']);
      }

      if (reqMethod != 'GET' && reqMethod != 'HEAD') {
        baseCurlArgs.addAll(['-X', reqMethod]);
        if (body != null) {
          final encoded = body is Map
              ? body.entries
                  .map((e) => '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value?.toString() ?? '')}')
                  .join('&')
              : body.toString();
          baseCurlArgs.addAll(['--data-raw', encoded]);
        }
      }

      String executable = 'curl';
      if (Platform.isWindows) {
        executable = 'curl.exe';
      } else if (Platform.isAndroid) {
        executable = File('/system/bin/curl').existsSync() ? '/system/bin/curl' : 'curl';
      }

      final List<String> candidateUrls = [];
      if (isGithub) {
        String rawTargetUrl = cleanUrl;
        for (final prefix in [
          'https://ghproxy.net/',
          'https://mirror.ghproxy.com/',
          'https://gh-proxy.com/',
          'https://ghproxy.cn/',
        ]) {
          if (rawTargetUrl.startsWith(prefix)) {
            rawTargetUrl = rawTargetUrl.substring(prefix.length);
            break;
          }
        }
        candidateUrls.add('https://ghproxy.net/$rawTargetUrl');
        candidateUrls.add('https://mirror.ghproxy.com/$rawTargetUrl');
        candidateUrls.add('https://gh-proxy.com/$rawTargetUrl');
        candidateUrls.add('https://ghproxy.cn/$rawTargetUrl');
        if (rawTargetUrl.contains('raw.githubusercontent.com/')) {
          final subPath = rawTargetUrl.substring(rawTargetUrl.indexOf('raw.githubusercontent.com/') + 24);
          candidateUrls.add('https://raw.gitmirror.com/$subPath');
        }
        candidateUrls.add(rawTargetUrl);
      } else {
        candidateUrls.add(cleanUrl);
      }

      ProcessResult? result;

      for (final candidate in candidateUrls) {
        if (isCancelled?.call() ?? false) break;
        final curlArgs = List<String>.from(baseCurlArgs)..add(candidate);
        final attemptSw = Stopwatch()..start();
        ProcessResult? res;
        try {
          res = Process.runSync(
            executable,
            curlArgs,
            runInShell: false,
            stdoutEncoding: const Utf8Codec(allowMalformed: true),
          );
        } catch (procErr, procStack) {
          stderr.writeln('[HikerNetworkBridge] Process.runSync 崩溃: $procErr\n$procStack');
        }

        final stdoutStr = res?.stdout?.toString() ?? '';
        final hasHttpHeader = (stdoutStr.contains('\r\n\r\n') || stdoutStr.contains('\n\n')) &&
            (stdoutStr.contains('HTTP/1.') || stdoutStr.contains('HTTP/2'));
        final isExitOk = res != null &&
            (res.exitCode == 0 ||
                ((res.exitCode == 18 || res.exitCode == 28 || res.exitCode == 1 || res.exitCode == 56) &&
                    hasHttpHeader));

        if (!isExitOk || stdoutStr.trim().isEmpty) {
          if (res != null) {
            stderr.writeln('[HikerNetworkBridge] curl 失败 exitCode: ${res.exitCode}, candidate: $candidate, stderr: ${res.stderr}');
          }
          // 若首次已连接/读取超时或已取消，不再叠跑第二次全超时 --noproxy curl
          final timedOutSlow = res?.exitCode == 28 && attemptSw.elapsedMilliseconds >= 5000;
          ProcessResult? directRes;
          if (!timedOutSlow && !(isCancelled?.call() ?? false)) {
            final noProxyArgs = ['--noproxy', '*', ...curlArgs];
            try {
              directRes = Process.runSync(
                executable,
                noProxyArgs,
                runInShell: false,
                stdoutEncoding: const Utf8Codec(allowMalformed: true),
              );
            } catch (_) {}
          }
          if (directRes != null && directRes.exitCode == 0 && directRes.stdout.toString().trim().isNotEmpty) {
            res = directRes;
            if (!isGithub && host.isNotEmpty) {
              resetHostFailure(host);
            }
          } else {
            final failCode = directRes != null && directRes.exitCode != 0 ? directRes.exitCode : (res?.exitCode ?? -1);
            if ((failCode == 28 || failCode == 6) && !isGithub && host.isNotEmpty) {
              recordHostFailure(host, 15000);
            }
          }
        } else {
          if (!isGithub && host.isNotEmpty) {
            resetHostFailure(host);
          }
        }

        final bodyStr = res?.stdout?.toString() ?? '';
        final isHtmlError = candidate.contains('.js') &&
            (bodyStr.trimLeft().startsWith('<!DOCTYPE') ||
             bodyStr.trimLeft().startsWith('<html') ||
             bodyStr.contains('<title>404: Not Found</title>') ||
             bodyStr.contains('403 Forbidden'));

        if (isExitOk && stdoutStr.trim().isNotEmpty && !isHtmlError) {
          result = res;
          break;
        } else {
          result = res;
        }
      }

      final hasResultHttp = result != null &&
          (result.stdout.toString().contains('\r\n\r\n') ||
              result.stdout.toString().contains('\n\n')) &&
          (result.stdout.toString().contains('HTTP/1.') ||
              result.stdout.toString().contains('HTTP/2'));
      final isResultOk = result != null &&
          (result.exitCode == 0 ||
              ((result.exitCode == 18 ||
                      result.exitCode == 28 ||
                      result.exitCode == 1 ||
                      result.exitCode == 56) &&
                  hasResultHttp));

      if (isResultOk) {
        final rawOutput = result.stdout.toString();
        final parsed = _parseCurlHttpResponse(rawOutput);

        // 核心同步：从 Response Headers 提纯 Set-Cookie 并归集到 Host 与全端共享池
        if (host.isNotEmpty && parsed.headers.containsKey('set-cookie')) {
          HybridCookieBridge.instance.saveCookie(
            host,
            parsed.headers['set-cookie']!,
            ruleTitle: ruleTitle,
          );
        }

        var finalBody = _healHotApiShowArray(cleanUrl, parsed.body);
        if (toHex && !onlyHeaders) {
          finalBody = utf8.encode(finalBody).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
        }
        if (wantMeta) {
          return jsonEncode({
            'statusCode': parsed.statusCode,
            'code': parsed.statusCode,
            'headers': parsed.headers,
            'body': onlyHeaders ? '' : finalBody,
            'url': cleanUrl,
          });
        }
        return finalBody;
      }
    }
    return wantMeta
        ? jsonEncode({'statusCode': 500, 'code': 500, 'headers': {}, 'body': '', 'url': cleanUrl})
        : '';
  }

  static String _healHotApiShowArray(String cleanUrl, String body) {
    if (!cleanUrl.contains('top.baidu.com/api/board') || body.isEmpty) return body;
    try {
      final json = jsonDecode(body);
      if (json is! Map || json['data'] is! Map || json['data']['cards'] is! List) return body;
      for (final card in (json['data']['cards'] as List).whereType<Map>()) {
        if (card['content'] is! List) continue;
        for (final item in (card['content'] as List).whereType<Map>()) {
          final show = item['show'];
          if (show is! List) {
            item['show'] = ['', '', ''];
          } else {
            while (show.length < 3) {
              show.add('');
            }
          }
        }
      }
      return jsonEncode(json);
    } catch (_) {
      return body;
    }
  }

  /// 解析包含 HTTP Headers 与 Body 的 curl -i 复合输出
  static ({int statusCode, Map<String, String> headers, String body}) _parseCurlHttpResponse(String raw) {
    if (raw.isEmpty) {
      return (statusCode: 200, headers: <String, String>{}, body: '');
    }

    int statusCode = 200;
    final Map<String, String> headers = {};
    String body = raw;

    // HTTP 报文以 \r\n\r\n 或 \n\n 切分响应头与正文；若有重定向则可能有多个 HTTP/ 头部，取最后一个
    final headerDelimiter = RegExp(r'\r?\n\r?\n');
    final matches = headerDelimiter.allMatches(raw).toList();

    if (matches.isNotEmpty) {
      int lastHeaderEnd = -1;
      int searchStart = 0;

      while (true) {
        final httpIdx = raw.indexOf(RegExp(r'HTTP\/\d(?:\.\d)?\s+(\d+)', caseSensitive: false), searchStart);
        if (httpIdx == -1) break;

        // 提取该段的状态码
        final statusMatch = RegExp(r'HTTP\/\d(?:\.\d)?\s+(\d+)', caseSensitive: false).matchAsPrefix(raw, httpIdx);
        if (statusMatch != null) {
          statusCode = int.tryParse(statusMatch.group(1)!) ?? 200;
        }

        // 寻找紧接该头部后的第一个空行
        for (final m in matches) {
          if (m.start > httpIdx) {
            lastHeaderEnd = m.end;
            final headerText = raw.substring(httpIdx, m.start);
            final lines = headerText.split(RegExp(r'\r?\n'));
            for (final line in lines) {
              final colonIdx = line.indexOf(':');
              if (colonIdx > 0) {
                final k = line.substring(0, colonIdx).trim().toLowerCase();
                final v = line.substring(colonIdx + 1).trim();
                if (k == 'set-cookie') {
                  final cur = headers[k];
                  headers[k] = cur != null ? '$cur; $v' : v;
                } else {
                  headers[k] = v;
                }
              }
            }
            break;
          }
        }
        searchStart = (lastHeaderEnd > httpIdx) ? lastHeaderEnd : httpIdx + 1;
      }

      if (lastHeaderEnd != -1 && lastHeaderEnd <= raw.length) {
        body = raw.substring(lastHeaderEnd);
      }
    }

    return (statusCode: statusCode, headers: headers, body: body);
  }
}
