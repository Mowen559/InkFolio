/// 分域 TLS 证书信任策略。
///
/// 一等系统链路、认证与反馈接口、GitHub API 及主流网盘域名严禁跳过证书校验；
/// 仅允许专用第三方规则/媒体客户端按显式开关兼容自签/过期证书站点。
class TlsTrustPolicy {
  TlsTrustPolicy._();

  static const Set<String> _protectedExactOrSuffixDomains = {
    'github.com',
    'githubusercontent.com',
    'workers.dev',
    'mowen.mcccd.cc.cd',
    'quark.cn',
    'alipan.com',
    'aliyundrive.com',
    'uc.cn',
  };

  static final Set<String> _extraProtectedHosts = {};

  /// 注册额外受保护域名（如用户当前配置的系统后端主机名）。
  static void registerProtectedHost(String? hostOrUrl) {
    final normalized = _normalizeHost(hostOrUrl);
    if (normalized.isNotEmpty) {
      _extraProtectedHosts.add(normalized);
    }
  }

  /// 清空运行时注册的动态受保护域名（仅限测试使用）。
  static void resetExtraProtectedHostsForTesting() {
    _extraProtectedHosts.clear();
  }

  /// 判断给定 [host] 是否受保护（受保护域名严禁跳过 TLS 校验）。
  static bool isProtectedHost(String host) {
    final normalized = _normalizeHost(host);
    if (normalized.isEmpty) return true;
    for (final domain in _protectedExactOrSuffixDomains) {
      if (normalized == domain || normalized.endsWith('.$domain')) {
        return true;
      }
    }
    for (final extra in _extraProtectedHosts) {
      if (normalized == extra || normalized.endsWith('.$extra')) {
        return true;
      }
    }
    return false;
  }

  /// 是否允许对 [host] 放行异常 TLS 证书。
  ///
  /// 默认（`allowThirdPartyRuleHost: false`）严格校验所有域名；
  /// 即便显式开启 `allowThirdPartyRuleHost: true`，受保护域名仍硬性返回 `false`。
  static bool shouldAllowInsecureHost(
    String host, {
    bool allowThirdPartyRuleHost = false,
  }) {
    if (!allowThirdPartyRuleHost) return false;
    return !isProtectedHost(host);
  }

  static String _normalizeHost(String? raw) {
    final value = (raw ?? '').trim().toLowerCase();
    if (value.isEmpty) return '';
    if (value.contains('://')) {
      return (Uri.tryParse(value)?.host ?? '').trim().toLowerCase();
    }
    final noPath = value.split('/').first.split('?').first;
    final hostOnly = noPath.startsWith('[')
        ? noPath
        : noPath.split(':').first;
    return hostOnly.replaceAll(RegExp(r'\.+$'), '');
  }
}
