import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../core/market/rule_share_service.dart';
import '../../../domain/models/rule.dart';

/// 规则分享投稿弹窗：仅提交轻量海阔短口令与元数据入库（不上传完整 JSON 文件，零带宽/云空间负担）
class PlazaPublishDialog extends StatefulWidget {
  final HikerRule? initialRule;
  const PlazaPublishDialog({super.key, this.initialRule});

  static Future<PublishShareOutcome?> show(BuildContext context, {HikerRule? initialRule}) =>
      showDialog<PublishShareOutcome>(
        context: context,
        builder: (_) => PlazaPublishDialog(initialRule: initialRule),
      );

  @override
  State<PlazaPublishDialog> createState() => _PlazaPublishDialogState();
}

class _PlazaPublishDialogState extends State<PlazaPublishDialog> {
  final _tokenCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  final _summaryCtrl = TextEditingController();
  final _priceCtrl = TextEditingController(text: '0');

  String _category = 'video';
  bool _submitting = false;
  bool _generatingShort = false;
  List<HikerRule> _localRules = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialRule != null) {
      _titleCtrl.text = widget.initialRule!.title;
      WidgetsBinding.instance.addPostFrameCallback((_) => _fillShortTokenFromRule(widget.initialRule!));
    }
    AppDatabase.instance.getAllRuleMetadata().then((list) {
      if (mounted) setState(() => _localRules = list);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _titleCtrl.dispose();
    _summaryCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  Future<void> _fillShortTokenFromRule(HikerRule full) async {
    if (!mounted) return;
    if (full.isDeepApp) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('原生 DeepApp 不支持发布到规则广场，规则分享仅接受海阔短口令')),
      );
      return;
    }
    setState(() => _generatingShort = true);
    try {
      final res = await RuleShareService.instance.generateShortCommand(full);
      if (!mounted) return;
      final byteLen = utf8.encode(res.command).length;
      if (res.isCloudShort && byteLen <= 4096) {
        setState(() {
          _tokenCtrl.text = res.command;
          if (_titleCtrl.text.trim().isEmpty) _titleCtrl.text = full.title;
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('云剪贴板暂不可用或规则体积较大，请直接粘贴 云6oooole/... 短口令')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('生成短口令失败，请直接粘贴短口令：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _generatingShort = false);
    }
  }

  Future<void> _pickLocalRule() async {
    if (_localRules.isEmpty || _generatingShort) return;
    final picked = await showDialog<HikerRule>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择本地规则自动转为云剪贴板短口令'),
        children: _localRules.take(40).map((r) {
          return SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(r),
            child: Text('${r.title}${r.author.isNotEmpty ? " · ${r.author}" : ""}', maxLines: 1, overflow: TextOverflow.ellipsis),
          );
        }).toList(),
      ),
    );
    if (picked == null || !mounted) return;
    final full = await AppDatabase.instance.getRuleById(picked.id) ?? picked;
    await _fillShortTokenFromRule(full);
  }

  Future<void> _submit() async {
    final text = _tokenCtrl.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请输入海阔短口令')));
      return;
    }
    if (text.startsWith('{') && text.endsWith('}')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('规则分享仅上传轻量短口令与元数据，请勿直接提交完整 JSON')),
      );
      return;
    }
    if (utf8.encode(text).length > 4096) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('短口令超出 4 KB 上限，请先转为 云6oooole/... 短口令')),
      );
      return;
    }
    final authorPrice = int.tryParse(_priceCtrl.text.trim()) ?? 0;
    if (authorPrice < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('作者定价不能小于 0')));
      return;
    }
    setState(() => _submitting = true);
    try {
      final outcome = await CommunityPlazaService.instance.publishShare(
        fileType: 'SHORT_TOKEN',
        contentText: text,
        title: _titleCtrl.text.trim(),
        summary: _summaryCtrl.text.trim(),
        visibility: 'PUBLIC',
        category: _category,
        authorPrice: authorPrice,
      );
      if (mounted) Navigator.of(context).pop(outcome);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red.shade700, content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authorPrice = (int.tryParse(_priceCtrl.text.trim()) ?? 0).clamp(0, 500);
    final totalCost = authorPrice + 1;

    return AlertDialog(
      title: const Text('分享规则短口令 (+1 墨水)'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _tokenCtrl,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: '海阔短口令 *（仅存短口令与元数据，<=4KB）',
                  hintText: '例如：云6oooole/xxxxxx/... 或 ￥home_rule_url￥...',
                  border: const OutlineInputBorder(),
                  suffixIcon: _generatingShort
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : IconButton(
                          tooltip: '将本地规则转为 云6oooole 短口令',
                          icon: const Icon(Icons.library_books_outlined),
                          onPressed: _localRules.isEmpty ? null : _pickLocalRule,
                        ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(labelText: '规则标题（不填则自动识别）', border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _summaryCtrl,
                decoration: const InputDecoration(labelText: '简介说明（选填）', border: OutlineInputBorder(), isDense: true),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _category,
                      decoration: const InputDecoration(labelText: '分类', border: OutlineInputBorder(), isDense: true),
                      items: const [
                        DropdownMenuItem(value: 'video', child: Text('影视')),
                        DropdownMenuItem(value: 'audio', child: Text('音频')),
                        DropdownMenuItem(value: 'comic', child: Text('漫画')),
                        DropdownMenuItem(value: 'tool', child: Text('工具')),
                        DropdownMenuItem(value: 'crawler', child: Text('采集')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _category = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _priceCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(labelText: '作者收益 (0~500)', border: OutlineInputBorder(), isDense: true),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                authorPrice == 0
                    ? '展示为「$totalCost 墨水导入」（含 1 墨水云服务费销毁，作者收益 0）'
                    : '展示为「$totalCost 墨水导入」（导入者付 $totalCost，作者得 $authorPrice，销毁 1）',
                style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor),
              ),
              const SizedBox(height: 4),
              Text(
                '注：仅存储短口令与元数据（不存完整规则文件、不占用个人云空间配额），只要分享即公开，每日奖励上限 20 墨水。',
                style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _submitting ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: (_submitting || _generatingShort) ? null : _submit,
          child: _submitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('确认分享'),
        ),
      ],
    );
  }
}
