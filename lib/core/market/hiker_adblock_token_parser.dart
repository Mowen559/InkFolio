enum HikerAdblockKind { adBlock, adUrl }

class HikerAdblockToken {
  final HikerAdblockKind kind;
  final String label;
  final List<String> rules;

  const HikerAdblockToken({
    required this.kind,
    required this.label,
    required this.rules,
  });
}

/// 海阔视界剪贴板广告拦截口令分类解析器
class HikerAdblockTokenParser {
  HikerAdblockTokenParser._();

  static final RegExp _adBlockHeader =
      RegExp(r'^(?:海阔视界[￥¥]ad_block[￥¥]|adBlockRule://)(.+)$', caseSensitive: false, dotAll: true);
  static final RegExp _adUrlHeader =
      RegExp(r'^(?:海阔视界[￥¥]ad_url[￥¥]|adUrlRule://)(.+)$', caseSensitive: false, dotAll: true);
  static final RegExp _elementRuleLine = RegExp(r'^[^#]+##.+');
  static final RegExp _urlFilterLine = RegExp(r'^\|\|[^\s^]+\^?');

  static HikerAdblockToken? parse(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) return null;

    final blockMatch = _adBlockHeader.firstMatch(text);
    if (blockMatch != null) {
      final rules = blockMatch.group(1)!.split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      return HikerAdblockToken(kind: HikerAdblockKind.adBlock, label: '广告元素拦截规则', rules: rules);
    }

    final urlMatch = _adUrlHeader.firstMatch(text);
    if (urlMatch != null) {
      final rules = urlMatch.group(1)!.split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      return HikerAdblockToken(kind: HikerAdblockKind.adUrl, label: '广告网址过滤规则', rules: rules);
    }

    final lines = text.split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (lines.isNotEmpty && lines.every((l) => _elementRuleLine.hasMatch(l))) {
      return HikerAdblockToken(kind: HikerAdblockKind.adBlock, label: '广告元素拦截规则', rules: lines);
    }
    if (lines.isNotEmpty && lines.every((l) => _urlFilterLine.hasMatch(l))) {
      return HikerAdblockToken(kind: HikerAdblockKind.adUrl, label: '广告网址过滤规则', rules: lines);
    }
    return null;
  }
}
