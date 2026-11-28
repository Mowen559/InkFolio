import 'col_type.dart';
import 'rule.dart';
import 'rule_item.dart';

/// DeepCloud 统一四段式模型第 1 段：标准频道/分类项
class DeepCategoryOption {
  final String label;
  final String value;
  final String? group;

  const DeepCategoryOption({required this.label, required this.value, this.group});

  Map<String, dynamic> toJson() => {
        'label': label,
        'value': value,
        if (group != null) 'group': group,
      };
}

/// DeepCloud 2.0 跨端自适应布局语义意向
enum DeepLayoutIntent {
  /// 海报瀑布流 / 自适应网格（手机 2~3 列，PC 自适应平铺 4~8 列，TV 遥控器大卡焦点）
  posterGrid('poster_grid'),

  /// 16:9 横版视频卡片网格
  landscapeGrid('landscape_grid'),

  /// 焦点轮播大屏 Banner
  bannerCarousel('banner_carousel'),

  /// 横向滑动画廊行 (TV Row 沉浸滑轨)
  railRow('rail_row'),

  /// 分组标题栏
  sectionHeader('section_header'),

  /// 动态多级标签筛选器
  filterBar('filter_bar'),

  /// 自定义/特殊视图
  custom('custom');

  final String code;
  const DeepLayoutIntent(this.code);

  static DeepLayoutIntent fromString(String? val) {
    if (val == null) return DeepLayoutIntent.posterGrid;
    for (final e in DeepLayoutIntent.values) {
      if (e.code == val || e.name == val) return e;
    }
    return DeepLayoutIntent.posterGrid;
  }
}

/// 媒体形态分类
enum DeepMediaType {
  movie,
  tv,
  anime,
  variety,
  shortVideo,
  music,
  live,
  other;

  static DeepMediaType fromString(String? val) {
    if (val == null) return DeepMediaType.movie;
    for (final e in DeepMediaType.values) {
      if (e.name.toLowerCase() == val.toLowerCase()) return e;
    }
    return DeepMediaType.movie;
  }
}

/// 交互动作类型
enum DeepActionType {
  /// 进入媒体详情页
  detail,

  /// 直接起播（直播/直链）
  play,

  /// 外部/内部网页跳转
  link,

  /// 触发规则内部子页面/动态脚本
  script,

  /// 纯展示无动作
  none;
}

/// 媒体交互动作契约
class DeepActionContract {
  final DeepActionType type;
  final String target;
  final Map<String, dynamic> params;

  const DeepActionContract({
    required this.type,
    required this.target,
    this.params = const {},
  });

  factory DeepActionContract.fromJson(Map<String, dynamic> json) {
    return DeepActionContract(
      type: DeepActionType.values.firstWhere(
        (e) => e.name == json['type'],
        orElse: () => DeepActionType.detail,
      ),
      target: json['target']?.toString() ?? '',
      params: json['params'] is Map ? Map<String, dynamic>.from(json['params']) : const {},
    );
  }

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'target': target,
    if (params.isNotEmpty) 'params': params,
  };
}

/// DeepCloud 2.0 基础媒体条目实体 (彻底解耦 UI 排版)
class DeepMediaItem {
  final String id;
  final String title;
  final String? cover;
  final String? badge;
  final String? description;
  final List<String> tags;
  final DeepMediaType mediaType;
  final double? rating;
  final DeepLayoutIntent layoutIntent;
  final DeepActionContract action;
  final Map<String, dynamic> extra;

  const DeepMediaItem({
    required this.id,
    required this.title,
    this.cover,
    this.badge,
    this.description,
    this.tags = const [],
    this.mediaType = DeepMediaType.movie,
    this.rating,
    this.layoutIntent = DeepLayoutIntent.posterGrid,
    required this.action,
    this.extra = const {},
  });

