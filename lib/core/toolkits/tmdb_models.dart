/// TMDB 用户配置（严禁内置个人 Key，仅存本地 SQLite）
class TmdbConfig {
  static const String defaultApiBase = 'https://api.themoviedb.org/3';
  static const String defaultImageBase = 'https://image.tmdb.org/t/p';

  final String apiKey;
  final String apiProxy;
  final String imageProxy;
  final String language;

  const TmdbConfig({
    this.apiKey = '',
    this.apiProxy = '',
    this.imageProxy = '',
    this.language = 'zh-CN',
  });

  bool get isConfigured => apiKey.trim().isNotEmpty;

  String get effectiveApiBase {
    final custom = apiProxy.trim().replaceAll(RegExp(r'/+$'), '');
    if (custom.isEmpty) return defaultApiBase;
    if (custom.endsWith('/3')) return custom;
    return '$custom/3';
  }

  String get effectiveImageBase {
    final custom = imageProxy.trim().replaceAll(RegExp(r'/+$'), '');
    if (custom.isEmpty) return defaultImageBase;
    if (custom.endsWith('/t/p')) return custom;
    return '$custom/t/p';
  }

  factory TmdbConfig.fromMap(Map<String, dynamic> map) => TmdbConfig(
        apiKey: '${map['apiKey'] ?? ''}'.trim(),
        apiProxy: '${map['apiProxy'] ?? ''}'.trim(),
        imageProxy: '${map['imageProxy'] ?? ''}'.trim(),
        language: '${map['language'] ?? 'zh-CN'}'.trim().isEmpty ? 'zh-CN' : '${map['language'] ?? 'zh-CN'}'.trim(),
      );

  Map<String, dynamic> toMap() => {
        'apiKey': apiKey,
        'apiProxy': apiProxy,
        'imageProxy': imageProxy,
        'language': language,
      };
}

class ParsedMediaFilename {
  final String type; // movie | episode
  final String title;
  final int? year;
  final String? series;
  final int? season;
  final int? episode;

  const ParsedMediaFilename({
    required this.type,
    required this.title,
    this.year,
    this.series,
    this.season,
    this.episode,
  });

  Map<String, dynamic> toMap() => {
        'type': type,
        'title': title,
        if (year != null) 'year': year,
        if (series != null) 'series': series,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
      };
}
