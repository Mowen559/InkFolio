import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../engine/netdisk_episode_cleaner.dart';
import 'multi_line_tab_extractor.dart';

/// 多线路拓扑识别、清洗、中文集数解析、质量评分与潜在线路统计纯函数集
class LineAggregatorHelpers {
  LineAggregatorHelpers._();

  static final RegExp _pageRangeRegex = RegExp(
    r'^(?:第)?\s*\d+\s*[-~～至]\s*\d+\s*(?:集|话|期|页|章)?$',
    caseSensitive: false,
  );
  static final RegExp _seasonEpisodeNumericRegex = RegExp(
    r'^(?:第)?\s*(\d{1,2})\s*[-–]\s*(\d{1,4})\s*(?:集|话)?$',
    caseSensitive: false,
  );
  static final RegExp _seasonSummaryTitleRegex = RegExp(
    r'^(?:▶\s*)?(?:第\s*\d+\s*季(?:\(\d+\))?|全部选集)\s*·\s*共\s*\d+\s*集$',
  );

  /// 提取 `S-E` / `SxxEyy` / `第X季第Y集` 多季分集序号，保留原始顺序且不与分页区间混淆
  static ({int season, int episode})? parseSeasonEpisodePair(String rawTitle) {
    final clean = rawTitle
        .replaceAll(_htmlTagRegex, '')
        .replaceAll(_leadingBulletEdgeQuoteRegex, '')
        .trim();
    if (clean.isEmpty) return null;
    final m = _seasonEpisodeNumericRegex.firstMatch(clean);
    if (m != null) {
      final s = int.tryParse(m.group(1) ?? '');
      final e = int.tryParse(m.group(2) ?? '');
      if (s != null && e != null && s > 0 && s <= 20 && e > 0) {
        return (season: s, episode: e);
      }
    }
    final parsed = NetdiskEpisodeCleaner.parse(clean);
    if (parsed.isExplicitSeasonEpisode && parsed.season != null && parsed.episode != null) {
      return (season: parsed.season!, episode: parsed.episode!);
    }
    return null;
  }

