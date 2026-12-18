import '../../../domain/models/rule.dart';
import 'audio_metadata_cleaner.dart';

/// 播放循环模式
enum AudioLoopMode {
  sequence, // 顺序播放 (最后一首停止)
  listLoop, // 列表循环
  singleLoop, // 单曲循环
  shuffle, // 随机播放
}

/// 枕音音频场景运行模态
enum AudioMode {
  music, // 传统音乐唱机模式
  audiobook, // 有声小说 / 广播剧连播模式
  pingshu, // 评书 / 相声 / 讲座长音频模式
  radio, // 直播广播电台 (FM / ICY / Live)
  podcast, // 播客与视频纯听抽音模式
  ;

  static AudioMode parse(
    String? raw, {
    bool isAudiobook = false,
    bool isLive = false,
  }) {
    final norm = (raw ?? '').trim().toLowerCase();
    switch (norm) {
      case 'audiobook':
      case 'tingshu':
      case '听书':
      case '有声书':
        return AudioMode.audiobook;
      case 'pingshu':
      case 'xiangsheng':
      case '评书':
      case '相声':
        return AudioMode.pingshu;
      case 'radio':
      case 'fm':
      case 'live':
      case '电台':
      case '广播':
        return AudioMode.radio;
      case 'podcast':
      case '播客':
        return AudioMode.podcast;
      case 'music':
      case 'audio':
        if (isLive) return AudioMode.radio;
        return isAudiobook ? AudioMode.audiobook : AudioMode.music;
      default:
        if (isLive) return AudioMode.radio;
        return isAudiobook ? AudioMode.audiobook : AudioMode.music;
    }
  }

  bool get isSpokenContent =>
      this == AudioMode.audiobook ||
      this == AudioMode.pingshu ||
      this == AudioMode.podcast;

  bool get isLiveRadio => this == AudioMode.radio;
}

/// 音频与听书曲目实体模型
class AudioTrack {
  final String id;
  final String title;
  final String artist;
  final String? album;
  final String url;
  final String? coverUrl;
  final Duration? duration;
  final String? lyric;
  final String? lyricSource;
  final bool isAudiobook;
  final AudioMode audioMode;
  final bool isLive;
  final int skipIntroSec;
  final int skipOutroSec;
  final String? textPipeline;
  final String? epgPipeline;
  final bool extractAudioOnly;
  final String? bookId;
  final int? chapterIndex;
  final String? ruleTitle;
  final String? detailUrl;
  final String? sourceUrl;
  final HikerRule? rule;
  final Map<String, dynamic>? pageParams;

  const AudioTrack({
    required this.id,
    required this.title,
    this.artist = '未知歌手',
    this.album,
    required this.url,
    this.coverUrl,
    this.duration,
    this.lyric,
    this.lyricSource,
    this.isAudiobook = false,
    this.audioMode = AudioMode.music,
    this.isLive = false,
    this.skipIntroSec = 0,
    this.skipOutroSec = 0,
    this.textPipeline,
    this.epgPipeline,
    this.extractAudioOnly = false,
    this.bookId,
    this.chapterIndex,
    this.ruleTitle,
    this.detailUrl,
    this.sourceUrl,
    this.rule,
    this.pageParams,
  });

  /// 兼容历史仅设 `isAudiobook` / `isLive` 的构造方式，解析真实生效模态
  AudioMode get effectiveAudioMode {
    if (isLive) return AudioMode.radio;
    if (audioMode != AudioMode.music) return audioMode;
    return isAudiobook ? AudioMode.audiobook : AudioMode.music;
  }

  bool get effectiveIsAudiobook => effectiveAudioMode.isSpokenContent;

