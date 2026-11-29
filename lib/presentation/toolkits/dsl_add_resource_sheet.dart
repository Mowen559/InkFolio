import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/tv_focusable_card.dart';

/// 添加资源弹窗条目定义
class AddResourceOption {
  final String target;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color badgeColor;

  const AddResourceOption({
    required this.target,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.badgeColor,
  });
}

/// 添加资源弹窗分组定义
class AddResourceSection {
  final String title;
  final List<AddResourceOption> items;

  const AddResourceSection({required this.title, required this.items});
}

const List<AddResourceSection> kDslAddResourceSections = [
  AddResourceSection(
    title: '媒体服务器',
    items: [
      AddResourceOption(
        target: 'toolkitConfigEmby',
        title: 'Emby 服务器',
        subtitle: '用账号登录自己的或朋友分享的 Emby',
        icon: Icons.play_arrow_rounded,
        badgeColor: Color(0xFF10B981),
      ),
      AddResourceOption(
        target: 'toolkitConfigFnOs',
        title: '飞牛影视 / Jellyfin',
        subtitle: '飞牛 NAS（fnOS）影视与 Jellyfin 服务器',
        icon: Icons.dns_rounded,
        badgeColor: Color(0xFF3B82F6),
      ),
    ],
  ),
  AddResourceSection(
    title: '组件与刮削',
    items: [
      AddResourceOption(
        target: 'toolkitWidgetHub',
        title: '组件仓库与自定义页面',
        subtitle: '兼容 CapyPlayer / Forward 组件、自定义轮播与片单首页',
        icon: Icons.grid_view_rounded,
        badgeColor: Color(0xFFA855F7),
      ),
      AddResourceOption(
        target: 'toolkitConfigTmdb',
        title: 'TMDB 元数据刮削器',
        subtitle: '配置 API Key 与代理，支持 SxxExx 文件名刮削并赋能组件 Widget.tmdb',
        icon: Icons.search_rounded,
        badgeColor: Color(0xFF3B82F6),
      ),
    ],
  ),
  AddResourceSection(
    title: '影视源与网盘',
    items: [
      AddResourceOption(
        target: 'toolkitConfigTvBox',
        title: 'TVBox 影视源',
        subtitle: '电脑版能用其中的采集站和 Python 站点（jar 站点只有手机能跑）',
        icon: Icons.layers_rounded,
        badgeColor: Color(0xFF2563EB),
      ),
      AddResourceOption(
        target: 'toolkitConfigLive',
        title: '直播频道',
        subtitle: 'M3U / TXT 直播列表地址',
        icon: Icons.sensors_rounded,
        badgeColor: Color(0xFFF59E0B),
      ),
      AddResourceOption(
        target: 'toolkitConfigNetdisk',
        title: '网盘与 WebDAV 挂载',
        subtitle: '接入 WebDAV / AList / 自配阿里云盘与夸克直链解析',
        icon: Icons.cloud_queue_rounded,
        badgeColor: Color(0xFF6366F1),
      ),
    ],
  ),
  AddResourceSection(
    title: '从本地导入',
    items: [
      AddResourceOption(
        target: 'toolkitImportFiles',
        title: '导入文件',
        subtitle: 'py / TVBox 配置 / 直播列表，可多选',
        icon: Icons.insert_drive_file_rounded,
        badgeColor: Color(0xFF6366F1),
      ),
      AddResourceOption(
        target: 'toolkitImportLiveFiles',
        title: '导入直播列表文件',
        subtitle: '本地 M3U / TXT 直播源，可多选',
        icon: Icons.sensors_rounded,
        badgeColor: Color(0xFFF59E0B),
      ),
      AddResourceOption(
        target: 'toolkitImportFolder',
        title: '导入文件夹里的源',
        subtitle: '递归导入文件夹中的 py / json / txt / m3u',
        icon: Icons.folder_rounded,
        badgeColor: Color(0xFFA855F7),
      ),
      AddResourceOption(
        target: 'toolkitImportZip',
        title: '从 ZIP 本地包导入',
        subtitle: '带 jar / py 附件的 TVBox 本地包',
        icon: Icons.folder_zip_rounded,
        badgeColor: Color(0xFF6B7280),
      ),
      AddResourceOption(
        target: 'toolkitImportCatVod',
        title: '导入 CatVod 猫源包',
        subtitle: '选择猫源 index.js 或 .zip 压缩包（桌面 Node Worker 运行）',
        icon: Icons.extension_rounded,
        badgeColor: Color(0xFF14B8A6),
      ),
    ],
  ),
];

/// 影客 / 自由壳居中分组「添加资源」弹窗（支持 TV 遥控器全向 D-Pad 跨组寻焦与无瑕疵圆角卡片）
class DslAddResourceSheet extends StatefulWidget {
  const DslAddResourceSheet({super.key});

