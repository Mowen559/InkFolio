import 'dart:convert';
import '../database/app_database.dart';
import '../toolkits/tmdb_models.dart';

/// User-supplied external metadata & tracking configuration.
/// Reuses `TmdbConfig.defaultApiBase` as single TMDB endpoint constant.
/// Zero built-in tokens, Client IDs, or Client Secrets are ever bundled.
class ExternalMediaIntegrationConfig {
  static const String defaultTmdbApiBaseUrl = TmdbConfig.defaultApiBase;
  static const String defaultTraktApiBaseUrl = 'https://api.trakt.tv';
  static const String defaultTheIntroDbBaseUrl = 'https://api.theintrodb.org';
  static const String defaultIntroDbAppBaseUrl = 'https://api.introdb.app';
  static const int defaultWatchedThresholdPercent = 85;
  static const int defaultMinDurationSeconds = 60;
  static const int defaultCountdownSeconds = 5;

  final bool tmdbSkipEnabled;
  final String tmdbReadAccessToken;
  final String tmdbApiBaseUrl;
  final bool enableTheIntroDb;
  final String theIntroDbBaseUrl;
  final bool enableIntroDbApp;
  final String introDbAppBaseUrl;
  final int countdownSeconds;

  final bool traktEnabled;
  final String traktClientId;
  final String traktApiBaseUrl;
  final int watchedThresholdPercent;
  final int minDurationSeconds;

  const ExternalMediaIntegrationConfig({
    this.tmdbSkipEnabled = false,
    this.tmdbReadAccessToken = '',
    this.tmdbApiBaseUrl = defaultTmdbApiBaseUrl,
    this.enableTheIntroDb = false,
    this.theIntroDbBaseUrl = defaultTheIntroDbBaseUrl,
    this.enableIntroDbApp = false,
    this.introDbAppBaseUrl = defaultIntroDbAppBaseUrl,
    this.countdownSeconds = defaultCountdownSeconds,
    this.traktEnabled = false,
    this.traktClientId = '',
    this.traktApiBaseUrl = defaultTraktApiBaseUrl,
    this.watchedThresholdPercent = defaultWatchedThresholdPercent,
    this.minDurationSeconds = defaultMinDurationSeconds,
  });

  bool get hasTmdbToken => tmdbReadAccessToken.trim().isNotEmpty;
  bool get hasAnySegmentSource => enableTheIntroDb || enableIntroDbApp;
  bool get isTmdbSkipActive => tmdbSkipEnabled && hasTmdbToken && hasAnySegmentSource;
  bool get hasTraktClientId => traktClientId.trim().isNotEmpty;
  bool get isTraktActive => traktEnabled && hasTraktClientId;
  double get watchedThreshold => watchedThresholdPercent.clamp(50, 98) / 100.0;

