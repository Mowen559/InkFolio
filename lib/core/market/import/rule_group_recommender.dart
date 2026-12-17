import '../../../domain/models/rule.dart';
import 'rule_text_resolver.dart';

/// 小程序分组智能推荐结果
class RuleGroupRecommendation {
  final String recommendedGroup;
  final String reason;
  final bool isConfident;
  final List<String> candidateGroups;

  const RuleGroupRecommendation({
    required this.recommendedGroup,
    required this.reason,
    required this.isConfident,
    required this.candidateGroups,
  });
}

/// 小程序多维特征算法分组推荐引擎
class RuleGroupRecommender {
  RuleGroupRecommender._();

  static const List<String> builtinCategories = [
    '影视',
    '音乐',
    '小说',
    '漫画',
    '听书',
    '模板',
    '工具',
  ];

  static const Set<String> _genericGroups = {
    '',
    '默认',
    '未分组',
    '未分类',
    '全部',
    '综合',
    '其他',
    '小程序',
    'null',
  };

  static bool isGenericGroup(String? group) =>
      group == null || _genericGroups.contains(group.trim().toLowerCase()) || _genericGroups.contains(group.trim());

  /// 构建标准置顶 + 自定义排序 + 默认兜底的可选分组序列
  static List<String> buildOrderedGroups(
    Iterable<String> availableGroups, {
    String? extraGroup,
  }) {
    final pool = <String>{
      ...builtinCategories,
      ...availableGroups.map((g) => g.trim()).where((g) => g.isNotEmpty && g != '全部'),
    };
    if (extraGroup != null && !isGenericGroup(extraGroup)) {
      pool.add(extraGroup.trim());
    }
    pool.remove('默认');

    final ordered = <String>[];
    for (final std in builtinCategories) {
      if (pool.remove(std)) ordered.add(std);
    }
    final custom = pool.toList()..sort();
    ordered.addAll(custom);
    ordered.add('默认');
    return ordered;
  }

  /// 基于单条完整 HikerRule 执行多特征加权分组推荐
  static RuleGroupRecommendation recommendForRule(
    HikerRule rule, {
    List<String> availableGroups = const [],
    List<HikerRule> existingRules = const [],
  }) {
    final existingMatch = existingRules.cast<HikerRule?>().firstWhere(
          (r) => r != null && r.title.trim() == rule.title.trim(),
          orElse: () => null,
        );
    if (existingMatch != null && !isGenericGroup(existingMatch.group)) {
      final grp = existingMatch.group!.trim();
      return RuleGroupRecommendation(
        recommendedGroup: grp,
        reason: '沿用已安装同名分组',
        isConfident: true,
        candidateGroups: buildOrderedGroups(availableGroups, extraGroup: grp),
      );
    }

    if (!isGenericGroup(rule.group)) {
      final rawGrp = rule.group!.trim();
      final mapped = availableGroups.contains(rawGrp) ? rawGrp : _normalizeExplicitGroup(rawGrp);
      return RuleGroupRecommendation(
        recommendedGroup: mapped,
        reason: mapped == rawGrp ? '规则自带分组' : '规则分组语义映射',
        isConfident: true,
        candidateGroups: buildOrderedGroups(availableGroups, extraGroup: mapped),
      );
    }

    final (bestGroup, bestScore, bestReason) = _scoreFeatures(rule, existingRules);
    final candidates = buildOrderedGroups(availableGroups, extraGroup: bestGroup);
    if (bestScore > 0) {
      return RuleGroupRecommendation(
        recommendedGroup: bestGroup,
        reason: bestReason,
        isConfident: true,
        candidateGroups: candidates,
      );
    }
    return RuleGroupRecommendation(
      recommendedGroup: '默认',
      reason: '未命中明确分类特征',
      isConfident: false,
      candidateGroups: candidates,
    );
  }

  /// 基于剪贴板或输入框文本进行零网络即时预览推荐
  static RuleGroupRecommendation recommendFromPreview({
    required String title,
    String rawText = '',
    List<String> availableGroups = const [],
    List<HikerRule> existingRules = const [],
  }) {
    final offlineRules = tryExtractOfflineRules(rawText);
    if (offlineRules.isNotEmpty) {
      return recommendForBatch(
        offlineRules,
        availableGroups: availableGroups,
        existingRules: existingRules,
      );
    }
    final cleanTitle = (title == '扩展规则' || title == '海阔小程序规则' || title == '海阔小程序' || title.startsWith('云剪切板'))
        ? ''
        : title;
    final synthetic = HikerRule(
      id: '_preview',
      title: cleanTitle,
      url: 'hiker://empty',
      findRule: rawText.length <= 4000 ? rawText : rawText.substring(0, 4000),
    );
    return recommendForRule(
      synthetic,
      availableGroups: availableGroups,
      existingRules: existingRules,
    );
  }

