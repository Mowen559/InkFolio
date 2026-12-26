/// 微内核资源协商总线统一溯源对象（随单次调用结果绑定，严禁依赖全局静态字段驱动 UI）
class NegotiationTrace {
  final String role;
  final String providerId;
  final String providerTitle;
  final String variantLabel;
  final bool fromCache;
  final bool fallbackUsed;
  final int latencyMs;
  final String? diagnostic;

  const NegotiationTrace({
    required this.role,
    required this.providerId,
    required this.providerTitle,
    this.variantLabel = '',
    this.fromCache = false,
    this.fallbackUsed = false,
    this.latencyMs = 0,
    this.diagnostic,
  });

  String get summary {
    final parts = <String>[providerTitle, if (variantLabel.isNotEmpty) variantLabel];
    final suffix = fromCache ? '（缓存）' : (fallbackUsed ? '（兜底）' : '');
    return '由「${parts.join(' · ')}」解析$suffix';
  }

  Map<String, dynamic> toJson() => {
        'role': role,
        'providerId': providerId,
        'providerTitle': providerTitle,
        if (variantLabel.isNotEmpty) 'variantLabel': variantLabel,
        'fromCache': fromCache,
        'fallbackUsed': fallbackUsed,
        'latencyMs': latencyMs,
        if (diagnostic != null && diagnostic!.isNotEmpty) 'diagnostic': diagnostic,
      };
}
