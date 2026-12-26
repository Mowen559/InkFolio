import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/host_source_provider_materializer.dart';
import '../../core/toolkits/source_grant_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../../core/toolkits/unified_source_domain.dart';

/// 通用自定义接口通道新建弹窗（跨音频 / 影视 / 听书 / 小说 / 漫画 / 工具全域可用）
class HostChannelCreateDialog {
  HostChannelCreateDialog._();

  static List<({String role, String label})> rolesForDomain(String domain) => switch (UnifiedSourceDomain.normalize(domain)) {
        UnifiedSourceDomain.audio => const [
            (role: 'audio-search', label: '搜歌通道'),
            (role: 'audio-resolver', label: '直链解析'),
            (role: 'audio-discover', label: '歌单/发现'),
          ],
        UnifiedSourceDomain.audiobook => const [
            (role: 'audiobook-source', label: '有声书源'),
          ],
        UnifiedSourceDomain.novel => const [
            (role: 'novel-source', label: '小说书源'),
          ],
        UnifiedSourceDomain.comic => const [
            (role: 'comic-source', label: '漫画图源'),
          ],
        UnifiedSourceDomain.tool => const [
            (role: 'tool-api', label: '工具接口'),
          ],
        _ => const [
            (role: 'searchable-source', label: '搜索源'),
            (role: 'video-resolver', label: '直链解析'),
            (role: 'video-discover', label: '发现/榜单'),
            (role: 'danmaku-provider', label: '弹幕源'),
          ],
      };

  static String kindForDomain(String domain) => switch (UnifiedSourceDomain.normalize(domain)) {
        UnifiedSourceDomain.audio => 'audio_api',
        UnifiedSourceDomain.audiobook => 'audiobook_source',
        UnifiedSourceDomain.novel => 'book_source',
        UnifiedSourceDomain.comic => 'comic_source',
        UnifiedSourceDomain.tool => 'tool_api',
        _ => 'video_api',
      };

  static Future<ToolkitResourceEntry?> show(
    BuildContext context, {
    String initialDomain = UnifiedSourceDomain.audio,
    String? grantAppId,
    Set<String> declaredDomains = const {},
  }) async {
    final created = await showDialog<ToolkitResourceEntry>(
      context: context,
      builder: (_) => _HostChannelCreateBody(initialDomain: initialDomain),
    );
    if (created == null) return null;
    final saved = await DslResourceSourceStore.upsert(created);
    if (grantAppId != null && grantAppId.trim().isNotEmpty) {
      await SourceGrantStore.grantSourceForApp(
        grantAppId,
        saved.id,
        declaredDomains: {...declaredDomains, saved.effectiveDomain},
      );
    }
    await HostSourceProviderMaterializer.refresh();
    return saved;
  }
}

class _HostChannelCreateBody extends StatefulWidget {
  final String initialDomain;
  const _HostChannelCreateBody({required this.initialDomain});

  @override
  State<_HostChannelCreateBody> createState() => _HostChannelCreateBodyState();
}

class _HostChannelCreateBodyState extends State<_HostChannelCreateBody> {
  final _titleCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _groupCtrl = TextEditingController();
  final _backupCtrl = TextEditingController();
  final _headersCtrl = TextEditingController();
  late String _domain;
  late Set<String> _selectedRoles;
  bool _proxyEnabled = false;
  String? _errorText;

  static const _domains = [
    UnifiedSourceDomain.audio,
    UnifiedSourceDomain.video,
    UnifiedSourceDomain.audiobook,
    UnifiedSourceDomain.novel,
    UnifiedSourceDomain.comic,
    UnifiedSourceDomain.tool,
  ];

  @override
  void initState() {
    super.initState();
    final norm = UnifiedSourceDomain.normalize(widget.initialDomain);
    _domain = _domains.contains(norm) ? norm : UnifiedSourceDomain.audio;
    _selectedRoles = {HostChannelCreateDialog.rolesForDomain(_domain).first.role};
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    _groupCtrl.dispose();
    _backupCtrl.dispose();
    _headersCtrl.dispose();
    super.dispose();
  }

