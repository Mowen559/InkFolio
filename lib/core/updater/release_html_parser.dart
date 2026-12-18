import 'release_models.dart';

/// GitHub Release 网页与镜像 HTML 片段解析辅助器
class ReleaseHtmlParser {
  ReleaseHtmlParser._();

  /// 从 `releases/latest` 跳转 URL 或 HTML 中提取 tag_name
  static String? extractTagFromReleaseResponse(
    String finalUri,
    String html, {
    required String repoOwner,
    required String repoName,
  }) {
    final uriMatch = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(finalUri);
    if (uriMatch != null) return Uri.decodeComponent(uriMatch.group(1)!);
    final htmlMatch = RegExp('/$repoOwner/$repoName/releases/tag/([^"\'<>/?#]+)').firstMatch(html);
    if (htmlMatch != null) return Uri.decodeComponent(htmlMatch.group(1)!);
    return null;
  }

  /// 解析 GitHub `expanded_assets` HTML 片段提取多平台安装资产
  static List<ReleaseAsset> parseExpandedAssetsHtml(
    String html,
    String tag, {
    required String repoOwner,
    required String repoName,
  }) {
    final linkPattern = RegExp(
      'href="(/$repoOwner/$repoName/releases/download/[^"]+)"',
      caseSensitive: false,
    );
    final seen = <String>{};
    final out = <ReleaseAsset>[];
    for (final m in linkPattern.allMatches(html)) {
      final path = m.group(1)!;
      final fileName = Uri.decodeComponent(path.split('/').last);
      if (fileName.isEmpty || !seen.add(fileName)) continue;
      final fullUrl = 'https://github.com$path';
      out.add(ReleaseAsset(
        name: fileName,
        downloadUrl: fullUrl,
        sizeBytes: _extractNearbySize(html, m.end),
        platform: ReleaseAsset.classifyPlatform(fileName),
        archHint: ReleaseAsset.extractArchHint(fileName),
      ));
    }
    return out;
  }

  static int _extractNearbySize(String html, int fromIndex) {
    final end = (fromIndex + 500).clamp(0, html.length);
    final slice = html.substring(fromIndex, end);
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*(GB|MB|KB|B)\b', caseSensitive: false).firstMatch(slice);
    if (m == null) return 0;
    final val = double.tryParse(m.group(1)!) ?? 0;
    return switch (m.group(2)!.toUpperCase()) {
      'GB' => (val * 1024 * 1024 * 1024).round(),
      'MB' => (val * 1024 * 1024).round(),
      'KB' => (val * 1024).round(),
      _ => val.round(),
    };
  }
}
