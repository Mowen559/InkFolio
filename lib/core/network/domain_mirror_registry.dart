/// 动态域名镜像与探活自愈中枢 (DomainMirrorRegistry)
///
/// 解决海阔视界生态中多域名漂移、主站被封/DNS污染难题：
/// 1. 维护主域名到备用域名池（Mirrors）的映射；
/// 2. 状态自愈：当某镜像请求成功后，将其晋升为首选（Promoted）；
/// 3. 失败降级：当镜像请求连续失败，自动降权并回退。
class DomainMirrorRegistry {
  DomainMirrorRegistry._();

  static final Map<String, List<String>> _mirrors = {};
  static final Map<String, String> _promotedMirrors = {};
  static final Map<String, int> _failureCounts = {};

  /// 注册主域名对应的备用镜像列表
  static void registerMirrors(String host, List<String> mirrors) {
    final cleanHost = _cleanHost(host);
    if (cleanHost.isEmpty || mirrors.isEmpty) return;
    final list = _mirrors.putIfAbsent(cleanHost, () => []);
    for (final m in mirrors) {
      final cleanM = _cleanHost(m);
      if (cleanM.isNotEmpty && cleanM != cleanHost && !list.contains(cleanM)) {
        list.add(cleanM);
      }
    }
  }

  /// 获取指定域名的镜像列表
  static List<String> getMirrors(String host) {
    return List.unmodifiable(_mirrors[_cleanHost(host)] ?? const []);
  }

  /// 获取当前已探活晋升的可用镜像
  static String? getPromotedMirror(String host) {
    return _promotedMirrors[_cleanHost(host)];
  }

  /// 晋升指定镜像为主用镜像
  static void promoteMirror(String host, String mirrorHost) {
    final ch = _cleanHost(host);
    final cm = _cleanHost(mirrorHost);
    if (ch.isNotEmpty && cm.isNotEmpty && ch != cm) {
      _promotedMirrors[ch] = cm;
      _failureCounts.remove(cm);
    }
  }

  /// 记录镜像或主站失败
  static void recordFailure(String host) {
    final ch = _cleanHost(host);
    if (ch.isEmpty) return;
    final count = (_failureCounts[ch] ?? 0) + 1;
    _failureCounts[ch] = count;
    // 如果是晋升镜像且失败超过 2 次，取消晋升状态
    _promotedMirrors.removeWhere((orig, promoted) => promoted == ch && count >= 2);
  }

  /// 生成按优先级排序的候选 URL 列表（已晋升镜像 -> 原 URL -> 其它未失败镜像）
  static List<String> resolveCandidateUrls(String originalUrl) {
    final uri = Uri.tryParse(originalUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return [originalUrl];

    final origHost = _cleanHost(uri.host);
    final promoted = _promotedMirrors[origHost];
    final mirrors = _mirrors[origHost] ?? const [];

    final result = <String>[];
    final addedHosts = <String>{};

    void addUrlWithHost(String host) {
      if (addedHosts.contains(host)) return;
      addedHosts.add(host);
      if (host == origHost) {
        result.add(originalUrl);
      } else {
        result.add(uri.replace(host: host).toString());
      }
    }

    // 1. 若存在已验证成功的晋升镜像，最高优先级排在首位
    if (promoted != null && (_failureCounts[promoted] ?? 0) < 2) {
      addUrlWithHost(promoted);
    }

    // 2. 原始主域名
    addUrlWithHost(origHost);

    // 3. 其它备用镜像
    for (final m in mirrors) {
      if ((_failureCounts[m] ?? 0) < 2) {
        addUrlWithHost(m);
      }
    }

    return result;
  }

  /// 清空所有注册与状态（供测试与重置使用）
  static void clear() {
    _mirrors.clear();
    _promotedMirrors.clear();
    _failureCounts.clear();
  }

  static String _cleanHost(String host) => host.trim().toLowerCase();
}
