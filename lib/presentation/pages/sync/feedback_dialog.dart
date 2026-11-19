import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/app_device_info_service.dart';
import '../../../core/feedback/app_feedback_service.dart';

/// 问题反馈与建议表单弹窗 (FeedbackDialog)
/// 100% 对齐 PC 桌面端 (FeedbackDialog.tsx) 交互与工单提交协议
class FeedbackDialog extends StatefulWidget {
  const FeedbackDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const FeedbackDialog(),
    );
  }

  @override
  State<FeedbackDialog> createState() => _FeedbackDialogState();
}

class _FeedbackDialogState extends State<FeedbackDialog> {
  FeedbackCategory _category = FeedbackCategory.bug;
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _contentController = TextEditingController();
  final TextEditingController _contactController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();
  final List<FeedbackImage> _selectedImages = [];

  bool _submitting = false;
  bool _showTokenSetting = false;
  FeedbackResult? _result;
  AppDeviceInfo? _deviceInfo;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final dev = await AppDeviceInfoService.instance.getDeviceInfo();
    final token = await AppFeedbackService.instance.getStoredBotToken();
    if (mounted) {
      setState(() {
        _deviceInfo = dev;
        if (token != null) _tokenController.text = token;
      });
    }
  }

  Future<void> _pickImages() async {
    if (_selectedImages.length >= 3) {
      _showToast('最多仅支持上传 3 张截图');
      return;
    }
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.image,
        allowMultiple: true,
        withData: true,
      );
      if (result != null && result.files.isNotEmpty) {
        final newImages = <FeedbackImage>[];
        for (final f in result.files) {
          if (_selectedImages.length + newImages.length >= 3) break;
          final bytes = f.bytes ?? (f.path != null ? await File(f.path!).readAsBytes() : null);
          if (bytes == null) continue;
          if (bytes.length > 5 * 1024 * 1024) {
            _showToast('图片 ${f.name} 超过 5MB 限制，已跳过');
            continue;
          }
          newImages.add(FeedbackImage(
            name: f.name,
            bytes: bytes,
            size: bytes.length,
          ));
        }
        if (mounted && newImages.isNotEmpty) {
          setState(() => _selectedImages.addAll(newImages));
        }
      }
    } catch (e) {
      _showToast('选取截图失败: $e');
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    _contactController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    final title = _titleController.text.trim();
    final content = _contentController.text.trim();

    if (title.isEmpty) {
      _showToast('请简要填写反馈标题');
      return;
    }
    if (content.isEmpty) {
      _showToast('请详细描述遇到的问题或建议');
      return;
    }

    setState(() => _submitting = true);
    try {
      final cmd = FeedbackCmd(
        title: title,
        content: content,
        category: _category,
        contact: _contactController.text.trim(),
        botToken: _tokenController.text.trim().isNotEmpty ? _tokenController.text.trim() : null,
        images: _selectedImages,
      );
      final res = await AppFeedbackService.instance.submitFeedback(cmd);
      if (mounted) {
        setState(() {
          _result = res;
          _submitting = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        _showToast('提交异常: $e');
      }
    }
  }

  void _showToast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.indigo.withAlpha(isDark ? 50 : 25),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.message_outlined, color: Colors.indigo, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('问题反馈与建议', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                Text(
                  '直连发版仓库 ${AppFeedbackService.repoName}',
                  style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withAlpha(140)),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(
              Icons.key_outlined,
              size: 20,
              color: _tokenController.text.isNotEmpty ? Colors.indigo : theme.hintColor,
            ),
            tooltip: '配置 GitHub 凭据',
            onPressed: () => setState(() => _showTokenSetting = !_showTokenSetting),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: _result != null ? _buildResultView(theme, isDark) : _buildFormView(theme, isDark),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actions: _buildActions(),
    );
  }

  Widget _buildFormView(ThemeData theme, bool isDark) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_showTokenSetting) _buildTokenSettingCard(theme, isDark),
        _buildCategorySelector(theme),
        const SizedBox(height: 12),
        TextField(
          controller: _titleController,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: '反馈简述',
            hintText: '一句话说明遇到的现象或诉求',
            border: OutlineInputBorder(),
            isDense: true,
            counterText: '',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _contentController,
          maxLines: 4,
          maxLength: 1000,
          decoration: const InputDecoration(
            labelText: '详细描述',
            hintText: '请详述复现步骤、报错信息或改进想法...',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        _buildScreenshotSection(theme, isDark),
        const SizedBox(height: 10),
        TextField(
          controller: _contactController,
          decoration: const InputDecoration(
            labelText: '联系方式 (选填)',
            hintText: '微信/QQ/邮箱，便于跟进与答复',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        if (_deviceInfo != null) _buildEnvFootprint(theme, isDark),
      ],
    );
  }

  Widget _buildCategorySelector(ThemeData theme) {
    return Wrap(
      spacing: 8,
      children: FeedbackCategory.values.map((cat) {
        final isSelected = _category == cat;
        return ChoiceChip(
          label: Text(cat.label, style: const TextStyle(fontSize: 12)),
          selected: isSelected,
          onSelected: (selected) {
            if (selected) setState(() => _category = cat);
          },
        );
      }).toList(),
    );
  }

  Widget _buildTokenSettingCard(ThemeData theme, bool isDark) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? Colors.indigo.withAlpha(30) : Colors.indigo.withAlpha(15),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.indigo.withAlpha(60)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('GitHub 访问令牌 (存储于本地，直连极速出工单)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _tokenController,
                  obscureText: true,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: 'ghp_xxx 或 github_pat_xxx',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: () async {
                  await AppFeedbackService.instance.saveBotToken(_tokenController.text);
                  setState(() => _showTokenSetting = false);
                  _showToast('凭据已保存');
                },
                child: const Text('保存', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEnvFootprint(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withAlpha(10) : Colors.black.withAlpha(8),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.devices_outlined, size: 16, color: theme.hintColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${_deviceInfo!.clientVersion} · ${_deviceInfo!.shortSummary}',
              style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withAlpha(150)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScreenshotSection(ThemeData theme, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.photo_library_outlined, size: 15, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            const Text(
              '问题截图 (最多3张，选填)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            if (_selectedImages.isNotEmpty)
              Text(
                '${_selectedImages.length}/3',
                style: TextStyle(fontSize: 11, color: theme.hintColor),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            ..._selectedImages.asMap().entries.map((entry) {
              final idx = entry.key;
              final img = entry.value;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        border: Border.all(color: theme.colorScheme.outlineVariant.withAlpha(120)),
                      ),
                      child: Image.memory(img.bytes, fit: BoxFit.cover),
                    ),
                  ),
                  Positioned(
                    top: -5,
                    right: -5,
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedImages.removeAt(idx)),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          color: Colors.redAccent,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.close, size: 11, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              );
            }),
            if (_selectedImages.length < 3)
              InkWell(
                onTap: _pickImages,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white.withAlpha(10) : Colors.black.withAlpha(5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark ? Colors.white.withAlpha(30) : Colors.black.withAlpha(25),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add_photo_alternate_outlined, size: 22, color: theme.colorScheme.primary),
                      const SizedBox(height: 3),
                      Text(
                        '添加截图',
                        style: TextStyle(fontSize: 10, color: theme.colorScheme.primary),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildResultView(ThemeData theme, bool isDark) {
    final isFallback = _result!.isFallbackUrl;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isFallback ? Icons.open_in_browser_rounded : Icons.check_circle_outline,
            color: isFallback ? Colors.amber[700] : Colors.green,
            size: 52,
          ),
          const SizedBox(height: 12),
          Text(
            isFallback ? '工单内容已生成' : '工单已提交成功！',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            isFallback
                ? '直连网关暂不可达，已为您生成包含设备环境与截图信息的工单链接。请点击下方按钮在浏览器中一键确认发布至 GitHub 仓库。'
                : _result!.message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurface.withAlpha(180)),
          ),
          const SizedBox(height: 16),
          if (_result!.issueUrl != null) ...[
            FilledButton.icon(
              icon: Icon(isFallback ? Icons.open_in_browser : Icons.visibility, size: 18),
              label: Text(isFallback ? '在浏览器中确认发布' : '前往 GitHub 查看工单'),
              onPressed: () => AppFeedbackService.instance.launchIssueUrl(_result!.issueUrl!),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              icon: const Icon(Icons.copy, size: 16),
              label: Text(isFallback ? '复制工单链接' : '复制工单直链'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _result!.issueUrl!));
                _showToast('已复制工单链接');
              },
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildActions() {
    if (_result != null) {
      return [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ];
    }
    return [
      TextButton(
        onPressed: _submitting ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton.icon(
        onPressed: _submitting ? null : _handleSubmit,
        icon: _submitting
            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.send_rounded, size: 16),
        label: Text(_submitting ? '提交中...' : '立即提交'),
      ),
    ];
  }
}
