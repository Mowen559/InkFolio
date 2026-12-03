import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import 'import/rule_token_scanner.dart';
import 'rule_cloud_paste_resolver.dart';

/// JSON 拆包结果（区分主程序规则、独立子页面对象与嵌套字符串口令）
class ParsedJsonBatch {
  final List<HikerRule> rules;
  final List<Map<String, dynamic>> pageRules;
  final List<String> nestedCommands;

  const ParsedJsonBatch({
    this.rules = const [],
    this.pageRules = const [],
    this.nestedCommands = const [],
  });

  bool get isEmpty => rules.isEmpty && pageRules.isEmpty && nestedCommands.isEmpty;
  bool get isNotEmpty => !isEmpty;
}

/// 多口令批量拆分与多格式 JSON 提取器
///
/// 彻底解决单次粘贴多条云口令、多条 ￥home_rule_v2￥ 口令、并排 JSON 对象
/// 以及混合主程序与子口令时被 firstMatch 截断丢失的问题。
class RuleCommandSplitter {
  RuleCommandSplitter._();

  static final RegExp _knownHikerTagReg = RegExp(
    r'^(?:home_rule(?:_v2|_url)?|my_home(?:_theme|_element)?|sharepaste|rule(?:_v2)?)$',
    caseSensitive: false,
  );
  static final RegExp _importCmdReg = RegExp(
    r'@import=[ \t]*(?:(?:\.|\*|#)?js:|hiker:\/\/|\$\.)',
    caseSensitive: false,
  );
  static final RegExp _base64TokenReg = RegExp(
    r'(?:base64:\/\/|rule:\/\/)(?:@[^@\r\n]{1,128}@)?[a-zA-Z0-9+/=_\-]{6}',
    caseSensitive: false,
  );

  /// 校验文本中是否包含真实的 Hiker `@import=` 子接口指令（排除代码字符串或注释）
  static bool hasImportCommandPattern(String text) {
    if (!text.contains('@import=') && !text.contains('@IMPORT=')) {
      final lowerIdx = text.toLowerCase().indexOf('@import=');
      if (lowerIdx == -1) return false;
    }
    final m = _importCmdReg.firstMatch(text);
    if (m == null) return false;
    final prefix = text.substring(0, m.start);
    if (prefix.trim().isEmpty) return false;
    final trimmedLeft = text.trimLeft();
    if (trimmedLeft.startsWith('//') ||
        trimmedLeft.startsWith('/*') ||
        trimmedLeft.startsWith('* ')) {
      return false;
    }
    if (prefix.endsWith('"') || prefix.endsWith("'")) return false;
    final lineStart = prefix.lastIndexOf('\n') + 1;
    final sameLinePrefix = prefix.substring(lineStart);
    if (RegExp(r'''(?:^|[\s=(,:])["'][^"']*$''').hasMatch(sameLinePrefix) &&
        !sameLinePrefix.contains('￥') &&
        !sameLinePrefix.contains('云口令') &&
        !sameLinePrefix.contains('海阔视界')) {
      return false;
    }
    return true;
  }

  /// 校验文本中是否包含合法的海阔 `￥tag￥` 分享口令标记（排除货币金额与跨行误匹配）
  static bool hasValidTokenTag(String text) {
    final tagMatches = RuleTokenScanner.findTagMatches(text);
    if (tagMatches.isEmpty) return false;
    final hasAlphaReg = RegExp(r'[a-zA-Z]');
    for (final m in tagMatches) {
      if (_knownHikerTagReg.hasMatch(m.tag)) {
        final tailEnd = (m.end + 32 < text.length) ? m.end + 32 : text.length;
        final afterSnippet = text.substring(m.end, tailEnd).trim();
        if (afterSnippet.length >= 3 ||
            text.contains('海阔视界') ||
            text.contains('小程序') ||
            text.contains('base64://')) {
          return true;
        }
        continue;
      }
      final hasHikerContext = text.contains('云口令') ||
          text.contains('海阔') ||
          text.contains('小程序') ||
          text.contains('云剪贴板') ||
          hasImportCommandPattern(text);
      if (hasHikerContext && m.tag.length >= 12 && hasAlphaReg.hasMatch(m.tag)) {
        return true;
      }
    }
    return false;
  }

