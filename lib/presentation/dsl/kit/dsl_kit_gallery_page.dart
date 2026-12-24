import 'package:flutter/material.dart';
import '../../../core/theme/dcskin_models.dart';
import '../../../core/theme/deep_skin_palettes.dart';
import '../../../core/theme/local_skin_library_service.dart';
import '../../theme/deep_ui_primitives.dart';
import '../../theme/deep_ui_tokens.dart';
import 'dsl_kit_archetype_scope.dart';
import 'dsl_kit_oss_showcase.dart';
import 'gallery/gallery_container_sections.dart';
import 'gallery/gallery_interaction_sections.dart';
import 'gallery/gallery_media_sections.dart';
import 'gallery/gallery_nav_sections.dart';
import 'gallery/gallery_registry.dart';

/// Flutter 通用组件库画廊（真实皮肤实时驱动 · 4 大组 12 小类 + 独立开源对照页签）。
class DslKitGalleryPage extends StatefulWidget {
  const DslKitGalleryPage({super.key});

  @override
  State<DslKitGalleryPage> createState() => _DslKitGalleryPageState();
}

class _DslKitGalleryPageState extends State<DslKitGalleryPage> {
  String _selectedSkin = 'host';
  Brightness? _brightnessOverride;
  String _primaryTab = 'components';
  String _selectedGroup = 'all';
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final hostBrightness = Theme.of(context).brightness;
    final effectiveBrightness = _brightnessOverride ?? hostBrightness;
    final customPkg = _findInstalledPkg(_selectedSkin);
    final (theme, tokens, canvas) = DslKitArchetypeScope.resolveRealSkin(
      context: context,
      skinId: _selectedSkin,
      brightness: effectiveBrightness,
      customPkg: customPkg,
    );

    final filtered = kGalleryCategories.where((spec) {
      if (_selectedGroup != 'all' && spec.group.id != _selectedGroup) return false;
      return spec.matches(_query);
    }).toList(growable: false);

