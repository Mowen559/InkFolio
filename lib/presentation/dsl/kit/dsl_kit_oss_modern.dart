import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// 真实 `shadcn_ui`（0.16.3）组件展厅 — 运行在独立 [ShadTheme] 作用域中，完全隔离宿主主题。
class DslShadcnShowcasePane extends StatefulWidget {
  final bool dark;
  const DslShadcnShowcasePane({super.key, this.dark = true});

  @override
  State<DslShadcnShowcasePane> createState() => _DslShadcnShowcasePaneState();
}

class _DslShadcnShowcasePaneState extends State<DslShadcnShowcasePane> {
  bool _switchVal = true;
  bool _checkVal = true;
  double _sliderVal = 0.65;

  @override
  Widget build(BuildContext context) {
    final data = widget.dark
        ? ShadThemeData(brightness: Brightness.dark, colorScheme: const ShadZincColorScheme.dark())
        : ShadThemeData(brightness: Brightness.light, colorScheme: const ShadZincColorScheme.light());
    return ShadTheme(
      data: data,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: data.colorScheme.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: data.colorScheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('shadcn_ui · 原生组件实渲染', style: data.textTheme.h4.copyWith(color: data.colorScheme.foreground)),
            const SizedBox(height: 4),
            Text('独立 ShadTheme 作用域 · 不受宿主当前皮肤影响', style: data.textTheme.muted),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                ShadButton(onPressed: () {}, child: const Text('Primary')),
                ShadButton.secondary(onPressed: () {}, child: const Text('Secondary')),
                ShadButton.outline(onPressed: () {}, child: const Text('Outline')),
                ShadButton.ghost(onPressed: () {}, child: const Text('Ghost')),
                ShadButton.destructive(onPressed: () {}, child: const Text('Destructive')),
              ],
            ),
            const SizedBox(height: 16),
            const Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ShadBadge(child: Text('Default')),
                ShadBadge.secondary(child: Text('Secondary')),
                ShadBadge.outline(child: Text('Outline')),
                ShadBadge.destructive(child: Text('Alert')),
              ],
            ),
            const SizedBox(height: 16),
            const ShadInput(placeholder: Text('ShadInput 原生输入框...')),
            const SizedBox(height: 14),
            Wrap(
              spacing: 20,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ShadSwitch(
                  value: _switchVal,
                  onChanged: (v) => setState(() => _switchVal = v),
                  label: const Text('ShadSwitch 开关'),
                ),
                ShadCheckbox(
                  value: _checkVal,
                  onChanged: (v) => setState(() => _checkVal = v),
                  label: const Text('ShadCheckbox 多选'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ShadSlider(
              initialValue: _sliderVal,
              onChanged: (v) => setState(() => _sliderVal = v),
            ),
            const SizedBox(height: 14),
            const ShadProgress(value: 0.72),
            const SizedBox(height: 14),
            const ShadAlert(
              iconSrc: LucideIcons.info,
              title: Text('ShadAlert 提示横幅'),
              description: Text('此区块所有控件均来自 package:shadcn_ui 原厂组件。'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 真实 `forui`（0.7.0）组件展厅 — 运行在独立 [FTheme] 作用域中，完全隔离宿主主题。
class DslForuiShowcasePane extends StatefulWidget {
  final bool dark;
  const DslForuiShowcasePane({super.key, this.dark = true});

  @override
  State<DslForuiShowcasePane> createState() => _DslForuiShowcasePaneState();
}

class _DslForuiShowcasePaneState extends State<DslForuiShowcasePane> {
  bool _switchVal = true;
  bool _checkVal = true;

  @override
  Widget build(BuildContext context) {
    final data = widget.dark ? FThemes.zinc.dark : FThemes.zinc.light;
    return FTheme(
      data: data,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: data.colorScheme.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: data.colorScheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('forui · 原生组件实渲染', style: data.typography.lg.copyWith(fontWeight: FontWeight.w700, color: data.colorScheme.foreground)),
            const SizedBox(height: 4),
            Text('独立 FTheme 作用域 · 不受宿主当前皮肤影响', style: data.typography.xs.copyWith(color: data.colorScheme.mutedForeground)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FButton(onPress: () {}, label: const Text('Primary')),
                FButton(style: FButtonStyle.secondary, onPress: () {}, label: const Text('Secondary')),
                FButton(style: FButtonStyle.outline, onPress: () {}, label: const Text('Outline')),
                FButton(style: FButtonStyle.ghost, onPress: () {}, label: const Text('Ghost')),
                FButton(style: FButtonStyle.destructive, onPress: () {}, label: const Text('Destructive')),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FBadge(label: const Text('Default')),
                FBadge(style: FBadgeStyle.secondary, label: const Text('Secondary')),
                FBadge(style: FBadgeStyle.outline, label: const Text('Outline')),
                FBadge(style: FBadgeStyle.destructive, label: const Text('Destructive')),
              ],
            ),
            const SizedBox(height: 16),
            const FTextField(hint: 'FTextField 原生输入框...'),
            const SizedBox(height: 14),
            Wrap(
              spacing: 24,
              runSpacing: 12,
              children: [
                FSwitch(
                  value: _switchVal,
                  onChange: (v) => setState(() => _switchVal = v),
                  label: const Text('FSwitch 开关'),
                ),
                FCheckbox(
                  value: _checkVal,
                  onChange: (v) => setState(() => _checkVal = v),
                  label: const Text('FCheckbox 多选'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            FCard(
              title: const Text('FCard 原生卡片'),
              subtitle: const Text('由 package:forui 独立主题域渲染，边框与字阶完全独立。'),
            ),
            const SizedBox(height: 14),
            FAlert(
              title: const Text('FAlert 提示横幅'),
              subtitle: const Text('零 HTML 依赖，纯 Flutter 高质感原厂设计系统。'),
            ),
          ],
        ),
      ),
    );
  }
}