  static bool _mightContainCloudShort(String text) {
    if (text.length <= 4096) return true;
    return text.contains('云6') ||
        text.contains('云5') ||
        text.contains('云2') ||
        text.contains('pasteme') ||
        text.contains('cmd.im') ||
        text.contains('netcut') ||
        text.contains('textdb') ||
        text.contains('apidb/');
  }

  /// 将一段可能包含多条规则/子口令的混合文本，精准切分为独立口令单元
  static List<String> splitCommandUnits(String rawInput) {
    var text = rawInput.trim();
    if (text.startsWith('\uFEFF')) text = text.substring(1).trim();
    if (text.isEmpty) return const [];

    // 1. 若整体已是完整合法 JSON，直接作为单单元交由 JSON 解析器全量展开
    if (_looksLikeSingleJson(text) && tryParseJsonPayload(text) != null) {
      return [text];
    }

    // 2. 尝试平衡括号提取多个并排顶层 JSON 对象/数组（如 {...}\n{...}）
    final balancedJsons = extractBalancedJsonBlocks(text);
    if (balancedJsons.length > 1) {
      final validJsons = balancedJsons.where((b) => tryParseJsonPayload(b) != null).toList();
      if (validJsons.length > 1) return validJsons;
    }

    // 3. 若文本包含按行分隔的多条混合口令（例如主程序 + @import= 子口令 / 多条云口令 / 多条 ￥ 口令）
    final multiTokenUnits = _splitMultiTokenBlocks(text);
    if (multiTokenUnits.length > 1) {
      return multiTokenUnits;
    }

    // 4. 若同一段落中含多个 ￥tag￥ 口令（无换行或紧凑拼接）
    if (hasValidTokenTag(text)) {
      final tagMatches = RuleTokenScanner.findTagMatches(text);
      if (tagMatches.length > 1) {
        return _sliceByMatchStarts(text, tagMatches.map((m) => m.start).toList());
      }
    }

    // 5. 若非 @import= 钩子且包含多个云剪贴板短链（例如一口气粘贴 5 个 云6oooole/...）
    if (!hasImportCommandPattern(text)) {
      if (_mightContainCloudShort(text)) {
        final cloudMatches = RuleCloudPasteResolver.anyCloudShortReg.allMatches(text).toList();
        if (cloudMatches.length > 1) {
          return cloudMatches.map((m) => m.group(0)!.trim()).toSet().toList();
        }
      }
      final b64Tokens = RuleTokenScanner.extractAllBase64Tokens(text);
      if (b64Tokens.length > 1) {
        return b64Tokens.toSet().toList();
      }
    }

    return [text];
  }

  static List<String> extractPreviewTitles(
    String rawInput,
    String Function(String unit) singleTitleExtractor,
  ) {
    final units = splitCommandUnits(rawInput);
    return [for (final u in units) singleTitleExtractor(u)];
  }

  static bool _unitHasPayload(String u) =>
      hasImportCommandPattern(u) ||
      hasValidTokenTag(u) ||
      RuleCloudPasteResolver.anyCloudShortReg.hasMatch(u) ||
      _base64TokenReg.hasMatch(u) ||
      tryParseJsonPayload(u) != null;

  static bool _isHeaderLine(String line) =>
      line.startsWith('海阔视界') ||
      line.startsWith('小程序：') ||
      line.startsWith('小程序:') ||
      line.startsWith('云口令：') ||
      line.startsWith('云口令:');

  static bool _hasPayloadLine(String line) =>
      hasImportCommandPattern(line) ||
      hasValidTokenTag(line) ||
      RuleCloudPasteResolver.anyCloudShortReg.hasMatch(line) ||
      _base64TokenReg.hasMatch(line);