  factory DeepMediaItem.fromJson(Map<String, dynamic> json) {
    return DeepMediaItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      cover: json['cover']?.toString() ?? json['img']?.toString() ?? json['pic']?.toString(),
      badge: json['badge']?.toString() ?? json['desc']?.toString(),
      description: json['description']?.toString() ?? json['content']?.toString(),
      tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      mediaType: DeepMediaType.fromString(json['media_type']?.toString()),
      rating: json['rating'] != null ? double.tryParse(json['rating'].toString()) : null,
      layoutIntent: DeepLayoutIntent.fromString(json['layout_intent']?.toString()),
      action: json['action'] is Map
          ? DeepActionContract.fromJson(Map<String, dynamic>.from(json['action']))
          : DeepActionContract(
              type: DeepActionType.detail,
              target: json['url']?.toString() ?? '',
            ),
      extra: json['extra'] is Map ? Map<String, dynamic>.from(json['extra']) : const {},
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    if (cover != null) 'cover': cover,
    if (badge != null) 'badge': badge,
    if (description != null) 'description': description,
    if (tags.isNotEmpty) 'tags': tags,
    'media_type': mediaType.name,
    if (rating != null) 'rating': rating,
    'layout_intent': layoutIntent.code,
    'action': action.toJson(),
    if (extra.isNotEmpty) 'extra': extra,
  };
}

/// 分集条目
class DeepEpisode {
  final String id;
  final String name;
  final String rawUrl;
  final String? badge;

  const DeepEpisode({
    required this.id,
    required this.name,
    required this.rawUrl,
    this.badge,
  });

  factory DeepEpisode.fromJson(Map<String, dynamic> json) => DeepEpisode(
    id: json['id']?.toString() ?? json['name']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    rawUrl: json['raw_url']?.toString() ?? json['url']?.toString() ?? '',
    badge: json['badge']?.toString(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'raw_url': rawUrl,
    if (badge != null) 'badge': badge,
  };
}

/// 播放列表源
class DeepPlaylist {
  final String sourceId;
  final String sourceName;
  final List<DeepEpisode> episodes;

  const DeepPlaylist({
    required this.sourceId,
    required this.sourceName,
    required this.episodes,
  });

  factory DeepPlaylist.fromJson(Map<String, dynamic> json) => DeepPlaylist(
    sourceId: json['source_id']?.toString() ?? 'default',
    sourceName: json['source_name']?.toString() ?? json['name']?.toString() ?? '默认线路',
    episodes: (json['episodes'] as List?)
            ?.map((e) => DeepEpisode.fromJson(Map<String, dynamic>.from(e)))
            .toList() ??
        const [],
  );

  Map<String, dynamic> toJson() => {
    'source_id': sourceId,
    'source_name': sourceName,
    'episodes': episodes.map((e) => e.toJson()).toList(),
  };
}

/// 媒体详情模型
class DeepMediaDetail {
  final String id;
  final String title;
  final String? cover;
  final String? description;
  final String? releaseYear;
  final String? region;
  final double? rating;
  final List<String> directors;
  final List<String> actors;
  final List<String> tags;
  final List<DeepPlaylist> playlists;
  final Map<String, dynamic> extra;

  const DeepMediaDetail({
    required this.id,
    required this.title,
    this.cover,
    this.description,
    this.releaseYear,
    this.region,
    this.rating,
    this.directors = const [],
    this.actors = const [],
    this.tags = const [],
    required this.playlists,
    this.extra = const {},
  });

  factory DeepMediaDetail.fromJson(Map<String, dynamic> json) => DeepMediaDetail(
    id: json['id']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    cover: json['cover']?.toString() ?? json['img']?.toString() ?? json['pic']?.toString(),
    description: json['description']?.toString() ?? json['desc']?.toString(),
    releaseYear: json['year']?.toString(),
    region: json['region']?.toString(),
    rating: json['rating'] != null ? double.tryParse(json['rating'].toString()) : null,
    directors: (json['directors'] as List?)?.map((e) => e.toString()).toList() ?? const [],
    actors: (json['actors'] as List?)?.map((e) => e.toString()).toList() ?? const [],
    tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
    playlists: (json['playlists'] as List?)
            ?.map((e) => DeepPlaylist.fromJson(Map<String, dynamic>.from(e)))
            .toList() ??
        const [],
    extra: json['extra'] is Map ? Map<String, dynamic>.from(json['extra']) : const {},
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    if (cover != null) 'cover': cover,
    if (description != null) 'description': description,
    if (releaseYear != null) 'year': releaseYear,
    if (region != null) 'region': region,
    if (rating != null) 'rating': rating,
    if (directors.isNotEmpty) 'directors': directors,
    if (actors.isNotEmpty) 'actors': actors,
    if (tags.isNotEmpty) 'tags': tags,
    'playlists': playlists.map((e) => e.toJson()).toList(),
    if (extra.isNotEmpty) 'extra': extra,
  };
}

/// 最终播放提取结果
class DeepPlayResult {
  final String url;
  final String? quality;
  final Map<String, String> headers;
  final String? danmakuUrl;

