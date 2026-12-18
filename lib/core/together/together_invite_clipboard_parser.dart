import 'together_party_codec.dart';

class TogetherInviteClipboardMatch {
  final String inviteCode;
  final bool isPersistent;

  const TogetherInviteClipboardMatch({
    required this.inviteCode,
    required this.isPersistent,
  });
}

class TogetherInviteClipboardParser {
  static final _persistentCode = RegExp(r'DCPARTY1\.[A-Za-z0-9_-]+');
  static final _shortCode = RegExp(r'[A-Za-z0-9]{6}');
  static final _strictBareShortCode =
      RegExp(r'^(?=.*[A-Z])(?=.*\d)[A-Z0-9]{6}$');
  static final _inviteContext = RegExp(
    r'一起听看|一起听|一起看|房间口令|邀请码|口令加房|加入码|SyncPlay',
    caseSensitive: false,
  );

  static TogetherInviteClipboardMatch? extract(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) {
      return null;
    }

    final persistent = _persistentCode
        .allMatches(text)
        .map((match) => match.group(0)!)
        .where((code) => parseDcPartyInvite(code) != null)
        .toSet();
    if (persistent.length == 1) {
      return TogetherInviteClipboardMatch(
        inviteCode: persistent.single,
        isPersistent: true,
      );
    }
    if (persistent.length > 1) {
      return null;
    }

    final matches = _shortCode.allMatches(text).where((match) {
      final start = match.start > 0 ? text[match.start - 1] : '';
      final end = match.end < text.length ? text[match.end] : '';
      return !_isAlphaNumeric(start) && !_isAlphaNumeric(end);
    }).toList();
    if (matches.length != 1) {
      return null;
    }

    final match = matches.single;
    final code = match.group(0)!;
    // 无上下文时仅放行“大写字母+数字混排”的 6 位口令，屏蔽验证码（123456）和英文单词（GitHub/Python）
    if (text == code && _strictBareShortCode.hasMatch(code)) {
      return TogetherInviteClipboardMatch(
          inviteCode: code, isPersistent: false);
    }
    final contextStart = (match.start - 24).clamp(0, text.length).toInt();
    final contextEnd = (match.end + 24).clamp(0, text.length).toInt();
    if (!_inviteContext.hasMatch(text.substring(contextStart, contextEnd))) {
      return null;
    }
    return TogetherInviteClipboardMatch(inviteCode: code, isPersistent: false);
  }

  static bool _isAlphaNumeric(String value) =>
      value.isNotEmpty && RegExp(r'[A-Za-z0-9]').hasMatch(value);
}
