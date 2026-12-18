import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'models/music_track.dart';

/// 单本有声书 / 评书 / 播客专辑的独立收听偏好
class AudiobookPrefs {
  final double playbackRate;
  final int skipIntroSec;
  final int skipOutroSec;
  final bool ascOrder;

  const AudiobookPrefs({
    this.playbackRate = 1.0,
    this.skipIntroSec = 0,
    this.skipOutroSec = 0,
    this.ascOrder = true,
  });

  AudiobookPrefs copyWith({
    double? playbackRate,
    int? skipIntroSec,
    int? skipOutroSec,
    bool? ascOrder,
  }) {
    return AudiobookPrefs(
      playbackRate: (playbackRate ?? this.playbackRate).clamp(0.5, 3.0),
      skipIntroSec: (skipIntroSec ?? this.skipIntroSec).clamp(0, 600),
      skipOutroSec: (skipOutroSec ?? this.skipOutroSec).clamp(0, 600),
      ascOrder: ascOrder ?? this.ascOrder,
    );
  }

  Map<String, dynamic> toJson() => {
        'playbackRate': playbackRate,
        'skipIntroSec': skipIntroSec,
        'skipOutroSec': skipOutroSec,
        'ascOrder': ascOrder,
      };

  factory AudiobookPrefs.fromJson(Map<String, dynamic> json) {
    return AudiobookPrefs(
      playbackRate: ((json['playbackRate'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 3.0),
      skipIntroSec: ((json['skipIntroSec'] as num?)?.toInt() ?? 0).clamp(0, 600),
      skipOutroSec: ((json['skipOutroSec'] as num?)?.toInt() ?? 0).clamp(0, 600),
      ascOrder: json['ascOrder'] is bool ? json['ascOrder'] as bool : true,
    );
  }
}

/// 按 `bookId` 持久化听书独立倍速与片头/片尾跳过规则（与纯音乐速率严格隔离）
class AudiobookPrefsHelper {
  AudiobookPrefsHelper._();

  static const String _keyPrefix = 'ab_pref_book:';
  static const String _musicRateKey = 'ab_music_base_rate_v1';

  static final Map<String, AudiobookPrefs> _cache = <String, AudiobookPrefs>{};
  static double _musicBaseRate = 1.0;

  @visibleForTesting
  static Future<String?> Function(String key)? debugGetVarOverride;
  @visibleForTesting
  static Future<void> Function(String key, String value)? debugPutVarOverride;

  static Future<String?> _readVar(String key) async {
    if (debugGetVarOverride != null) return debugGetVarOverride!(key);
    try {
      return await AppDatabase.instance.getVar(key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeVar(String key, String value) async {
    if (debugPutVarOverride != null) {
      await debugPutVarOverride!(key, value);
      return;
    }
    try {
      await AppDatabase.instance.putVar(key, value);
    } catch (_) {}
  }

  /// 提取书籍隔离标识键（纯音乐或电台直播返回空字符串）
  static String resolveBookKey(AudioTrack track) {
    if (!track.effectiveAudioMode.isSpokenContent) return '';
    final candidates = [
      track.bookId,
      track.album,
      track.detailUrl,
      track.ruleTitle,
    ];
    for (final c in candidates) {
      final v = (c ?? '').trim();
      if (v.isNotEmpty) return v;
    }
    return track.id;
  }

  static Future<AudiobookPrefs> loadBookPrefs(
    String bookKey, {
    int defaultSkipIntroSec = 0,
    int defaultSkipOutroSec = 0,
  }) async {
    final clean = bookKey.trim();
    if (clean.isEmpty) return const AudiobookPrefs();
    final cached = _cache[clean];
    if (cached != null) return cached;

    final raw = await _readVar('$_keyPrefix${Uri.encodeComponent(clean)}');
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final prefs = AudiobookPrefs.fromJson(Map<String, dynamic>.from(decoded));
          _cache[clean] = prefs;
          return prefs;
        }
      } catch (_) {}
    }

    final fallback = AudiobookPrefs(
      skipIntroSec: defaultSkipIntroSec.clamp(0, 600),
      skipOutroSec: defaultSkipOutroSec.clamp(0, 600),
    );
    _cache[clean] = fallback;
    return fallback;
  }

  static Future<void> saveBookPrefs(String bookKey, AudiobookPrefs prefs) async {
    final clean = bookKey.trim();
    if (clean.isEmpty) return;
    _cache[clean] = prefs;
    await _writeVar('$_keyPrefix${Uri.encodeComponent(clean)}', jsonEncode(prefs.toJson()));
  }

  static Future<double> getMusicBaseRate() async {
    final raw = await _readVar(_musicRateKey);
    final parsed = raw != null ? double.tryParse(raw) : null;
    if (parsed != null && parsed.isFinite) {
      _musicBaseRate = parsed.clamp(0.5, 3.0);
    }
    return _musicBaseRate;
  }

  static Future<void> setMusicBaseRate(double rate) async {
    final safe = rate.isFinite ? rate.clamp(0.5, 3.0) : 1.0;
    _musicBaseRate = safe;
    await _writeVar(_musicRateKey, safe.toStringAsFixed(2));
  }

  @visibleForTesting
  static void resetForTest() {
    _cache.clear();
    _musicBaseRate = 1.0;
    debugGetVarOverride = null;
    debugPutVarOverride = null;
  }
}
