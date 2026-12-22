import 'dart:io';
import 'package:crypto/crypto.dart';

/// 弹幕单集搜索候选模型（统一兼容弹弹play与B站）
class DanmakuEpisodeCandidate {
  final String source; // 'dandanplay' | 'bilibili'
  final String sourceLabel;
  final int episodeId; // DDP episodeId 或 B站 cid
  final String animeTitle;
  final String episodeTitle;
  final String? bvid;
  final String? customBaseUrl;

  const DanmakuEpisodeCandidate({
    required this.source,
    required this.sourceLabel,
    required this.episodeId,
    required this.animeTitle,
    required this.episodeTitle,
    this.bvid,
    this.customBaseUrl,
  });
}

/// 弹幕特征匹配与标题清洗工具集 (100% 对齐桌面端 danmaku-matcher-utils)
class DanmakuMatcherUtils {
  DanmakuMatcherUtils._();

  static const int chunk16Mb = 16 * 1024 * 1024;

  static final RegExp _videoExtRegex = RegExp(
    r'\.(mp4|mkv|m3u8|flv|avi|ts|mov|webm)$',
    caseSensitive: false,
  );
  static final RegExp _techSpecTagRegex = RegExp(
    r'[\._\-\s]+(4k|2160p|1080p|720p|540p|hdr|hevc|x264|x265|aac|h264|h265|remux|bluray|bdrip|hdrip|web-dl|webrip)[\._\-\s]*',
    caseSensitive: false,
  );
  static final RegExp _bracketSpecRegex = RegExp(
    r'[\[\(【]\s*(?:(?:4k|1080p|720p|2160p|hdr|杜比视界)(?:[\s/\-_·]*(?:\d+\s*(?:fps|帧)|hdr|杜比视界|4k|10bit|aac|hevc|x265|x264))*|\d+\s*(?:fps|帧)|国语|国漫|双语|中字|无修|生肉|熟肉|完结|更新至.*|全\d+.*|第?\s*\d+\s*[集话期].*)\s*[\]\)】]',
    caseSensitive: false,
  );

