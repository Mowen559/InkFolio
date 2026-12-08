import 'dart:async';
import 'package:flutter/material.dart';
import '../../components/tv_focus_reveal.dart';
import 'tv_settings_panel.dart';

typedef TvSettingAction = FutureOr<void> Function();

class TvSettingEntry {
  final String id, title, hint;
  final String Function()? value;
  final bool Function()? isSelected, isEnabled;
  final TvSettingAction? onActivate;
  final FutureOr<void> Function(int direction)? onStep;
  const TvSettingEntry(
      {required this.id,
      required this.title,
      this.hint = '',
      this.value,
      this.isSelected,
      this.isEnabled,
      this.onActivate,
      this.onStep});
  bool get enabled => (isEnabled?.call() ?? true) && (onActivate != null || onStep != null);
}

class TvSettingGroup {
  final String title;
  final List<TvSettingEntry> entries;
  const TvSettingGroup(this.title, this.entries);
}

class TvSettingsMemory {
  int category = 0;
  String? focusedEntry;
  final rows = <int, int>{};
}

Future<void> showTvSettings(BuildContext context,
    {required String title,
    required List<TvSettingGroup> groups,
    TvSettingsMemory? memory,
    bool focusSelected = false,
    bool closeOnActivate = false,
    bool Function()? canApply}) async {
  final opener = FocusManager.instance.primaryFocus;
  await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => TvSettingsPanel(
          title: title,
          groups: groups,
          memory: memory ?? TvSettingsMemory(),
          focusSelected: focusSelected,
          closeOnActivate: closeOnActivate,
          canApply: canApply));
  if (!context.mounted || opener?.context == null || ModalRoute.of(opener!.context!)?.isCurrent == false) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (context.mounted && opener.context != null) {
      TvFocusReveal.request(opener, intent: TvFocusIntent.restore);
    }
  });
}
