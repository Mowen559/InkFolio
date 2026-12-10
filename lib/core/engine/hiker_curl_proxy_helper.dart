import 'dart:io';
import '../player/local_media_proxy_router.dart';
import '../network/smart_proxy_policy.dart';

/// 为外部 `curl` 进程生成受智能代理策略驱动的命令行参数与清洗环境（不受 player `NO_PROXY=*` 误杀）
class HikerCurlProxyHelper {
  HikerCurlProxyHelper._();

  static ({
    List<String> firstArgs,
    List<String> secondArgs,
    Map<String, String>? cleanEnv,
    bool preferProxyFirst,
  }) buildAttemptPlan({
    required String url,
    required List<String> rawArgs,
    LocalMediaProxyRouter? router,
  }) {
    final activeRouter = router ?? LocalMediaProxyRouter.instance;
    final uri = Uri.tryParse(url);
    final proxyUrl = _extractHttpProxyUrl(uri, activeRouter);
    if (uri == null || proxyUrl == null) {
      return (
        firstArgs: ['--noproxy', '*', ...rawArgs],
        secondArgs: rawArgs,
        cleanEnv: null,
        preferProxyFirst: false,
      );
    }

    final tier = SmartProxyPolicy.classifyUri(uri);
    if (tier == SmartProxyTier.directOnly) {
      return (
        firstArgs: ['--noproxy', '*', ...rawArgs],
        secondArgs: ['--noproxy', '*', ...rawArgs],
        cleanEnv: null,
        preferProxyFirst: false,
      );
    }

    final cachedUseProxy = activeRouter.getCachedUseProxy(uri.host.toLowerCase());
    final proxyFirst = tier == SmartProxyTier.proxyPrefer || cachedUseProxy == true;
    final proxyArgs = ['--proxy', proxyUrl, '--noproxy', '', ...rawArgs];
    final directArgs = ['--noproxy', '*', ...rawArgs];
    final cleanEnv = _buildCleanEnvForProxy();

    return (
      firstArgs: proxyFirst ? proxyArgs : directArgs,
      secondArgs: proxyFirst ? directArgs : proxyArgs,
      cleanEnv: cleanEnv,
      preferProxyFirst: proxyFirst,
    );
  }

  static String? _extractHttpProxyUrl(Uri? uri, LocalMediaProxyRouter router) {
    if (uri == null) return null;
    final dir = router.resolveProxyDirective(uri).trim();
    if (!dir.toUpperCase().startsWith('PROXY ')) return null;
    final hostPort = dir.substring(6).split(';').first.trim();
    if (hostPort.isEmpty) return null;
    return hostPort.contains('://') ? hostPort : 'http://$hostPort';
  }

  static Map<String, String>? _buildCleanEnvForProxy() {
    final env = Map<String, String>.from(Platform.environment);
    env.remove('NO_PROXY');
    env.remove('no_proxy');
    return env;
  }
}
