import 'dart:convert';

/// 10 段音乐均衡器频点 (Hz) 与展示标签
const List<int> kMusicEqFrequencies = [
  31,
  62,
  125,
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
];

const List<String> kMusicEqLabels = [
  '31',
  '62',
  '125',
  '250',
  '500',
  '1k',
  '2k',
  '4k',
  '8k',
  '16k',
];

const double kMusicEqMinDb = -12.0;
const double kMusicEqMaxDb = 12.0;
const double kMusicPitchMin = 0.50;
const double kMusicPitchMax = 1.50;

class MusicEqPreset {
  final String id;
  final String name;
  final List<double> gains;

  const MusicEqPreset({
    required this.id,
    required this.name,
    required this.gains,
  });
}

const List<MusicEqPreset> kMusicEqPresets = [
  MusicEqPreset(id: 'pop', name: '流行', gains: [-2, -1, 0, 2, 4, 4, 2, 0, -1, -2]),
  MusicEqPreset(id: 'dance', name: '舞曲', gains: [5, 4, 2, 0, 0, -2, 0, 2, 4, 5]),
  MusicEqPreset(id: 'rock', name: '摇滚', gains: [5, 3, -1, -2, -1, 1, 3, 4, 5, 5]),
  MusicEqPreset(id: 'classical', name: '古典', gains: [0, 0, 0, 0, 0, 0, -2, -2, -2, -4]),
  MusicEqPreset(id: 'vocal', name: '人声', gains: [-3, -2, -1, 2, 4, 4, 3, 1, -1, -2]),
  MusicEqPreset(id: 'slow', name: '慢歌', gains: [2, 1, 0, 1, 2, 1, 0, -1, 1, 2]),
  MusicEqPreset(id: 'electronic', name: '电子乐', gains: [4, 3, 1, 0, -2, 1, 2, 3, 4, 5]),
  MusicEqPreset(id: 'subwoofer', name: '重低音', gains: [8, 7, 5, 2, 0, 0, 0, 0, 1, 1]),
  MusicEqPreset(id: 'soft', name: '柔和', gains: [1, 1, 0, 0, 0, -1, -2, -2, -3, -3]),
  MusicEqPreset(id: 'voice_clarity', name: '有声清亮', gains: [-6, -4, -1, 3, 5, 5, 4, 2, -2, -3]),
];

class AudioSoundEffectConfig {
  final String? activePresetId;
  final List<double> eqBands;
  final double pitchRate;

  const AudioSoundEffectConfig({
    this.activePresetId,
    this.eqBands = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.pitchRate = 1.0,
  });

  bool get hasAnyActive {
    final hasEq = eqBands.any((g) => g.abs() >= 0.05);
    return hasEq || (pitchRate - 1.0).abs() >= 0.005;
  }

  AudioSoundEffectConfig copyWith({
    String? activePresetId,
    bool clearPreset = false,
    List<double>? eqBands,
    double? pitchRate,
  }) {
    return AudioSoundEffectConfig(
      activePresetId: clearPreset ? null : (activePresetId ?? this.activePresetId),
      eqBands: eqBands ?? List<double>.from(this.eqBands),
      pitchRate: (pitchRate ?? this.pitchRate).clamp(kMusicPitchMin, kMusicPitchMax),
    );
  }

  static List<double> normalizeBands(List<dynamic>? raw) {
    return List<double>.generate(kMusicEqFrequencies.length, (i) {
      final val = (raw != null && i < raw.length && raw[i] is num) ? (raw[i] as num).toDouble() : 0.0;
      return val.clamp(kMusicEqMinDb, kMusicEqMaxDb);
    });
  }

  /// 生成 libmpv 可执行的 `af` 滤镜链：
  /// 1. 变调非默认 (pitchRate != 1.0) 时前置 `scaletempo=scale=(playback/pitch):speed=none`，
  ///    对音频时长与播放节奏做反向补偿，避免变调附带变慢/变快；
  /// 2. 激活 10 段均衡器时以 `format=format=doublep,lavfi=[equalizer=...]` 接续。
  String buildLibmpvAfFilter({double playbackRate = 1.0}) {
    final filters = <String>[];
    final safePitch = pitchRate.clamp(kMusicPitchMin, kMusicPitchMax);
    if ((safePitch - 1.0).abs() >= 0.005) {
      final safePlayback = playbackRate.isFinite ? playbackRate.clamp(0.25, 3.0) : 1.0;
      final compScale = (safePlayback / safePitch).clamp(0.25, 4.0);
      if ((compScale - 1.0).abs() >= 0.005) {
        filters.add('scaletempo=scale=${compScale.toStringAsFixed(3)}:speed=none');
      }
    }
    final eqFilters = <String>[];
    final bands = normalizeBands(eqBands);
    for (var i = 0; i < kMusicEqFrequencies.length; i++) {
      final g = bands[i];
      if (g.abs() >= 0.05) {
        eqFilters.add('equalizer=f=${kMusicEqFrequencies[i]}:t=q:w=1.4:g=${g.toStringAsFixed(1)}');
      }
    }
    if (eqFilters.isNotEmpty) {
      filters.add('format=format=doublep,lavfi=[${eqFilters.join(',')}]');
    }
    return filters.join(',');
  }

  Map<String, dynamic> toJson() => {
        'activePresetId': activePresetId,
        'eqBands': normalizeBands(eqBands),
        'pitchRate': pitchRate,
      };

  String encode() => jsonEncode(toJson());

  factory AudioSoundEffectConfig.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const AudioSoundEffectConfig();
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return AudioSoundEffectConfig(
        activePresetId: map['activePresetId'] as String?,
        eqBands: normalizeBands(map['eqBands'] as List<dynamic>?),
        pitchRate: ((map['pitchRate'] as num?)?.toDouble() ?? 1.0).clamp(kMusicPitchMin, kMusicPitchMax),
      );
    } catch (_) {
      return const AudioSoundEffectConfig();
    }
  }
}
