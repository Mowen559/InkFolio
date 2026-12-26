import 'package:dio/dio.dart';

/// Shared Dio factory for Trakt REST v2 requests.
Dio createTraktDio() => Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 10),
      validateStatus: (_) => true,
    ));

/// Shared Trakt API v2 authorization headers.
Map<String, String> buildTraktHeaders(String clientId, String accessToken) => {
      'Content-Type': 'application/json',
      'trakt-api-version': '2',
      'trakt-api-key': clientId.trim(),
      'Authorization': 'Bearer ${accessToken.trim()}',
    };

class TraktSyncException implements Exception {
  final int statusCode;
  final String message;

  const TraktSyncException(this.statusCode, this.message);

  @override
  String toString() => 'TraktSyncException($statusCode): $message';
}

class TraktSession {
  final String accessToken;
  final String refreshToken;
  final String username;
  final int expiresAtMs;

  const TraktSession({
    required this.accessToken,
    this.refreshToken = '',
    this.username = '',
    this.expiresAtMs = 0,
  });

  bool get isValid => accessToken.trim().isNotEmpty;
  bool isExpiredAt(int nowMs) => expiresAtMs > 0 && nowMs >= expiresAtMs - 60000;

  Map<String, dynamic> toJson() => {
        'accessToken': accessToken.trim(),
        'refreshToken': refreshToken.trim(),
        'username': username.trim(),
        'expiresAtMs': expiresAtMs,
      };

  factory TraktSession.fromJson(Map<String, dynamic> json) => TraktSession(
        accessToken: json['accessToken']?.toString().trim() ?? '',
        refreshToken: json['refreshToken']?.toString().trim() ?? '',
        username: json['username']?.toString().trim() ?? '',
        expiresAtMs: (json['expiresAtMs'] as num?)?.toInt() ?? 0,
      );
}

class TraktDeviceCode {
  final String deviceCode;
  final String userCode;
  final String verificationUrl;
  final int expiresInSeconds;
  final int intervalSeconds;

  const TraktDeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUrl,
    required this.expiresInSeconds,
    required this.intervalSeconds,
  });
}

class TraktWatchedOp {
  final String id;
  final String key;
  final String title;
  final bool isMovie;
  final int season;
  final int episode;
  final int? tmdbId;
  final String? imdbId;
  final int watchedAtMs;
  final bool verify;
  final int submittedAtMs;
  final int attempts;
  final String lastError;

  const TraktWatchedOp({
    required this.id,
    required this.key,
    required this.title,
    required this.isMovie,
    this.season = 0,
    this.episode = 0,
    this.tmdbId,
    this.imdbId,
    required this.watchedAtMs,
    this.verify = false,
    this.submittedAtMs = 0,
    this.attempts = 0,
    this.lastError = '',
  });

  TraktWatchedOp copyWith({
    bool? verify,
    int? submittedAtMs,
    int? attempts,
    String? lastError,
  }) {
    return TraktWatchedOp(
      id: id,
      key: key,
      title: title,
      isMovie: isMovie,
      season: season,
      episode: episode,
      tmdbId: tmdbId,
      imdbId: imdbId,
      watchedAtMs: watchedAtMs,
      verify: verify ?? this.verify,
      submittedAtMs: submittedAtMs ?? this.submittedAtMs,
      attempts: attempts ?? this.attempts,
      lastError: lastError ?? this.lastError,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'key': key,
        'title': title,
        'isMovie': isMovie,
        'season': season,
        'episode': episode,
        if (tmdbId != null) 'tmdbId': tmdbId,
        if (imdbId != null) 'imdbId': imdbId,
        'watchedAtMs': watchedAtMs,
        'verify': verify,
        'submittedAtMs': submittedAtMs,
        'attempts': attempts,
        'lastError': lastError,
      };

  factory TraktWatchedOp.fromJson(Map<String, dynamic> json) {
    final op = TraktWatchedOp(
      id: json['id']?.toString().trim() ?? '',
      key: json['key']?.toString().trim() ?? '',
      title: json['title']?.toString().trim() ?? '',
      isMovie: json['isMovie'] == true,
      season: (json['season'] as num?)?.toInt() ?? 0,
      episode: (json['episode'] as num?)?.toInt() ?? 0,
      tmdbId: (json['tmdbId'] as num?)?.toInt(),
      imdbId: json['imdbId']?.toString().trim(),
      watchedAtMs: (json['watchedAtMs'] as num?)?.toInt() ?? 0,
      verify: json['verify'] == true,
      submittedAtMs: (json['submittedAtMs'] as num?)?.toInt() ?? 0,
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      lastError: json['lastError']?.toString() ?? '',
    );
    if (op.id.isEmpty || op.key.isEmpty || (!op.isMovie && (op.season <= 0 || op.episode <= 0))) {
      throw const FormatException('invalid trakt outbox operation');
    }
    return op;
  }
}