  /// 针对单条或合集规则生成汇总推荐
  static RuleGroupRecommendation recommendForBatch(
    List<HikerRule> rules, {
    List<String> availableGroups = const [],
    List<HikerRule> existingRules = const [],
  }) {
    if (rules.isEmpty) {
      return RuleGroupRecommendation(
        recommendedGroup: '默认',
        reason: '待解析规则内容',
        isConfident: false,
        candidateGroups: buildOrderedGroups(availableGroups),
      );
    }
    if (rules.length == 1) {
      return recommendForRule(rules.first, availableGroups: availableGroups, existingRules: existingRules);
    }
    final counts = <String, int>{};
    for (final r in rules) {
      final rec = recommendForRule(r, availableGroups: availableGroups, existingRules: existingRules);
      if (rec.isConfident) {
        counts[rec.recommendedGroup] = (counts[rec.recommendedGroup] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) {
      return RuleGroupRecommendation(
        recommendedGroup: '默认',
        reason: '合集共 ${rules.length} 条规则',
        isConfident: false,
        candidateGroups: buildOrderedGroups(availableGroups),
      );
    }
    final top = counts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return RuleGroupRecommendation(
      recommendedGroup: top.key,
      reason: '合集中 ${top.value}/${rules.length} 条匹配「${top.key}」',
      isConfident: true,
      candidateGroups: buildOrderedGroups(availableGroups, extraGroup: top.key),
    );
  }

  /// 计算入库时最终写入的分组名称
  static String resolveEffectiveGroupForImport(
    HikerRule incoming, {
    HikerRule? existing,
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
    List<String> availableGroups = const [],
    List<HikerRule> existingRules = const [],
  }) {
    if (targetGroup != null && targetGroup.trim().isNotEmpty) {
      return targetGroup.trim();
    }
    if (existing != null && !isGenericGroup(existing.group)) {
      return existing.group!.trim();
    }
    if (!isGenericGroup(incoming.group)) {
      return incoming.group!.trim();
    }
    if (useAutoGroupRecommendation) {
      return recommendForRule(
        incoming,
        availableGroups: availableGroups,
        existingRules: existingRules,
      ).recommendedGroup;
    }
    return '默认';
  }

  /// 零网络同步提取离线口令（JSON / ￥home_rule￥ / base64://）中的规则
  static List<HikerRule> tryExtractOfflineRules(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return const [];
    final direct = RuleTextResolver.tryParseJsonToRules(trimmed);
    if (direct != null && direct.isNotEmpty) return direct;

    final b64Match = RegExp(
      r'(?:base64:\/\/|rule:\/\/)(?:@[^@]+@)?([a-zA-Z0-9+/=_\-\r\n\s]+)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (b64Match != null) {
      final clean = b64Match.group(1)!.replaceAll(RegExp(r'[^a-zA-Z0-9+/=_\-]'), '');
      final decoded = RuleTextResolver.safeDecodeBase64(clean);
      if (decoded != null && decoded.isNotEmpty) {
        final rules = RuleTextResolver.tryParseJsonToRules(decoded.trim());
        if (rules != null && rules.isNotEmpty) return rules;
      }
    }
    return const [];
  }

  static String _normalizeExplicitGroup(String raw) {
    final lower = raw.toLowerCase();
    if (RegExp(r'^(?:视频|电影|电视剧|影院|短剧|点播|video|movie)$').hasMatch(lower)) return '影视';
    if (RegExp(r'^(?:歌曲|无损|music)$').hasMatch(lower)) return '音乐';
    if (RegExp(r'^(?:阅读|文学|图书|书源|read|novel|book)$').hasMatch(lower)) return '小说';
    if (RegExp(r'^(?:看漫|图集|comic|manga|cartoon)$').hasMatch(lower)) return '漫画';
    if (RegExp(r'^(?:有声|电台|广播|音频|audio|fm)$').hasMatch(lower)) return '听书';
    if (RegExp(r'^(?:框架|template)$').hasMatch(lower)) return '模板';
    if (RegExp(r'^(?:助手|开发|实用工具|tool)$').hasMatch(lower)) return '工具';
    return raw;
  }

  static (String group, int score, String reason) _scoreFeatures(
    HikerRule rule,
    List<HikerRule> existingRules,
  ) {
    final scores = <String, int>{};
    final reasons = <String, String>{};
    void add(String grp, int pts, String why) {
      scores[grp] = (scores[grp] ?? 0) + pts;
      reasons.putIfAbsent(grp, () => why);
    }

    final title = rule.title.toLowerCase();
    final type = (rule.type ?? '').trim().toLowerCase();
    final cls = (rule.className ?? '').toLowerCase();
    final code = '${rule.findRule ?? ''}\n${rule.detailFindRule ?? ''}\n${rule.searchFind ?? ''}'.toLowerCase();

    if (RegExp(r'模板|template|组件库|公共库').hasMatch(title) || type == 'template') {
      add('模板', 8, '识别为规则模板组件');
    }
    if (RegExp(r'生成器|规则生成|开发|调试|嗅探|抓包|加密|解密|工具|助手|网盘|云盘|夸克|阿里|百度盘|天翼|蓝奏|仓库|订阅|体检|实验室|编辑器|直链|浏览器|云口令|剪贴板|剪切板')
            .hasMatch(title) ||
        RegExp(r'^(?:tool|pan|cloud|util)$').hasMatch(type)) {
      add('工具', 7, '识别为开发/实用工具');
    }
    if (rule.url == 'hiker://empty' &&
        (rule.searchUrl ?? '').trim().isEmpty &&
        RegExp(r'home_rule_v2|articlelistrule|writefile\(').hasMatch(code)) {
      add('工具', 4, '检测到本地工具脚本特征');
    }
    if (RegExp(r'漫画|看漫|韩漫|日漫|国漫|禁漫|拷贝|包子漫|comic|manga').hasMatch(title) ||
        RegExp(r'^(?:comic|manga|cartoon|picture)$').hasMatch(type)) {
      add('漫画', 7, '识别为漫画图集源');
    }
    if (code.contains('pics://')) add('漫画', 5, '检测到漫画图集协议');

    if (RegExp(r'小说|阅读|书源|书架|文学|笔趣|起点|晋江|纵横|七猫|番茄小说|看书|追书|轻小说|novel').hasMatch(title) ||
        RegExp(r'^(?:novel|book|read|text)$').hasMatch(type)) {
      add('小说', 7, '识别为小说阅读源');
    }
    if (code.contains('novel://') || code.contains('read://')) add('小说', 5, '检测到小说阅读协议');

    if (RegExp(r'音乐|歌曲|歌词|无损|酷狗|网易云|酷我|咪咕|qq音乐|汽水|spotify|歌单|flac').hasMatch(title) ||
        RegExp(r'^(?:music|song)$').hasMatch(type)) {
      add('音乐', 7, '识别为音乐音频源');
    }
    if (RegExp(r'\.flac|lyric|\.lrc').hasMatch(code)) add('音乐', 4, '检测到音乐歌词特征');

    if (RegExp(r'听书|有声|评书|相声|电台|广播|播客|podcast|喜马拉雅|蜻蜓|懒人听书|猫耳|心理fm|\bfm\b').hasMatch(title) ||
        RegExp(r'^(?:audio|audiobook|radio|fm)$').hasMatch(type)) {
      add('听书', 7, '识别为有声听书源');
    }
    if (RegExp(r'影视|影院|电影|视频|追剧|短剧|美剧|韩剧|日剧|泰剧|动漫|番剧|弹幕|蓝光|4k|vod|直播|电视|全看|毒舌|枫叶|瓜子')
            .hasMatch(title) ||
        RegExp(r'^(?:video|movie|vod|live|tv|short_drama|short-drama|drama|duanju)$').hasMatch(type)) {
      add('影视', 6, '识别为视频影视源');
    }
    if (RegExp(r'电影|电视剧|连续剧|综艺|动漫|短剧|纪录片').hasMatch(cls)) add('影视', 4, '检测到影视分类维度');
    if (RegExp(r'\.m3u8|video://|danmu').hasMatch(code)) add('影视', 3, '检测到流媒体播放特征');

    final author = rule.author.trim();
    if (author.isNotEmpty && author != '社区开源' && author != '匿名') {
      for (final r in existingRules) {
        final g = (r.group ?? '').trim();
        if (!isGenericGroup(g) && !builtinCategories.contains(g) && r.author.trim() == author) {
          add(g, 5, '匹配同作者自定义分组');
          break;
        }
      }
    }

    if (scores.isEmpty) return ('默认', 0, '');
    final best = scores.entries.reduce((a, b) => a.value >= b.value ? a : b);
    return (best.key, best.value, reasons[best.key] ?? '智能语义推荐');
  }
}