  /// 按语义段落/行拆分混合多条口令（兼容「标题在前+口令在后」与「云口令在前+小程序说明在后」两种配对格式）
  static List<String> _splitMultiTokenBlocks(String text) {
    final lines = text.split(RegExp(r'\r?\n'));
    if (lines.length <= 1) return [text];

    final units = <String>[];
    final buffer = StringBuffer();
    bool bufferHasPayload = false;
    bool bufferHasHeader = false;

    void flush() {
      final block = buffer.toString().trim();
      if (block.isNotEmpty) units.add(block);
      buffer.clear();
      bufferHasPayload = false;
      bufferHasHeader = false;
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) {
        if (bufferHasPayload) {
          if (!bufferHasHeader) {
            // 若空行后紧跟纯说明标题（如 云口令\n\n小程序：名称），保留缓冲区待标题贴合后再收口
            String? nextNonEmpty;
            for (var j = i + 1; j < lines.length; j++) {
              final candidate = lines[j].trim();
              if (candidate.isNotEmpty) {
                nextNonEmpty = candidate;
                break;
              }
            }
            if (nextNonEmpty != null && _isHeaderLine(nextNonEmpty) && !_hasPayloadLine(nextNonEmpty)) {
              continue;
            }
          }
          flush();
        }
        continue;
      }

      final lineIsHeader = _isHeaderLine(line);
      final lineHasPayload = _hasPayloadLine(line);

      // 载荷在前 + 说明标题在后（如 云6oooole/...\n小程序：名称）：将标题贴合到当前口令单元后立刻收口
      if (bufferHasPayload && !bufferHasHeader && lineIsHeader && !lineHasPayload) {
        if (buffer.isNotEmpty) buffer.writeln();
        buffer.write(line);
        flush();
        continue;
      }

      if (bufferHasPayload && (lineIsHeader || lineHasPayload)) {
        flush();
      }

      if (buffer.isEmpty && lineIsHeader && !lineHasPayload) {
        bufferHasHeader = true;
      }
      if (buffer.isNotEmpty) buffer.writeln();
      buffer.write(line);
      if (lineHasPayload) bufferHasPayload = true;
    }
    flush();