  void _onDomainChanged(String next) {
    setState(() {
      _domain = next;
      _selectedRoles = {HostChannelCreateDialog.rolesForDomain(next).first.role};
    });
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    final url = _urlCtrl.text.trim();
    final headersRaw = _headersCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _errorText = '请填写通道名称');
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      setState(() => _errorText = '接口地址须以 http:// 或 https:// 开头');
      return;
    }
    if (_selectedRoles.isEmpty) {
      setState(() => _errorText = '请至少选择一个能力角色');
      return;
    }
    String ext = '';
    if (headersRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(headersRaw);
        if (decoded is! Map) throw const FormatException('headers must be object');
        ext = jsonEncode({'headers': decoded});
      } catch (_) {
        setState(() => _errorText = '自定义请求头必须是合法 JSON 对象，例如 {"Referer":"https://..."}');
        return;
      }
    }
    final backups = _backupCtrl.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final digest = md5.convert(utf8.encode('$_domain|$title|$url')).toString().substring(0, 12);
    final entry = ToolkitResourceEntry(
      id: 'custom_${_domain}_$digest',
      kind: HostChannelCreateDialog.kindForDomain(_domain),
      domain: _domain,
      originType: UnifiedSourceDomain.originUserImported,
      title: title,
      baseUrl: url,
      group: _groupCtrl.text.trim().isNotEmpty ? _groupCtrl.text.trim() : '自定义通道',
      ext: ext,
      backupUrls: backups,
      proxyEnabled: _proxyEnabled,
      roles: _selectedRoles.toList(growable: false),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    Navigator.of(context).pop(entry);
  }

  @override
  Widget build(BuildContext context) {
    final roleOptions = HostChannelCreateDialog.rolesForDomain(_domain);
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text('新增自定义接口通道', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _titleCtrl,
                autofocus: true,
                decoration: const InputDecoration(labelText: '通道名称', isDense: true, border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _domain,
                decoration: const InputDecoration(labelText: '所属域', isDense: true, border: OutlineInputBorder()),
                items: _domains
                    .map((d) => DropdownMenuItem(value: d, child: Text(UnifiedSourceDomain.labelForDomain(d))))
                    .toList(),
                onChanged: (v) => v == null ? null : _onDomainChanged(v),
              ),
              const SizedBox(height: 12),
              const Text('能力角色（可多选）', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: roleOptions.map((opt) {
                  final selected = _selectedRoles.contains(opt.role);
                  return FilterChip(
                    label: Text('${opt.label} (${opt.role})', style: const TextStyle(fontSize: 12)),
                    selected: selected,
                    onSelected: (v) => setState(() {
                      if (v) {
                        _selectedRoles.add(opt.role);
                      } else if (_selectedRoles.length > 1) {
                        _selectedRoles.remove(opt.role);
                      }
                    }),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '接口地址模板',
                  hintText: r'https://api.example/search?q=${keyword}',
                  helperText: r'支持 ${keyword} / ${state.keyword} 占位符，返回 JSON 数组或 {data/items: [...]}',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _groupCtrl,
                decoration: const InputDecoration(labelText: '分组（可选）', isDense: true, border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _backupCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '备用地址（每行一条，可选）',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _headersCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '自定义请求头 JSON（可选）',
                  hintText: '{"Referer": "https://api.example/"}',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('网络代理', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: const Text('请求该通道时优先走代理', style: TextStyle(fontSize: 11.5)),
                value: _proxyEnabled,
                onChanged: (v) => setState(() => _proxyEnabled = v),
              ),
              if (_errorText != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_errorText!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(onPressed: _submit, child: const Text('添加并注册')),
      ],
    );
  }
}
