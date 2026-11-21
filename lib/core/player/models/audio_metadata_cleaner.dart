/// 音频元数据与标题智能深度清洗器 (AudioMetadataCleaner)
/// 专为净化海阔规则中夹杂的 HTML 标签、引导词与非标引号打造
class AudioMetadataCleaner {
  static final RegExp _htmlRegex = RegExp(r'<[^>]*>', caseSensitive: false);
  static final RegExp _quotesRegex = RegExp(r'^["“”‘’\s]+|["“”‘’\s]+$');
  static final RegExp _leadActionRegex = RegExp(
    r'^[▶▷►\s]*(?:点击播放|立即播放|点我播放|播放|试听)[\s\-_:：]*|[▶▷►\s]*(?:点击播放|立即播放|点我播放|播放|试听)[\s\-_:：]*$',
    caseSensitive: false,
  );
  static final RegExp _extRegex = RegExp(
    r'\.(?:mp3|flac|wav|m4a|ogg|aac|webm|ape|wma|opus)$',
    caseSensitive: false,
  );

  /// 深度净化歌曲标题
  static String cleanTitle(String? rawTitle, {String? fallbackTitle}) {
    if (rawTitle == null || rawTitle.isEmpty) {
      return (fallbackTitle?.trim().isNotEmpty ?? false) ? fallbackTitle!.trim() : '未知音频';
    }

    String title = rawTitle;
    // 1. 去除 HTML 标签与常用转义符
    title = title
        .replaceAll(_htmlRegex, '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"');

    // 2. 剥离多重连续引号 (例如 """" 或 "")
    title = title.replaceAll(RegExp(r'["“”]{2,}'), '').replaceAll(_quotesRegex, '').trim();

    // 3. 剥离引导性点击动作提示
    title = title.replaceAll(_leadActionRegex, '').trim();

    // 4. 剥离文件扩展名
    title = title.replaceAll(_extRegex, '').trim();

    // 5. 若清洗后为空，使用备用标题兜底
    if (title.isEmpty) {
      final fallbackClean = fallbackTitle != null
          ? cleanTitle(fallbackTitle)
          : '';
      return fallbackClean.isNotEmpty ? fallbackClean : '未知音频';
    }

    return title;
  }

  /// 深度净化歌手/副标题
  static String cleanArtist(String? rawArtist, {String? fallbackArtist}) {
    if (rawArtist == null || rawArtist.isEmpty) {
      return (fallbackArtist?.trim().isNotEmpty ?? false) ? fallbackArtist!.trim() : '未知歌手';
    }

    String artist = rawArtist
        .replaceAll(_htmlRegex, '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll(RegExp(r'["“”]{2,}'), '')
        .replaceAll(_quotesRegex, '')
        .replaceAll(_leadActionRegex, '')
        .trim();

    if (artist.isEmpty) {
      return (fallbackArtist?.trim().isNotEmpty ?? false) ? fallbackArtist!.trim() : '未知歌手';
    }
    return artist;
  }
}
