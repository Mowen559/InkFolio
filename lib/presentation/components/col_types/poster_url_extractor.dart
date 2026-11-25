import 'dart:convert';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';

/// 电影海报 X5 URL 百分号容错解码与元数据提取器 (PosterUrlExtractor)
class PosterUrlExtractor {
  /// 容错型百分号解码器（遭遇非法编码百分号时不抛异常，尽最大努力提取中文与纯文本）
  static String safeDecodePercent(String input) {
    if (input.isEmpty) return '';
    try {
      return Uri.decodeFull(input);
    } catch (_) {}
    try {
      return Uri.decodeComponent(input);
    } catch (_) {}
    final buffer = StringBuffer();
    int i = 0;
    while (i < input.length) {
      if (input[i] == '%' && i + 2 < input.length) {
        final val = int.tryParse(input.substring(i + 1, i + 3), radix: 16);
        if (val != null) {
          final bytes = <int>[val];
          i += 3;
          while (i < input.length && input[i] == '%' && i + 2 < input.length) {
            final nextVal = int.tryParse(input.substring(i + 1, i + 3), radix: 16);
            if (nextVal != null) {
              bytes.add(nextVal);
              i += 3;
            } else {
              break;
            }
          }
          try {
            buffer.write(utf8.decode(bytes));
          } catch (_) {
            buffer.write(String.fromCharCodes(bytes));
          }
          continue;
        }
      }
      buffer.write(input[i]);
      i++;
    }
    return buffer.toString();
  }

  /// 从 Webview URL / 参数中解析出海报 Banner 所需的 RuleItem
  static RuleItem? extractPosterItemFromWebUrl(RuleItem original, String rawUrl) {
    try {
      String text = rawUrl;
      if (text.contains('url=')) text = text.substring(text.indexOf('url=') + 4);
      if (text.contains('&case=')) text = text.substring(0, text.indexOf('&case='));
      text = safeDecodePercent(text.replaceAll('@AND@', '&').replaceAll('@HASH@', '#'));

      final startBrace = text.indexOf('{');
      final endBrace = text.lastIndexOf('}');
      if (startBrace != -1 && endBrace > startBrace) {
        final map = jsonDecode(text.substring(startBrace, endBrace + 1));
        if (map is Map) return _buildPosterItemFromMap(original, map);
      }
    } catch (_) {}
    if ((original.img != null && original.img!.isNotEmpty) || original.title.isNotEmpty) {
      return RuleItem(
        title: original.title,
        desc: original.desc,
        img: original.img,
        url: original.url,
        colType: ArticleColType.movie1VerticalPicBlur,
        extra: {...original.extra, 'isHeroBanner': true},
      );
    }
    return null;
  }

  static RuleItem _buildPosterItemFromMap(RuleItem original, Map map) {
    final rawTitle = map['片名']?.toString() ?? map['title']?.toString() ?? original.title;
    final title = HikerRichText.getPlainText(rawTitle).trim();
    final img = map['图片']?.toString() ?? map['img']?.toString() ?? map['pic']?.toString() ?? original.img;
    final year = HikerRichText.getPlainText(map['年份']?.toString() ?? '').trim();

    final rawType = map['类型']?.toString() ?? '';
    final rawStatus = map['状态']?.toString() ?? '';
    final rawExtra = map['附加']?.toString() ?? '';

    final isTypeLong = rawType.length > 15 || rawType.contains('导演') || rawType.contains('主演') || rawType.contains('<');
    final isStatusLong =
        rawStatus.length > 20 || rawStatus.contains('导演') || rawStatus.contains('主演') || rawStatus.contains('<');

    final cleanType = isTypeLong ? '' : HikerRichText.getPlainText(rawType).trim();
    final cleanStatus = isStatusLong
        ? ''
        : HikerRichText.getPlainText(rawStatus.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')).trim();

    final descCandidates = <String>[
      if (rawExtra.trim().isNotEmpty) rawExtra.trim(),
      if (isTypeLong && rawType.trim().isNotEmpty) rawType.trim(),
      if (isStatusLong && rawStatus.trim().isNotEmpty) rawStatus.trim(),
    ];
    String desc = descCandidates.join('\n');
    if (desc.isEmpty) desc = [year, cleanType, cleanStatus].where((s) => s.isNotEmpty).join(' · ');

    return RuleItem(
      title: title.isNotEmpty ? title : original.title,
      desc: desc.isNotEmpty ? desc : original.desc,
      img: (img != null && img.isNotEmpty) ? img : original.img,
      url: original.url,
      colType: ArticleColType.movie1VerticalPicBlur,
      extra: {
        ...original.extra,
        'year': year,
        'type': cleanType,
        'status': cleanStatus,
        'rawDesc': desc,
        'isHeroBanner': true,
      },
    );
  }
}
