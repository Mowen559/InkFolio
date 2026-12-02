import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import 'hiker_image.dart';

/// 海阔小程序通用头像 / 图标组件 (HikerRuleAvatar)
///
/// 优先渲染规则配置的 `rule.icon`（支持 HTTP/HTTPS、协议相对 `//`、基于 `rule.url` 的站内相对路径、
/// `data:image/*` Base64、`hiker://images/*`、`hiker://files/*` 与 `file://`），
/// 加载中与异常时平滑回退至单字彩质徽标或调用方自定义占位组件。
class HikerRuleAvatar extends StatelessWidget {
  final HikerRule rule;
  final double size;
  final double borderRadius;
  final Widget? fallback;

  const HikerRuleAvatar({
    super.key,
    required this.rule,
    this.size = 32,
    this.borderRadius = 8,
    this.fallback,
  });

  static const List<Color> _palette = [
    Color(0xFF3B82F6), // 蓝
    Color(0xFF10B981), // 绿
    Color(0xFF8B5CF6), // 紫
    Color(0xFFF59E0B), // 琥珀
    Color(0xFFEC4899), // 粉
    Color(0xFF06B6D4), // 青
  ];

  static final RegExp _directiveRegex = RegExp(
    r'@(?:Headers|Referer|User-Agent|Cookie|Origin|Accept|Host|Authorization)\s*=|;(?:(?:get|post|put|head)(?:;[^;{]*)?)?\{',
    caseSensitive: false,
  );

  /// 规范化规则图标地址：支持站内相对路径补全与协议头保留
  static String resolveIconUrl(String? rawIcon, {String? ruleUrl}) {
    final trimmed = rawIcon?.trim() ?? '';
    if (trimmed.isEmpty || trimmed.startsWith('hiker://images/null')) {
      return '';
    }
    if (trimmed.startsWith('data:image/') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('//') ||
        trimmed.startsWith('hiker://') ||
        trimmed.startsWith('file://')) {
      return trimmed;
    }

    final baseUri = _tryParseHttpUri(ruleUrl);
    if (baseUri == null) {
      return trimmed;
    }

    final directiveMatch = _directiveRegex.firstMatch(trimmed);
    final pathPart = (directiveMatch != null
            ? trimmed.substring(0, directiveMatch.start)
            : trimmed)
        .trim();
    final suffix =
        directiveMatch != null ? trimmed.substring(directiveMatch.start) : '';
    if (pathPart.isEmpty || pathPart.contains('://')) {
      return trimmed;
    }
    return '${baseUri.resolve(pathPart)}$suffix';
  }

  /// 从规则主 URL 提取同源 Referer，辅助防盗链站点加载站内图标
  static String? resolveFallbackReferer(String? ruleUrl) {
    final uri = _tryParseHttpUri(ruleUrl);
    if (uri == null) return null;
    return '${uri.origin}/';
  }

  static Uri? _tryParseHttpUri(String? rawUrl) {
    final trimmed = rawUrl?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return uri;
  }

  Widget _buildInitialBadge() {
    final initialChar = rule.title.isNotEmpty ? rule.title.characters.first : '视';
    final avatarBg = _palette[rule.title.hashCode.abs() % _palette.length];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: avatarBg.withOpacity(0.15),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Text(
        initialChar,
        style: TextStyle(
          fontSize: (size * 0.47).clamp(11.0, 22.0),
          fontWeight: FontWeight.bold,
          color: avatarBg,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fallbackWidget = fallback ?? _buildInitialBadge();
    final effectiveIcon = resolveIconUrl(rule.icon, ruleUrl: rule.url);
    if (effectiveIcon.isEmpty) {
      return fallbackWidget;
    }

    final radius = BorderRadius.circular(borderRadius);
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: size,
        height: size,
        child: HikerImage(
          imageUrl: effectiveIcon,
          width: size,
          height: size,
          fit: BoxFit.cover,
          fallbackReferer: resolveFallbackReferer(rule.url),
          placeholder: fallbackWidget,
          errorWidget: fallbackWidget,
        ),
      ),
    );
  }
}
