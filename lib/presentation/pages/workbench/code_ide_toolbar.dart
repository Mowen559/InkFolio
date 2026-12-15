import 'package:flutter/material.dart';
import '../../../core/guide/feature_guide_anchor_registry.dart';
import '../../../core/workbench/code_environment_config.dart';
import '../../../core/workbench/code_language.dart';
import '../../components/tv_focusable_card.dart';
import 'code_ide_panels.dart';

/// IDEA New UI 顶部主工具栏（桌面单行精简工具栏 + 手机双层防溢出适配）
class IdeaTopMainToolbar extends StatelessWidget {
  final CodeLanguage selectedLang;
  final ToolchainProbeResult? probe;
  final bool running;
  final bool sidebarOpen;
  final bool isCompact;
  final VoidCallback onToggleSidebar;
  final ValueChanged<CodeLanguage> onSelectLanguage;
  final VoidCallback onRun;
  final VoidCallback onOpenEnvConfig;
  final VoidCallback? onOpenImport;
  final VoidCallback? onOpenMarket;

  const IdeaTopMainToolbar({
    super.key,
    required this.selectedLang,
    required this.probe,
    required this.running,
    required this.sidebarOpen,
    required this.isCompact,
    required this.onToggleSidebar,
    required this.onSelectLanguage,
    required this.onRun,
    required this.onOpenEnvConfig,
    this.onOpenImport,
    this.onOpenMarket,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: IdeaPalette.panelBg,
        border: Border(bottom: BorderSide(color: IdeaPalette.border, width: 1)),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 10 : 12,
        vertical: isCompact ? 7 : 6,
      ),
      child: isCompact ? _buildPhoneLayout() : _buildDesktopLayout(),
    );
  }

  Widget _buildDesktopLayout() {
    return Row(
      children: [
        IdeaIconAction(
          icon: sidebarOpen ? Icons.folder_open_rounded : Icons.folder_outlined,
          active: sidebarOpen,
          tooltip: '切换项目文件树',
          onTap: onToggleSidebar,
        ),
        const SizedBox(width: 10),
        const Icon(Icons.terminal_rounded, size: 16, color: IdeaPalette.accentBlue),
        const SizedBox(width: 6),
        const Text(
          '代码编译工作台',
          style: TextStyle(
            color: IdeaPalette.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 12),
        _RunConfigPill(selectedLang: selectedLang, probe: probe, onTap: onOpenEnvConfig),
        const SizedBox(width: 8),
        _RunButton(running: running, onRun: onRun, compact: false),
        const Spacer(),
        _IdeaPillButton(
          icon: Icons.tune_rounded,
          label: '环境配置',
          onTap: onOpenEnvConfig,
        ),
        if (onOpenImport != null) ...[
          const SizedBox(width: 8),
          FeatureGuideAnchor(
            anchorId: FeatureGuideAnchors.workbenchImportBtn,
            child: _IdeaPillButton(
              icon: Icons.upload_file_rounded,
              label: '导入规则/小程序',
              onTap: onOpenImport!,
            ),
          ),
        ],
        if (onOpenMarket != null) ...[
          const SizedBox(width: 8),
          FeatureGuideAnchor(
            anchorId: FeatureGuideAnchors.workbenchMarketBtn,
            child: _IdeaPillButton(
              icon: Icons.storefront_outlined,
              label: '规则市场',
              onTap: onOpenMarket!,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPhoneLayout() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IdeaIconAction(
              icon: sidebarOpen ? Icons.folder_open_rounded : Icons.folder_outlined,
              active: sidebarOpen,
              tooltip: '项目文件',
              onTap: onToggleSidebar,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '代码编译工作台',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: IdeaPalette.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _RunButton(running: running, onRun: onRun, compact: true),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 28,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _RunConfigPill(selectedLang: selectedLang, probe: probe, onTap: onOpenEnvConfig),
              const SizedBox(width: 6),
              _IdeaPillButton(
                icon: Icons.tune_rounded,
                label: '环境配置',
                onTap: onOpenEnvConfig,
                dense: true,
              ),
              if (onOpenImport != null) ...[
                const SizedBox(width: 6),
                FeatureGuideAnchor(
                  anchorId: FeatureGuideAnchors.workbenchImportBtn,
                  child: _IdeaPillButton(
                    icon: Icons.upload_file_rounded,
                    label: '导入规则/小程序',
                    onTap: onOpenImport!,
                    dense: true,
                  ),
                ),
              ],
              if (onOpenMarket != null) ...[
                const SizedBox(width: 6),
                FeatureGuideAnchor(
                  anchorId: FeatureGuideAnchors.workbenchMarketBtn,
                  child: _IdeaPillButton(
                    icon: Icons.storefront_outlined,
                    label: '市场',
                    onTap: onOpenMarket!,
                    dense: true,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class IdeaIconAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final double size;

  const IdeaIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.size = 17,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: TvFocusable(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: active ? IdeaPalette.selectedRow : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            icon,
            size: size,
            color: active ? IdeaPalette.textPrimary : IdeaPalette.textMuted,
          ),
        ),
      ),
    );
  }
}

class _RunConfigPill extends StatelessWidget {
  final CodeLanguage selectedLang;
  final ToolchainProbeResult? probe;
  final VoidCallback onTap;

  const _RunConfigPill({
    required this.selectedLang,
    required this.probe,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final (badge, color) = IdeaPalette.langBadge(selectedLang);
    final available = probe?.availableLocally ?? selectedLang.hasEmbeddedMobileRuntime;
    final detail = probe?.versionText.isNotEmpty == true
        ? probe!.versionText
        : (available ? '就绪' : '待配置');

    return TvFocusable(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: IdeaPalette.frameBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: IdeaPalette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              badge,
              style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 6),
            Text(
              selectedLang.label,
              style: const TextStyle(
                color: IdeaPalette.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: available ? IdeaPalette.runGreen : IdeaPalette.warnAmber,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              detail,
              style: const TextStyle(color: IdeaPalette.textMuted, fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _RunButton extends StatelessWidget {
  final bool running;
  final VoidCallback onRun;
  final bool compact;

  const _RunButton({required this.running, required this.onRun, required this.compact});

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(6),
      onTap: running ? null : onRun,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 5),
        decoration: BoxDecoration(
          color: running ? IdeaPalette.runGreen.withOpacity(0.55) : IdeaPalette.runGreen,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (running)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white),
              )
            else
              const Icon(Icons.play_arrow_rounded, size: 15, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              running ? '运行中' : '编译运行',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IdeaPillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool dense;

  const _IdeaPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 3 : 5),
        decoration: BoxDecoration(
          color: IdeaPalette.frameBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: IdeaPalette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: IdeaPalette.textMuted),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                color: IdeaPalette.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