  AudioTrack copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? url,
    String? coverUrl,
    Duration? duration,
    String? lyric,
    String? lyricSource,
    bool? isAudiobook,
    AudioMode? audioMode,
    bool? isLive,
    int? skipIntroSec,
    int? skipOutroSec,
    String? textPipeline,
    String? epgPipeline,
    bool? extractAudioOnly,
    String? bookId,
    int? chapterIndex,
    String? ruleTitle,
    String? detailUrl,
    String? sourceUrl,
    HikerRule? rule,
    Map<String, dynamic>? pageParams,
  }) {
    return AudioTrack(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      url: url ?? this.url,
      coverUrl: coverUrl ?? this.coverUrl,
      duration: duration ?? this.duration,
      lyric: lyric ?? this.lyric,
      lyricSource: lyricSource ?? this.lyricSource,
      isAudiobook: isAudiobook ?? this.isAudiobook,
      audioMode: audioMode ?? this.audioMode,
      isLive: isLive ?? this.isLive,
      skipIntroSec: skipIntroSec ?? this.skipIntroSec,
      skipOutroSec: skipOutroSec ?? this.skipOutroSec,
      textPipeline: textPipeline ?? this.textPipeline,
      epgPipeline: epgPipeline ?? this.epgPipeline,
      extractAudioOnly: extractAudioOnly ?? this.extractAudioOnly,
      bookId: bookId ?? this.bookId,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      ruleTitle: ruleTitle ?? this.ruleTitle,
      detailUrl: detailUrl ?? this.detailUrl,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      rule: rule ?? this.rule,
      pageParams: pageParams ?? this.pageParams,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'url': url,
      'coverUrl': coverUrl,
      'durationMs': duration?.inMilliseconds,
      'lyric': lyric,
      'isAudiobook': effectiveIsAudiobook ? 1 : 0,
      'audioMode': effectiveAudioMode.name,
      'isLive': isLive ? 1 : 0,
      'skipIntroSec': skipIntroSec,
      'skipOutroSec': skipOutroSec,
      'textPipeline': textPipeline,
      'epgPipeline': epgPipeline,
      'extractAudioOnly': extractAudioOnly ? 1 : 0,
      'bookId': bookId,
      'chapterIndex': chapterIndex,
      'ruleTitle': ruleTitle,
      'detailUrl': detailUrl,
      'sourceUrl': sourceUrl,
    };
  }

  factory AudioTrack.fromMap(Map<String, dynamic> map) {
    final rawTitle = map['title']?.toString() ?? '未知曲目';
    final rawArtist = map['artist']?.toString() ?? '未知歌手';
    final rawRuleTitle = map['ruleTitle']?.toString();
    final isAb = map['isAudiobook'] == 1 || map['isAudiobook'] == true;
    final live = map['isLive'] == 1 || map['isLive'] == true;
    final mode = AudioMode.parse(
      map['audioMode']?.toString(),
      isAudiobook: isAb,
      isLive: live,
    );
    return AudioTrack(
      id: map['id']?.toString() ?? '',
      title: AudioMetadataCleaner.cleanTitle(
        rawTitle,
        fallbackTitle: rawArtist != '未知歌手' ? rawArtist : rawRuleTitle,
      ),
      artist: AudioMetadataCleaner.cleanArtist(
        rawArtist,
        fallbackArtist: rawRuleTitle ?? '未知歌手',
      ),
      album: map['album']?.toString(),
      url: map['url']?.toString() ?? '',
      coverUrl: map['coverUrl']?.toString(),
      duration: map['durationMs'] != null
          ? Duration(milliseconds: (map['durationMs'] as num).toInt())
          : null,
      lyric: map['lyric']?.toString(),
      isAudiobook: isAb || mode.isSpokenContent,
      audioMode: mode,
      isLive: live || mode.isLiveRadio,
      skipIntroSec: (map['skipIntroSec'] as num?)?.toInt() ?? 0,
      skipOutroSec: (map['skipOutroSec'] as num?)?.toInt() ?? 0,
      textPipeline: map['textPipeline']?.toString(),
      epgPipeline: map['epgPipeline']?.toString(),
      extractAudioOnly: map['extractAudioOnly'] == 1 || map['extractAudioOnly'] == true,
      bookId: map['bookId']?.toString(),
      chapterIndex: map['chapterIndex'] as int?,
      ruleTitle: rawRuleTitle,
      detailUrl: map['detailUrl']?.toString(),
      sourceUrl: map['sourceUrl']?.toString(),
    );
  }
}

typedef MusicTrack = AudioTrack;
