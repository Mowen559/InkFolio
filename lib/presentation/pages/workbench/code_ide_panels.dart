import 'package:flutter/material.dart';
import '../../../core/workbench/code_environment_config.dart';
import '../../../core/workbench/code_language.dart';
import '../../../core/workbench/code_sandbox_runner.dart';
import '../../components/tv_focusable_card.dart';

/// IDEA New UI 颜色常量表（保证外部无论深浅色主题，工作台始终呈现高对比度 Darcula 视觉层级）
class IdeaPalette {
  IdeaPalette._();
  static const Color frameBg = Color(0xFF1E1F22);
  static const Color panelBg = Color(0xFF2B2D30);
  static const Color headerBg = Color(0xFF2B2D30);
  static const Color border = Color(0xFF393B40);
  static const Color divider = Color(0xFF323438);
  static const Color selectedRow = Color(0xFF2E436E);
  static const Color textPrimary = Color(0xFFDFE1E5);
  static const Color textMuted = Color(0xFF8C8F96);
  static const Color accentBlue = Color(0xFF3574F0);
  static const Color runGreen = Color(0xFF59A869);
  static const Color warnAmber = Color(0xFFF2C55C);
  static const Color errRed = Color(0xFFF75464);

  static (String badge, Color color) langBadge(CodeLanguage lang) => switch (lang) {
        CodeLanguage.javascript => ('JS', const Color(0xFFF7DF1E)),
        CodeLanguage.html => ('H5', const Color(0xFFE34F26)),
        CodeLanguage.python => ('PY', const Color(0xFF3776AB)),
        CodeLanguage.go => ('GO', const Color(0xFF00ADD8)),
        CodeLanguage.java => ('J', const Color(0xFFED8B00)),
      };
}

/// IDEA 左侧 Project 工程文件树面板
class IdeaProjectSidebar extends StatelessWidget {
  final CodeLanguage selectedLang;
  final Map<CodeLanguage, ToolchainProbeResult> probes;
  final ValueChanged<CodeLanguage> onSelectLanguage;