    final payloadUnits = units.where(_unitHasPayload).toList();
    return payloadUnits.length > 1 ? payloadUnits : [text];
  }

  static List<String> _sliceByMatchStarts(String text, List<int> starts) {
    final result = <String>[];
    for (int i = 0; i < starts.length; i++) {
      final start = i == 0 ? 0 : starts[i];
      final end = (i + 1 < starts.length) ? starts[i + 1] : text.length;
      final seg = text.substring(start, end).trim();
      if (seg.isNotEmpty) result.add(seg);
    }
    return result;
  }

  static bool _looksLikeSingleJson(String s) =>
      (s.startsWith('{') && s.endsWith('}')) || (s.startsWith('[') && s.endsWith(']'));

  /// 使用平衡括号状态机提取文本中所有顶层完整 JSON 块（忽略字符串字面量内的括号）
  static List<String> extractBalancedJsonBlocks(String text) {
    final blocks = <String>[];
    int depth = 0;
    int startIdx = -1;
    String openChar = '';
    bool inString = false;
    bool escaped = false;

    for (int i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }

      if (ch == '"') {
        inString = true;
        continue;
      }

      if (depth == 0) {
        if (ch == '{' || ch == '[') {
          openChar = ch;
          startIdx = i;
          depth = 1;
        }
      } else {
        if (ch == openChar) {
          depth++;
        } else if ((openChar == '{' && ch == '}') || (openChar == '[' && ch == ']')) {
          depth--;
          if (depth == 0 && startIdx >= 0) {
            blocks.add(text.substring(startIdx, i + 1));
            startIdx = -1;
          }
        }
      }
    }
    return blocks;
  }

  /// 尝试将 JSON 字符串完整拆包为主规则、子页面规则与嵌套口令字符串
  static ParsedJsonBatch? tryParseJsonPayload(String jsonStr) {
    try {
      final dynamic decoded = jsonDecode(jsonStr);
      final rules = <HikerRule>[];
      final pageRules = <Map<String, dynamic>>[];
      final nestedCommands = <String>[];

      void collect(dynamic node) {
        if (node is List) {
          for (final item in node) {
            collect(item);
          }
          return;
        }
        if (node is String) {
          final trimmed = node.trim();
          if (_looksLikeNestedCommandString(trimmed)) {
            nestedCommands.add(trimmed);
          }
          return;
        }
        if (node is Map) {
          final map = Map<String, dynamic>.from(node);

          // 0. 新一代 DeepPage DSL v1 原生规则包识别（kind == "DeepApp"）
          if (map['kind'] == 'DeepApp' && map['app'] is Map) {
            final appMeta = Map<String, dynamic>.from(map['app'] as Map);
            final appId = appMeta['id']?.toString().trim() ?? 'deep_app';
            rules.add(HikerRule(
              id: 'deepapp_$appId',
              title: appMeta['name']?.toString().trim() ?? appId,
              author: appMeta['author']?.toString() ?? map['author']?.toString() ?? '',
              version: '${appMeta['version'] ?? 1}',
              url: 'deepapp://$appId',
              type: 'deep_app',
              group: '原生微应用',
              sourceJson: jsonEncode(map),
            ));
            return;
          }

          // 1. 包装容器展开（支持 rules / data / list / items / home_rule_list / articles / content）
          for (final key in const ['rules', 'data', 'list', 'items', 'home_rule_list', 'articles', 'content']) {
            if (map[key] is List) {
              collect(map[key]);
              return;
            }
          }
          if (map['rule'] is Map) {
            collect(map['rule']);
            return;
          }

          // 2. 判定是否为独立子页面对象（有 path + rule，但无主程序 url/find_rule）
          if (_isStandalonePageObject(map)) {
            pageRules.add(map);
            return;
          }

          // 3. 判定为主小程序规则
          if (isHomeRuleJsonMap(map)) {
            try {
              rules.add(HikerRule.fromJson(map));
            } catch (e) {
              debugPrint('[RuleCommandSplitter] 单条规则反序列化跳过: $e');
            }
          }
        }
      }

      collect(decoded);
      final batch = ParsedJsonBatch(
        rules: rules,
        pageRules: pageRules,
        nestedCommands: nestedCommands,
      );
      return batch.isNotEmpty ? batch : null;
    } catch (_) {
      return null;
    }
  }

  static bool _looksLikeNestedCommandString(String s) {
    if (s.length < 6) return false;
    return s.startsWith('dcapp1:') ||
        s.startsWith('dcapp1j:') ||
        s.startsWith('rule://') ||
        s.startsWith('base64://') ||
        s.startsWith('http://') ||
        s.startsWith('https://') ||
        hasValidTokenTag(s) ||
        hasImportCommandPattern(s) ||
        RuleCloudPasteResolver.anyCloudShortReg.hasMatch(s);
  }

  static bool _isStandalonePageObject(Map<String, dynamic> map) {
    final hasPagePath = (map['path']?.toString().trim().isNotEmpty ?? false);
    final hasPageRule = (map['rule']?.toString().trim().isNotEmpty ?? false);
    final hasHomeFields = map.containsKey('find_rule') ||
        map.containsKey('findRule') ||
        map.containsKey('search_find') ||
        map.containsKey('searchFind') ||
        map.containsKey('class_url') ||
        map.containsKey('classUrl');
    return hasPagePath && hasPageRule && !hasHomeFields;
  }

  /// 校验 JSON 对象是否具备海阔小程序或 DeepApp 规则特征（排除普通业务 JSON 误判）
  static bool isHomeRuleJsonMap(Map<String, dynamic> map) {
    if (map['kind'] == 'DeepApp' && map['app'] is Map) return true;
    if (map.containsKey('ruleUrl') &&
        !map.containsKey('find_rule') &&
        !map.containsKey('findRule')) {
      return false;
    }
    const hikerKeys = [
      'find_rule',
      'findRule',
      'findrule',
      'home_rule',
      'homeRule',
      'search_find',
      'searchFind',
      'searchfind',
      'searchRule',
      'search_rule',
      'detail_find_rule',
      'detailFindRule',
      'detail_find',
      'detailFind',
      'detail_rule',
      'sdetail_find_rule',
      'sdetailFindRule',
      'sdetail_find',
      'search_detail_find',
      'preRule',
      'prerule',
      'pre_rule',
      'class_url',
      'classUrl',
      'col_type',
      'colType',
      'last_chapter_rule',
      'group_lpcolumn',
    ];
    if (hikerKeys.any(map.containsKey)) return true;
    if (map['pages'] is List && (map['pages'] as List).isNotEmpty) return true;
    if (map['pages'] is String && (map['pages'] as String).trim().isNotEmpty) {
      return true;
    }
    final hasTitle = (map['title']?.toString().trim().isNotEmpty ?? false) ||
        (map['rule_name']?.toString().trim().isNotEmpty ?? false);
    final urlStr = map['url']?.toString().trim() ?? '';
    return hasTitle && urlStr.startsWith('hiker://');
  }
}
