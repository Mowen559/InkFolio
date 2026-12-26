import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_capability_policy.dart';
import '../../core/dsl/dsl_isolate_executor.dart';
import '../../core/dsl/dsl_package_linter.dart';
import '../../domain/dsl/deep_page_models.dart';
import 'deep_app_host_page.dart';
import 'dsl_studio_lint_panel.dart';

/// Built-in DeepPage DSL editor, live linter, and isolated sandbox preview page.
/// Never mutates the installed rule library unless the user explicitly taps Save.
class DslStudioPreviewPage extends StatefulWidget {
  final String title;
  final String initialJson;
  final Future<void> Function(Map<String, dynamic> rawPackageJson)? onSavePackage;

  const DslStudioPreviewPage({
    super.key,
    required this.title,
    required this.initialJson,
    this.onSavePackage,
  });

  @override
  State<DslStudioPreviewPage> createState() => _DslStudioPreviewPageState();
}

class _DslStudioPreviewPageState extends State<DslStudioPreviewPage> with SingleTickerProviderStateMixin {
  late final TextEditingController _editor;
  late final TabController _tabController;
  late final DslIsolateExecutor _sandboxExecutor;
  Timer? _debounce;
  DslLintReport _report = const DslLintReport([]);
  DeepAppPackage? _previewPkg;
  Map<String, dynamic>? _decodedMap;
  String? _parseError;
  int _revision = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _editor = TextEditingController(text: _pretty(widget.initialJson));
    _tabController = TabController(length: 3, vsync: this);
    _sandboxExecutor = DslIsolateExecutor(
      appResolver: DslAppRepository.resolveAppById,
      capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
    );
    _runAnalysis(_editor.text);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _editor.dispose();
    _tabController.dispose();
    super.dispose();
  }

  static String _pretty(String raw) {
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
    } catch (_) {
      return raw;
    }
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _runAnalysis(value);
    });
  }

  void _runAnalysis(String text) {
    final report = DslPackageLinter.lintJson(text);
    DeepAppPackage? nextPkg;
    Map<String, dynamic>? nextMap;
    String? err;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        nextMap = Map<String, dynamic>.from(decoded);
        if (DeepAppPackage.isValidJson(nextMap)) {
          nextPkg = DeepAppPackage.fromJson(nextMap);
        } else {
          err = '结构尚不满足 DeepApp 最小契约，请查看诊断面板。';
        }
      } else {
        err = '根节点必须是 JSON 对象。';
      }
    } catch (e) {
      err = 'JSON 语法错误：$e';
    }
    setState(() {
      _report = report;
      _previewPkg = nextPkg;
      _decodedMap = nextMap;
      _parseError = err;
      _revision++;
    });
  }

  Future<void> _savePackage() async {
    final map = _decodedMap;
    if (map == null || !_report.isValid) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('请先修复静态检查错误后再保存')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      if (widget.onSavePackage != null) {
        await widget.onSavePackage!(map);
      } else {
        await DslAppRepository.saveRawPackageJson(map);
      }
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('已保存安装：${_previewPkg?.name ?? widget.title}')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      appBar: AppBar(
        title: Text('DSL 实时预览 · ${widget.title}'),
        actions: [
          IconButton(
            tooltip: '格式化 JSON',
            icon: const Icon(Icons.auto_fix_high_outlined),
            onPressed: () {
              final formatted = _pretty(_editor.text);
              _editor.text = formatted;
              _runAnalysis(formatted);
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _saving ? null : _savePackage,
              icon: const Icon(Icons.save_outlined, size: 18),
              label: const Text('保存安装'),
            ),
          ),
        ],
        bottom: wide
            ? null
            : TabBar(
                controller: _tabController,
                tabs: [
                  const Tab(text: '编辑'),
                  Tab(text: '诊断 (${_report.errorCount}/${_report.warningCount})'),
                  const Tab(text: '预览'),
                ],
              ),
      ),
      body: wide
          ? Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    children: [
                      Expanded(flex: 3, child: _buildEditor()),
                      const Divider(height: 1),
                      Expanded(
                        flex: 2,
                        child: DslStudioLintPanel(report: _report),
                      ),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(flex: 5, child: _buildPreviewPane()),
              ],
            )
          : TabBarView(
              controller: _tabController,
              children: [
                _buildEditor(),
                DslStudioLintPanel(report: _report),
                _buildPreviewPane(),
              ],
            ),
    );
  }

  Widget _buildEditor() {
    return Container(
      padding: const EdgeInsets.all(10),
      child: TextField(
        controller: _editor,
        onChanged: _onChanged,
        expands: true,
        maxLines: null,
        minLines: null,
        textAlignVertical: TextAlignVertical.top,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          hintText: '在此编辑 DeepApp JSON...',
          isDense: true,
        ),
      ),
    );
  }

  Widget _buildPreviewPane() {
    final pkg = _previewPkg;
    if (pkg == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.error_outline, size: 32, color: Theme.of(context).colorScheme.error),
                  const SizedBox(height: 8),
                  const Text('暂无法渲染预览', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(_parseError ?? '请检查 JSON 结构与诊断面板。', textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return DeepAppHostPage(
      key: ValueKey('studio_${pkg.id}_$_revision'),
      pkg: pkg,
      customExecutor: _sandboxExecutor,
    );
  }
}