  static Future<String?> show(BuildContext context) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const DslAddResourceSheet(),
    );
  }

  @override
  State<DslAddResourceSheet> createState() => _DslAddResourceSheetState();
}

class _DslAddResourceSheetState extends State<DslAddResourceSheet> {
  final FocusNode _closeFocusNode = FocusNode(debugLabel: 'add_res_close');
  late final List<FocusNode> _rowNodes;
  late final List<GlobalKey> _rowKeys;

  int get _totalRows =>
      kDslAddResourceSections.fold<int>(0, (sum, sec) => sum + sec.items.length);

  @override
  void initState() {
    super.initState();
    _rowNodes = List.generate(_totalRows, (i) => FocusNode(debugLabel: 'add_res_$i'));
    _rowKeys = List.generate(_totalRows, (_) => GlobalKey());
  }

  @override
  void dispose() {
    _closeFocusNode.dispose();
    for (final n in _rowNodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _focusRow(int idx) {
    if (idx < 0 || idx >= _rowNodes.length) return;
    _rowNodes[idx].requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _rowKeys[idx].currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.38,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  KeyEventResult _handleModalKey(FocusNode node, KeyEvent event, int flatIdx) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (flatIdx + 1 < _rowNodes.length) {
        _focusRow(flatIdx + 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (flatIdx > 0) {
        _focusRow(flatIdx - 1);
      } else {
        _closeFocusNode.requestFocus();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final sheetBg = isDark ? const Color(0xFF171920) : const Color(0xFFF6F5F0);
    final cardBg = isDark ? const Color(0xFF21242D) : Colors.white;
    final cardBorder = isDark ? Colors.white.withOpacity(0.08) : const Color(0xFFE7E4DC);
    final dividerColor = isDark ? Colors.white.withOpacity(0.07) : const Color(0xFFEEECE5);
    final maxH = MediaQuery.sizeOf(context).height * 0.85;

    var flatCursor = 0;

    return FocusScope(
      autofocus: true,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 500, maxHeight: maxH),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(isDark ? 0.45 : 0.16),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Material(
              color: sheetBg,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: BorderSide(color: cardBorder, width: 0.9),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.black.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 16, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '添加资源',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                        TvFocusable(
                          focusNode: _closeFocusNode,
                          scaleMultiplier: 1.08,
                          borderRadius: BorderRadius.circular(99),
                          showFocusBorder: true,
                          focusBorderColor: accent,
                          onTap: () => Navigator.of(context).pop(),
                          onCustomKeyEvent: (_, event) {
                            if (event is! KeyDownEvent) return KeyEventResult.ignored;
                            if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                                event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                              _focusRow(0);
                              return KeyEventResult.handled;
                            }
                            if (event.logicalKey == LogicalKeyboardKey.escape ||
                                event.logicalKey == LogicalKeyboardKey.goBack) {
                              Navigator.of(context).pop();
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          builder: (_, focused) => Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: focused
                                  ? accent.withOpacity(0.14)
                                  : (isDark ? Colors.white10 : Colors.black.withOpacity(0.06)),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: focused ? accent : theme.hintColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var s = 0; s < kDslAddResourceSections.length; s++) ...[
                            if (s > 0) const SizedBox(height: 16),
                            Padding(
                              padding: const EdgeInsets.only(left: 6, bottom: 8),
                              child: Text(
                                kDslAddResourceSections[s].title,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: theme.hintColor,
                                ),
                              ),
                            ),
                            Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(isDark ? 0.22 : 0.035),
                                    blurRadius: 12,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Material(
                                color: cardBg,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  side: BorderSide(color: cardBorder, width: 0.9),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: [
                                    for (var i = 0; i < kDslAddResourceSections[s].items.length; i++) ...[
                                      if (i > 0) Divider(height: 1, indent: 60, endIndent: 16, color: dividerColor),
                                      _buildRow(context, theme, kDslAddResourceSections[s].items[i], flatCursor++),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRow(BuildContext context, ThemeData theme, AddResourceOption opt, int flatIdx) {
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    return KeyedSubtree(
      key: _rowKeys[flatIdx],
      child: TvFocusable(
        focusNode: _rowNodes[flatIdx],
        autoFocus: flatIdx == 0,
        scaleMultiplier: 1.0,
        showFocusBorder: false,
        showFocusShadow: false,
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).pop(opt.target),
        onCustomKeyEvent: (node, event) => _handleModalKey(node, event, flatIdx),
        builder: (_, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: focused ? accent.withOpacity(isDark ? 0.20 : 0.09) : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused ? accent : Colors.transparent,
              width: 1.8,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: opt.badgeColor, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(opt.icon, size: 17, color: Colors.white),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      opt.title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: focused ? FontWeight.w700 : FontWeight.w600,
                        color: focused ? accent : theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      opt.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: focused ? accent : theme.hintColor,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
