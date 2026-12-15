import 'package:flutter/material.dart';
import '../../../core/market/tutorial_guide_service.dart';

/// 用户分享外部视频教程弹窗（支持 B 站完整链接或 BV 号）
class TutorialShareDialog extends StatefulWidget {
  final VoidCallback onShared;

  const TutorialShareDialog({super.key, required this.onShared});

  static Future<void> show(BuildContext context, {required VoidCallback onShared}) {
    return showDialog<void>(
      context: context,
      builder: (_) => TutorialShareDialog(onShared: onShared),
    );
  }

  @override
  State<TutorialShareDialog> createState() => _TutorialShareDialogState();
}

class _TutorialShareDialogState extends State<TutorialShareDialog> {
  final _titleCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _summaryCtrl = TextEditingController();
  final _durationCtrl = TextEditingController();
  String _category = 'getting_started';
  bool _submitting = false;
  String? _errorText;

  static const _categories = [
    ('getting_started', '新手入门'),
    ('import', '导入配置'),
    ('player', '播放设置'),
    ('authoring', '规则开发'),
    ('other', '其他技巧'),
  ];

  @override
  void dispose() {
    _titleCtrl.dispose();
    _urlCtrl.dispose();
    _summaryCtrl.dispose();
    _durationCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _titleCtrl.text.trim();
    final normalized = TutorialGuideService.normalizeVideoInput(_urlCtrl.text);
    if (title.isEmpty) {
      setState(() => _errorText = '请输入教程标题');
      return;
    }
    if (normalized == null) {
      setState(() => _errorText = '请输入有效的 http(s) 视频链接或 B 站 BV 号');
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final created = await TutorialGuideService.instance.shareTutorial(
        title: title,
        category: _category,
        videoUrl: normalized,
        summary: _summaryCtrl.text.trim(),
        durationText: _durationCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(created.status == 'PENDING' ? '已提交，等待管理员审核后展示' : '教程分享成功'),
        ),
      );
      widget.onShared();
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = e.toString().replaceFirst('Exception: ', '');
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('分享视频教程外链'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(
                  labelText: '教程标题 *',
                  hintText: '如：B站手把手教你导入仓库小程序',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: _category,
                decoration: const InputDecoration(
                  labelText: '所属分类',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final c in _categories) DropdownMenuItem(value: c.$1, child: Text(c.$2)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _category = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: '视频外链或 B 站 BV 号 *',
                  hintText: 'https://www.bilibili.com/video/BV... 或直接填 BV...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _durationCtrl,
                decoration: const InputDecoration(
                  labelText: '视频时长（可选）',
                  hintText: '如 04:20',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _summaryCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '简介说明（可选）',
                  hintText: '简要描述该视频适合解决什么问题',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(_errorText!, style: TextStyle(fontSize: 12, color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _submitting ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(onPressed: _submitting ? null : _submit, child: Text(_submitting ? '提交中...' : '发布分享')),
      ],
    );
  }
}
