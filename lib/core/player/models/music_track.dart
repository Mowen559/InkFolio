import '../../../domain/models/rule.dart';

/// 播放循环模式
enum AudioLoopMode {
  sequence, // 顺序播放 (最后一首停止)
  listLoop, // 列表循环
  singleLoop, // 单曲循环
  shuffle, // 随机播放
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
  final String? bookId;
  final int? chapterIndex;
  final String? ruleTitle;
  final String? detailUrl;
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
    this.bookId,
    this.chapterIndex,
    this.ruleTitle,
    this.detailUrl,
    this.rule,
    this.pageParams,
  });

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
    String? bookId,
    int? chapterIndex,
    String? ruleTitle,
    String? detailUrl,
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
      bookId: bookId ?? this.bookId,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      ruleTitle: ruleTitle ?? this.ruleTitle,
      detailUrl: detailUrl ?? this.detailUrl,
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
      'isAudiobook': isAudiobook ? 1 : 0,
      'bookId': bookId,
      'chapterIndex': chapterIndex,
      'ruleTitle': ruleTitle,
      'detailUrl': detailUrl,
    };
  }

  factory AudioTrack.fromMap(Map<String, dynamic> map) {
    return AudioTrack(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? '未知曲目',
      artist: map['artist']?.toString() ?? '未知歌手',
      album: map['album']?.toString(),
      url: map['url']?.toString() ?? '',
      coverUrl: map['coverUrl']?.toString(),
      duration: map['durationMs'] != null ? Duration(milliseconds: map['durationMs'] as int) : null,
      lyric: map['lyric']?.toString(),
      isAudiobook: map['isAudiobook'] == 1 || map['isAudiobook'] == true,
      bookId: map['bookId']?.toString(),
      chapterIndex: map['chapterIndex'] as int?,
      ruleTitle: map['ruleTitle']?.toString(),
      detailUrl: map['detailUrl']?.toString(),
    );
  }
}

typedef MusicTrack = AudioTrack;
