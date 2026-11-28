import '../rule_command_splitter.dart';
import '../rule_repo_auto_registrar.dart';

/// 海阔规则口令特征嗅探、标题预览与分类徽章识别器
class RuleCommandClassifier {
  RuleCommandClassifier._();

  static bool isRuleRepoUrl(String rawInput) =>
      RuleRepoAutoRegistrar.looksLikeRepoIndexUrl(rawInput);

  /// 智能嗅探文本是否为可解析的海阔规则口令或云剪切板短口令
  static bool isRuleCommand(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty || text.length < 5) return false;
    if (text.startsWith('dcapp1:') ||
        text.startsWith('dcapp1j:') ||
        RegExp(r'^dccloud:\/\/[A-Za-z0-9]{6,32}', caseSensitive: false).hasMatch(text) ||
        RegExp(r'"engine"\s*:\s*"deep-dsl-v1"').hasMatch(text) ||
        RegExp(r'"kind"\s*:\s*"DeepApp"').hasMatch(text)) {
      return true;
    }

    if (RegExp(r'(?:https?:\/\/pasteme(?:\.tyrantg\.com|\.cn|\.net)?\/|云6[o0]+le\/)', caseSensitive: false).hasMatch(text) ||
        RegExp(r'(?:https?:\/\/(?:www\.)?cmd\.im\/|云5[o0]+le\/)', caseSensitive: false).hasMatch(text) ||
        RegExp(r'(?:https?:\/\/(?:www\.)?(?:netcut\.cn|textdb\.online)\/|(?:https?:\/\/)?云2[o0]+le\/|apidb\/)', caseSensitive: false).hasMatch(text) ||
        RegExp(r'云[0-9]+[o0]+le\/', caseSensitive: false).hasMatch(text)) {
      return true;
    }

    if (RegExp(r'[￥¥]\s*[a-zA-Z0-9_]+\s*[￥¥]').hasMatch(text) ||
        text.contains('海阔视界规则分享') ||
        (text.contains('海阔视界') && text.contains('小程序【')) ||
        text.contains('base64://@') ||
        text.startsWith('rule://')) {
      return true;
    }

    if (text.contains('@import=')) return true;

    if ((text.startsWith('{') && text.endsWith('}')) ||
        (text.startsWith('[') && text.endsWith(']'))) {
      if (text.contains('"title"') ||
          text.contains('"find_rule"') ||
          text.contains('"search_find"') ||
          text.contains('"searchFind"')) {
        return true;
      }
    }

    if ((text.startsWith('http://') || text.startsWith('https://')) &&
        (text.endsWith('.json') ||
            text.contains('/rule') ||
            text.contains('raw.githubusercontent.com') ||
            text.contains('jsdelivr.net'))) {
      return true;
    }

    return false;
  }

  /// 从单条或多条口令中提取小程序名称摘要（用于弹窗提示用户）
  static String extractRuleTitlePreview(String rawInput) {
    final units = RuleCommandSplitter.splitCommandUnits(rawInput);
    if (units.length > 1) {
      final first = extractSingleRuleTitlePreview(units.first);
      return '$first 等 ${units.length} 个口令';
    }
    return extractSingleRuleTitlePreview(units.isEmpty ? rawInput : units.first);
  }

  /// 提取所有识别出的子口令预览标题集合
  static List<String> extractBatchTitlePreviews(String rawInput) =>
      RuleCommandSplitter.extractPreviewTitles(rawInput, extractSingleRuleTitlePreview);

  /// 从单条口令中提取小程序名称
  static String extractSingleRuleTitlePreview(String rawInput) {
    final text = rawInput.trim();
    if (isRuleRepoUrl(text)) return RuleRepoAutoRegistrar.deriveRepoNameFromUrl(text);
    if (RegExp(r'^dccloud:\/\/([A-Za-z0-9]{6,32})', caseSensitive: false).hasMatch(text)) {
      final m = RegExp(r'^dccloud:\/\/([A-Za-z0-9]{6,32})', caseSensitive: false).firstMatch(text)!;
      return '墨海云空间 ${m.group(1)!.toUpperCase()}';
    }
    if (text.startsWith('dcapp1:') || text.contains('"deep-dsl-v1"')) return '新一代微应用';
    if (text.isEmpty) return '海阔小程序';

    final mSub = RegExp(r'小程序[：:]\s*([^\r\n]+)').firstMatch(text);
    if (mSub != null) {
      final t = mSub.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    final mBracket = RegExp(r'小程序【([^】]+)】').firstMatch(text);
    if (mBracket != null) {
      final t = mBracket.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    final mB64 = RegExp(r'base64:\/\/@([^@]+)@').firstMatch(text);
    if (mB64 != null) {
      final t = mB64.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    final mJsonTitle = RegExp(r'"title"\s*:\s*"([^"]+)"').firstMatch(text);
    if (mJsonTitle != null) {
      final t = mJsonTitle.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    if (text.contains('云6oooole') || text.contains('云60000le')) return '云剪切板 6 小程序';
    if (text.contains('云5oooole') || text.contains('云50000le')) return '云剪切板 5 小程序';
    if (text.contains('云2oooole') || text.contains('云20000le')) return '云剪切板 2 小程序';

    return '海阔小程序规则';
  }

  /// 获取口令分类徽章文案
  static String getRuleKindBadge(String rawInput) {
    final units = RuleCommandSplitter.splitCommandUnits(rawInput);
    if (units.length > 1) return '批量口令 (${units.length}条)';
    final text = rawInput.trim();
    if (RegExp(r'^dccloud:\/\/', caseSensitive: false).hasMatch(text)) return '墨海云空间分享';
    if (text.startsWith('dcapp1:') || text.contains('"deep-dsl-v1"')) return '新一代微应用';
    if (text.contains('云6oooole') || text.contains('云60000le') || text.contains('pasteme')) return '云剪切板 6';
    if (text.contains('云5oooole') || text.contains('云50000le') || text.contains('cmd.im')) return '云剪切板 5';
    if (text.contains('云2oooole') || text.contains('云20000le') || text.contains('netcut') || text.contains('textdb')) return '云剪切板 2';
    if (RegExp(r'云[0-9]+[o0]+le').hasMatch(text)) return '云口令';
    if (RegExp(r'[￥¥]\s*home_rule_v2\s*[￥¥]').hasMatch(text)) return '标准小程序 V2';
    if (RegExp(r'[￥¥]\s*home_rule\s*[￥¥]').hasMatch(text)) return '标准小程序';
    if (text.contains('base64://')) return 'Base64 离线口令';
    if (text.contains('@import=')) return '扩展接口口令';
    if (isRuleRepoUrl(text)) return '规则仓库';
    if (text.startsWith('http://') || text.startsWith('https://')) return '网络直链';
    if (text.startsWith('{') || text.startsWith('[')) return 'JSON 规则';
    return '海阔口令';
  }
}
