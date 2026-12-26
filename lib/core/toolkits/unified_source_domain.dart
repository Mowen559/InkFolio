/// 平台统一媒介域分类与源来源/脚本元信息解析器（严格中立命名）
class UnifiedSourceDomain {
  UnifiedSourceDomain._();

  static const String video = 'video';
  static const String audio = 'audio';
  static const String audiobook = 'audiobook';
  static const String novel = 'novel';
  static const String comic = 'comic';
  static const String tool = 'tool';
  static const String web = 'web';

  static const List<String> allDomains = [
    video,
    audio,
    audiobook,
    novel,
    comic,
    tool,
    web,
  ];

  static const String originUserImported = 'user_imported';
  static const String originRuleRegistered = 'rule_registered';
  static const String originRuleProbed = 'rule_probed';

  static const Set<String> audioKinds = {
    'audio_custom_script',
    'audio_api',
    'audio_discover',
  };

  static const Set<String> appContributedKinds = {
    'app_contributed_source',
  };

  static String labelForDomain(String domain) => switch (normalize(domain)) {
        audio => '音乐',
        audiobook => '听书',
        novel => '小说',
        comic => '漫画',
        tool => '工具与网盘',
        web => '网页',
        _ => '影视与直播',
      };

  /// 面向普通用户的极简中文能力短标签（未识别的内部契约名返回空串，避免英文噪音泄漏）
  static String shortLabelForRole(String role) => switch (role.trim().toLowerCase()) {
        'audio-search' => '搜歌',
        'audio-resolver' || 'video-resolver' => '解析',
        'audio-discover' => '歌单',
        'lyrics-provider' => '歌词',
        'searchable-source' => '搜索',
        'video-discover' || 'catalog-provider' => '发现',
        'audiobook-source' => '听书',
        'novel-source' || 'book-source' => '书源',
        'comic-source' => '漫画',
        'tool-api' => '接口',
        'ad-filter' => '去广',
        'danmaku-provider' => '弹幕',
        _ => '',
      };

  /// 无显式 role 时按条目 `kind` 兜底展示极简中文短标签（让订阅包内直播/解析/辅助条目一目了然）
  static String shortLabelForKind(String kind) => switch (kind.trim().toLowerCase()) {
        'live_playlist' => '直播',
        'tvbox_parses' => '解析',
        'tvbox_env_deps' => '环境',
        'tvbox_repo_bookmarks' => '仓库',
        'tvbox_py' => 'Py源',
        'tvbox_js' => 'JS源',
        'tvbox_jar' => 'JAR源',
        'tvbox_cat' => '猫源',
        'tvbox_cms' => 'CMS',
        'hls_ad_rule' => '去广',
        'danmaku_api' => '弹幕',
        'danmaku_rule' => '弹幕',
        _ => '',
      };

  static String normalize(String raw) {
    final lower = raw.trim().toLowerCase();
    if (allDomains.contains(lower)) return lower;
    return switch (lower) {
      'music' || 'song' => audio,
      'pingshu' || 'podcast' || 'radio' => audiobook,
      'book' || 'read' => novel,
      'manga' => comic,
      'netdisk' || 'utility' => tool,
      _ => video,
    };
  }

  static String inferDomain({
    String explicitDomain = '',
    required String kind,
    String group = '',
    List<String> roles = const [],
  }) {
    if (explicitDomain.trim().isNotEmpty) return normalize(explicitDomain);
    if (audioKinds.contains(kind)) return audio;
    if (kind == 'audiobook_source') return audiobook;
    if (kind == 'book_source') return novel;
    if (kind == 'comic_source') return comic;
    if (kind == 'webdav' || kind == 'alist' || kind == 'alipan' || kind == 'quark') {
      return tool;
    }
    if (roles.any((r) => r.startsWith('audio-') || r == 'lyrics-provider')) return audio;
    if (roles.contains('audiobook-source')) return audiobook;
    if (roles.contains('novel-source') || roles.contains('book-source')) return novel;
    if (roles.contains('comic-source')) return comic;
    final lowerGroup = group.toLowerCase();
    if (lowerGroup.contains('音乐') || lowerGroup.contains('音源') || lowerGroup.contains('音频')) {
      return audio;
    }
    if (lowerGroup.contains('听书') || lowerGroup.contains('有声') || lowerGroup.contains('评书')) {
      return audiobook;
    }
    if (lowerGroup.contains('小说') || lowerGroup.contains('书源')) return novel;
    if (lowerGroup.contains('漫画')) return comic;
    return video;
  }

  static List<String> inferDefaultRoles(String kind, String domain) {
    switch (kind) {
      case 'audio_custom_script':
        return const ['audio-resolver'];
      case 'audio_discover':
        return const ['audio-discover'];
      case 'audio_api':
        return const ['audio-search', 'audio-resolver'];
      case 'audiobook_source':
        return const ['audiobook-source'];
      case 'book_source':
        return const ['novel-source'];
      case 'comic_source':
        return const ['comic-source'];
      default:
        return domain == audio ? const ['audio-search'] : const [];
    }
  }
}

/// 开源自定义音频 JS 脚本静态元信息摘要
class AudioScriptMetadata {
  final String name;
  final String version;
  final String description;
  final String author;
  final List<String> platforms;
  final bool looksLikeAudioScript;

  const AudioScriptMetadata({
    this.name = '',
    this.version = '',
    this.description = '',
    this.author = '',
    this.platforms = const [],
    this.looksLikeAudioScript = false,
  });

  static AudioScriptMetadata parse(String rawCode) {
    final code = rawCode.trim();
    if (code.isEmpty) return const AudioScriptMetadata();
    String pickTag(String tag) {
      final m = RegExp('@$tag\\s+([^\\r\\n*]+)').firstMatch(code);
      return m?.group(1)?.trim() ?? '';
    }

    final hasLxBridge = code.contains('globalThis.lx') ||
        (code.contains('lx.on(') && code.contains('EVENT_NAMES')) ||
        RegExp(r'\blx\s*\.\s*on\s*\(').hasMatch(code);
    final hasGenericAudioHook =
        code.contains('module.exports') && (code.contains('musicUrl') || code.contains('resolveAudio'));
    final looksAudio = hasLxBridge || hasGenericAudioHook;

    final platforms = <String>[];
    for (final p in const ['kw', 'kg', 'tx', 'wy', 'mg']) {
      if (RegExp("['\"]$p['\"]").hasMatch(code)) platforms.add(p);
    }

    return AudioScriptMetadata(
      name: pickTag('name'),
      version: pickTag('version'),
      description: pickTag('description'),
      author: pickTag('author'),
      platforms: platforms,
      looksLikeAudioScript: looksAudio,
    );
  }
}
