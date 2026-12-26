import 'package:flutter/material.dart';
import '../../theme/deep_ui_tokens.dart';
import 'dsl_kit_oss_desktop.dart';
import 'dsl_kit_oss_modern.dart';

/// 四大已装包开源 UI 组件库联合展厅（`shadcn_ui` / `forui` / `fluent_ui` / `macos_ui`），
/// 每个展厅均运行在各自原厂 Theme 作用域内，完全不受宿主当前主题影响。
class DslKitOssShowcase extends StatefulWidget {
  final String initialLibrary;
  final bool initialDark;

  const DslKitOssShowcase({
    super.key,
    this.initialLibrary = 'shadcn',
    this.initialDark = true,
  });

  @override
  State<DslKitOssShowcase> createState() => _DslKitOssShowcaseState();
}

class _DslKitOssShowcaseState extends State<DslKitOssShowcase> {
  late String _lib = widget.initialLibrary;
  late bool _dark = widget.initialDark;

  static const _tabs = <({String id, String label})>[
    (id: 'shadcn', label: 'shadcn_ui'),
    (id: 'forui', label: 'forui'),
    (id: 'fluent', label: 'fluent_ui'),
    (id: 'macos', label: 'macos_ui'),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final t in _tabs)
              ChoiceChip(
                selected: _lib == t.id,
                label: Text(t.label),
                onSelected: (_) => setState(() => _lib = t.id),
                selectedColor: tokens.accentSoft,
                labelStyle: TextStyle(
                  fontSize: 12.5,
                  fontWeight: _lib == t.id ? FontWeight.w700 : FontWeight.w500,
                  color: _lib == t.id ? tokens.accent : tokens.textPrimary,
                ),
                side: BorderSide(
                  color: _lib == t.id ? tokens.accent : tokens.borderSubtle,
                  width: 0.9,
                ),
              ),
            IconButton(
              tooltip: _dark ? '切到浅色原厂预览' : '切到深色原厂预览',
              icon: Icon(_dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded, size: 19),
              onPressed: () => setState(() => _dark = !_dark),
            ),
          ],
        ),
        const SizedBox(height: 12),
        switch (_lib) {
          'forui' => DslForuiShowcasePane(dark: _dark),
          'fluent' => DslFluentShowcasePane(dark: _dark),
          'macos' => DslMacosShowcasePane(dark: _dark),
          _ => DslShadcnShowcasePane(dark: _dark),
        },
      ],
    );
  }
}
