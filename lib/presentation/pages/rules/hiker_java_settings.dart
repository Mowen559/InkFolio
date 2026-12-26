import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/config/hiker_java_policy.dart';
import '../../../core/engine/bridge/native_java_host.dart';
import '../../../domain/models/rule.dart';

class HikerJavaSettings extends StatefulWidget {
  const HikerJavaSettings({super.key, this.probe});
  final Future<bool> Function()? probe;
  @override
  State<HikerJavaSettings> createState() => _HikerJavaSettingsState();
}

class _HikerJavaSettingsState extends State<HikerJavaSettings> {
  bool _enabled = false;
  bool _ready = false;
  bool _rhinoReady = false;
  bool _busy = true;
  HikerAndroidRhinoMode _rhinoMode = HikerAndroidRhinoMode.disableRhino;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.probe != null) {
      final results = await Future.wait<dynamic>([
        HikerJavaPolicy.load(),
        HikerJavaPolicy.loadRhinoMode(),
        widget.probe!(),
      ]);
      final ready = results[2] == true;
      if (mounted) {
        setState(() {
          _ready = ready;
          _rhinoReady = ready;
          _enabled = HikerJavaPolicy.enabled;
          _rhinoMode = HikerJavaPolicy.rhinoMode;
          _busy = false;
        });
      }
      return;
    }
    await HikerJavaPolicy.load();
    await HikerJavaPolicy.loadRhinoMode();
    String? root;
    try {
      root = (await getApplicationSupportDirectory()).path;
    } catch (_) {}
    final isAndroid = !kIsWeb && Platform.isAndroid;
    final result = await NativeJavaHost.invoke(
      {'op': 'capabilities'},
      session: 'hiker-java-settings',
      filesDirectory: root,
      enhanced: true,
    );
    await NativeJavaHost.close('hiker-java-settings');
    final val = result['value'];
    final javaHostReady = result['ok'] == true &&
        val is Map &&
        val['nativeJavaEnhancement'] == true;
    final rhinoOk = result['ok'] == true &&
        val is Map &&
        val['rhinoEnhancement'] == true;
    if (mounted) {
      setState(() {
        _enabled = HikerJavaPolicy.enabled;
        _rhinoMode = HikerJavaPolicy.rhinoMode;
        _rhinoReady = rhinoOk;
        _ready = isAndroid ? (rhinoOk || javaHostReady) : javaHostReady;
        _busy = false;
      });
    }
  }

  Future<void> _selectRhinoMode(HikerAndroidRhinoMode mode) async {
    await HikerJavaPolicy.saveRhinoMode(mode);
    if (mode == HikerAndroidRhinoMode.forceRhino && !HikerJavaPolicy.enabled) {
      await HikerJavaPolicy.save(true);
    } else if (mode == HikerAndroidRhinoMode.disableRhino && HikerJavaPolicy.enabled) {
      await HikerJavaPolicy.save(false);
    }
    if (!mounted) return;
    setState(() {
      _rhinoMode = mode;
      _enabled = HikerJavaPolicy.enabled;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isAndroid = !kIsWeb && Platform.isAndroid;
    final statusText = _busy
        ? '正在检查宿主'
        : _ready
            ? (isAndroid && _rhinoReady ? 'Android 原生 Rhino 已就绪' : '宿主可用')
            : '宿主未就绪；不影响现有兼容能力';

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Android 原生 Rhino 执行模式',
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 6),
            ...HikerAndroidRhinoMode.values.map((mode) {
              final selected = _rhinoMode == mode;
              return RadioListTile<HikerAndroidRhinoMode>(
                value: mode,
                groupValue: _rhinoMode,
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                selected: selected,
                title: Text(mode.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(mode.description, style: TextStyle(fontSize: 12, color: theme.hintColor)),
                onChanged: _busy ? null : (v) => v != null ? _selectRhinoMode(v) : null,
              );
            }),
            const Divider(height: 20),
            SwitchListTile.adaptive(
              autofocus: true,
              title: const Text('原生 Java 兼容增强'),
              subtitle: Text(statusText),
              value: _enabled,
              onChanged: _busy
                  ? null
                  : (value) async {
                      await HikerJavaPolicy.save(value);
                      if (mounted) {
                        setState(() => _enabled = value);
                      }
                    },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                _rhinoMode == HikerAndroidRhinoMode.disableRhino
                    ? '当前已关闭原生 Java / Rhino 增强，所有规则将完全使用 QuickJS + 垫片执行；退出或刷新当前规则页后生效。'
                    : '${!isAndroid && _rhinoReady ? "检测到本机 JVM 与 Rhino 增强就绪；" : ""}新打开或手动刷新页面生效；也可在规则卡片操作菜单为单条小程序单独切换引擎（立即覆盖全局策略）。',
                style: TextStyle(fontSize: 12, color: theme.hintColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 弹出全局 JS 引擎与 Java 兼容设置面板
Future<void> showHikerJavaSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const HikerJavaSettings(),
  );
}

/// 弹出单条规则的 Android Rhino / QuickJS 覆盖设置面板
Future<HikerAndroidRhinoMode?> showRuleEngineOverrideSheet(
  BuildContext context,
  HikerRule rule, {
  VoidCallback? onChanged,
}) async {
  await HikerJavaPolicy.loadRhinoMode();
  final current = await HikerJavaPolicy.getRuleRhinoOverride(rule.title);
  if (!context.mounted) return null;

  final globalLabel = HikerJavaPolicy.rhinoMode.label;
  final chosen = await showModalBottomSheet<({HikerAndroidRhinoMode? mode, bool openGlobal})>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      Widget buildOption({
        required String title,
        required String subtitle,
        required bool selected,
        required ({HikerAndroidRhinoMode? mode, bool openGlobal}) result,
        IconData? icon,
      }) {
        return ListTile(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          leading: Icon(
            selected ? Icons.radio_button_checked_rounded : (icon ?? Icons.radio_button_off_rounded),
            color: selected ? theme.colorScheme.primary : theme.hintColor,
          ),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: theme.hintColor)),
          onTap: () => Navigator.of(ctx).pop(result),
        );
      }

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text(
                  '${rule.title} · 执行引擎',
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              buildOption(
                title: '跟随全局策略（$globalLabel）',
                subtitle: '使用「JS 执行引擎与兼容」中的全局模式',
                selected: current == null,
                result: (mode: HikerAndroidRhinoMode.auto, openGlobal: false),
              ),
              buildOption(
                title: '强制走原生 Rhino',
                subtitle: 'Android 上优先以原生 Rhino 执行该小程序',
                selected: current == HikerAndroidRhinoMode.forceRhino,
                result: (mode: HikerAndroidRhinoMode.forceRhino, openGlobal: false),
              ),
              buildOption(
                title: '纯 QuickJS 垫片（关闭 Rhino）',
                subtitle: '对该小程序禁用原生 Rhino，改用 QuickJS + 垫片',
                selected: current == HikerAndroidRhinoMode.disableRhino,
                result: (mode: HikerAndroidRhinoMode.disableRhino, openGlobal: false),
              ),
              const Divider(height: 12),
              buildOption(
                title: '打开全局引擎设置',
                subtitle: '调整所有规则的默认 Rhino / QuickJS 策略',
                selected: false,
                icon: Icons.tune_rounded,
                result: (mode: null, openGlobal: true),
              ),
            ],
          ),
        ),
      );
    },
  );

  if (chosen == null || !context.mounted) return null;
  if (chosen.openGlobal) {
    await showHikerJavaSettingsSheet(context);
    rule.nativeJavaCompatibility = null;
    onChanged?.call();
    return null;
  }
  await HikerJavaPolicy.saveRuleRhinoOverride(rule.title, chosen.mode);
  rule.nativeJavaCompatibility = null;
  onChanged?.call();
  if (context.mounted) {
    final label = (chosen.mode == null || chosen.mode == HikerAndroidRhinoMode.auto)
        ? '跟随全局（$globalLabel）'
        : chosen.mode!.label;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将「${rule.title}」设为 $label，刷新或重进页面生效'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
  return chosen.mode;
}
