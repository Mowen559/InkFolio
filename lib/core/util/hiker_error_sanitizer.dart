/// 视界异常与敏感信息脱敏过滤器 (HikerErrorSanitizer)
///
/// 严格防御 CWE-209 (敏感信息泄露)，杜绝在 UI 错误弹窗、长文本卡片、
/// 调试日志中泄露任何硬编码解密密钥、解密后源码切片、堆栈追踪或私有鉴权 Token。
class HikerErrorSanitizer {
  HikerErrorSanitizer._();

  static final RegExp _base64Pattern = RegExp(r'[A-Za-z0-9+/]{28,}={0,2}');
  static final RegExp _hexKeyPattern = RegExp(r'\b[0-9a-fA-F]{16,64}\b');
  static final RegExp _sensitiveKeywords = RegExp(
    r'(?:evalPrivateJS|aesDecode|aesEncode|rsaDecrypt|rsaEncrypt|CryptoJS|getCryptoJS|PRIVATE_JS_KEY|getSecret|RuleKeyVaultService|CandidateKeys|wP5bvxoc3yv7FoBQ|hydownload\.pan\.wo\.cn)',
    caseSensitive: false,
  );
  static final RegExp _stackTracePattern = RegExp(
    r'(\bat\s+[^\n]+|\bline\s+\d+|\bcolumn\s+\d+|\b#\d+\s+0x[0-9a-fA-F]+|\.dart:\d+:\d+|\.js:\d+:\d+)',
    caseSensitive: false,
  );

  /// 脱敏并格式化错误信息为安全的用户展示文本
  static String sanitize(dynamic error, {String fallback = '网络连接超时或规则沙箱求值失败'}) {
    if (error == null) return fallback;
    final raw = error.toString().trim();
    if (raw.isEmpty) return fallback;

    // 1. 若错误信息中包含任何敏感解密函数名、密钥或解密特征，一律归一化为安全提示
    if (_sensitiveKeywords.hasMatch(raw) || raw.contains('evalPrivate')) {
      return '组件加载异常，请尝试切换线路或刷新';
    }

    // 2. 清洗 Base64 密文或哈希字符串
    var cleaned = raw.replaceAll(_base64Pattern, '***');

    // 3. 清洗长 Hex 密钥
    cleaned = cleaned.replaceAll(_hexKeyPattern, '***');

    // 4. 清除底层代码堆栈行
    cleaned = cleaned.replaceAll(_stackTracePattern, '').trim();

    // 5. 过滤掉大段代码切片 (若出现花括号/括号/分号密度过高，判定为泄露的代码)
    if (cleaned.contains('{') && cleaned.contains('}') && cleaned.length > 80) {
      return '数据解析失败，请检查规则有效性';
    }

    // 6. 统一格式化常见底层错误
    if (cleaned.contains('TimeoutException') || cleaned.contains('超时')) {
      return '数据获取超时，请检查网络连接';
    }
    if (cleaned.contains('SocketException') || cleaned.contains('Connection refused') || cleaned.contains('Failed host lookup')) {
      return '网络连接异常，无法访问目标站点';
    }
    if (cleaned.contains('FormatException') || cleaned.contains('Unexpected character')) {
      return '返回数据格式不兼容';
    }
    if (cleaned.contains('ReferenceError') || cleaned.contains('TypeError') || cleaned.contains('SyntaxError')) {
      return '规则脚本执行受限，请更新规则版本';
    }

    if (cleaned.length > 60) {
      cleaned = '${cleaned.substring(0, 60)}...';
    }
    return cleaned.isNotEmpty ? cleaned : fallback;
  }
}
