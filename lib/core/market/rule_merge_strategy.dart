import '../../domain/models/rule.dart';
import '../sync/webdav_restore_helper.dart';

/// 规则非破坏性增量合流策略 (RuleMergeStrategy)
///
/// 遵循低耦合设计规范，专职负责海阔小程序规则在导入、订阅更新时的增量差分合并：
/// 1. 覆盖代码逻辑字段（findRule, searchFind, detailFindRule, sdetailFindRule, pages, version, author, ua 等）；
/// 2. 严格保留用户的个性化定制属性（本地自定义分组 group、标题 title、排序等）；
/// 3. 保全规则底层隔离的持久化状态（VariableDao 作用域变量完全不受影响）。
class RuleMergeStrategy {
  RuleMergeStrategy._();

  /// 对新导入规则与本地已存规则执行非破坏性增量合并
  static HikerRule merge({
    required HikerRule incoming,
    required HikerRule? existing,
  }) {
    if (existing == null) {
      return incoming;
    }

    // 保留用户设定的自定义分组（若已存规则具备非默认分组，优先沿用）
    final effectiveGroup = (existing.group != null &&
            existing.group!.trim().isNotEmpty &&
            existing.group != '默认')
        ? existing.group
        : (incoming.group ?? existing.group ?? '默认');

    // DeepApp 完整性防腐蚀守卫：禁止残缺/扁平化的 DeepApp 载荷覆盖本机已有的完整 DeepApp JSON
    final preserveExistingDeepApp = existing.isDeepApp &&
        WebDavRestoreHelper.isValidDeepAppSourceJson(existing.sourceJson) &&
        !WebDavRestoreHelper.isValidDeepAppSourceJson(incoming.sourceJson);
    final effectiveSourceJson = preserveExistingDeepApp
        ? existing.sourceJson
        : (incoming.isDeepApp || existing.isDeepApp
            ? (incoming.sourceJson ?? existing.sourceJson)
            : incoming.sourceJson);
    final effectivePages = preserveExistingDeepApp ? existing.pages : incoming.pages;

    // 仅更新代码与发布元数据，继承现有 ID 与本地偏好
    return incoming.copyWith(
      id: existing.id,
      title: existing.title.isNotEmpty ? existing.title : incoming.title,
      group: effectiveGroup,
      version: incoming.version.isNotEmpty ? incoming.version : existing.version,
      author: incoming.author.isNotEmpty ? incoming.author : existing.author,
      findRule: incoming.findRule,
      searchUrl: incoming.searchUrl,
      searchFind: incoming.searchFind,
      detailFindRule: incoming.detailFindRule,
      sdetailFindRule: incoming.sdetailFindRule,
      preRule: incoming.preRule,
      pages: effectivePages,
      url: incoming.url,
      colType: incoming.colType,
      ua: (incoming.ua != null && incoming.ua!.trim().isNotEmpty) ? incoming.ua : existing.ua,
      icon: (incoming.icon != null && incoming.icon!.trim().isNotEmpty) ? incoming.icon : existing.icon,
      sourceJson: effectiveSourceJson,
    );
  }

  /// 判断同 ID 覆盖前后，规则核心代码或展示元数据是否发生实质变更
  static bool hasDefinitionChanged(HikerRule prev, HikerRule next) =>
      prev.computeFingerprint() != next.computeFingerprint() ||
      prev.title != next.title ||
      prev.author != next.author ||
      prev.group != next.group ||
      prev.findRule != next.findRule ||
      prev.searchUrl != next.searchUrl ||
      prev.searchFind != next.searchFind ||
      prev.detailFindRule != next.detailFindRule ||
      prev.sdetailFindRule != next.sdetailFindRule ||
      prev.preRule != next.preRule ||
      prev.pages != next.pages ||
      prev.className != next.className ||
      prev.classUrl != next.classUrl ||
      prev.sourceJson != next.sourceJson;
}