    return Theme(
      data: theme,
      child: DecoratedBox(
        decoration: canvas,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            title: const Text('Flutter 通用 DSL 组件库'),
            backgroundColor: tokens.surface.withOpacity(tokens.liquidGlass ? 0.80 : 1.0),
            foregroundColor: tokens.textPrimary,
            elevation: 0,
            actions: [
              IconButton(
                tooltip: effectiveBrightness == Brightness.dark ? '切换亮色预览' : '切换暗色预览',
                icon: Icon(
                  effectiveBrightness == Brightness.dark
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                ),
                onPressed: () => setState(() {
                  _brightnessOverride = effectiveBrightness == Brightness.dark
                      ? Brightness.light
                      : Brightness.dark;
                }),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              _buildSkinStrip(tokens),
              const SizedBox(height: 12),
              _buildPrimaryTabBar(tokens),
              const SizedBox(height: 12),
              if (_primaryTab == 'oss')
                _sectionCard(
                  tokens,
                  title: '已装包开源组件库 · 原厂实时渲染',
                  subtitle: '独立对照区（shadcn_ui / forui / fluent_ui / macos_ui）',
                  child: const DslKitOssShowcase(),
                )
              else ...[
                _buildFilterControls(tokens),
                const SizedBox(height: 14),
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Center(
                      child: Text('未找到匹配「$_query」的组件分类', style: DeepTypography.body(tokens)),
                    ),
                  )
                else
                  for (final spec in filtered)
                    _buildCategorySection(context, tokens, spec),
              ],
            ],
          ),
        ),
      ),
    );
  }

  DcSkinPackage? _findInstalledPkg(String id) {
    if (!id.startsWith('lib:')) return null;
    final targetId = id.substring(4);
    for (final entry in LocalSkinLibraryService.instance.entries) {
      if (entry.id == targetId) return entry.pkg;
    }
    return null;
  }

  Widget _buildSkinStrip(DeepUiTokens t) {
    final curated = DeepSkinPalettes.seasonalPalettes;
    final installed = LocalSkinLibraryService.instance.entries;
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          SharedStatusPill(
            label: '跟随当前',
            filled: _selectedSkin == 'host',
            color: _selectedSkin == 'host' ? t.accent : t.textSecondary,
            onTap: () => setState(() => _selectedSkin = 'host'),
          ),
          for (final p in curated) ...[
            const SizedBox(width: 8),
            SharedStatusPill(
              label: p.label,
              filled: _selectedSkin == p.id,
              color: _selectedSkin == p.id ? p.toneFor(t.brightness).primary : t.textSecondary,
              onTap: () => setState(() => _selectedSkin = p.id),
            ),
          ],
          for (final entry in installed) ...[
            const SizedBox(width: 8),
            SharedStatusPill(
              label: entry.pkg.name,
              filled: _selectedSkin == 'lib:${entry.id}',
              color: _selectedSkin == 'lib:${entry.id}' ? entry.pkg.primaryColor : t.textSecondary,
              onTap: () => setState(() => _selectedSkin = 'lib:${entry.id}'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPrimaryTabBar(DeepUiTokens t) {
    return Row(
      children: [
        _tabButton(t, 'components', '组件分类 (12)'),
        const SizedBox(width: 8),
        _tabButton(t, 'oss', '开源对照'),
      ],
    );
  }

  Widget _tabButton(DeepUiTokens t, String id, String label) {
    final active = _primaryTab == id;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(t.radiusCard),
        onTap: () => setState(() => _primaryTab = id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? t.accentSoft : t.surface,
            borderRadius: BorderRadius.circular(t.radiusCard),
            border: Border.all(
              color: active ? t.accent : t.borderSubtle,
              width: active ? 1.4 : 0.85,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? t.accent : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterControls(DeepUiTokens t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: Icon(Icons.search_rounded, size: 18, color: t.textMuted),
            hintText: '搜索分类或 DSL 类型（如 海报 / FilterBar / 弹窗）',
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            SharedStatusPill(
              label: '全部 (12)',
              filled: _selectedGroup == 'all',
              color: _selectedGroup == 'all' ? t.accent : t.textSecondary,
              onTap: () => setState(() => _selectedGroup = 'all'),
            ),
            for (final group in GalleryGroup.values)
              SharedStatusPill(
                label: group.label,
                filled: _selectedGroup == group.id,
                color: _selectedGroup == group.id ? t.accent : t.textSecondary,
                onTap: () => setState(() => _selectedGroup = group.id),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildCategorySection(
    BuildContext context,
    DeepUiTokens tokens,
    GalleryCategorySpec spec,
  ) {
    final body = switch (spec.id) {
      'poster' => GalleryMediaSections.buildPosterSection(tokens),
      'list' => GalleryMediaSections.buildListSection(tokens),
      'media-detail' => GalleryMediaSections.buildMediaDetailSection(tokens),
      'filter-bar' || 'nav-frame' => GalleryNavSections(categoryId: spec.id, tokens: tokens),
      'button' || 'selection' || 'form-input' || 'slider-progress' =>
        GalleryInteractionSections(categoryId: spec.id, tokens: tokens),
      _ => GalleryContainerSections.buildSection(context, spec.id, tokens),
    };
    return _sectionCard(
      tokens,
      title: '${spec.group.label} · ${spec.label}',
      subtitle: '${spec.platforms}  |  DSL: ${spec.dslTypes}',
      icon: spec.icon,
      child: body,
    );
  }

  Widget _sectionCard(
    DeepUiTokens tokens, {
    required String title,
    required String subtitle,
    IconData? icon,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          border: Border.all(color: tokens.borderSubtle, width: 0.85),
          boxShadow: [
            BoxShadow(
              color: tokens.shadowColor,
              blurRadius: tokens.shadowCardBlur,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 17, color: tokens.accent),
                  const SizedBox(width: 7),
                ],
                Expanded(
                  child: Text(title, style: DeepTypography.title(tokens, size: 15)),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(subtitle, style: DeepTypography.caption(tokens, size: 11.2)),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
