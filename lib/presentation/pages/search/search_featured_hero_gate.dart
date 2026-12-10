import '../../../core/config/app_settings.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';

/// 搜索页影视巨幕卡（SearchFeaturedHeroCard）与异步选集水合主动准入门控
///
/// 避免将《dm盒子》、弹幕插件、工具/网盘/聚合菜单或纯文本/图标条目误套用影视巨幕卡样式。
class SearchFeaturedHeroGate {
  SearchFeaturedHeroGate._();

  static const Set<String> _nonCinemaRuleTypes = {
    'all',
    'tool',
    'tools',
    'utility',
    'danmaku',
    'dm',
    'read',
    'novel',
    'book',
    'comic',
    'manga',
    'music',
    'audio',
    'radio',
    'live',
    'picture',
    'image',
    'news',
    'pan',
    'netdisk',
    'drive',
  };

  static final RegExp _nonCinemaTitleOrGroupRe = RegExp(
    r'(?:dm盒子|弹幕|danmaku|云盘|网盘|阿里盘|阿里云盘|夸克|百度盘|迅雷|聚合|聚阅|工具|书架|小说|漫画|听书|有声|音乐|电台|图库|壁纸|直播|iptv)',
    caseSensitive: false,
  );

  static final RegExp _statusOrPromptTitleRe = RegExp(
    r'^(?:⚠️|❌|搜索|点我|点击|加载中|正在|暂无|未找到|没有找到|请先|验证码|安全验证|登录|设置|关于|提示|说明)',
  );

  static const Set<ArticleColType> _mediaPosterColTypes = {
    ArticleColType.movie1,
    ArticleColType.movie2,
    ArticleColType.movie3,
    ArticleColType.movie1LeftPic,
    ArticleColType.movie1VerticalPic,
    ArticleColType.movie1VerticalPicBlur,
    ArticleColType.movie3Marquee,
    ArticleColType.pic1,
    ArticleColType.pic2,
    ArticleColType.pic3,
    ArticleColType.pic1Full,
    ArticleColType.pic1Center,
    ArticleColType.pic1Card,
    ArticleColType.pic2Card,
    ArticleColType.pic3Square,
    ArticleColType.cardPic1,
    ArticleColType.cardPic2,
    ArticleColType.cardPic3,
    ArticleColType.cardPic3Center,
    ArticleColType.cardPic22,
    ArticleColType.cardPic22Left,
    ArticleColType.icon1LeftPic,
  };

  /// 判断自定义聚合搜索范围标签本身是否明确指向非影视/弹幕/工具宿主
  static bool isNonCinemaCustomLabel(String? customLabel) {
    final label = (customLabel ?? '').trim();
    if (label.isEmpty) return false;
    return _nonCinemaTitleOrGroupRe.hasMatch(label);
  }

  /// 判断规则在搜索场景下是否属于非影视/弹幕盒/工具/网盘/聚合类别
  static bool isNonCinemaSearchRule(HikerRule rule) {
    if (AppSettings.isExplicitNonVideoRule(rule)) return true;
    final type = (rule.type ?? '').trim().toLowerCase();
    if (_nonCinemaRuleTypes.contains(type)) return true;

    final titleAndGroup = '${rule.title} ${rule.group ?? ''}'.trim();
    if (titleAndGroup.isNotEmpty && _nonCinemaTitleOrGroupRe.hasMatch(titleAndGroup)) {
      return true;
    }

    final col = rule.colType.trim().toLowerCase();
    return col.contains('comic') ||
        col.contains('novel') ||
        col.contains('book') ||
        col.contains('music') ||
        col.contains('audio') ||
        col.startsWith('rich_text') ||
        col.startsWith('long_text');
  }

  /// 判断条目视图类型是否属于影视/海报卡片系
  static bool isMediaPosterColType(ArticleColType colType) =>
      _mediaPosterColTypes.contains(colType);

  /// 判断条目是否包含可用封面海报（排除内置图标占位）
  static bool hasUsablePosterImage(RuleItem item) {
    final pic = (item.picUrl ?? '').trim();
    if (pic.isEmpty) return false;
    final lower = pic.toLowerCase();
    if (lower == 'null' || lower == 'undefined') return false;
    if (lower.startsWith('hiker://images/') || lower.startsWith('assets/')) return false;
    return !lower.contains('placeholder');
  }

  /// 判断条目 URL 是否指向真实详情/可跳转目标
  static bool hasActionableDetailTarget(RuleItem item) {
    final url = (item.url ?? '').trim();
    if (url.isEmpty) return false;
    final lower = url.toLowerCase();
    if (lower.startsWith('toast://') ||
        lower.startsWith('hiker://empty') ||
        lower.startsWith('hiker://search') ||
        lower.startsWith('copy://') ||
        lower.startsWith('back://') ||
        lower == 'back') {
      return false;
    }
    if (lower.startsWith('js:') || lower.startsWith('.js:')) return false;
    if (lower.contains('refreshpage(') &&
        !lower.contains('http') &&
        !lower.contains('hiker://page/')) {
      return false;
    }
    return true;
  }

  /// 判断条目标题是否属于提示/状态/操作指令而非作品名称
  static bool isStatusOrPromptTitle(RuleItem item) {
    final clean = HikerRichText.getPlainText(item.title).trim();
    if (clean.isEmpty) return true;
    return _statusOrPromptTitleRe.hasMatch(clean);
  }

  /// 搜索结果首条是否准入渲染为 SearchFeaturedHeroCard
  static bool shouldRenderAsFeaturedHero(HikerRule rule, RuleItem item) {
    if (rule.isDeepApp) {
      final rawDeep = item.extra['deepAppItem'];
      if (rawDeep is! Map) return false;
      final hasPlaylists =
          rawDeep['playlists'] is List && (rawDeep['playlists'] as List).isNotEmpty;
      final hasSearchPreview = rawDeep['searchPreview'] is Map;
      final cover = '${rawDeep['cover'] ?? rawDeep['pic'] ?? item.picUrl ?? ''}'.trim();
      if (rule.id.startsWith('toolkit-') && !hasPlaylists && !hasSearchPreview) {
        return false;
      }
      return hasPlaylists ||
          hasSearchPreview ||
          (cover.isNotEmpty && !isNonCinemaSearchRule(rule));
    }

    if (isNonCinemaSearchRule(rule)) return false;
    if (!AppSettings.isLikelyVideoOrAnimeRule(rule)) return false;
    if (!isMediaPosterColType(item.colType)) return false;
    if (isStatusOrPromptTitle(item)) return false;
    if (!hasUsablePosterImage(item)) return false;
    return hasActionableDetailTarget(item);
  }

  /// 搜索结果首条是否准入触发异步详情与选集水合
  static bool isEligibleForEpisodeHydration(HikerRule rule, RuleItem item) =>
      shouldRenderAsFeaturedHero(rule, item);
}
