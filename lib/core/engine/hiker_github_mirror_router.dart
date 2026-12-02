import 'dart:async';

/// GitHub 原始代码镜像路径路由与快速熔断器
class HikerGithubMirrorRouter {
  HikerGithubMirrorRouter._();

  static String? _preferredPrefix;
  static final Map<String, int> _failedMirrorHosts = {};

  static bool isGithubUrl(String url) =>
      url.contains('raw.githubusercontent.com') ||
      url.contains('github.com') ||
      url.contains('gist.githubusercontent.com');

  static bool isMirrorHtmlError(String body) {
    final t = body.trimLeft();
    return t.startsWith('<!DOCTYPE') ||
        t.startsWith('<html') ||
        (t.startsWith('<!--') && t.contains('<html'));
  }

  static List<String> buildCandidateUrls(String cleanUrl) {
    var raw = cleanUrl;
    String? customPrefix;
    final nested = RegExp(
      r'^(https?://[^/]+/)(https?://(?:raw\.)?github(?:usercontent)?\.com/.*)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (nested != null) {
      customPrefix = nested.group(1)!;
      raw = nested.group(2)!;
    }

    if (!isGithubUrl(raw)) return [cleanUrl];

    final now = DateTime.now().millisecondsSinceEpoch;
    _failedMirrorHosts.removeWhere((_, exp) => exp <= now);

    final ordered = <String>[];
    void addCandidate(String url) {
      final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
      if (host.isNotEmpty && _failedMirrorHosts.containsKey(host)) return;
      if (!ordered.contains(url)) ordered.add(url);
    }

    if (_preferredPrefix != null) addCandidate('${_preferredPrefix!}$raw');
    if (customPrefix != null) addCandidate('$customPrefix$raw');
    addCandidate('https://gh-proxy.com/$raw');
    addCandidate('https://ghproxy.net/$raw');
    if (raw.contains('raw.githubusercontent.com/')) {
      final subPath = raw.substring(raw.indexOf('raw.githubusercontent.com/') + 26);
      addCandidate('https://raw.gitmirror.com/$subPath');
    }
    addCandidate(raw);
    return ordered.isNotEmpty ? ordered : [raw];
  }

  static void rememberWinner(String candidate) {
    final idx = candidate.indexOf('https://raw.githubusercontent.com/');
    final idx2 = candidate.indexOf('https://github.com/');
    final splitAt = idx > 0 ? idx : (idx2 > 0 ? idx2 : -1);
    if (splitAt > 0) {
      _preferredPrefix = candidate.substring(0, splitAt);
    } else if (candidate.startsWith('https://raw.githubusercontent.com/')) {
      _preferredPrefix = '';
    }
  }

  static void markFailed(String candidate) {
    final host = Uri.tryParse(candidate)?.host.toLowerCase() ?? '';
    if (host.isEmpty ||
        host == 'raw.githubusercontent.com' ||
        host == 'github.com' ||
        host == 'gist.githubusercontent.com') {
      return;
    }
    _failedGithubSet(host);
  }

  static void _failedGithubSet(String host) {
    _failedMirrorHosts[host] = DateTime.now().millisecondsSinceEpoch + 120000;
  }

  static Future<String?> raceGet({
    required List<String> candidates,
    required Future<String?> Function(String url) send,
  }) async {
    final firstPref = _preferredPrefix;
    if (firstPref != null && candidates.first.startsWith(firstPref)) {
      final fast = await send(candidates.first);
      if (fast != null && !isMirrorHtmlError(fast)) return fast;
      markFailed(candidates.first);
    }

    final completer = Completer<String?>();
    int remaining = candidates.length;
    for (final cand in candidates) {
      send(cand).then((res) {
        if (res != null && !isMirrorHtmlError(res)) {
          rememberWinner(cand);
          if (!completer.isCompleted) completer.complete(res);
        } else {
          markFailed(cand);
        }
      }).catchError((_) {
        markFailed(cand);
      }).whenComplete(() {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) completer.complete(null);
      });
    }
    return completer.future;
  }
}
