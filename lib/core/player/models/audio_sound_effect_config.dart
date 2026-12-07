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

class MusicReverbPreset {
  final String id;
  final String name;
  final String aechoFilter;

  const MusicReverbPreset({
    required this.id,
    required this.name,
    required this.aechoFilter,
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
];

const List<MusicReverbPreset> kMusicReverbPresets = [
  MusicReverbPreset(id: 'phone', name: '电话', aechoFilter: 'highpass=f=350,lowpass=f=3200'),
  MusicReverbPreset(id: 'church', name: '教堂', aechoFilter: 'aecho=0.8:0.88:110:0.55'),
  MusicReverbPreset(id: 'hall', name: '大厅', aechoFilter: 'aecho=0.8:0.85:75:0.48'),
  MusicReverbPreset(id: 'cinema', name: '电影院', aechoFilter: 'aecho=0.8:0.82:58:0.42'),
  MusicReverbPreset(id: 'restaurant', name: '餐厅', aechoFilter: 'aecho=0.8:0.75:40:0.35'),
  MusicReverbPreset(id: 'bathroom', name: '卫生间', aechoFilter: 'aecho=0.8:0.88:26:0.55'),
  MusicReverbPreset(id: 'indoor', name: '室内', aechoFilter: 'aecho=0.8:0.72:32:0.32'),
  MusicReverbPreset(id: 'stereo', name: '立体声', aechoFilter: 'extrastereo=m=1.65'),
  MusicReverbPreset(id: 'matrix_1', name: '矩阵混响 (1)', aechoFilter: 'aecho=0.8:0.84:52:0.45'),
  MusicReverbPreset(id: 'matrix_2', name: '矩阵混响 (2)', aechoFilter: 'aecho=0.8:0.87:82:0.5'),
  MusicReverbPreset(id: 'cardioid', name: '心形扩散', aechoFilter: 'aecho=0.8:0.8:46:0.4'),
  MusicReverbPreset(id: 'magnetic', name: '磁性立体声', aechoFilter: 'lowpass=f=8500,aecho=0.8:0.78:42:0.38'),
  MusicReverbPreset(id: 'spring', name: '反馈弹簧', aechoFilter: 'aecho=0.8:0.86:48:0.52'),
];

class AudioSoundEffectConfig {
  final String? activePresetId;
  final List<double> eqBands;
  final String? reverbId;
  final double pitchRate;
  final bool pannerEnabled;
  final int pannerRadius;

  const AudioSoundEffectConfig({
    this.activePresetId,
    this.eqBands = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.reverbId,
    this.pitchRate = 1.0,
    this.pannerEnabled = false,
    this.pannerRadius = 5,
  });

  bool get hasAnyActive {
    final hasEq = eqBands.any((g) => g.abs() >= 0.05);
    return hasEq ||
        (reverbId != null && reverbId!.isNotEmpty) ||
        pannerEnabled ||
        (pitchRate - 1.0).abs() >= 0.005;
  }

  AudioSoundEffectConfig copyWith({
    String? activePresetId,
    bool clearPreset = false,
    List<double>? eqBands,
    String? reverbId,
    bool clearReverb = false,
    double? pitchRate,
    bool? pannerEnabled,
    int? pannerRadius,
  }) {
    return AudioSoundEffectConfig(
      activePresetId: clearPreset ? null : (activePresetId ?? this.activePresetId),
      eqBands: eqBands ?? List<double>.from(this.eqBands),
      reverbId: clearReverb ? null : (reverbId ?? this.reverbId),
      pitchRate: (pitchRate ?? this.pitchRate).clamp(kMusicPitchMin, kMusicPitchMax),
      pannerEnabled: pannerEnabled ?? this.pannerEnabled,
      pannerRadius: (pannerRadius ?? this.pannerRadius).clamp(1, 30),
    );
  }

  static List<double> normalizeBands(List<dynamic>? raw) {
    return List<double>.generate(kMusicEqFrequencies.length, (i) {
      final val = (raw != null && i < raw.length && raw[i] is num) ? (raw[i] as num).toDouble() : 0.0;
      return val.clamp(kMusicEqMinDb, kMusicEqMaxDb);
    });
  }

  /// 生成同构 libmpv `af` 滤镜链（10 段均衡器 + 环境混响 + 3D 立体声展宽）
  String buildLibmpvAfFilter() {
    final filters = <String>[];
    final bands = normalizeBands(eqBands);
    for (var i = 0; i < kMusicEqFrequencies.length; i++) {
      final g = bands[i];
      if (g.abs() >= 0.05) {
        filters.add('equalizer=f=${kMusicEqFrequencies[i]}:t=q:w=1.4:g=${g.toStringAsFixed(1)}');
      }
    }

    if (reverbId != null && reverbId!.isNotEmpty) {
      for (final preset in kMusicReverbPresets) {
        if (preset.id == reverbId) {
          filters.add(preset.aechoFilter);
          break;
        }
      }
    }

    if (pannerEnabled) {
      final spread = 1.0 + (pannerRadius / 15.0).clamp(0.2, 1.5);
      filters.add('extrastereo=m=${spread.toStringAsFixed(2)}');
    }

    return filters.join(',');
  }

  Map<String, dynamic> toJson() => {
        'activePresetId': activePresetId,
        'eqBands': normalizeBands(eqBands),
        'reverbId': reverbId,
        'pitchRate': pitchRate,
        'pannerEnabled': pannerEnabled,
        'pannerRadius': pannerRadius,
      };

  String encode() => jsonEncode(toJson());

  factory AudioSoundEffectConfig.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const AudioSoundEffectConfig();
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return AudioSoundEffectConfig(
        activePresetId: map['activePresetId'] as String?,
        eqBands: normalizeBands(map['eqBands'] as List<dynamic>?),
        reverbId: map['reverbId'] as String?,
        pitchRate: ((map['pitchRate'] as num?)?.toDouble() ?? 1.0).clamp(kMusicPitchMin, kMusicPitchMax),
        pannerEnabled: map['pannerEnabled'] == true,
        pannerRadius: ((map['pannerRadius'] as num?)?.toInt() ?? 5).clamp(1, 30),
      );
    } catch (_) {
      return const AudioSoundEffectConfig();
    }
  }
}