  /// Validates and normalizes an endpoint/proxy URL.
  /// Remote relays MUST use HTTPS; plaintext HTTP is only allowed for loopback hosts.
  /// Returns null when the URL is invalid or unsafe.
  static String? normalizeEndpointUrl(String raw, {required String fallback}) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return fallback;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final isLoopback = host == 'localhost' || host == '127.0.0.1' || host == '::1';
    if (scheme == 'https') return trimmed;
    if (scheme == 'http' && isLoopback) return trimmed;
    return null;
  }

  String get effectiveTmdbApiBaseUrl =>
      normalizeEndpointUrl(tmdbApiBaseUrl, fallback: defaultTmdbApiBaseUrl) ?? defaultTmdbApiBaseUrl;
  String get effectiveTraktApiBaseUrl =>
      normalizeEndpointUrl(traktApiBaseUrl, fallback: defaultTraktApiBaseUrl) ?? defaultTraktApiBaseUrl;
  String get effectiveTheIntroDbBaseUrl =>
      normalizeEndpointUrl(theIntroDbBaseUrl, fallback: defaultTheIntroDbBaseUrl) ?? defaultTheIntroDbBaseUrl;
  String get effectiveIntroDbAppBaseUrl =>
      normalizeEndpointUrl(introDbAppBaseUrl, fallback: defaultIntroDbAppBaseUrl) ?? defaultIntroDbAppBaseUrl;

  ExternalMediaIntegrationConfig copyWith({
    bool? tmdbSkipEnabled,
    String? tmdbReadAccessToken,
    String? tmdbApiBaseUrl,
    bool? enableTheIntroDb,
    String? theIntroDbBaseUrl,
    bool? enableIntroDbApp,
    String? introDbAppBaseUrl,
    int? countdownSeconds,
    bool? traktEnabled,
    String? traktClientId,
    String? traktApiBaseUrl,
    int? watchedThresholdPercent,
    int? minDurationSeconds,
  }) {
    return ExternalMediaIntegrationConfig(
      tmdbSkipEnabled: tmdbSkipEnabled ?? this.tmdbSkipEnabled,
      tmdbReadAccessToken: tmdbReadAccessToken ?? this.tmdbReadAccessToken,
      tmdbApiBaseUrl: tmdbApiBaseUrl ?? this.tmdbApiBaseUrl,
      enableTheIntroDb: enableTheIntroDb ?? this.enableTheIntroDb,
      theIntroDbBaseUrl: theIntroDbBaseUrl ?? this.theIntroDbBaseUrl,
      enableIntroDbApp: enableIntroDbApp ?? this.enableIntroDbApp,
      introDbAppBaseUrl: introDbAppBaseUrl ?? this.introDbAppBaseUrl,
      countdownSeconds: countdownSeconds ?? this.countdownSeconds,
      traktEnabled: traktEnabled ?? this.traktEnabled,
      traktClientId: traktClientId ?? this.traktClientId,
      traktApiBaseUrl: traktApiBaseUrl ?? this.traktApiBaseUrl,
      watchedThresholdPercent: watchedThresholdPercent ?? this.watchedThresholdPercent,
      minDurationSeconds: minDurationSeconds ?? this.minDurationSeconds,
    );
  }

  Map<String, dynamic> toJson() => {
        'tmdbSkipEnabled': tmdbSkipEnabled,
        'tmdbReadAccessToken': tmdbReadAccessToken.trim(),
        'tmdbApiBaseUrl': effectiveTmdbApiBaseUrl,
        'enableTheIntroDb': enableTheIntroDb,
        'theIntroDbBaseUrl': effectiveTheIntroDbBaseUrl,
        'enableIntroDbApp': enableIntroDbApp,
        'introDbAppBaseUrl': effectiveIntroDbAppBaseUrl,
        'countdownSeconds': countdownSeconds.clamp(0, 15),
        'traktEnabled': traktEnabled,
        'traktClientId': traktClientId.trim(),
        'traktApiBaseUrl': effectiveTraktApiBaseUrl,
        'watchedThresholdPercent': watchedThresholdPercent.clamp(50, 98),
        'minDurationSeconds': minDurationSeconds.clamp(10, 600),
      };

  factory ExternalMediaIntegrationConfig.fromJson(Map<String, dynamic> json) {
    String pickUrl(String key, String fallback) {
      final raw = json[key]?.toString().trim() ?? '';
      return normalizeEndpointUrl(raw, fallback: fallback) ?? fallback;
    }

    return ExternalMediaIntegrationConfig(
      tmdbSkipEnabled: json['tmdbSkipEnabled'] == true,
      tmdbReadAccessToken: json['tmdbReadAccessToken']?.toString().trim() ?? '',
      tmdbApiBaseUrl: pickUrl('tmdbApiBaseUrl', defaultTmdbApiBaseUrl),
      enableTheIntroDb: json['enableTheIntroDb'] == true,
      theIntroDbBaseUrl: pickUrl('theIntroDbBaseUrl', defaultTheIntroDbBaseUrl),
      enableIntroDbApp: json['enableIntroDbApp'] == true,
      introDbAppBaseUrl: pickUrl('introDbAppBaseUrl', defaultIntroDbAppBaseUrl),
      countdownSeconds: ((json['countdownSeconds'] as num?)?.toInt() ?? defaultCountdownSeconds).clamp(0, 15),
      traktEnabled: json['traktEnabled'] == true,
      traktClientId: json['traktClientId']?.toString().trim() ?? '',
      traktApiBaseUrl: pickUrl('traktApiBaseUrl', defaultTraktApiBaseUrl),
      watchedThresholdPercent:
          ((json['watchedThresholdPercent'] as num?)?.toInt() ?? defaultWatchedThresholdPercent).clamp(50, 98),
      minDurationSeconds: ((json['minDurationSeconds'] as num?)?.toInt() ?? defaultMinDurationSeconds).clamp(10, 600),
    );
  }
}

/// Persists [ExternalMediaIntegrationConfig] inside AppDatabase variables.
class ExternalMediaConfigStore {
  ExternalMediaConfigStore._();

  static const String storageKey = 'dsl_series_tracker_sync_v1';
  static const String legacyStorageKey = 'external_media_config_v1';

  static Future<ExternalMediaIntegrationConfig> load({
    Future<String?> Function(String key)? reader,
  }) async {
    try {
      final read = reader ?? AppDatabase.instance.getVar;
      final raw = await read(storageKey) ?? await read(legacyStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        return const ExternalMediaIntegrationConfig();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ExternalMediaIntegrationConfig.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const ExternalMediaIntegrationConfig();
  }

  static Future<void> save(
    ExternalMediaIntegrationConfig config, {
    Future<void> Function(String key, String value)? writer,
  }) async {
    final payload = jsonEncode(config.toJson());
    if (writer != null) {
      await writer(storageKey, payload);
    } else {
      await AppDatabase.instance.putVar(storageKey, payload);
    }
  }
}
