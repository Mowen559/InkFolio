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

    // 5. 表单字段序号、测试、解析、体检、网址、发布页、备用域名等表单控件
    if (RegExp(r'[①②③④⑤⑥⑦⑧⑨⑩]').hasMatch(title) ||
        RegExp(r'[①②③④⑤⑥⑦⑧⑨⑩]').hasMatch(desc) ||
        title.contains('测试') ||
        title.contains('体检') ||
        title.contains('解析') ||
        desc.contains('发布页') ||
        desc.contains('备用域名') ||
        desc.contains('站点地址') ||
        desc.contains('搜索网址') ||
        desc.contains('搜索体检')) {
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

    // 1. 标题直接包含搜索关键词或图标（排除体检、测试等复合工具表单标题）
    if (title == '搜索' ||
        title == '搜' ||
        title == '🔍' ||
        title == '🔎' ||
        (title.contains('搜索') && !title.contains('体检') && !title.contains('测试')) ||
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

  /// 判断去除 HTML 标签与海阔装饰引号后是否还有可见文本。
  /// 规则常生成 `““””<font color=...><big></big></font>` 这类仅含样式标签的空标题/空描述。
  static String _visiblePlainText(String raw) {
    return raw
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'[“”‘’"\u200B\uFEFF\s]'), '');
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

    // 核心守卫：若页面包含多个 input 控件（多字段表单/工具），绝不可隐藏任何表单输入框！
    final isMultiInputForm = items.where((e) => e.colType == ArticleColType.input).length > 1;

    return items.where((it) {
      if (hideRuleSearch && isSearchContext && !isMultiInputForm && isExplicitSearchInput(it)) {
        return false;
      }

      final titlePlain = _visiblePlainText(it.title);
      final descPlain = it.desc == null ? '' : _visiblePlainText(it.desc!);
      final hasTitle = titlePlain.isNotEmpty && titlePlain != 'null';
      final hasDesc = descPlain.isNotEmpty;
      final hasImg = it.img != null &&
          it.img!.trim().isNotEmpty &&
          !it.img!.startsWith('hiker://images/null');
      final isLayout = it.colType == ArticleColType.line ||
          it.colType == ArticleColType.lineBlank ||
          it.colType == ArticleColType.blankBlock;
      final isInput = it.colType == ArticleColType.input;
      final isWebview = it.colType == ArticleColType.x5WebviewSingle;
      final hasNativeView = it.extra['nativeView'] is Map;
      final hasNativeCarousel = it.extra['nativeCarousel'] is Map;

      if (isLayout || isInput || isWebview || hasNativeView || hasNativeCarousel) return true;
      return hasTitle || hasDesc || hasImg;
    }).toList();
  }
}
