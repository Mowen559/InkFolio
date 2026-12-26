/// 轻量媒体 URL 类型判断：区分图片条目与视频/网页条目。
///
/// 规则常把图片地址写成 url@image=.js:(...) 形式（海阔解密后缀），
/// 只看后缀名会被误当成 JS 或网页；这里先剥离 @ 之后的指令段再比对扩展名。
final RegExp _imageExtPattern = RegExp(
  r'\.(?:jpe?g|png|gif|webp|bmp|avif|heic)(?:\?|#|$)',
  caseSensitive: false,
);

bool isImageUrl(String? rawUrl) {
  final url = (rawUrl ?? '').trim();
  if (url.isEmpty) return false;
  if (url.startsWith('data:image/')) return true;
  if (url.contains('@image=')) return true;
  final base = url.split('@').first.split('#').first.split('?').first;
  if (!(base.startsWith('http://') ||
      base.startsWith('https://') ||
      base.startsWith('hiker://files/') ||
      base.startsWith('file://'))) {
    return false;
  }
  return _imageExtPattern.hasMatch(base);
}

/// 收集当前页面所有图片条目（按顺序去重），供内置多图查看器左右滑动浏览。
List<String> collectImageGalleryUrls(
  Iterable<String?> itemUrls,
  String clickedUrl, {
  Iterable<bool>? isWebviewFlags,
}) {
  final out = <String>[];
  final seen = <String>{};
  void add(String? raw) {
    final u = (raw ?? '').trim();
    if (u.isEmpty || !isImageUrl(u) || !seen.add(u)) return;
    out.add(u);
  }

  final flags = isWebviewFlags?.toList();
  var idx = 0;
  for (final raw in itemUrls) {
    final isWeb = (flags != null && idx < flags.length) ? flags[idx] : false;
    idx++;
    if (!isWeb) add(raw);
  }
  add(clickedUrl);
  return out;
}
