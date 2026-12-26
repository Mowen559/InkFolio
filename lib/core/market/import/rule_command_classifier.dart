import 'dart:convert';
import '../../../domain/dsl/deep_page_models.dart';
import '../../toolkits/source_pool_share_codec.dart';
import '../rule_cloud_paste_resolver.dart';
import '../rule_command_splitter.dart';
import '../rule_repo_auto_registrar.dart';

/// 海阔规则口令特征嗅探、标题预览与分类徽章识别器
class RuleCommandClassifier {
  RuleCommandClassifier._();

  static final RegExp _devLogTagReg = RegExp(
    r'\[(?:LocalGateway|Sidecar|HK Trace|HK UI|HK Log|HK Engine|HK Sandbox|RuleClipboardDetector|HikerIsolate|Fast Refresh|BrowserView)[^\]]*\]',
    caseSensitive: false,
  );
  static final RegExp _consoleNoiseReg = RegExp(
    r'(?:CONSOLE:\d+|node_modules|webpack-internal|_next\/static|\[\d+:\d+\/\d+\.\d+:INFO:CONSOLE)',
    caseSensitive: false,
  );
  static final RegExp _timestampPrefixReg = RegExp(
    r'^(\[?[0-9a-f]{8}-[0-9a-f]{4}-|\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}|\d{2}:\d{2}:\d{2}\.\d{3})',
    caseSensitive: false,
  );
  static final RegExp _jsStackTraceReg = RegExp(
    r'(?:\bat (?:Object|async|Function|processTicksAndRejections|Module\._compile)\b|^\s*at\s+[\w\W]+:\d+:\d+)',
    multiLine: true,
  );
  static final RegExp _dartStackTraceReg = RegExp(
    r'^#\d+\s+\S+\s+\((?:package|dart|file):',
    multiLine: true,
  );
  static final RegExp _errorPrefixReg = RegExp(
    r'(?:SyntaxError|TypeError|ReferenceError|RangeError|FormatException|StateError):\s',
  );
  static final RegExp _shellCommandReg = RegExp(
    r'^(?:npm run|pnpm |node --|flutter (?:test|run|build|analyze)|dart (?:test|analyze)|git (?:checkout|merge|commit|push|status|diff|grep))\b',
    multiLine: true,
  );
  static final RegExp _nonRuleJsonFileReg = RegExp(
    r'\/(?:package|package-lock|tsconfig|manifest|composer|settings|launch|launchsettings|firebase|vercel|deno|angular|eslint|prettierrc|renovate)\.json(?:$|\?)',
    caseSensitive: false,
  );

  static bool isRuleRepoUrl(String rawInput) =>
      RuleRepoAutoRegistrar.looksLikeRepoIndexUrl(rawInput);

