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