  /// 清洗片名用于弹幕自动检索（保留主剧名，剥离分辨率/编码/扩展名/末尾集数）
  static String cleanSearchTitle(String title) {
    if (title.trim().isEmpty) return '';
    var s = title
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(_videoExtRegex, '')
        .replaceAll(_bracketSpecRegex, ' ')
        .replaceAll(RegExp(r'[\._\-\s]+(19\d{2}|20\d{2})[\._\-\s]*'), ' ')
        .replaceAll(RegExp(r'^[\s🎬▶️🍿🎞️📺🔹🔸\-_]+'), '')
        .trim();

    while (_techSpecTagRegex.hasMatch(s)) {
      s = s.replaceAll(_techSpecTagRegex, ' ');
    }

    // 1. 以【剧名】/ [剧名] / 《剧名》开头时直接提取主剧名
    final mBracket = RegExp(r'^[\[【《\(（]([^\]】》\)）]{2,30})[\]】》\)）](?:\s*|\d+.*|$)').firstMatch(s);
    if (mBracket != null) {
      final inner = mBracket.group(1)?.trim() ?? '';
      if (inner.isNotEmpty && !RegExp(r'^(?:4k|1080p|720p|hdr|hevc|x264|x265|mp4|mkv)$', caseSensitive: false).hasMatch(inner)) {
        return inner;
      }
    }

    // 2. 剥离 "剧名 - 第XX集" 或 "剧名 第XX集" 后缀
    s = s.replaceFirst(RegExp(r'\s*[-_—]\s*(?:第\s*\d+\s*[集话期]|EP\.?\s*\d+|E\d+|\d{1,4})$', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'^[\[【《\(（]\s*'), '').replaceAll(RegExp(r'\s*[\]】》\)）]$'), '').trim();
    s = s.replaceAll(RegExp(r'(?:^|\s+|_)(?:第\s*\d{1,4}(?:\s*[集话期])?|\d{1,4}\s*[集话期]|EP\.?\s*\d{1,4})(?:\s*|$)', caseSensitive: false), ' ').trim();
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// 提取分集序号（支持 第7集 / EP07 / 独立数字 / 纯数字）
  static int? extractEpisodeNumber(String title) {
    if (title.trim().isEmpty) return null;
    final s = title.trim();

    final m1 = RegExp(r'第\s*(\d{1,4})\s*[集话期]').firstMatch(s);
    if (m1 != null) return int.tryParse(m1.group(1) ?? '');

    final m2 = RegExp(r'(?:^|[\[\(\s_\-\.【】\]\)])(?:EP|E|ep)\.?\s*(\d{1,4})', caseSensitive: false).firstMatch(s);
    if (m2 != null) return int.tryParse(m2.group(1) ?? '');

    final m3 = RegExp(r'(?:^|[\[\(\s_\-】\]\)])(\d{1,4})(?:[\]\)\s_\-\.【\[\(]|$)').firstMatch(s);
    if (m3 != null) {
      final val = int.tryParse(m3.group(1) ?? '');
      if (val != null && val < 1900) return val;
    }

    if (RegExp(r'^\d{1,4}$').hasMatch(s)) return int.tryParse(s);
    return null;
  }

  /// 判断候选剧名是否为无效通用词（防止 4K / 蓝光 / 第1集 / 线路1 等词误匹配无关番剧）
  static bool isInvalidCandidate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return true;
    final clean = raw
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'^[\s📁📂🗂️🎬📺💾💿🎞️🍿🏷️📌🔹🔸“”‘’"\x27\[【《\(（]+'), '')
        .replaceAll(RegExp(r'[\s📁📂🗂️🎬📺💾💿🎞️🍿🏷️📌🔹🔸“”‘’"\x27\]】》\)）]+$'), '')
        .trim();

    if (clean.length < 2) return true;
    if (RegExp(r'^(?:链接定向|redirect|detail|play|search|合集|资源列表|播放列表|影视|视频|默认分类|未分类|全部|首页|搜索结果|数据源|云盘|小程序|规则库)$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }
    if (RegExp(r'^(?:第?\s*\d+\s*[集话期]?|EP\d+|E\d+|P\d+|\d{1,4})$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }
    if (RegExp(r'^(?:第?\s*\d+\s*[-~至到]\s*(?:\d+)?\s*[集话期]?|\d+\s*[-~至到]\s*(?:\d+)?)$').hasMatch(clean)) {
      return true;
    }
    if (RegExp(r'^(?:夸克|阿里|百度|迅雷|UC|天翼|移动|115|玩偶|玩偶哥哥|云盘君)?(?:网盘|云盘|转存|资源|磁力|下载|离线|合集)$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }
    if (RegExp(r'^(?:(?:4K|1080P|720P|2160P|HD|BD|REMUX|HEVC|H264|H265|HDR|DV|SDR|60帧|高码率|原画|蓝光|超清|高清|标清|极清)[_\-\s]*)+$', caseSensitive: false).hasMatch(clean) ||
        RegExp(r'^(?:4K|1080P|720P|2160P|HD|BD|REMUX|HEVC|H264|H265|HDR|DV|SDR|60帧|高码率|原画|蓝光|超清|高清|标清|极清)[_\-\s]+.*$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }
    if (RegExp(r'^(?:抢先版|抢先|尝鲜版|预告片|预告|正片|花絮|特辑|纯享版|纯享|加长版|未删减|删减版|修复版|重置版|国语版|国语|粤语版|粤语|英语版|英语|原声版|原声|中字|双语|熟肉|生肉|专线|极速|默认|播放|立即播放|线路\d*|直连|备用)(?:[_\-\s].*)?$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }
    if (RegExp(r'^[a-zA-Z0-9_\-\.\s]{2,40}$').hasMatch(clean) && !RegExp(r'[\u4e00-\u9fa5]').hasMatch(clean)) {
      return true;
    }
    return false;
  }

  /// 构建多维度候选剧名词表（击破年番空格、季数后缀等命名割裂）
  static List<String> buildSearchCandidates(String seriesTitle, {String fallbackTitle = ''}) {
    final result = <String>[];
    void add(String raw) {
      final cleaned = cleanSearchTitle(raw);
      if (cleaned.isNotEmpty && !isInvalidCandidate(cleaned) && !result.contains(cleaned)) {
        result.add(cleaned);
      }
    }

    add(seriesTitle);
    if (fallbackTitle.isNotEmpty) add(fallbackTitle);

    final baseList = List<String>.of(result);
    for (final name in baseList) {
      if (name.contains('年番') && !name.contains(' 年番')) {
        add(name.replaceAll('年番', ' 年番'));
      } else if (name.contains(' 年番')) {
        add(name.replaceAll(RegExp(r'\s+年番'), '年番'));
      }
      final strippedSeason = name.replaceAll(RegExp(r'(?:年番|第\s*[0-9一二三四五六七八九十]+\s*[季部]|S\d+)', caseSensitive: false), '').trim();
      if (strippedSeason.isNotEmpty && strippedSeason != name) {
        add(strippedSeason);
      }
    }
    return result;
  }

  /// 校验两个标题是否具备实质相关性（防止 Hash 未收录时误采用官方弱相关推荐）
  static bool isTitleRelated(String animeTitle, String expectedTitle) {
    if (expectedTitle.trim().isEmpty || animeTitle.trim().isEmpty) return false;
    final cleanExp = expectedTitle.toLowerCase().replaceAll(RegExp(r'[\s\-_:：·]'), '');
    final cleanAni = animeTitle.toLowerCase().replaceAll(RegExp(r'[\s\-_:：·]'), '');
    if (cleanAni.contains(cleanExp) || cleanExp.contains(cleanAni)) return true;

    final expChars = cleanExp.split('').where((c) => RegExp(r'[\u4e00-\u9fa5]').hasMatch(c)).toSet();
    if (expChars.length >= 2) {
      var overlap = 0;
      for (final ch in cleanAni.split('')) {
        if (expChars.contains(ch)) overlap++;
      }
      if (overlap >= 2 && overlap / expChars.length >= 0.5) return true;
    }
    return false;
  }

  /// 判断是否为本地物理文件路径
  static bool isLocalFilePath(String path) {
    final p = path.trim();
    if (p.isEmpty || p.startsWith('http://') || p.startsWith('https://')) return false;
    return p.startsWith('file://') || p.startsWith('/') || RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(p);
  }

  /// 规范化本地路径（解包 file://，修复 Windows 下 /D:/... 前导斜杠）
  static String normalizeLocalPath(String rawPath) {
    var trimmed = rawPath.trim();
    if (trimmed.startsWith('file://')) {
      try {
        final uri = Uri.parse(trimmed);
        if (uri.scheme == 'file') return uri.toFilePath(windows: Platform.isWindows);
      } catch (_) {}
      trimmed = Uri.decodeFull(trimmed.replaceFirst(RegExp(r'^file://+'), ''));
    }
    if (Platform.isWindows && RegExp(r'^/[a-zA-Z]:[/\\]').hasMatch(trimmed)) {
      return trimmed.substring(1);
    }
    return trimmed;
  }

  /// 计算本地视频文件前 16MB 的 MD5 特征值（弹弹play 官方特征库标准算法）
  static Future<({String fileHash, int fileSize})?> computeLocalFile16MbMd5(String pathOrUri) async {
    if (!isLocalFilePath(pathOrUri)) return null;
    try {
      final file = File(normalizeLocalPath(pathOrUri));
      if (!await file.exists()) return null;
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file || stat.size <= 0) return null;

      final readLen = stat.size < chunk16Mb ? stat.size : chunk16Mb;
      final raf = await file.open();
      try {
        final bytes = await raf.read(readLen);
        if (bytes.isEmpty) return null;
        final digest = md5.convert(bytes).toString().toLowerCase();
        return (fileHash: digest, fileSize: stat.size);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// XML 实体反转义（修复 B 站 XML 弹幕中的 &amp; / &lt; / &gt; / &quot; / &#39;）
  static String unescapeXmlEntities(String text) {
    if (!text.contains('&')) return text;
    return text
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
  }
}
