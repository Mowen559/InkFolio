import 'dart:convert';

import 'col_type.dart';

/// 海阔视界动态视图卡片条目实体
class RuleItem {
  final String title;
  final String? desc;
  final String? img;
  final String? url;
  final ArticleColType colType;
  final String? content;
  final Map<String, dynamic> extra;
  final String? input;
  final double? customHeight;
  final double? customAspectRatio;
  final bool isBlur;

  /// 向后兼容海阔多别名字段
  String? get picUrl => img;
  String? get pic => img;

  RuleItem({
    required this.title,
    this.desc,
    this.img,
    this.url,
    this.colType = ArticleColType.movie3,
    this.content,
    this.extra = const {},
    this.input,
    this.customHeight,
    this.customAspectRatio,
    this.isBlur = false,
  });

  factory RuleItem.empty() => RuleItem(title: '');

  factory RuleItem.fromJson(Map<String, dynamic> json) {
    // 提取可能的图片字段 (海阔规则可能使用 pic, pic_url, img, picture, cover)
    final image = json['pic'] ?? json['pic_url'] ?? json['img'] ?? json['picture'] ?? json['cover'];
    final hasImage = image != null &&
        image.toString().trim().isNotEmpty &&
        !image.toString().startsWith('hiker://images/null');

    final rawColType = json['col_type']?.toString();
    final colType = ArticleColType.fromString(rawColType, hasImage: hasImage);

    // 解析海阔复合尺寸与视觉修饰属性 (例如 movie_3{height: 120}、pic_1{16:9}、movie_3{0.5})
    double? customHeight;
    double? customAspectRatio;
    bool isBlur = false;

    if (rawColType != null && rawColType.isNotEmpty) {
      final lower = rawColType.toLowerCase();
      if (lower.contains('blur')) {
        isBlur = true;
      }

      final heightMatch = RegExp(r'height\s*:\s*([0-9.]+)').firstMatch(lower);
      if (heightMatch != null) {
        customHeight = double.tryParse(heightMatch.group(1)!);
      }

      final ratioColonMatch = RegExp(r'\{([0-9.]+)\s*:\s*([0-9.]+)\}').firstMatch(lower);
      if (ratioColonMatch != null) {
        final w = double.tryParse(ratioColonMatch.group(1)!);
        final h = double.tryParse(ratioColonMatch.group(2)!);
        if (w != null && h != null && h > 0) {
          customAspectRatio = w / h;
        }
      } else {
        final singleRatioMatch = RegExp(r'\{([0-9.]+)\}').firstMatch(lower);
        if (singleRatioMatch != null) {
          customAspectRatio = double.tryParse(singleRatioMatch.group(1)!);
        }
      }
    }

    final extraMerged = <String, dynamic>{};
    if (json['extra'] is Map) {
      extraMerged.addAll(Map<String, dynamic>.from(json['extra'] as Map));
      if (extraMerged['isBlur'] == true || extraMerged['blur'] == true) {
        isBlur = true;
      }
      if (extraMerged['height'] != null && customHeight == null) {
        customHeight = double.tryParse(extraMerged['height'].toString());
      }
      if (extraMerged['aspectRatio'] != null && customAspectRatio == null) {
        customAspectRatio = double.tryParse(extraMerged['aspectRatio'].toString());
      }
    }
    if (json['params'] is Map) {
      extraMerged.addAll(Map<String, dynamic>.from(json['params'] as Map));
    }
    if (json['pageParams'] is Map) {
      extraMerged.addAll(Map<String, dynamic>.from(json['pageParams'] as Map));
    }
    if (json['id'] != null && !extraMerged.containsKey('id')) {
      extraMerged['id'] = json['id'];
    }

    // 刚性防御：反解未序列化的 HikerUrlBuilder 或 Map 结构
    String? finalUrl;
    final rawUrl = json['url'];
    if (rawUrl is Map) {
      // 海阔多线路直链条目：url: {urls: ['a.m3u8', 'b.m3u8'], names: [...]}
      // 归一化为融合播放载荷并写入 __fusedUrl，供首页直接拉起播放器。
      final rawUrls = rawUrl['urls'];
      final playUrls = rawUrls is List
          ? rawUrls
              .map((e) => e?.toString().trim() ?? '')
              .where((e) => e.isNotEmpty)
              .toList()
          : const <String>[];
      if (playUrls.isNotEmpty) {
        final payload = <String, dynamic>{'urls': playUrls};
        final rawNames = rawUrl['names'];
        if (rawNames is List && rawNames.isNotEmpty) {
          payload['names'] = rawNames.map((e) => e?.toString() ?? '').toList();
        }
        if (rawUrl['headers'] != null) {
          payload['headers'] = rawUrl['headers'];
        }
        final encoded = jsonEncode(payload);
        finalUrl = encoded;
        extraMerged['__fusedUrl'] = encoded;
      } else {
        final base = rawUrl['url']?.toString() ?? '';
        final actions = rawUrl['actions'] as List?;
        if (actions != null && actions.isNotEmpty) {
          final sb = StringBuffer(base);
          for (final act in actions) {
            if (act is List && act.length >= 2) {
              final type = act[0]?.toString();
              final code = act[1]?.toString();
              if (type == 'lazyRule') {
                sb.write('@lazyRule=$code');
              } else if (type == 'rule') {
                sb.write('@rule=$code');
              } else if (type != null && code != null) {
                sb.write('@$type=$code');
              }
            }
          }
          finalUrl = sb.toString();
        } else {
          finalUrl = base.isNotEmpty ? base : null;
        }
      }
    } else if (rawUrl is String) {
      final trimmed = rawUrl.trim();
      if (trimmed.startsWith('{__hikerUrl:') || trimmed.startsWith('{"__hikerUrl":')) {
        final lazyMatch = RegExp(r'\[(?:lazyRule|rule),\s*([^\]]+)\]').firstMatch(trimmed);
        final baseMatch = RegExp(r'url:\s*([^,\s}]+)').firstMatch(trimmed);
        final base = baseMatch?.group(1) ?? '';
        if (lazyMatch != null) {
          finalUrl = '$base@lazyRule=${lazyMatch.group(1)}';
        } else {
          finalUrl = base.isNotEmpty ? base : null;
        }
      } else {
        finalUrl = trimmed.isNotEmpty ? trimmed : null;
      }
    }

    return RuleItem(
      title: (json['title'] ?? '').toString(),
      desc: json['desc']?.toString(),
      img: image?.toString(),
      url: finalUrl,
      colType: colType,
      content: json['content']?.toString(),
      extra: extraMerged,
      input: json['input']?.toString(),
      customHeight: customHeight,
      customAspectRatio: customAspectRatio,
      isBlur: isBlur,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      if (extra['id'] != null) 'id': extra['id'],
      if (desc != null) 'desc': desc,
      if (img != null) 'img': img,
      if (url != null) 'url': url,
      'col_type': colType.code,
      if (content != null) 'content': content,
      if (extra.isNotEmpty) 'extra': extra,
      if (input != null) 'input': input,
      if (customHeight != null) 'custom_height': customHeight,
      if (customAspectRatio != null) 'custom_aspect_ratio': customAspectRatio,
      if (isBlur) 'is_blur': isBlur,
    };
  }

  RuleItem copyWith({
    String? title,
    String? desc,
    String? img,
    String? url,
    ArticleColType? colType,
    String? content,
    Map<String, dynamic>? extra,
    String? input,
    double? customHeight,
    double? customAspectRatio,
    bool? isBlur,
  }) {
    return RuleItem(
      title: title ?? this.title,
      desc: desc ?? this.desc,
      img: img ?? this.img,
      url: url ?? this.url,
      colType: colType ?? this.colType,
      content: content ?? this.content,
      extra: extra ?? this.extra,
      input: input ?? this.input,
      customHeight: customHeight ?? this.customHeight,
      customAspectRatio: customAspectRatio ?? this.customAspectRatio,
      isBlur: isBlur ?? this.isBlur,
    );
  }
}
