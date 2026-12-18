import 'netdisk_episode_cleaner.dart';

/// 海阔视界影视剧集与大标题自然语言分析器 (SeriesAnalyzer)
/// 100% 同构移植自 PC 端 series-analyzer.ts
class SeriesAnalyzer {
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');
  static final RegExp _leadingEpPrefixRegex = RegExp(r'^[\s🎬▶️🍿🎞️📺🔹🔸\-_]+');

  /// 剥离 HTML 标签、特殊装饰符与引号
  static String stripHtmlAndDecorations(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll(_htmlTagRegex, '')
        .replaceAll('““””', '')
        .replaceAll('““', '')
        .replaceAll('””', '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .trim();
  }

  /// 清洗单集标题 (移除前导表情符号、播放图标等)
  static String cleanEpisodeTitle(String title) {
    if (title.isEmpty) return '未命名集数';
    final stripped = stripHtmlAndDecorations(title);
    return stripped.replaceFirst(_leadingEpPrefixRegex, '').trim();
  }

  /// 严密判定剧名是否为无效占位符 (防止将分类、集数、网盘名误当作剧名)
  static bool isInvalidSeriesName(String? rawName, [String? ruleTitle]) {
    if (rawName == null || rawName.trim().isEmpty) return true;

    // 清理首尾表情、标点与括号
    String clean = rawName
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'[\u{1F300}-\u{1F9FF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}]', unicode: true), '')
        .replaceFirst(RegExp(r'^[📁📂🗂️🎬📺💾💿🎞️🍿🏷️📌🔹🔸\s]+'), '')
        .replaceFirst(RegExp(r'^[“”‘’"\[【《(（\s]+'), '')
        .replaceAll(RegExp(r'[“”‘’"\]】》)）\s]+$'), '')
        .trim();

    if (clean.length < 2) return true;

    // 0. 规则名称本身不可作为剧名
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final cleanRule = ruleTitle.replaceAll(RegExp(r'[._\-\s]'), '').trim();
      final cleanCand = clean.replaceAll(RegExp(r'[._\-\s]'), '').trim();
      if (cleanCand.isNotEmpty && (cleanCand == cleanRule || cleanCand.contains(cleanRule) || cleanRule.contains(cleanCand))) {
        return true;
      }
    }

    // 1. 系统/跳转保留字与通用频道/分类导航词汇
    final navKeywords = RegExp(
      r'^(?:链接定向|redirect|detail|play|search|搜索|搜索.*|聚合搜索|输入|请输入.*|合集|资源列表|播放列表|影视|视频|默认分类|未分类|全部|首页|搜索结果|数据源|云盘|小程序|规则库|分类|排行|排行榜|推荐|热播|最新|片单|更新|追剧|历史|收藏|设置|更多|发现|频道|栏目|筛选|关于.*|清除.*|清空.*|操作.*|管理.*|换源.*|解析.*|电视剧|电影|综艺|动漫|短剧|纪录片|少儿|动画|音乐|直播)$',
      caseSensitive: false,
    );
    if (navKeywords.hasMatch(clean)) return true;

    // 1.1 风控验证、盾拦截与错误提示词汇
    if (RegExp(r'(?:安全验证|安全检测|人机验证|滑块验证|滑动验证|被盾拦截|Cookie失效|重新验证|点击进行验证|challenge|人机身份)').hasMatch(clean)) {
      return true;
    }

    // 2. 纯单集标识 (第01集, EP02, 212)
    if (RegExp(r'^(?:第?\s*\d+\s*[集话期]?|EP\d+|E\d+|P\d+|\d{1,4})$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }

    // 3. 集数区间与范围标识 (如 "201-", "201-213", "第01-12集")
    if (RegExp(r'^(?:第?\s*\d+\s*[-~至到]\s*(?:\d+)?\s*[集话期]?|\d+\s*[-~至到]\s*(?:\d+)?)$').hasMatch(clean)) {
      return true;
    }

    // 4. 网盘与存储渠道 (夸克, 阿里, 百度, 迅雷, UC, 115 等)
    if (RegExp(r'^(?:夸克|阿里|百度|迅雷|UC|天翼|移动|115|玩偶|玩偶哥哥|云盘君)?(?:网盘|云盘|转存|资源|磁力|下载|离线|合集)+$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }
    if (RegExp(r'^(?:夸克|阿里|百度|迅雷|UC|115)$').hasMatch(clean)) {
      return true;
    }

    // 5. 清晰度与编码规格 (4K, 1080P, 720P, 2160P, HD, BD, REMUX, HEVC, 蓝光等)
    if (RegExp(r'^(?:4K|1080P|720P|2160P|HD|BD|REMUX|HEVC|H264|H265|HDR|DV|SDR|60帧|高码率|原画|蓝光)(?:[_\-\s].*)?$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }

    // 6. 纯英文无中文的短代码 (如 D-DOUQPP, SEASON_01)
    if (RegExp(r'^[a-zA-Z0-9_\-\.\s]{2,40}$').hasMatch(clean) && !RegExp(r'[\u4e00-\u9fa5]').hasMatch(clean)) {
      return true;
    }

    return false;
  }

  static final RegExp _netdiskFileNoiseHintRegex = RegExp(
    r'\.(?:mkv|mp4|avi|ts|rmvb|webm|m3u8)$|(?:2160p|1080p|720p|x264|x265|h\.?265|hevc|web-?dl|10bit|ddp\d)|^\[(?:夸克|阿里|迅雷|115|4K)\]',
    caseSensitive: false,
  );

  /// 若标题携带网盘/封装/码率噪音则优先剥离为纯净剧名
  static String _sanitizeTitleIfNetdisk(String text) {
    if (_netdiskFileNoiseHintRegex.hasMatch(text)) {
      final cleaned = NetdiskEpisodeCleaner.cleanSeriesTitle(text);
      if (cleaned.isNotEmpty) return cleaned;
    }
    return text;
  }

  /// 从当前项目与父级线索中逆向提纯出真正的影视大标题
  static String resolveTrueSeriesTitle({
    required String pageTitle,
    required String parentItemTitle,
    String? ruleTitle,
  }) {
    // 优先检查 parentItemTitle (主页被点击的卡片通常是真正的影视剧名)
    final cleanParent = _sanitizeTitleIfNetdisk(stripHtmlAndDecorations(parentItemTitle));
    if (!isInvalidSeriesName(cleanParent, ruleTitle)) {
      return cleanParent;
    }

    // 其次检查页面标题
    final cleanPage = _sanitizeTitleIfNetdisk(stripHtmlAndDecorations(pageTitle));
    if (!isInvalidSeriesName(cleanPage, ruleTitle)) {
      return cleanPage;
    }

    return cleanParent.isNotEmpty ? cleanParent : (cleanPage.isNotEmpty ? cleanPage : '影视剧集');
  }
}
