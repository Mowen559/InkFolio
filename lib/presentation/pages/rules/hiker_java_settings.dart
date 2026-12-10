import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/config/hiker_java_policy.dart';
import '../../../core/engine/bridge/native_java_host.dart';

class HikerJavaSettings extends StatefulWidget {
  const HikerJavaSettings({super.key, this.probe});
  final Future<bool> Function()? probe;
  @override
  State<HikerJavaSettings> createState() => _HikerJavaSettingsState();
}

class _HikerJavaSettingsState extends State<HikerJavaSettings> {
  bool _enabled = false;
  bool _ready = false;
  bool _busy = true;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    await HikerJavaPolicy.load();
    if (widget.probe != null) {
      final ready = await widget.probe!();
      if (mounted) { setState(() { _ready = ready; _enabled = HikerJavaPolicy.enabled; _busy = false; }); }
      return;
    }
    // Probes only; no external library or runtime is downloaded.
    String? root;
    try { root = (await getApplicationSupportDirectory()).path; } catch (_) {}
    final result = await NativeJavaHost.invoke({'op': 'capabilities'},
        session: 'hiker-java-settings', filesDirectory: root, enhanced: true);
    await NativeJavaHost.close('hiker-java-settings');
    if (mounted) { setState(() {
      _enabled = HikerJavaPolicy.enabled;
      _ready = result['ok'] == true && result['value'] is Map && result['value']['nativeJavaEnhancement'] == true;
      _busy = false;
    }); }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      SwitchListTile.adaptive(
        autofocus: true,
        title: const Text('原生 Java 兼容增强'),
        subtitle: Text(_busy ? '正在检查宿主' : _ready ? '宿主可用' : '宿主未就绪；不影响现有兼容能力'),
        value: _enabled,
        onChanged: _busy ? null : (value) async {
          await HikerJavaPolicy.save(value);
          if (mounted) { setState(() => _enabled = value); }
        },
      ),
      const Text('仅为原先无法匹配的 Java 调用增加支持，保留已有类映射。新打开的页面生效；已有页面请退出后重新打开。'),
    ]),
  );
}
