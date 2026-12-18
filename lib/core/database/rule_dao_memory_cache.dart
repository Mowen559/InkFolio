import '../../domain/models/rule.dart';

/// 规则表跨查询进程级 Epoch 内存快照缓存（与 dbInstanceEpoch / ruleCacheEpoch 联动自动失效）
class RuleDaoMemoryCache {
  RuleDaoMemoryCache._();

  static int _dbEpoch = -1;
  static int _ruleEpoch = -1;
  static List<HikerRule>? _allRules;
  static List<HikerRule>? _allMetadata;
  static List<HikerRule>? _projectionMetadata;
  static final Map<String, HikerRule> _byId = {};

  static void _sync(int dbEpoch, int ruleEpoch) {
    if (_dbEpoch != dbEpoch || _ruleEpoch != ruleEpoch) {
      _allRules = null;
      _allMetadata = null;
      _projectionMetadata = null;
      _byId.clear();
      _dbEpoch = dbEpoch;
      _ruleEpoch = ruleEpoch;
    }
  }

  static void clear() {
    _allRules = null;
    _allMetadata = null;
    _projectionMetadata = null;
    _byId.clear();
    _dbEpoch = -1;
    _ruleEpoch = -1;
  }

  static List<HikerRule>? getAllRules(int dbEpoch, int ruleEpoch) {
    _sync(dbEpoch, ruleEpoch);
    return _allRules;
  }

  static void putAllRules(int dbEpoch, int ruleEpoch, List<HikerRule> rules) {
    _sync(dbEpoch, ruleEpoch);
    _allRules = List<HikerRule>.unmodifiable(rules);
    for (final r in rules) {
      if (r.id.isNotEmpty) _byId[r.id] = r;
    }
  }

  static List<HikerRule>? getAllMetadata(int dbEpoch, int ruleEpoch) {
    _sync(dbEpoch, ruleEpoch);
    return _allMetadata;
  }

  static void putAllMetadata(int dbEpoch, int ruleEpoch, List<HikerRule> list) {
    _sync(dbEpoch, ruleEpoch);
    _allMetadata = List<HikerRule>.unmodifiable(list);
  }

  static List<HikerRule>? getProjectionMetadata(int dbEpoch, int ruleEpoch) {
    _sync(dbEpoch, ruleEpoch);
    return _projectionMetadata;
  }

  static void putProjectionMetadata(
      int dbEpoch, int ruleEpoch, List<HikerRule> list) {
    _sync(dbEpoch, ruleEpoch);
    _projectionMetadata = List<HikerRule>.unmodifiable(list);
  }

  static HikerRule? getById(int dbEpoch, int ruleEpoch, String id) {
    _sync(dbEpoch, ruleEpoch);
    return _byId[id];
  }

  static void putById(int dbEpoch, int ruleEpoch, HikerRule rule) {
    _sync(dbEpoch, ruleEpoch);
    if (rule.id.isNotEmpty) _byId[rule.id] = rule;
  }

  static final RegExp _dupHsRe = RegExp(
    r'return\s+out;\s*\}\s*for\s*\(\s*var\s+i\s*=\s*0;\s*i\s*<\s*marks\.length[\s\S]*?return\s+out;\s*\}',
  );

  static String cleanDuplicateHsCode(String raw) =>
      raw.replaceFirstMapped(_dupHsRe, (_) => 'return out;\n}');

  static bool shouldRegisterMetaTemplate(HikerRule r) =>
      r.pages != null &&
      r.pages!.isNotEmpty &&
      (r.title.contains('模板') ||
          r.title.contains('聚阅') ||
          r.group == '元模板' ||
          r.type == 'tool');
}