  const DeepPlayResult({
    required this.url,
    this.quality,
    this.headers = const {},
    this.danmakuUrl,
  });

  factory DeepPlayResult.fromJson(Map<String, dynamic> json) => DeepPlayResult(
    url: json['url']?.toString() ?? '',
    quality: json['quality']?.toString(),
    headers: json['headers'] is Map ? Map<String, String>.from(json['headers']) : const {},
    danmakuUrl: json['danmaku_url']?.toString(),
  );

  Map<String, dynamic> toJson() => {
    'url': url,
    if (quality != null) 'quality': quality,
    if (headers.isNotEmpty) 'headers': headers,
    if (danmakuUrl != null) 'danmaku_url': danmakuUrl,
  };
}

/// =========================================================================
/// 双轨制转译器：将海阔视界旧规则与旧视图模型平滑转译为 DeepCloud 2.0 规范实体
/// =========================================================================
class HikerToDeepAdapter {
  /// 将单个旧版 RuleItem 映射为原生自适应 DeepMediaItem
  static DeepMediaItem fromRuleItem(RuleItem old) {
    final layoutIntent = _mapColTypeToLayoutIntent(old.colType);
    final actionType = _determineActionType(old);

    return DeepMediaItem(
      id: old.url ?? old.title,
      title: old.title,
      cover: old.img,
      badge: old.desc,
      description: old.content,
      layoutIntent: layoutIntent,
      action: DeepActionContract(
        type: actionType,
        target: old.url ?? '',
        params: old.extra,
      ),
      extra: old.extra,
    );
  }

  /// 批量转译列表
  static List<DeepMediaItem> fromRuleItemList(List<RuleItem> items) {
    return items.map(fromRuleItem).toList();
  }

  /// 从传统海阔规则 className / classUrl 提取标准分类列表
  static List<DeepCategoryOption> extractCategories(HikerRule rule) {
    final names = (rule.className ?? '')
        .replaceAll('\n', '&')
        .split('&')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final urls = (rule.classUrl ?? '')
        .replaceAll('\n', '&')
        .split('&')
        .map((s) => s.trim())
        .toList();
    if (names.isEmpty) {
      return const [DeepCategoryOption(label: '全部', value: '')];
    }
    return List<DeepCategoryOption>.generate(names.length, (i) {
      final val = i < urls.length ? urls[i] : '';
      return DeepCategoryOption(label: names[i], value: val);
    });
  }

  /// 将海阔 60 栅格 col_type 映射为多端通用的语义意图
  static DeepLayoutIntent _mapColTypeToLayoutIntent(ArticleColType colType) {
    switch (colType) {
      case ArticleColType.movie1:
      case ArticleColType.movie1LeftPic:
      case ArticleColType.movie1VerticalPic:
      case ArticleColType.movie1VerticalPicBlur:
      case ArticleColType.pic1:
      case ArticleColType.pic1Card:
        return DeepLayoutIntent.bannerCarousel;

      case ArticleColType.movie2:
      case ArticleColType.movie3:
      case ArticleColType.pic2:
      case ArticleColType.pic3:
        return DeepLayoutIntent.posterGrid;

      case ArticleColType.video:
      case ArticleColType.x5WebviewSingle:
        return DeepLayoutIntent.landscapeGrid;

      case ArticleColType.text1:
      case ArticleColType.textCenter1:
      case ArticleColType.line:
      case ArticleColType.lineBlank:
      case ArticleColType.blankBlock:
        return DeepLayoutIntent.sectionHeader;

      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
      case ArticleColType.icon2:
      case ArticleColType.icon3RoundFill:
      case ArticleColType.icon4:
      case ArticleColType.icon5:
        return DeepLayoutIntent.filterBar;

      default:
        return DeepLayoutIntent.posterGrid;
    }
  }

  static DeepActionType _determineActionType(RuleItem item) {
    final url = item.url ?? '';
    if (url.startsWith('hiker://page/')) return DeepActionType.script;
    if (url.startsWith('http://') || url.startsWith('https://')) {
      if (url.contains('.m3u8') || url.contains('.mp4') || url.contains('.flv')) {
        return DeepActionType.play;
      }
      return DeepActionType.detail;
    }
    return DeepActionType.detail;
  }
}
