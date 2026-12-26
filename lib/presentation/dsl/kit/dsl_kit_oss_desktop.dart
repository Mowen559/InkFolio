import 'package:fluent_ui/fluent_ui.dart' as fl;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// 真实 `fluent_ui`（4.9.2 / Windows 11 风）组件展厅 — 独立 [fl.FluentTheme] 作用域。
class DslFluentShowcasePane extends StatefulWidget {
  final bool dark;
  const DslFluentShowcasePane({super.key, this.dark = true});

  @override
  State<DslFluentShowcasePane> createState() => _DslFluentShowcasePaneState();
}

class _DslFluentShowcasePaneState extends State<DslFluentShowcasePane> {
  bool _toggle = true;
  bool _checked = true;
  double _slider = 60;

  @override
  Widget build(BuildContext context) {
    final data = fl.FluentThemeData(
      brightness: widget.dark ? Brightness.dark : Brightness.light,
      accentColor: fl.Colors.blue,
    );
    return Localizations.override(
      context: context,
      delegates: const [fl.FluentLocalizations.delegate],
      child: fl.FluentTheme(
        data: data,
        child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: widget.dark ? const Color(0xFF1F1F1F) : const Color(0xFFF3F3F3),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: widget.dark ? const Color(0xFF3A3A3A) : const Color(0xFFDADADA),
          ),
        ),
        child: DefaultTextStyle(
          style: TextStyle(color: widget.dark ? fl.Colors.white : fl.Colors.black, fontSize: 13.5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'fluent_ui · Windows 11 原生风',
                style: data.typography.subtitle?.copyWith(color: widget.dark ? fl.Colors.white : fl.Colors.black),
              ),
              const SizedBox(height: 4),
              Text(
                '独立 FluentTheme 作用域 · 不受宿主当前皮肤影响',
                style: TextStyle(fontSize: 12, color: widget.dark ? const Color(0xFFA6A6A6) : const Color(0xFF5C5C5C)),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  fl.FilledButton(onPressed: () {}, child: const Text('FilledButton')),
                  fl.Button(onPressed: () {}, child: const Text('Button')),
                  fl.HyperlinkButton(onPressed: () {}, child: const Text('Hyperlink')),
                ],
              ),
              const SizedBox(height: 16),
              const fl.TextBox(placeholder: 'Fluent TextBox 原生输入框...'),
              const SizedBox(height: 14),
              Wrap(
                spacing: 24,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  fl.ToggleSwitch(
                    checked: _toggle,
                    onChanged: (v) => setState(() => _toggle = v),
                    content: const Text('ToggleSwitch'),
                  ),
                  fl.Checkbox(
                    checked: _checked,
                    onChanged: (v) => setState(() => _checked = v == true),
                    content: const Text('Checkbox'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              fl.Slider(
                value: _slider,
                onChanged: (v) => setState(() => _slider = v),
              ),
              const SizedBox(height: 14),
              const fl.ProgressBar(value: 72),
              const SizedBox(height: 14),
              const fl.InfoBar(
                title: Text('Fluent InfoBar'),
                content: Text('原厂 Windows 11 质感组件，运行在独立 FluentTheme 中。'),
                severity: fl.InfoBarSeverity.info,
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

/// macOS 风格展厅（使用 SDK 原生 [CupertinoTheme]，避免 `macos_ui 2.2.0` 在当前 Flutter 版本因 `Color.withValues` 编译失败）。
class DslMacosShowcasePane extends StatefulWidget {
  final bool dark;
  const DslMacosShowcasePane({super.key, this.dark = true});

  @override
  State<DslMacosShowcasePane> createState() => _DslMacosShowcasePaneState();
}

class _DslMacosShowcasePaneState extends State<DslMacosShowcasePane> {
  bool _switchVal = true;
  double _sliderVal = 0.72;

  @override
  Widget build(BuildContext context) {
    final brightness = widget.dark ? Brightness.dark : Brightness.light;
    final data = CupertinoThemeData(
      brightness: brightness,
      primaryColor: CupertinoColors.activeBlue,
    );
    return CupertinoTheme(
      data: data,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: widget.dark ? const Color(0xFF1E1E1E) : const Color(0xFFECECEC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: widget.dark ? const Color(0xFF3E3E40) : const Color(0xFFCFCFCF),
          ),
        ),
        child: DefaultTextStyle(
          style: TextStyle(color: widget.dark ? Colors.white : Colors.black87, fontSize: 13.5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'macOS / Cupertino 原生风',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: widget.dark ? Colors.white : Colors.black87),
              ),
              const SizedBox(height: 4),
              Text(
                '独立 CupertinoTheme 作用域 · 注：macos_ui 2.2.0 需 Flutter 3.27+',
                style: TextStyle(fontSize: 11.5, color: widget.dark ? const Color(0xFFA0A0A5) : const Color(0xFF636366)),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  CupertinoButton.filled(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    borderRadius: BorderRadius.circular(8),
                    onPressed: () {},
                    child: const Text('Primary', style: TextStyle(fontSize: 13)),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    color: widget.dark ? const Color(0xFF323234) : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    onPressed: () {},
                    child: Text('Secondary', style: TextStyle(fontSize: 13, color: widget.dark ? Colors.white : Colors.black87)),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              CupertinoTextField(
                placeholder: 'CupertinoTextField 原生输入框...',
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: widget.dark ? const Color(0xFF2B2B2E) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: widget.dark ? const Color(0xFF45454A) : const Color(0xFFC8C8CC)),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  CupertinoSwitch(value: _switchVal, onChanged: (v) => setState(() => _switchVal = v)),
                  const SizedBox(width: 10),
                  const Text('CupertinoSwitch'),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: CupertinoSlider(value: _sliderVal, onChanged: (v) => setState(() => _sliderVal = v)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
