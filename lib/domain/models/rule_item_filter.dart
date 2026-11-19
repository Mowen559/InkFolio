import 'col_type.dart';
import 'rule_item.dart';

/// 动态视图卡片条目过滤器与安全准入守卫
class RuleItemFilter {
  RuleItemFilter._();

  /// 判断是否为业务表单/配置/验证码等【不可隐藏】的非搜索输入框
  static bool isFormOrConfigInput(RuleItem it) {
    if (it.colType != ArticleColType.input) return false;
    final title = it.title.trim().toLowerCase();
    final desc = (it.desc ?? '').trim().toLowerCase();

    // 1. 验证码、人机过盾
    if (title.contains('验证码') ||
        title.contains('过盾') ||
        title.contains('captcha') ||
        desc.contains('验证码') ||
        desc.contains('过盾') ||
        desc.contains('captcha')) {
      return true;
    }

    // 2. 账号、密码、Token、密钥凭据
    if (title.contains('token') ||
        title.contains('密钥') ||
        title.contains('密码') ||
        title.contains('账号') ||
        desc.contains('token') ||
        desc.contains('密钥') ||
        desc.contains('密码') ||
        desc.contains('账号') ||
        desc.contains('cookie')) {
      return true;
    }

    // 3. 端口、IP、网络地址配置
    if (title.contains('端口') ||
        title.contains('host') ||
        title.contains('配置') ||
        desc.contains('端口') ||
        desc.contains('ip地址') ||
        desc.contains('服务器')) {
      return true;
    }

    // 4. 自定义屏蔽词、过滤词管理表单
    if (title.contains('屏蔽') || desc.contains('屏蔽词')) {
      return true;
    }

    return false;
  }

  /// 判断是否为明确的搜索输入框
  static bool isExplicitSearchInput(RuleItem it) {
    if (it.colType != ArticleColType.input) return false;
    if (isFormOrConfigInput(it)) return false;

    final title = it.title.trim().toLowerCase();
    final desc = (it.desc ?? '').trim().toLowerCase();
    final url = (it.url ?? '').trim().toLowerCase();
    final extraId = (it.extra['id'] ?? '').toString().toLowerCase();

    // 1. 标题直接包含搜索关键词或图标
    if (title.isEmpty ||
        title == '搜索' ||
        title == '搜' ||
        title == '🔍' ||
        title == '🔎' ||
        title.contains('搜索') ||
        title.contains('搜片') ||
        title.contains('搜索框')) {
      return true;
    }

    // 2. 描述提示明确是搜索或关键词/链接输入
    if (desc.contains('搜索') ||
        desc.contains('搜片') ||
        desc.contains('关键词') ||
        desc.contains('片名') ||
        desc.contains('关键字') ||
        (desc.contains('请输入') &&
            (desc.contains('链接') || desc.contains('名称') || desc.contains('剧名')))) {
      return true;
    }

    // 3. extra / url 中具备搜索特征（例如云盘君 id: ss, url: putMyVar('s', input)）
    if (url.contains('hiker://search') ||
        url.contains('searchterms') ||
        url.contains('putmyvar("s"') ||
        url.contains("putmyvar('s'") ||
        url.contains('clearmyvar("s"') ||
        url.contains("clearmyvar('s'") ||
        extraId.endsWith('ss') ||
        extraId.contains('search')) {
      return true;
    }

    return false;
  }

  /// 过滤展示列表
  static List<RuleItem> filterDisplayItems({
    required List<RuleItem> items,
    required bool isRootHome,
    required bool hideRuleSearch,
    String? entry,
    String? path,
  }) {
    // 搜索语境判定：主页根节点、显式搜索栈帧或搜索/sou路径子页面均处于受控搜索语境
    final isSearchContext = isRootHome ||
        entry == 'home' ||
        entry == 'search' ||
        (path != null && (path == 'sou' || path.contains('search') || path.contains('sou')));

    return items.where((it) {
      if (hideRuleSearch && isSearchContext && isExplicitSearchInput(it)) {
        return false;
      }

      final hasTitle = it.title.trim().isNotEmpty && it.title.trim() != 'null';
      final hasDesc = it.desc != null && it.desc!.trim().isNotEmpty;
      final hasImg = it.img != null &&
          it.img!.trim().isNotEmpty &&
          !it.img!.startsWith('hiker://images/null');
      final isLayout = it.colType == ArticleColType.line ||
          it.colType == ArticleColType.lineBlank ||
          it.colType == ArticleColType.blankBlock;
      final isInput = it.colType == ArticleColType.input;
      final isWebview = it.colType == ArticleColType.x5WebviewSingle;

      if (isLayout || isInput || isWebview) return true;
      return hasTitle || hasDesc || hasImg;
    }).toList();
  }
}
