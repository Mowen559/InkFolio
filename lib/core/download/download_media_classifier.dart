import 'dart:async';
import 'dart:io';
import '../network/http_client.dart';
import '../player/hiker_media_action.dart';
import '../router/hiker_action_parser.dart';
import 'download_service.dart';

/// 离线下载与缓存媒体统一分类
enum DownloadMediaType {
  video('video', '视频'),
  music('music', '音乐'),
  audiobook('audiobook', '听书'),
  novel('novel', '小说'),
  image('image', '图片'),
  other('other', '其他');

  final String key;
  final String label;
  const DownloadMediaType(this.key, this.label);

  static DownloadMediaType fromKey(String? raw) {
    final lower = (raw ?? '').trim().toLowerCase();
    for (final v in values) {
      if (v.key == lower) return v;
    }
    return DownloadMediaType.video;
  }
}

/// 媒体类型自动识别、URL DSL 请求头解包与动态选集解析辅助器
class DownloadMediaClassifier {
  DownloadMediaClassifier._();

  static final RegExp _videoExtRe = RegExp(
    r'\.(?:m3u8|mp4|mkv|flv|ts|m4s|mov|avi|webm)(?:$|[?#])',
    caseSensitive: false,
  );
  static final RegExp _musicExtRe = RegExp(
    r'\.(?:mp3|flac|aac|wav|ogg|oga|opus|m4a|wma|ape)(?:$|[?#])',
    caseSensitive: false,
  );
  static final RegExp _audiobookExtRe = RegExp(
    r'\.(?:m4b|aa|aax)(?:$|[?#])',
    caseSensitive: false,
  );
  static final RegExp _novelExtRe = RegExp(
    r'\.(?:txt|epub|azw3|mobi|pdf)(?:$|[?#])',
    caseSensitive: false,
  );
  static final RegExp _imageExtRe = RegExp(
    r'\.(?:jpe?g|png|webp|gif|bmp|avif)(?:$|[?#])',
    caseSensitive: false,
  );

  /// 综合显式标签、规则分组、URL 及 MIME 推断离线任务品类
  static DownloadMediaType infer({
    String? explicitType,
    String? ruleType,
    String? ruleTitle,
    String url = '',
    String? contentType,
  }) {
    if (explicitType != null && explicitType.trim().isNotEmpty) {
      return DownloadMediaType.fromKey(explicitType);
    }

    final cleanUrl = unpackUrlAndHeaders(url).url.trim().toLowerCase();
    if (cleanUrl.startsWith('pics://')) return DownloadMediaType.image;
    if (cleanUrl.startsWith('read://')) return DownloadMediaType.novel;

    if (_audiobookExtRe.hasMatch(cleanUrl)) return DownloadMediaType.audiobook;
    if (_imageExtRe.hasMatch(cleanUrl)) return DownloadMediaType.image;
    if (_novelExtRe.hasMatch(cleanUrl)) return DownloadMediaType.novel;
    if (_musicExtRe.hasMatch(cleanUrl)) {
      return _isAudiobookHint(ruleType, ruleTitle)
          ? DownloadMediaType.audiobook
          : DownloadMediaType.music;
    }
    if (_videoExtRe.hasMatch(cleanUrl)) return DownloadMediaType.video;

    final mime = (contentType ?? '').toLowerCase();
    if (mime.contains('image/')) return DownloadMediaType.image;
    if (mime.contains('audio/')) {
      return _isAudiobookHint(ruleType, ruleTitle)
          ? DownloadMediaType.audiobook
          : DownloadMediaType.music;
    }
    if (mime.contains('text/plain') || mime.contains('epub')) {
      return DownloadMediaType.novel;
    }
    if (mime.contains('video/') || mime.contains('mpegurl')) {
      return DownloadMediaType.video;
    }

    if (_isAudiobookHint(ruleType, ruleTitle)) return DownloadMediaType.audiobook;
    final hint = '${ruleType ?? ''} ${ruleTitle ?? ''}'.toLowerCase();
    if (hint.contains('音乐') || hint.contains('music') || hint.contains('歌曲')) {
      return DownloadMediaType.music;
    }
    if (hint.contains('小说') || hint.contains('阅读') || hint.contains('文学') || hint.contains('novel')) {
      return DownloadMediaType.novel;
    }
    if (hint.contains('漫画') || hint.contains('图集') || hint.contains('图片') || hint.contains('壁纸')) {
      return DownloadMediaType.image;
    }
    return DownloadMediaType.video;
  }

  static bool _isAudiobookHint(String? ruleType, String? ruleTitle) {
    final hint = '${ruleType ?? ''} ${ruleTitle ?? ''}'.toLowerCase();
    return hint.contains('听书') || hint.contains('有声') || hint.contains('fm') || hint.contains('电台');
  }