  /// 判断 URL 是否明确携带可播媒体或非刷新型 `@lazyRule` 脚本
  static bool hasPlayableMediaOrLazyUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty || trimmed == 'hiker://empty') return false;
    final lower = trimmed.toLowerCase();
    if (isRefreshUiLazyUrl(trimmed)) return false;
    return lower.contains('@lazyrule=') ||
        lower.contains('lazyrule=') ||
        lower.contains('x5lazy://') ||
        lower.contains('.m3u8') ||
        lower.contains('.mp4') ||
        lower.contains('video://') ||
        lower.contains('hiker://video');
  }

  /// 识别季分组统计标题（例如 `第1季 · 共 80 集` 或 `cls: rgsh`），避免被误收进选集队列
  static bool isSeasonSectionSummaryItem(RuleItem item) {
    final cls = '${item.extra['cls'] ?? ''}'.trim();
    if (cls.isNotEmpty && cls.split(RegExp(r'\s+')).contains('rgsh')) {
      return true;
    }
    if (item.colType != ArticleColType.text1) return false;
    final clean = item.title.replaceAll(_htmlTagRegex, '').replaceAll(_edgeControlQuoteRegex, '').trim();
    return _seasonSummaryTitleRegex.hasMatch(clean);
  }

  /// 判定在多线扫描或头部前向探查中是否属于可容忍的分隔/排序/翻页占位项（避免中断聚合）
  static bool isToleratedSectionGap(RuleItem item, RegExp controlRegex, RegExp nonLineRegex) {
    final col = item.colType;
    final raw = item.title.trim();
    final clean = stripDecorations(raw);
    if (col == ArticleColType.blankBlock || col == ArticleColType.line || col == ArticleColType.lineBlank) {
      return clean.isEmpty || !nonLineRegex.hasMatch(clean);
    }
    if (clean.isEmpty) return true;
    return isOrderOrPageControlTitle(raw, controlRegex) || isRefreshUiLazyUrl(item.url ?? '');
  }

  static final RegExp _compositeOrderBarRegex = RegExp(
    r'(?:共\s*\d+\s*[集话期章节篇].*(?:正序|倒序|升序|降序|点击切换|切换|排序|⇅|↑|↓)|^(?:播放线路|切换线路|线路选择|选集排序|选集正序|选集倒序|线路正序|线路倒序|点击切换|正序|倒序|升序|降序|逆序|反序)$)',
    caseSensitive: false,
  );

  static final RegExp _trailingQualityTagRegex = RegExp(
    r'(?:[-_\s]+(?:4k|2160p|1080p|720p|uhd|hd|bd|原画|蓝光|超清|高清|流畅|国语|粤语|中字))+$',
    caseSensitive: false,
  );
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');
  static final RegExp _htmlTagPlusRegex = RegExp(r'<[^>]+>');
  static final RegExp _leadingBulletEdgeQuoteRegex = RegExp(r'^[“”‘’"•·●○▸▶✓✔★☆\s]+|[“”‘’"\s]+$');
  static final RegExp _leadingBulletOnlyRegex = RegExp(r'^[•·●○▸▶✓✔★☆\s]+');
  static final RegExp _edgeQuoteOnlyRegex = RegExp(r'^[“”‘’"\s]+|[“”‘’"\s]+$');
  static final RegExp _edgeControlQuoteRegex = RegExp(r'^[“”‘’"▶▸•·\s]+|[“”‘’"\s]+$');
  static final RegExp _bracketNoteRegex = RegExp(r'[【\[（(][^】\]）)]*[】\]）)]');
  static final RegExp _decorSymbolRegex = RegExp(
    r'[\u{1F300}-\u{1F9FF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\s↑↓⇅▲▼◀▶▸►◄●○▪▫•→←【】\[\]()（）·|/\\_-]+',
    unicode: true,
  );
  static final RegExp _nonCjkRegex = RegExp(r'[^\u4e00-\u9fa5]');
  static final RegExp _digitRegex = RegExp(r'\d');

  static final RegExp _explicitEpisodeTitleRegex = RegExp(
    r'^(?:第)?\s*\d+\s*(?:集|话|期|回|章|段|节|首)?$|^(?:EP|E|P|vol)\s*\d+$|^(?:上|中|下|前|后)[篇集卷]?$|^(?:正片|预告|先导|彩蛋|番外|全集|SP\d*|OVA\d*|OAD\d*)$|^\d+(?:[-_\s]+(?:4K|2160P|1080P|720P|HD|BD))$',
    caseSensitive: false,
  );

  static final RegExp _explicitEpisodePrefixRegex = RegExp(
    r'^(?:第\s*\d+\s*[集话期回章段节首]|(?:EP|E|P|vol)\s*\d+)(?:\s|$|[：:.\-_（(【\[])',
    caseSensitive: false,
  );

  static final RegExp _specialEpisodeTagRegex = RegExp(
    r'(番外|彩蛋|花絮|先导|特辑|预告|SP\d*|OVA\d*|OAD\d*)',
    caseSensitive: false,
  );

  static final RegExp _qualityOrSourceVariantRegex = RegExp(
    r'^(?:(?:极速|高速|高码|超清|高清|流畅|蓝光|原画|精选|推荐|备用|默认|官方|官源|主线)?\s*(?:4K|8K|2160P|1440P|1080P|720P|480P|360P|UHD|HD|BD|HDR)(?:[-_\s#]*\d+)?|(?:蓝光|原画|超清|极速|高速|高码|流畅|高清|官方|官源|秒播|备用|换线|换源)(?:[-_\s#]*\d+)?)$',
    caseSensitive: false,
  );

  /// 判定是否为明确的剧集/正片标题（如 `01`、`第01集`、`EP01`、`正片`、`1-1`）
  static bool isExplicitEpisodeTitle(String rawTitle, {String url = ''}) {
    final clean = rawTitle
        .replaceAll(_htmlTagRegex, '')
        .replaceAll(_leadingBulletEdgeQuoteRegex, '')
        .trim();
    if (clean.isEmpty) return false;
    final sePair = parseSeasonEpisodePair(clean);
    if (sePair != null && (hasPlayableMediaOrLazyUrl(url) || sePair.episode <= 9 || sePair.season >= sePair.episode)) {
      return true;
    }
    return _explicitEpisodeTitleRegex.hasMatch(clean) ||
        _explicitEpisodeTitleRegex.hasMatch(stripTrailingQualitySuffix(clean));
  }

  /// 判定是否为包含明确集数前缀的选集标题（兼容 `第01集 暴雨夜`、`EP02 官方直连` 等）
  static bool isSubtitledOrNumberedEpisodeTitle(String rawTitle) {
    if (isExplicitEpisodeTitle(rawTitle)) return true;
    final clean = rawTitle
        .replaceAll(_htmlTagRegex, '')
        .replaceAll(_leadingBulletEdgeQuoteRegex, '')
        .trim();
    if (clean.isEmpty || clean.length > 48 || _pageRangeRegex.hasMatch(clean)) return false;
    return _explicitEpisodePrefixRegex.hasMatch(clean);
  }

  /// 提取特辑/番外/彩蛋标记，避免将「第1集 番外」折叠吞并到正片第1集
  static String? extractSpecialTag(String rawTitle) {
    final clean = rawTitle.replaceAll(_htmlTagRegex, '').trim();
    final m = _specialEpisodeTagRegex.firstMatch(clean);
    return m?.group(1)?.toUpperCase();
  }

  /// 判定是否为清晰度/线路切换标签名（如 `蓝光4K【推荐】`、`4K`、`蓝光`、`1080P-2`、`1080P-3`、`1080P`）
  static bool isQualityOrSourceLabel(String rawTitle) {
    final stripped = stripDecorations(rawTitle);
    if (stripped.isEmpty || isExplicitEpisodeTitle(rawTitle)) return false;
    final cleanNoSuffix = rawTitle
        .replaceAll(_htmlTagRegex, '')
        .replaceAll(_bracketNoteRegex, '')
        .replaceAll(_leadingBulletOnlyRegex, '')
        .trim();
    return _qualityOrSourceVariantRegex.hasMatch(cleanNoSuffix) ||
        _qualityOrSourceVariantRegex.hasMatch(stripped);
  }

  /// 剥离剧集末尾的画质/语言后缀（如 `01-4K` -> `01`），防止 `-4K` 与集号粘连成 `014`
  static String stripTrailingQualitySuffix(String raw) {
    final noHtml = raw.replaceAll(_htmlTagRegex, '').trim();
    final stripped = noHtml.replaceFirst(_trailingQualityTagRegex, '').trim();
    return stripped.isNotEmpty ? stripped : noHtml;
  }

  /// 判断是否为 `hiker://empty@lazyRule=...refreshPage...` 等纯 UI 换线/排序控制脚本（保留 `refreshX5WebView` 视频选集脚本）
  static bool isRefreshUiLazyUrl(String rawUrl) {
    final lower = rawUrl.trim().toLowerCase();
    final isEmptyBaseLazy = lower.startsWith('hiker://empty@lazy') ||
        lower.startsWith('hiker://empty;lazy') ||
        (lower.startsWith('hiker://empty#') && lower.contains('lazyrule=')) ||
        lower.startsWith('lazyrule=') ||
        lower.startsWith('@lazyrule=');
    if (!isEmptyBaseLazy) return false;
    if (lower.contains('refreshx5webview') && !lower.contains('refreshpage')) {
      return false;
    }
    final isStateControl = lower.contains('refreshpage') ||
        lower.contains('putvar(') ||
        lower.contains('putmyvar(') ||
        lower.contains('setitem(');
    return isStateControl &&
        !lower.contains('.m3u8') &&
        !lower.contains('.mp4') &&
        !lower.contains('video://');
  }

  /// 判断是否为复合选集统计/排序控制条（如 `共 4 集 · 正序 ⇅ 点击切换` / `1-40` 分页区间），保留可播 `S-E` 多季分集
  static bool isCompositeControlBar(String rawTitle, {String url = ''}) {
    final clean = rawTitle
        .replaceAll(_htmlTagPlusRegex, '')
        .replaceAll(_edgeControlQuoteRegex, '')
        .trim();
    if (clean.isEmpty) return false;
    if (_pageRangeRegex.hasMatch(clean)) {
      final pair = parseSeasonEpisodePair(clean);
      if (pair != null && (hasPlayableMediaOrLazyUrl(url) || pair.episode <= 9 || pair.season >= pair.episode)) {
        return false;
      }
      return true;
    }
    return _compositeOrderBarRegex.hasMatch(clean);
  }

  /// 对任意对象或 RuleItem/String 提取剥离装饰符号后的纯文本
  static String stripDecorationsSafe(Object raw) =>
      stripDecorations(raw is RuleItem ? raw.title : raw.toString());

  /// 清洗标题 HTML 与装饰符号
  static String stripDecorations(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll(_htmlTagRegex, '')
        .replaceAll(_edgeQuoteOnlyRegex, '')
        .replaceAll(_decorSymbolRegex, '')
        .trim();
  }

  /// 中文数字转换（如 第一百二十集 -> 120）
  static int? parseChineseNumber(String str) {
    if (str.isEmpty) return null;
    const digits = {
      '零': 0, '〇': 0, '一': 1, '二': 2, '两': 2,
      '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
    };
    const units = {'十': 10, '拾': 10, '百': 100, '佰': 100, '千': 1000, '仟': 1000, '万': 10000};
    final pureChn = str.replaceAll(_nonCjkRegex, '');
    if (pureChn.isEmpty) return null;

    int total = 0, current = 0;
    bool valid = false;
    for (int i = 0; i < pureChn.length; i++) {
      final c = pureChn[i];
      if (digits.containsKey(c)) {
        current = digits[c]!;
        valid = true;
      } else if (units.containsKey(c)) {
        final u = units[c]!;
        if (current == 0 && u == 10) current = 1;
        total += current * u;
        current = 0;
        valid = true;
      }
    }
    total += current;
    return valid ? total : null;
  }

  static final RegExp _score8kRegex = RegExp(r'(?:^|[^a-z0-9])(?:8k|4320p?)(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _score4kRegex = RegExp(r'(?:^|[^a-z0-9])(?:4k|2160p?|uhd)(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _score2kRegex = RegExp(r'(?:^|[^a-z0-9])(?:2k|1440p?|qhd)(?:[^a-z0-9]|$)', caseSensitive: false);
  static final RegExp _score1080Regex = RegExp(r'(?:^|[^a-z0-9])(?:1080p?|fhd|bd)(?:[^a-z0-9]|$)|蓝光', caseSensitive: false);
  static final RegExp _score720Regex = RegExp(r'(?:^|[^a-z0-9])720p?(?:[^a-z0-9]|$)|超清', caseSensitive: false);
  static final RegExp _score480Regex = RegExp(r'(?:^|[^a-z0-9])(?:540p?|480p?)(?:[^a-z0-9]|$)|高清|普清|标清', caseSensitive: false);
  static final RegExp _score360Regex = RegExp(r'(?:^|[^a-z0-9])360p?(?:[^a-z0-9]|$)|流畅', caseSensitive: false);

  /// 线路质量加权评分：单一主导画质阶梯（禁止叠加倒挂）+ 有界平局修正 + 封顶序号惩罚
  static int calculateLineScore(String lineTitle, [int index = 0]) {
    final safeIdx = index < 0 ? 0 : index;
    final idxPenalty = (safeIdx * 2).clamp(0, 8);
    if (lineTitle.isEmpty) return 100 - idxPenalty;
    final t = lineTitle.toLowerCase();

    int base = 100;
    if (_score8kRegex.hasMatch(t)) {
      base = 288;
    } else if (_score4kRegex.hasMatch(t)) {
      base = 252;
    } else if (_score2kRegex.hasMatch(t)) {
      base = 222;
    } else if (t.contains('原画')) {
      base = 202;
    } else if (_score1080Regex.hasMatch(t)) {
      base = 180;
    } else if (_score720Regex.hasMatch(t)) {
      base = 140;
    } else if (_score480Regex.hasMatch(t)) {
      base = 110;
    } else if (_score360Regex.hasMatch(t)) {
      base = 70;
    }

    int bonus = 0;
    if (t.contains('官源') || t.contains('官方') || t.contains('腾讯') || t.contains('爱奇艺') || t.contains('优酷') || t.contains('芒果') || t.contains('b站')) bonus += 5;
    if (t.contains('阿里') || t.contains('夸克') || t.contains('百度') || t.contains('115')) bonus += 4;
    if (t.contains('秒播') || t.contains('极速') || t.contains('专线') || t.contains('推荐')) bonus += 4;
    if (bonus > 12) bonus = 12;

    int penalty = 0;
    if (t.contains('备用') || t.contains('备线')) penalty += 8;
    if (t.contains('卡顿') || t.contains('慢速') || t.contains('广告')) penalty += 30;
    return base + bonus - penalty - idxPenalty;
  }

  /// 判断是否为选集排序或分页区间控件（如 `1-40`、`选集正序`、`共 4 集 · 正序 ⇅ 点击切换`）
  static bool isOrderOrPageControlTitle(String rawTitle, RegExp controlRegex, {String url = ''}) {
    final clean = rawTitle
        .replaceAll(_htmlTagPlusRegex, '')
        .replaceAll(_edgeQuoteOnlyRegex, '')
        .trim();
    if (clean.isEmpty) return false;
    return isCompositeControlBar(clean, url: url) ||
        controlRegex.hasMatch(stripDecorations(clean)) ||
        controlRegex.hasMatch(clean);
  }

  /// 探测列表实际存在的可聚合线路数量（支持平铺多线路与 Tab 动态换线双模识别）
  static int countPotentialLines(
    List<RuleItem> items, {
    required bool Function(RuleItem) isPlayableEpisode,
    required bool Function(RuleItem, int, List<RuleItem>) isUniversalLineHeader,
    required String Function(RuleItem, int) extractEpisodeKey,
    MultiLineTabPayload? multiLineData,
  }) {
    final tabPayloadLines = multiLineData?.lineCount ?? 0;
    if (items.isEmpty) return tabPayloadLines > 1 ? tabPayloadLines : 1;
    final tabDet = MultiLineTabExtractor.detectTabLineControls(items);
    final tabButtonLines = tabDet.hasTabLines ? tabDet.tabButtons.length : 1;
    int maxDetected = tabPayloadLines > tabButtonLines ? tabPayloadLines : tabButtonLines;
    int sectionCount = 0;
    String? curHeader;
    bool curHasEp = false;

    for (int i = 0; i < items.length; i++) {
      final it = items[i];
      if (isUniversalLineHeader(it, i, items)) {
        if (curHeader != null && curHasEp) sectionCount++;
        curHeader = it.title.trim();
        curHasEp = false;
        continue;
      }
      if (isPlayableEpisode(it)) {
        if (curHeader != null) curHasEp = true;
      } else if (curHeader == null || !isToleratedSectionGap(it, RegExp(r'(?:排序|正序|倒序|升序|降序|上一页|下一页)'), RegExp(r'(?:简介|推荐|猜你喜欢|评论)'))) {
        if (curHeader != null && curHasEp) sectionCount++;
        curHeader = null;
        curHasEp = false;
      }
    }
    if (curHeader != null && curHasEp) sectionCount++;
    if (sectionCount > maxDetected) maxDetected = sectionCount;

    final keyCounts = <String, int>{};
    int maxDup = 1;
    for (int i = 0; i < items.length; i++) {
      final it = items[i];
      if (!isPlayableEpisode(it)) continue;
      final k = extractEpisodeKey(it, i);
      final nextCount = (keyCounts[k] ?? 0) + 1;
      keyCounts[k] = nextCount;
      if (nextCount > maxDup) maxDup = nextCount;
    }
    return maxDup > maxDetected ? maxDup : maxDetected;
  }

  /// 剥离非真实剧集的动态换线 Tab 按钮及有明确编号剧集时的画质/线路变体前缀块
  static List<RuleItem> filterPlayableCleanEpisodes(
    List<RuleItem> items, {
    required bool Function(RuleItem) isPlayable,
    List<RuleItem> detectedTabs = const [],
    Set<String> extraTabNames = const {},
  }) {
    final excludedTabs = <RuleItem>{...detectedTabs};
    final tabNames = <String>{
      ...extraTabNames.map(stripDecorations),
      ...detectedTabs.map(stripDecorationsSafe),
    }..removeWhere((s) => s.isEmpty);

    final hasNumberedEpisodes = items.any(
      (it) => isPlayable(it) && isExplicitEpisodeTitle(it.title) && !isQualityOrSourceLabel(it.title) && _digitRegex.hasMatch(it.title),
    );

    if (hasNumberedEpisodes) {
      final firstEpIdx = items.indexWhere(
        (it) => isPlayable(it) && isExplicitEpisodeTitle(it.title) && !isQualityOrSourceLabel(it.title) && _digitRegex.hasMatch(it.title),
      );
      if (firstEpIdx >= 2) {
        final prePlayable = items.sublist(0, firstEpIdx).where(isPlayable).toList();
        final qualCount = prePlayable.where((it) => isQualityOrSourceLabel(it.title)).length;
        if (qualCount >= 2 && prePlayable.every((it) => !isExplicitEpisodeTitle(it.title))) {
          excludedTabs.addAll(prePlayable);
        }
      }
    }

    return items.where((it) {
      if (!isPlayable(it) || excludedTabs.contains(it) || isRefreshUiLazyUrl(it.url ?? '')) {
        return false;
      }
      if (!isExplicitEpisodeTitle(it.title) && tabNames.contains(stripDecorations(it.title))) {
        return false;
      }
      if (hasNumberedEpisodes && isQualityOrSourceLabel(it.title)) {
        return false;
      }
      return true;
    }).toList();
  }

  /// 按元素引用逐一比对两份条目列表是否完全同构（O(N) 指针比较，用于零误判 LRU 缓存键）
  static bool sameRuleItemRefs(List<RuleItem> a, List<RuleItem> b) {
    if (identical(a, b)) return true;
    final len = a.length;
    if (len != b.length) return false;
    for (int i = 0; i < len; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  /// 拦截交互型伪协议（input/select/confirm/toast/copy/share/rule）及头像控制栏，避免误当可播剧集
  static bool isNonMediaActionOrControl(RuleItem item, String title, String url) {
    if (item.colType == ArticleColType.avatar) return true;
    final lowerUrl = url.toLowerCase();
    if (lowerUrl.startsWith('input://') ||
        lowerUrl.startsWith('select://') ||
        lowerUrl.startsWith('confirm://') ||
        lowerUrl.startsWith('toast://') ||
        lowerUrl.startsWith('copy://') ||
        lowerUrl.startsWith('share://') ||
        lowerUrl.startsWith('rule://')) {
      return true;
    }
    return title.contains('单项下载') || title.contains('批量下载') || title.contains('长按设置');
  }
}
