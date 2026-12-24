import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/source_pool_share_codec.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'dsl_resource_pack_edit_sheet.dart';
import 'source_pool_export_dialog.dart';

/// 影客 / 自由壳单个本地资源编辑弹窗（支持改名、改接口地址/路径、分组与扩展配置）
class DslResourceEditDialog {
  DslResourceEditDialog._();

  static Future<ToolkitResourceEntry?> show(
    BuildContext context,
    ToolkitResourceEntry entry,
  ) async {
    final updated = await showDialog<ToolkitResourceEntry>(
      context: context,
      builder: (_) => _DslResourceEditDialogBody(entry: entry),
    );
    if (updated == null) return null;
    return DslResourceSourceStore.upsert(updated);
  }
}

class _DslResourceEditDialogBody extends StatefulWidget {
  final ToolkitResourceEntry entry;
  const _DslResourceEditDialogBody({required this.entry});

  @override
  State<_DslResourceEditDialogBody> createState() => _DslResourceEditDialogBodyState();
}

class _DslResourceEditDialogBodyState extends State<_DslResourceEditDialogBody> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _secretCtrl;
  late final TextEditingController _extCtrl;
  late final TextEditingController _backupCtrl;
  late final TextEditingController _overrideUrlCtrl;
  late bool _proxyEnabled;
  late bool _sharedToPool;
  late Set<String> _roles;
  DslResourcePack? _parentPack;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _titleCtrl = TextEditingController(text: entry.title);
    _urlCtrl = TextEditingController(text: entry.baseUrl);
    _groupCtrl = TextEditingController(text: entry.group);
    _userCtrl = TextEditingController(text: entry.username);
    _secretCtrl = TextEditingController(text: entry.secret);
    _extCtrl = TextEditingController(text: entry.ext);
    _backupCtrl = TextEditingController(text: entry.backupUrls.join('\n'));
    _overrideUrlCtrl = TextEditingController(text: entry.overriddenUrl);
    _proxyEnabled = entry.proxyEnabled;
    _sharedToPool = entry.sharedToPool;
    _roles = Set<String>.from(entry.roles);
    if (entry.packId.isNotEmpty) {
      DslResourcePackStore.findById(entry.packId).then((pack) {
        if (mounted && pack != null) setState(() => _parentPack = pack);
      });
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    _groupCtrl.dispose();
    _userCtrl.dispose();
    _secretCtrl.dispose();
    _extCtrl.dispose();
    _backupCtrl.dispose();
    _overrideUrlCtrl.dispose();
    super.dispose();
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    String? hint,
    bool autofocus = false,
    bool obscure = false,
    int maxLines = 1,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: ctrl,
          autofocus: autofocus,
          obscureText: obscure && maxLines == 1,
          maxLines: maxLines,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    if (entry.isAppContributed) {
      return _buildReadOnlyAppChannelDialog(context, entry);
    }
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text('编辑${entry.badgeLabel}资源', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _field(_titleCtrl, '名称', autofocus: true),
              _field(_urlCtrl, entry.kind == 'tvbox_py' || entry.kind == 'tvbox_cat' ? '脚本路径或接口地址' : '接口地址 / URL'),
              _field(_groupCtrl, '分组', hint: '例如：常用源 / 4K / 备用'),
              _field(_userCtrl, '账号（可选）'),
              _field(_secretCtrl, '密码 / Token / Cookie（可选）', obscure: true),
              _field(_backupCtrl, '备用地址（每行一条，可选）', maxLines: 2),
              _field(_extCtrl, '扩展参数 ext（可选）', maxLines: 3),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final opt in const [
                    (role: 'danmaku-provider', label: '弹幕'),
                    (role: 'ad-filter', label: '去广'),
                  ])
                    FilterChip(
                      label: Text('能力角色：${opt.label}', style: const TextStyle(fontSize: 12)),
                      selected: _roles.contains(opt.role),
                      onSelected: (v) => setState(() => v ? _roles.add(opt.role) : _roles.remove(opt.role)),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('网络代理', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: const Text('这个源的请求与播放优先走代理', style: TextStyle(fontSize: 11.5)),
                value: _proxyEnabled,
                onChanged: (v) => setState(() => _proxyEnabled = v),
              ),
              if (_parentPack != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.inventory_2_outlined, size: 17),
                      label: Text('编辑所属订阅包「${_parentPack!.title}」'),
                      onPressed: () async {
                        final pack = _parentPack!;
                        final nav = Navigator.of(context);
                        nav.pop();
                        await DslResourcePackEditSheet.show(nav.context, pack);
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final packs = _parentPack != null ? [_parentPack!] : const <DslResourcePack>[];
            final payload = SourcePoolShareCodec.encodeSourcePoolJson([entry], packs: packs);
            final domain = entry.effectiveDomain;
            final category = (domain == 'audio' || domain == 'audiobook')
                ? 'audio'
                : (domain == 'novel' || domain == 'comic' ? 'comic' : 'video');
            await SourcePoolExportDialog.show(
              context,
              title: entry.title,
              itemCount: 1,
              jsonPayload: payload,
              suggestedFileName: '${entry.id}.json',
              plazaCategory: category,
            );
          },
          child: const Text('导出/分享'),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final nextTitle = _titleCtrl.text.trim();
            if (nextTitle.isEmpty) return;
            final backups = _backupCtrl.text
                .split('\n')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            Navigator.of(context).pop(entry.copyWith(
              title: nextTitle,
              baseUrl: _urlCtrl.text.trim(),
              group: _groupCtrl.text.trim(),
              username: _userCtrl.text.trim(),
              secret: _secretCtrl.text.trim(),
              backupUrls: backups,
              proxyEnabled: _proxyEnabled,
              ext: _extCtrl.text.trim(),
              roles: _roles.toList(growable: false),
            ));
          },
          child: const Text('保存修改'),
        ),
      ],
    );
  }

  Widget _buildReadOnlyAppChannelDialog(BuildContext context, ToolkitResourceEntry entry) {
    final theme = Theme.of(context);
    Widget metaRow(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 11, color: theme.hintColor)),
              const SizedBox(height: 1),
              SelectableText(
                value.isNotEmpty ? value : '由规则内部管线动态定义',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        );
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text('管理程序注册通道', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  '支持宿主覆写接口地址、备用地址、代理与共享策略（重同步规则不丢失，可随时恢复默认）。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              metaRow('所属小程序 / 域 / 主键', '${entry.ownerAppId} · ${entry.effectiveDomain} · ${entry.ext}'),
              if (entry.effectiveRoles.isNotEmpty) metaRow('暴露接口（只读）', entry.effectiveRoles.join(' / ')),
              if (entry.pipeline.isNotEmpty) metaRow('绑定管线（只读）', entry.pipeline),
              metaRow('规则默认地址（只读）', entry.baseUrl),
              const Divider(height: 14),
              _field(_overrideUrlCtrl, '接口地址覆写（留空用规则默认）', hint: '支持保留 \${state.keyword} 占位符'),
              _field(_backupCtrl, '备用地址（每行一条，可选）', maxLines: 2),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final opt in const [
                    (role: 'danmaku-provider', label: '弹幕'),
                    (role: 'ad-filter', label: '去广'),
                  ])
                    FilterChip(
                      label: Text('能力角色：${opt.label}', style: const TextStyle(fontSize: 12)),
                      selected: _roles.contains(opt.role),
                      onSelected: (v) => setState(() => v ? _roles.add(opt.role) : _roles.remove(opt.role)),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('网络代理', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: const Text('该通道请求优先走代理', style: TextStyle(fontSize: 11.5)),
                value: _proxyEnabled,
                onChanged: (v) => setState(() => _proxyEnabled = v),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final opt in const [
                    (role: 'danmaku-provider', label: '弹幕'),
                    (role: 'ad-filter', label: '去广'),
                  ])
                    FilterChip(
                      label: Text('能力角色：${opt.label}', style: const TextStyle(fontSize: 12)),
                      selected: _roles.contains(opt.role),
                      onSelected: (v) => setState(() => v ? _roles.add(opt.role) : _roles.remove(opt.role)),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('允许其他同域应用申请使用', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: const Text('开启后共享至公共源池，受各应用授权策略管控', style: TextStyle(fontSize: 11.5)),
                value: _sharedToPool,
                onChanged: (v) => setState(() => _sharedToPool = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(entry.copyWith(
            overriddenUrl: '',
            backupUrls: const [],
            proxyEnabled: false,
          )),
          child: const Text('恢复规则默认'),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final backups = _backupCtrl.text
                .split('\n')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            Navigator.of(context).pop(entry.copyWith(
              overriddenUrl: _overrideUrlCtrl.text.trim(),
              backupUrls: backups,
              proxyEnabled: _proxyEnabled,
              sharedToPool: _sharedToPool,
            ));
          },
          child: const Text('保存覆写'),
        ),
      ],
    );
  }
}
