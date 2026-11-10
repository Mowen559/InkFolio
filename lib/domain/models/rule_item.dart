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

  RuleItem({
    required this.title,
    this.desc,
    this.img,
    this.url,
    this.colType = ArticleColType.movie3,
    this.content,
    this.extra = const {},
    this.input,
  });

  factory RuleItem.fromJson(Map<String, dynamic> json) {
    final rawColType = json['col_type']?.toString();
    final colType = ArticleColType.fromString(rawColType);

    // 提取可能的图片字段 (海阔规则可能使用 pic, pic_url, img, picture, cover)
    final image = json['pic'] ?? json['pic_url'] ?? json['img'] ?? json['picture'] ?? json['cover'];

    return RuleItem(
      title: (json['title'] ?? '').toString(),
      desc: json['desc']?.toString(),
      img: image?.toString(),
      url: json['url']?.toString(),
      colType: colType,
      content: json['content']?.toString(),
      extra: json['extra'] is Map ? Map<String, dynamic>.from(json['extra']) : {},
      input: json['input']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      if (desc != null) 'desc': desc,
      if (img != null) 'img': img,
      if (url != null) 'url': url,
      'col_type': colType.code,
      if (content != null) 'content': content,
      if (extra.isNotEmpty) 'extra': extra,
      if (input != null) 'input': input,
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
    );
  }
}
