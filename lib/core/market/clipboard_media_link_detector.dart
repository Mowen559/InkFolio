import '../toolkits/netdisk_account_store.dart';
import '../toolkits/netdisk_share_resolver.dart';
import 'import/rule_command_classifier.dart';

enum ClipboardMediaLinkKind { magnet, netdisk }

class ClipboardMediaLinkMatch {
  final ClipboardMediaLinkKind kind;
  final String url;
  final String rawText;
  final String passcode;
  final String providerId;
  final String providerTitle;

  const ClipboardMediaLinkMatch({
    required this.kind,
    required this.url,
    required this.rawText,
    this.passcode = '',
    required this.providerId,
    required this.providerTitle,
  });
}

/// 剪贴板与手动导入框的裸磁力链 / 网盘分享链接识别器
class ClipboardMediaLinkDetector {
  ClipboardMediaLinkDetector._();

  static final RegExp _magnetReg = RegExp(
    r'(magnet:\?[^\s<>"\x27，。；！？、】）]*xt=urn:[A-Za-z0-9:]+[^\s<>"\x27，。；！？、】）]*|thunder:\/\/[A-Za-z0-9+/=_-]{8,}|ed2k:\/\/\|file\|[^\s<>"\x27]+)',
    caseSensitive: false,
  );

  static final RegExp _httpUrlReg = RegExp(
    r'https?:\/\/[^\s\u4e00-\u9fa5\u3000-\u303F\uFF00-\uFFEF<>"\x27`]+',
    caseSensitive: false,
  );

  static final RegExp _passcodeReg = RegExp(
    r'(?:提取码|访问码|密码|pwd)\s*[:：=]?\s*([A-Za-z0-9]{4,8})',
    caseSensitive: false,
  );

  static final RegExp _hashPasscodeReg = RegExp(r'#([A-Za-z0-9]{4,8})$');

  static ClipboardMediaLinkMatch? detect(String rawInput) {
    final text = rawInput.trim();
    if (text.length < 8 || text.length > 2500) return null;
    if (RuleCommandClassifier.isDevLogOrStackText(text)) return null;
    if (RuleCommandClassifier.isRuleCommand(text)) return null;

    final magnetHit = _magnetReg.firstMatch(text);
    if (magnetHit != null) {
      final uri = _stripTrailingPunct(magnetHit.group(0) ?? '');
      if (uri.isNotEmpty) {
        return ClipboardMediaLinkMatch(
          kind: ClipboardMediaLinkKind.magnet,
          url: uri,
          rawText: text,
          providerId: 'magnet',
          providerTitle: '磁力 / 种子云播',
        );
      }
    }

    for (final m in _httpUrlReg.allMatches(text)) {
      final candidate = _stripTrailingPunct(m.group(0) ?? '');
      if (candidate.isEmpty) continue;
      final provider = NetdiskShareResolver.detectProvider(candidate);
      if (provider == null) continue;
      final parsed = Uri.tryParse(candidate);
      if (parsed == null) continue;
      final hasSharePath = parsed.path.trim().length > 1 || parsed.query.trim().isNotEmpty;
      if (!hasSharePath) continue;

      final queryPwd = parsed.queryParameters['pwd'] ?? parsed.queryParameters['passcode'] ?? '';
      final textPwd = _passcodeReg.firstMatch(text)?.group(1) ?? '';
      final hashPwd = _hashPasscodeReg.firstMatch(candidate)?.group(1) ?? '';
      final passcode = queryPwd.trim().isNotEmpty
          ? queryPwd.trim()
          : (textPwd.trim().isNotEmpty ? textPwd.trim() : hashPwd.trim());
      final metaTitle = NetdiskAccountStore.metaOf(provider).title;

      return ClipboardMediaLinkMatch(
        kind: ClipboardMediaLinkKind.netdisk,
        url: candidate,
        rawText: text,
        passcode: passcode,
        providerId: provider,
        providerTitle: metaTitle,
      );
    }
    return null;
  }

  static String _stripTrailingPunct(String raw) =>
      raw.replaceFirst(RegExp(r'[.,;:!?)】）\]"\x27，。；：！？、“”’》]+$'), '').trim();
}