  const IdeaProjectSidebar({
    super.key,
    required this.selectedLang,
    required this.probes,
    required this.onSelectLanguage,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 210,
      decoration: const BoxDecoration(
        color: IdeaPalette.panelBg,
        border: Border(right: BorderSide(color: IdeaPalette.border, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: IdeaPalette.divider, width: 1)),
            ),
            child: const Row(
              children: [
                Text('Project', style: TextStyle(color: IdeaPalette.textPrimary, fontSize: 12, fontWeight: FontWeight.w700)),
                Spacer(),
                Icon(Icons.folder_open_rounded, size: 14, color: IdeaPalette.textMuted),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: IdeaPalette.textMuted),
                      SizedBox(width: 2),
                      Icon(Icons.folder_rounded, size: 14, color: Color(0xFF8C8F96)),
                      SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          'deepcloud-sandbox',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: IdeaPalette.textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 16, right: 6, top: 2, bottom: 4),
                  child: Row(
                    children: [
                      Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: IdeaPalette.textMuted),
                      SizedBox(width: 2),
                      Icon(Icons.folder_rounded, size: 14, color: Color(0xFF59A869)),
                      SizedBox(width: 5),
                      Text('src', style: TextStyle(color: IdeaPalette.textPrimary, fontSize: 12)),
                    ],
                  ),
                ),
                for (final lang in CodeLanguage.values) _buildFileNode(lang),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFileNode(CodeLanguage lang) {
    final active = lang == selectedLang;
    final (badge, color) = IdeaPalette.langBadge(lang);
    final probe = probes[lang];
    final ready = probe?.availableLocally ?? lang.hasEmbeddedMobileRuntime;

    return Padding(
      padding: const EdgeInsets.only(left: 24, bottom: 2),
      child: TvFocusable(
        borderRadius: BorderRadius.circular(6),
        showFocusBorder: false,
        scaleMultiplier: 1.0,
        onTap: () => onSelectLanguage(lang),
        builder: (_, isFocused) => Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: active
                ? IdeaPalette.selectedRow
                : (isFocused ? Colors.white.withOpacity(0.08) : Colors.transparent),
            borderRadius: BorderRadius.circular(6),
            border: isFocused ? Border.all(color: IdeaPalette.accentBlue, width: 1.2) : null,
          ),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 15,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(badge, style: TextStyle(color: color, fontSize: 8.5, fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  lang.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? Colors.white : IdeaPalette.textPrimary,
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: ready ? IdeaPalette.runGreen : IdeaPalette.warnAmber.withOpacity(0.65),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// IDEA 编辑器顶部文件 Tab 标签栏与面包屑路径导航条
class IdeaEditorTabAndBreadcrumb extends StatelessWidget {
  final CodeLanguage selectedLang;
  final ValueChanged<CodeLanguage> onSelectLanguage;
  final VoidCallback onResetTemplate;
  final UndoHistoryController? undoController;
  final bool findBarVisible;
  final VoidCallback? onToggleFindBar;
  final VoidCallback? onFormatCode;
  final VoidCallback? onCopyCode;

  const IdeaEditorTabAndBreadcrumb({
    super.key,
    required this.selectedLang,
    required this.onSelectLanguage,
    required this.onResetTemplate,
    this.undoController,
    this.findBarVisible = false,
    this.onToggleFindBar,
    this.onFormatCode,
    this.onCopyCode,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 36,
          decoration: const BoxDecoration(
            color: IdeaPalette.panelBg,
            border: Border(bottom: BorderSide(color: IdeaPalette.divider, width: 1)),
          ),
          child: Row(
            children: [
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final lang in CodeLanguage.values) _buildTab(lang),
                  ],
                ),
              ),
              TvFocusable(
                borderRadius: BorderRadius.circular(6),
                onTap: onResetTemplate,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.restart_alt_rounded, size: 14, color: IdeaPalette.textMuted),
                      SizedBox(width: 4),
                      Text('重置模板', style: TextStyle(color: IdeaPalette.textMuted, fontSize: 11.5)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: const BoxDecoration(
            color: IdeaPalette.frameBg,
            border: Border(bottom: BorderSide(color: IdeaPalette.divider, width: 0.7)),
          ),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Text('deepcloud-sandbox', style: TextStyle(color: IdeaPalette.textMuted, fontSize: 11)),
                      const Icon(Icons.chevron_right_rounded, size: 14, color: IdeaPalette.textMuted),
                      const Text('src', style: TextStyle(color: IdeaPalette.textMuted, fontSize: 11)),
                      const Icon(Icons.chevron_right_rounded, size: 14, color: IdeaPalette.textMuted),
                      Text(selectedLang.fileName, style: const TextStyle(color: IdeaPalette.textPrimary, fontSize: 11)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              if (undoController != null)
                ValueListenableBuilder<UndoHistoryValue>(
                  valueListenable: undoController!,
                  builder: (_, val, __) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _BreadcrumbAction(
                        icon: Icons.undo_rounded,
                        tooltip: '撤销',
                        enabled: val.canUndo,
                        onTap: undoController!.undo,
                      ),
                      _BreadcrumbAction(
                        icon: Icons.redo_rounded,
                        tooltip: '重做',
                        enabled: val.canRedo,
                        onTap: undoController!.redo,
                      ),
                    ],
                  ),
                ),
              if (onToggleFindBar != null)
                _BreadcrumbAction(
                  icon: findBarVisible ? Icons.search_off_rounded : Icons.search_rounded,
                  tooltip: '查找与替换',
                  active: findBarVisible,
                  onTap: onToggleFindBar!,
                ),
              if (onFormatCode != null)
                _BreadcrumbAction(
                  icon: Icons.auto_fix_high_rounded,
                  tooltip: '格式化代码',
                  onTap: onFormatCode!,
                ),
              if (onCopyCode != null)
                _BreadcrumbAction(
                  icon: Icons.copy_rounded,
                  tooltip: '复制全部代码',
                  onTap: onCopyCode!,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTab(CodeLanguage lang) {
    final active = lang == selectedLang;
    final (badge, color) = IdeaPalette.langBadge(lang);
    return TvFocusable(
      showFocusBorder: false,
      scaleMultiplier: 1.0,
      onTap: () => onSelectLanguage(lang),
      builder: (_, isFocused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active ? IdeaPalette.frameBg : (isFocused ? Colors.white.withOpacity(0.06) : Colors.transparent),
          border: Border(
            right: const BorderSide(color: IdeaPalette.divider, width: 0.8),
            bottom: BorderSide(
              color: active ? IdeaPalette.accentBlue : Colors.transparent,
              width: 2.2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(badge, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w900)),
            const SizedBox(width: 6),
            Text(
              lang.fileName,
              style: TextStyle(
                color: active ? IdeaPalette.textPrimary : IdeaPalette.textMuted,
                fontSize: 12,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// IDEA 底部状态栏（运行状态、光标行列号、编码、语言标识）
class IdeaStatusBar extends StatelessWidget {
  final CodeLanguage selectedLang;
  final ToolchainProbeResult? probe;
  final CodeExecutionResult? lastResult;
  final int line;
  final int column;

  const IdeaStatusBar({
    super.key,
    required this.selectedLang,
    this.probe,
    this.lastResult,
    required this.line,
    required this.column,
  });

  @override
  Widget build(BuildContext context) {
    final res = lastResult;
    final leftStatus = res != null
        ? (res.success
            ? '✓ ${res.engineLabel} · ${res.durationMs}ms (exit ${res.exitCode})'
            : '✖ ${res.engineLabel} · exit ${res.exitCode}')
        : (probe?.diagnosticNote ?? 'Ready');

    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: IdeaPalette.panelBg,
        border: Border(top: BorderSide(color: IdeaPalette.border, width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              leftStatus,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: res == null
                    ? IdeaPalette.textMuted
                    : (res.success ? IdeaPalette.runGreen : IdeaPalette.errRed),
              ),
            ),
          ),
          Text('Ln $line, Col $column', style: const TextStyle(color: IdeaPalette.textMuted, fontSize: 11)),
          const SizedBox(width: 14),
          const Text('UTF-8', style: TextStyle(color: IdeaPalette.textMuted, fontSize: 11)),
          const SizedBox(width: 14),
          Text(selectedLang.label, style: const TextStyle(color: IdeaPalette.textPrimary, fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _BreadcrumbAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool enabled;
  final bool active;

  const _BreadcrumbAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.enabled = true,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = !enabled
        ? IdeaPalette.textMuted.withOpacity(0.35)
        : (active ? IdeaPalette.accentBlue : IdeaPalette.textMuted);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          child: Icon(icon, size: 15, color: color),
        ),
      ),
    );
  }
}