  /// 识别开发控制台日志、异常堆栈与命令行文本（绝不触发规则口令弹窗）
  static bool isDevLogOrStackText(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty) return false;
    if (_devLogTagReg.hasMatch(text) ||
        _consoleNoiseReg.hasMatch(text) ||
        _timestampPrefixReg.hasMatch(text) ||
        _jsStackTraceReg.hasMatch(text) ||
        _dartStackTraceReg.hasMatch(text) ||
        _errorPrefixReg.hasMatch(text) ||
        _shellCommandReg.hasMatch(text)) {
      return true;
    }
    return false;
  }

  /// 智能嗅探文本是否为可解析的海阔规则口令或云剪切板短口令
  static bool isRuleCommand(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty || text.length < 5) return false;
    if (isDevLogOrStackText(text)) return false;

    if (RegExp(r'^dcapp1j?:[A-Za-z0-9+/_=-]{8,}').hasMatch(text) ||
        RegExp(r'^dccloud:\/\/[A-Za-z0-9]{6,32}(?:@[^\s\r\n]+)?$', caseSensitive: false).hasMatch(text)) {
      return true;
    }

    if (SourcePoolShareCodec.looksLikeSourceShareText(text)) {
      return true;
    }

    if (RuleCloudPasteResolver.anyCloudShortReg.hasMatch(text) ||
        RegExp(r'云[0-9]+[o0]+le\/[a-zA-Z0-9_\-\/@]{2,}', caseSensitive: false).hasMatch(text)) {
      return true;
    }

    if (RuleCommandSplitter.hasValidTokenTag(text) ||
        RegExp(r'base64:\/\/@[^@\r\n]+@[A-Za-z0-9+/=_\-]{4,}', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^rule:\/\/[A-Za-z0-9+/=_\-]{8,}', caseSensitive: false).hasMatch(text)) {
      return true;
    }

    if (RuleCommandSplitter.hasImportCommandPattern(text)) return true;

    if (_looksLikeJsonRuleBlock(text)) return true;

    if (_looksLikeRuleHttpUrl(text)) return true;

    return false;
  }

  static bool _looksLikeJsonRuleBlock(String text) {
    final isJsonLike = (text.startsWith('{') && text.endsWith('}')) ||
        (text.startsWith('[') && text.endsWith(']'));
    if (!isJsonLike) return false;
    const hints = [
      '"find_rule"',
      '"findRule"',
      '"findrule"',
      '"search_find"',
      '"searchFind"',
      '"col_type"',
      '"colType"',
      '"detail_find"',
      '"detailFind"',
      '"preRule"',
      '"pre_rule"',
      '"class_url"',
      '"classUrl"',
      '"last_chapter_rule"',
      '"home_rule_list"',
      '"DeepApp"',
      '"deep-dsl-v1"',
      '"pages"',
      '"rules"',
    ];
    if (!hints.any(text.contains)) return false;
    if (text.length > 200000) return true;
    if (RuleCommandSplitter.tryParseJsonPayload(text) != null) return true;
    final blocks = RuleCommandSplitter.extractBalancedJsonBlocks(text);
    return blocks.any((b) => RuleCommandSplitter.tryParseJsonPayload(b) != null);
  }

  static bool _looksLikeRuleHttpUrl(String text) {
    if ((!text.startsWith('http://') && !text.startsWith('https://')) ||
        RegExp(r'\s').hasMatch(text)) {
      return false;
    }
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return false;
    if (isRuleRepoUrl(text)) return true;
    final path = uri.path.toLowerCase();
    if (path.endsWith('.hiker') || path.endsWith('.hkzip')) return true;
    if (path.endsWith('.json') && !_nonRuleJsonFileReg.hasMatch(path)) {
      return path.contains('rule') ||
          path.contains('hiker') ||
          path.contains('market') ||
          path.contains('repo') ||
          path.contains('catalog') ||
          uri.query.contains('id=');
    }
    return false;
  }

  /// 对无需网络/运行时请求的纯本地口令做解码预校验，拦截伪装或损坏载荷防止误弹窗
  static bool canLocallyResolveClipboardCommand(String rawInput) {
    final text = rawInput.trim();
    if (!isRuleCommand(text)) return false;
    if (SourcePoolShareCodec.looksLikeSourceShareText(text)) return true;
    final units = RuleCommandSplitter.splitCommandUnits(text);
    if (units.isEmpty) return false;
    for (final unit in units) {
      if (_needsRemoteOrRuntimeResolution(unit)) return true;
      if (_canDecodeSingleLocalUnit(unit)) return true;
    }
    return false;
  }

  static bool _needsRemoteOrRuntimeResolution(String unit) {
    final u = unit.trim();
    return RuleCloudPasteResolver.anyCloudShortReg.hasMatch(u) ||
        RegExp(r'云[0-9]+[o0]+le\/', caseSensitive: false).hasMatch(u) ||
        RegExp(r'^dccloud:\/\/', caseSensitive: false).hasMatch(u) ||
        RuleCommandSplitter.hasImportCommandPattern(u) ||
        _looksLikeRuleHttpUrl(u) ||
        RegExp(r'[￥¥][ \t]*home_rule_url[ \t]*[￥¥]', caseSensitive: false).hasMatch(u);
  }

  static bool _canDecodeSingleLocalUnit(String unit) {
    final u = unit.trim();
    if (u.startsWith('dcapp1:') || u.startsWith('dcapp1j:')) {
      try {
        final decoded = DeepAppPackage.decodeShareCommandMap(u);
        return decoded['kind'] == 'DeepApp';
      } catch (_) {
        return false;
      }
    }
    if (u.length > 200000 && _looksLikeJsonRuleBlock(u)) return true;
    if (RuleCommandSplitter.tryParseJsonPayload(u) != null) return true;

    final tagMatch = RegExp(
      r'[￥¥][ \t]*([a-zA-Z0-9_+/=]+)[ \t]*[￥¥][ \t]*([\s\S]+)',
    ).firstMatch(u);
    if (tagMatch != null) {
      final afterTag = tagMatch.group(2)!.trim();
      if (RuleCommandSplitter.tryParseJsonPayload(afterTag) != null) return true;
    }

    final b64Match = RegExp(
      r'(?:base64:\/\/|rule:\/\/)(?:@[^@\r\n]+@)?([a-zA-Z0-9+/=_\-]+)',
      caseSensitive: false,
    ).firstMatch(u);
    if (b64Match != null) {
      final decoded = RuleCloudPasteResolver.safeDecodeBase64(b64Match.group(1)!);
      if (decoded == null || decoded.trim().isEmpty) return false;
      final trimmed = decoded.trim();
      if (trimmed.contains('home_rule_url') && trimmed.contains('http')) return true;
      if (RuleCommandSplitter.tryParseJsonPayload(trimmed) != null) return true;
      try {
        final json = jsonDecode(trimmed);
        return json is Map && (json.containsKey('title') || json.containsKey('find_rule'));
      } catch (_) {
        return _canDecodeSingleLocalUnit(trimmed);
      }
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
    if (text.isEmpty) return '扩展规则';

    final mSourcePool = RegExp(r'源集合[：:]\s*([^\r\n]+)').firstMatch(text);
    if (mSourcePool != null) {
      final t = mSourcePool.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

    final mSourceBracket = RegExp(r'墨海源分享【([^】]+)】').firstMatch(text);
    if (mSourceBracket != null) {
      final t = mSourceBracket.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }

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

    return '扩展规则';
  }

  /// 获取口令分类徽章文案
  static String getRuleKindBadge(String rawInput) {
    final units = RuleCommandSplitter.splitCommandUnits(rawInput);
    if (units.length > 1) return '批量口令 (${units.length}条)';
    final text = rawInput.trim();
    if (SourcePoolShareCodec.looksLikeSourceShareText(text) ||
        RegExp(r'源集合[：:]').hasMatch(text)) {
      return '源集合';
    }
    if (RegExp(r'^dccloud:\/\/', caseSensitive: false).hasMatch(text)) return '墨海云空间分享';
    if (text.startsWith('dcapp1:') || text.contains('"deep-dsl-v1"')) return '新一代微应用';
    if (text.contains('云6oooole') || text.contains('云60000le') || text.contains('pasteme')) return '云剪切板 6';
    if (text.contains('云5oooole') || text.contains('云50000le') || text.contains('cmd.im')) return '云剪切板 5';
    if (text.contains('云2oooole') || text.contains('云20000le') || text.contains('netcut') || text.contains('textdb')) return '云剪切板 2';
    if (RegExp(r'云[0-9]+[o0]+le').hasMatch(text)) return '云口令';
    if (RegExp(r'[￥¥]\s*home_rule_v2\s*[￥¥]').hasMatch(text)) return '标准小程序 V2';
    if (RegExp(r'[￥¥]\s*home_rule\s*[￥¥]').hasMatch(text)) return '标准小程序';
    if (text.startsWith('{') || text.startsWith('[')) return 'JSON 规则';
    if (text.contains('base64://')) return 'Base64 离线口令';
    if (RuleCommandSplitter.hasImportCommandPattern(text)) return '扩展接口口令';
    if (isRuleRepoUrl(text)) return '规则仓库';
    if (text.startsWith('http://') || text.startsWith('https://')) return '网络直链';
    return '扩展口令';
  }
}
