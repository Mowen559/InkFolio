/// 海阔视界页面级行为与主题修饰符解析器 (#fullTheme# / #gameTheme# / #noRefresh# 等)
class HikerPageFlags {
  final bool immersiveTheme;
  final bool fullTheme;
  final bool gameTheme;
  final bool readTheme;
  final bool noRefresh;
  final bool noHistory;
  final bool noLoading;
  final bool autoPage;
  final bool hasFypage;
  final bool noPre;

  const HikerPageFlags({
    this.immersiveTheme = false,
    this.fullTheme = false,
    this.gameTheme = false,
    this.readTheme = false,
    this.noRefresh = false,
    this.noHistory = false,
    this.noLoading = false,
    this.autoPage = false,
    this.hasFypage = false,
    this.noPre = false,
  });

  static final RegExp _flagPattern = RegExp(
    r'#(?:immersiveTheme|fullTheme|gameTheme|readTheme|noRefresh|noHistory|noRecordHistory|noLoading|autoPage|page=fypage|noPre|autoCache|isVideo=true|isVideo)(?=#)',
    caseSensitive: false,
  );
  static final RegExp _fypagePattern = RegExp(r'[?&=#]fypage(?=[&#@]|$)', caseSensitive: false);

  /// 从原始 URL 或标题/配置中提取所有海阔页面修饰符
  factory HikerPageFlags.parse(String? rawUrl) {
    final s = (rawUrl ?? '').toLowerCase();
    if (s.isEmpty) return const HikerPageFlags();
    return HikerPageFlags(
      immersiveTheme: s.contains('#immersivetheme#'),
      fullTheme: s.contains('#fulltheme#'),
      gameTheme: s.contains('#gametheme#'),
      readTheme: s.contains('#readtheme#'),
      noRefresh: s.contains('#norefresh#'),
      noHistory: s.contains('#nohistory#') || s.contains('#norecordhistory#'),
      noLoading: s.contains('#noloading#'),
      autoPage: s.contains('#autopage#'),
      hasFypage: s.contains('#page=fypage#') || _fypagePattern.hasMatch(s),
      noPre: s.contains('#nopre#'),
    );
  }

  /// 剥离所有海阔页面修饰符，返回纯净 URL（兼容 `#a#b#` 共享 `#` 分隔符写法）
  static String stripFlags(String rawUrl) {
    final cleaned = rawUrl.replaceAll(_flagPattern, '');
    if (cleaned == rawUrl) return rawUrl.trim();
    return cleaned.replaceFirst(RegExp(r'#(?=$|\?)'), '').trim();
  }

  bool get hideAppBar => fullTheme || gameTheme;
  bool get preferLandscape => gameTheme;
  bool get supportsPagination => autoPage || hasFypage;
}
