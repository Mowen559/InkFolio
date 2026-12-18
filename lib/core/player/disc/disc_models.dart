import '../streaming/range_byte_source.dart';

enum DiscKind { bdmv, dvd, plainMedia }

/// ISO9660 / UDF 镜像中的虚拟文件定位信息
class DiscVirtualFile {
  final String path;
  final int offset;
  final int length;

  const DiscVirtualFile({
    required this.path,
    required this.offset,
    required this.length,
  });
}

/// 逻辑标题中的单个媒体片段（支持同一 [RangeByteSource] 内偏移或独立本地文件）
class DiscClipRange {
  final RangeByteSource source;
  final int sourceOffset;
  final int sourceLength;
  final bool isM2ts192;

  const DiscClipRange({
    required this.source,
    required this.sourceOffset,
    required this.sourceLength,
    required this.isM2ts192,
  });

  /// 暴露给播放器的逻辑输出字节数：192B `.m2ts` 会剥离 4B TP_extra_header 对齐为 188B TS
  int get logicalLength => isM2ts192 ? (sourceLength ~/ 192) * 188 : sourceLength;
}

/// 盘片内解析出的单个可播正片/节目标题
class DiscTitle {
  final String id;
  final String name;
  final double durationSeconds;
  final List<DiscClipRange> clips;
  final List<String> audioLanguages;
  final List<String> subtitleLanguages;

  const DiscTitle({
    required this.id,
    required this.name,
    required this.durationSeconds,
    required this.clips,
    this.audioLanguages = const [],
    this.subtitleLanguages = const [],
  });

  int get logicalByteLength => clips.fold<int>(0, (sum, c) => sum + c.logicalLength);

  Map<String, dynamic> toJson({String? streamUrl}) => {
        'id': id,
        'name': name,
        'durationSeconds': durationSeconds,
        'logicalByteLength': logicalByteLength,
        'audioLanguages': audioLanguages,
        'subtitleLanguages': subtitleLanguages,
        if (streamUrl != null) 'streamUrl': streamUrl,
      };
}