  /// 拆解海阔 `;{Referer@...}` 请求头并返回纯净请求地址与标准 UA 补齐头部
  static ({String url, Map<String, String> headers}) unpackUrlAndHeaders(
    String rawUrl, {
    Map<String, String>? extraHeaders,
  }) {
    final extracted = HikerActionParser.extractUrlAndHeaders(
      rawUrl,
      initialHeaders: extraHeaders,
    );
    final merged = Map<String, String>.from(extracted.headers);
    if (!merged.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      merged['User-Agent'] = AppHttpClient.platformDefaultUa;
    }
    return (url: extracted.url, headers: merged);
  }

  /// 若入队地址仍为懒加载/规则动态脚本，先在下载前完成沙箱求值还原真实媒体地址
  static Future<({String url, Map<String, String> headers})> resolveDynamicUrl(
    String rawUrl, {
    required DownloadMediaType mediaType,
    String? ruleTitle,
    String? detailUrl,
    Map<String, String>? extraHeaders,
  }) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return (url: '', headers: extraHeaders ?? const {});

    final unpacked = unpackUrlAndHeaders(trimmed, extraHeaders: extraHeaders);
    final nav = HikerActionParser.parseNavigation(unpacked.url);
    final needScriptResolve = HikerActionParser.parseScriptAction(trimmed) != null ||
        nav.kind == HikerNavKind.browser ||
        (mediaType == DownloadMediaType.video && needsHikerVideoResolution(trimmed));

    if (!needScriptResolve) return unpacked;

    final cancel = Completer<void>();
    if (mediaType == DownloadMediaType.music || mediaType == DownloadMediaType.audiobook) {
      final resolved = await resolveHikerAudioSource(
        trimmed,
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        cancelled: cancel.future,
      );
      if (resolved != null && resolved.url.isNotEmpty) {
        return unpackUrlAndHeaders(resolved.url, extraHeaders: {...?extraHeaders, ...resolved.headers});
      }
      return unpacked;
    }

    final choices = await resolveHikerVideoSource(
      HikerPlaybackEntry(label: 'download', url: trimmed, headers: unpacked.headers),
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      position: 0,
      cancelled: cancel.future,
    );
    if (choices.isNotEmpty) {
      final first = choices.first;
      return (
        url: first.url,
        headers: {...unpacked.headers, ...first.headers},
      );
    }
    return unpacked;
  }

  /// 根据 URL、MIME 与品类推断合适的本地落盘扩展名
  static String pickExtension({
    required String url,
    required DownloadMediaType mediaType,
    String? contentType,
  }) {
    final cleanedForUrl = url.replaceFirst(RegExp(r'@(?:js|image)=[\s\S]*$'), '');
    final path = Uri.tryParse(cleanedForUrl)?.path.toLowerCase() ?? cleanedForUrl.toLowerCase();
    for (final ext in const [
      '.mp4', '.mkv', '.flv', '.ts', '.webm', '.mov',
      '.mp3', '.flac', '.m4a', '.m4b', '.aac', '.wav', '.ogg', '.opus',
      '.txt', '.epub', '.pdf',
      '.jpg', '.jpeg', '.png', '.webp', '.gif', '.avif',
    ]) {
      if (path.endsWith(ext)) return ext;
    }
    final mime = (contentType ?? '').toLowerCase();
    if (mime.contains('png')) return '.png';
    if (mime.contains('webp')) return '.webp';
    if (mime.contains('gif')) return '.gif';
    if (mime.contains('jpeg') || mime.contains('jpg')) return '.jpg';
    if (mime.contains('mpeg') || mime.contains('mp3')) return '.mp3';
    if (mime.contains('flac')) return '.flac';
    if (mime.contains('mp4')) return '.mp4';
    if (mime.contains('webm')) return '.webm';
    if (mime.contains('text/plain')) return '.txt';

    return switch (mediaType) {
      DownloadMediaType.video => '.mp4',
      DownloadMediaType.music || DownloadMediaType.audiobook => '.mp3',
      DownloadMediaType.novel => '.txt',
      DownloadMediaType.image => '.jpg',
      DownloadMediaType.other => '.bin',
    };
  }

  /// 优先命中本地已下载音频文件，未命中再回退海阔动态规则解析
  static Future<({String url, Map<String, String> headers, String? lyric})?> resolveAudioPreferOffline({
    required String rawUrl,
    required String? album,
    required String title,
    required String? ruleTitle,
    required dynamic rule,
    required String? detailUrl,
    required int position,
    required Map<String, dynamic>? pageParams,
    required Future<void> cancelled,
  }) async {
    final offline = await DownloadService.instance.findMatchingTask(seriesTitle: album, episodeTitle: title, url: rawUrl);
    final localPath = offline?['local_path']?.toString() ?? '';
    if (offline != null && offline['status'] == 'completed' && localPath.isNotEmpty && File(localPath).existsSync()) {
      return (url: Uri.file(localPath).toString(), headers: const <String, String>{}, lyric: null);
    }
    final src = await resolveHikerAudioSource(
      rawUrl,
      ruleTitle: ruleTitle,
      rule: rule,
      detailUrl: detailUrl,
      position: position,
      pageParams: pageParams,
      cancelled: cancelled,
    );
    return src == null ? null : (url: src.url, headers: src.headers, lyric: src.lyric);
  }
}
