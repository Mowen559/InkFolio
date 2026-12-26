// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source of truth: packages/deep-page-dsl/src/oss-widgets-manifest.json
// Run `npm run sync:oss-widgets` after modifying the manifest.

import 'package:fluent_ui/fluent_ui.dart' as fl;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

typedef DslOssWidgetBuilder = Widget Function(
  Map<String, dynamic> props,
  dynamic bound,
  VoidCallback? onClick,
  void Function(dynamic value)? onChange,
);

class DslOssWidgetRegistry {
  DslOssWidgetRegistry._();

  static String _str(Map<String, dynamic> p, String k, String fb) => p[k] == null ? fb : '${p[k]}';
  static bool _bool(Map<String, dynamic> p, String k, bool fb) => p[k] is bool ? p[k] as bool : (p[k] == null ? fb : '${p[k]}' == 'true');
  static double _toDouble(dynamic v, double fb) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? fb);
  static double _num(Map<String, dynamic> p, String k, double fb) => _toDouble(p[k], fb);

  static const Map<String, String> _libraryByType = {
    'oss:shadcn:ShadButton': 'shadcn',
    'oss:shadcn:ShadBadge': 'shadcn',
    'oss:shadcn:ShadInput': 'shadcn',
    'oss:shadcn:ShadSwitch': 'shadcn',
    'oss:shadcn:ShadCheckbox': 'shadcn',
    'oss:shadcn:ShadSlider': 'shadcn',
    'oss:shadcn:ShadProgress': 'shadcn',
    'oss:shadcn:ShadAlert': 'shadcn',
    'oss:forui:FButton': 'forui',
    'oss:forui:FBadge': 'forui',
    'oss:forui:FTextField': 'forui',
    'oss:forui:FSwitch': 'forui',
    'oss:forui:FCheckbox': 'forui',
    'oss:forui:FCard': 'forui',
    'oss:forui:FAlert': 'forui',
    'oss:fluent:FilledButton': 'fluent',
    'oss:fluent:Button': 'fluent',
    'oss:fluent:HyperlinkButton': 'fluent',
    'oss:fluent:TextBox': 'fluent',
    'oss:fluent:ToggleSwitch': 'fluent',
    'oss:fluent:Checkbox': 'fluent',
    'oss:fluent:Slider': 'fluent',
    'oss:fluent:ProgressBar': 'fluent',
    'oss:fluent:InfoBar': 'fluent',
    'oss:cupertino:CupertinoButton': 'cupertino',
    'oss:cupertino:CupertinoTextField': 'cupertino',
    'oss:cupertino:CupertinoSwitch': 'cupertino',
    'oss:cupertino:CupertinoSlider': 'cupertino',
    'oss:cupertino:CupertinoActivityIndicator': 'cupertino',
  };

  static final Map<String, DslOssWidgetBuilder> _builders = {
    'oss:shadcn:ShadButton': (props, bound, onClick, onChange) {
      final variant = _str(props, 'variant', '');
      final enabled = _bool(props, 'enabled', true);
      final label = Text(_str(props, 'label', 'Button'));
            final tap = enabled ? onClick : null;
            return switch (variant) {
              'secondary' => ShadButton.secondary(onPressed: tap, child: label),
              'outline' => ShadButton.outline(onPressed: tap, child: label),
              'ghost' => ShadButton.ghost(onPressed: tap, child: label),
              'destructive' => ShadButton.destructive(onPressed: tap, child: label),
              _ => ShadButton(onPressed: tap, child: label),
            };
    },
    'oss:shadcn:ShadBadge': (props, bound, onClick, onChange) {
      final variant = _str(props, 'variant', '');
      final label = Text(_str(props, 'label', 'Badge'));
            return switch (variant) {
              'secondary' => ShadBadge.secondary(child: label),
              'outline' => ShadBadge.outline(child: label),
              'destructive' => ShadBadge.destructive(child: label),
              _ => ShadBadge(child: label),
            };
    },
    'oss:shadcn:ShadInput': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final ph = _str(props, 'placeholder', '');
            return ShadInput(
              initialValue: _str(props, 'initialValue', bound?.toString() ?? ''),
              placeholder: ph.isEmpty ? null : Text(ph),
              obscureText: _bool(props, 'obscureText', false),
              enabled: enabled,
              onChanged: onChange,
            );
    },
    'oss:shadcn:ShadSwitch': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final lbl = _str(props, 'label', '');
            final sub = _str(props, 'sublabel', '');
            return ShadSwitch(
              value: _bool(props, 'value', bound == true),
              enabled: enabled,
              onChanged: onChange,
              label: lbl.isEmpty ? null : Text(lbl),
              sublabel: sub.isEmpty ? null : Text(sub),
            );
    },
    'oss:shadcn:ShadCheckbox': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final lbl = _str(props, 'label', '');
            final sub = _str(props, 'sublabel', '');
            return ShadCheckbox(
              value: _bool(props, 'value', bound == true),
              enabled: enabled,
              onChanged: onChange,
              label: lbl.isEmpty ? null : Text(lbl),
              sublabel: sub.isEmpty ? null : Text(sub),
            );
    },
    'oss:shadcn:ShadSlider': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return ShadSlider(
              initialValue: _num(props, 'value', _toDouble(bound, 0.5)),
              min: _num(props, 'min', 0.0),
              max: _num(props, 'max', 1.0),
              enabled: enabled,
              onChanged: onChange,
            );
    },
    'oss:shadcn:ShadProgress': (props, bound, onClick, onChange) {
      return ShadProgress(value: _num(props, 'value', _toDouble(bound, 0.0)).clamp(0.0, 1.0));
    },
    'oss:shadcn:ShadAlert': (props, bound, onClick, onChange) {
      final variant = _str(props, 'variant', '');
      final t = Text(_str(props, 'title', ''));
            final d = Text(_str(props, 'description', ''));
            return variant == 'destructive'
                ? ShadAlert.destructive(iconSrc: LucideIcons.info, title: t, description: d)
                : ShadAlert(iconSrc: LucideIcons.info, title: t, description: d);
    },
    'oss:forui:FButton': (props, bound, onClick, onChange) {
      final variant = _str(props, 'variant', '');
      final enabled = _bool(props, 'enabled', true);
      final label = Text(_str(props, 'label', 'Button'));
            final style = switch (variant) {
              'secondary' => FButtonStyle.secondary,
              'outline' => FButtonStyle.outline,
              'ghost' => FButtonStyle.ghost,
              'destructive' => FButtonStyle.destructive,
              _ => FButtonStyle.primary,
            };
            return FButton(style: style, onPress: enabled ? onClick : null, label: label);
    },
    'oss:forui:FBadge': (props, bound, onClick, onChange) {
      final variant = _str(props, 'variant', '');
      final label = Text(_str(props, 'label', 'Badge'));
            final style = switch (variant) {
              'secondary' => FBadgeStyle.secondary,
              'outline' => FBadgeStyle.outline,
              'destructive' => FBadgeStyle.destructive,
              _ => FBadgeStyle.primary,
            };
            return FBadge(style: style, label: label);
    },
    'oss:forui:FTextField': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final lbl = _str(props, 'label', '');
            return FTextField(
              hint: _str(props, 'hint', ''),
              label: lbl.isEmpty ? null : Text(lbl),
              enabled: enabled,
              onChange: onChange,
            );
    },
    'oss:forui:FSwitch': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final lbl = _str(props, 'label', '');
            return FSwitch(
              value: _bool(props, 'value', bound == true),
              enabled: enabled,
              onChange: onChange,
              label: lbl.isEmpty ? null : Text(lbl),
            );
    },
    'oss:forui:FCheckbox': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final lbl = _str(props, 'label', '');
            return FCheckbox(
              value: _bool(props, 'value', bound == true),
              enabled: enabled,
              onChange: onChange,
              label: lbl.isEmpty ? null : Text(lbl),
            );
    },
    'oss:forui:FCard': (props, bound, onClick, onChange) {
      return FCard(
              title: Text(_str(props, 'title', '')),
              subtitle: Text(_str(props, 'subtitle', '')),
            );
    },
    'oss:forui:FAlert': (props, bound, onClick, onChange) {
      final variant = _str(props, 'variant', '');
      final style = variant == 'destructive' ? FAlertStyle.destructive : FAlertStyle.primary;
            return FAlert(
              style: style,
              title: Text(_str(props, 'title', '')),
              subtitle: Text(_str(props, 'subtitle', '')),
            );
    },
    'oss:fluent:FilledButton': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return fl.FilledButton(onPressed: enabled ? onClick : null, child: Text(_str(props, 'label', 'Button')));
    },
    'oss:fluent:Button': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return fl.Button(onPressed: enabled ? onClick : null, child: Text(_str(props, 'label', 'Button')));
    },
    'oss:fluent:HyperlinkButton': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return fl.HyperlinkButton(onPressed: enabled ? onClick : null, child: Text(_str(props, 'label', 'Link')));
    },
    'oss:fluent:TextBox': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return fl.TextBox(placeholder: _str(props, 'placeholder', ''), enabled: enabled, onChanged: onChange);
    },
    'oss:fluent:ToggleSwitch': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final txt = _str(props, 'content', '');
            return fl.ToggleSwitch(
              checked: _bool(props, 'checked', _bool(props, 'value', bound == true)),
              onChanged: enabled ? onChange : null,
              content: txt.isEmpty ? null : Text(txt),
            );
    },
    'oss:fluent:Checkbox': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      final txt = _str(props, 'content', '');
            return fl.Checkbox(
              checked: _bool(props, 'checked', _bool(props, 'value', bound == true)),
              onChanged: enabled ? (v) => onChange?.call(v == true) : null,
              content: txt.isEmpty ? null : Text(txt),
            );
    },
    'oss:fluent:Slider': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return fl.Slider(
              value: _num(props, 'value', _toDouble(bound, 0.0)),
              min: _num(props, 'min', 0.0),
              max: _num(props, 'max', 100.0),
              onChanged: enabled ? onChange : null,
            );
    },
    'oss:fluent:ProgressBar': (props, bound, onClick, onChange) {
      final raw = props['value'] ?? bound;
            return fl.ProgressBar(value: raw == null ? null : _toDouble(raw, 0.0).clamp(0.0, 100.0));
    },
    'oss:fluent:InfoBar': (props, bound, onClick, onChange) {
      return fl.InfoBar(
              title: Text(_str(props, 'title', '')),
              content: Text(_str(props, 'content', '')),
              severity: switch (_str(props, 'severity', 'info')) {
              'warning' => fl.InfoBarSeverity.warning,
              'error' => fl.InfoBarSeverity.error,
              'success' => fl.InfoBarSeverity.success,
              _ => fl.InfoBarSeverity.info,
            },
            );
    },
    'oss:cupertino:CupertinoButton': (props, bound, onClick, onChange) {
      final variant = _str(props, 'variant', '');
      final enabled = _bool(props, 'enabled', true);
      final child = Text(_str(props, 'label', 'Button'));
            final tap = enabled ? onClick : null;
            return variant == 'filled'
                ? CupertinoButton.filled(onPressed: tap, child: child)
                : CupertinoButton(onPressed: tap, child: child);
    },
    'oss:cupertino:CupertinoTextField': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return CupertinoTextField(
              placeholder: _str(props, 'placeholder', ''),
              enabled: enabled,
              onChanged: onChange,
            );
    },
    'oss:cupertino:CupertinoSwitch': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return CupertinoSwitch(
              value: _bool(props, 'value', bound == true),
              onChanged: enabled ? onChange : null,
            );
    },
    'oss:cupertino:CupertinoSlider': (props, bound, onClick, onChange) {
      final enabled = _bool(props, 'enabled', true);
      return CupertinoSlider(
              value: _num(props, 'value', _toDouble(bound, 0.5)),
              min: _num(props, 'min', 0.0),
              max: _num(props, 'max', 1.0),
              onChanged: enabled ? onChange : null,
            );
    },
    'oss:cupertino:CupertinoActivityIndicator': (props, bound, onClick, onChange) {
      return CupertinoActivityIndicator(
              radius: _num(props, 'radius', 10.0),
              animating: _bool(props, 'animating', true),
            );
    },
  };

  static bool isRegistered(String type) => _builders.containsKey(type);

  static Widget build({
    required BuildContext context,
    required String type,
    required Map<String, dynamic> props,
    dynamic bound,
    VoidCallback? onClick,
    void Function(dynamic value)? onChange,
  }) {
    final builder = _builders[type];
    if (builder == null) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Text('未注册的开源组件: $type', style: Theme.of(context).textTheme.bodySmall),
      );
    }
    final rawTheme = _str(props, 'theme', 'auto').toLowerCase();
    final isDark = rawTheme == 'dark' ? true : (rawTheme == 'light' ? false : Theme.of(context).brightness == Brightness.dark);
    final core = builder(props, bound, onClick, onChange);
    final lib = _libraryByType[type];
    return switch (lib) {
      'shadcn' => ShadTheme(
          data: isDark
              ? ShadThemeData(brightness: Brightness.dark, colorScheme: const ShadZincColorScheme.dark())
              : ShadThemeData(brightness: Brightness.light, colorScheme: const ShadZincColorScheme.light()),
          child: core,
        ),
      'forui' => FTheme(
          data: isDark ? FThemes.zinc.dark : FThemes.zinc.light,
          child: core,
        ),
      'fluent' => Localizations.override(
          context: context,
          delegates: const [fl.FluentLocalizations.delegate],
          child: fl.FluentTheme(
            data: fl.FluentThemeData(brightness: isDark ? Brightness.dark : Brightness.light, accentColor: fl.Colors.blue),
            child: core,
          ),
        ),
      'cupertino' => CupertinoTheme(
          data: CupertinoThemeData(brightness: isDark ? Brightness.dark : Brightness.light, primaryColor: CupertinoColors.activeBlue),
          child: core,
        ),
      _ => core,
    };
  }
}
